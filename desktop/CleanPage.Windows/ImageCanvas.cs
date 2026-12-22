using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace CleanPage.Windows;

/// The preview: shows the current image zoomed and panned as the AppModel says, a checkerboard behind transparent
/// images, and the four draggable page corners while they are being adjusted. Mirrors ZoomView and CornerEditor
/// in macOS/Sources. Mouse, touchpad and touch screens all work: wheel and Ctrl+wheel, drag, double-click, pinch.
public sealed class ImageCanvas : FrameworkElement
{
    readonly AppModel model;
    PixelBuffer? shownBuffer;
    BitmapSource? bitmap;
    int dragCorner = -1;
    Point? panFrom;
    const double DotRadius = 10;
    public static readonly Brush CheckerBrush = MakeChecker();

    public ImageCanvas(AppModel model)
    {
        this.model = model;
        Focusable = true;
        ClipToBounds = true;
        IsManipulationEnabled = true;
        SizeChanged += (_, e) => { model.Viewport = (e.NewSize.Width, e.NewSize.Height); InvalidateVisual(); };
    }

    public void Refresh() => InvalidateVisual();

    (PixelBuffer? Image, double AW, double AH, bool Checker) Current()
    {
        if (model.EditingCorners && model.Session is { } s && model.CornerImage is { } ci) return (ci, s.PhotoWidth, s.PhotoHeight, false);
        if (model.Preview is { } p) return (p, p.Width, p.Height, model.PreviewMode == ViewMode.Transparent);
        return (null, 0, 0, false);
    }

    static Brush Accent => SystemParameters.WindowGlassBrush is SolidColorBrush b ? b : new SolidColorBrush(Color.FromRgb(0, 103, 192));

    protected override void OnRender(DrawingContext dc)
    {
        dc.DrawRectangle(Brushes.Transparent, null, new Rect(RenderSize));        // so the whole area receives the mouse
        model.Viewport = (ActualWidth, ActualHeight);
        var (image, aw, ah, checker) = Current();
        if (image == null) return;
        model.Content = (aw, ah);
        var r = model.CurrentRect;
        if (r.W <= 0 || r.H <= 0) return;
        if (!ReferenceEquals(image, shownBuffer)) { shownBuffer = image; bitmap = WindowsCodec.ToImage(image); }
        var rect = new Rect(r.X, r.Y, r.W, r.H);
        dc.DrawRectangle(new SolidColorBrush(Color.FromArgb(40, 0, 0, 0)), null, new Rect(r.X + 1, r.Y + 2, r.W, r.H));   // soft shadow
        dc.DrawRectangle(checker ? CheckerBrush : Brushes.White, null, rect);
        RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.HighQuality);
        dc.DrawImage(bitmap, rect);
        if (model.EditingCorners && model.EditQuad.Length == 8) DrawCorners(dc, r, aw, ah);
    }

    void DrawCorners(DrawingContext dc, AppModel.Rect r, double aw, double ah)
    {
        var q = model.EditQuad;
        Point P(int i) => new(r.X + q[2 * i] / aw * r.W, r.Y + q[2 * i + 1] / ah * r.H);
        var accent = Accent;
        var line = new Pen(accent, 2);
        var geo = new StreamGeometry();
        using (var g = geo.Open())
        {
            g.BeginFigure(P(0), false, true);
            for (int i = 1; i < 4; i++) g.LineTo(P(i), true, false);
        }
        dc.DrawGeometry(null, line, geo);
        var ring = new Pen(accent, 3);
        var shadow = new SolidColorBrush(Color.FromArgb(64, 0, 0, 0));
        for (int i = 0; i < 4; i++)
        {
            var p = P(i);
            dc.DrawEllipse(shadow, null, new Point(p.X + 1, p.Y + 2), DotRadius, DotRadius);
            dc.DrawEllipse(Brushes.White, ring, p, DotRadius, DotRadius);
        }
    }

    static Brush MakeChecker()
    {
        var g = new DrawingGroup();
        g.Children.Add(new GeometryDrawing(Brushes.White, null, new RectangleGeometry(new Rect(0, 0, 24, 24))));
        var grey = new SolidColorBrush(Color.FromRgb(204, 204, 204));
        g.Children.Add(new GeometryDrawing(grey, null, new RectangleGeometry(new Rect(0, 0, 12, 12))));
        g.Children.Add(new GeometryDrawing(grey, null, new RectangleGeometry(new Rect(12, 12, 12, 12))));
        var b = new DrawingBrush(g) { TileMode = TileMode.Tile, Viewport = new Rect(0, 0, 24, 24), ViewportUnits = BrushMappingMode.Absolute };
        b.Freeze();
        return b;
    }

    int CornerAt(Point p)
    {
        if (!model.EditingCorners || model.EditQuad.Length != 8 || model.Session is not { } s) return -1;
        var r = model.CurrentRect;
        int best = -1;
        double bestD = (DotRadius + 10) * (DotRadius + 10);
        for (int i = 0; i < 4; i++)
        {
            double x = r.X + model.EditQuad[2 * i] / s.PhotoWidth * r.W, y = r.Y + model.EditQuad[2 * i + 1] / s.PhotoHeight * r.H;
            double d = (x - p.X) * (x - p.X) + (y - p.Y) * (y - p.Y);
            if (d < bestD) { bestD = d; best = i; }
        }
        return best;
    }

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        Focus();
        var p = e.GetPosition(this);
        if (e.ClickCount == 2 && CornerAt(p) < 0) { model.ToggleZoom((p.X, p.Y)); e.Handled = true; return; }
        dragCorner = CornerAt(p);
        panFrom = dragCorner < 0 ? p : null;
        CaptureMouse();
        e.Handled = true;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        var p = e.GetPosition(this);
        if (e.LeftButton != MouseButtonState.Pressed) { Cursor = CornerAt(p) >= 0 ? Cursors.Hand : (model.Zoom > 1.001 ? Cursors.SizeAll : null); return; }
        if (dragCorner >= 0 && model.Session is { } s)
        {
            var r = model.CurrentRect;
            if (r.W > 0 && r.H > 0)
                model.MoveCorner(dragCorner, (float)((p.X - r.X) / r.W * s.PhotoWidth), (float)((p.Y - r.Y) / r.H * s.PhotoHeight));
        }
        else if (panFrom is Point from)
        {
            model.Pan(p.X - from.X, p.Y - from.Y);
            panFrom = p;
        }
    }

    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e)
    {
        dragCorner = -1;
        panFrom = null;
        ReleaseMouseCapture();
    }

    protected override void OnMouseWheel(MouseWheelEventArgs e)
    {
        var p = e.GetPosition(this);
        if ((Keyboard.Modifiers & ModifierKeys.Control) != 0)
        {
            model.SetZoom(model.Zoom * Math.Exp(e.Delta / 120.0 * 0.15), (p.X, p.Y));
            e.Handled = true;
        }
        else if (model.Zoom > 1.001)
        {
            if ((Keyboard.Modifiers & ModifierKeys.Shift) != 0) model.Pan(e.Delta / 3.0, 0); else model.Pan(0, e.Delta / 3.0);
            e.Handled = true;
        }
    }

    // touch screens and precision touchpads: pinch to zoom, drag to move
    protected override void OnManipulationStarting(ManipulationStartingEventArgs e)
    {
        e.ManipulationContainer = this;
        e.Mode = ManipulationModes.Scale | ManipulationModes.Translate;
        e.Handled = true;
    }

    protected override void OnManipulationDelta(ManipulationDeltaEventArgs e)
    {
        var d = e.DeltaManipulation;
        if (Math.Abs(d.Scale.X - 1) > 0.001) model.SetZoom(model.Zoom * d.Scale.X, (e.ManipulationOrigin.X, e.ManipulationOrigin.Y));
        if (!model.EditingCorners) model.Pan(d.Translation.X, d.Translation.Y);
        e.Handled = true;
    }
}
