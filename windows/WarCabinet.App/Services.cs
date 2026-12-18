using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Net;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Text;
using System.Windows;
using WarCabinet.Core;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage;
using Windows.Storage.Streams;

namespace WarCabinet.App;

/// <summary>
/// One authorised collection session on Windows: explicit, visible, bounded.
/// </summary>
/// <remarks>
/// Mirrors CollectionSession.swift. It starts when the player starts it, shows a
/// banner while it runs, stops itself at the timeout, and skips frames it has
/// already seen. Nothing is captured outside a session.
/// </remarks>
public sealed class CollectionSession
{
    public enum SessionState
    {
        Idle,
        Running,
        Stopped,
        Failed,
    }

    public SessionState State { get; private set; } = SessionState.Idle;
    public int FramesRead { get; private set; }
    public int FramesSkipped { get; private set; }
    public int FramesUnreadable { get; private set; }
    public int RecordsCreated { get; private set; }
    public List<string> Log { get; } = [];
    public Exception? Failure { get; private set; }

    private DateTimeOffset _startedAt;
    private TimeSpan _timeout = TimeSpan.FromMinutes(10);
    private readonly List<ulong> _seen = [];

    public void Start(int timeoutSeconds)
    {
        _timeout = TimeSpan.FromSeconds(Math.Max(30, timeoutSeconds));
        State = SessionState.Running;
        _startedAt = DateTimeOffset.UtcNow;
        FramesRead = 0;
        FramesSkipped = 0;
        FramesUnreadable = 0;
        RecordsCreated = 0;
        Failure = null;
        _seen.Clear();
        Append($"Collection session started. Timeout {_timeout.TotalSeconds:0} seconds.");
    }

    public void Stop(string reason)
    {
        if (State != SessionState.Running) return;
        State = SessionState.Stopped;
        Append($"Session stopped: {reason}.");
    }

    public void Fail(string message)
    {
        State = SessionState.Failed;
        Failure = new InvalidOperationException(message);
        Append("Collection failed: " + message);
    }

    public int SecondsRemaining() =>
        Math.Max(0, (int)(_timeout - (DateTimeOffset.UtcNow - _startedAt)).TotalSeconds);

    /// <summary>True while running and within the timeout.</summary>
    public bool IsLive()
    {
        if (State != SessionState.Running) return false;
        if (SecondsRemaining() > 0) return true;
        Append("Session timed out and stopped itself.");
        State = SessionState.Stopped;
        return false;
    }

    /// <summary>Skips a frame whose fingerprint was already seen.</summary>
    public bool ShouldProcess(ulong fingerprint)
    {
        foreach (var seen in _seen)
        {
            // Same-screen tolerance: small Hamming distance is the same screen.
            var distance = System.Numerics.BitOperations.PopCount(seen ^ fingerprint);
            if (distance <= 4)
            {
                FramesSkipped++;
                Append("Skipped a duplicate frame.");
                return false;
            }
        }
        _seen.Add(fingerprint);
        if (_seen.Count > 64) _seen.RemoveRange(0, _seen.Count - 64);
        return true;
    }

    public void Note(string message) => Append(message);

    public void CountRecords(int count) => RecordsCreated += count;

    public void CountUnreadable() => FramesUnreadable++;

    public void CountRead() => FramesRead++;

    private void Append(string message) => Log.Add($"{DateTimeOffset.Now:HH:mm:ss} {message}");
}

/// <summary>
/// Screen capture, frame fingerprinting and on-device Windows OCR.
/// </summary>
/// <remarks>
/// Everything happens locally: Windows.Media.Ocr runs on the machine, no image
/// leaves it, no API key, no per-frame cost. This is the Windows counterpart of
/// the iPhone's ReplayKit/Vision path.
/// </remarks>
public sealed class ScreenCaptureService
{
    private OcrEngine? Engine { get; }

    public ScreenCaptureService()
    {
        try
        {
            Engine = OcrEngine.TryCreateFromUserProfileLanguages() ?? OcrEngine.TryCreateFromLanguage(new Windows.Globalization.Language("en-US"));
        }
        catch (Exception)
        {
            Engine = null;
        }
    }

    // MARK: Capture

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int index);

    /// <summary>Captures the primary screen; null when the desktop is unavailable.</summary>
    public Task<byte[]?> CapturePrimaryScreenAsync()
    {
        return Task.Run<byte[]?>(() =>
        {
            try
            {
                var width = GetSystemMetrics(0);
                var height = GetSystemMetrics(1);
                if (width <= 0 || height <= 0) return null;

                using var bitmap = new Bitmap(width, height, PixelFormat.Format32bppArgb);
                using (var graphics = Graphics.FromImage(bitmap))
                {
                    graphics.CopyFromScreen(0, 0, 0, 0, new System.Drawing.Size(width, height), CopyPixelOperation.SourceCopy);
                }

                using var memory = new MemoryStream();
                bitmap.Save(memory, ImageFormat.Png);
                return memory.ToArray();
            }
            catch (Exception)
            {
                return null;
            }
        });
    }

    /// <summary>Runs the whole pipeline over one captured PNG inside a session.</summary>
    public async Task<ExtractionResult?> CollectAsync(
        byte[] png,
        Doctrine doctrine,
        CollectionSession session,
        UnitCatalogue catalogue,
        int iterations)
    {
        if (!session.IsLive()) return null;

        ulong? fingerprint = Fingerprint(png);
        if (fingerprint is { } value && !session.ShouldProcess(value)) return null;

        RecognisedText[] text;
        try
        {
            text = await RecogniseAsync(png);
        }
        catch (Exception error)
        {
            session.CountUnreadable();
            session.Note("OCR failed: " + error.Message);
            return null;
        }

        if (text.Length == 0)
        {
            session.CountUnreadable();
            session.Note("No text found in a frame.");
            return null;
        }

        var classification = PanelClassifier.Classify(text);
        if (classification.Kind == PanelKind.Unknown)
        {
            session.CountUnreadable();
            session.Note("Frame not recognised as a game panel. Nothing recorded.");
            return null;
        }

        var result = PanelExtractor.Extract(text, classification.Kind, doctrine, catalogue);
        session.CountRead();

        if (result.IsEmpty)
        {
            var reason = result.UnreadableFields.FirstOrDefault() ?? "Nothing usable was found.";
            session.Note($"{classification.Kind}: {reason}");
            return null;
        }

        session.CountRecords(result.RecordCount);
        session.Note($"{classification.Kind}: {result.RecordCount} record{(result.RecordCount == 1 ? "" : "s")}.");
        if (classification.IsAmbiguous && classification.RunnerUp is { } runnerUp)
            session.Note($"Panel could be {runnerUp} rather than {classification.Kind}. Check the records before trusting them.");

        return result;
    }

    public RecognisedText[] Recognise(byte[] png) => RecogniseAsync(png).GetAwaiter().GetResult();

    // MARK: OCR

    public async Task<RecognisedText[]> RecogniseAsync(byte[] png)
    {
        if (Engine is null) throw new InvalidOperationException("Windows OCR is not available for this language pack.");

        var temp = Path.Combine(Path.GetTempPath(), $"warcabinet-{Guid.NewGuid():N}.png");
        try
        {
            await File.WriteAllBytesAsync(temp, png);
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

            var result = await Engine.RecognizeAsync(bitmap);
            var texts = new List<RecognisedText>();

            foreach (var line in result.Lines)
            {
                var words = line.Words.ToList();
                if (words.Count == 0) continue;
                var top = words.Min(word => word.BoundingRect.Top);
                var bottom = words.Max(word => word.BoundingRect.Top + word.BoundingRect.Height);
                // Vision on iPhone reports bottom-left origin; WPF's OCR reports
                // top-left. Normalise to bottom-left so sorting matches.
                var midY = 1.0 - ((top + bottom) / 2.0) / bitmap.PixelHeight;
                texts.Add(new RecognisedText(line.Text, midY, 0.9));
            }

            return texts.ToArray();
        }
        finally
        {
            try
            {
                if (File.Exists(temp)) File.Delete(temp);
            }
            catch (IOException)
            {
                // Temp files are cleaned up by the OS if this fails.
            }
        }
    }

    // MARK: Fingerprint

    /// <summary>A 64-bit difference hash of a PNG, used to skip duplicate frames.</summary>
    public static ulong? Fingerprint(byte[] png)
    {
        try
        {
            using var input = new MemoryStream(png);
            using var source = new Bitmap(input);
            var width = 9;
            var height = 8;
            using var small = new Bitmap(width, height, PixelFormat.Format32bppArgb);
            using (var graphics = Graphics.FromImage(small))
            {
                graphics.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.Low;
                graphics.DrawImage(source, 0, 0, width, height);
            }

            ulong hash = 0;
            for (var row = 0; row < height; row++)
            {
                for (var column = 0; column < width - 1; column++)
                {
                    var left = small.GetPixel(column, row);
                    var right = small.GetPixel(column + 1, row);
                    var leftGray = (left.R * 299 + left.G * 587 + left.B * 114) / 1000;
                    var rightGray = (right.R * 299 + right.G * 587 + right.B * 114) / 1000;
                    hash <<= 1;
                    if (leftGray > rightGray) hash |= 1;
                }
            }
            return hash;
        }
        catch (Exception)
        {
            return null;
        }
    }
}

/// <summary>
/// Optional sync over the local network: serves the active campaign's interchange
/// document on a loopback port so the other platform can import it.
/// </summary>
/// <remarks>
/// Off unless the player turns it on, local only, and read-only: it exposes the
/// same interchange JSON the Export button writes, and nothing else.
/// </remarks>
public sealed class LanShare : IDisposable
{
    private HttpListener? _listener;
    private CancellationTokenSource? _cancellation;

    public string Share(string json, string campaignName)
    {
        Dispose();

        for (var port = 8787; port < 8800; port++)
        {
            try
            {
                var listener = new HttpListener();
                listener.Prefixes.Add($"http://localhost:{port}/");
                listener.Start();

                _listener = listener;
                _cancellation = new CancellationTokenSource();
                var token = _cancellation.Token;
                _ = Task.Run(async () =>
                {
                    while (!token.IsCancellationRequested && listener.IsListening)
                    {
                        try
                        {
                            var context = await listener.GetContextAsync();
                            var payload = Encoding.UTF8.GetBytes(json);
                            context.Response.ContentType = "application/json";
                            context.Response.ContentLength64 = payload.Length;
                            await context.Response.OutputStream.WriteAsync(payload, token);
                            context.Response.Close();
                        }
                        catch (Exception)
                        {
                            break;
                        }
                    }
                }, token);

                return $"http://localhost:{port}/{Uri.EscapeDataString(campaignName)}.warcabinet.json";
            }
            catch (HttpListenerException)
            {
                // Port taken or ACL-restricted; try the next one.
            }
        }

        return "unavailable (no local port could be opened)";
    }

    public void Dispose()
    {
        _cancellation?.Cancel();
        _cancellation?.Dispose();
        _cancellation = null;
        try
        {
            _listener?.Stop();
            _listener?.Close();
        }
        catch (Exception)
        {
            // Already closed.
        }
        _listener = null;
    }
}
