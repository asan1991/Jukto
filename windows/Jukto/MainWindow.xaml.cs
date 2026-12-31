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

/// The main window: the picture ("stage") with the link above it, and what goes on around it.
/// MainWindow.Options.cs: the options line. MainWindow.Shelf.cs: downloads, history, the last line.
/// MainWindow.Preview.cs: photographs for the README and CI.
public partial class MainWindow : Window
{
    public static readonly DependencyProperty NarrowProperty = DependencyProperty.Register(nameof(Narrow), typeof(bool), typeof(MainWindow));
    /// The window is too narrow for one line of everything.
    public bool Narrow { get => (bool)GetValue(NarrowProperty); private set => SetValue(NarrowProperty, value); }

    private readonly bool _preview;
    private readonly bool _ready;
    private VideoMetadata? _metadata;
    private CancellationTokenSource? _analyzeCts;
    private string? _lastClipboard, _lastUrl;
    private bool _updating;
    /// The newer version shown in the last line.
    private string? _offered;
    private readonly DispatcherTimer _updateTimer = new() { Interval = TimeSpan.FromHours(12) };

    public MainWindow(bool preview = false)
    {
        _preview = preview;
        InitializeComponent();
        _ready = true;
        var s = Settings.Current;
        Width = Math.Max(MinWidth, s.WindowWidth);
        Height = Math.Max(MinHeight, s.WindowHeight);
        LoadOptions();

        Native.StyleWindow(this);
        StateChanged += (_, _) => FitFrame();
        SourceInitialized += (_, _) => HwndSource.FromHwnd(new WindowInteropHelper(this).Handle)?.AddHook(WndProc);
        Frame.SizeChanged += (_, _) => FitLayout();
        VersionText.Text = $"Jukto {AppInfo.Version}";
        ShowThemeIcon();
        DownloadList.ItemsSource = DownloadManager.Shared.Items;
        HistoryList.ItemsSource = History.Shared.Entries;
        DownloadManager.Shared.Items.CollectionChanged += (_, e) =>
        {
            if (e.Action == System.Collections.Specialized.NotifyCollectionChangedAction.Add) DownloadsTab.IsChecked = true;
            RefreshShelf();
        };
        History.Shared.Entries.CollectionChanged += (_, _) => RefreshShelf();
        DownloadManager.Shared.Finished += _ => RefreshShelf();
        Strip.RangeChanged += Strip_Changed;
        UpdateFolderText();
        ShowStage(StageState.Empty);
        RefreshOptions();
        RefreshShelf();

        LanguageChanged();
        Loc.Shared.PropertyChanged += (_, _) => LanguageChanged();

        Drop += OnDrop;
        DragOver += (_, e) =>
        {
            var link = e.Data.GetDataPresent(DataFormats.Text) || e.Data.GetDataPresent("UniformResourceLocatorW");
            e.Effects = link ? DragDropEffects.Copy : DragDropEffects.None;
            DropMark.Visibility = link ? Visibility.Visible : Visibility.Collapsed;
            e.Handled = true;
        };
        DragLeave += (_, _) => DropMark.Visibility = Visibility.Collapsed;
        Activated += (_, _) => CheckClipboard();
        Closing += (_, _) =>
        {
            if (_preview) return;
            s.WindowWidth = RestoreBounds.Width is > 0 and var rw ? rw : ActualWidth;
            s.WindowHeight = RestoreBounds.Height is > 0 and var rh ? rh : ActualHeight;
            s.Save();
        };
        Closed += (_, _) => DownloadManager.Shared.PrepareForQuit();

        if (preview) { Loaded += (_, _) => ShowDesignPreview(); return; }

        Loaded += async (_, _) =>
        {
            _ = Task.Run(() => YtDlp.RemoveStaleLeftovers(Settings.Current.SaveDirectory));
            DownloadManager.Shared.ResumePending();
            await Task.Delay(2500);      // the one kept ready for the first link starts before this
            await RefreshToolVersion();
            if (Reporter.TakeLastCrash() is { } crash)
            {
                var ask = Dialog.Ask(this, L("Jukto quit unexpectedly last time"),
                    L("Would you like to send a short report so it can be fixed? You'll see everything before it is sent."), L("Report…"), L("Not now"));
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

    // MARK: the language
    /// The texts made in code; those in XAML ({local:Tr …}) follow by themselves.
    private void LanguageChanged()
    {
        foreach (var b in LanguageRow.Children.OfType<RadioButton>()) b.IsChecked = (string)b.Tag == Loc.Shared.Language;
        LanguageNext.Text = Loc.All.First(l => l.Code == Loc.Shared.Language).Short;
        FitFrame();
        UpdateFolderText();
        RefreshLinkField();
        if (_metadata is { } md) ShowFacts(md);
        if (_stage == StageState.Error) ErrorText.Text = SiteError(_error);
        DownloadText.Text = _justAdded ? L("Added") : L("Download");
        RefreshOptions();
        RefreshShelf();
        foreach (var i in DownloadManager.Shared.Items) i.LanguageChanged();
        foreach (var e in History.Shared.Entries) e.LanguageChanged();
        if (_offered != null && !_updating) ShowVersion(L("Update to {0}", _offered), important: true);
    }

    private void Language_Click(object sender, RoutedEventArgs e) => Loc.Choose((string)((FrameworkElement)sender).Tag);
    /// In a narrow window: one button, a click goes to the next language.
    private void LanguageNext_Click(object sender, RoutedEventArgs e) =>
        Loc.Choose(Loc.All[(Array.FindIndex(Loc.All, l => l.Code == Loc.Shared.Language) + 1) % Loc.All.Length].Code);

    // MARK: the stage
    private enum StageState { Empty, Reading, Video, Error }
    private StageState _stage;
    private static readonly ResourceDictionary OnPicture = new() { Source = new Uri("Themes/OnPicture.xaml", UriKind.Relative) };

    private void ShowStage(StageState state)
    {
        _stage = state;
        static Visibility On(bool b) => b ? Visibility.Visible : Visibility.Collapsed;
        // Everything but the empty stage lies on a picture (or its dark backing), in both themes.
        Stage.Resources.MergedDictionaries.Clear();
        if (state != StageState.Empty) Stage.Resources.MergedDictionaries.Add(OnPicture);
        EmptyLayer.Visibility = On(state == StageState.Empty);
        PictureLayer.Visibility = On(state != StageState.Empty);
        WordsLayer.Visibility = Work.Visibility = On(state == StageState.Video);
        ReadingLayer.Visibility = On(state == StageState.Reading);
        ErrorLayer.Visibility = On(state == StageState.Error);
        PictureDim.Visibility = On(state != StageState.Video);
        ReadingBar.IsIndeterminate = state == StageState.Reading && SystemParameters.ClientAreaAnimation;
        ReadingBar.Value = 1; ReadingBar.Opacity = ReadingBar.IsIndeterminate ? 1 : 0.6;       // Windows' animations are off: a still line
        if (state != StageState.Video) QualityPopup.IsOpen = MorePopup.IsOpen = false;
        RefreshLinkField();
        FitLayout();
    }

    private int _pictureLoad;
    /// The first of the candidates that exists, filling the stage. A picture taller than it is wide (Shorts, Reels,
    /// stories) stands whole in the middle, over a soft enlarged copy of itself.
    private async void ShowPicture(List<string> candidates, bool keep)
    {
        var mine = ++_pictureLoad;
        if (!keep) { Picture.Source = SoftPicture.Source = null; }
        var found = await Pictures.FirstAsync(candidates, 1920);
        if (mine != _pictureLoad || found == null) return;
        var tall = found.PixelWidth < found.PixelHeight * 1.2;
        var soft = tall ? await Task.Run(() => Pictures.Soft(found)) : null;
        if (mine != _pictureLoad) return;
        Picture.Stretch = tall ? Stretch.Uniform : Stretch.UniformToFill;
        SoftPicture.Source = soft;
        var first = Picture.Source == null;
        Picture.Source = found;
        if (first && SystemParameters.ClientAreaAnimation && !_preview)
            Picture.BeginAnimation(OpacityProperty, new System.Windows.Media.Animation.DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(220)));
        if (await Pictures.FirstAsync(candidates, 360) is { } small && mine == _pictureLoad) Strip.SetCover(small);
    }

    private void ShowMetadata(VideoMetadata md)
    {
        _metadata = md;
        TitleText.Text = md.Title;
        ShowFacts(md);
        ShowStage(StageState.Video);
        ShowPicture(Pictures.Covers(md.Thumbnail, md.OriginalUrl), keep: true);
        ResetOptions();
    }

    private void ShowFacts(VideoMetadata md)
    {
        var facts = new List<string> { md.Platform.DisplayName() };
        if (!string.IsNullOrEmpty(md.Uploader)) facts.Add(md.Uploader);
        if (md.Duration is > 0) facts.Add(Format.Timecode(md.Duration.Value));
        if (md.Offer.Choices.FirstOrDefault() is { } top)
            facts.Add(L("up to {0}", top.Label) + (top.Streams.Max(x => x.Fps) is > 30 and var fps ? ", " + L("{0} fps", fps) : ""));
        else if (md.MaxHeight is { } h) facts.Add(L("up to {0}", Format.HeightName(h)));
        FactsText.Text = string.Join("  ·  ", facts);
        PlayButton.ToolTip = md.Platform is Platform.Web ? L("Play on its page") : L("Play on {0}", md.Platform.DisplayName());
    }

    private void Play_Click(object sender, RoutedEventArgs e) { if (_metadata != null) Ui.OpenUrl(_metadata.OriginalUrl); }

    // MARK: sizes
    /// Everything that depends on the size of the window.
    private void FitLayout()
    {
        if (!_ready || Frame.ActualWidth <= 0) return;
        double w = Frame.ActualWidth, h = Frame.ActualHeight;
        var narrow = w < 760;
        Narrow = narrow;
        double side = narrow ? 16 : 24;
        WordsLayer.Margin = ReadingLayer.Margin = ErrorLayer.Margin = new Thickness(side, 0, side, narrow ? 14 : 22);
        BottomShade.Height = narrow ? 170 : 230;
        EmptyTitle.FontSize = narrow ? 22 : 30;
        ReadingTitle.FontSize = ErrorTitle.FontSize = narrow ? 20 : 26;
        var length = TitleText.Text.Length;
        TitleText.FontSize = narrow ? (length > 60 ? 18 : 22) : length > 90 ? 22 : length > 50 ? 28 : 34;
        TitleText.LineHeight = Math.Round(TitleText.FontSize * 1.24);
        TitleText.MaxHeight = TitleText.LineHeight * 2 + 2;
        FactsText.FontSize = narrow ? 13 : 14;
        Work.Margin = narrow ? new Thickness(16, 12, 16, 12) : new Thickness(24, 16, 24, 16);
        TrimRow.Margin = new Thickness(0, 0, 0, narrow ? 12 : 16);
        Strip.Margin = new Thickness(narrow ? 10 : 18, 0, narrow ? 10 : 18, 0);
        Shelf.Margin = Footer.Margin = new Thickness(side, 0, side, 0);
        LanguageNextBox.Visibility = narrow ? Visibility.Visible : Visibility.Collapsed;
        ChromeText.Visibility = AuthorButton.Visibility = LanguageBox.Visibility = narrow ? Visibility.Collapsed : Visibility.Visible;
        FolderText.MaxWidth = narrow ? 150 : 260;

        // Rows of the list that fit without taking the picture's place.
        var free = h - (_stage == StageState.Video ? 560 : 420);
        var rows = Math.Max(h < 480 ? 0 : 1, (int)(free / 52));
        DownloadList.MaxHeight = HistoryList.MaxHeight = rows * 52;
        DrawViewfinder(w, narrow);
        FitBar();
    }

    /// Four corner marks, like in a camera's viewfinder.
    private void DrawViewfinder(double width, bool narrow)
    {
        if (_stage != StageState.Empty) return;
        Dispatcher.BeginInvoke(() =>
        {
            const double arm = 26, r = 12;
            double x0 = narrow ? 18 : 28, y0 = 68 + (narrow ? 4 : 12), x1 = width - x0, y1 = Stage.ActualHeight - x0;
            if (y1 - y0 < 3 * arm) { Viewfinder.Data = null; return; }
            var g = new StreamGeometry();
            using (var c = g.Open())
                foreach (var (x, y, dx, dy) in new[] { (x0, y0, 1, 1), (x1, y0, -1, 1), (x0, y1, 1, -1), (x1, y1, -1, -1) })
                {
                    c.BeginFigure(new Point(x, y + dy * arm), false, false);
                    c.LineTo(new Point(x, y + dy * r), true, true);
                    c.QuadraticBezierTo(new Point(x, y), new Point(x + dx * r, y), true, true);
                    c.LineTo(new Point(x + dx * arm, y), true, true);
                }
            g.Freeze();
            Viewfinder.Data = g;
        }, DispatcherPriority.Loaded);
    }

    // MARK: link
    private string Typed => UrlBox.Text.Trim();
    /// Something typed that hasn't been read yet: the button in the field reads it. Otherwise it pastes.
    private bool HasNewLink => Typed.Length > 0 && (Typed != _lastUrl || _stage == StageState.Empty);

    private void RefreshLinkField()
    {
        var reading = _stage == StageState.Reading;
        PasteButton.Tag = HasNewLink && !reading ? "main" : null;
        PasteButton.Content = reading ? L("Reading") : HasNewLink ? L("Analyze") : L("Paste");
        PasteButton.IsEnabled = !reading;
        ClearButton.Visibility = UrlBox.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        LinkFrame.SetResourceReference(SmoothBorder.BorderBrushProperty, UrlBox.IsKeyboardFocused ? "Accent" : "FieldBorder");
        LinkFrame.BorderThickness = UrlBox.IsKeyboardFocused ? 2 : 1;
    }

    private void UrlBox_KeyDown(object sender, KeyEventArgs e) { if (e.Key == Key.Enter) { e.Handled = true; Analyze(); } }
    private void UrlBox_TextChanged(object sender, TextChangedEventArgs e) { if (_ready) RefreshLinkField(); }
    private void UrlBox_Focus(object sender, KeyboardFocusChangedEventArgs e) => RefreshLinkField();
    private void LinkFrame_Down(object sender, MouseButtonEventArgs e) { UrlBox.Focus(); UrlBox.SelectAll(); e.Handled = true; }
    private void Analyze_Click(object sender, RoutedEventArgs e) => Analyze();
    private void PasteOrAnalyze_Click(object sender, RoutedEventArgs e) { if (HasNewLink) Analyze(); else Paste(); }
    private void Paste_Click(object sender, RoutedEventArgs e) => Paste();

    private void Clear_Click(object sender, RoutedEventArgs e)
    {
        _analyzeCts?.Cancel();
        _pictureLoad++;
        _metadata = null; _lastUrl = null;
        Picture.Source = SoftPicture.Source = null;
        UrlBox.Text = "";
        ShowStage(StageState.Empty);
        UrlBox.Focus();
    }

    private void Paste()
    {
        try
        {
            if (!Clipboard.ContainsText()) { Say(L("Copy a video's link first, then press Paste.")); return; }
            UrlBox.Text = Clipboard.GetText().Trim();
            _lastClipboard = UrlBox.Text;
            Analyze();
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
                && t != Typed && DownloadManager.Shared.Items.All(i => i.Metadata.OriginalUrl != t))
            {
                UrlBox.Text = t;
                Analyze();
            }
        }
        catch { }
    }

    private void OnDrop(object sender, DragEventArgs e)
    {
        DropMark.Visibility = Visibility.Collapsed;
        var text = e.Data.GetData(DataFormats.UnicodeText) as string ?? e.Data.GetData(DataFormats.Text) as string;
        if (string.IsNullOrWhiteSpace(text)) return;
        UrlBox.Text = text.Trim().Split('\n')[0].Trim();
        Analyze();
    }

    public async void Analyze(VideoMetadata? fallback = null)
    {
        var url = Typed;
        if (url.Length == 0) return;
        _lastUrl = url;
        if (!url.Contains("://")) url = "https://" + url;
        _analyzeCts?.Cancel();
        var cts = _analyzeCts = new CancellationTokenSource();
        _metadata = null;
        ShowStage(StageState.Reading);
        // YouTube's covers are known from the address alone: something to look at while the page is being read
        ShowPicture(Pictures.Covers(null, url), keep: false);
        try
        {
            var md = await Task.Run(() => YtDlp.FetchMetadataAsync(url, cts.Token));
            if (cts.IsCancellationRequested) return;
            ShowMetadata(md);
        }
        catch (OperationCanceledException) { if (_analyzeCts == cts && _stage == StageState.Reading) ShowStage(StageState.Empty); }
        catch (Exception ex)
        {
            if (cts.IsCancellationRequested) return;
            if (fallback != null) { ShowMetadata(fallback); return; }
            ShowError(ex.Message);
            Log.Record("analyze", $"{PlatformInfo.Detect(url).DisplayName()}: {ex.Message}");
        }
    }

    private string _error = "";
    private void ShowError(string message)
    {
        _error = message;
        ErrorText.Text = SiteError(message);
        ErrorText.ToolTip = message;
        ShowStage(StageState.Error);
    }

    // MARK: a passing word
    private readonly DispatcherTimer _toastTimer = new() { Interval = TimeSpan.FromSeconds(6) };
    private void Say(string text)
    {
        ToastText.Text = text;
        Toast.Visibility = Visibility.Visible;
        _toastTimer.Stop();
        _toastTimer.Tick -= HideToast; _toastTimer.Tick += HideToast;
        _toastTimer.Start();
    }
    private void HideToast(object? sender, EventArgs e) { _toastTimer.Stop(); Toast.Visibility = Visibility.Collapsed; }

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
        MaxButton.ToolTip = max ? L("Restore") : L("Maximize");
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        // a window without a system frame would cover the taskbar when maximized: keep it to the work area
        if (msg == 0x0024 /* WM_GETMINMAXINFO */) Native.FitMaximized(hwnd, lParam, unbounded: _preview);
        return IntPtr.Zero;
    }

    // MARK: updates — click on "Jukto …"
    private void ShowVersion(string? text = null, bool important = false)
    {
        VersionText.Text = text ?? $"Jukto {AppInfo.Version}";
        if (important) VersionText.SetResourceReference(TextBlock.ForegroundProperty, "Link"); else VersionText.ClearValue(TextBlock.ForegroundProperty);
    }

    private async void Version_Click(object sender, RoutedEventArgs e)
    {
        if (_updating) return;
        _updating = true;
        ShowVersion(L("Checking…"));
        try
        {
            var plan = await Updater.CheckAsync();
            ShowVersion();
            if (plan == null) { Dialog.Info(this, L("Jukto is up to date"), L("You have the latest version, {0}.", AppInfo.Version)); return; }
            await OfferUpdate(plan);
        }
        catch (Exception ex)
        {
            ShowVersion();
            Dialog.Info(this, L("Couldn't check for updates"), ex.Message);
        }
        finally { _updating = false; }
    }

    private async Task BackgroundUpdateCheck()
    {
        if (_updating) return;
        try { if (await Updater.CheckAsync() is { } plan) ShowVersion(L("Update to {0}", _offered = plan.Version), important: true); }
        catch { }
    }

    private async Task OfferUpdate(UpdatePlan plan)
    {
        var size = plan.DownloadSize > 0 ? Format.Bytes(plan.DownloadSize) : "";
        var how = plan.UsePatch
            ? L("Only the changed files are downloaded ({0}); Jukto restarts by itself.", size)
            : L("The full installer is downloaded ({0}); Jukto closes and reopens by itself.", size);
        var active = DownloadManager.Shared.ActiveCount;
        var warn = active == 0 ? "" : Settings.Current.ResumeOnLaunch
            ? "\n\n" + L("{0} download(s) still running will pause and continue in the new version.", active)
            : "\n\n" + L("{0} download(s) still running will be stopped (press Try again in the new version to continue them).", active);
        if (!Dialog.Ask(this, L("Jukto {0} is available", plan.Version), L("You have {0}.", AppInfo.Version) + " " + how + warn, L("Update now"), L("Later")))
        { ShowVersion(L("Update to {0}", _offered = plan.Version), important: true); return; }

        ShowVersion(L("Updating {0}%", 0), important: true);
        var progress = new Progress<double>(p => ShowVersion(L("Updating {0}%", $"{p * 100:0}"), important: true));
        try
        {
            await Updater.InstallAsync(plan, progress);
            DownloadManager.Shared.PrepareForQuit();
            Application.Current.Shutdown();
        }
        catch (Exception ex)
        {
            ShowVersion(L("Update to {0}", _offered = plan.Version), important: true);
            Dialog.Info(this, L("The update didn't finish"), ex.Message + "\n\n" + L("You can always download Jukto from GitHub."));
        }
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
        var o = r.Mode == "mp3" ? new DownloadOptions { Format = OutputFormat.Mp3, Kind = SaveKind.Audio } : new DownloadOptions { Format = _container };
        var dir = Settings.Current.SaveDirectory;
        var shown = new VideoMetadata { Title = r.Title ?? new Uri(r.Page).Host, Platform = PlatformInfo.Detect(r.Page), OriginalUrl = r.Page, DownloadUrl = r.Page };
        var row = DownloadManager.Shared.ShowPreparing(shown, o, dir, L("Reading the page"));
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
                _lastUrl = r.Page;
                _metadata = null;
                ShowPicture(Pictures.Covers(null, r.Page), keep: false);
                ShowError(ex.Message);
                BringToFront();
            }
        }
    }
}
