using System.Windows;
using System.Windows.Input;
using System.Windows.Media;

namespace Jukto;

/// The Trim bar: a track with the chosen part in blue and two round handles to drag (like the Mac app's range view).
/// Start and End are in seconds of a video Duration long.
public class RangeBar : FrameworkElement
{
    public static readonly DependencyProperty DurationProperty = DependencyProperty.Register(nameof(Duration), typeof(double), typeof(RangeBar),
        new FrameworkPropertyMetadata(1.0, FrameworkPropertyMetadataOptions.AffectsRender));
    public static readonly DependencyProperty StartProperty = DependencyProperty.Register(nameof(Start), typeof(double), typeof(RangeBar),
        new FrameworkPropertyMetadata(0.0, FrameworkPropertyMetadataOptions.AffectsRender));
    public static readonly DependencyProperty EndProperty = DependencyProperty.Register(nameof(End), typeof(double), typeof(RangeBar),
        new FrameworkPropertyMetadata(1.0, FrameworkPropertyMetadataOptions.AffectsRender));

    public double Duration { get => (double)GetValue(DurationProperty); set => SetValue(DurationProperty, value); }
    public double Start { get => (double)GetValue(StartProperty); set => SetValue(StartProperty, value); }
    public double End { get => (double)GetValue(EndProperty); set => SetValue(EndProperty, value); }

    /// Raised while a handle is dragged.
    public event RoutedEventHandler? RangeChanged;

    private const double Knob = 18, TrackH = 6;
    private int _drag; // 0 none, 1 start, 2 end
    private bool _hover1, _hover2;

    public RangeBar()
    {
        Cursor = Cursors.Hand;
        Focusable = false;
        SnapsToDevicePixels = true;
    }

    private double Left => Knob / 2;
    private double Usable => Math.Max(1, ActualWidth - Knob);
    private double X(double t) => Left + Usable * Math.Clamp(Duration > 0 ? t / Duration : 0, 0, 1);
    private double T(double x) => Math.Clamp((x - Left) / Usable, 0, 1) * Math.Max(0, Duration);

    protected override Size MeasureOverride(Size available) => new(double.IsInfinity(available.Width) ? 200 : available.Width, 28);

    protected override void OnRender(DrawingContext dc)
    {
        var w = ActualWidth; var h = ActualHeight;
        if (w <= 0) return;
        dc.DrawRectangle(Brushes.Transparent, null, new Rect(0, 0, w, h)); // whole bar is clickable
        var cy = h / 2;
        var track = (Brush)FindResource("Track");
        var accent = (Brush)FindResource("Accent");
        dc.DrawGeometry(track, null, SmoothBorder.Squircle(new Rect(Left, cy - TrackH / 2, Usable, TrackH), TrackH / 2));
        double x1 = X(Start), x2 = X(End);
        if (x2 - x1 > 0.5) dc.DrawRectangle(accent, null, new Rect(x1, cy - TrackH / 2, x2 - x1, TrackH));
        DrawKnob(dc, x1, cy, _drag == 1 || _hover1);
        DrawKnob(dc, x2, cy, _drag == 2 || _hover2);
    }

    private static readonly Pen KnobPen = Freeze(new Pen(new SolidColorBrush(Color.FromArgb(0x30, 0, 0, 0)), 1));
    private static readonly Brush KnobShadow = Freeze(new SolidColorBrush(Color.FromArgb(0x40, 0, 0, 0)));
    private static T Freeze<T>(T f) where T : Freezable { f.Freeze(); return f; }

    private void DrawKnob(DrawingContext dc, double x, double cy, bool hot)
    {
        var r = hot ? Knob / 2 + 1 : Knob / 2;
        dc.DrawEllipse(KnobShadow, null, new Point(x, cy + 1), r, r);
        dc.DrawEllipse(Brushes.White, KnobPen, new Point(x, cy), r, r);
    }

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        var x = e.GetPosition(this).X;
        double x1 = X(Start), x2 = X(End);
        // the nearer handle; a click on the track moves the nearer one there
        _drag = Math.Abs(x - x1) <= Math.Abs(x - x2) ? 1 : 2;
        if (Math.Abs(x1 - x2) < 1 && x > x2) _drag = 2;
        Move(x);
        CaptureMouse();
        e.Handled = true;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        var x = e.GetPosition(this).X;
        if (_drag != 0 && e.LeftButton == MouseButtonState.Pressed) { Move(x); return; }
        bool h1 = Math.Abs(x - X(Start)) <= Knob, h2 = !h1 && Math.Abs(x - X(End)) <= Knob;
        if (h1 != _hover1 || h2 != _hover2) { _hover1 = h1; _hover2 = h2; InvalidateVisual(); }
    }

    protected override void OnMouseLeave(MouseEventArgs e) { _hover1 = _hover2 = false; InvalidateVisual(); }

    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e)
    {
        _drag = 0;
        ReleaseMouseCapture();
        InvalidateVisual();
    }

    private void Move(double x)
    {
        var t = Math.Round(T(x));
        var min = Math.Min(1, Duration); // at least one second long
        if (_drag == 1) Start = Math.Clamp(t, 0, Math.Max(0, End - min));
        else if (_drag == 2) End = Math.Clamp(t, Math.Min(Duration, Start + min), Duration);
        RangeChanged?.Invoke(this, new RoutedEventArgs());
    }
}
