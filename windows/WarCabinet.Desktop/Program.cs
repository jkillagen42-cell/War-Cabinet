using System.Diagnostics;
using System.Net.Http;
using System.Reflection;
using System.Text.Json;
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
    private static readonly HttpClient HealthClient = new() { Timeout = TimeSpan.FromSeconds(4) };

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
        backend.DropDownItems.AddRange(new ToolStripItem[]
        {
            _backendStatusItem,
            new ToolStripSeparator(),
            _connectBackendItem,
            _disconnectBackendItem,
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
        FormClosed += (_, _) => StopBackend();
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
        lock (_backendErrorLines) { _backendErrorLines.Clear(); }
        UpdateBackendMenu("starting");
        try
        {
            var settings = LoadBackendSettings();
            var core = ResolveCoreFolder(settings.core);
            if (string.IsNullOrWhiteSpace(core))
            {
                if (string.IsNullOrWhiteSpace(_backendError))
                    _backendError = "The local-war-cabinet-core folder was not chosen.";
                return false;
            }
            var pythonData = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "LocalWarCabinet");
            Directory.CreateDirectory(pythonData);
            var candidates = new List<(string File, string Prefix)>();
            if (!string.IsNullOrWhiteSpace(settings.python)) candidates.Add((settings.python!, ""));
            candidates.Add(("python", ""));
            candidates.Add(("py", "-3"));
            var lastError = "";
            foreach (var candidate in candidates)
            {
                Process? process = null;
                try
                {
                    var arguments = (candidate.Prefix.Length > 0 ? candidate.Prefix + " " : "") + "-m lwc.api --port 0";
                    var info = new ProcessStartInfo
                    {
                        FileName = candidate.File,
                        Arguments = arguments,
                        WorkingDirectory = core,
                        UseShellExecute = false,
                        CreateNoWindow = true,
                        RedirectStandardOutput = true,
                        RedirectStandardError = true,
                    };
                    info.Environment["LWC_DATA_DIR"] = pythonData;
                    info.Environment["PYTHONUNBUFFERED"] = "1";
                    info.Environment["PYTHONIOENCODING"] = "utf-8";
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
                    using (var healthDocument = JsonDocument.Parse(healthJson))
                    {
                        var root = healthDocument.RootElement;
                        _backendVersion = root.TryGetProperty("version", out var version)
                            ? version.GetString() ?? "?" : "?";
                        _backendRuleset = root.TryGetProperty("ruleset", out var ruleset)
                            && ruleset.ValueKind == JsonValueKind.Object
                            && ruleset.TryGetProperty("id", out var rulesetId)
                            ? rulesetId.GetString() ?? "?" : "?";
                    }
                    _backendProcess = process;
                    _backendBaseUrl = baseUrl;
                    _backendToken = token;
                    _backendError = "";
                    UpdateBackendMenu("connected");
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
            if (state == "starting")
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

    private string ResolveCoreFolder(string configured)
    {
        var candidates = new List<string>();
        if (!string.IsNullOrWhiteSpace(configured)) candidates.Add(configured!);
        var env = Environment.GetEnvironmentVariable("LWC_CORE");
        if (!string.IsNullOrWhiteSpace(env)) candidates.Add(env!);
        candidates.Add(Path.Combine(AppContext.BaseDirectory, "local-war-cabinet-core"));
        candidates.Add(Path.Combine(Environment.CurrentDirectory, "local-war-cabinet-core"));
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
        var current = LoadBackendSettings();
        SaveBackendSettings(current.python, picked);
        return picked;
    }

    private (string python, string core) LoadBackendSettings()
    {
        try
        {
            var path = Path.Combine(_dataFolder, "backend.json");
            if (!File.Exists(path)) return ("", "");
            using var document = JsonDocument.Parse(File.ReadAllText(path));
            var root = document.RootElement;
            var python = root.TryGetProperty("python", out var pythonElement)
                ? pythonElement.GetString() ?? "" : "";
            var core = root.TryGetProperty("core", out var coreElement)
                ? coreElement.GetString() ?? "" : "";
            return (python, core);
        }
        catch
        {
            return ("", "");
        }
    }

    private void SaveBackendSettings(string python, string core)
    {
        try
        {
            Directory.CreateDirectory(_dataFolder);
            var path = Path.Combine(_dataFolder, "backend.json");
            File.WriteAllText(path, JsonSerializer.Serialize(new { python, core },
                new JsonSerializerOptions { WriteIndented = true }));
        }
        catch
        {
            // the folder choice still works for this session
        }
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
