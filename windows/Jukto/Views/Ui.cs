using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using Jukto.Services;

namespace Jukto.Views;

/// Small helpers for Jukto's secondary windows (built in code: they are simple forms).
public static class Ui
{
    public static T Res<T>(string key) => (T)Application.Current.FindResource(key);

    public static void Setup(Window w, string title, double width)
    {
        w.Title = title;
        // Jukto's own frame (Styles.xaml "DialogWindow"): continuous (G2) corners, a soft shadow, a slim title bar.
        w.Style = Res<Style>("DialogWindow");
        w.CommandBindings.Add(new System.Windows.Input.CommandBinding(SystemCommands.CloseWindowCommand, (_, _) => w.Close()));
        w.Width = width + 24;   // + the 12 px shadow margin on each side
        w.SizeToContent = SizeToContent.Height;
        w.ResizeMode = ResizeMode.NoResize;
        w.WindowStartupLocation = WindowStartupLocation.CenterOwner;
        w.ShowInTaskbar = false;
        w.SetResourceReference(Control.BackgroundProperty, "WindowBg");
        w.SetResourceReference(Control.ForegroundProperty, "Text");
        w.SetResourceReference(Control.FontFamilyProperty, "UiFont");
        w.UseLayoutRounding = true;
        TextOptions.SetTextFormattingMode(w, TextFormattingMode.Ideal);
        Native.StyleWindow(w);
    }

    public static TextBlock Text(string s, double size = 13, FontWeight? weight = null, string brush = "Text", bool wrap = true)
    {
        var t = new TextBlock { Text = s, FontSize = size, FontWeight = weight ?? FontWeights.Normal, TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap };
        t.SetResourceReference(TextBlock.ForegroundProperty, brush);
        return t;
    }

    public static Button Button(string label, RoutedEventHandler click, bool accent = false)
    {
        var b = new Button { Content = label, Style = Res<Style>(accent ? "AccentButton" : "PillButton"), Margin = new Thickness(8, 0, 0, 0), MinWidth = 88 };
        b.Click += click;
        return b;
    }

    public static SmoothBorder Card(UIElement child, Thickness? margin = null) =>
        new() { Style = Res<Style>("Card"), Child = child, Margin = margin ?? new Thickness(0, 0, 0, 12) };

    public static StackPanel Row(params UIElement[] children)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var c in children) p.Children.Add(c);
        return p;
    }

    public static TextBlock Link(string label, string url, double size = 13)
    {
        var h = new Hyperlink(new Run(label)) { NavigateUri = new Uri(url) };
        h.SetResourceReference(TextElement.ForegroundProperty, "Link");
        h.TextDecorations = null;
        h.RequestNavigate += (_, e) => OpenUrl(e.Uri.AbsoluteUri);
        return new TextBlock(h) { FontSize = size };
    }

    public static void OpenUrl(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); } catch { }
    }
}

/// Jukto-styled message boxes.
public static class Dialog
{
    public static bool Ask(Window? owner, string title, string message, string yes, string no) => Show(owner, title, message, yes, no);
    public static void Info(Window? owner, string title, string message) => Show(owner, title, message, L("OK"), null);

    private static bool Show(Window? owner, string title, string message, string yes, string? no)
    {
        var w = new Window();
        Ui.Setup(w, "Jukto", 460);
        var result = false;
        var stack = new StackPanel { Margin = new Thickness(24, 2, 24, 20) };
        stack.Children.Add(Ui.Text(title, 16, FontWeights.Bold));
        var body = Ui.Text(message, 13, brush: "TextSecondary");
        body.Margin = new Thickness(0, 10, 0, 20);
        stack.Children.Add(body);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        if (no != null) buttons.Children.Add(Ui.Button(no, (_, _) => w.Close()));
        var ok = Ui.Button(yes, (_, _) => { result = true; w.Close(); }, accent: true);
        ok.IsDefault = true;
        buttons.Children.Add(ok);
        stack.Children.Add(buttons);
        w.Content = stack;
        if (owner != null && owner.IsVisible) w.Owner = owner; else w.WindowStartupLocation = WindowStartupLocation.CenterScreen;
        w.ShowDialog();
        return result;
    }
}
