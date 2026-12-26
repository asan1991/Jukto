using System.Globalization;
using System.Windows;
using System.Windows.Automation.Peers;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Jukto.Services;

namespace Jukto;

/// The video as a strip of frames with a blue frame around the part to keep (TrimStrip.swift in the Mac app).
/// Drag an end, or the middle to move the part as a whole; the arrow keys move the end used last by a second
/// (Shift: ten, Ctrl: a tenth). The frames are the site's own small pictures along the video (YouTube has them),
/// or the cover repeated. While an end is dragged, the frame at that moment shows above it.
public sealed class FilmStrip : FrameworkElement
{
    private const double Handle = 18, Radius = 10, TileWidth = 78;
    private const double BubbleW = 168, BubbleH = 122;
    private enum Grip { None, Start, End, Middle }

    public double Duration { get; private set; } = 1;
    public double Start { get; private set; }
    public double End { get; private set; } = 1;
    /// The part was changed here, by the mouse or the keyboard.
    public event Action? RangeChanged;

    private Storyboard? _board;
    private BitmapSource? _cover;
    private BitmapSource?[] _frames = Array.Empty<BitmapSource?>();
    private int _load;                      // the newest request for frames; older ones stop

    private Grip _grip, _last = Grip.Start;
    private double _fromX, _fromStart, _fromEnd;
    private BitmapSource? _bubble;
    private int _bubbleTile = -1;

    public FilmStrip()
    {
        Height = 44;
        Focusable = true;
        FocusVisualStyle = null;            // the handle in use shows the keyboard focus itself
        RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.Linear);
        SizeChanged += (_, e) => { if (e.WidthChanged) _ = LoadFrames(); };
        IsVisibleChanged += (_, _) => _ = LoadFrames();
        GotKeyboardFocus += (_, _) => InvalidateVisual();
        LostKeyboardFocus += (_, _) => InvalidateVisual();
    }

    /// The least the part can be: a second, or the whole of a shorter video.
    private double Shortest => Math.Min(1, Duration);

    public void Show(VideoMetadata md, BitmapSource? cover)
    {
        Duration = Math.Max(0.1, md.Duration ?? 1);
        _board = md.Offer.Storyboard;
        _cover = cover;
        _frames = Array.Empty<BitmapSource?>();
        _grip = Grip.None; _bubble = null; _bubbleTile = -1;
        _ = LoadFrames();
        InvalidateVisual();
    }

    public void SetCover(BitmapSource? cover) { _cover = cover; InvalidateVisual(); }

    public void SetRange(double start, double end) { Start = start; End = end; InvalidateVisual(); }

    // Keeps the two ends in order, inside the video, and apart.
    public void MoveStart(double t) => SetRange(Math.Clamp(t, 0, Math.Max(0, End - Shortest)), End);
    public void MoveEnd(double t) => SetRange(Start, Math.Clamp(t, Math.Min(Duration, Start + Shortest), Duration));

    // MARK: pictures
    private int Count => Math.Max(3, (int)Math.Ceiling(ActualWidth / TileWidth));

    private async Task LoadFrames()
    {
        var mine = ++_load;
        if (_board is not { } board || !IsVisible || ActualWidth <= 0 || _frames.Length == Count) return;
        await Task.Delay(120);              // the window's edge may still be moving
        if (mine != _load) return;
        var frames = new BitmapSource?[Count];
        for (var i = 0; i < frames.Length; i++)
        {
            var f = await Pictures.FrameAsync(board, (i + 0.5) / frames.Length * Duration);
            if (mine != _load) return;
            frames[i] = f;
            if (i == 0) _frames = frames;
            InvalidateVisual();
        }
    }

    private async void LoadBubble(double t)
    {
        if (_board?.Tile(t) is not { } spot) return;
        var tile = spot.sheet * _board.Rows * _board.Columns + spot.row * _board.Columns + spot.column;
        if (tile == _bubbleTile) return;
        _bubbleTile = tile;
        var f = await Pictures.FrameAsync(_board, t);
        if (f == null || tile != _bubbleTile) return;
        _bubble = f;
        InvalidateVisual();
    }

    // MARK: drawing
    private static T Frozen<T>(T f) where T : Freezable { f.Freeze(); return f; }
    private static readonly Brush Stage = Frozen(new SolidColorBrush(Color.FromRgb(0x0D, 0x13, 0x22)));
    private static readonly Brush Out = Frozen(new SolidColorBrush(Color.FromArgb(0x9E, 0, 0, 0)));

    private double X(double t) => Math.Clamp(t / Duration, 0, 1) * ActualWidth;
    /// The handles sit on the inside edges and never cross, however short the part.
    private (double left, double right) Edges()
    {
        var left = Math.Min(Math.Max(0, X(Start)), Math.Max(0, ActualWidth - 2 * Handle));
        return (left, Math.Max(X(End), left + 2 * Handle));
    }

    protected override Size MeasureOverride(Size available) => new(double.IsInfinity(available.Width) ? 300 : available.Width, 44);

    protected override void OnRender(DrawingContext dc)
    {
        double w = ActualWidth, h = ActualHeight;
        if (w < 3 * Handle || h <= 0) return;
        var blue = (Brush)FindResource("Accent");
        var (left, right) = Edges();
        var whole = SmoothBorder.Squircle(new Rect(0, 0, w, h), Radius);

        dc.PushClip(whole);
        dc.DrawRectangle(Stage, null, new Rect(0, 0, w, h));
        var n = _frames.Length > 0 ? _frames.Length : Count;
        for (var i = 0; i < n; i++)
        {
            var box = new Rect(i * w / n, 0, w / n + 0.5, h);
            if (((i < _frames.Length ? _frames[i] : null) ?? _cover) is { } picture) DrawFilling(dc, picture, box);
        }
        dc.DrawRectangle(Out, null, new Rect(0, 0, left + Handle / 2, h));
        dc.DrawRectangle(Out, null, new Rect(right - Handle / 2, 0, Math.Max(0, w - right + Handle / 2), h));
        dc.Pop();

        // the part to keep
        dc.PushClip(SmoothBorder.Squircle(new Rect(left, 0, right - left, h), Radius));
        dc.DrawRectangle(blue, null, new Rect(left, 0, Handle, h));
        dc.DrawRectangle(blue, null, new Rect(right - Handle, 0, Handle, h));
        dc.DrawRectangle(blue, null, new Rect(left, 0, right - left, 3));
        dc.DrawRectangle(blue, null, new Rect(left, h - 3, right - left, 3));
        dc.Pop();
        Mark(dc, left + Handle / 2, h, Grip.Start);
        Mark(dc, right - Handle / 2, h, Grip.End);

        if (_grip is Grip.Start or Grip.End && _board != null) DrawBubble(dc, _grip == Grip.Start ? Start : End);
    }

    private void Mark(DrawingContext dc, double x, double h, Grip g)
    {
        var focused = IsKeyboardFocused && _last == g;
        var width = focused ? 4.0 : 2.0;
        dc.DrawRoundedRectangle(focused ? Stage : Brushes.White, null, new Rect(x - width / 2, h / 2 - 8, width, 16), width / 2, width / 2);
    }

    /// The picture over the whole box, cut at the sides or at the top and bottom.
    private static void DrawFilling(DrawingContext dc, BitmapSource p, Rect box)
    {
        var k = Math.Max(box.Width / p.PixelWidth, box.Height / p.PixelHeight);
        double pw = p.PixelWidth * k, ph = p.PixelHeight * k;
        dc.PushClip(Frozen(new RectangleGeometry(box)));
        dc.DrawImage(p, new Rect(box.X + (box.Width - pw) / 2, box.Y + (box.Height - ph) / 2, pw, ph));
        dc.Pop();
    }

    private void DrawBubble(DrawingContext dc, double t)
    {
        var x = Math.Clamp(X(t) - BubbleW / 2, 0, Math.Max(0, ActualWidth - BubbleW));
        double y = -BubbleH - 10;
        dc.DrawGeometry(Stage, null, SmoothBorder.Squircle(new Rect(x, y, BubbleW, BubbleH), 13));
        if (_bubble != null)
        {
            var box = new Rect(x + 6, y + 6, BubbleW - 12, 90);
            dc.PushClip(SmoothBorder.Squircle(box, 8));
            DrawFilling(dc, _bubble, box);
            dc.Pop();
        }
        var text = new FormattedText(Services.Format.PreciseTimecode(t), CultureInfo.InvariantCulture, FlowDirection.LeftToRight,
            new Typeface((FontFamily)FindResource("MonoFont"), FontStyles.Normal, FontWeights.Medium, FontStretches.Normal), 12, Brushes.White,
            VisualTreeHelper.GetDpi(this).PixelsPerDip);
        dc.DrawText(text, new Point(x + (BubbleW - text.Width) / 2, y + 100));
    }

    // The bubble is drawn outside the strip; it must not catch the mouse.
    protected override HitTestResult? HitTestCore(PointHitTestParameters p) =>
        new Rect(0, 0, ActualWidth, ActualHeight).Contains(p.HitPoint) ? new PointHitTestResult(this, p.HitPoint) : null;

    // MARK: mouse and keyboard
    private Grip At(double x)
    {
        var (left, right) = Edges();
        if (x >= left - 6 && x <= left + Handle + 4 && x <= (left + right) / 2) return Grip.Start;
        if (x >= right - Handle - 4 && x <= right + 6) return Grip.End;
        return x > left && x < right ? Grip.Middle : Grip.None;
    }

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        var x = e.GetPosition(this).X;
        Focus();
        _grip = At(x);
        if (_grip == Grip.None)
        {
            // beside the part: the nearer end comes here
            var (left, _) = Edges();
            _grip = x < left ? Grip.Start : Grip.End;
            var t = x / Math.Max(1, ActualWidth) * Duration;
            if (_grip == Grip.Start) MoveStart(t); else MoveEnd(t);
            RangeChanged?.Invoke();
        }
        if (_grip != Grip.Middle) { _last = _grip; LoadBubble(_grip == Grip.Start ? Start : End); }
        (_fromX, _fromStart, _fromEnd) = (x, Start, End);
        CaptureMouse();
        InvalidateVisual();
        e.Handled = true;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        var x = e.GetPosition(this).X;
        if (_grip == Grip.None) { Cursor = At(x) switch { Grip.Middle => Cursors.SizeAll, _ => Cursors.SizeWE }; return; }
        var by = (x - _fromX) / Math.Max(1, ActualWidth) * Duration;
        switch (_grip)
        {
            case Grip.Start: MoveStart(_fromStart + by); LoadBubble(Start); break;
            case Grip.End: MoveEnd(_fromEnd + by); LoadBubble(End); break;
            default:
                var length = _fromEnd - _fromStart;
                var s = Math.Clamp(_fromStart + by, 0, Math.Max(0, Duration - length));
                SetRange(s, s + length);
                break;
        }
        RangeChanged?.Invoke();
    }

    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e) { if (_grip != Grip.None) ReleaseMouseCapture(); }
    protected override void OnLostMouseCapture(MouseEventArgs e) { _grip = Grip.None; InvalidateVisual(); }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (e.Key is Key.Up or Key.Down) { _last = _last == Grip.Start ? Grip.End : Grip.Start; InvalidateVisual(); e.Handled = true; return; }
        if (e.Key is not (Key.Left or Key.Right)) return;
        var step = Keyboard.Modifiers.HasFlag(ModifierKeys.Shift) ? 10 : Keyboard.Modifiers.HasFlag(ModifierKeys.Control) ? 0.1 : 1;
        if (e.Key == Key.Left) step = -step;
        if (_last == Grip.End) MoveEnd(End + step); else MoveStart(Start + step);
        RangeChanged?.Invoke();
        e.Handled = true;
    }

    protected override AutomationPeer OnCreateAutomationPeer() => new FrameworkElementAutomationPeer(this);

    /// For CI photographs: as if the start were being dragged.
    public void PretendDragging() { _grip = Grip.Start; LoadBubble(Start); InvalidateVisual(); }
}
