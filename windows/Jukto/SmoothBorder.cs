using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace Jukto;

/// A Border with Apple-style continuous ("G2", squircle) corners instead of circular arcs: the curve eases into
/// the straight edge, like RoundedRectangle(style: .continuous) in the Mac app. The corner geometry follows Figma's
/// corner-smoothing construction (smoothing 0.6 ≈ iOS / macOS). The child is clipped to the same shape.
public class SmoothBorder : Decorator
{
    public static readonly DependencyProperty BackgroundProperty = DependencyProperty.Register(nameof(Background), typeof(Brush), typeof(SmoothBorder),
        new FrameworkPropertyMetadata(null, FrameworkPropertyMetadataOptions.AffectsRender | FrameworkPropertyMetadataOptions.SubPropertiesDoNotAffectRender));
    public static readonly DependencyProperty BorderBrushProperty = DependencyProperty.Register(nameof(BorderBrush), typeof(Brush), typeof(SmoothBorder),
        new FrameworkPropertyMetadata(null, FrameworkPropertyMetadataOptions.AffectsRender | FrameworkPropertyMetadataOptions.SubPropertiesDoNotAffectRender));
    public static readonly DependencyProperty BorderThicknessProperty = DependencyProperty.Register(nameof(BorderThickness), typeof(double), typeof(SmoothBorder),
        new FrameworkPropertyMetadata(0.0, FrameworkPropertyMetadataOptions.AffectsMeasure | FrameworkPropertyMetadataOptions.AffectsRender));
    public static readonly DependencyProperty CornerRadiusProperty = DependencyProperty.Register(nameof(CornerRadius), typeof(double), typeof(SmoothBorder),
        new FrameworkPropertyMetadata(0.0, FrameworkPropertyMetadataOptions.AffectsRender | FrameworkPropertyMetadataOptions.AffectsArrange));
    public static readonly DependencyProperty SmoothingProperty = DependencyProperty.Register(nameof(Smoothing), typeof(double), typeof(SmoothBorder),
        new FrameworkPropertyMetadata(0.6, FrameworkPropertyMetadataOptions.AffectsRender | FrameworkPropertyMetadataOptions.AffectsArrange));
    public static readonly DependencyProperty PaddingProperty = DependencyProperty.Register(nameof(Padding), typeof(Thickness), typeof(SmoothBorder),
        new FrameworkPropertyMetadata(new Thickness(), FrameworkPropertyMetadataOptions.AffectsMeasure));
    public static readonly DependencyProperty ClipContentProperty = DependencyProperty.Register(nameof(ClipContent), typeof(bool), typeof(SmoothBorder),
        new FrameworkPropertyMetadata(false, FrameworkPropertyMetadataOptions.AffectsArrange));

    public Brush? Background { get => (Brush?)GetValue(BackgroundProperty); set => SetValue(BackgroundProperty, value); }
    public Brush? BorderBrush { get => (Brush?)GetValue(BorderBrushProperty); set => SetValue(BorderBrushProperty, value); }
    public double BorderThickness { get => (double)GetValue(BorderThicknessProperty); set => SetValue(BorderThicknessProperty, value); }
    public double CornerRadius { get => (double)GetValue(CornerRadiusProperty); set => SetValue(CornerRadiusProperty, value); }
    public double Smoothing { get => (double)GetValue(SmoothingProperty); set => SetValue(SmoothingProperty, value); }
    public Thickness Padding { get => (Thickness)GetValue(PaddingProperty); set => SetValue(PaddingProperty, value); }
    /// Clip the content to the shape (pictures, anything that reaches the edge).
    public bool ClipContent { get => (bool)GetValue(ClipContentProperty); set => SetValue(ClipContentProperty, value); }

    protected override Size MeasureOverride(Size available)
    {
        var p = Padding; var b = BorderThickness;
        var extra = new Size(p.Left + p.Right + 2 * b, p.Top + p.Bottom + 2 * b);
        if (Child == null) return extra;
        Child.Measure(new Size(Math.Max(0, available.Width - extra.Width), Math.Max(0, available.Height - extra.Height)));
        return new Size(Child.DesiredSize.Width + extra.Width, Child.DesiredSize.Height + extra.Height);
    }

    protected override Size ArrangeOverride(Size size)
    {
        if (Child != null)
        {
            var p = Padding; var b = BorderThickness;
            var r = new Rect(p.Left + b, p.Top + b, Math.Max(0, size.Width - p.Left - p.Right - 2 * b), Math.Max(0, size.Height - p.Top - p.Bottom - 2 * b));
            Child.Arrange(r);
            if (ClipContent)
            {
                // the shape in the child's own coordinates (the geometry is frozen: no transform can be set on it)
                Child.Clip = Squircle(new Rect(-r.X, -r.Y, size.Width, size.Height), CornerRadius, Smoothing);
            }
            else Child.Clip = null;
        }
        return size;
    }

    protected override void OnRender(DrawingContext dc)
    {
        var size = new Size(ActualWidth, ActualHeight);
        if (size.Width <= 0 || size.Height <= 0) return;
        var b = BorderThickness;
        if (Background != null) dc.DrawGeometry(Background, null, Squircle(new Rect(size), CornerRadius, Smoothing));
        if (BorderBrush != null && b > 0)
        {
            var inner = new Rect(b / 2, b / 2, Math.Max(0, size.Width - b), Math.Max(0, size.Height - b));
            dc.DrawGeometry(null, new Pen(BorderBrush, b), Squircle(inner, Math.Max(0, CornerRadius - b / 2), Smoothing));
        }
    }

    /// The squircle outline of `r` (Figma's corner smoothing; smoothing 0 = an ordinary rounded rectangle).
    public static Geometry Squircle(Rect r, double radius, double smoothing = 0.6)
    {
        double w = r.Width, h = r.Height;
        if (w <= 0 || h <= 0) return Geometry.Empty;
        var budget = Math.Min(w, h) / 2;
        radius = Math.Min(Math.Max(0, radius), budget);
        if (radius <= 0) return new RectangleGeometry(r);
        var c = Corner(radius, smoothing, budget);
        var g = new StreamGeometry();
        using (var ctx = g.Open())
        {
            double x0 = r.X, y0 = r.Y;
            var pt = new Point(x0 + w - c.P, y0);
            ctx.BeginFigure(pt, true, true);
            void Bez(double x1, double y1, double x2, double y2, double x3, double y3)
            {
                ctx.BezierTo(new Point(pt.X + x1, pt.Y + y1), new Point(pt.X + x2, pt.Y + y2), new Point(pt.X + x3, pt.Y + y3), true, true);
                pt = new Point(pt.X + x3, pt.Y + y3);
            }
            void Arc(double dx, double dy)
            {
                pt = new Point(pt.X + dx, pt.Y + dy);
                ctx.ArcTo(pt, new Size(c.R, c.R), 0, false, SweepDirection.Clockwise, true, true);
            }
            void Line(double x, double y) { pt = new Point(x0 + x, y0 + y); ctx.LineTo(pt, true, true); }
            double a = c.A, b = c.B, cc = c.C, d = c.D, s = c.Arc;
            // top right
            Bez(a, 0, a + b, 0, a + b + cc, d); Arc(s, s); Bez(d, cc, d, b + cc, d, a + b + cc);
            Line(w, h - c.P);
            // bottom right
            Bez(0, a, 0, a + b, -d, a + b + cc); Arc(-s, s); Bez(-cc, d, -(b + cc), d, -(a + b + cc), d);
            Line(c.P, h);
            // bottom left
            Bez(-a, 0, -(a + b), 0, -(a + b + cc), -d); Arc(-s, -s); Bez(-d, -cc, -d, -(b + cc), -d, -(a + b + cc));
            Line(0, c.P);
            // top left
            Bez(0, -a, 0, -(a + b), d, -(a + b + cc)); Arc(s, -s); Bez(cc, -d, b + cc, -d, a + b + cc, -d);
        }
        g.Freeze();
        return g;
    }

    private readonly record struct CornerParams(double A, double B, double C, double D, double P, double Arc, double R);

    private static CornerParams Corner(double radius, double smoothing, double budget)
    {
        var p = (1 + smoothing) * radius;
        if (p > budget)
        {
            smoothing = Math.Max(0, Math.Min(smoothing, budget / radius - 1));
            p = Math.Min(p, budget);
        }
        static double Rad(double deg) => deg * Math.PI / 180;
        var arcMeasure = 90 * (1 - smoothing);
        var arcSection = Math.Sin(Rad(arcMeasure / 2)) * radius * Math.Sqrt(2);
        var alpha = (90 - arcMeasure) / 2;
        var p3ToP4 = radius * Math.Tan(Rad(alpha / 2));
        var beta = 45 * smoothing;
        var c = p3ToP4 * Math.Cos(Rad(beta));
        var d = c * Math.Tan(Rad(beta));
        var b = (p - arcSection - c - d) / 3;
        var a = 2 * b;
        return new CornerParams(a, b, c, d, p, arcSection, radius);
    }
}
