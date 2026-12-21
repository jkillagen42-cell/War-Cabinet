using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;

namespace WarCabinet.Desktop;

/// <summary>
/// Explicit, user-selected game-window capture for the Capture Intelligence
/// sidebar. It only reads a screenshot of the window the user picks; it never
/// clicks, types, injects scripts or sends input to the game.
/// </summary>
internal static class WindowCapture
{
    public sealed record WindowInfo(long Handle, string Title, string Process, int Left, int Top, int Width, int Height);

    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern bool IsWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern bool IsIconic(IntPtr hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int maxLength);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowTextLength(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

    [DllImport("user32.dll")]
    private static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern bool ShowWindow(IntPtr hWnd, int command);

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    private const int SwRestore = 9;

    /// <summary>Visible windows, the current process excluded, largest titles first.</summary>
    public static List<WindowInfo> ListWindows()
    {
        var result = new List<WindowInfo>();
        var own = Environment.ProcessId;
        EnumWindows((hWnd, _) =>
        {
            try
            {
                if (!IsWindowVisible(hWnd) || IsIconic(hWnd)) return true;
                var length = GetWindowTextLength(hWnd);
                if (length <= 0) return true;
                var title = new StringBuilder(length + 1);
                GetWindowText(hWnd, title, title.Capacity);
                var text = title.ToString().Trim();
                if (text.Length == 0) return true;
                GetWindowThreadProcessId(hWnd, out var pid);
                if (pid == own) return true;
                GetWindowRect(hWnd, out var rect);
                var width = rect.Right - rect.Left;
                var height = rect.Bottom - rect.Top;
                if (width < 160 || height < 120) return true;
                var process = "";
                try { process = Process.GetProcessById((int)pid).ProcessName; } catch { /* process exited */ }
                result.Add(new WindowInfo(hWnd.ToInt64(), text, process, rect.Left, rect.Top, width, height));
            }
            catch { /* one bad window must not stop the list */ }
            return true;
        }, IntPtr.Zero);
        return result
            .OrderByDescending(item => item.Title.Contains("Call of War", StringComparison.OrdinalIgnoreCase))
            .ThenByDescending(item => item.Width * item.Height)
            .Take(60)
            .ToList();
    }

    /// <summary>
    /// Captures the chosen window's bounds. The window is brought forward so
    /// its pixels are visible, and only the rectangle is copied. Returns a PNG
    /// data URL plus metadata; nothing is uploaded.
    /// </summary>
    public static async Task<object> CaptureAsync(long handle)
    {
        if (handle == 0) return new { ok = false, error = "No window was selected." };
        var hWnd = new IntPtr(handle);
        if (!IsWindow(hWnd)) return new { ok = false, error = "The selected window is no longer open." };
        try
        {
            if (IsIconic(hWnd)) ShowWindow(hWnd, SwRestore);
            SetForegroundWindow(hWnd);
            await Task.Delay(180);
            GetWindowRect(hWnd, out var rect);
            var left = rect.Left;
            var top = rect.Top;
            var width = rect.Right - rect.Left;
            var height = rect.Bottom - rect.Top;
            var screen = System.Windows.Forms.Screen.FromHandle(hWnd).Bounds;
            left = Math.Max(screen.Left, left);
            top = Math.Max(screen.Top, top);
            width = Math.Min(width, screen.Right - left);
            height = Math.Min(height, screen.Bottom - top);
            if (width < 8 || height < 8) return new { ok = false, error = "The selected window has no visible area." };
            var title = new StringBuilder(GetWindowTextLength(hWnd) + 1);
            GetWindowText(hWnd, title, title.Capacity);
            GetWindowThreadProcessId(hWnd, out var pid);
            var process = "";
            try { process = Process.GetProcessById((int)pid).ProcessName; } catch { /* process exited */ }

            using var bitmap = new Bitmap(width, height, PixelFormat.Format32bppArgb);
            using (var graphics = Graphics.FromImage(bitmap))
            {
                graphics.CopyFromScreen(left, top, 0, 0, new Size(width, height), CopyPixelOperation.SourceCopy);
            }
            using var memory = new MemoryStream();
            bitmap.Save(memory, ImageFormat.Png);
            var base64 = Convert.ToBase64String(memory.ToArray());
            return new
            {
                ok = true,
                handle,
                title = title.ToString(),
                process,
                capturedAt = DateTimeOffset.UtcNow.ToString("o"),
                width,
                height,
                dataUrl = "data:image/png;base64," + base64,
            };
        }
        catch (Exception error)
        {
            return new { ok = false, error = error.Message };
        }
    }
}
