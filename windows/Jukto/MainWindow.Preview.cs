using System.IO;
using System.Windows;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Jukto.Services;

namespace Jukto;

/// Photographs of the window for the README, and for checking the design in CI (no network, nothing saved):
/// Jukto.exe --design-preview --shots <folder> --pictures <docs\preview>
public partial class MainWindow
{
    private static string? Argument(string name)
    {
        var i = Array.IndexOf(App.StartArgs, name);
        return i >= 0 && i + 1 < App.StartArgs.Length ? App.StartArgs[i + 1] : null;
    }
    private static string? Sample(string file) => Argument("--pictures") is { } d ? new Uri(Path.GetFullPath(Path.Combine(d, file))).AbsoluteUri : null;

    private async void ShowDesignPreview()
    {
        ToolText.Text = "yt-dlp 2026.12.12";
        if (Argument("--shots") is not { } folder) { await Scene("main"); return; }
        Directory.CreateDirectory(folder);
        Loc.Choose("en");
        Frame.IsHitTestVisible = false;    // the runner's mouse pointer must not leave a button in its hover look
        foreach (var theme in new[] { "dark", "light" })
        {
            Settings.Current.Appearance = theme;
            App.ApplyTheme(theme);
            ShowThemeIcon();
            foreach (var scene in new[] { "main", "trim", "quality", "more", "audio", "extras", "history", "reading", "error", "empty", "tall" })
                await Shoot(scene, 1000, 720, Path.Combine(folder, $"windows-{scene}-{theme}.png"));
        }
        Settings.Current.Appearance = "dark";
        App.ApplyTheme("dark");
        await Shoot("main", 540, 700, Path.Combine(folder, "windows-narrow-dark.png"));
        await Shoot("empty", 540, 480, Path.Combine(folder, "windows-small-dark.png"));
        await Shoot("main", 1600, 1000, Path.Combine(folder, "windows-large-dark.png"));
        // The other languages, changed while the window is open.
        foreach (var code in new[] { "ru", "ky" })
        {
            Loc.Choose(code);
            foreach (var scene in new[] { "main", "quality", "more", "extras", "history", "error", "empty" })
                await Shoot(scene, 1000, 720, Path.Combine(folder, $"windows-{code}-{scene}-dark.png"));
            await Shoot("main", 540, 700, Path.Combine(folder, $"windows-{code}-narrow-dark.png"));
            await Shoot("main", 770, 720, Path.Combine(folder, $"windows-{code}-middle-dark.png"));
        }
        var settings = new Views.SettingsWindow();
        settings.Show();
        foreach (var l in Loc.All)
        {
            Loc.Choose(l.Code);
            await Task.Delay(700);
            settings.UpdateLayout();
            if (settings.Content is not System.Windows.Controls.ScrollViewer { Content: FrameworkElement all }) continue;
            var back = new DrawingVisual();
            using (var dc = back.RenderOpen()) dc.DrawRectangle((Brush)FindResource("WindowBg"), null, new Rect(0, 0, all.ActualWidth + 40, all.ActualHeight + 40));
            var shot = new RenderTargetBitmap((int)(all.ActualWidth + 40) * 2, (int)(all.ActualHeight + 40) * 2, 192, 192, PixelFormats.Pbgra32);
            shot.Render(back);
            shot.Render(all);
            var enc = new PngBitmapEncoder();
            enc.Frames.Add(BitmapFrame.Create(shot));
            using var fs = File.Create(Path.Combine(folder, $"windows-settings-{l.Code}.png"));
            enc.Save(fs);
        }
        settings.Close();
        Application.Current.Shutdown();
    }

    private async Task Scene(string scene)
    {
        QualityPopup.IsOpen = MorePopup.IsOpen = false;
        _metadata = null; _kind = SaveKind.Video; _container = OutputFormat.Mp4; _original = false; _wish = 1080; _beforeExtras = null;
        _subs = SubtitleMode.Off; _cover = CoverMode.Off; _limit = null;
        DownloadManager.Shared.Items.Clear();
        History.Shared.Entries.Clear();
        DownloadsTab.IsChecked = true;
        const string page = "https://www.youtube.com/watch?v=sample";
        UrlBox.Text = scene == "empty" ? "" : page;
        _lastUrl = page;
        if (scene != "empty") SampleRows(page);
        switch (scene)
        {
            case "empty": ShowStage(StageState.Empty); return;
            case "reading": Picture.Source = SoftPicture.Source = null; ShowStage(StageState.Reading); return;
            case "error": Picture.Source = SoftPicture.Source = null; ShowError("This video is not available in your country."); return;
        }
        static QualityChoice Size(int h, Codec c, int fps, double mb) => new(h, h, new() { new MediaStream(c, fps, mb * 1e6, true) });
        var md = new VideoMetadata
        {
            Title = "Issyk-Kul at dawn, 8K drone film", Uploader = "Sample channel", Duration = 754, Platform = Platform.YouTube,
            Thumbnail = Sample(scene == "tall" ? "tall.jpg" : "lake.jpg"), OriginalUrl = page, DownloadUrl = page, MaxHeight = 4320,
            SubtitleTracks = new() { new("en", "English", false), new("ky", "Kyrgyz", false) }, AudioLanguages = new() { "en", "ru" },
            Offer = new MediaOffer
            {
                Choices = new() { Size(4320, Codec.Av1, 60, 3100), Size(2160, Codec.Vp9, 60, 1400), Size(1440, Codec.Vp9, 60, 620), Size(1080, Codec.H264, 60, 236),
                                  Size(720, Codec.H264, 60, 109), Size(480, Codec.H264, 30, 52), Size(360, Codec.H264, 30, 31) },
                Sounds = new() { new MediaStream(Codec.Aac, 0, 12e6, true, Kbps: 130) },
                Storyboard = Sample("frames.jpg") is { } sheet ? new Storyboard(new() { sheet }, 5, 5, 160, 90, 754.0 / 25) : null,
            },
        };
        ShowMetadata(md);
        if (scene == "audio") SetKind(SaveKind.Audio);
        if (scene == "extras") SetKind(SaveKind.Extras);
        if (scene is "main" or "trim" or "quality" or "tall")
        {
            _trimming = true; _clipStart = 83; _clipEnd = 245;
            RefreshClip(); RefreshOptions();
        }
        if (scene == "history") HistoryTab.IsChecked = true;
        await Task.Delay(500);
        if (scene == "trim") Strip.PretendDragging();
        if (scene == "quality") Quality_Click(QualityButton, new RoutedEventArgs());
        if (scene == "more") { _subs = SubtitleMode.Srt; _limit = 25; RefreshOptions(); More_Click(MoreButton, new RoutedEventArgs()); }
    }

    private static void SampleRows(string page)
    {
        DownloadItem Row(string title, string file) => new(new VideoMetadata { Title = title, Platform = Platform.YouTube, OriginalUrl = page, DownloadUrl = page, Thumbnail = Sample(file) },
                                                           new DownloadOptions(), "");
        var saved = Row("Morning wave, slow motion", "surf.jpg");
        saved.SavedBytes = 86_000_000; saved.FilePath = @"C:\Users\you\Downloads\Morning wave.mp4"; saved.State = DownloadState.Done; saved.Progress = 1;
        var running = Row("Night drive through the city", "city.jpg");
        running.State = DownloadState.Downloading;
        running.Apply(new ProgressUpdate(0.62, Format.Bytes(18.4e6) + L("/s"), "0:07", Format.Bytes(212.6e6)));
        DownloadManager.Shared.Items.Add(running);
        DownloadManager.Shared.Items.Add(saved);
        var i = 0;
        foreach (var (title, file) in new[] { ("Morning wave, slow motion", "surf.jpg"), ("Issyk-Kul at dawn, 8K drone film", "lake.jpg"), ("Night drive through the city", "city.jpg") })
            History.Shared.Entries.Add(new HistoryEntry { Title = title, Platform = Platform.YouTube, Path = AppInfo.ExePath, Date = new DateTime(2026, 12, 26, 14, 5, 0).AddHours(-25 * i++),
                                                          Thumbnail = Sample(file), Format = "MP4", SourceUrl = page });
    }

    /// Renders the window (its rounded frame and shadow on a transparent background) with the content at w × h,
    /// whatever the screen size (CI runners have a 1024×768 screen): the window itself is made that big first
    /// (WM_GETMINMAXINFO lets a preview window grow past the screen), so the layout is the real one. An open panel is
    /// a window of its own: it is drawn on top, where it stands.
    private async Task Shoot(string scene, double w, double h, string path)
    {
        const double M = 12, scale = 2;
        WindowState = WindowState.Normal;
        Left = 0; Top = 0; Width = w + 2 * M; Height = h + 2 * M;
        await Dispatcher.InvokeAsync(UpdateLayout, DispatcherPriority.Render);
        await Scene(scene);
        await Task.Delay(700);             // the pictures are read from the disk
        UpdateLayout();
        if (Math.Abs(Frame.ActualWidth - w) > 1 || Math.Abs(Frame.ActualHeight - h) > 1)
            throw new InvalidOperationException($"Screenshot: the window is {Frame.ActualWidth}×{Frame.ActualHeight}, not {w}×{h}");
        var shot = new RenderTargetBitmap((int)((w + 2 * M) * scale), (int)((h + 2 * M) * scale), 96 * scale, 96 * scale, PixelFormats.Pbgra32);
        shot.Render(Frame);                // at its 12 px margin: the shadow fits around it
        foreach (var p in new Popup[] { QualityPopup, MorePopup })
        {
            if (!p.IsOpen || p.Child is not FrameworkElement card) continue;
            var button = (FrameworkElement)p.PlacementTarget;
            var at = button.TranslatePoint(new Point(p.HorizontalOffset, p.VerticalOffset - card.ActualHeight), Frame);
            var picture = new RenderTargetBitmap((int)(card.ActualWidth * scale), (int)(card.ActualHeight * scale), 96 * scale, 96 * scale, PixelFormats.Pbgra32);
            picture.Render(card);
            var v = new DrawingVisual();
            using (var dc = v.RenderOpen()) dc.DrawImage(picture, new Rect(M + at.X, M + at.Y, card.ActualWidth, card.ActualHeight));
            shot.Render(v);
        }
        var enc = new PngBitmapEncoder();
        enc.Frames.Add(BitmapFrame.Create(shot));
        using var fs = File.Create(path);
        enc.Save(fs);
    }
}
