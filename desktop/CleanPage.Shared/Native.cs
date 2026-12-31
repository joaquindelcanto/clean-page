using System.Runtime.InteropServices;

namespace CleanPage;

// Bindings to the C engine in Core/cleanpage_core.c (built as libcleanpage.so on Linux, cleanpage.dll on Windows).
// The struct layouts must match Core/cleanpage_core.h exactly.

[StructLayout(LayoutKind.Sequential)]
public struct CPTone
{
    public float Knee0, Knee1, Contrast, Saturation;
}

[StructLayout(LayoutKind.Sequential)]
public struct CPAnalysis
{
    public float TrimL, TrimR, TrimT, TrimB;
    public float BoxX0, BoxY0, BoxX1, BoxY1;
    public int BleedL, BleedR, BleedT, BleedB;
    public int HasArt;
    public float PatchX, PatchY, PatchW, PatchH;
    public float CoverL, CoverR, CoverT, CoverB;
    public int Surface;                              // 0 = white paper; 1 = a surface kept in its colour: dark (a chalkboard, Dec 22, 2026) or light coloured (kraft paper, coloured card, Dec 31); 2 = a painting, as photographed
    public float SurfaceR, SurfaceG, SurfaceB;       // the bare surface's colour after cleaning (sRGB 0..1)
}

[StructLayout(LayoutKind.Sequential)]
public struct CPRect
{
    public int X, Y, W, H;
    public CPRect(int x, int y, int w, int h) { X = x; Y = y; W = w; H = h; }
}

public static unsafe class Native
{
    const string Lib = "cleanpage";

    [DllImport(Lib)] public static extern int cp_find_page(byte* rgba, int w, int h, int stride, float* quad);
    [DllImport(Lib)] public static extern void cp_straighten_size(float* quad, float inset, out int w, out int h);
    [DllImport(Lib)] public static extern void cp_straighten(byte* src, int w, int h, int stride, float* quad, float inset,
                                                             byte* dst, int dw, int dh, int dstride);
    [DllImport(Lib)] public static extern void cp_rotate90(byte* src, int w, int h, int stride, int turns, byte* dst, int dstride);
    [DllImport(Lib)] public static extern IntPtr cp_analyze(byte* rgba, int w, int h, int stride, out CPAnalysis a);
    [DllImport(Lib)] public static extern void cp_field_free(IntPtr f);
    [DllImport(Lib)] public static extern void cp_layout(ref CPAnalysis a, int w, int h, int keepPage, float margin, out CPRect main, out CPRect ig);
    [DllImport(Lib)] public static extern void cp_layout_fit(ref CPAnalysis a, int w, int h, int keepPage, float margin, double aspect, out CPRect r);
    [DllImport(Lib)] public static extern void cp_render(IntPtr field, ref CPAnalysis a, byte* rgba, int w, int h, int stride,
                                                         int srcX, int srcY, byte* o, int ow, int oh, int ostride, ref CPTone tone);
    [DllImport(Lib)] public static extern void cp_resize(byte* src, int sw, int sh, int sstride, byte* dst, int dw, int dh, int dstride);
    [DllImport(Lib)] public static extern void cp_white_to_alpha(byte* rgba, int w, int h, int stride);
    [DllImport(Lib)] public static extern void cp_surface_to_alpha(ref CPAnalysis a, ref CPTone tone, byte* rgba, int w, int h, int stride);
}

/// A plain RGBA8 (sRGB) bitmap, top row first, 4 bytes per pixel, no padding.
public sealed unsafe class PixelBuffer
{
    public readonly int Width, Height;
    public readonly byte[] Data;
    public int Stride => Width * 4;

    public PixelBuffer(int width, int height)
    {
        Width = Math.Max(1, width);
        Height = Math.Max(1, height);
        Data = GC.AllocateUninitializedArray<byte>(Width * Height * 4);
    }

    public PixelBuffer(int width, int height, byte[] data)
    {
        Width = width; Height = height; Data = data;
        if (data.Length < width * height * 4) throw new ArgumentException("pixel data too short");
    }

    public void Fill(byte v) => Array.Fill(Data, v);

    public PixelBuffer Resized(int w, int h)
    {
        var o = new PixelBuffer(w, h);
        fixed (byte* s = Data) fixed (byte* d = o.Data)
            Native.cp_resize(s, Width, Height, Stride, d, o.Width, o.Height, o.Stride);
        return o;
    }

    /// A copy whose long side is at most `maxSide` (or this buffer if it is already small enough).
    public PixelBuffer Shrunk(int maxSide)
    {
        double s = (double)maxSide / Math.Max(Width, Height);
        if (s >= 1) return this;
        return Resized(Math.Max(1, (int)(Width * s)), Math.Max(1, (int)(Height * s)));
    }

    /// Quarter turns clockwise.
    public PixelBuffer Rotated(int turns)
    {
        turns = ((turns % 4) + 4) % 4;
        if (turns == 0) return this;
        var o = turns % 2 == 1 ? new PixelBuffer(Height, Width) : new PixelBuffer(Width, Height);
        fixed (byte* s = Data) fixed (byte* d = o.Data)
            Native.cp_rotate90(s, Width, Height, Stride, turns, d, o.Stride);
        return o;
    }

    /// Turn the bare surface transparent, in place (the same step as the saved transparent PNG): white paper, or a
    /// kept surface such as a chalkboard, whose colour comes from the analysis and the tone it was rendered with.
    public void SurfaceToAlpha(CPAnalysis a, CPTone tone)
    {
        fixed (byte* p = Data) Native.cp_surface_to_alpha(ref a, ref tone, p, Width, Height, Stride);
    }

    /// Set every alpha byte to 255 (codecs that read alpha would otherwise see uninitialised values).
    public void Opaque()
    {
        var d = Data;
        for (int i = 3; i < d.Length; i += 4) d[i] = 255;
    }

    /// A copy of the region (clipped to the buffer).
    public PixelBuffer Crop(int x, int y, int w, int h)
    {
        x = Math.Clamp(x, 0, Width - 1); y = Math.Clamp(y, 0, Height - 1);
        w = Math.Clamp(w, 1, Width - x); h = Math.Clamp(h, 1, Height - y);
        var o = new PixelBuffer(w, h);
        for (int row = 0; row < h; row++)
            Buffer.BlockCopy(Data, ((y + row) * Width + x) * 4, o.Data, row * w * 4, w * 4);
        return o;
    }
}
