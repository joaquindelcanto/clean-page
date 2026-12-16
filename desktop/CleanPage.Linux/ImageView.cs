using Gtk;

namespace CleanPage.Linux;

/// The preview: shows the current image zoomed and panned as the AppModel says, a checkerboard behind transparent
/// images, and the four draggable page corners while they are being adjusted. Mirrors ZoomView and CornerEditor
/// in macOS/Sources.
public sealed class ImageView
{
    public DrawingArea Widget { get; }
    readonly AppModel model;

    // the image being shown, converted once to a Cairo surface
    PixelBuffer? shownBuffer;
    Cairo.ImageSurface? surface;
    int dragCorner = -1;
    double lastDX, lastDY, pointerX, pointerY, pinchStartZoom = 1;

    const double DotRadius = 10;

    public ImageView(AppModel model)
    {
        this.model = model;
        Widget = DrawingArea.New();
        Widget.Hexpand = true;
        Widget.Vexpand = true;
        Widget.Focusable = true;
        Widget.SetDrawFunc((_, cr, w, h) => Draw(cr, w, h));
        Widget.OnResize += (_, a) => { model.Viewport = (a.Width, a.Height); };

        var drag = GestureDrag.New();
        drag.OnDragBegin += (_, a) => BeginDrag(a.StartX, a.StartY);
        drag.OnDragUpdate += (g, a) => UpdateDrag(g, a.OffsetX, a.OffsetY);
        drag.OnDragEnd += (_, _) => { dragCorner = -1; };
        Widget.AddController(drag);

        var click = GestureClick.New();
        click.OnPressed += (_, a) => { Widget.GrabFocus(); if (a.NPress == 2 && !NearCorner(a.X, a.Y)) model.ToggleZoom((a.X, a.Y)); };
        Widget.AddController(click);

        var pinch = GestureZoom.New();
        pinch.OnBegin += (_, _) => pinchStartZoom = model.Zoom;
        pinch.OnScaleChanged += (g, a) =>
        {
            g.GetBoundingBoxCenter(out double cx, out double cy);
            model.SetZoom(pinchStartZoom * a.Scale, (cx, cy));
        };
        Widget.AddController(pinch);

        var motion = EventControllerMotion.New();
        motion.OnMotion += (_, a) => { pointerX = a.X; pointerY = a.Y; };
        Widget.AddController(motion);

        // Ctrl + scroll zooms; scrolling moves around a zoomed-in image
        var scroll = EventControllerScroll.New(EventControllerScrollFlags.BothAxes);
        scroll.OnScroll += (c, a) =>
        {
            double dx = a.Dx, dy = a.Dy;
            bool wheel = c.GetUnit() == Gdk.ScrollUnit.Wheel;
            var mods = c.GetCurrentEventState();
            if ((mods & Gdk.ModifierType.ControlMask) != 0)
            {
                model.SetZoom(model.Zoom * Math.Exp(-dy * (wheel ? 0.15 : 0.01)), (pointerX, pointerY));
                return true;
            }
            if (model.Zoom <= 1.001) return false;
            double step = wheel ? 40 : 1;
            model.Pan(-dx * step, -dy * step);
            return true;
        };
        Widget.AddController(scroll);
    }

    public void Refresh() => Widget.QueueDraw();

    /// What is shown right now: the corner editor's photo, or the preview.
    (PixelBuffer? Image, double AspectW, double AspectH, bool Checker) Current()
    {
        if (model.EditingCorners && model.Session is { } s && model.CornerImage is { } ci)
            return (ci, s.PhotoWidth, s.PhotoHeight, false);
        if (model.Preview is { } p) return (p, p.Width, p.Height, model.PreviewMode == ViewMode.Transparent);
        return (null, 0, 0, false);
    }

    void Draw(Cairo.Context cr, int w, int h)
    {
        model.Viewport = (w, h);
        var (image, aw, ah, checker) = Current();
        if (image == null) return;
        model.Content = (aw, ah);
        var r = model.CurrentRect;
        if (r.W <= 0 || r.H <= 0) return;
        EnsureSurface(image);
        if (surface == null) return;

        cr.Save();
        cr.Rectangle(r.X, r.Y, r.W, r.H);
        cr.Clip();
        if (checker) DrawChecker(cr, r);
        else { cr.SetSourceRgb(1, 1, 1); cr.Paint(); }
        cr.Translate(r.X, r.Y);
        cr.Scale(r.W / image.Width, r.H / image.Height);
        cr.SetSourceSurface(surface, 0, 0);
        cr.Paint();
        cr.Restore();

        // a soft outline around the picture, like a print lying on the desk
        cr.SetSourceRgba(0, 0, 0, 0.15);
        cr.Rectangle(r.X - 0.5, r.Y - 0.5, r.W + 1, r.H + 1);
        cr.LineWidth = 1;
        cr.Stroke();

        if (model.EditingCorners && model.EditQuad.Length == 8) DrawCorners(cr, r, aw, ah);
    }

    static void DrawChecker(Cairo.Context cr, AppModel.Rect r)
    {
        const double sq = 12;
        cr.SetSourceRgb(1, 1, 1);
        cr.Paint();
        cr.SetSourceRgb(0.8, 0.8, 0.8);
        int row = 0;
        for (double y = r.Y; y < r.Y + r.H; y += sq, row++)
            for (double x = r.X + (row % 2 == 0 ? 0 : sq); x < r.X + r.W; x += 2 * sq)
                cr.Rectangle(x, y, sq, sq);
        cr.Fill();
    }

    void DrawCorners(Cairo.Context cr, AppModel.Rect r, double aw, double ah)
    {
        var q = model.EditQuad;
        (double, double) P(int i) => (r.X + q[2 * i] / aw * r.W, r.Y + q[2 * i + 1] / ah * r.H);
        var accent = Accent();
        cr.SetSourceRgb(accent.R, accent.G, accent.B);
        cr.LineWidth = 2;
        var (x0, y0) = P(0);
        cr.MoveTo(x0, y0);
        for (int i = 1; i < 4; i++) { var (x, y) = P(i); cr.LineTo(x, y); }
        cr.ClosePath();
        cr.Stroke();
        for (int i = 0; i < 4; i++)
        {
            var (x, y) = P(i);
            cr.Arc(x + 1, y + 2, DotRadius, 0, 2 * Math.PI);           // shadow
            cr.SetSourceRgba(0, 0, 0, 0.25);
            cr.Fill();
            cr.Arc(x, y, DotRadius, 0, 2 * Math.PI);
            cr.SetSourceRgb(1, 1, 1);
            cr.FillPreserve();
            cr.SetSourceRgb(accent.R, accent.G, accent.B);
            cr.LineWidth = 3;
            cr.Stroke();
        }
    }

    /// Ubuntu's orange accent on Ubuntu, GNOME's blue elsewhere.
    static readonly (double R, double G, double B) accent =
        (Environment.GetEnvironmentVariable("XDG_CURRENT_DESKTOP") ?? "").Contains("ubuntu", StringComparison.OrdinalIgnoreCase)
            ? (0.914, 0.329, 0.125) : (0.208, 0.518, 0.894);

    static (double R, double G, double B) Accent() => accent;

    int CornerAt(double x, double y)
    {
        if (!model.EditingCorners || model.EditQuad.Length != 8 || model.Session is not { } s) return -1;
        var r = model.CurrentRect;
        int best = -1;
        double bestD = (DotRadius + 10) * (DotRadius + 10);
        for (int i = 0; i < 4; i++)
        {
            double px = r.X + model.EditQuad[2 * i] / s.PhotoWidth * r.W, py = r.Y + model.EditQuad[2 * i + 1] / s.PhotoHeight * r.H;
            double d = (px - x) * (px - x) + (py - y) * (py - y);
            if (d < bestD) { bestD = d; best = i; }
        }
        return best;
    }

    bool NearCorner(double x, double y) => CornerAt(x, y) >= 0;

    void BeginDrag(double x, double y)
    {
        dragCorner = CornerAt(x, y);
        lastDX = 0; lastDY = 0;
    }

    void UpdateDrag(GestureDrag g, double ox, double oy)
    {
        if (dragCorner >= 0 && model.Session is { } s)
        {
            g.GetStartPoint(out double sx, out double sy);
            var r = model.CurrentRect;
            if (r.W <= 0 || r.H <= 0) return;
            double x = (sx + ox - r.X) / r.W * s.PhotoWidth, y = (sy + oy - r.Y) / r.H * s.PhotoHeight;
            model.MoveCorner(dragCorner, (float)x, (float)y);
            return;
        }
        model.Pan(ox - lastDX, oy - lastDY);
        lastDX = ox; lastDY = oy;
    }

    /// Cairo wants premultiplied BGRA; converted once per image shown.
    void EnsureSurface(PixelBuffer image)
    {
        if (ReferenceEquals(image, shownBuffer) && surface != null) return;
        surface?.Dispose();
        surface = null;
        shownBuffer = image;
        var s = new Cairo.ImageSurface(Cairo.Format.Argb32, image.Width, image.Height);
        s.Flush();
        var dst = s.GetData();
        var src = image.Data;
        int stride = image.Width * 4;      // the row length Cairo uses for 32-bit pixels
        for (int y = 0; y < image.Height; y++)
        {
            int si = y * image.Width * 4, di = y * stride;
            for (int x = 0; x < image.Width; x++, si += 4, di += 4)
            {
                int a = src[si + 3];
                if (a == 255) { dst[di] = src[si + 2]; dst[di + 1] = src[si + 1]; dst[di + 2] = src[si]; dst[di + 3] = 255; }
                else
                {
                    dst[di] = (byte)(src[si + 2] * a / 255); dst[di + 1] = (byte)(src[si + 1] * a / 255);
                    dst[di + 2] = (byte)(src[si] * a / 255); dst[di + 3] = (byte)a;
                }
            }
        }
        s.MarkDirty();
        surface = s;
    }
}
