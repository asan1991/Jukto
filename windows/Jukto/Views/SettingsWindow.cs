using System.Windows;
using System.Windows.Controls;
using Jukto.Services;

namespace Jukto.Views;

public sealed class SettingsWindow : Window
{
    private readonly Settings _s = Settings.Current;
    private readonly TextBlock _folder;
    private readonly TextBlock _ytdlp;

    public SettingsWindow()
    {
        Ui.Setup(this, "Jukto Settings", 560);
        var stack = new StackPanel { Margin = new Thickness(20, 0, 20, 20) };

        // Downloads
        var dl = new StackPanel();
        dl.Children.Add(Ui.Text("Downloads", 14, FontWeights.Bold));
        _folder = Ui.Text(_s.SaveDirectory, 12.5, brush: "TextSecondary");
        _folder.Margin = new Thickness(0, 8, 0, 8);
        dl.Children.Add(_folder);
        var choose = Ui.Button("Choose folder…", (_, _) => ChooseFolder()); choose.HorizontalAlignment = HorizontalAlignment.Left; choose.Margin = new Thickness(0);
        dl.Children.Add(choose);
        dl.Children.Add(Toggle("Open the folder when a download finishes", _s.OpenFolderWhenDone, v => _s.OpenFolderWhenDone = v));
        dl.Children.Add(Toggle("Read video links I copy (fills the link box when Jukto comes to the front)", _s.WatchClipboard, v => _s.WatchClipboard = v));
        dl.Children.Add(Toggle("Continue unfinished downloads when Jukto starts", _s.ResumeOnLaunch, v => _s.ResumeOnLaunch = v));
        stack.Children.Add(Ui.Card(dl));

        // Speed
        var sp = new StackPanel();
        sp.Children.Add(Ui.Text("Speed", 14, FontWeights.Bold));
        var lbl = Ui.Text("", 12.5, brush: "TextSecondary"); lbl.Margin = new Thickness(0, 6, 0, 4);
        var slider = new Slider { Minimum = 1, Maximum = AppInfo.MaxDownloadThreads, Value = _s.Threads, IsSnapToTickEnabled = true, TickFrequency = 1 };
        void Label() => lbl.Text = $"{(int)slider.Value} parallel connections per download (more is faster; a few sites limit it, Jukto then drops to 4 by itself)";
        Label();
        slider.ValueChanged += (_, _) => { _s.DownloadThreads = (int)slider.Value; Label(); };
        sp.Children.Add(lbl); sp.Children.Add(slider);
        stack.Children.Add(Ui.Card(sp));

        // Appearance
        var ap = new StackPanel();
        ap.Children.Add(Ui.Text("Appearance", 14, FontWeights.Bold));
        ap.Children.Add(Pills("look", new[] { ("Dark", "dark"), ("Light", "light") }, _s.Appearance, v => { _s.Appearance = v; App.ApplyTheme(v); }));
        stack.Children.Add(Ui.Card(ap));

        // Chrome extension
        var ce = new StackPanel();
        ce.Children.Add(Ui.Text("Chrome extension", 14, FontWeights.Bold));
        var hint = Ui.Text("The look of the Jukto tag above videos in Chrome.", 12.5, brush: "TextSecondary"); hint.Margin = new Thickness(0, 4, 0, 0);
        ce.Children.Add(hint);
        ce.Children.Add(Pills("ext", ChromeExtension.Looks.Select(l => (l.Title, l.Key)).ToArray(), _s.ChromeExtensionLook, v => { _s.ChromeExtensionLook = v; _s.Save(); ChromeExtension.WriteSettings(); }));
        stack.Children.Add(Ui.Card(ce));

        // Updates & components
        var up = new StackPanel();
        up.Children.Add(Ui.Text("Updates", 14, FontWeights.Bold));
        up.Children.Add(Toggle("Check for a new Jukto in the background (twice a day)", _s.CheckUpdatesInBackground, v => _s.CheckUpdatesInBackground = v));
        var tip = Ui.Text("Or click \"Jukto …\" at the bottom of the window at any time.", 12.5, brush: "TextSecondary"); tip.Margin = new Thickness(0, 2, 0, 12);
        up.Children.Add(tip);
        _ytdlp = Ui.Text("yt-dlp …", 12.5, brush: "TextSecondary");
        up.Children.Add(_ytdlp);
        var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 8, 0, 0) };
        var upd = Ui.Button("Update yt-dlp", async (b, _) => await UpdateYtDlp((Button)b!)); upd.Margin = new Thickness(0);
        row.Children.Add(upd);
        row.Children.Add(Ui.Button("Use the bundled one", async (_, _) => { Updater.ResetYtDlp(); await ShowYtDlp(); }));
        up.Children.Add(row);
        stack.Children.Add(Ui.Card(up));

        // Help
        var help = new StackPanel();
        help.Children.Add(Ui.Text("Help", 14, FontWeights.Bold));
        var ask = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 10, 0, 0) };
        var report = Ui.Button("Report a problem…", (_, _) => new ReportWindow(null) { Owner = this }.ShowDialog()); report.Margin = new Thickness(0);
        ask.Children.Add(report);
        ask.Children.Add(Ui.Button("About Jukto", (_, _) => new AboutWindow { Owner = this }.ShowDialog()));
        help.Children.Add(ask);
        stack.Children.Add(Ui.Card(help));

        var done = Ui.Button("Done", (_, _) => Close(), accent: true);
        done.HorizontalAlignment = HorizontalAlignment.Right; done.IsDefault = true; done.IsCancel = true;
        stack.Children.Add(done);

        Content = new ScrollViewer { Content = stack, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, MaxHeight = SystemParameters.WorkArea.Height - 80 };
        Closed += (_, _) => _s.Save();
        Loaded += async (_, _) => await ShowYtDlp();
    }

    private async Task ShowYtDlp()
    {
        var v = await YtDlp.VersionAsync();
        var where = AppInfo.YtDlp.StartsWith(AppInfo.UpdatedBin, StringComparison.OrdinalIgnoreCase) ? "updated in Jukto" : "bundled";
        _ytdlp.Text = v != null ? $"yt-dlp {v} ({where}) — sites change often; if a site stops working, update it." : "yt-dlp is missing — reinstall Jukto.";
    }

    private async Task UpdateYtDlp(Button b)
    {
        b.IsEnabled = false;
        try
        {
            var msg = await Updater.UpdateYtDlpAsync(new Progress<double>(p => _ytdlp.Text = $"Downloading yt-dlp… {p * 100:0}%"));
            await ShowYtDlp();
            Dialog.Info(this, "yt-dlp", msg);
        }
        catch (Exception e) { await ShowYtDlp(); Dialog.Info(this, "Couldn't update yt-dlp", e.Message); }
        finally { b.IsEnabled = true; }
    }

    private void ChooseFolder()
    {
        var dlg = new Microsoft.Win32.OpenFolderDialog { Title = "Save downloads to", InitialDirectory = _s.SaveDirectory };
        if (dlg.ShowDialog(this) == true) { _s.SaveDirectory = dlg.FolderName; _folder.Text = dlg.FolderName; _s.Save(); }
    }

    private static CheckBox Toggle(string label, bool value, Action<bool> set)
    {
        var c = new CheckBox { Content = new TextBlock { Text = label, TextWrapping = TextWrapping.Wrap }, IsChecked = value, Style = Ui.Res<Style>("Toggle"), Margin = new Thickness(0, 12, 0, 0) };
        c.Checked += (_, _) => set(true);
        c.Unchecked += (_, _) => set(false);
        return c;
    }

    private static WrapPanel Pills(string group, (string label, string value)[] items, string selected, Action<string> set)
    {
        var p = new WrapPanel { Margin = new Thickness(0, 10, 0, 0) };
        foreach (var (label, value) in items)
        {
            var rb = new RadioButton { Content = label, GroupName = group, Style = Ui.Res<Style>("Pill"), IsChecked = value == selected };
            rb.Checked += (_, _) => set(value);
            p.Children.Add(rb);
        }
        return p;
    }
}
