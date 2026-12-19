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

/// The title and description written into saved pictures (from the page's name and details) as XMP, which
/// Photos, Lightroom, Windows and other apps read. The notes are never included. Mirrors Engine.FileText on the Mac.
public static class FileText
{
    static string Xml(string s) => System.Security.SecurityElement.Escape(s) ?? "";

    static byte[]? Xmp(string title, string caption, Signature? sig)
    {
        title = title.Trim(); caption = caption.Trim();
        if (title.Length == 0 && caption.Length == 0 && sig == null) return null;
        var sb = new StringBuilder();
        sb.Append("<?xpacket begin=\"\uFEFF\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>");
        sb.Append("<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\">");
        sb.Append("<rdf:Description rdf:about=\"\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"");
        if (sig != null) sb.Append(" xmlns:Iptc4xmpCore=\"http://iptc.org/std/Iptc4xmpCore/1.0/xmlns/\"");
        sb.Append(">");
        if (title.Length > 0) sb.Append("<dc:title><rdf:Alt><rdf:li xml:lang=\"x-default\">").Append(Xml(title)).Append("</rdf:li></rdf:Alt></dc:title>");
        if (caption.Length > 0) sb.Append("<dc:description><rdf:Alt><rdf:li xml:lang=\"x-default\">").Append(Xml(caption)).Append("</rdf:li></rdf:Alt></dc:description>");
        if (sig != null)
        {
            // the artist, the copyright line and how to reach them, where photo apps and galleries look
            sb.Append("<dc:creator><rdf:Seq><rdf:li>").Append(Xml(sig.Artist)).Append("</rdf:li></rdf:Seq></dc:creator>");
            sb.Append("<dc:rights><rdf:Alt><rdf:li xml:lang=\"x-default\">").Append(Xml(sig.Copyright)).Append("</rdf:li></rdf:Alt></dc:rights>");
            if (sig.Link.Length > 0 || sig.Email.Length > 0)
            {
                sb.Append("<Iptc4xmpCore:CreatorContactInfo rdf:parseType=\"Resource\">");
                if (sig.Link.Length > 0) sb.Append("<Iptc4xmpCore:CiUrlWork>").Append(Xml(sig.Link)).Append("</Iptc4xmpCore:CiUrlWork>");
                if (sig.Email.Length > 0) sb.Append("<Iptc4xmpCore:CiEmailWork>").Append(Xml(sig.Email)).Append("</Iptc4xmpCore:CiEmailWork>");
                sb.Append("</Iptc4xmpCore:CreatorContactInfo>");
            }
        }
        sb.Append("</rdf:Description></rdf:RDF></x:xmpmeta><?xpacket end=\"w\"?>");
        return Encoding.UTF8.GetBytes(sb.ToString());
    }

    /// Adds an XMP block to a JPEG, after its JFIF header if it has one.
    public static byte[] AddToJpeg(byte[] jpeg, string title, string caption, Signature? sig = null)
    {
        if (jpeg.Length < 4 || jpeg[0] != 0xFF || jpeg[1] != 0xD8 || Xmp(title, caption, sig) is not { } xmp) return jpeg;
        byte[] ns = Encoding.ASCII.GetBytes("http://ns.adobe.com/xap/1.0/\0");
        int len = 2 + ns.Length + xmp.Length;
        if (len > 65535) return jpeg;                                 // far longer than any description
        int at = 2;
        if (jpeg[2] == 0xFF && jpeg[3] == 0xE0) at = 4 + ((jpeg[4] << 8) | jpeg[5]);     // keep JFIF first
        var o = new byte[jpeg.Length + 2 + len];
        Buffer.BlockCopy(jpeg, 0, o, 0, at);
        o[at] = 0xFF; o[at + 1] = 0xE1; o[at + 2] = (byte)(len >> 8); o[at + 3] = (byte)len;
        Buffer.BlockCopy(ns, 0, o, at + 4, ns.Length);
        Buffer.BlockCopy(xmp, 0, o, at + 4 + ns.Length, xmp.Length);
        Buffer.BlockCopy(jpeg, at, o, at + 2 + len, jpeg.Length - at);
        return o;
    }

    /// Adds an XMP block to a PNG, as an iTXt chunk right after its IHDR chunk.
    public static byte[] AddToPng(byte[] png, string title, string caption, Signature? sig = null)
    {
        if (png.Length < 33 || png[1] != (byte)'P' || Xmp(title, caption, sig) is not { } xmp) return png;
        var data = new List<byte>(Encoding.ASCII.GetBytes("XML:com.adobe.xmp"));
        data.AddRange(new byte[] { 0, 0, 0, 0, 0 });                 // end of keyword, no compression, no language, no translation
        data.AddRange(xmp);
        byte[] type = Encoding.ASCII.GetBytes("iTXt");
        var chunk = new List<byte>();
        int n = data.Count;
        chunk.AddRange(new[] { (byte)(n >> 24), (byte)(n >> 16), (byte)(n >> 8), (byte)n });
        chunk.AddRange(type);
        chunk.AddRange(data);
        uint crc = Crc32(type.Concat(data));
        chunk.AddRange(new[] { (byte)(crc >> 24), (byte)(crc >> 16), (byte)(crc >> 8), (byte)crc });
        const int afterIHDR = 8 + 4 + 4 + 13 + 4;                    // signature, then IHDR's length, type, data, CRC
        var o = new byte[png.Length + chunk.Count];
        Buffer.BlockCopy(png, 0, o, 0, afterIHDR);
        chunk.CopyTo(o, afterIHDR);
        Buffer.BlockCopy(png, afterIHDR, o, afterIHDR + chunk.Count, png.Length - afterIHDR);
        return o;
    }

    static uint Crc32(IEnumerable<byte> bytes)
    {
        uint c = 0xFFFFFFFF;
        foreach (byte b in bytes)
        {
            c ^= b;
            for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
        }
        return c ^ 0xFFFFFFFF;
    }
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
    public static byte[] SinglePage(byte[] jpeg, double widthIn, double heightIn, string title, string subject = "", string author = "")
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
        Obj($"<< /Title {PdfText(title)}{(subject.Trim().Length > 0 ? " /Subject " + PdfText(subject) : "")}{(author.Trim().Length > 0 ? " /Author " + PdfText(author) : "")} /Creator (Clean Page) /Producer (Clean Page) >>");
        long xref = ms.Position;
        W($"xref\n0 {offsets.Count + 1}\n0000000000 65535 f \n");
        foreach (var o in offsets) W(o.ToString("D10", CultureInfo.InvariantCulture) + " 00000 n \n");
        W($"trailer\n<< /Size {offsets.Count + 1} /Root 1 0 R /Info {offsets.Count} 0 R >>\nstartxref\n{xref}\n%%EOF\n");
        return ms.ToArray();
    }

    /// A PDF text string: plain text in brackets, or UTF-16 in hex for anything beyond plain ASCII.
    static string PdfText(string s)
    {
        if (s.All(c => c >= 32 && c < 127))
        {
            var sb = new StringBuilder("(");
            foreach (char c in s) { if (c == '(' || c == ')' || c == '\\') sb.Append('\\'); sb.Append(c); }
            return sb.Append(')').ToString();
        }
        return "<FEFF" + Convert.ToHexString(Encoding.BigEndianUnicode.GetBytes(s)) + ">";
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

/// What can be read from a photo file without opening the whole picture.
public static class PhotoFile
{
    /// When the photo was taken (EXIF DateTimeOriginal in a JPEG), or else when the file was last changed.
    public static DateTime Taken(string path)
    {
        try
        {
            using var f = File.OpenRead(path);
            var head = new byte[Math.Min(f.Length, 256 * 1024)];
            int n = f.Read(head, 0, head.Length);
            if (ExifDate(head.AsSpan(0, n)) is DateTime d) return d;
        }
        catch { }
        try { return File.GetLastWriteTime(path); } catch { return DateTime.Now; }
    }

    /// A date the way the date-made field shows it, for example "Dec 14, 2026".
    public static string DateText(DateTime d) => d.ToString("MMM d, yyyy", CultureInfo.CurrentCulture);

    static DateTime? ExifDate(ReadOnlySpan<byte> b)
    {
        if (b.Length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
        int i = 2;
        while (i + 4 <= b.Length && b[i] == 0xFF)
        {
            int marker = b[i + 1], len = (b[i + 2] << 8) | b[i + 3];
            if (marker == 0xDA || len < 2) break;                                     // the picture data starts
            if (marker == 0xE1 && i + 2 + len <= b.Length && len > 8 && b.Slice(i + 4, 6).SequenceEqual("Exif\0\0"u8))
                return TiffDate(b.Slice(i + 10, len - 8));
            i += 2 + len;
        }
        return null;
    }

    static DateTime? TiffDate(ReadOnlySpan<byte> t)
    {
        if (t.Length < 8) return null;
        bool le = t[0] == (byte)'I';
        int U16(ReadOnlySpan<byte> s, int o) => o + 2 > s.Length ? -1 : le ? s[o] | (s[o + 1] << 8) : (s[o] << 8) | s[o + 1];
        long U32(ReadOnlySpan<byte> s, int o) => o + 4 > s.Length ? -1 : le
            ? s[o] | (s[o + 1] << 8) | (s[o + 2] << 16) | ((long)s[o + 3] << 24)
            : ((long)s[o] << 24) | (s[o + 1] << 16) | (s[o + 2] << 8) | s[o + 3];
        // finds a tag in the directory at `dir`: (value or offset)
        long Find(ReadOnlySpan<byte> s, long dir, int tag)
        {
            int count = U16(s, (int)dir);
            for (int k = 0; k < count && count > 0; k++)
            {
                int e = (int)dir + 2 + 12 * k;
                if (U16(s, e) == tag) return U32(s, e + 8);
            }
            return -1;
        }
        DateTime? Parse(ReadOnlySpan<byte> s, long off)
        {
            if (off < 0 || off + 19 > s.Length) return null;
            string text = Encoding.ASCII.GetString(s.Slice((int)off, 19));
            return DateTime.TryParseExact(text, "yyyy:MM:dd HH:mm:ss", CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) ? d : null;
        }
        long ifd0 = U32(t, 4);
        if (ifd0 < 8 || ifd0 >= t.Length) return null;
        long exif = Find(t, ifd0, 0x8769);
        if (exif > 0 && exif < t.Length && Parse(t, Find(t, exif, 0x9003)) is DateTime taken) return taken;
        return Parse(t, Find(t, ifd0, 0x0132));
    }

    /// The width and height of a JPEG or PNG, read from its header; (0, 0) for anything else.
    public static (int Width, int Height) PixelSize(string path)
    {
        try
        {
            using var f = File.OpenRead(path);
            var b = new byte[Math.Min(f.Length, 512 * 1024)];
            int n = f.Read(b, 0, b.Length);
            var s = b.AsSpan(0, n);
            if (n > 24 && s[0] == 0x89 && s[1] == (byte)'P')
                return ((s[16] << 24) | (s[17] << 16) | (s[18] << 8) | s[19], (s[20] << 24) | (s[21] << 16) | (s[22] << 8) | s[23]);
            if (n > 4 && s[0] == 0xFF && s[1] == 0xD8)
            {
                int i = 2;
                while (i + 9 < n && s[i] == 0xFF)
                {
                    int marker = s[i + 1], len = (s[i + 2] << 8) | s[i + 3];
                    if (marker is >= 0xC0 and <= 0xCF and not 0xC4 and not 0xC8 and not 0xCC)
                        return ((s[i + 7] << 8) | s[i + 8], (s[i + 5] << 8) | s[i + 6]);
                    if (len < 2) break;
                    i += 2 + len;
                }
            }
        }
        catch { }
        return (0, 0);
    }
}

/// One picture made for sharing or exporting, with what the Share / Export window shows about it.
public sealed record ShareFile(string Path, long Bytes, int Width, int Height)
{
    public static ShareFile Of(string path)
    {
        long bytes = 0;
        try { bytes = new FileInfo(path).Length; } catch { }
        var (w, h) = PhotoFile.PixelSize(path);
        return new ShareFile(path, bytes, w, h);
    }

    /// "3024 × 4032 · 2.1 MB", or just the size when the dimensions aren't known.
    public string Summary => (Width > 0 ? $"{Width} × {Height} · " : "") + Names.FileSize(Bytes);
}

/// Every kind of picture the Share / Export window offers for one page.
public sealed class ShareFiles
{
    public ShareFile? Main, Instagram, Png, Print, Pdf, Original;
}
