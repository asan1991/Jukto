using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Jukto.Services;
using Jukto.Views;

namespace Jukto;

public partial class MainWindow : Window
{
    private readonly bool _preview;
    private VideoMetadata? _metadata;
    private CancellationTokenSource? _analyzeCts;
    private string? _lastClipboard;
    private bool _updating;
    private readonly DispatcherTimer _updateTimer = new() { Interval = TimeSpan.FromHours(12) };

    private OutputFormat _format;
    private int? _height;
    private SubtitleMode _subs = SubtitleMode.Off;
    private CoverMode _cover = CoverMode.Off;

    private static readonly (string label, int? h)[] Heights =
        { ("Max", null), ("8K", 4320), ("4K", 2160), ("1440p", 1440), ("1080p", 1080), ("720p", 720), ("480p", 480), ("360p", 360) };

    public MainWindow(bool preview = false)
    {
        _preview = preview;
        InitializeComponent();
        var s = Settings.Current;
        Width = Math.Max(MinWidth, s.WindowWidth);
        Height = Math.Max(MinHeight, s.WindowHeight);
        _format = s.Format switch { "webm" => OutputFormat.Webm, "mp3" => OutputFormat.Mp3, _ => OutputFormat.Mp4 };
        _height = int.TryParse(s.Resolution, out var h) ? h : null;

        Native.StyleWindow(this);
        VersionText.Text = $"Jukto v{AppInfo.Version}";
        ThemeButton.Content = App.IsDark ? "\uE708" : "\uE706";
        DownloadList.ItemsSource = DownloadManager.Shared.Items;
        DownloadManager.Shared.Items.CollectionChanged += (_, _) => RefreshStatus();
        DownloadManager.Shared.Finished += OnFinished;
        UpdateFolderText();
        BuildPills();

        Drop += OnDrop;
        DragOver += (_, e) => { e.Effects = e.Data.GetDataPresent(DataFormats.Text) || e.Data.GetDataPresent("UniformResourceLocatorW") ? DragDropEffects.Copy : DragDropEffects.None; e.Handled = true; };
        Activated += (_, _) => CheckClipboard();
        Closing += (_, _) => { if (_preview) return; s.WindowWidth = ActualWidth; s.WindowHeight = ActualHeight; s.Save(); };
        Closed += (_, _) => { foreach (var i in DownloadManager.Shared.Items.Where(i => i.IsActive).ToList()) i.Handle.Cancel(); };

        if (preview) { Width = 920; Loaded += (_, _) => ShowDesignPreview(); return; }

        Loaded += async (_, _) =>
        {
            _ = Task.Run(() => YtDlp.RemoveStaleLeftovers(Settings.Current.SaveDirectory));
            var v = await YtDlp.VersionAsync();
            ToolText.Text = v != null ? $"yt-dlp {v}" : "yt-dlp missing";
            if (Reporter.TakeLastCrash() is { } crash)
            {
                var ask = Dialog.Ask(this, "Jukto quit unexpectedly last time",
                    "Would you like to send a short report so it can be fixed? You'll see everything before it is sent.", "Report…", "Not now");
                if (ask) new ReportWindow(crash) { Owner = this }.ShowDialog();
            }
            if (Settings.Current.CheckUpdatesInBackground)
            {
                await Task.Delay(8000);
                await BackgroundUpdateCheck();
            }
        };
        _updateTimer.Tick += async (_, _) => { if (Settings.Current.CheckUpdatesInBackground) await BackgroundUpdateCheck(); };
        _updateTimer.Start();
    }

    // MARK: pills
    private void BuildPills()
    {
        Pills(FormatPills, "fmt", new[] { ("MP4", (object)OutputFormat.Mp4), ("WEBM", OutputFormat.Webm), ("MP3", OutputFormat.Mp3) }, _format, v =>
        {
            _format = (OutputFormat)v;
            Settings.Current.Format = _format.ToString().ToLowerInvariant(); Settings.Current.Save();
            RefreshOptions();
        });
        Pills(SubtitlePills, "subs", new[] { ("Off", (object)SubtitleMode.Off), ("Embed", SubtitleMode.Embed), (".srt file", SubtitleMode.Srt) }, _subs, v =>
        {
            _subs = (SubtitleMode)v; RefreshOptions();
        });
        Pills(CoverPills, "cover", new[] { ("Off", (object)CoverMode.Off), ("File (.jpg)", CoverMode.File), ("Embed", CoverMode.Embed) }, _cover, v => _cover = (CoverMode)v);
        RefreshOptions();
    }

    private static void Pills(Panel panel, string group, (string label, object value)[] items, object selected, Action<object> onChange)
    {
        panel.Children.Clear();
        foreach (var (label, value) in items)
        {
            var rb = new RadioButton { Content = label, GroupName = group, Tag = value, Style = (Style)Application.Current.FindResource("Pill"), IsChecked = Equals(value, selected) };
            rb.Checked += (_, _) => onChange(value);
            panel.Children.Add(rb);
        }
    }

    private void RefreshOptions()
    {
        var audio = _format == OutputFormat.Mp3;
        ResolutionLabel.Visibility = ResolutionPills.Visibility = audio ? Visibility.Collapsed : Visibility.Visible;
        SubsLabel.Visibility = SubsRow.Visibility = audio ? Visibility.Collapsed : Visibility.Visible;

        // resolutions above what the video has are greyed out
        var max = _metadata?.MaxHeight;
        if (_height is { } want && max is { } m && want > m) _height = null;
        ResolutionPills.Children.Clear();
        foreach (var (label, h) in Heights)
        {
            var rb = new RadioButton { Content = label, GroupName = "res", Style = (Style)FindResource("Pill"), IsChecked = h == _height };
            if (h is { } hh && max is { } mm && hh > mm) rb.IsEnabled = false;
            if (h is 4320 && max is null) rb.Visibility = Visibility.Visible;
            var value = h;
            rb.Checked += (_, _) => { _height = value; Settings.Current.Resolution = value?.ToString() ?? "best"; Settings.Current.Save(); };
            ResolutionPills.Children.Add(rb);
        }

        var tracks = _metadata?.SubtitleTracks ?? new List<SubtitleTrack>();
        foreach (RadioButton rb in SubtitlePills.Children)
            rb.IsEnabled = (SubtitleMode)rb.Tag == SubtitleMode.Off || tracks.Count > 0 || _metadata == null;
        if (_metadata != null && tracks.Count == 0 && _subs != SubtitleMode.Off)
        {
            _subs = SubtitleMode.Off;
            foreach (RadioButton rb in SubtitlePills.Children) rb.IsChecked = (SubtitleMode)rb.Tag == SubtitleMode.Off;
        }
        if (!ReferenceEquals(SubLang.ItemsSource, tracks))
        {
            SubLang.ItemsSource = tracks;
            var ui = System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName;
            SubLang.SelectedItem = tracks.FirstOrDefault(t => !t.IsAuto && t.Code.StartsWith(ui)) ?? tracks.FirstOrDefault(t => !t.IsAuto) ?? tracks.FirstOrDefault();
        }
        SubLang.Visibility = _subs != SubtitleMode.Off && tracks.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    // MARK: link
    private void UrlBox_KeyDown(object sender, KeyEventArgs e) { if (e.Key == Key.Enter) Analyze(); }
    private void UrlBox_TextChanged(object sender, TextChangedEventArgs e) { }
    private void Analyze_Click(object sender, RoutedEventArgs e) => Analyze();

    private void Paste_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            if (Clipboard.ContainsText())
            {
                UrlBox.Text = Clipboard.GetText().Trim();
                _lastClipboard = UrlBox.Text;
                Analyze();
            }
        }
        catch { }
    }

    private void CheckClipboard()
    {
        if (_preview || !Settings.Current.WatchClipboard) return;
        try
        {
            if (!Clipboard.ContainsText()) return;
            var t = Clipboard.GetText().Trim();
            if (t == _lastClipboard) return;
            _lastClipboard = t;
            if (t.Length < 2000 && Uri.TryCreate(t, UriKind.Absolute, out var u) && (u.Scheme == "http" || u.Scheme == "https")
                && t != UrlBox.Text.Trim() && DownloadManager.Shared.Items.All(i => i.Metadata.OriginalUrl != t))
            {
                UrlBox.Text = t;
                Analyze();
            }
        }
        catch { }
    }

    private void OnDrop(object sender, DragEventArgs e)
    {
        var text = e.Data.GetData(DataFormats.UnicodeText) as string ?? e.Data.GetData(DataFormats.Text) as string;
        if (string.IsNullOrWhiteSpace(text)) return;
        UrlBox.Text = text.Trim().Split('\n')[0].Trim();
        Analyze();
    }

    public async void Analyze(VideoMetadata? fallback = null)
    {
        var url = UrlBox.Text.Trim();
        if (url.Length == 0) return;
        if (!url.Contains("://")) url = "https://" + url;
        _analyzeCts?.Cancel();
        var cts = _analyzeCts = new CancellationTokenSource();
        _metadata = null;
        PreviewCard.Visibility = Visibility.Collapsed;
        DownloadButton.IsEnabled = false;
        AnalyzeButton.IsEnabled = false;
        ShowMessage(null);
        SetStatus("Reading the page…", busy: true);
        try
        {
            var md = await Task.Run(() => YtDlp.FetchMetadataAsync(url, cts.Token));
            if (cts.IsCancellationRequested) return;
            ShowMetadata(md);
            SetStatus("Ready");
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            if (cts.IsCancellationRequested) return;
            if (fallback != null) { ShowMetadata(fallback); SetStatus("Ready"); return; }
            ShowMessage(ex.Message, error: true);
            SetStatus("Couldn't read this link", error: true);
            Log.Record("analyze", $"{PlatformInfo.Detect(url).DisplayName()}: {ex.Message}");
        }
        finally { if (_analyzeCts == cts) AnalyzeButton.IsEnabled = true; }
    }

    private void ShowMetadata(VideoMetadata md)
    {
        _metadata = md;
        TitleText.Text = md.Title;
        UploaderText.Text = md.Uploader ?? "";
        QualityText.Text = md.QualityText;
        DurationText.Text = md.DurationText;
        DurationBadge.Visibility = md.Duration is > 0 ? Visibility.Visible : Visibility.Collapsed;
        PlatformText.Text = md.Platform.DisplayName();
        var tint = (Color)ColorConverter.ConvertFromString(md.Platform.Tint());
        PlatformText.Foreground = new SolidColorBrush(tint);
        PlatformPill.Background = new SolidColorBrush(Color.FromArgb(0x2E, tint.R, tint.G, tint.B));
        Thumb.ImageSource = null;
        if (md.Thumbnail is { } th && Uri.TryCreate(th, UriKind.Absolute, out var tu) && tu.Scheme == "https")
        {
            try
            {
                var bmp = new BitmapImage();
                bmp.BeginInit(); bmp.UriSource = tu; bmp.DecodePixelWidth = 352; bmp.CacheOption = BitmapCacheOption.OnLoad; bmp.EndInit();
                Thumb.ImageSource = bmp;
            }
            catch { }
        }
        PreviewCard.Visibility = Visibility.Visible;
        DownloadButton.IsEnabled = true;
        RefreshOptions();
    }

    // MARK: download
    private DownloadOptions CurrentOptions()
    {
        var o = new DownloadOptions
        {
            Format = _format,
            Height = _format == OutputFormat.Mp3 ? null : _height,
            Subtitles = _format == OutputFormat.Mp3 ? SubtitleMode.Off : _subs,
            SubtitleTrack = SubLang.SelectedItem as SubtitleTrack,
            Cover = _cover,
            ClipStart = Format.ParseTime(ClipFrom.Text),
            ClipEnd = Format.ParseTime(ClipTo.Text),
        };
        if (o.ClipStart is 0 && o.ClipEnd == null) o.ClipStart = null;
        return o;
    }

    private void Download_Click(object sender, RoutedEventArgs e)
    {
        if (_metadata == null) return;
        var o = CurrentOptions();
        if ((!string.IsNullOrWhiteSpace(ClipFrom.Text) && o.ClipStart == null && o.ClipEnd == null) ||
            (o.ClipStart is { } a && o.ClipEnd is { } b && b - a < 1))
        {
            ShowMessage("Trim: write times like 1:23 or 0:01:23, and the end must come after the start.", error: true);
            return;
        }
        var dir = Settings.Current.SaveDirectory;
        try { Directory.CreateDirectory(dir); }
        catch { ShowMessage("The save folder can't be used. Choose another one.", error: true); return; }
        DownloadManager.Shared.Enqueue(_metadata, o, dir);
        ShowMessage(null);
        ClipFrom.Text = ClipTo.Text = "";
        RefreshStatus();
    }

    private void OnFinished(DownloadItem item)
    {
        RefreshStatus();
    }

    private void RefreshStatus()
    {
        var items = DownloadManager.Shared.Items;
        DownloadsHeader.Visibility = items.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        var active = items.Count(i => i.IsActive);
        if (active > 0) SetStatus(active == 1 ? "Downloading 1 video…" : $"Downloading {active} videos…", busy: true);
        else if (StatusText.Text.StartsWith("Downloading")) SetStatus("Ready");
    }

    private static DownloadItem? Row(object sender) => (sender as FrameworkElement)?.DataContext as DownloadItem;
    private void RowOpen_Click(object sender, RoutedEventArgs e) { if (Row(sender)?.FilePath is { } p) DownloadManager.Open(p); }
    private void RowShow_Click(object sender, RoutedEventArgs e) { if (Row(sender)?.FilePath is { } p) DownloadManager.ShowInExplorer(p); }
    private void RowCancel_Click(object sender, RoutedEventArgs e) { if (Row(sender) is { } r) DownloadManager.Shared.Cancel(r); }
    private void RowRemove_Click(object sender, RoutedEventArgs e) { if (Row(sender) is { } r) DownloadManager.Shared.Remove(r); }
    private void RowRetry_Click(object sender, RoutedEventArgs e)
    {
        if (Row(sender) is not { } r) return;
        DownloadManager.Shared.Remove(r);
        DownloadManager.Shared.Enqueue(r.Metadata, r.Options, r.Directory);
    }
    private void ClearFinished_Click(object sender, RoutedEventArgs e) { DownloadManager.Shared.ClearFinished(); RefreshStatus(); }

    // MARK: folder
    private void UpdateFolderText()
    {
        var d = Settings.Current.SaveDirectory;
        FolderText.Text = Path.GetFileName(d.TrimEnd('\\')) is { Length: > 0 } n ? n : d;
        FolderButton.ToolTip = d;
    }

    private void Folder_Click(object sender, RoutedEventArgs e)
    {
        var dlg = new Microsoft.Win32.OpenFolderDialog { Title = "Save downloads to", InitialDirectory = Settings.Current.SaveDirectory };
        if (dlg.ShowDialog(this) == true)
        {
            Settings.Current.SaveDirectory = dlg.FolderName;
            Settings.Current.Save();
            UpdateFolderText();
        }
    }

    // MARK: header
    private void Theme_Click(object sender, RoutedEventArgs e)
    {
        Settings.Current.Appearance = App.IsDark ? "light" : "dark";
        Settings.Current.Save();
        App.ApplyTheme(Settings.Current.Appearance);
        ThemeButton.Content = App.IsDark ? "\uE708" : "\uE706";
    }

    private void Settings_Click(object sender, RoutedEventArgs e)
    {
        new SettingsWindow { Owner = this }.ShowDialog();
        UpdateFolderText();
        ThemeButton.Content = App.IsDark ? "\uE708" : "\uE706";
        _ = RefreshToolVersion();
    }

    private async Task RefreshToolVersion()
    {
        var v = await YtDlp.VersionAsync();
        ToolText.Text = v != null ? $"yt-dlp {v}" : "yt-dlp missing";
    }

    private void About_Click(object sender, RoutedEventArgs e) => new AboutWindow { Owner = this }.ShowDialog();
    private void Report_Click(object sender, RoutedEventArgs e) => new ReportWindow(null) { Owner = this }.ShowDialog();

    private void AddToChrome_Click(object sender, RoutedEventArgs e)
    {
        var text = ChromeExtension.Install();
        Dialog.Info(this, "Jukto for Chrome", text);
    }

    // MARK: updates — click on "Jukto v…"
    private async void Version_Click(object sender, RoutedEventArgs e)
    {
        if (_updating) return;
        _updating = true;
        SetStatus("Checking for updates…", busy: true);
        try
        {
            var plan = await Updater.CheckAsync();
            if (plan == null) { SetStatus("Ready"); Dialog.Info(this, "Jukto is up to date", $"You have the latest version, {AppInfo.Version}."); return; }
            await OfferUpdate(plan);
        }
        catch (Exception ex)
        {
            SetStatus("Ready");
            Dialog.Info(this, "Couldn't check for updates", ex.Message);
        }
        finally { _updating = false; if (StatusText.Text.StartsWith("Checking")) SetStatus("Ready"); }
    }

    private async Task BackgroundUpdateCheck()
    {
        if (_updating) return;
        try
        {
            var plan = await Updater.CheckAsync();
            if (plan != null)
            {
                VersionText.Text = $"Update to v{plan.Version}";
                VersionText.Foreground = (Brush)FindResource("Accent");
            }
        }
        catch { }
    }

    private async Task OfferUpdate(UpdatePlan plan)
    {
        var size = plan.DownloadSize > 0 ? Format.Bytes(plan.DownloadSize) : "";
        var how = plan.UsePatch
            ? $"Only the changed files are downloaded ({size}); Jukto restarts by itself."
            : $"The full installer is downloaded ({size}); Jukto closes and reopens by itself.";
        var active = DownloadManager.Shared.Items.Count(i => i.IsActive);
        var warn = active > 0 ? $"\n\n{active} download(s) still running will be stopped (they continue from where they were when you start them again)." : "";
        if (!Dialog.Ask(this, $"Jukto {plan.Version} is available", $"You have {AppInfo.Version}. {how}{warn}", "Update now", "Later"))
        { SetStatus("Ready"); return; }

        SetStatus("Downloading the update… 0%", busy: true);
        var progress = new Progress<double>(p => SetStatus($"Downloading the update… {p * 100:0}%", busy: true));
        try
        {
            await Updater.InstallAsync(plan, progress);
            foreach (var i in DownloadManager.Shared.Items.Where(i => i.IsActive).ToList()) i.Handle.Cancel();
            Application.Current.Shutdown();
        }
        catch (Exception ex)
        {
            SetStatus("Update failed", error: true);
            Dialog.Info(this, "The update didn't finish", ex.Message + "\n\nYou can always download Jukto from GitHub.");
        }
    }

    // MARK: status
    private void SetStatus(string text, bool busy = false, bool error = false)
    {
        StatusText.Text = text;
        StatusDot.Fill = (Brush)FindResource(error ? "Danger" : busy ? "Accent" : "Success");
    }

    private void ShowMessage(string? text, bool error = false)
    {
        if (string.IsNullOrEmpty(text)) { MessageBar.Visibility = Visibility.Collapsed; return; }
        MessageText.Text = text;
        MessageIcon.Text = error ? "\uE783" : "\uE946";
        MessageIcon.Foreground = (Brush)FindResource(error ? "Danger" : "Accent");
        MessageText.Foreground = (Brush)FindResource("Text");
        MessageBar.Visibility = Visibility.Visible;
    }

    // MARK: links from the browser extension / second start
    public void HandleArgs(string[] args)
    {
        var link = args.FirstOrDefault(a => a.StartsWith(BrowserLink.Scheme + ":", StringComparison.OrdinalIgnoreCase));
        if (link != null && BrowserLink.Parse(link) is { } req) HandleBrowser(req);
        if (args.Length > 0 && !_preview) BringToFront();
    }

    private void BringToFront()
    {
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
        Topmost = true; Topmost = false;
        Focus();
    }

    private static VideoMetadata StreamJob(BrowserRequest r, string media) => new()
    {
        Title = r.Title ?? new Uri(r.Page).Host, Uploader = new Uri(r.Page).Host, Platform = Platform.Web,
        OriginalUrl = r.Page, DownloadUrl = media, Referer = r.Page, Sniffed = true,
    };

    private async void HandleBrowser(BrowserRequest r)
    {
        _lastClipboard = r.Page;
        if (r.Mode == "open")
        {
            UrlBox.Text = r.Page;
            Analyze(r.Media != null ? StreamJob(r, r.Media) : null);
            return;
        }
        var o = new DownloadOptions { Format = r.Mode == "mp3" ? OutputFormat.Mp3 : (_format == OutputFormat.Mp3 ? OutputFormat.Mp4 : _format) };
        var dir = Settings.Current.SaveDirectory;
        var shown = new VideoMetadata { Title = r.Title ?? new Uri(r.Page).Host, Platform = PlatformInfo.Detect(r.Page), OriginalUrl = r.Page, DownloadUrl = r.Page };
        var row = DownloadManager.Shared.ShowPreparing(shown, o, dir, "Reading the page…");
        RefreshStatus();
        try
        {
            var md = await Task.Run(() => YtDlp.FetchMetadataAsync(r.Page, CancellationToken.None));
            DownloadManager.Shared.Remove(row);
            if (row.Handle.IsCancelled) return;
            DownloadManager.Shared.Enqueue(md, o, dir);
        }
        catch (Exception ex)
        {
            DownloadManager.Shared.Remove(row);
            if (row.Handle.IsCancelled) return;
            if (r.Media != null) DownloadManager.Shared.Enqueue(StreamJob(r, r.Media), o, dir);
            else
            {
                UrlBox.Text = r.Page;
                ShowMessage(ex.Message, error: true);
                BringToFront();
            }
        }
        RefreshStatus();
    }

    // MARK: design preview (CI screenshots, no network)
    private async void ShowDesignPreview()
    {
        UrlBox.Text = "https://www.youtube.com/watch?v=4FS0R2_Oq1w";
        var md = new VideoMetadata
        {
            Title = "Sample video — design preview", Uploader = "Jukto", Duration = 754, Platform = Platform.YouTube,
            OriginalUrl = UrlBox.Text, DownloadUrl = UrlBox.Text, MaxHeight = 4320,
            SubtitleTracks = new() { new("en", "English", false), new("ru", "Russian", false) },
        };
        ShowMetadata(md);
        ToolText.Text = "yt-dlp 2026.12.12";
        var done = new DownloadItem(md, new DownloadOptions { Height = 2160 }, Settings.DefaultSaveDirectory())
        { FilePath = @"C:\Users\you\Downloads\Sample video_Jukto_12-00-00_17-12-2026.mp4" };
        done.State = DownloadState.Done;
        var running = new DownloadItem(new VideoMetadata { Title = "Another clip from Instagram", Platform = Platform.Instagram }, new DownloadOptions(), "");
        running.State = DownloadState.Downloading;
        running.Apply(new ProgressUpdate(0.62, "18.4 MB/s", "0:07", "212.6 MB"));
        DownloadManager.Shared.Items.Add(running);
        DownloadManager.Shared.Items.Add(done);
        RefreshStatus();

        var args = App.StartArgs;
        var i = Array.IndexOf(args, "--screenshot");
        if (i >= 0 && i + 1 < args.Length)
        {
            await Task.Delay(1500);
            SaveScreenshot(args[i + 1]);
            Application.Current.Shutdown();
        }
    }

    /// Renders the window's content at 920×1010 whatever the screen size (CI runners have a 1024×768 screen).
    private void SaveScreenshot(string path)
    {
        const double W = 920, H = 1010, scale = 2.0;
        Root.Measure(new Size(W, H));
        Root.Arrange(new Rect(0, 0, W, H));
        var rtb = new RenderTargetBitmap((int)(W * scale), (int)(H * scale), 96 * scale, 96 * scale, PixelFormats.Pbgra32);
        var v = new DrawingVisual();
        using (var dc = v.RenderOpen())
        {
            dc.DrawRectangle((Brush)FindResource("WindowBg"), null, new Rect(0, 0, W, H));
            dc.DrawRectangle(new VisualBrush(Root) { Stretch = Stretch.None, AlignmentX = AlignmentX.Left, AlignmentY = AlignmentY.Top,
                                                     ViewboxUnits = BrushMappingMode.Absolute, Viewbox = new Rect(0, 0, W, H) },
                             null, new Rect(0, 0, W, H));
        }
        rtb.Render(v);
        var enc = new PngBitmapEncoder();
        enc.Frames.Add(BitmapFrame.Create(rtb));
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
        using var fs = File.Create(path);
        enc.Save(fs);
    }
}
