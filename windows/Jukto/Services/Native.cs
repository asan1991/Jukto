using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;

namespace Jukto.Services;

/// Title bar in the theme's colours (dark mode, caption colour) and rounded corners on Windows 11.
public static class Native
{
    [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

    private const int DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
    private const int DWMWA_WINDOW_CORNER_PREFERENCE = 33;
    private const int DWMWA_CAPTION_COLOR = 35;
    private const int DWMWA_TEXT_COLOR = 36;

    public static void StyleWindow(Window w)
    {
        var hwnd = new WindowInteropHelper(w).Handle;
        if (hwnd == IntPtr.Zero) { w.SourceInitialized -= OnInit; w.SourceInitialized += OnInit; return; }
        try
        {
            var dark = Jukto.App.IsDark ? 1 : 0;
            DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ref dark, 4);
            var round = 2;
            DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref round, 4);
            if (Application.Current.TryFindResource("CaptionColor") is Color c)
            {
                var bgr = c.R | (c.G << 8) | (c.B << 16);
                DwmSetWindowAttribute(hwnd, DWMWA_CAPTION_COLOR, ref bgr, 4);
                var text = Jukto.App.IsDark ? 0xF5F3F2 : 0x161211;
                DwmSetWindowAttribute(hwnd, DWMWA_TEXT_COLOR, ref text, 4);
            }
        }
        catch { }
    }

    private static void OnInit(object? sender, EventArgs e) { if (sender is Window w) StyleWindow(w); }
}
