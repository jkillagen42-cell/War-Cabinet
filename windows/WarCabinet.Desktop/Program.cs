using System.Diagnostics;
using System.IO.Compression;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage;

namespace WarCabinet.Desktop;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        ApplicationConfiguration.Initialize();
        Application.Run(new MainForm());
    }
}

/// <summary>
/// The Windows 11 desktop shell: a WebView2 window that hosts the very same
/// web app as the GitHub Pages PWA, with native dialogs, backups and Windows
/// OCR bridged in.
/// </summary>
/// <remarks>
/// No browser engine is bundled — Windows 11 ships the WebView2 Runtime — and
/// no server, PowerShell or command prompt is needed: the exe opens its window
/// and serves the bundled web files from the local virtual host
/// https://warcabinet.local. Campaign data lives in %LOCALAPPDATA%\WarCabinet\
/// Desktop: the WebView2 profile (localStorage) and timestamped backups.
/// </remarks>
internal sealed class MainForm : Form
{
    private readonly WebView2 _web = new() { Dock = DockStyle.Fill };
    private readonly string _dataFolder;
    private readonly string _backupsFolder;
    private readonly string _webContent;
    private readonly string _version;
    private readonly OcrEngine? _ocr;
    private string _lastBackupText = "";

    // Python backend sidecar (loopback only; the token stays in memory).
    private Process? _backendProcess;
    private string _backendBaseUrl = "";
    private string _backendToken = "";
    private string _backendVersion = "";
    private string _backendRuleset = "";
    private string _backendError = "";
    private bool _backendStarting;
    private readonly Queue<string> _backendErrorLines = new();
    private ToolStripMenuItem? _backendStatusItem;
    private ToolStripMenuItem? _connectBackendItem;
    private ToolStripMenuItem? _disconnectBackendItem;
    private ToolStripMenuItem? _autoStartBackendItem;
    private static readonly HttpClient HealthClient = new() { Timeout = TimeSpan.FromSeconds(4) };
    private static readonly HttpClient NetClient = new() { Timeout = TimeSpan.FromSeconds(20) };
    private static readonly HttpClient DownloadClient = new() { Timeout = TimeSpan.FromMinutes(10) };
    private string _pythonFile = "";
    private string _pythonPrefix = "";
    private string _pythonVersion = "";
    private bool _packagesReady;
    private bool _environmentReady;
    private bool _tesseractInstallTried;
    private string _tesseractPath = "";
    private string _environmentNote = "";
    private string _backendSourceNote = "";
    private string _activeBackendCore = "";
    private NotifyIcon? _trayIcon;

    // Local stale-intelligence reminder. The web app says when the active round
    // goes stale; the timer that fires it runs in this process, so nothing is
    // sent to a server and no cloud push is involved.
    private System.Threading.Timer? _staleReminderTimer;
    private long _staleReminderDueMs;
    private string _staleReminderTitle = "";
    private string _staleReminderMessage = "";
    private long _staleReminderNotifiedFor;
    private bool _staleReminderStateLoaded;
    private const string DefaultReleasesRepo = "jkillagen42-cell/War-Cabinet";
    private const string PreviousDefaultReleasesRepo = "jkillagen42-cell/war-cabinet-app";
    private const string DefaultBackendRepo = "jkillagen42-cell/local-war-cabinet-core";
    private const string BackendApiVersion = "0.1.0";
    private const string MinimumBackendVersion = "0.2.1";

    /// <summary>Settings beside the backups; GitHub credentials are reused from secure existing providers, never saved here.</summary>
    private sealed class BackendConfig
    {
        public string Python { get; set; } = "";
        public string Core { get; set; } = "";
        public bool AutoStart { get; set; }
        public bool AutoUpdateBackend { get; set; } = true;
        public string ReleasesRepo { get; set; } = DefaultReleasesRepo;
        public string BackendRepo { get; set; } = DefaultBackendRepo;
    }

    public MainForm()
    {
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        _dataFolder = Path.Combine(local, "WarCabinet", "Desktop");
        _backupsFolder = Path.Combine(_dataFolder, "Backups");
        Directory.CreateDirectory(_backupsFolder);
        _webContent = Path.Combine(AppContext.BaseDirectory, "WebContent");
        _version = ReadVersion();
        try
        {
            _ocr = OcrEngine.TryCreateFromUserProfileLanguages()
                   ?? OcrEngine.TryCreateFromLanguage(new Windows.Globalization.Language("en-US"));
        }
        catch
        {
            _ocr = null;
        }

        Text = $"War Cabinet Desktop {_version}";
        Width = 1120;
        Height = 840;
        MinimumSize = new Size(760, 600);
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Color.FromArgb(0x0D, 0x13, 0x10);

        var menu = new MenuStrip
        {
            BackColor = Color.FromArgb(0x15, 0x1E, 0x19),
            ForeColor = Color.FromArgb(0xE9, 0xEF, 0xE8),
        };
        var file = new ToolStripMenuItem("File");
        file.DropDownItems.Add("Import Campaign Data…", null, async (_, _) => await InvokePageAsync("import"));
        file.DropDownItems.Add("Export Campaign Data…", null, async (_, _) => await InvokePageAsync("export"));
        file.DropDownItems.Add(new ToolStripSeparator());
        file.DropDownItems.Add("Backup Now", null, async (_, _) => await InvokePageAsync("backup"));
        file.DropDownItems.Add("Restore Backup…", null, async (_, _) => await InvokePageAsync("restore"));
        file.DropDownItems.Add("Open Data Folder", null, (_, _) => OpenFolder(_dataFolder));
        file.DropDownItems.Add(new ToolStripSeparator());
        file.DropDownItems.Add("Exit", null, (_, _) => Close());

        var view = new ToolStripMenuItem("View");
        view.DropDownItems.Add("Reload", null, (_, _) => _web.Reload());

        var backend = new ToolStripMenuItem("Backend");
        _backendStatusItem = new ToolStripMenuItem("Backend: Offline preview") { Enabled = false };
        _connectBackendItem = new ToolStripMenuItem("Connect backend", null, async (_, _) => await ConnectBackendFromMenuAsync());
        _disconnectBackendItem = new ToolStripMenuItem("Disconnect backend", null, (_, _) => StopBackend()) { Enabled = false };
        _autoStartBackendItem = new ToolStripMenuItem("Start backend with War Cabinet", null, (_, _) => ToggleAutoStart()) { CheckOnClick = true };
        _autoStartBackendItem.Checked = LoadBackendConfig().AutoStart;
        var installDependencies = new ToolStripMenuItem("Install backend dependencies…", null, async (_, _) => await InstallDependenciesFromMenuAsync());
        var prepareBackend = new ToolStripMenuItem("Install / update backend automatically", null, async (_, _) => await PrepareBackendFromMenuAsync());
        backend.DropDownItems.AddRange(new ToolStripItem[]
        {
            _backendStatusItem,
            new ToolStripSeparator(),
            _connectBackendItem,
            _disconnectBackendItem,
            _autoStartBackendItem,
            prepareBackend,
            installDependencies,
        });

        var help = new ToolStripMenuItem("Help");
        help.DropDownItems.Add("Releases & Updates", null, (_, _) => OpenUrl(ReleasesUrl));
        help.DropDownItems.Add("About", null, (_, _) => MessageBox.Show(
            this,
            $"War Cabinet Desktop {_version}\nRules cow-1.0\n\n"
            + "The same web app as the GitHub Pages PWA, hosted by the Windows 11 desktop shell with "
            + "native file dialogs, backups, Windows OCR and a local data folder. No browser engine is "
            + "bundled; an optional Python backend runs only when started from the Backend menu, and "
            + "nothing leaves this PC.\n\n"
            + $"Data folder: {_dataFolder}\nBackups: {_backupsFolder}",
            "War Cabinet Desktop",
            MessageBoxButtons.OK, MessageBoxIcon.Information));

        menu.Items.AddRange(new ToolStripItem[] { file, view, backend, help });
        Controls.Add(_web);
        Controls.Add(menu);
        MainMenuStrip = menu;

        Load += async (_, _) => await InitialiseAsync();
        FormClosed += (_, _) =>
        {
            StopBackend();
            try { _staleReminderTimer?.Dispose(); } catch { /* closing */ }
            _staleReminderTimer = null;
            try { _trayIcon?.Dispose(); } catch { /* closing */ }
            _trayIcon = null;
        };
    }

    private const string ReleasesUrl = "https://github.com/jkillagen42-cell/war-cabinet-app/releases";
    private const string VirtualHost = "warcabinet.local";

    // MARK: Start

    private async Task InitialiseAsync()
    {
        try
        {
            var profileFolder = Path.Combine(_dataFolder, "WebView2");
            var environment = await CoreWebView2Environment.CreateAsync(null, profileFolder, new CoreWebView2EnvironmentOptions());
            await _web.EnsureCoreWebView2Async(environment);
            _web.CoreWebView2.Settings.AreDefaultContextMenusEnabled = false;
            _web.CoreWebView2.Settings.IsStatusBarEnabled = false;
            _web.CoreWebView2.SetVirtualHostNameToFolderMapping(
                VirtualHost, _webContent, CoreWebView2HostResourceAccessKind.Allow);
            _web.CoreWebView2.WebMessageReceived += (_, args) =>
            {
                string json;
                try { json = args.TryGetWebMessageAsString(); }
                catch { json = args.WebMessageAsJson; }
                _ = HandleMessageAsync(json);
            };
            _web.CoreWebView2.Navigate($"https://{VirtualHost}/index.html");
            if (LoadBackendConfig().AutoStart)
                _ = StartBackendAsync();
        }
        catch (Exception error)
        {
            MessageBox.Show(
                this,
                "WebView2 could not start: " + error.Message + "\n\n"
                + "Windows 11 includes the WebView2 Runtime. If it has been removed, install it free from "
                + "Microsoft: https://developer.microsoft.com/microsoft-edge/webview2/",
                "War Cabinet Desktop",
                MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    private async Task InvokePageAsync(string action)
    {
        if (_web.CoreWebView2 is null) return;
        await _web.CoreWebView2.ExecuteScriptAsync(
            $"window.warCabinetHost && window.warCabinetHost('{action}')");
    }

    // MARK: Bridge

    /// <summary>Handles one request from the shared web app and answers it.</summary>
    private async Task HandleMessageAsync(string json)
    {
        long id = 0;
        try
        {
            using var document = JsonDocument.Parse(json);
            var root = document.RootElement;
            if (root.TryGetProperty("id", out var idElement) && idElement.TryGetInt64(out var parsedId)) id = parsedId;
            var type = root.TryGetProperty("type", out var typeElement) ? typeElement.GetString() ?? "" : "";

            switch (type)
            {
                case "export":
                {
                    var suggested = root.TryGetProperty("suggestedName", out var name)
                        ? name.GetString() ?? "war-cabinet.warcabinet.json"
                        : "war-cabinet.warcabinet.json";
                    var text = root.TryGetProperty("text", out var body) ? body.GetString() ?? "" : "";
                    var saved = ExportWithDialog(suggested, text);
                    Reply(id, saved ? "true" : "false");
                    break;
                }
                case "import":
                {
                    var file = ReadTextWithDialog();
                    Reply(id, file is null ? "null" : JsonSerializer.Serialize(file));
                    break;
                }
                case "backup":
                {
                    var text = root.TryGetProperty("text", out var body) ? body.GetString() ?? "" : "";
                    Reply(id, JsonSerializer.Serialize(WriteBackup(text, "manual")));
                    break;
                }
                case "dataChanged":
                {
                    var text = root.TryGetProperty("text", out var body) ? body.GetString() ?? "" : "";
                    WriteBackup(text, "auto");
                    break;
                }
                case "restore":
                {
                    var file = RestoreWithDialog();
                    Reply(id, file is null ? "null" : JsonSerializer.Serialize(file));
                    break;
                }
                case "listBackups":
                    Reply(id, JsonSerializer.Serialize(ListBackups()));
                    break;
                case "ocr":
                {
                    var result = await ReadScreenshotWithOcrAsync();
                    Reply(id, result is null ? "null" : JsonSerializer.Serialize(result));
                    break;
                }
                case "captureWindows":
                {
                    Reply(id, JsonSerializer.Serialize(new { windows = WindowCapture.ListWindows() }));
                    break;
                }
                case "captureWindow":
                {
                    long handle = 0;
                    if (root.TryGetProperty("handle", out var handleElement) && handleElement.TryGetInt64(out var parsedHandle))
                        handle = parsedHandle;
                    Reply(id, JsonSerializer.Serialize(await WindowCapture.CaptureAsync(handle)));
                    break;
                }
                case "ocrImage":
                {
                    var dataUrl = root.TryGetProperty("dataUrl", out var dataElement) ? dataElement.GetString() ?? "" : "";
                    Reply(id, JsonSerializer.Serialize(await ReadDataUrlWithOcrAsync(dataUrl)));
                    break;
                }
                case "info":
                    Reply(id, JsonSerializer.Serialize(new
                    {
                        version = _version,
                        dataFolder = _dataFolder,
                        backupsFolder = _backupsFolder,
                    }));
                    break;
                case "openDataFolder":
                    OpenFolder(_dataFolder);
                    Reply(id, "true");
                    break;
                case "openReleases":
                {
                    var url = root.TryGetProperty("url", out var urlElement) ? urlElement.GetString() ?? "" : "";
                    if (url.StartsWith("https://", StringComparison.Ordinal)) OpenUrl(url);
                    Reply(id, "true");
                    break;
                }
                case "notify":
                {
                    var title = root.TryGetProperty("title", out var titleElement)
                        ? titleElement.GetString() ?? "War Cabinet" : "War Cabinet";
                    var message = root.TryGetProperty("message", out var messageElement)
                        ? messageElement.GetString() ?? "" : "";
                    NotifyUser(title, message);
                    Reply(id, "true");
                    break;
                }
                case "staleReminder":
                {
                    long? dueMs = null;
                    if (root.TryGetProperty("dueAt", out var dueElement)
                        && dueElement.ValueKind == JsonValueKind.Number
                        && dueElement.TryGetInt64(out var parsedDue))
                        dueMs = parsedDue;
                    var title = root.TryGetProperty("title", out var titleElement)
                        && titleElement.ValueKind == JsonValueKind.String
                        ? titleElement.GetString() ?? "" : "";
                    var message = root.TryGetProperty("message", out var messageElement)
                        && messageElement.ValueKind == JsonValueKind.String
                        ? messageElement.GetString() ?? "" : "";
                    Reply(id, JsonSerializer.Serialize(ScheduleStaleReminder(dueMs, title, message)));
                    break;
                }
                case "backend":
                {
                    if (_backendProcess is not null && _backendProcess.HasExited) StopBackend();
                    if (_backendProcess is not null && !string.IsNullOrEmpty(_backendToken))
                        Reply(id, JsonSerializer.Serialize(new { baseUrl = _backendBaseUrl, token = _backendToken }));
                    else Reply(id, "null");
                    break;
                }
                case "backendStart":
                {
                    if (_backendProcess is null || _backendProcess.HasExited)
                    {
                        var started = await StartBackendAsync();
                        if (!started)
                        {
                            ReplyError(id, string.IsNullOrWhiteSpace(_backendError)
                                ? "The Python backend could not be started." : _backendError);
                            break;
                        }
                    }
                    Reply(id, JsonSerializer.Serialize(new { baseUrl = _backendBaseUrl, token = _backendToken }));
                    break;
                }
                case "backendStop":
                    StopBackend();
                    Reply(id, "true");
                    break;
                case "environment":
                    Reply(id, await EnvironmentJsonAsync());
                    break;
                case "setupDependencies":
                {
                    var ready = await EnsureEnvironmentAsync(true);
                    var environment = await EnvironmentJsonAsync();
                    Reply(id, "{\"ok\":" + (ready ? "true" : "false")
                        + ",\"environment\":" + environment + "}");
                    UpdateBackendMenu(_backendProcess is not null && !_backendProcess.HasExited
                        ? "connected" : "offline");
                    break;
                }
                case "updatesCheck":
                    Reply(id, await CheckUpdatesJsonAsync());
                    break;
                case "updatesInstall":
                {
                    var tag = root.TryGetProperty("tag", out var tagElement)
                        ? tagElement.GetString() ?? "" : "";
                    Reply(id, await InstallUpdateJsonAsync(tag));
                    break;
                }
                default:
                    Reply(id, "null");
                    break;
            }
        }
        catch (Exception error)
        {
            ReplyError(id, error.Message);
        }
    }

    private void Reply(long id, string resultJson) =>
        _web.CoreWebView2.PostWebMessageAsJson($"{{\"id\":{id},\"result\":{resultJson}}}");

    private void ReplyError(long id, string message) =>
        _web.CoreWebView2.PostWebMessageAsJson(JsonSerializer.Serialize(new { id, error = message }));

    // MARK: Python backend sidecar

    /// <summary>Runs from the Backend menu; shows a plain message when it fails.</summary>
    private async Task ConnectBackendFromMenuAsync()
    {
        if (_backendStarting) return;
        if (_backendProcess is not null && !_backendProcess.HasExited)
        {
            MessageBox.Show(this,
                $"The Python backend is already connected.\n\n{_backendStatusItem?.Text ?? "Backend: connected"}",
                "War Cabinet Desktop", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }
        if (await StartBackendAsync()) return;
        MessageBox.Show(this,
            "The Python backend could not be started.\n\n" + (_backendError ?? "") + "\n\n"
            + "Check that Python 3 is installed (python or py -3) and that the local-war-cabinet-core folder "
            + "with lwc\\api.py is available. The loopback token stays in memory for this session only.",
            "War Cabinet Desktop", MessageBoxButtons.OK, MessageBoxIcon.Warning);
    }

    /// <summary>
    /// Starts the Python sidecar on loopback, reads its one-line port/token
    /// announcement and checks /health. The token is kept in memory only.
    /// </summary>
    private async Task<bool> StartBackendAsync()
    {
        if (_backendProcess is not null && !_backendProcess.HasExited && !string.IsNullOrEmpty(_backendToken))
            return true;
        if (_backendStarting) return false;
        _backendStarting = true;
        _backendError = "";
        _backendSourceNote = "";
        lock (_backendErrorLines) { _backendErrorLines.Clear(); }
        UpdateBackendMenu("starting");
        try
        {
            var config = LoadBackendConfig();
            var core = "";
            if (config.AutoUpdateBackend)
                core = await EnsureBackendSourceAsync(config);
            if (string.IsNullOrWhiteSpace(core))
                core = ResolveCoreFolder(config.Core, allowPicker: false);
            if (string.IsNullOrWhiteSpace(core) && !config.AutoUpdateBackend)
                core = ResolveCoreFolder(config.Core, allowPicker: true);
            if (string.IsNullOrWhiteSpace(core))
            {
                if (string.IsNullOrWhiteSpace(_backendError))
                    _backendError = string.IsNullOrWhiteSpace(_backendSourceNote)
                        ? "The local-war-cabinet-core folder was not chosen."
                        : _backendSourceNote;
                return false;
            }
            var pythonData = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "LocalWarCabinet");
            Directory.CreateDirectory(pythonData);
            if (!await EnsureEnvironmentAsync(true))
            {
                _backendError = string.IsNullOrWhiteSpace(_environmentNote)
                    ? "The Python backend dependencies are not ready." : _environmentNote;
                return false;
            }
            var pythonCandidates = new List<(string File, string Prefix)>();
            if (!string.IsNullOrWhiteSpace(_pythonFile))
                pythonCandidates.Add((_pythonFile, _pythonPrefix));
            if (pythonCandidates.Count == 0)
            {
                pythonCandidates.Add(("python", ""));
                pythonCandidates.Add(("py", "-3"));
            }
            var coreCandidates = new List<string>();
            if (!string.IsNullOrWhiteSpace(core)) coreCandidates.Add(core);
            foreach (var installed in InstalledBackendFolders())
            {
                if (!coreCandidates.Any(item => string.Equals(
                        Path.GetFullPath(item), Path.GetFullPath(installed),
                        StringComparison.OrdinalIgnoreCase)))
                    coreCandidates.Add(installed);
            }
            var attempts = new List<(string File, string Prefix, string Core)>();
            foreach (var coreCandidate in coreCandidates)
                foreach (var candidate in pythonCandidates)
                    attempts.Add((candidate.File, candidate.Prefix, coreCandidate));
            var lastError = "";
            foreach (var candidate in attempts)
            {
                Process? process = null;
                try
                {
                    var arguments = (candidate.Prefix.Length > 0 ? candidate.Prefix + " " : "") + "-m lwc.api --port 0";
                    var info = new ProcessStartInfo
                    {
                        FileName = candidate.File,
                        Arguments = arguments,
                        WorkingDirectory = candidate.Core,
                        UseShellExecute = false,
                        CreateNoWindow = true,
                        RedirectStandardOutput = true,
                        RedirectStandardError = true,
                    };
                    info.Environment["LWC_DATA_DIR"] = pythonData;
                    info.Environment["PYTHONUNBUFFERED"] = "1";
                    info.Environment["PYTHONIOENCODING"] = "utf-8";
                    if (!string.IsNullOrWhiteSpace(_tesseractPath))
                        info.Environment["LWC_TESSERACT_CMD"] = _tesseractPath;
                    var child = new Process { StartInfo = info };
                    process = child;
                    child.ErrorDataReceived += (_, args) =>
                    {
                        if (string.IsNullOrWhiteSpace(args.Data)) return;
                        lock (_backendErrorLines)
                        {
                            _backendErrorLines.Enqueue(args.Data!.Trim());
                            while (_backendErrorLines.Count > 8) _backendErrorLines.Dequeue();
                        }
                    };
                    if (!child.Start())
                    {
                        lastError = $"{candidate.File} did not start.";
                        TryKill(child);
                        process = null;
                        continue;
                    }
                    child.BeginErrorReadLine();
                    var lineTask = Task.Run(() => child.StandardOutput.ReadLine());
                    var completed = await Task.WhenAny(lineTask, Task.Delay(20000));
                    if (completed != lineTask)
                    {
                        lastError = $"{candidate.File} did not announce the local API within 20 seconds.";
                        TryKill(process);
                        process = null;
                        continue;
                    }
                    var line = await lineTask;
                    if (string.IsNullOrWhiteSpace(line))
                    {
                        lastError = $"{candidate.File} exited before the local API announced itself.";
                        TryKill(process);
                        process = null;
                        continue;
                    }
                    var port = 0;
                    var token = "";
                    using (var document = JsonDocument.Parse(line!))
                    {
                        if (document.RootElement.TryGetProperty("port", out var portElement))
                            portElement.TryGetInt32(out port);
                        if (document.RootElement.TryGetProperty("token", out var tokenElement))
                            token = tokenElement.GetString() ?? "";
                    }
                    if (port <= 0 || token.Length == 0)
                    {
                        lastError = "The Python backend did not announce a port and token.";
                        TryKill(process);
                        process = null;
                        continue;
                    }
                    var baseUrl = $"http://127.0.0.1:{port}";
                    var healthJson = await FetchBackendHealthAsync(baseUrl, token);
                    if (healthJson is null)
                    {
                        lastError = "The Python backend started but /health did not answer.";
                        TryKill(process);
                        process = null;
                        continue;
                    }
                    var compatible = true;
                    using (var healthDocument = JsonDocument.Parse(healthJson))
                    {
                        var root = healthDocument.RootElement;
                        _backendVersion = root.TryGetProperty("version", out var version)
                            ? version.GetString() ?? "?" : "?";
                        _backendRuleset = root.TryGetProperty("ruleset", out var ruleset)
                            && ruleset.ValueKind == JsonValueKind.Object
                            && ruleset.TryGetProperty("id", out var rulesetId)
                            ? rulesetId.GetString() ?? "?" : "?";
                        var apiVersion = root.TryGetProperty("apiVersion", out var apiElement)
                            ? apiElement.GetString() ?? "" : "";
                        var backendVersionCompatible = CompareVersions(
                            _backendVersion, MinimumBackendVersion) >= 0;
                        var apiVersionCompatible = string.Equals(
                            apiVersion, BackendApiVersion, StringComparison.Ordinal);
                        if (!backendVersionCompatible || !apiVersionCompatible)
                        {
                            compatible = false;
                            lastError = $"Incompatible Python backend: package {_backendVersion}, API "
                                + $"{(string.IsNullOrWhiteSpace(apiVersion) ? "missing" : apiVersion)}. "
                                + $"This desktop requires backend >= {MinimumBackendVersion} and API "
                                + $"{BackendApiVersion}; use Backend → Install / update backend automatically.";
                        }
                    }
                    if (!compatible)
                    {
                        TryKill(process);
                        process = null;
                        continue;
                    }
                    _backendProcess = process;
                    _backendBaseUrl = baseUrl;
                    _backendToken = token;
                    _activeBackendCore = candidate.Core;
                    _backendError = "";
                    UpdateBackendMenu("connected");
                    await InvokePageAsync("backendReady");
                    return true;
                }
                catch (Exception error)
                {
                    lastError = error.Message;
                    if (process is not null) TryKill(process);
                }
            }
            var detail = lastError;
            lock (_backendErrorLines)
            {
                if (_backendErrorLines.Count > 0)
                {
                    detail += " " + string.Join(" ",
                        _backendErrorLines.Skip(Math.Max(0, _backendErrorLines.Count - 4)));
                }
            }
            _backendError = string.IsNullOrWhiteSpace(detail)
                ? "The Python backend could not be started." : detail;
            return false;
        }
        finally
        {
            _backendStarting = false;
            UpdateBackendMenu(_backendProcess is not null && !_backendProcess.HasExited
                && _backendToken.Length > 0 ? "connected" : "offline");
        }
    }

    private static async Task<string?> FetchBackendHealthAsync(string baseUrl, string token)
    {
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, baseUrl + "/health");
            request.Headers.Add("X-LWC-Token", token);
            using var response = await HealthClient.SendAsync(request);
            if (!response.IsSuccessStatusCode) return null;
            return await response.Content.ReadAsStringAsync();
        }
        catch
        {
            return null;
        }
    }

    private void StopBackend()
    {
        var process = _backendProcess;
        _backendProcess = null;
        _backendBaseUrl = "";
        _backendToken = "";
        _backendVersion = "";
        _backendRuleset = "";
        if (process is not null) TryKill(process);
        UpdateBackendMenu("offline");
    }

    private static void TryKill(Process process)
    {
        try { if (!process.HasExited) process.Kill(entireProcessTree: true); } catch { /* already gone */ }
        try { process.Dispose(); } catch { /* nothing else to do */ }
    }

    private void UpdateBackendMenu(string state)
    {
        void Apply()
        {
            if (_backendStatusItem is null || _connectBackendItem is null || _disconnectBackendItem is null) return;
            if (state == "preparing")
            {
                _backendStatusItem.Text = "Backend: preparing Python and OCR dependencies...";
                _connectBackendItem.Enabled = false;
                _disconnectBackendItem.Enabled = false;
            }
            else if (state == "starting")
            {
                _backendStatusItem.Text = "Backend: starting the Python sidecar...";
                _connectBackendItem.Enabled = false;
                _disconnectBackendItem.Enabled = false;
            }
            else if (state == "connected")
            {
                _backendStatusItem.Text = $"Backend: connected ({_backendVersion}, {_backendRuleset})";
                _connectBackendItem.Enabled = false;
                _disconnectBackendItem.Enabled = true;
            }
            else
            {
                _backendStatusItem.Text = "Backend: Offline preview";
                _connectBackendItem.Enabled = true;
                _disconnectBackendItem.Enabled = false;
            }
        }
        if (!IsHandleCreated) return;
        if (InvokeRequired) BeginInvoke((Action)Apply); else Apply();
    }

    private string ResolveCoreFolder(string configured, bool allowPicker = true)
    {
        var candidates = new List<string>();
        if (!string.IsNullOrWhiteSpace(configured)) candidates.Add(configured!);
        var env = Environment.GetEnvironmentVariable("LWC_CORE");
        if (!string.IsNullOrWhiteSpace(env)) candidates.Add(env!);
        candidates.Add(Path.Combine(AppContext.BaseDirectory, "local-war-cabinet-core"));
        candidates.Add(Path.Combine(Environment.CurrentDirectory, "local-war-cabinet-core"));
        candidates.AddRange(InstalledBackendFolders());
        foreach (var candidate in candidates)
        {
            try
            {
                var full = Path.GetFullPath(candidate);
                if (File.Exists(Path.Combine(full, "lwc", "api.py"))) return full;
            }
            catch
            {
                // try the next location
            }
        }
        if (!allowPicker) return "";
        using var dialog = new FolderBrowserDialog
        {
            Description = "Choose the local-war-cabinet-core folder (it contains lwc\\api.py).",
            ShowNewFolderButton = false,
        };
        if (dialog.ShowDialog(this) != DialogResult.OK) return "";
        var picked = dialog.SelectedPath;
        if (!File.Exists(Path.Combine(picked, "lwc", "api.py")))
        {
            _backendError = "That folder does not contain lwc\\api.py. Choose the local-war-cabinet-core repository folder.";
            return "";
        }
        var current = LoadBackendConfig();
        current.Core = picked;
        SaveBackendConfig(current);
        return picked;
    }

    private BackendConfig LoadBackendConfig()
    {
        try
        {
            var path = Path.Combine(_dataFolder, "backend.json");
            if (!File.Exists(path)) return new BackendConfig();
            using var document = JsonDocument.Parse(File.ReadAllText(path));
            var root = document.RootElement;
            var config = new BackendConfig();
            var removeLegacyPlaintextToken = root.TryGetProperty("updatesToken", out _);
            var migrateDefaultReleaseRepo = false;
            if (root.TryGetProperty("python", out var pythonElement))
                config.Python = pythonElement.GetString() ?? "";
            if (root.TryGetProperty("core", out var coreElement))
                config.Core = coreElement.GetString() ?? "";
            if (root.TryGetProperty("autoStart", out var autoElement))
                config.AutoStart = autoElement.ValueKind == JsonValueKind.True;
            if (root.TryGetProperty("autoUpdateBackend", out var updateBackendElement))
                config.AutoUpdateBackend = updateBackendElement.ValueKind != JsonValueKind.False;
            if (root.TryGetProperty("releasesRepo", out var repoElement))
                config.ReleasesRepo = repoElement.GetString() ?? DefaultReleasesRepo;
            if (root.TryGetProperty("backendRepo", out var backendRepoElement))
                config.BackendRepo = backendRepoElement.GetString() ?? DefaultBackendRepo;
            if (string.IsNullOrWhiteSpace(config.ReleasesRepo))
                config.ReleasesRepo = DefaultReleasesRepo;
            else if (string.Equals(config.ReleasesRepo, PreviousDefaultReleasesRepo,
                         StringComparison.OrdinalIgnoreCase))
            {
                config.ReleasesRepo = DefaultReleasesRepo;
                migrateDefaultReleaseRepo = true;
            }
            if (string.IsNullOrWhiteSpace(config.BackendRepo))
                config.BackendRepo = DefaultBackendRepo;
            if (removeLegacyPlaintextToken || migrateDefaultReleaseRepo) SaveBackendConfig(config);
            return config;
        }
        catch
        {
            return new BackendConfig();
        }
    }

    private void SaveBackendConfig(BackendConfig config)
    {
        try
        {
            Directory.CreateDirectory(_dataFolder);
            var path = Path.Combine(_dataFolder, "backend.json");
            File.WriteAllText(path, JsonSerializer.Serialize(config,
                new JsonSerializerOptions { WriteIndented = true, PropertyNamingPolicy = JsonNamingPolicy.CamelCase }));
        }
        catch
        {
            // the settings still work for this session
        }
    }

    // MARK: Automatic Python backend installation and recovery

    private static string InstalledBackendRoot() =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "LocalWarCabinet", "backend");

    private static string BackendFolderVersion(string folder)
    {
        try
        {
            var marker = Path.Combine(folder, "version.txt");
            if (File.Exists(marker))
            {
                var marked = VersionFromText(File.ReadAllText(marker));
                if (!string.IsNullOrWhiteSpace(marked)) return marked!;
            }
            return VersionFromText(Path.GetFileName(folder)) ?? "";
        }
        catch
        {
            return "";
        }
    }

    private List<string> InstalledBackendFolders()
    {
        var root = InstalledBackendRoot();
        var folders = new List<string>();
        try
        {
            if (!Directory.Exists(root)) return folders;
            foreach (var folder in Directory.EnumerateDirectories(root))
            {
                if (Path.GetFileName(folder).StartsWith(".", StringComparison.Ordinal)) continue;
                if (!File.Exists(Path.Combine(folder, "lwc", "api.py"))) continue;
                folders.Add(folder);
            }
        }
        catch
        {
            return folders;
        }
        folders.Sort((left, right) => CompareVersions(
            BackendFolderVersion(right), BackendFolderVersion(left)));
        return folders;
    }

    private async Task<string> GithubTokenAsync()
    {
        foreach (var name in new[] { "GITHUB_TOKEN", "GH_TOKEN" })
        {
            var value = Environment.GetEnvironmentVariable(name);
            if (!string.IsNullOrWhiteSpace(value)) return value!.Trim();
        }
        try
        {
            var (code, stdout, _stderr) = await RunToolAsync("gh", "auth token", 15000);
            if (code == 0 && !string.IsNullOrWhiteSpace(stdout))
                return stdout.Trim().Split('\n')[0].Trim();
        }
        catch
        {
            // gh is optional
        }
        return await GitCredentialTokenAsync();
    }

    private static async Task<string> GitCredentialTokenAsync()
    {
        try
        {
            var info = new ProcessStartInfo
            {
                FileName = "git",
                Arguments = "credential fill",
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            };
            info.Environment["GIT_TERMINAL_PROMPT"] = "0";
            using var process = new Process { StartInfo = info };
            if (!process.Start()) return "";
            await process.StandardInput.WriteAsync("protocol=https\nhost=github.com\n\n");
            process.StandardInput.Close();
            var stdoutTask = process.StandardOutput.ReadToEndAsync();
            var stderrTask = process.StandardError.ReadToEndAsync();
            using var cancellation = new CancellationTokenSource(15000);
            try
            {
                await process.WaitForExitAsync(cancellation.Token);
            }
            catch (OperationCanceledException)
            {
                TryKill(process);
                return "";
            }
            var stdout = await stdoutTask;
            await stderrTask;
            foreach (var line in stdout.Split('\n'))
            {
                var trimmed = line.Trim();
                if (trimmed.StartsWith("password=", StringComparison.Ordinal))
                    return trimmed.Substring(9).Trim();
            }
        }
        catch
        {
            // no stored Git credential is available
        }
        return "";
    }

    /// <summary>
    /// Selects the newest compatible private backend release, verifies its SHA-256
    /// checksum and installs it under %LOCALAPPDATA%\LocalWarCabinet\backend.
    /// On any failure the previously installed version is kept and returned.
    /// </summary>
    private async Task<string> EnsureBackendSourceAsync(BackendConfig config)
    {
        var installed = InstalledBackendFolders();
        var installedLatest = installed.FirstOrDefault() ?? "";
        var repo = string.IsNullOrWhiteSpace(config.BackendRepo)
            ? DefaultBackendRepo : config.BackendRepo.Trim();
        var token = await GithubTokenAsync();
        if (string.IsNullOrWhiteSpace(token))
        {
            _backendSourceNote = "No GitHub credential was found for the private backend repository. "
                + "Sign in with GitHub CLI (gh auth login), use GITHUB_TOKEN/GH_TOKEN, or sign in with Git Credential Manager.";
            return installedLatest;
        }
        var (ok, body, error) = await GithubGetAsync(
            $"https://api.github.com/repos/{repo}/releases?per_page=20", token);
        if (!ok)
        {
            _backendSourceNote = "The backend release list could not be read: " + error
                + (string.IsNullOrWhiteSpace(installedLatest) ? "" : " Using the installed backend.");
            return installedLatest;
        }
        var candidates = new List<(string Version, string Tag, string ZipName, string ZipUrl,
            string Digest, string SumsUrl)>();
        try
        {
            using var document = JsonDocument.Parse(body);
            if (document.RootElement.ValueKind != JsonValueKind.Array)
            {
                _backendSourceNote = "GitHub returned an unexpected backend release list.";
                return installedLatest;
            }
            foreach (var release in document.RootElement.EnumerateArray())
            {
                if (release.TryGetProperty("draft", out var draft) && draft.GetBoolean()) continue;
                var tag = release.TryGetProperty("tag_name", out var tagElement)
                    ? tagElement.GetString() ?? "" : "";
                var assets = new List<(string Name, string Url, string Digest)>();
                if (release.TryGetProperty("assets", out var assetsElement)
                    && assetsElement.ValueKind == JsonValueKind.Array)
                {
                    foreach (var asset in assetsElement.EnumerateArray())
                    {
                        assets.Add((
                            asset.TryGetProperty("name", out var nameProperty)
                                ? nameProperty.GetString() ?? "" : "",
                            asset.TryGetProperty("browser_download_url", out var urlProperty)
                                ? urlProperty.GetString() ?? "" : "",
                            asset.TryGetProperty("digest", out var digestProperty)
                                ? digestProperty.GetString() ?? "" : ""));
                    }
                }
                var zip = assets.FirstOrDefault(asset =>
                    asset.Name.StartsWith("war-cabinet-backend-", StringComparison.OrdinalIgnoreCase)
                    && asset.Name.EndsWith(".zip", StringComparison.OrdinalIgnoreCase));
                if (string.IsNullOrWhiteSpace(zip.Name) || string.IsNullOrWhiteSpace(zip.Url)) continue;
                var version = VersionFromText(tag) ?? VersionFromText(zip.Name) ?? "";
                if (string.IsNullOrWhiteSpace(version)
                    || CompareVersions(version, MinimumBackendVersion) < 0) continue;
                var sums = assets.FirstOrDefault(asset =>
                    asset.Name.Equals("SHA256SUMS.txt", StringComparison.OrdinalIgnoreCase));
                candidates.Add((version, tag, zip.Name, zip.Url, zip.Digest, sums.Url));
            }
        }
        catch (Exception parseError)
        {
            _backendSourceNote = "The backend release list could not be read: " + parseError.Message
                + (string.IsNullOrWhiteSpace(installedLatest) ? "" : ". Using the installed backend.");
            return installedLatest;
        }
        var chosen = candidates
            .OrderByDescending(item => item.Version, Comparer<string>.Create(CompareVersions))
            .FirstOrDefault();
        if (string.IsNullOrWhiteSpace(chosen.Version))
        {
            _backendSourceNote = "No compatible backend runtime (version "
                + MinimumBackendVersion + " or newer) was found in the private repository.";
            return installedLatest;
        }
        if (!string.IsNullOrWhiteSpace(installedLatest)
            && CompareVersions(BackendFolderVersion(installedLatest), chosen.Version) >= 0)
        {
            _backendSourceNote = $"Using installed backend {BackendFolderVersion(installedLatest)}.";
            return installedLatest;
        }
        if (!config.AutoUpdateBackend) return installedLatest;
        try
        {
            string? expected = null;
            if (!string.IsNullOrWhiteSpace(chosen.Digest)
                && chosen.Digest.StartsWith("sha256:", StringComparison.OrdinalIgnoreCase))
                expected = chosen.Digest.Substring(7).Trim().ToLowerInvariant();
            if (string.IsNullOrWhiteSpace(expected) && !string.IsNullOrWhiteSpace(chosen.SumsUrl))
            {
                var sums = await FetchTextAsync(chosen.SumsUrl, token);
                if (sums is not null)
                {
                    foreach (var line in sums.Split('\n'))
                    {
                        var parts = line.Trim().Split(new[] { ' ', '\t' },
                            StringSplitOptions.RemoveEmptyEntries);
                        if (parts.Length >= 2
                            && parts[1].TrimStart('*').Equals(chosen.ZipName,
                                StringComparison.OrdinalIgnoreCase))
                        {
                            expected = parts[0].ToLowerInvariant();
                            break;
                        }
                    }
                }
            }
            if (expected is null || expected.Length != 64)
            {
                _backendSourceNote = "The backend release has no published SHA-256 checksum; keeping "
                    + (string.IsNullOrWhiteSpace(installedLatest)
                        ? "the automatic install off." : "the installed backend.");
                return installedLatest;
            }
            var bytes = await DownloadBytesAsync(chosen.ZipUrl, token);
            if (bytes is null)
            {
                _backendSourceNote = "The backend runtime could not be downloaded from the private repository.";
                return installedLatest;
            }
            var actual = Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
            if (!string.Equals(actual, expected, StringComparison.OrdinalIgnoreCase))
            {
                _backendSourceNote = "The backend runtime checksum did not match; nothing was replaced.";
                return installedLatest;
            }
            var root = InstalledBackendRoot();
            Directory.CreateDirectory(root);
            var target = Path.Combine(root, chosen.Version);
            if (File.Exists(Path.Combine(target, "lwc", "api.py"))) return target;
            var temporaryZip = Path.Combine(Path.GetTempPath(),
                $"war-cabinet-backend-{Guid.NewGuid():N}.zip");
            var temporaryFolder = Path.Combine(root, $".install-{Guid.NewGuid():N}");
            try
            {
                await File.WriteAllBytesAsync(temporaryZip, bytes);
                Directory.CreateDirectory(temporaryFolder);
                ZipFile.ExtractToDirectory(temporaryZip, temporaryFolder);
                var extracted = temporaryFolder;
                if (!File.Exists(Path.Combine(extracted, "lwc", "api.py")))
                {
                    extracted = "";
                    foreach (var folder in Directory.EnumerateDirectories(temporaryFolder))
                    {
                        if (File.Exists(Path.Combine(folder, "lwc", "api.py")))
                        {
                            extracted = folder;
                            break;
                        }
                    }
                }
                if (string.IsNullOrWhiteSpace(extracted))
                    throw new InvalidOperationException("The archive does not contain lwc\\api.py.");
                if (Directory.Exists(target)) Directory.Delete(target, true);
                Directory.Move(extracted, target);
                File.WriteAllText(Path.Combine(target, "version.txt"), chosen.Version);
                foreach (var old in InstalledBackendFolders().Skip(4))
                {
                    try { Directory.Delete(old, true); } catch { /* keep for recovery */ }
                }
                _backendSourceNote = $"Backend {chosen.Version} installed and verified "
                    + $"(SHA-256 {actual.Substring(0, 12)}…).";
                return target;
            }
            finally
            {
                try { if (File.Exists(temporaryZip)) File.Delete(temporaryZip); } catch { /* cleanup */ }
                try { if (Directory.Exists(temporaryFolder)) Directory.Delete(temporaryFolder, true); }
                catch { /* cleanup */ }
            }
        }
        catch (Exception installError)
        {
            _backendSourceNote = "Automatic backend installation failed: " + installError.Message
                + (string.IsNullOrWhiteSpace(installedLatest) ? "" : ". Using the installed backend.");
            return installedLatest;
        }
    }

    // MARK: Dependencies, environment and updates

    private void ToggleAutoStart()
    {
        var config = LoadBackendConfig();
        config.AutoStart = _autoStartBackendItem?.Checked ?? false;
        SaveBackendConfig(config);
        if (config.AutoStart && (_backendProcess is null || _backendProcess.HasExited))
            _ = StartBackendAsync();
    }

    private void NotifyUser(string title, string message)
    {
        try
        {
            _trayIcon ??= new NotifyIcon
            {
                Icon = SystemIcons.Information,
                Text = "War Cabinet",
                Visible = true,
            };
            _trayIcon.BalloonTipTitle = string.IsNullOrWhiteSpace(title) ? "War Cabinet" : title;
            _trayIcon.BalloonTipText = string.IsNullOrWhiteSpace(message) ? "War Cabinet update." : message;
            _trayIcon.ShowBalloonTip(5000);
        }
        catch
        {
            // Notifications are best effort; the web app also shows a toast.
        }
    }

    // MARK: Stale-intelligence reminder

    /// <summary>Where the last reminded collection is remembered, beside the backups.</summary>
    private string StaleReminderStateFile => Path.Combine(_dataFolder, "reminder.json");

    /// <summary>
    /// Schedules the stale-intelligence reminder for <paramref name="dueMs"/>, or
    /// clears it when there is nothing to schedule. A round's collection is
    /// reminded once: asking again for the same moment does not notify twice.
    /// </summary>
    private object ScheduleStaleReminder(long? dueMs, string title, string message)
    {
        try { _staleReminderTimer?.Dispose(); } catch { /* replacing */ }
        _staleReminderTimer = null;
        _staleReminderDueMs = 0;
        _staleReminderTitle = "";
        _staleReminderMessage = "";

        if (dueMs is null || dueMs <= 0 || string.IsNullOrWhiteSpace(title))
            return new { scheduled = false };

        if (LoadLastRemindedDueMs() == dueMs.Value)
            return new { scheduled = false, reminded = true };

        // A reminder that is already due waits a moment so the window is up
        // before it shows; anything further out waits for its moment.
        var delay = Math.Max(2000, dueMs.Value - DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
        _staleReminderDueMs = dueMs.Value;
        _staleReminderTitle = title;
        _staleReminderMessage = message;
        _staleReminderTimer = new System.Threading.Timer(
            _ => FireStaleReminder(),
            null,
            TimeSpan.FromMilliseconds(delay),
            Timeout.InfiniteTimeSpan);
        return new
        {
            scheduled = true,
            dueAt = DateTimeOffset.FromUnixTimeMilliseconds(dueMs.Value).UtcDateTime.ToString("o"),
        };
    }

    private void FireStaleReminder()
    {
        try
        {
            if (IsDisposed || !IsHandleCreated)
            {
                // No window to show it on: drop it rather than hold a dead timer.
                try { _staleReminderTimer?.Dispose(); } catch { /* closing */ }
                _staleReminderTimer = null;
                return;
            }
            BeginInvoke(new Action(ShowStaleReminder));
        }
        catch
        {
            // The form is closing; nothing to show.
        }
    }

    private void ShowStaleReminder()
    {
        if (IsDisposed) return;
        var dueMs = _staleReminderDueMs;
        var title = _staleReminderTitle;
        var message = _staleReminderMessage;
        try { _staleReminderTimer?.Dispose(); } catch { /* one shot */ }
        _staleReminderTimer = null;
        if (dueMs == 0 || string.IsNullOrWhiteSpace(title)) return;
        SaveLastRemindedDueMs(dueMs);
        NotifyUser(title, message);
    }

    /// <summary>The stale moment of the last collection that was already reminded.</summary>
    private long LoadLastRemindedDueMs()
    {
        if (_staleReminderStateLoaded) return _staleReminderNotifiedFor;
        _staleReminderStateLoaded = true;
        try
        {
            if (!File.Exists(StaleReminderStateFile)) return _staleReminderNotifiedFor;
            using var document = JsonDocument.Parse(File.ReadAllText(StaleReminderStateFile));
            if (document.RootElement.TryGetProperty("lastRemindedDueAtMs", out var value)
                && value.TryGetInt64(out var ms))
                _staleReminderNotifiedFor = ms;
        }
        catch
        {
            // A missing or unreadable marker only means nothing was reminded yet.
        }
        return _staleReminderNotifiedFor;
    }

    private void SaveLastRemindedDueMs(long dueMs)
    {
        _staleReminderNotifiedFor = dueMs;
        _staleReminderStateLoaded = true;
        try
        {
            File.WriteAllText(StaleReminderStateFile,
                JsonSerializer.Serialize(new { lastRemindedDueAtMs = dueMs }));
        }
        catch
        {
            // Losing the marker would only mean one repeat reminder after a restart.
        }
    }

    private async Task PrepareBackendFromMenuAsync()
    {
        if (_backendStarting) return;
        var config = LoadBackendConfig();
        _backendSourceNote = "";
        var core = await EnsureBackendSourceAsync(config);
        if (string.IsNullOrWhiteSpace(core))
            core = ResolveCoreFolder(config.Core, allowPicker: true);
        if (string.IsNullOrWhiteSpace(core))
        {
            var detail = string.IsNullOrWhiteSpace(_backendSourceNote)
                ? _backendError : _backendSourceNote;
            MessageBox.Show(this,
                "The Python backend could not be installed automatically.\n\n" + detail + "\n\n"
                + "Sign in with GitHub CLI (gh auth login), use GITHUB_TOKEN/GH_TOKEN, or sign in with Git Credential Manager, "
                + "then try again. A local core folder can still be chosen as a recovery option.",
                "War Cabinet Desktop", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return;
        }
        _activeBackendCore = core;
        await EnsureEnvironmentAsync(true);
        MessageBox.Show(this,
            "Backend is ready.\n\n"
            + (string.IsNullOrWhiteSpace(_backendSourceNote) ? "" : _backendSourceNote + "\n\n")
            + "Use Connect backend or Start backend with War Cabinet to run it.",
            "War Cabinet Desktop", MessageBoxButtons.OK, MessageBoxIcon.Information);
        UpdateBackendMenu(_backendProcess is not null && !_backendProcess.HasExited
            ? "connected" : "offline");
    }

    private async Task InstallDependenciesFromMenuAsync()
    {
        if (_backendStarting) return;
        var ready = await EnsureEnvironmentAsync(true);
        _ = await EnvironmentJsonAsync();
        var message = ready
            ? $"Backend dependencies are ready.\n\nPython: {_pythonVersion}\nTesseract OCR: {(_tesseractPath.Length > 0 ? _tesseractPath : "not found — install Tesseract-OCR for OCR")}"
            : $"Backend dependencies are not ready.\n\n{_environmentNote}";
        MessageBox.Show(this, message, "War Cabinet Desktop", MessageBoxButtons.OK,
            ready ? MessageBoxIcon.Information : MessageBoxIcon.Warning);
        UpdateBackendMenu(_backendProcess is not null && !_backendProcess.HasExited
            ? "connected" : "offline");
    }

    private static string FindWinget()
    {
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        var candidate = Path.Combine(local, "Microsoft", "WindowsApps", "winget.exe");
        return File.Exists(candidate) ? candidate : "winget";
    }

    private static string FindTesseract()
    {
        var candidates = new List<string>();
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        candidates.Add(Path.Combine(local, "Programs", "Tesseract-OCR", "tesseract.exe"));
        candidates.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
            "Tesseract-OCR", "tesseract.exe"));
        candidates.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),
            "Tesseract-OCR", "tesseract.exe"));
        foreach (var candidate in candidates)
        {
            if (File.Exists(candidate)) return candidate;
        }
        var pathVariable = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (var folder in pathVariable.Split(Path.PathSeparator))
        {
            try
            {
                var trimmed = folder.Trim().Trim('"');
                if (trimmed.Length == 0) continue;
                var candidate = Path.Combine(trimmed, "tesseract.exe");
                if (File.Exists(candidate)) return candidate;
            }
            catch
            {
                // try the next PATH entry
            }
        }
        return "";
    }

    private async Task<bool> ResolvePythonAsync()
    {
        if (!string.IsNullOrWhiteSpace(_pythonFile)) return true;
        var config = LoadBackendConfig();
        var candidates = new List<(string File, string Prefix)>();
        if (!string.IsNullOrWhiteSpace(config.Python)) candidates.Add((config.Python!, ""));
        candidates.Add(("python", ""));
        candidates.Add(("py", "-3"));
        foreach (var candidate in candidates)
        {
            var prefix = candidate.Prefix.Length > 0 ? candidate.Prefix + " " : "";
            var (code, stdout, _stderr) = await RunToolAsync(candidate.File,
                $"{prefix}-c \"import sys; print(sys.version.split()[0])\"", 15000);
            if (code == 0 && !string.IsNullOrWhiteSpace(stdout))
            {
                _pythonFile = candidate.File;
                _pythonPrefix = candidate.Prefix;
                _pythonVersion = stdout.Trim().Split('\n')[0].Trim();
                return true;
            }
        }
        _pythonFile = "";
        _pythonPrefix = "";
        _pythonVersion = "";
        return false;
    }

    private async Task<bool> CheckModuleAsync(string module)
    {
        if (string.IsNullOrWhiteSpace(_pythonFile)) return false;
        var prefix = _pythonPrefix.Length > 0 ? _pythonPrefix + " " : "";
        var (code, _stdout, _stderr) = await RunToolAsync(_pythonFile,
            $"{prefix}-c \"import {module}\"", 20000);
        return code == 0;
    }

    /// <summary>
    /// Makes sure Python, pillow/pytesseract and (when possible) Tesseract OCR exist.
    /// Installs only what is missing, through pip and winget, when allowInstall is true.
    /// </summary>
    private async Task<bool> EnsureEnvironmentAsync(bool allowInstall)
    {
        _environmentNote = "";
        if (!await ResolvePythonAsync())
        {
            if (allowInstall)
            {
                UpdateBackendMenu("preparing");
                var winget = FindWinget();
                var (code, stdout, stderr) = await RunToolAsync(winget,
                    "install -e --id Python.Python.3.12 --scope user --silent --accept-package-agreements --accept-source-agreements --disable-interactivity",
                    900000);
                await ResolvePythonAsync();
                if (string.IsNullOrWhiteSpace(_pythonFile))
                    _environmentNote = "Python 3 could not be installed automatically. "
                        + TrimDetail(stderr, stdout);
            }
            if (string.IsNullOrWhiteSpace(_pythonFile))
            {
                if (string.IsNullOrWhiteSpace(_environmentNote))
                    _environmentNote = "Python 3 was not found (python or py -3).";
                _environmentReady = false;
                return false;
            }
        }
        var pillow = await CheckModuleAsync("PIL");
        var pytesseract = await CheckModuleAsync("pytesseract");
        if (!(pillow && pytesseract))
        {
            if (allowInstall)
            {
                UpdateBackendMenu("preparing");
                var prefix = _pythonPrefix.Length > 0 ? _pythonPrefix + " " : "";
                var (code, stdout, stderr) = await RunToolAsync(_pythonFile,
                    $"{prefix}-m pip install --user --disable-pip-version-check --quiet pillow pytesseract",
                    600000);
                pillow = await CheckModuleAsync("PIL");
                pytesseract = await CheckModuleAsync("pytesseract");
                if (!(pillow && pytesseract))
                    _environmentNote = "pillow and pytesseract could not be installed. "
                        + TrimDetail(stderr, stdout);
            }
            else if (string.IsNullOrWhiteSpace(_environmentNote))
            {
                _environmentNote = "The Python packages pillow and pytesseract are not installed.";
            }
        }
        _packagesReady = pillow && pytesseract;
        if (!_packagesReady)
        {
            _environmentReady = false;
            return false;
        }
        var tesseract = FindTesseract();
        if (string.IsNullOrWhiteSpace(tesseract) && allowInstall && !_tesseractInstallTried)
        {
            _tesseractInstallTried = true;
            UpdateBackendMenu("preparing");
            var winget = FindWinget();
            await RunToolAsync(winget,
                "install -e --id UB-Mannheim.TesseractOCR --silent --accept-package-agreements --accept-source-agreements --disable-interactivity",
                900000);
            tesseract = FindTesseract();
        }
        _tesseractPath = tesseract;
        if (string.IsNullOrWhiteSpace(_tesseractPath))
            _environmentNote = "Tesseract OCR was not found; LiveRecon OCR needs it. "
                + "Install Tesseract-OCR (UB-Mannheim.TesseractOCR) and reconnect.";
        _environmentReady = true;
        return true;
    }

    private async Task<string> EnvironmentJsonAsync()
    {
        var pythonFound = await ResolvePythonAsync();
        var pillow = pythonFound && await CheckModuleAsync("PIL");
        var pytesseract = pythonFound && await CheckModuleAsync("pytesseract");
        _packagesReady = pillow && pytesseract;
        var tesseract = FindTesseract();
        _tesseractPath = tesseract;
        _environmentReady = pythonFound && _packagesReady;
        if (!pythonFound)
            _environmentNote = "Python 3 was not found (python or py -3).";
        else if (!_packagesReady)
            _environmentNote = "The Python packages pillow and pytesseract are not installed.";
        else if (string.IsNullOrWhiteSpace(tesseract))
            _environmentNote = "Tesseract OCR was not found; LiveRecon OCR needs it. "
                + "Install Tesseract-OCR (UB-Mannheim.TesseractOCR) and reconnect.";
        else
            _environmentNote = "";
        return JsonSerializer.Serialize(new
        {
            python = new
            {
                found = pythonFound, file = _pythonFile, prefix = _pythonPrefix,
                version = _pythonVersion,
            },
            packages = new { pillow, pytesseract, ready = _packagesReady },
            tesseract = new { found = !string.IsNullOrWhiteSpace(tesseract), path = tesseract },
            note = _environmentNote,
            sourceNote = _backendSourceNote,
            autoStart = LoadBackendConfig().AutoStart,
            autoUpdateBackend = LoadBackendConfig().AutoUpdateBackend,
            backend = new
            {
                connected = _backendProcess is not null && !_backendProcess.HasExited,
                version = _backendVersion, ruleset = _backendRuleset,
                lastError = _backendError, core = _activeBackendCore,
                sourceNote = _backendSourceNote,
            },
        });
    }

    private static async Task<(int code, string stdout, string stderr)> RunToolAsync(
        string file, string arguments, int timeoutMs, string? cwd = null)
    {
        try
        {
            var info = new ProcessStartInfo
            {
                FileName = file,
                Arguments = arguments,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            };
            if (!string.IsNullOrWhiteSpace(cwd)) info.WorkingDirectory = cwd!;
            using var process = new Process { StartInfo = info };
            if (!process.Start()) return (-1, "", $"{file} did not start.");
            var stdoutTask = process.StandardOutput.ReadToEndAsync();
            var stderrTask = process.StandardError.ReadToEndAsync();
            using var cancellation = new CancellationTokenSource(timeoutMs);
            try
            {
                await process.WaitForExitAsync(cancellation.Token);
            }
            catch (OperationCanceledException)
            {
                TryKill(process);
                return (-2, await stdoutTask, "Timed out.");
            }
            return (process.ExitCode, await stdoutTask, await stderrTask);
        }
        catch (Exception error)
        {
            return (-1, "", error.Message);
        }
    }

    private static string TrimDetail(string stderr, string stdout)
    {
        var text = string.Join(" ", new[] { stderr, stdout }
            .Where(part => !string.IsNullOrWhiteSpace(part))
            .Select(part => part.Trim()));
        if (text.Length == 0) return "";
        return text.Length <= 500 ? text : text.Substring(text.Length - 500);
    }

    // MARK: Update Center

    private static string UpdateError(string error, string current, string repo) =>
        JsonSerializer.Serialize(new
        {
            ok = false, current, repo, error, latest = "", latestTag = "", name = "",
            notes = "", releaseUrl = "", prerelease = false, available = false,
            installer = "", checksum = false, assets = Array.Empty<object>(),
        });

    private static string InstallError(string error) =>
        JsonSerializer.Serialize(new
        {
            ok = false, error, installed = false, launched = false, version = "",
            path = "", sha256 = "", message = "",
        });

    private static string? VersionFromText(string text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var match = Regex.Match(text, @"(\d+)\.(\d+)\.(\d+)");
        return match.Success ? match.Value : null;
    }

    private static int CompareVersions(string left, string right)
    {
        static Version Parse(string text)
        {
            var value = VersionFromText(text);
            if (value is null) return new Version(0, 0, 0);
            return Version.TryParse(value, out var parsed)
                ? new Version(parsed.Major, parsed.Minor, Math.Max(0, parsed.Build))
                : new Version(0, 0, 0);
        }
        return Parse(left).CompareTo(Parse(right));
    }

    private static string SafeFileName(string text)
    {
        var chars = text.Select(ch => char.IsLetterOrDigit(ch) || ch == '.' || ch == '-'
            || ch == '_' ? ch : '_').ToArray();
        return new string(chars);
    }

    private async Task<(bool ok, string body, string error)> GithubGetAsync(
        string url, string token)
    {
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.UserAgent.ParseAdd($"WarCabinetDesktop/{_version}");
            request.Headers.Accept.ParseAdd("application/vnd.github+json");
            if (!string.IsNullOrWhiteSpace(token))
                request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
            using var response = await NetClient.SendAsync(request);
            var body = await response.Content.ReadAsStringAsync();
            if (!response.IsSuccessStatusCode)
            {
                var hint = response.StatusCode == System.Net.HttpStatusCode.NotFound
                    ? " The repository is private, has no release, or the token has no access."
                    : "";
                return (false, body, $"GitHub answered {(int)response.StatusCode}.{hint}");
            }
            return (true, body, "");
        }
        catch (Exception error)
        {
            return (false, "", "GitHub could not be reached: " + error.Message);
        }
    }

    private async Task<string?> FetchTextAsync(string url, string token)
    {
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.UserAgent.ParseAdd($"WarCabinetDesktop/{_version}");
            if (!string.IsNullOrWhiteSpace(token))
                request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
            using var response = await NetClient.SendAsync(request);
            if (!response.IsSuccessStatusCode) return null;
            return await response.Content.ReadAsStringAsync();
        }
        catch
        {
            return null;
        }
    }

    private async Task<byte[]?> DownloadBytesAsync(string url, string token)
    {
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.UserAgent.ParseAdd($"WarCabinetDesktop/{_version}");
            if (!string.IsNullOrWhiteSpace(token))
                request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
            using var response = await DownloadClient.SendAsync(request,
                HttpCompletionOption.ResponseHeadersRead);
            if (!response.IsSuccessStatusCode) return null;
            return await response.Content.ReadAsByteArrayAsync();
        }
        catch
        {
            return null;
        }
    }

    private async Task<string> CheckUpdatesJsonAsync()
    {
        var config = LoadBackendConfig();
        var repo = string.IsNullOrWhiteSpace(config.ReleasesRepo)
            ? DefaultReleasesRepo : config.ReleasesRepo.Trim();
        var token = await GithubTokenAsync();
        var (ok, body, error) = await GithubGetAsync(
            $"https://api.github.com/repos/{repo}/releases?per_page=10", token);
        if (!ok) return UpdateError(error, _version, repo);
        var latestTag = "";
        var latestVersion = "";
        var releaseName = "";
        var notes = "";
        var releaseUrl = "";
        var installerName = "";
        var prerelease = false;
        var checksum = false;
        var assets = new List<object>();
        try
        {
            using var document = JsonDocument.Parse(body);
            if (document.RootElement.ValueKind != JsonValueKind.Array)
                return UpdateError("GitHub returned an unexpected answer.", _version, repo);
            foreach (var release in document.RootElement.EnumerateArray())
            {
                if (release.TryGetProperty("draft", out var draft) && draft.GetBoolean()) continue;
                var tag = release.TryGetProperty("tag_name", out var tagElement)
                    ? tagElement.GetString() ?? "" : "";
                var assetList = new List<(string Name, string Url, string Digest, long Size)>();
                if (release.TryGetProperty("assets", out var assetsElement)
                    && assetsElement.ValueKind == JsonValueKind.Array)
                {
                    foreach (var asset in assetsElement.EnumerateArray())
                    {
                        var name = asset.TryGetProperty("name", out var nameProperty)
                            ? nameProperty.GetString() ?? "" : "";
                        var url = asset.TryGetProperty("browser_download_url", out var urlProperty)
                            ? urlProperty.GetString() ?? "" : "";
                        var digest = asset.TryGetProperty("digest", out var digestProperty)
                            ? digestProperty.GetString() ?? "" : "";
                        long size = 0;
                        if (asset.TryGetProperty("size", out var sizeProperty))
                            sizeProperty.TryGetInt64(out size);
                        assetList.Add((name, url, digest, size));
                    }
                }
                var installer = assetList.FirstOrDefault(asset =>
                    asset.Name.StartsWith("WarCabinetDesktopSetup-", StringComparison.OrdinalIgnoreCase)
                    && asset.Name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase));
                if (string.IsNullOrEmpty(installer.Name)) continue;
                latestTag = tag;
                installerName = installer.Name;
                latestVersion = VersionFromText(tag) ?? VersionFromText(installer.Name) ?? "";
                releaseName = release.TryGetProperty("name", out var nameElement)
                    ? nameElement.GetString() ?? tag : tag;
                notes = release.TryGetProperty("body", out var bodyElement)
                    ? bodyElement.GetString() ?? "" : "";
                releaseUrl = release.TryGetProperty("html_url", out var htmlElement)
                    ? htmlElement.GetString() ?? "" : "";
                prerelease = release.TryGetProperty("prerelease", out var preElement)
                    && preElement.GetBoolean();
                checksum = !string.IsNullOrEmpty(installer.Digest)
                    || assetList.Any(asset => asset.Name.Equals("SHA256SUMS.txt",
                        StringComparison.OrdinalIgnoreCase));
                foreach (var asset in assetList)
                {
                    assets.Add(new
                    {
                        name = asset.Name, url = asset.Url, digest = asset.Digest,
                        size = asset.Size,
                    });
                }
                break;
            }
        }
        catch (Exception parseError)
        {
            return UpdateError("GitHub's answer could not be read: " + parseError.Message,
                _version, repo);
        }
        if (string.IsNullOrEmpty(latestTag))
            return UpdateError("No release with a desktop installer was found.", _version, repo);
        var available = CompareVersions(latestVersion, _version) > 0;
        return JsonSerializer.Serialize(new
        {
            ok = true, current = _version, repo, error = "", latest = latestVersion,
            latestTag, name = releaseName, notes, releaseUrl, prerelease, available,
            installer = installerName, checksum, assets,
        });
    }

    private async Task<string> InstallUpdateJsonAsync(string tag)
    {
        if (string.IsNullOrWhiteSpace(tag))
            return InstallError("No release tag was given.");
        var config = LoadBackendConfig();
        var repo = string.IsNullOrWhiteSpace(config.ReleasesRepo)
            ? DefaultReleasesRepo : config.ReleasesRepo.Trim();
        var token = await GithubTokenAsync();
        var (ok, body, error) = await GithubGetAsync(
            $"https://api.github.com/repos/{repo}/releases/tags/{Uri.EscapeDataString(tag)}", token);
        if (!ok) return InstallError(error);
        var installerName = "";
        var installerUrl = "";
        var installerDigest = "";
        var sumsUrl = "";
        try
        {
            using var document = JsonDocument.Parse(body);
            if (document.RootElement.TryGetProperty("assets", out var assetsElement)
                && assetsElement.ValueKind == JsonValueKind.Array)
            {
                foreach (var asset in assetsElement.EnumerateArray())
                {
                    var name = asset.TryGetProperty("name", out var nameProperty)
                        ? nameProperty.GetString() ?? "" : "";
                    var url = asset.TryGetProperty("browser_download_url", out var urlProperty)
                        ? urlProperty.GetString() ?? "" : "";
                    var digest = asset.TryGetProperty("digest", out var digestProperty)
                        ? digestProperty.GetString() ?? "" : "";
                    if (name.StartsWith("WarCabinetDesktopSetup-", StringComparison.OrdinalIgnoreCase)
                        && name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
                    {
                        installerName = name;
                        installerUrl = url;
                        installerDigest = digest;
                    }
                    if (name.Equals("SHA256SUMS.txt", StringComparison.OrdinalIgnoreCase))
                        sumsUrl = url;
                }
            }
        }
        catch (Exception parseError)
        {
            return InstallError("The release could not be read: " + parseError.Message);
        }
        if (string.IsNullOrEmpty(installerName) || string.IsNullOrEmpty(installerUrl))
            return InstallError("This release has no desktop installer asset.");
        if (!installerUrl.StartsWith("https://github.com/", StringComparison.OrdinalIgnoreCase))
            return InstallError("The installer is not hosted on GitHub.");
        string? expected = null;
        if (!string.IsNullOrEmpty(installerDigest)
            && installerDigest.StartsWith("sha256:", StringComparison.OrdinalIgnoreCase))
            expected = installerDigest.Substring(7).Trim().ToLowerInvariant();
        if (expected is null && !string.IsNullOrEmpty(sumsUrl)
            && sumsUrl.StartsWith("https://github.com/", StringComparison.OrdinalIgnoreCase))
        {
            var sums = await FetchTextAsync(sumsUrl, token);
            if (sums is not null)
            {
                foreach (var line in sums.Split('\n'))
                {
                    var parts = line.Trim().Split(new[] { ' ', '\t' },
                        StringSplitOptions.RemoveEmptyEntries);
                    if (parts.Length >= 2
                        && parts[1].TrimStart('*').Equals(installerName,
                            StringComparison.OrdinalIgnoreCase))
                    {
                        expected = parts[0].ToLowerInvariant();
                        break;
                    }
                }
            }
        }
        if (expected is null || expected.Length != 64)
            return InstallError("No SHA-256 checksum is published for the installer, so it was not installed automatically.");
        var bytes = await DownloadBytesAsync(installerUrl, token);
        if (bytes is null) return InstallError("The installer could not be downloaded from GitHub.");
        var actual = Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
        if (!string.Equals(actual, expected, StringComparison.OrdinalIgnoreCase))
            return InstallError("The installer checksum did not match; nothing was installed.");
        var folder = Path.Combine(_dataFolder, "updates", SafeFileName(tag));
        Directory.CreateDirectory(folder);
        var path = Path.Combine(folder, installerName);
        try
        {
            await File.WriteAllBytesAsync(path, bytes);
        }
        catch (Exception writeError)
        {
            return InstallError("The verified installer could not be saved: " + writeError.Message);
        }
        StopBackend();
        try
        {
            Process.Start(new ProcessStartInfo
            {
                FileName = path,
                Arguments = "/SILENT /SP- /NORESTART",
                UseShellExecute = true,
            });
        }
        catch (Exception startError)
        {
            return InstallError("The installer was verified but could not be started: "
                + startError.Message);
        }
        var version = VersionFromText(tag) ?? VersionFromText(installerName) ?? tag;
        BeginInvoke(new Action(async () =>
        {
            await Task.Delay(1500);
            Close();
        }));
        return JsonSerializer.Serialize(new
        {
            ok = true, error = "", installed = true, launched = true, version,
            path, sha256 = actual,
            message = "Update verified and the installer is running. War Cabinet Desktop will close; your campaign data is kept.",
        });
    }

    // MARK: Files and backups

    private bool ExportWithDialog(string suggestedName, string text)
    {
        using var dialog = new SaveFileDialog
        {
            FileName = string.IsNullOrWhiteSpace(suggestedName) ? "war-cabinet.warcabinet.json" : suggestedName,
            Filter = "War Cabinet data (*.json)|*.json|All files (*.*)|*.*",
            InitialDirectory = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
            Title = "Export Campaign Data",
        };
        if (dialog.ShowDialog(this) != DialogResult.OK) return false;
        File.WriteAllText(dialog.FileName, text);
        return true;
    }

    private object? ReadTextWithDialog()
    {
        using var dialog = new OpenFileDialog
        {
            Filter = "War Cabinet data (*.json)|*.json|All files (*.*)|*.*",
            InitialDirectory = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
            Title = "Import Campaign Data",
        };
        if (dialog.ShowDialog(this) != DialogResult.OK) return null;
        return new { name = Path.GetFileName(dialog.FileName), text = File.ReadAllText(dialog.FileName) };
    }

    private object? RestoreWithDialog()
    {
        using var dialog = new OpenFileDialog
        {
            Filter = "War Cabinet backups (*.json)|*.json|All files (*.*)|*.*",
            InitialDirectory = _backupsFolder,
            Title = "Restore Backup",
        };
        if (dialog.ShowDialog(this) != DialogResult.OK) return null;
        return new { name = Path.GetFileName(dialog.FileName), text = File.ReadAllText(dialog.FileName) };
    }

    /// <summary>
    /// Writes a timestamped backup of the store and keeps the newest ten.
    /// Automatic backups only arrive when the data has actually changed.
    /// </summary>
    private object? WriteBackup(string text, string kind)
    {
        if (string.IsNullOrEmpty(text)) return null;
        if (kind == "auto" && text == _lastBackupText) return null;
        _lastBackupText = text;
        var name = $"{kind}-{DateTime.Now:yyyyMMdd-HHmmss-fff}.warcabinet.json";
        var path = Path.Combine(_backupsFolder, name);
        File.WriteAllText(path, text);
        foreach (var old in Directory.EnumerateFiles(_backupsFolder, "*.json")
                     .OrderByDescending(File.GetLastWriteTimeUtc)
                     .Skip(10)
                     .ToList())
        {
            try { File.Delete(old); } catch { /* a backup being read elsewhere can stay */ }
        }
        return new { name, size = new FileInfo(path).Length };
    }

    private object ListBackups() =>
        Directory.EnumerateFiles(_backupsFolder, "*.json")
            .Select(path => new FileInfo(path))
            .OrderByDescending(info => info.LastWriteTimeUtc)
            .Select(info => new { name = info.Name, size = info.Length, modifiedAt = info.LastWriteTimeUtc.ToString("o") })
            .ToList();

    // MARK: Windows OCR

    /// <summary>
    /// Reads a screenshot file on this PC with the built-in Windows OCR and
    /// hands the recognised lines to the shared pasted-text extractor.
    /// </summary>
    private async Task<object?> ReadScreenshotWithOcrAsync()
    {
        if (_ocr is null)
        {
            throw new InvalidOperationException(
                "Windows OCR is not available. Add a language pack under Settings → Time & language → Language.");
        }
        using var dialog = new OpenFileDialog
        {
            Filter = "Images (*.png;*.jpg;*.jpeg;*.bmp)|*.png;*.jpg;*.jpeg;*.bmp|All files (*.*)|*.*",
            Title = "Choose a screenshot to read",
        };
        if (dialog.ShowDialog(this) != DialogResult.OK) return null;

        var file = await StorageFile.GetFileFromPathAsync(dialog.FileName);
        using var stream = await file.OpenAsync(FileAccessMode.Read);
        var decoder = await BitmapDecoder.CreateAsync(stream);
        var maxDimension = (uint)(OcrEngine.MaxImageDimension > 0 ? OcrEngine.MaxImageDimension : 2600);
        var scale = Math.Min(1.0, Math.Min((double)maxDimension / decoder.PixelWidth, (double)maxDimension / decoder.PixelHeight));
        var width = Math.Max(1u, (uint)Math.Round(decoder.PixelWidth * scale));
        var height = Math.Max(1u, (uint)Math.Round(decoder.PixelHeight * scale));

        using var bitmap = await decoder.GetSoftwareBitmapAsync(
            BitmapPixelFormat.Bgra8,
            BitmapAlphaMode.Premultiplied,
            new BitmapTransform { ScaledWidth = width, ScaledHeight = height },
            ExifOrientationMode.IgnoreExifOrientation,
            ColorManagementMode.DoNotColorManage);

        var result = await _ocr.RecognizeAsync(bitmap);
        var lines = result.Lines
            .Select(line => string.Join(" ", line.Words.Select(word => word.Text)))
            .Where(line => line.Trim().Length > 0)
            .ToList();
        return new { name = Path.GetFileName(dialog.FileName), lines };
    }

    /// <summary>Runs Windows OCR on a captured PNG data URL, on this PC only.</summary>
    private async Task<object> ReadDataUrlWithOcrAsync(string dataUrl)
    {
        if (_ocr is null)
            throw new InvalidOperationException(
                "Windows OCR is not available. Add a language pack under Settings → Time & language → Language.");
        var comma = dataUrl.IndexOf(',');
        if (comma < 0) throw new InvalidOperationException("The capture did not contain an image.");
        var bytes = Convert.FromBase64String(dataUrl[(comma + 1)..]);
        var started = DateTimeOffset.UtcNow;
        var temp = Path.Combine(Path.GetTempPath(), $"warcabinet-capture-{Guid.NewGuid():N}.png");
        try
        {
            await File.WriteAllBytesAsync(temp, bytes);
            var file = await StorageFile.GetFileFromPathAsync(temp);
            using var stream = await file.OpenAsync(FileAccessMode.Read);
            var decoder = await BitmapDecoder.CreateAsync(stream);
            var maxDimension = (uint)(OcrEngine.MaxImageDimension > 0 ? OcrEngine.MaxImageDimension : 2600);
            var scale = Math.Min(1.0, Math.Min((double)maxDimension / decoder.PixelWidth, (double)maxDimension / decoder.PixelHeight));
            var width = Math.Max(1u, (uint)Math.Round(decoder.PixelWidth * scale));
            var height = Math.Max(1u, (uint)Math.Round(decoder.PixelHeight * scale));
            using var bitmap = await decoder.GetSoftwareBitmapAsync(
                BitmapPixelFormat.Bgra8,
                BitmapAlphaMode.Premultiplied,
                new BitmapTransform { ScaledWidth = width, ScaledHeight = height },
                ExifOrientationMode.IgnoreExifOrientation,
                ColorManagementMode.DoNotColorManage);
            var result = await _ocr.RecognizeAsync(bitmap);
            var lines = result.Lines
                .Select(line => string.Join(" ", line.Words.Select(word => word.Text)))
                .Where(line => line.Trim().Length > 0)
                .ToList();
            return new { lines, ms = (long)(DateTimeOffset.UtcNow - started).TotalMilliseconds };
        }
        finally
        {
            try { if (File.Exists(temp)) File.Delete(temp); } catch { /* best effort */ }
        }
    }

    // MARK: Helpers

    private static string ReadVersion()
    {
        try
        {
            var path = Path.Combine(AppContext.BaseDirectory, "WebContent", "version.json");
            if (File.Exists(path))
            {
                using var document = JsonDocument.Parse(File.ReadAllText(path));
                if (document.RootElement.TryGetProperty("version", out var version))
                    return version.GetString() ?? "1.0.0";
            }
        }
        catch
        {
            // fall through to the assembly version
        }
        return Assembly.GetExecutingAssembly().GetName().Version?.ToString(3) ?? "1.0.0";
    }

    private static void OpenFolder(string path)
    {
        try { Process.Start(new ProcessStartInfo("explorer.exe", $"\"{path}\"") { UseShellExecute = true }); }
        catch { /* nothing else to do */ }
    }

    private static void OpenUrl(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
        catch { /* nothing else to do */ }
    }
}
