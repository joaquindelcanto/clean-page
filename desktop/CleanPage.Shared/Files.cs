using System.Globalization;
using System.Text;

namespace CleanPage;

/// Reading and writing image files, done with each system's own decoders and encoders
/// (Windows Imaging Component on Windows, GdkPixbuf on Linux), so phone photos, HEIC included where the
/// system supports it, open the way the system's own photo viewer opens them.
public interface IImageCodec
{
    /// The photo upright (its orientation tag applied), as RGBA. Null if it can't be read.
    PixelBuffer? Load(string path);
    /// A small upright copy for the photo list. Null if it can't be read.
    PixelBuffer? Thumbnail(string path, int size);
    /// JPEG bytes (alpha ignored). quality 0...100.
    byte[] EncodeJpeg(PixelBuffer image, int quality);
    /// PNG bytes with alpha.
    byte[] EncodePng(PixelBuffer image);
    /// File extensions (lower case, without the dot) this system can open.
    IReadOnlySet<string> Extensions { get; }
}

public static class Jpeg
{
    /// Stores a print resolution in a JPEG's JFIF header (adding the header if the encoder left it out),
    /// so other apps print the file at the intended size.
    public static byte[] WithDPI(byte[] jpeg, int dpi)
    {
        if (jpeg.Length < 4 || jpeg[0] != 0xFF || jpeg[1] != 0xD8) return jpeg;
        dpi = Math.Clamp(dpi, 1, 65535);
        // existing JFIF APP0 right after SOI: FF E0 len "JFIF\0" ver(2) units(1) xd(2) yd(2) ...
        if (jpeg.Length > 18 && jpeg[2] == 0xFF && jpeg[3] == 0xE0 &&
            jpeg[6] == (byte)'J' && jpeg[7] == (byte)'F' && jpeg[8] == (byte)'I' && jpeg[9] == (byte)'F' && jpeg[10] == 0)
        {
            var copy = (byte[])jpeg.Clone();
            copy[13] = 1;                                       // dots per inch
            copy[14] = (byte)(dpi >> 8); copy[15] = (byte)dpi;
            copy[16] = (byte)(dpi >> 8); copy[17] = (byte)dpi;
            return copy;
        }
        byte[] app0 = { 0xFF, 0xE0, 0x00, 0x10, (byte)'J', (byte)'F', (byte)'I', (byte)'F', 0x00, 0x01, 0x01, 0x01,
                        (byte)(dpi >> 8), (byte)dpi, (byte)(dpi >> 8), (byte)dpi, 0x00, 0x00 };
        var o = new byte[jpeg.Length + app0.Length];
        o[0] = 0xFF; o[1] = 0xD8;
        Buffer.BlockCopy(app0, 0, o, 2, app0.Length);
        Buffer.BlockCopy(jpeg, 2, o, 2 + app0.Length, jpeg.Length - 2);
        return o;
    }

    /// Width and height from a JPEG's frame header.
    public static (int W, int H, int Components)? Size(byte[] jpeg)
    {
        int i = 2;
        while (i + 9 < jpeg.Length)
        {
            if (jpeg[i] != 0xFF) { i++; continue; }
            byte m = jpeg[i + 1];
            if (m == 0xD8 || m == 0x01 || (m >= 0xD0 && m <= 0xD7)) { i += 2; continue; }
            int len = (jpeg[i + 2] << 8) | jpeg[i + 3];
            if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC)
                return ((jpeg[i + 7] << 8) | jpeg[i + 8], (jpeg[i + 5] << 8) | jpeg[i + 6], jpeg[i + 9]);
            i += 2 + len;
        }
        return null;
    }
}

public static class Pdf
{
    /// A one-page PDF exactly `widthIn` x `heightIn` inches with the JPEG filling the page. The JPEG is embedded
    /// as it is, so the PDF is about the same size as the JPEG.
    public static byte[] SinglePage(byte[] jpeg, double widthIn, double heightIn, string title)
    {
        var size = Jpeg.Size(jpeg) ?? throw new ArgumentException("not a JPEG");
        string pw = (widthIn * 72).ToString("0.###", CultureInfo.InvariantCulture);
        string ph = (heightIn * 72).ToString("0.###", CultureInfo.InvariantCulture);
        string cs = size.Components == 1 ? "/DeviceGray" : size.Components == 4 ? "/DeviceCMYK" : "/DeviceRGB";
        var ms = new MemoryStream();
        var offsets = new List<long>();
        void W(string s) { var b = Encoding.ASCII.GetBytes(s); ms.Write(b, 0, b.Length); }
        void Obj(string body) { offsets.Add(ms.Position); W($"{offsets.Count} 0 obj\n{body}\nendobj\n"); }

        W("%PDF-1.4\n");
        ms.Write(new byte[] { (byte)'%', 0xE2, 0xE3, 0xCF, 0xD3, (byte)'\n' });     // marks the file as binary
        Obj("<< /Type /Catalog /Pages 2 0 R >>");
        Obj("<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
        Obj($"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {pw} {ph}] /Resources << /XObject << /Im0 4 0 R >> >> /Contents 5 0 R >>");
        offsets.Add(ms.Position);
        W($"4 0 obj\n<< /Type /XObject /Subtype /Image /Width {size.W} /Height {size.H} /ColorSpace {cs} /BitsPerComponent 8 /Filter /DCTDecode /Length {jpeg.Length} >>\nstream\n");
        ms.Write(jpeg, 0, jpeg.Length);
        W("\nendstream\nendobj\n");
        string content = $"q {pw} 0 0 {ph} 0 0 cm /Im0 Do Q";
        Obj($"<< /Length {content.Length} >>\nstream\n{content}\nendstream");
        Obj($"<< /Title ({PdfText(title)}) /Creator (Clean Page) /Producer (Clean Page) >>");
        long xref = ms.Position;
        W($"xref\n0 {offsets.Count + 1}\n0000000000 65535 f \n");
        foreach (var o in offsets) W(o.ToString("D10", CultureInfo.InvariantCulture) + " 00000 n \n");
        W($"trailer\n<< /Size {offsets.Count + 1} /Root 1 0 R /Info {offsets.Count} 0 R >>\nstartxref\n{xref}\n%%EOF\n");
        return ms.ToArray();
    }

    static string PdfText(string s)
    {
        var sb = new StringBuilder();
        foreach (char c in s)
        {
            if (c == '(' || c == ')' || c == '\\') sb.Append('\\').Append(c);
            else if (c >= 32 && c < 127) sb.Append(c);
            else sb.Append('?');
        }
        return sb.ToString();
    }
}

public static class Names
{
    /// The photo's file name without extension and without a leading "[ORIGINAL] ".
    /// A file size the way people read it, for example "4.2 MB".
    public static string FileSize(long bytes)
    {
        string[] units = { "bytes", "KB", "MB", "GB", "TB" };
        double v = bytes; int u = 0;
        while (v >= 1000 && u < units.Length - 1) { v /= 1000; u++; }
        return u == 0 ? $"{bytes} bytes" : v < 10 ? $"{v:0.0} {units[u]}" : $"{v:0} {units[u]}";
    }

    public static string BaseName(string path)
    {
        var name = Path.GetFileNameWithoutExtension(path);
        const string prefix = "[ORIGINAL] ";
        if (name.StartsWith(prefix, StringComparison.Ordinal)) name = name[prefix.Length..];
        return name.Length == 0 ? "Artwork" : name;
    }

    /// A file-system-safe version of a name the user typed (safe on Windows too, since files are shared).
    public static string SafeName(string name, string fallbackPath)
    {
        var sb = new StringBuilder();
        foreach (char c in name)
            sb.Append(c < 32 || "/\\:*?\"<>|".IndexOf(c) >= 0 ? '-' : c);
        var n = sb.ToString().Trim();
        while (n.StartsWith('.')) n = n[1..];
        n = n.TrimEnd('.', ' ');
        return n.Length == 0 ? BaseName(fallbackPath) : n;
    }
}
