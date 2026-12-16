using System.IO;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace CleanPage.Windows;

/// Opens and saves images with the Windows Imaging Component, the same image code Windows' own Photos app uses.
/// HEIC photos open when the "HEIF Image Extensions" from the Microsoft Store are installed.
public sealed class WindowsCodec : IImageCodec
{
    public IReadOnlySet<string> Extensions { get; } =
        new HashSet<string> { "jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp", "jxr", "avif" };

    static BitmapFrame? Decode(string path)
    {
        try
        {
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            var dec = BitmapDecoder.Create(fs, BitmapCreateOptions.PreservePixelFormat | BitmapCreateOptions.IgnoreColorProfile, BitmapCacheOption.OnLoad);
            return dec.Frames.Count > 0 ? dec.Frames[0] : null;
        }
        catch { return null; }
    }

    /// The EXIF orientation (1 = upright ... 8), read through Windows' format-independent photo properties.
    static int Orientation(BitmapFrame f)
    {
        try
        {
            if (f.Metadata is BitmapMetadata m)
            {
                var v = m.GetQuery("System.Photo.Orientation");
                if (v is ushort u) return u;
                if (v is int i) return i;
            }
        }
        catch { }
        return 1;
    }

    static unsafe PixelBuffer ToBuffer(BitmapSource src)
    {
        var conv = src.Format == PixelFormats.Bgra32 ? src : new FormatConvertedBitmap(src, PixelFormats.Bgra32, null, 0);
        int w = conv.PixelWidth, h = conv.PixelHeight;
        var o = new PixelBuffer(w, h);
        conv.CopyPixels(o.Data, w * 4, 0);
        var d = o.Data;
        for (int i = 0; i < d.Length; i += 4) (d[i], d[i + 2]) = (d[i + 2], d[i]);     // BGRA -> RGBA
        return o;
    }

    /// Applies an EXIF orientation so the picture is upright.
    static PixelBuffer Upright(PixelBuffer b, int orientation)
    {
        return orientation switch
        {
            2 => FlipH(b),
            3 => b.Rotated(2),
            4 => FlipH(b.Rotated(2)),
            5 => FlipH(b.Rotated(1)),
            6 => b.Rotated(1),
            7 => FlipH(b.Rotated(3)),
            8 => b.Rotated(3),
            _ => b,
        };
    }

    static PixelBuffer FlipH(PixelBuffer b)
    {
        var o = new PixelBuffer(b.Width, b.Height);
        for (int y = 0; y < b.Height; y++)
            for (int x = 0; x < b.Width; x++)
                Buffer.BlockCopy(b.Data, (y * b.Width + x) * 4, o.Data, (y * b.Width + (b.Width - 1 - x)) * 4, 4);
        return o;
    }

    public PixelBuffer? Load(string path)
    {
        var f = Decode(path);
        if (f == null) return null;
        try { return Upright(ToBuffer(f), Orientation(f)); } catch { return null; }
    }

    public PixelBuffer? Thumbnail(string path, int size)
    {
        var f = Decode(path);
        if (f == null) return null;
        try
        {
            BitmapSource src = f.Thumbnail ?? (BitmapSource)f;
            double s = (double)size / Math.Max(src.PixelWidth, src.PixelHeight);
            if (s < 1) src = new TransformedBitmap(src, new ScaleTransform(s, s));
            return Upright(ToBuffer(src), Orientation(f));
        }
        catch { return null; }
    }

    static BitmapSource ToBitmap(PixelBuffer b, bool alpha)
    {
        var bgra = new byte[b.Data.Length];
        var s = b.Data;
        for (int i = 0; i < s.Length; i += 4) { bgra[i] = s[i + 2]; bgra[i + 1] = s[i + 1]; bgra[i + 2] = s[i]; bgra[i + 3] = alpha ? s[i + 3] : (byte)255; }
        var bmp = BitmapSource.Create(b.Width, b.Height, 96, 96, alpha ? PixelFormats.Bgra32 : PixelFormats.Bgr32, null, bgra, b.Width * 4);
        bmp.Freeze();
        return bmp;
    }

    public byte[] EncodeJpeg(PixelBuffer image, int quality)
    {
        try
        {
            var enc = new JpegBitmapEncoder { QualityLevel = Math.Clamp(quality, 1, 100) };
            enc.Frames.Add(BitmapFrame.Create(new FormatConvertedBitmap(ToBitmap(image, false), PixelFormats.Bgr24, null, 0)));
            using var ms = new MemoryStream();
            enc.Save(ms);
            return ms.ToArray();
        }
        catch { return Array.Empty<byte>(); }
    }

    public byte[] EncodePng(PixelBuffer image)
    {
        try
        {
            var enc = new PngBitmapEncoder();
            enc.Frames.Add(BitmapFrame.Create(ToBitmap(image, true)));
            using var ms = new MemoryStream();
            enc.Save(ms);
            return ms.ToArray();
        }
        catch { return Array.Empty<byte>(); }
    }

    /// For showing a buffer on screen.
    public static BitmapSource ToImage(PixelBuffer b) => ToBitmap(b, true);
}
