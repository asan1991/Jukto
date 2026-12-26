using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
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
    /// Trim: on/off and the chosen part in seconds (as on the Mac: a toggle, then start / end and a range bar).
    private bool _clipOn;
    private double _clipStart, _clipEnd;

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
        StateChanged += (_, _) => FitFrame();
        SourceInitialized += (_, _) => HwndSource.FromHwnd(new WindowInteropHelper(this).Handle)?.AddHook(WndProc);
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
        Closing += (_, _) => { if (_preview) return; s.WindowWidth = RestoreBounds.Width is > 0 and var rw ? rw : ActualWidth; s.WindowHeight = RestoreBounds.Height is > 0 and var rh ? rh : ActualHeight; s.Save(); };
        Closed += (_, _) => { foreach (var i in DownloadManager.Shared.Items.Where(i => i.IsActive).ToList()) i.Handle.Cancel(); };

        if (preview) { Width = 944; Loaded += (_, _) => ShowDesignPreview(); return; }

        Loaded += async (_, _) =>
        {
            _ = Task.Run(() => YtDlp.RemoveStaleLeftovers(Settings.Current.SaveDirectory));
            await Task.Delay(2500);      // the one kept ready for the first link starts before this
            await RefreshToolVersion();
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
        PreviewCard.Visibility = OptionsCard.Visibility = ClipCard.Visibility = ActionRow.Visibility = Visibility.Collapsed;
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
        PreviewCard.Visibility = OptionsCard.Visibility = ActionRow.Visibility = Visibility.Visible;
        DownloadButton.IsEnabled = true;
        // a new video starts untrimmed; Trim needs the video's length
        _clipOn = false;
        TrimToggle.IsChecked = false;
        TrimToggle.IsEnabled = md.Duration is > 1;
        TrimToggle.ToolTip = md.Duration is > 1 ? "Download only a part of the video" : "This video's length is unknown, so it can't be trimmed";
        ClipCard.Visibility = Visibility.Collapsed;
        _clipStart = 0; _clipEnd = md.Duration ?? 0;
        RefreshOptions();
    }

    // MARK: trim
    private void Trim_Click(object sender, RoutedEventArgs e)
    {
        if (!(_metadata?.Duration > 1)) { TrimToggle.IsChecked = false; return; }
        _clipOn = TrimToggle.IsChecked == true;
        if (_clipOn && _clipEnd <= _clipStart) { _clipStart = 0; _clipEnd = _metadata!.Duration ?? 0; }
        ClipCard.Visibility = _clipOn ? Visibility.Visible : Visibility.Collapsed;
        RefreshClip();
    }

    private void RefreshClip()
    {
        var d = _metadata?.Duration ?? 0;
        ClipBar.Duration = Math.Max(1, d);
        ClipBar.Start = _clipStart;
        ClipBar.End = _clipEnd;
        if (!ClipStartBox.IsKeyboardFocused) ClipStartBox.Text = Format.Timecode(_clipStart);
        if (!ClipEndBox.IsKeyboardFocused) ClipEndBox.Text = Format.Timecode(_clipEnd);
        ClipLengthText.Text = Format.Timecode(Math.Max(0, _clipEnd - _clipStart));
    }

    private void ClipBar_Changed(object sender, RoutedEventArgs e)
    {
        _clipStart = ClipBar.Start; _clipEnd = ClipBar.End;
        Keyboard.ClearFocus();
        RefreshClip();
    }

    private void ClipBox_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key != Key.Enter) return;
        CommitClipBox((TextBox)sender);
        Keyboard.ClearFocus();
        e.Handled = true;
    }

    private void ClipBox_Commit(object sender, KeyboardFocusChangedEventArgs e) => CommitClipBox((TextBox)sender);

    /// A typed time ("1:23", "0:01:23", "83"): kept inside the video and at least a second away from the other end.
    private void CommitClipBox(TextBox box)
    {
        var d = _metadata?.Duration ?? 0;
        if (Format.ParseTime(box.Text) is { } t && d > 0)
        {
            if (box == ClipStartBox) _clipStart = Math.Clamp(t, 0, Math.Max(0, _clipEnd - 1));
            else _clipEnd = Math.Clamp(t, Math.Min(d, _clipStart + 1), d);
        }
        box.Text = Format.Timecode(box == ClipStartBox ? _clipStart : _clipEnd);
        RefreshClip();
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
        };
        var d = _metadata?.Duration ?? 0;
        if (_clipOn && d > 0 && (_clipStart > 0.5 || _clipEnd < d - 0.5))
        {
            o.ClipStart = _clipStart;
            o.ClipEnd = _clipEnd >= d - 0.5 ? null : _clipEnd;   // to the end: no end time
        }
        return o;
    }

    private void Download_Click(object sender, RoutedEventArgs e)
    {
        if (_metadata == null) return;
        if (ClipStartBox.IsKeyboardFocused) CommitClipBox(ClipStartBox);
        if (ClipEndBox.IsKeyboardFocused) CommitClipBox(ClipEndBox);
        var o = CurrentOptions();
        if (o.ClipStart is { } a && o.ClipEnd is { } b && b - a < 1)
        {
            ShowMessage("Trim: the end must be at least a second after the start.", error: true);
            return;
        }
        var dir = Settings.Current.SaveDirectory;
        try { Directory.CreateDirectory(dir); }
        catch { ShowMessage("The save folder can't be used. Choose another one.", error: true); return; }
        DownloadManager.Shared.Enqueue(_metadata, o, dir);
        ShowMessage(null);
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
        if (active > 0 && !_taskbarTimer.IsEnabled) { _taskbarTimer.Tick -= TaskbarTick; _taskbarTimer.Tick += TaskbarTick; _taskbarTimer.Start(); }
        TaskbarTick(null, EventArgs.Empty);
    }

    /// Downloads started from the browser don't bring the window up, so their progress shows on Jukto's taskbar button.
    private readonly DispatcherTimer _taskbarTimer = new() { Interval = TimeSpan.FromMilliseconds(500) };
    private void TaskbarTick(object? sender, EventArgs e)
    {
        var active = DownloadManager.Shared.Items.Where(i => i.IsActive).ToList();
        if (active.Count == 0)
        {
            _taskbarTimer.Stop();
            Taskbar.ProgressState = System.Windows.Shell.TaskbarItemProgressState.None;
            return;
        }
        var known = active.Where(i => !i.Indeterminate).ToList();
        if (known.Count == 0) { Taskbar.ProgressState = System.Windows.Shell.TaskbarItemProgressState.Indeterminate; return; }
        Taskbar.ProgressState = System.Windows.Shell.TaskbarItemProgressState.Normal;
        Taskbar.ProgressValue = known.Average(i => i.Progress);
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
        ClipBar.InvalidateVisual();
    }

    // MARK: window frame (own title-bar buttons; continuous corners except when maximized)
    private void Min_Click(object sender, RoutedEventArgs e) => WindowState = WindowState.Minimized;
    private void Max_Click(object sender, RoutedEventArgs e) => WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
    private void Close_Click(object sender, RoutedEventArgs e) => Close();

    private void FitFrame()
    {
        var max = WindowState == WindowState.Maximized;
        Frame.Margin = new Thickness(max ? 0 : 12);
        WindowShape.CornerRadius = WindowRim.CornerRadius = max ? 0 : 14;
        ShadowShape.Visibility = WindowRim.Visibility = max ? Visibility.Collapsed : Visibility.Visible;
        MaxButton.Content = max ? "\uE923" : "\uE922";
        MaxButton.ToolTip = max ? "Restore" : "Maximize";
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        // a window without a system frame would cover the taskbar when maximized: keep it to the work area
        if (msg == 0x0024 /* WM_GETMINMAXINFO */) Native.FitMaximized(hwnd, lParam, unbounded: _preview);
        return IntPtr.Zero;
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
        if (link != null && BrowserLink.Parse(link) is { } req)
        {
            // A download from the browser just joins the list: no window comes up (progress shows on the taskbar button).
            HandleBrowser(req);
            return;
        }
        // a second start of Jukto (Start menu, taskbar): show this window
        if (!_preview && args.All(a => !a.StartsWith("--"))) BringToFront();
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

    /// A click in the browser (jukto:// link or the local bridge).
    public async void HandleBrowser(BrowserRequest r)
    {
        _lastClipboard = r.Page;
        if (r.Mode == "open")
        {
            UrlBox.Text = r.Page;
            Analyze(r.Media != null ? StreamJob(r, r.Media) : null);
            if (!_preview) BringToFront();
            return;
        }
        var o = new DownloadOptions { Format = r.Mode == "mp3" ? OutputFormat.Mp3 : (_format == OutputFormat.Mp3 ? OutputFormat.Mp4 : _format) };
        var dir = Settings.Current.SaveDirectory;
        var shown = new VideoMetadata { Title = r.Title ?? new Uri(r.Page).Host, Platform = PlatformInfo.Detect(r.Page), OriginalUrl = r.Page, DownloadUrl = r.Page };
        var row = DownloadManager.Shared.ShowPreparing(shown, o, dir, "Reading the page…");
        RefreshStatus();
        try
        {
            // the page is often already being read: the pointer rested on the Jukto tag before the click
            var md = await Prefetch.Get(r.Page);
            Prefetch.Forget(r.Page);
            DownloadManager.Shared.Remove(row);
            if (row.Handle.IsCancelled) return;
            DownloadManager.Shared.Enqueue(md, o, dir);
        }
        catch (Exception ex)
        {
            Prefetch.Forget(r.Page);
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
        TrimToggle.IsChecked = true;
        Trim_Click(TrimToggle, new RoutedEventArgs());
        _clipStart = 83; _clipEnd = 245;
        RefreshClip();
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
            await SaveScreenshot(args[i + 1]);
            Application.Current.Shutdown();
        }
    }

    /// Renders the window (its rounded frame and shadow on a transparent background) with the content at 920×1010,
    /// whatever the screen size (CI runners have a 1024×768 screen): the window itself is made that big first
    /// (WM_GETMINMAXINFO lets a preview window grow past the screen), so the layout is the real one.
    private async Task SaveScreenshot(string path)
    {
        const double W = 920, H = 1010, M = 12, scale = 2.0;
        double fw = W + 2 * M, fh = H + 2 * M;
        WindowState = WindowState.Normal;
        Frame.IsHitTestVisible = false;    // the runner's mouse pointer must not leave a button in its hover look
        Left = 0; Top = 0; Width = fw; Height = fh;
        await Dispatcher.InvokeAsync(UpdateLayout, DispatcherPriority.Render);
        await Task.Delay(400);
        UpdateLayout();
        if (Math.Abs(Frame.ActualWidth - W) > 1 || Math.Abs(Frame.ActualHeight - H) > 1)
            throw new InvalidOperationException($"Screenshot: the window is {Frame.ActualWidth}×{Frame.ActualHeight}, not {W}×{H}");
        var rtb = new RenderTargetBitmap((int)(fw * scale), (int)(fh * scale), 96 * scale, 96 * scale, PixelFormats.Pbgra32);
        rtb.Render(Frame);    // at its 12 px margin: the shadow fits around it
        var enc = new PngBitmapEncoder();
        enc.Frames.Add(BitmapFrame.Create(rtb));
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
        using var fs = File.Create(path);
        enc.Save(fs);
    }
}
