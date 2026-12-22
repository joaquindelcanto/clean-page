namespace CleanPage;

/// Everything heavy for one photo: the straightened page, a smaller copy for the preview, and the lighting analysis.
/// Same steps as PageSession in Shared/Engine.swift, with the C engine doing what Core Image and Vision do on the Mac.
public sealed unsafe class PageSession : IDisposable
{
    public PixelBuffer Page { get; }
    public PixelBuffer Preview { get; }
    public CPAnalysis Analysis { get; }
    public PixelBuffer Original { get; }          // the photo, upright and turned, at most 1600 px (Original view, corner editor)
    public PixelBuffer Photo { get; }             // the photo at full size (zoomed-in Original view and corner editor)
    public int PhotoWidth => Photo.Width;
    public int PhotoHeight => Photo.Height;
    public float[] Quad { get; }                  // page corners in photo pixels: TL, TR, BR, BL as x,y pairs
    IntPtr fieldPtr;

    PageSession(PixelBuffer photo, PixelBuffer page, CPAnalysis a, IntPtr f, float[] quad)
    {
        Photo = photo; Page = page; Analysis = a; fieldPtr = f; Quad = quad;
        Preview = page.Shrunk(1400);
        Original = photo.Shrunk(1600);
    }

    public IntPtr Field => fieldPtr;

    public static PageSession? Open(IImageCodec codec, string path, float[]? quad, int rotation)
    {
        var loaded = codec.Load(path);
        if (loaded == null) return null;
        // The page is found and straightened on the photo as taken, then turned pixel for pixel, so rotating
        // never moves the corners or changes the picture: only its direction.
        int turns = ((rotation % 4) + 4) % 4;
        var photo = loaded.Rotated(turns);
        var q0 = quad != null ? Engine.UnturnQuad(quad, turns, loaded.Width, loaded.Height) : Engine.FindPage(loaded);
        var q = Engine.TurnQuad(q0, turns, loaded.Width, loaded.Height);
        PixelBuffer straight = Engine.IsWholeFrame(q0, loaded.Width, loaded.Height) ? loaded : Engine.Straighten(loaded, q0, quad == null ? 0.003f : 0f);
        if (straight.Width < 16 || straight.Height < 16) straight = loaded;
        PixelBuffer page = straight.Rotated(turns);
        IntPtr f;
        CPAnalysis a;
        fixed (byte* p = page.Data) f = Native.cp_analyze(p, page.Width, page.Height, page.Stride, out a);
        if (f == IntPtr.Zero) return null;
        return new PageSession(photo, page, a, f, q);
    }

    public void Dispose()
    {
        if (fieldPtr != IntPtr.Zero) { Native.cp_field_free(fieldPtr); fieldPtr = IntPtr.Zero; }
        GC.SuppressFinalize(this);
    }

    ~PageSession() { if (fieldPtr != IntPtr.Zero) Native.cp_field_free(fieldPtr); }
}

public static unsafe class Engine
{
    public static float[] WholeFrame(int w, int h) => new float[] { 0, 0, w, 0, w, h, 0, h };

    public static bool IsWholeFrame(float[] q, int w, int h)
    {
        var full = WholeFrame(w, h);
        if (q.Length != 8) return true;
        for (int i = 0; i < 8; i++) if (Math.Abs(q[i] - full[i]) > 1.5f) return false;
        return true;
    }

    /// Corners (x0,y0 .. x3,y3: top-left, top-right, bottom-right, bottom-left) after `turns` quarter turns clockwise
    /// of a photo that measured w x h before turning.
    public static float[] TurnQuad(float[] quad, int turns, int w, int h)
    {
        var q = (float[])quad.Clone();
        float sw = w, sh = h;
        for (int t = 0; t < ((turns % 4) + 4) % 4; t++)
        {
            var o = new float[8];
            for (int i = 0; i < 4; i++)
            {
                int from = (i + 3) % 4;
                o[2 * i] = sh - q[2 * from + 1];
                o[2 * i + 1] = q[2 * from];
            }
            q = o; (sw, sh) = (sh, sw);
        }
        return q;
    }

    /// The opposite of TurnQuad: corners on the turned photo back to the photo as taken, which measured w x h.
    public static float[] UnturnQuad(float[] quad, int turns, int w, int h)
    {
        var q = (float[])quad.Clone();
        for (int k = ((turns % 4) + 4) % 4 - 1; k >= 0; k--)
        {
            float bh = k % 2 == 0 ? h : w;                // height before turn k
            var o = new float[8];
            for (int i = 0; i < 4; i++)
            {
                int from = (i + 1) % 4;
                o[2 * i] = q[2 * from + 1];
                o[2 * i + 1] = bh - q[2 * from];
            }
            q = o;
        }
        return q;
    }

    /// Page corners in photo pixels, found on a copy about 1280 px across (the same size the Mac uses).
    public static float[] FindPage(PixelBuffer photo)
    {
        var small = photo.Shrunk(1280);
        var q = new float[8];
        fixed (byte* p = small.Data) fixed (float* qp = q)
            Native.cp_find_page(p, small.Width, small.Height, small.Stride, qp);
        float sx = (float)photo.Width / small.Width, sy = (float)photo.Height / small.Height;
        for (int i = 0; i < 4; i++)
        {
            q[2 * i] = Math.Clamp(q[2 * i] * sx, 0, photo.Width);
            q[2 * i + 1] = Math.Clamp(q[2 * i + 1] * sy, 0, photo.Height);
        }
        return q;
    }

    /// Straighten the page to a rectangle. `inset` (a fraction of the page size) shaves the outline inward;
    /// used for automatically found outlines, never for corners the user placed.
    public static PixelBuffer Straighten(PixelBuffer photo, float[] quad, float inset)
    {
        int w, h;
        fixed (float* qp = quad) Native.cp_straighten_size(qp, inset, out w, out h);
        if (w < 16 || h < 16 || (long)w * h > 400_000_000) return photo;
        var o = new PixelBuffer(w, h);
        fixed (byte* s = photo.Data) fixed (byte* d = o.Data) fixed (float* qp = quad)
            Native.cp_straighten(s, photo.Width, photo.Height, photo.Stride, qp, inset, d, w, h, o.Stride);
        return o;
    }

    /// The analysis with the user's per-side margin choices applied.
    public static CPAnalysis AdjustedAnalysis(PageSession s, PhotoSettings settings)
    {
        var a = s.Analysis;
        if (settings.MarginL is bool l) a.BleedL = l ? 0 : 1;
        if (settings.MarginR is bool r) a.BleedR = r ? 0 : 1;
        if (settings.MarginT is bool t) a.BleedT = t ? 0 : 1;
        if (settings.MarginB is bool b) a.BleedB = b ? 0 : 1;
        return a;
    }

    /// The print region in page pixels (full resolution when `full`) and the size in inches it stands for.
    public static (CPRect Rect, double W, double H)? PrintLayout(PageSession s, PhotoSettings settings, PrintSpec spec, bool full)
    {
        if (!spec.IsValid) return null;
        var src = full ? s.Page : s.Preview;
        var a = AdjustedAnalysis(s, settings);
        int keep = settings.KeepPage ? 1 : 0;
        Native.cp_layout(ref a, src.Width, src.Height, keep, (float)settings.Margin, out var mainR, out _);
        var size = spec.Oriented(mainR);
        Native.cp_layout_fit(ref a, src.Width, src.Height, keep, (float)settings.Margin, size.W / size.H, out var r);
        if (r.W <= 0 || r.H <= 0) return null;
        return (r, size.W, size.H);
    }

    /// Size and resolution of the print version of this photo.
    public static PrintInfo? GetPrintInfo(PageSession s, PhotoSettings settings, PrintSpec spec)
    {
        if (PrintLayout(s, settings, spec, true) is not { } p) return null;
        return new PrintInfo(p.W, p.H, p.Rect.W / p.W);
    }

    public static PixelBuffer? Render(PageSession s, PhotoSettings settings, bool full, OutputKind output, PrintSpec? spec = null)
    {
        var src = full ? s.Page : s.Preview;
        var a = AdjustedAnalysis(s, settings);
        Native.cp_layout(ref a, src.Width, src.Height, settings.KeepPage ? 1 : 0, (float)settings.Margin, out var mainR, out var igR);
        var r = mainR;
        if (output == OutputKind.Instagram) r = igR;
        if (output == OutputKind.Print)
        {
            if (spec is not { } sp || PrintLayout(s, settings, sp, full) is not { } p) return null;
            r = p.Rect;
        }
        if (r.W <= 0 || r.H <= 0 || r.W >= 30000 || r.H >= 30000) return null;
        var o = new PixelBuffer(r.W, r.H);
        var tone = settings.Tone;
        fixed (byte* sp = src.Data) fixed (byte* op = o.Data)
            Native.cp_render(s.Field, ref a, sp, src.Width, src.Height, src.Stride, r.X, r.Y, op, o.Width, o.Height, o.Stride, ref tone);
        if (output == OutputKind.Instagram) return o.Resized(1080, 1440);
        return o;
    }

    /// Saves the cleaned JPEG and any extras under `name`. Returns the files written, or null on failure.
    /// `original` also saves the photo exactly as taken: true names it "[ORIGINAL] name", false "name original".
    public static List<string>? Export(IImageCodec codec, PageSession s, PhotoSettings settings, string source, string name, string? folder,
                                       bool instagram, bool png, PrintSpec? print, bool printPDF, bool? original = null,
                                       PageDetails? details = null, string? title = null, Signature? signature = null)
    {
        var sig = signature;
        string fileTitle = (title ?? name).Trim(), caption = details?.Caption() ?? "";   // written into the pictures
        string dir = folder ?? Path.Combine(Path.GetDirectoryName(source) ?? ".", "Cleaned");
        try { Directory.CreateDirectory(dir); } catch { return null; }
        string baseName = Names.SafeName(name, source);
        var written = new List<string>();
        var main = Render(s, settings, true, OutputKind.Main);
        if (main == null) return null;
        string mainPath = Path.Combine(dir, baseName + ".jpg");
        if (!Write(mainPath, FileText.AddToJpeg(codec.EncodeJpeg(main, 92), fileTitle, caption, sig))) return null;
        written.Add(mainPath);
        if (png)
        {
            main.SurfaceToAlpha(s.Analysis, settings.Tone);
            string p = Path.Combine(dir, baseName + " transparent.png");
            if (Write(p, FileText.AddToPng(codec.EncodePng(main), fileTitle, caption, sig))) written.Add(p);
        }
        if (instagram && Render(s, settings, true, OutputKind.Instagram) is { } ig)
        {
            string p = Path.Combine(dir, baseName + " 3x4 IG.jpg");
            if (Write(p, FileText.AddToJpeg(codec.EncodeJpeg(ig, 92), fileTitle, caption, sig))) written.Add(p);
        }
        if (print is { } spec && GetPrintInfo(s, settings, spec) is { } info && Render(s, settings, true, OutputKind.Print, spec) is { } full)
        {
            // resample to a whole-number resolution so the file prints at exactly the size asked for
            int dpi = info.SavedDPI;
            int pw = Math.Max(1, (int)Math.Round(info.Width * dpi)), ph = Math.Max(1, (int)Math.Round(info.Height * dpi));
            var sized = pw == full.Width && ph == full.Height ? full : full.Resized(pw, ph);
            string printName = baseName + " " + PrintSpec.Label(info.Width, info.Height);
            var jpeg = Jpeg.WithDPI(codec.EncodeJpeg(sized, 95), dpi);
            string p = Path.Combine(dir, printName + ".jpg");
            if (Write(p, FileText.AddToJpeg(jpeg, fileTitle, caption, sig))) written.Add(p);
            if (printPDF)
            {
                string pdf = Path.Combine(dir, printName + ".pdf");
                if (Write(pdf, Pdf.SinglePage(jpeg, info.Width, info.Height, fileTitle.Length > 0 ? fileTitle : baseName, caption, sig?.Artist ?? ""))) written.Add(pdf);
            }
        }
        if (original is bool prefixed)
        {
            // the photo exactly as it was taken, copied byte for byte
            string ext = Path.GetExtension(source);
            string p = Path.Combine(dir, (prefixed ? "[ORIGINAL] " + baseName : baseName + " original") + (ext.Length > 1 ? ext : ".jpg"));
            try { File.Copy(source, p, overwrite: true); written.Add(p); } catch { }
        }
        return written;
    }

    /// Writes through a temporary file so a failed save never leaves half a file behind.
    static bool Write(string path, byte[] data)
    {
        if (data.Length == 0) return false;
        string tmp = path + ".part";
        try
        {
            File.WriteAllBytes(tmp, data);
            File.Move(tmp, path, overwrite: true);
            return true;
        }
        catch
        {
            try { File.Delete(tmp); } catch { }
            return false;
        }
    }
}
