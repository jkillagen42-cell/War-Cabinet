using System.Diagnostics;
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

        var help = new ToolStripMenuItem("Help");
        help.DropDownItems.Add("Releases & Updates", null, (_, _) => OpenUrl(ReleasesUrl));
        help.DropDownItems.Add("About", null, (_, _) => MessageBox.Show(
            this,
            $"War Cabinet Desktop {_version}\nRules cow-1.0\n\n"
            + "The same web app as the GitHub Pages PWA, hosted by the Windows 11 desktop shell with "
            + "native file dialogs, backups, Windows OCR and a local data folder. No browser engine is "
            + "bundled, no server runs, and nothing leaves this PC.\n\n"
            + $"Data folder: {_dataFolder}\nBackups: {_backupsFolder}",
            "War Cabinet Desktop",
            MessageBoxButtons.OK, MessageBoxIcon.Information));

        menu.Items.AddRange(new ToolStripItem[] { file, view, help });
        Controls.Add(_web);
        Controls.Add(menu);
        MainMenuStrip = menu;

        Load += async (_, _) => await InitialiseAsync();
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
