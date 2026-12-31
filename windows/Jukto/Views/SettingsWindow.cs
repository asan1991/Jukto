using System.Windows;
using System.Windows.Controls;
using Jukto.Services;

namespace Jukto.Views;

public sealed class SettingsWindow : Window
{
    private readonly Settings _s = Settings.Current;
    private TextBlock _folder = null!;
    private TextBlock _ytdlp = null!;

    public SettingsWindow()
    {
        Ui.Setup(this, L("Jukto Settings"), 560);
        Build();
        Loc.Shared.PropertyChanged += Rebuild;
        Closed += (_, _) => { Loc.Shared.PropertyChanged -= Rebuild; _s.Save(); };
        Loaded += async (_, _) => await ShowYtDlp();
    }

    private async void Rebuild(object? sender, EventArgs e)
    {
        var at = (Content as ScrollViewer)?.VerticalOffset ?? 0;
        Title = L("Jukto Settings");
        Build();
        ((ScrollViewer)Content).ScrollToVerticalOffset(at);
        await ShowYtDlp();
    }

    private void Build()
    {
        var stack = new StackPanel { Margin = new Thickness(20, 0, 20, 20) };

        // Language
        var la = new StackPanel();
        la.Children.Add(Ui.Text(L("Language"), 14, FontWeights.Bold));
        la.Children.Add(Pills("language", Loc.All.Select(l => (l.Name, l.Code)).ToArray(), Loc.Shared.Language, Loc.Choose));
        stack.Children.Add(Ui.Card(la));

        // Downloads
        var dl = new StackPanel();
        dl.Children.Add(Ui.Text(L("Downloads"), 14, FontWeights.Bold));
        _folder = Ui.Text(_s.SaveDirectory, 12.5, brush: "TextSecondary");
        _folder.Margin = new Thickness(0, 8, 0, 8);
        dl.Children.Add(_folder);
        var choose = Ui.Button(L("Choose folder…"), (_, _) => ChooseFolder()); choose.HorizontalAlignment = HorizontalAlignment.Left; choose.Margin = new Thickness(0);
        dl.Children.Add(choose);
        dl.Children.Add(Toggle(L("Open the folder when a download finishes"), _s.OpenFolderWhenDone, v => _s.OpenFolderWhenDone = v));
        dl.Children.Add(Toggle(L("Read video links I copy (fills the link box when Jukto comes to the front)"), _s.WatchClipboard, v => _s.WatchClipboard = v));
        dl.Children.Add(Toggle(L("Continue unfinished downloads when Jukto starts"), _s.ResumeOnLaunch, v => _s.ResumeOnLaunch = v));
        stack.Children.Add(Ui.Card(dl));

        // Speed
        var sp = new StackPanel();
        sp.Children.Add(Ui.Text(L("Speed"), 14, FontWeights.Bold));
        var lbl = Ui.Text("", 12.5, brush: "TextSecondary"); lbl.Margin = new Thickness(0, 6, 0, 4);
        var slider = new Slider { Minimum = 1, Maximum = AppInfo.MaxDownloadThreads, Value = _s.Threads, IsSnapToTickEnabled = true, TickFrequency = 1 };
        void Label() => lbl.Text = L("{0} parallel connections per download (more is faster; a few sites limit it, Jukto then drops to 4 by itself)", (int)slider.Value);
        Label();
        slider.ValueChanged += (_, _) => { _s.DownloadThreads = (int)slider.Value; Label(); };
        sp.Children.Add(lbl); sp.Children.Add(slider);
        stack.Children.Add(Ui.Card(sp));

        // Appearance
        var ap = new StackPanel();
        ap.Children.Add(Ui.Text(L("Appearance"), 14, FontWeights.Bold));
        ap.Children.Add(Pills("look", new[] { (L("Dark"), "dark"), (L("Light"), "light") }, _s.Appearance, v => { _s.Appearance = v; App.ApplyTheme(v); }));
        stack.Children.Add(Ui.Card(ap));

        // Chrome extension
        var ce = new StackPanel();
        ce.Children.Add(Ui.Text(L("Chrome extension"), 14, FontWeights.Bold));
        var hint = Ui.Text(L("The look of the Jukto tag above videos in Chrome."), 12.5, brush: "TextSecondary"); hint.Margin = new Thickness(0, 4, 0, 0);
        ce.Children.Add(hint);
        ce.Children.Add(Pills("ext", ChromeExtension.Looks.Select(l => (l.Title, l.Key)).ToArray(), _s.ChromeExtensionLook, v => { _s.ChromeExtensionLook = v; _s.Save(); ChromeExtension.WriteSettings(); }));
        stack.Children.Add(Ui.Card(ce));

        // Updates & components
        var up = new StackPanel();
        up.Children.Add(Ui.Text(L("Updates"), 14, FontWeights.Bold));
        up.Children.Add(Toggle(L("Check for a new Jukto in the background (twice a day)"), _s.CheckUpdatesInBackground, v => _s.CheckUpdatesInBackground = v));
        var tip = Ui.Text(L("Or click \"Jukto …\" at the bottom of the window at any time."), 12.5, brush: "TextSecondary"); tip.Margin = new Thickness(0, 2, 0, 12);
        up.Children.Add(tip);
        _ytdlp = Ui.Text("yt-dlp …", 12.5, brush: "TextSecondary");
        up.Children.Add(_ytdlp);
        var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 8, 0, 0) };
        var upd = Ui.Button(L("Update yt-dlp"), async (b, _) => await UpdateYtDlp((Button)b!)); upd.Margin = new Thickness(0);
        row.Children.Add(upd);
        row.Children.Add(Ui.Button(L("Use the bundled one"), async (_, _) => { Updater.ResetYtDlp(); await ShowYtDlp(); }));
        up.Children.Add(row);
        stack.Children.Add(Ui.Card(up));

        // Help
        var help = new StackPanel();
        help.Children.Add(Ui.Text(L("Help"), 14, FontWeights.Bold));
        var ask = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 10, 0, 0) };
        var report = Ui.Button(L("Report a problem…"), (_, _) => new ReportWindow(null) { Owner = this }.ShowDialog()); report.Margin = new Thickness(0);
        ask.Children.Add(report);
        ask.Children.Add(Ui.Button(L("About Jukto"), (_, _) => new AboutWindow { Owner = this }.ShowDialog()));
        help.Children.Add(ask);
        stack.Children.Add(Ui.Card(help));

        var done = Ui.Button(L("Done"), (_, _) => Close(), accent: true);
        done.HorizontalAlignment = HorizontalAlignment.Right; done.IsDefault = true; done.IsCancel = true;
        stack.Children.Add(done);

        Content = new ScrollViewer { Content = stack, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, MaxHeight = SystemParameters.WorkArea.Height - 80 };
    }

    private async Task ShowYtDlp()
    {
        var v = await YtDlp.VersionAsync();
        var where = AppInfo.YtDlp.StartsWith(AppInfo.UpdatedBin, StringComparison.OrdinalIgnoreCase) ? L("updated in Jukto") : L("bundled");
        _ytdlp.Text = v != null ? L("yt-dlp {0} ({1}) — sites change often; if a site stops working, update it.", v, where) : L("yt-dlp is missing — reinstall Jukto.");
    }

    private async Task UpdateYtDlp(Button b)
    {
        b.IsEnabled = false;
        try
        {
            var msg = await Updater.UpdateYtDlpAsync(new Progress<double>(p => _ytdlp.Text = L("Downloading yt-dlp… {0}%", $"{p * 100:0}")));
            await ShowYtDlp();
            Dialog.Info(this, "yt-dlp", msg);
        }
        catch (Exception e) { await ShowYtDlp(); Dialog.Info(this, L("Couldn't update yt-dlp"), e.Message); }
        finally { b.IsEnabled = true; }
    }

    private void ChooseFolder()
    {
        var dlg = new Microsoft.Win32.OpenFolderDialog { Title = L("Save downloads to"), InitialDirectory = _s.SaveDirectory };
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
