using System.Buffers.Binary;
using System.Globalization;
using System.Numerics;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace CleanPage;

// Books and book files on Windows and Ubuntu (Dec 30, 2026, while the owner was away): a port of Shared/Books.swift
// and Shared/BookFile.swift, with exactly the same file formats and rules, so a book made on the Mac, iPhone or iPad
// opens here and back.
//
// Books: collections of pages in an order of their own, like albums in Photos. A page can be in any number of books;
// a book only lists its pages, so taking a page out of a book never deletes it. All books are kept in Books.json
// beside the Projects folder.
//
// Book files (".cleanbook"): "CLEANBOOK1\n", an 8-byte big-endian length, the manifest as JSON, then each page's
// file, one after another (offsets in the manifest count from the end of the manifest). Two kinds: for your other
// devices (each page's original photo and its edits) and for someone else (finished pictures only, signed, no notes).
// Every book and page keeps its permanent ID. A book's "version" is a fingerprint of its title, cover, order, layout
// and each page's edits; each device remembers the version it last sent or received (BookRecord.Exchanged). The
// fingerprints must come out exactly as the Swift code makes them, or books would look changed after travelling:
// see SwiftText below.

/// How each page sits on a book's leaf.
public enum BookLayout { Cleaned, Print, BookPage }

/// The cloth a book is bound in.
public enum BookCloth { Teal, Oxblood, Navy, Ochre, Forest, Plum, Charcoal, Sand }

public static class BookKinds
{
    public static string Raw(this BookLayout l) => l switch { BookLayout.Print => "print", BookLayout.BookPage => "bookPage", _ => "cleaned" };
    public static string Title(this BookLayout l) => l switch { BookLayout.Print => "Print", BookLayout.BookPage => "Book Page", _ => "Cleaned" };
    public static BookLayout? Layout(string? raw) => raw switch
    {
        "cleaned" => BookLayout.Cleaned, "print" => BookLayout.Print, "bookPage" => BookLayout.BookPage, _ => null,
    };

    public static readonly BookCloth[] Cloths = Enum.GetValues<BookCloth>();
    public static string Raw(this BookCloth c) => c.ToString().ToLowerInvariant();
    public static string Title(this BookCloth c) => c.ToString();
    public static BookCloth? Cloth(string? raw) => Cloths.Cast<BookCloth?>().FirstOrDefault(c => c!.Value.Raw() == raw);

    /// sRGB, 0…1
    public static (double R, double G, double B) Rgb(this BookCloth c) => c switch
    {
        BookCloth.Teal => (0.12, 0.37, 0.36),
        BookCloth.Oxblood => (0.48, 0.18, 0.18),
        BookCloth.Navy => (0.18, 0.24, 0.42),
        BookCloth.Ochre => (0.62, 0.45, 0.16),
        BookCloth.Forest => (0.20, 0.33, 0.20),
        BookCloth.Plum => (0.37, 0.20, 0.36),
        BookCloth.Charcoal => (0.20, 0.20, 0.21),
        _ => (0.78, 0.71, 0.58),
    };

    /// Light lettering, except on the pale cloth.
    public static (double R, double G, double B) Lettering(this BookCloth c) => c == BookCloth.Sand ? (0.20, 0.16, 0.12) : (0.96, 0.93, 0.86);
}

/// Who a book came from: their name (artist profile) and the ID of their Clean Page library.
public sealed record BookSender(string Name, Guid Library)
{
    public JsonObject ToJson() => new() { ["library"] = Json.Id(Library), ["name"] = Name };

    public static BookSender? FromJson(JsonNode? n) =>
        n is JsonObject o && Json.Str(o, "name") is { } name && Guid.TryParse(Json.Str(o, "library"), out var lib) ? new BookSender(name, lib) : null;
}

public sealed class BookRecord
{
    public Guid Id = Guid.NewGuid();
    public string Title = "New Book";
    public string Subtitle = "";
    public BookCloth Cloth = BookCloth.Teal;
    public Guid? CoverPage;                 // the page on the cover; null = the first page
    public List<Guid> Pages = new();        // in reading order
    public BookLayout Layout = BookLayout.Cleaned;
    public double PageWidth = 8;            // the book's own page size and margin, in inches (Book Page layout)
    public double PageHeight = 10;
    public double Margin = 0.75;
    public DateTime Created = Json.Now();
    // Moving books between devices:
    public BookSender? From;                // set for a book someone else shared: view-only, in Books Shared With You
    public string? Exchanged;               // the version last sent to or received from another device

    /// Someone else's book: it can be read and shown, copied, or removed, not changed.
    public bool IsShared => From != null;

    /// The page shown on the cover.
    public Guid? CoverId => CoverPage is { } c && Pages.Contains(c) ? c : Pages.Count > 0 ? Pages[0] : null;

    /// Width ÷ height of the book's leaves.
    public double LeafAspect => PageWidth > 0 && PageHeight > 0 ? PageWidth / PageHeight : 0.8;

    /// The margin as a share of the page's width (Book Page layout).
    public double MarginFraction => PageWidth > 0 ? Math.Min(0.3, Math.Max(0, Margin / PageWidth)) : 0.09;

    public static readonly (string Label, double W, double H)[] PageSizes =
    {
        ("8 × 10 in", 8, 10), ("8.5 × 11 in", 8.5, 11), ("9 × 12 in", 9, 12), ("11 × 14 in", 11, 14),
        ("A4", 8.27, 11.69), ("12 × 12 in", 12, 12),
    };

    public BookRecord Copy()
    {
        var b = (BookRecord)MemberwiseClone();
        b.Pages = new List<Guid>(Pages);
        return b;
    }

    public JsonObject ToJson()
    {
        var o = new JsonObject
        {
            ["cloth"] = Cloth.Raw(), ["created"] = Json.Date(Created), ["id"] = Json.Id(Id), ["layout"] = Layout.Raw(),
            ["margin"] = Margin, ["pageHeight"] = PageHeight, ["pageWidth"] = PageWidth,
            ["pages"] = new JsonArray(Pages.Select(p => (JsonNode)Json.Id(p)).ToArray()),
            ["subtitle"] = Subtitle, ["title"] = Title,
        };
        if (CoverPage is { } c) o["coverPage"] = Json.Id(c);
        if (From != null) o["from"] = From.ToJson();
        if (Exchanged != null) o["exchanged"] = Exchanged;
        return o;
    }

    /// Unknown or missing keys fall back to the defaults, so older or newer files still open (as Books.swift).
    public static BookRecord? FromJson(JsonNode? n)
    {
        if (n is not JsonObject o || !Guid.TryParse(Json.Str(o, "id"), out var id)) return null;
        var b = new BookRecord { Id = id };
        b.Title = Json.Str(o, "title") ?? "Book";
        b.Subtitle = Json.Str(o, "subtitle") ?? "";
        b.Cloth = BookKinds.Cloth(Json.Str(o, "cloth")) ?? BookCloth.Teal;
        b.CoverPage = Guid.TryParse(Json.Str(o, "coverPage"), out var cover) ? cover : null;
        if (o["pages"] is JsonArray pa)
            foreach (var p in pa) if (Guid.TryParse(Json.Str(p), out var pid)) b.Pages.Add(pid);
        b.Layout = BookKinds.Layout(Json.Str(o, "layout")) ?? BookLayout.Cleaned;
        b.PageWidth = Json.Num(o, "pageWidth") ?? 8;
        b.PageHeight = Json.Num(o, "pageHeight") ?? 10;
        b.Margin = Json.Num(o, "margin") ?? 0.75;
        b.Created = Json.ParseDate(Json.Str(o, "created")) ?? Json.Now();
        b.From = BookSender.FromJson(o["from"]);
        b.Exchanged = Json.Str(o, "exchanged");
        return b;
    }
}

/// Reads and writes the books, all in one small file beside the pages' folders (Books.json, as on the Apple apps).
public sealed class BookStore
{
    public static BookStore Shared { get; } = new();
    readonly string path;
    readonly object gate = new();
    Task chain = Task.CompletedTask;

    public BookStore(string? path = null) { this.path = path ?? Path.Combine(ProjectStore.DataRoot, "Books.json"); }

    public List<BookRecord> Load()
    {
        try
        {
            if (File.Exists(path) && JsonNode.Parse(File.ReadAllText(path)) is JsonArray a)
                return a.Select(BookRecord.FromJson).OfType<BookRecord>().ToList();
        }
        catch { }
        return new List<BookRecord>();
    }

    public void Save(IEnumerable<BookRecord> books)
    {
        string json = new JsonArray(books.Select(b => (JsonNode)b.ToJson()).ToArray()).ToJsonString(Json.Pretty);
        lock (gate) chain = chain.ContinueWith(_ =>
        {
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(path)!);
                File.WriteAllText(path + ".part", json);
                File.Move(path + ".part", path, overwrite: true);
            }
            catch { }
        }, TaskScheduler.Default);
    }

    public void Flush() { Task t; lock (gate) t = chain; t.Wait(TimeSpan.FromSeconds(5)); }
}

/// This copy of Clean Page's identity, and which other libraries the person said are theirs (Swift's `Library`, kept
/// in UserDefaults there; here in library.json in the data folder).
public static class Library
{
    static string folder = ProjectStore.DataRoot;
    /// The data folder (set by AppModel, beside its Projects folder). Changing it reads that folder's library.json.
    public static string Folder
    {
        get { lock (gate) return folder; }
        set { lock (gate) { if (folder != value) { folder = value; id = null; mine = null; } } }
    }
    static readonly object gate = new();
    static string FilePath => Path.Combine(folder, "library.json");
    static Guid? id;
    static HashSet<Guid>? mine;

    static void Load()
    {
        if (id != null) return;
        mine = new HashSet<Guid>();
        try
        {
            if (File.Exists(FilePath) && JsonNode.Parse(File.ReadAllText(FilePath)) is JsonObject o)
            {
                if (Guid.TryParse(Json.Str(o, "libraryID"), out var g)) id = g;
                if (o["myLibraries"] is JsonArray a)
                    foreach (var x in a) if (Guid.TryParse(Json.Str(x), out var l)) mine.Add(l);
            }
        }
        catch { }
        if (id == null) { id = Guid.NewGuid(); Save(); }
    }

    static void Save()
    {
        var o = new JsonObject
        {
            ["libraryID"] = Json.Id(id!.Value),
            ["myLibraries"] = new JsonArray(mine!.Select(Json.Id).OrderBy(s => s, StringComparer.Ordinal).Select(s => (JsonNode)s).ToArray()),
        };
        try
        {
            Directory.CreateDirectory(folder);
            File.WriteAllText(FilePath, o.ToJsonString(Json.Pretty));
        }
        catch { }
    }

    public static Guid Id { get { lock (gate) { Load(); return id!.Value; } } }

    /// Libraries on the person's other devices (they said so when a book first came from one).
    public static IReadOnlySet<Guid> Mine { get { lock (gate) { Load(); return new HashSet<Guid>(mine!); } } }

    public static void AddMine(Guid library) { lock (gate) { Load(); if (mine!.Add(library)) Save(); } }

    public static bool IsMine(Guid library) => library == Id || Mine.Contains(library);
}

public static class BookFile
{
    public const string FileExtension = "cleanbook";
    static readonly byte[] Magic = Encoding.ASCII.GetBytes("CLEANBOOK1\n");

    public enum PageKind { Original, Picture }     // the photo as taken with its edits; the finished picture only

    public sealed class Page
    {
        public Guid Id;
        public PageKind Kind;
        public ProjectRecord Record = new();      // name, details, edits (a picture page's edits are unused)
        public string FileName = "";               // e.g. "original.heic" or "picture.jpg"
        public string Fingerprint = "";
        public long Offset;
        public long Length;

        public JsonObject ToJson() => new()
        {
            ["fileName"] = FileName, ["fingerprint"] = Fingerprint, ["id"] = Json.Id(Id),
            ["kind"] = Kind == PageKind.Picture ? "picture" : "original", ["length"] = Length, ["offset"] = Offset,
            ["record"] = Record.ToJsonObject(),
        };

        // Swift decodes these strictly: every key must be there.
        public static Page FromJson(JsonNode? n)
        {
            if (n is not JsonObject o || !Guid.TryParse(Json.Str(o, "id"), out var id)) throw new Problem(ProblemKind.Unreadable);
            var kind = Json.Str(o, "kind") switch { "original" => PageKind.Original, "picture" => PageKind.Picture, _ => throw new Problem(ProblemKind.Unreadable) };
            var record = o["record"] is JsonObject r ? ProjectRecord.FromJson(r) : null;
            if (record == null || Json.Str(o, "fileName") is not { } fileName || Json.Str(o, "fingerprint") is not { } print
                || Json.Long(o, "offset") is not { } offset || Json.Long(o, "length") is not { } length || offset < 0 || length < 0)
                throw new Problem(ProblemKind.Unreadable);
            return new Page { Id = id, Kind = kind, Record = record, FileName = fileName, Fingerprint = print, Offset = offset, Length = length };
        }
    }

    public sealed class Manifest
    {
        public int Format = 1;
        public DateTime Sent = Json.Now();
        public BookSender From = new("", Guid.Empty);
        public string? Device;              // "iPhone", "iPad", "Mac", "Windows", "Ubuntu": names a kept-both copy
        public bool ForOthers;              // finished pictures only, for someone else
        public BookRecord Book = new();
        public string Version = "";
        public List<Page> Pages = new();

        public JsonObject ToJson()
        {
            var o = new JsonObject
            {
                ["book"] = Book.ToJson(), ["forOthers"] = ForOthers, ["format"] = Format, ["from"] = From.ToJson(),
                ["pages"] = new JsonArray(Pages.Select(p => (JsonNode)p.ToJson()).ToArray()),
                ["sent"] = Json.Date(Sent), ["version"] = Version,
            };
            if (Device != null) o["device"] = Device;
            return o;
        }

        public static Manifest FromJson(JsonObject o)
        {
            var from = BookSender.FromJson(o["from"]);
            var book = BookRecord.FromJson(o["book"]);
            if (from == null || book == null || Json.Bool(o, "forOthers") is not { } forOthers || Json.Str(o, "version") is not { } version
                || Json.ParseDate(Json.Str(o, "sent")) is not { } sent || o["pages"] is not JsonArray pages)
                throw new Problem(ProblemKind.Unreadable);
            return new Manifest
            {
                Format = (int)(Json.Long(o, "format") ?? 1), Sent = sent, From = from, Device = Json.Str(o, "device"),
                ForOthers = forOthers, Book = book, Version = version, Pages = pages.Select(Page.FromJson).ToList(),
            };
        }
    }

    public enum ProblemKind { NotABook, NewerFormat, Unreadable }

    public sealed class Problem : Exception
    {
        public ProblemKind Kind { get; }
        public Problem(ProblemKind kind) : base("Book file: " + kind) { Kind = kind; }
    }

    /// Writes a book file: the manifest, then each page's file. `files` gives each page's file on disk, by page ID.
    public static void Write(Manifest manifest, IReadOnlyDictionary<Guid, string> files, string target)
    {
        long offset = 0;
        foreach (var p in manifest.Pages)
        {
            if (!files.TryGetValue(p.Id, out var f)) throw new Problem(ProblemKind.Unreadable);
            long size = FileSize(f);
            p.Offset = offset;
            p.Length = size;
            offset += size;
        }
        byte[] json = Encoding.UTF8.GetBytes(manifest.ToJson().ToJsonString(Json.Compact));
        try { File.Delete(target); } catch { }
        using var output = new FileStream(target, FileMode.Create, FileAccess.Write);
        output.Write(Magic);
        Span<byte> n = stackalloc byte[8];
        BinaryPrimitives.WriteUInt64BigEndian(n, (ulong)json.Length);
        output.Write(n);
        output.Write(json);
        foreach (var p in manifest.Pages)
        {
            using var input = File.OpenRead(files[p.Id]);
            input.CopyTo(output, 1 << 20);
        }
    }

    /// Reads a book file's manifest. `start` is where the page files begin.
    public static (Manifest Manifest, long Start) Read(string path)
    {
        FileStream input;
        try { input = File.OpenRead(path); } catch { throw new Problem(ProblemKind.Unreadable); }
        using (input)
        {
            var head = new byte[Magic.Length + 8];
            if (input.ReadAtLeast(head, head.Length, throwOnEndOfStream: false) != head.Length || !head.AsSpan(0, Magic.Length).SequenceEqual(Magic))
                throw new Problem(ProblemKind.NotABook);
            ulong n = BinaryPrimitives.ReadUInt64BigEndian(head.AsSpan(Magic.Length));
            if (n >= 64 << 20) throw new Problem(ProblemKind.Unreadable);
            var json = new byte[n];
            if (input.ReadAtLeast(json, json.Length, throwOnEndOfStream: false) != json.Length) throw new Problem(ProblemKind.Unreadable);
            JsonObject? o;
            try { o = JsonNode.Parse(json) as JsonObject; } catch { o = null; }
            if (o == null) throw new Problem(ProblemKind.Unreadable);
            // a newer Clean Page may add things this one doesn't know; the format number says whether it can still read it
            if (Json.Long(o, "format") is > 1) throw new Problem(ProblemKind.NewerFormat);
            Manifest m;
            try { m = Manifest.FromJson(o); }
            catch (Problem) { throw; }
            catch { throw new Problem(ProblemKind.Unreadable); }
            return (m, head.Length + (long)n);
        }
    }

    /// Copies one page's file out of a book file.
    public static bool Extract(Page page, string path, long start, string target)
    {
        try
        {
            using var input = File.OpenRead(path);
            if (start + page.Offset + page.Length > input.Length) return false;
            input.Seek(start + page.Offset, SeekOrigin.Begin);
            try { File.Delete(target); } catch { }
            using var output = new FileStream(target, FileMode.Create, FileAccess.Write);
            var buffer = new byte[1 << 20];
            long left = page.Length;
            while (left > 0)
            {
                int got = input.Read(buffer, 0, (int)Math.Min(left, buffer.Length));
                if (got <= 0) return false;
                output.Write(buffer, 0, got);
                left -= got;
            }
            return true;
        }
        catch { return false; }
    }

    // MARK: fingerprints

    /// FNV-1a, 64 bits, over the UTF-8 bytes, written in base 36 (as Swift's String(h, radix: 36)).
    public static string Hash(string text)
    {
        ulong h = 1469598103934665603;
        foreach (byte b in Encoding.UTF8.GetBytes(text)) h = unchecked((h ^ b) * 1099511628211);
        if (h == 0) return "0";
        const string digits = "0123456789abcdefghijklmnopqrstuvwxyz";
        var sb = new StringBuilder();
        while (h > 0) { sb.Insert(0, digits[(int)(h % 36)]); h /= 36; }
        return sb.ToString();
    }

    /// A page's name, details and edits, and its photo's size: anything that changes how it looks or reads.
    public static string Fingerprint(ProjectRecord r, long fileSize)
    {
        string quad = r.QuadValues is { } q
            ? string.Join(";", Enumerable.Range(0, 4).Select(i => SwiftText.Fixed4(q[2 * i]) + "," + SwiftText.Fixed4(q[2 * i + 1])))
            : "";
        var d = r.Details;
        return Hash(string.Join("|", r.Name, d.DateMade, d.Media, d.About, d.Notes, d.Artist,
                                r.Rotation.ToString(CultureInfo.InvariantCulture), quad, SwiftText.SettingsJson(r.Settings),
                                fileSize.ToString(CultureInfo.InvariantCulture)));
    }

    /// A book's version: its own settings, its page order and each page's fingerprint.
    public static string Version(BookRecord b, IReadOnlyDictionary<Guid, string> pageFingerprints)
    {
        var pages = b.Pages.Where(pageFingerprints.ContainsKey).Select(id => Json.Id(id) + ":" + pageFingerprints[id]);
        return Hash(string.Join("|", b.Title, b.Subtitle, b.Cloth.Raw(), b.CoverPage is { } c ? Json.Id(c) : "", b.Layout.Raw(),
                                SwiftText.Description(b.PageWidth), SwiftText.Description(b.PageHeight), SwiftText.Description(b.Margin))
                    + "#" + string.Join(",", pages));
    }

    public static long FileSize(string path) { try { return new FileInfo(path).Length; } catch { return 0; } }
}

/// Text exactly as the Swift code writes it, for fingerprints.
public static class SwiftText
{
    /// Swift's `String(someDouble)`: the shortest form that reads back the same, with ".0" on whole numbers
    /// ("8.0", "0.75", "8.27"), and "1e-05" style for very small or large numbers.
    public static string Description(double v)
    {
        if (double.IsNaN(v)) return "nan";
        if (double.IsInfinity(v)) return v > 0 ? "inf" : "-inf";
        double a = Math.Abs(v);
        string s;
        if (a != 0 && (a < 1e-4 || a >= 9007199254740992.0))
        {
            string r = v.ToString("R", CultureInfo.InvariantCulture);  // "1E-05", "1.5E+16"
            int e = r.IndexOf('E');
            if (e < 0) return r;
            int exp = int.Parse(r[(e + 1)..], CultureInfo.InvariantCulture);
            return r[..e] + "e" + (exp < 0 ? "-" : "+") + Math.Abs(exp).ToString("00", CultureInfo.InvariantCulture);
        }
        s = v.ToString("R", CultureInfo.InvariantCulture);
        if (s.Contains('E'))   // .NET writes exponents from 1e15 on; Swift writes all digits up to 2^53
            s = ((decimal)v).ToString(CultureInfo.InvariantCulture);
        return s.Contains('.') ? s : s + ".0";
    }

    /// A number as Swift's JSONEncoder writes it: the description without a trailing ".0".
    public static string JsonNumber(double v)
    {
        string s = Description(v);
        return s.EndsWith(".0", StringComparison.Ordinal) ? s[..^2] : s;
    }

    /// The photo settings as Swift's JSONEncoder writes them with sorted keys and no spaces (as in BookFile.fingerprint).
    public static string SettingsJson(PhotoSettings s)
    {
        static string B(bool b) => b ? "true" : "false";
        var parts = new List<string>
        {
            "\"contrast\":" + JsonNumber(s.Contrast),
            "\"keepPage\":" + B(s.KeepPage),
            "\"margin\":" + JsonNumber(s.Margin),
        };
        if (s.MarginB is bool mb) parts.Add("\"marginB\":" + B(mb));
        if (s.MarginL is bool ml) parts.Add("\"marginL\":" + B(ml));
        if (s.MarginR is bool mr) parts.Add("\"marginR\":" + B(mr));
        if (s.MarginT is bool mt) parts.Add("\"marginT\":" + B(mt));
        parts.Add("\"printHeight\":" + JsonNumber(s.PrintHeight));
        parts.Add("\"printMatchOrientation\":" + B(s.PrintMatchOrientation));
        parts.Add("\"printWidth\":" + JsonNumber(s.PrintWidth));
        parts.Add("\"vividness\":" + JsonNumber(s.Vividness));
        parts.Add("\"whitening\":" + JsonNumber(s.Whitening));
        return "{" + string.Join(",", parts) + "}";
    }

    /// C's "%.4f": the exact value of the double rounded to 4 decimals, halves to even (as printf on the Mac).
    public static string Fixed4(double v)
    {
        if (!double.IsFinite(v)) return double.IsNaN(v) ? "nan" : v > 0 ? "inf" : "-inf";
        long bits = BitConverter.DoubleToInt64Bits(v);
        bool negative = bits < 0;
        int exp = (int)((bits >> 52) & 0x7FF);
        long frac = bits & 0xFFFFFFFFFFFFFL;
        BigInteger mant = exp == 0 ? frac : frac | (1L << 52);
        int e = (exp == 0 ? 1 : exp) - 1075;             // v = mant × 2^e
        BigInteger scaled;
        if (e >= 0) scaled = mant * BigInteger.Pow(2, e) * 10000;
        else
        {
            BigInteger num = mant * 10000, den = BigInteger.Pow(2, -e);
            scaled = BigInteger.DivRem(num, den, out var rem);
            int c = (rem * 2).CompareTo(den);
            if (c > 0 || (c == 0 && !scaled.IsEven)) scaled += 1;
        }
        string digits = scaled.ToString(CultureInfo.InvariantCulture).PadLeft(5, '0');
        return (negative ? "-" : "") + digits[..^4] + "." + digits[^4..];
    }
}

/// Pictures that came in books from other people (or finished pictures with no photo behind them), kept apart from
/// your own pages: <data folder>/Clean Page/Received/<page id>/ with project.json, picture.jpg and received.json.
public sealed class ReceivedStore
{
    public static ReceivedStore Shared { get; } = new();
    public string Root { get; }

    public sealed record Info(string Fingerprint, BookSender From)
    {
        public JsonObject ToJson() => new() { ["fingerprint"] = Fingerprint, ["from"] = From.ToJson() };
        public static Info? FromJson(JsonNode? n) =>
            n is JsonObject o && Json.Str(o, "fingerprint") is { } f && BookSender.FromJson(o["from"]) is { } from ? new Info(f, from) : null;
    }

    public ReceivedStore(string? root = null) { Root = root ?? Path.Combine(ProjectStore.DataRoot, "Received"); }

    public string Folder(Guid id) => Path.Combine(Root, Json.Id(id));

    public List<(ProjectRecord Record, Info Info)> LoadAll()
    {
        var list = new List<(ProjectRecord, Info)>();
        try
        {
            if (!Directory.Exists(Root)) return list;
            foreach (var dir in Directory.EnumerateDirectories(Root))
            {
                try
                {
                    var r = ProjectRecord.FromJson(File.ReadAllText(Path.Combine(dir, "project.json")));
                    var info = Info.FromJson(JsonNode.Parse(File.ReadAllText(Path.Combine(dir, "received.json"))));
                    if (r != null && info != null) list.Add((r, info));
                }
                catch { }
            }
        }
        catch { }
        return list;
    }

    /// Saves a received page; `picture` is moved into place.
    public bool Save(ProjectRecord record, Info info, string picture)
    {
        string dir = Folder(record.Id);
        try
        {
            Directory.CreateDirectory(dir);
            // a changed picture: the old one and anything made from it go
            foreach (var f in Directory.EnumerateFiles(dir)) try { File.Delete(f); } catch { }
            File.Move(picture, Path.Combine(dir, record.OriginalFileName ?? "picture.jpg"), overwrite: true);
            File.WriteAllText(Path.Combine(dir, "project.json"), record.ToJson());
            File.WriteAllText(Path.Combine(dir, "received.json"), info.ToJson().ToJsonString(Json.Pretty));
            return true;
        }
        catch { return false; }
    }

    public void Delete(Guid id) { try { Directory.Delete(Folder(id), true); } catch { } }
}

/// Small helpers for reading and writing JSON the way the Apple apps do (upper-case IDs, ISO 8601 dates in whole
/// seconds: Swift's .iso8601 decoding refuses fractions of a second).
static class Json
{
    public static readonly JsonSerializerOptions Pretty = new() { WriteIndented = true };
    public static readonly JsonSerializerOptions Compact = new() { WriteIndented = false };

    public static string Id(Guid g) => g.ToString().ToUpperInvariant();
    public static DateTime Now() { var n = DateTime.UtcNow; return n.AddTicks(-(n.Ticks % TimeSpan.TicksPerSecond)); }
    public static string Date(DateTime d) => d.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);
    public static DateTime? ParseDate(string? s) =>
        s != null && DateTime.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var d) ? d : null;

    public static string? Str(JsonNode? n) { try { return n?.GetValue<string>(); } catch { return null; } }
    public static string? Str(JsonObject o, string k) => Str(o[k]);
    public static double? Num(JsonObject o, string k) { try { return o[k]?.GetValue<double>(); } catch { return null; } }
    public static long? Long(JsonObject o, string k)
    {
        try { return o[k] is JsonValue v ? (v.TryGetValue<long>(out var l) ? l : (long?)(v.TryGetValue<double>(out var d) && d == Math.Floor(d) ? (long)d : null)) : null; }
        catch { return null; }
    }
    public static bool? Bool(JsonObject o, string k) { try { return o[k]?.GetValue<bool>(); } catch { return null; } }
}
