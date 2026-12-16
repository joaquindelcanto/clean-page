using System.Runtime.InteropServices;
using GdkPixbuf;

namespace CleanPage.Linux;

/// Opens and saves images with GdkPixbuf, the image library every GNOME app uses. HEIC photos open when the
/// system has the HEIF loader (Ubuntu package heif-gdk-pixbuf, which the Clean Page package recommends).
public sealed unsafe class LinuxCodec : IImageCodec
{
    public IReadOnlySet<string> Extensions { get; }

    public LinuxCodec()
    {
        var set = new HashSet<string> { "jpg", "jpeg", "png" };
        // whatever else this system's loaders understand
        foreach (var dir in new[] { "/usr/lib/x86_64-linux-gnu/gdk-pixbuf-2.0/2.10.0/loaders", "/usr/lib/aarch64-linux-gnu/gdk-pixbuf-2.0/2.10.0/loaders" })
        {
            if (!Directory.Exists(dir)) continue;
            foreach (var f in Directory.EnumerateFiles(dir))
            {
                var n = Path.GetFileName(f);
                if (n.Contains("heif")) { set.Add("heic"); set.Add("heif"); }
                if (n.Contains("webp")) set.Add("webp");
                if (n.Contains("tiff")) { set.Add("tif"); set.Add("tiff"); }
                if (n.Contains("avif")) set.Add("avif");
            }
        }
        foreach (var e in new[] { "tif", "tiff", "bmp", "webp" }) set.Add(e);     // built into most GdkPixbuf builds or common loaders
        Extensions = set;
    }

    static Pixbuf? Open(string path, int size)
    {
        try
        {
            // not disposed here: the upright copy can be the same object when no turn is needed
            var raw = size > 0 ? Pixbuf.NewFromFileAtSize(path, size, size) : Pixbuf.NewFromFile(path);
            return raw?.ApplyEmbeddedOrientation() ?? raw;      // turn it upright, as the photo viewer shows it
        }
        catch
        {
            return null;
        }
    }

    static PixelBuffer ToBuffer(Pixbuf p)
    {
        int w = p.GetWidth(), h = p.GetHeight(), stride = p.GetRowstride(), n = p.GetNChannels();
        var o = new PixelBuffer(w, h);
        byte* src = (byte*)p.ReadPixels();
        fixed (byte* dst0 = o.Data)
        {
            for (int y = 0; y < h; y++)
            {
                byte* s = src + (long)y * stride;
                byte* d = dst0 + (long)y * w * 4;
                if (n == 4)
                    Buffer.MemoryCopy(s, d, w * 4, w * 4);
                else
                    for (int x = 0; x < w; x++) { d[4 * x] = s[n * x]; d[4 * x + 1] = s[n * x + 1]; d[4 * x + 2] = s[n * x + 2]; d[4 * x + 3] = 255; }
            }
        }
        return o;
    }

    public PixelBuffer? Load(string path)
    {
        using var p = Open(path, 0);
        return p == null ? null : ToBuffer(p);
    }

    public PixelBuffer? Thumbnail(string path, int size)
    {
        using var p = Open(path, size);
        return p == null ? null : ToBuffer(p);
    }

    static Pixbuf FromBuffer(PixelBuffer b, bool alpha)
    {
        byte[] data;
        if (alpha) data = b.Data;
        else
        {
            data = GC.AllocateUninitializedArray<byte>(b.Width * b.Height * 3);
            var s = b.Data;
            for (int i = 0, j = 0; j < data.Length; i += 4, j += 3) { data[j] = s[i]; data[j + 1] = s[i + 1]; data[j + 2] = s[i + 2]; }
        }
        var bytes = GLib.Bytes.New(data);
        return Pixbuf.NewFromBytes(bytes, Colorspace.Rgb, alpha, 8, b.Width, b.Height, b.Width * (alpha ? 4 : 3));
    }

    static byte[] Save(Pixbuf p, string type, string[] keys, string[] values)
    {
        string tmp = Path.Combine(Path.GetTempPath(), "clean-page-" + Guid.NewGuid().ToString("N") + "." + type);
        try
        {
            if (!p.Savev(tmp, type, keys, values)) return Array.Empty<byte>();
            return File.ReadAllBytes(tmp);
        }
        catch { return Array.Empty<byte>(); }
        finally { try { File.Delete(tmp); } catch { } }
    }

    public byte[] EncodeJpeg(PixelBuffer image, int quality)
    {
        using var p = FromBuffer(image, false);
        return Save(p, "jpeg", new[] { "quality" }, new[] { Math.Clamp(quality, 1, 100).ToString() });
    }

    public byte[] EncodePng(PixelBuffer image)
    {
        using var p = FromBuffer(image, true);
        return Save(p, "png", new[] { "compression" }, new[] { "6" });
    }
}
