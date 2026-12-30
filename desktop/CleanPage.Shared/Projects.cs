using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace CleanPage;

// Saved projects: each photo the user is working on is kept with its corners, framing and settings, so it can be
// reopened exactly as it was left. Same file format as the Mac (Shared/Projects.swift):
//   <data folder>/Clean Page/Projects/<id>/project.json, plus original.<ext>: Clean Page's own copy of the photo,
//   so moving or deleting the user's file never affects the page (user, Dec 17).
// The data folder is %LOCALAPPDATA% on Windows and ~/.local/share on Linux.

/// One saved piece.
public sealed class ProjectRecord
{
    public Guid Id;
    public DateTime Created = DateTime.UtcNow;
    public DateTime Modified = DateTime.UtcNow;
    public string Name = "Artwork";             // used for the saved files
    public PageDetails Details = new();         // date or year made, media, description, notes (Dec 17)
    public int Rotation;                        // quarter turns clockwise
    public float[]? Quad;                       // page corners placed by hand (TL,TR,BR,BL x,y); null = find automatically
    public double[]? QuadFile;                  // the corners exactly as read from the file (the Apple apps keep doubles);
                                                // written back and fingerprinted while they still match Quad (books, Dec 30)
    public PhotoSettings Settings = new();
    public string? SourcePath;                  // where the photo was imported from (only to notice it being added twice)
    public string? OriginalFileName;            // Clean Page's own copy inside the project folder; null in projects
                                                // from before Dec 17, which pointed at the user's file and are dropped
    public bool Hidden;                         // in the Hidden collection (Dec 29, as Shared/Projects.swift): left out of
                                                // the page list until the person proves it's them. A lock, not encryption.

    const string DateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'";

    public string ToJson() => ToJsonObject().ToJsonString(new JsonSerializerOptions { WriteIndented = true });

    /// The corners as doubles, as the Apple apps would read them from this record's file: the values read from the
    /// file while they still match, otherwise each float as it is written (its shortest form).
    public double[]? QuadValues
    {
        get
        {
            if (Quad is not { Length: 8 } q) return null;
            if (QuadFile is { Length: 8 } f && Enumerable.Range(0, 8).All(i => (float)f[i] == q[i])) return (double[])f.Clone();
            return q.Select(v => double.Parse(v.ToString("R", CultureInfo.InvariantCulture), CultureInfo.InvariantCulture)).ToArray();
        }
    }

    public JsonObject ToJsonObject()
    {
        var s = Settings;
        var settings = new JsonObject
        {
            ["contrast"] = s.Contrast, ["keepPage"] = s.KeepPage, ["margin"] = s.Margin,
            ["printHeight"] = s.PrintHeight, ["printMatchOrientation"] = s.PrintMatchOrientation, ["printWidth"] = s.PrintWidth,
            ["vividness"] = s.Vividness, ["whitening"] = s.Whitening,
        };
        if (s.MarginL is bool l) settings["marginL"] = l;
        if (s.MarginR is bool r) settings["marginR"] = r;
        if (s.MarginT is bool t) settings["marginT"] = t;
        if (s.MarginB is bool b) settings["marginB"] = b;
        var o = new JsonObject
        {
            ["created"] = Created.ToUniversalTime().ToString(DateFormat, CultureInfo.InvariantCulture),
            ["id"] = Id.ToString().ToUpperInvariant(),
            ["modified"] = Modified.ToUniversalTime().ToString(DateFormat, CultureInfo.InvariantCulture),
            ["name"] = Name,
            ["rotation"] = Rotation,
            ["settings"] = settings,
        };
        if (QuadValues is { } q)
        {
            var arr = new JsonArray();
            for (int i = 0; i < 4; i++) arr.Add(new JsonArray(q[2 * i], q[2 * i + 1]));     // the Mac writes points as [x, y]
            o["quad"] = arr;
        }
        if (SourcePath != null) o["sourcePath"] = SourcePath;
        if (OriginalFileName != null) o["originalFileName"] = OriginalFileName;
        // details are written only when filled in, with the Mac's keys
        if (Details.DateMade.Length > 0) o["dateMade"] = Details.DateMade;
        if (Details.Media.Length > 0) o["media"] = Details.Media;
        if (Details.About.Length > 0) o["description"] = Details.About;
        if (Details.Notes.Length > 0) o["notes"] = Details.Notes;
        if (Details.Artist.Length > 0) o["artist"] = Details.Artist;
        if (Hidden) o["hidden"] = true;           // written only when true, as the Apple apps do
        return o;
    }

    /// Every field falls back to its default, so older or newer project files always open.
    public static ProjectRecord? FromJson(string json)
    {
        try { return JsonNode.Parse(json) is JsonObject o ? FromJson(o) : null; }
        catch { return null; }
    }

    public static ProjectRecord? FromJson(JsonObject o)
    {
        try
        {
            if (!Guid.TryParse(Str(o, "id"), out var id)) return null;
            var r = new ProjectRecord { Id = id };
            r.Created = Date(o, "created") ?? DateTime.UtcNow;
            r.Modified = Date(o, "modified") ?? r.Created;
            r.Name = Str(o, "name") ?? "Artwork";
            r.Rotation = (int)(Num(o, "rotation") ?? 0);
            if (o["quad"] is JsonArray qa && qa.Count == 4)
            {
                var q = new double[8];
                bool ok = true;
                for (int i = 0; i < 4; i++)
                {
                    if (qa[i] is JsonArray p && p.Count == 2) { q[2 * i] = p[0]!.GetValue<double>(); q[2 * i + 1] = p[1]!.GetValue<double>(); }
                    else ok = false;
                }
                if (ok) { r.QuadFile = q; r.Quad = q.Select(v => (float)v).ToArray(); }
            }
            if (o["settings"] is JsonObject s)
            {
                var d = new PhotoSettings();
                r.Settings = d with
                {
                    KeepPage = Bool(s, "keepPage") ?? d.KeepPage,
                    Margin = Num(s, "margin") ?? d.Margin,
                    Whitening = Num(s, "whitening") ?? d.Whitening,
                    Contrast = Num(s, "contrast") ?? d.Contrast,
                    Vividness = Num(s, "vividness") ?? d.Vividness,
                    MarginL = Bool(s, "marginL"), MarginR = Bool(s, "marginR"), MarginT = Bool(s, "marginT"), MarginB = Bool(s, "marginB"),
                    PrintWidth = Num(s, "printWidth") ?? d.PrintWidth,
                    PrintHeight = Num(s, "printHeight") ?? d.PrintHeight,
                    PrintMatchOrientation = Bool(s, "printMatchOrientation") ?? d.PrintMatchOrientation,
                };
            }
            r.SourcePath = Str(o, "sourcePath");
            r.OriginalFileName = Str(o, "originalFileName");
            r.Details = new PageDetails(Str(o, "dateMade") ?? "", Str(o, "media") ?? "", Str(o, "description") ?? "", Str(o, "notes") ?? "",
                                        Str(o, "artist") ?? "");
            r.Hidden = Bool(o, "hidden") ?? false;
            return r;
        }
        catch { return null; }
    }

    static string? Str(JsonObject o, string k) { try { return o[k]?.GetValue<string>(); } catch { return null; } }
    static double? Num(JsonObject o, string k) { try { return o[k]?.GetValue<double>(); } catch { return null; } }
    static bool? Bool(JsonObject o, string k) { try { return o[k]?.GetValue<bool>(); } catch { return null; } }
    static DateTime? Date(JsonObject o, string k)
    {
        var s = Str(o, k);
        return s != null && DateTime.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var d) ? d : null;
    }
}

/// What the person knows about a piece, besides its name. All free text. Everything but the notes is also written
/// into the pictures Clean Page saves (see `Engine.Export`). Same as PageDetails in Shared/Projects.swift.
public sealed record PageDetails(string DateMade = "", string Media = "", string About = "", string Notes = "", string Artist = "")
{
    // Artist (Dec 19): who made it, when not the artist profile's owner; empty = the profile

    /// The text other apps show as the picture's description: the description, then "Media, date."
    public string Caption()
    {
        string line = string.Join(", ", new[] { Media.Trim(), DateMade.Trim() }.Where(x => x.Length > 0));
        if (line.Length > 0 && !line.EndsWith('.')) line += ".";
        return string.Join("\n\n", new[] { About.Trim(), line }.Where(x => x.Length > 0));
    }
}

/// Reads and writes saved projects. Writes happen on a background thread, one at a time.
public sealed class ProjectStore
{
    public static readonly string DataRoot = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData, Environment.SpecialFolderOption.Create), "Clean Page");

    public static ProjectStore Shared { get; } = new();

    public string Root { get; }
    readonly object gate = new();
    Task chain = Task.CompletedTask;

    public ProjectStore(string? root = null)
    {
        Root = root ?? Path.Combine(DataRoot, "Projects");
        try { Directory.CreateDirectory(Root); } catch { }
    }

    public string Folder(Guid id) => Path.Combine(Root, id.ToString().ToUpperInvariant());

    void Enqueue(Action job)
    {
        lock (gate) chain = chain.ContinueWith(_ => { try { job(); } catch { } }, TaskScheduler.Default);
    }

    /// Waits for pending writes (used when the app quits).
    public void Flush() { Task t; lock (gate) t = chain; t.Wait(TimeSpan.FromSeconds(5)); }

    /// All saved projects, oldest first.
    public List<ProjectRecord> LoadAll()
    {
        var list = new List<ProjectRecord>();
        try
        {
            foreach (var dir in Directory.EnumerateDirectories(Root))
            {
                try
                {
                    var file = Path.Combine(dir, "project.json");
                    if (File.Exists(file) && ProjectRecord.FromJson(File.ReadAllText(file)) is { } r) list.Add(r);
                }
                catch { }
            }
        }
        catch { }
        // oldest first; photos added together share a time to the second, so they keep their name order
        return list.OrderBy(r => r.Created).ThenBy(r => r.Name, NaturalComparer.Instance).ToList();
    }

    public void Save(ProjectRecord record)
    {
        record.Modified = DateTime.UtcNow;
        string json = record.ToJson();
        string dir = Folder(record.Id);
        Enqueue(() =>
        {
            Directory.CreateDirectory(dir);
            string file = Path.Combine(dir, "project.json"), tmp = file + ".part";
            File.WriteAllText(tmp, json);
            File.Move(tmp, file, overwrite: true);
        });
    }

    /// Forgets a project: its folder, with Clean Page's copy of the photo, is removed. The user's own photo files
    /// are never touched.
    public void Delete(Guid id)
    {
        string dir = Folder(id);
        Enqueue(() => { if (Directory.Exists(dir)) Directory.Delete(dir, true); });
    }

    /// Copies a photo file into the project's folder (call off the UI thread). Returns the file name used, or null.
    /// The source file is not changed.
    public string? CopyOriginal(string source, Guid id)
    {
        try
        {
            string dir = Folder(id);
            Directory.CreateDirectory(dir);
            string ext = Path.GetExtension(source).ToLowerInvariant();
            string name = "original" + (ext.Length > 1 ? ext : ".jpg");
            string target = Path.Combine(dir, name), tmp = target + ".part";
            File.Copy(source, tmp, overwrite: true);
            File.Move(tmp, target, overwrite: true);
            return name;
        }
        catch { return null; }
    }

    /// How much room all projects take on disk (their photo copies, mostly). Call off the UI thread.
    public long UsedBytes()
    {
        long total = 0;
        try
        {
            foreach (var f in Directory.EnumerateFiles(Root, "*", SearchOption.AllDirectories))
                try { total += new FileInfo(f).Length; } catch { }
        }
        catch { }
        return total;
    }
}

/// The app-wide choices (Save options, folder), kept in <data folder>/Clean Page/preferences.json.
public sealed class Preferences
{
    public bool AlsoInstagram = true;
    public bool AlsoPNG;
    public bool AlsoOriginal;
    public bool OriginalPrefix = true;      // the saved original is named "[ORIGINAL] name", otherwise "name original"
    public string? SaveFolder;              // null = Pictures/Clean Page; the last folder chosen is kept
    public bool PrintEnabled;
    public bool PrintPDF;
    public string? SkippedVersion;          // "don't remind me" for this update
    public string ArtistName = "", ArtistLink = "", ArtistEmail = "";   // the artist profile, written into shared pictures
    public bool ArtistAsked;                // asked once, at the first share, to set it up
    public DateTime? ArtistConfirmed;       // last saved or confirmed; asked again once a year (Dec 20)
    public string FeedbackContact = "";     // the email typed in Send Feedback last time, filled in again (Dec 21)

    static string FilePath => Path.Combine(ProjectStore.DataRoot, "preferences.json");

    public static Preferences Load()
    {
        var p = new Preferences();
        try
        {
            if (File.Exists(FilePath) && JsonNode.Parse(File.ReadAllText(FilePath)) is JsonObject o)
            {
                p.AlsoInstagram = o["alsoInstagram"]?.GetValue<bool>() ?? p.AlsoInstagram;
                p.AlsoPNG = o["alsoPNG"]?.GetValue<bool>() ?? p.AlsoPNG;
                p.AlsoOriginal = o["alsoOriginal"]?.GetValue<bool>() ?? p.AlsoOriginal;
                p.OriginalPrefix = o["originalPrefix"]?.GetValue<bool>() ?? p.OriginalPrefix;
                p.SaveFolder = o["saveFolder"]?.GetValue<string>();
                p.PrintEnabled = o["printEnabled"]?.GetValue<bool>() ?? p.PrintEnabled;
                p.PrintPDF = o["printPDF"]?.GetValue<bool>() ?? p.PrintPDF;
                p.SkippedVersion = o["skippedVersion"]?.GetValue<string>();
                p.ArtistName = o["artistName"]?.GetValue<string>() ?? "";
                p.ArtistLink = o["artistLink"]?.GetValue<string>() ?? "";
                p.ArtistEmail = o["artistEmail"]?.GetValue<string>() ?? "";
                p.ArtistAsked = o["artistAsked"]?.GetValue<bool>() ?? false;
                p.FeedbackContact = o["feedbackContact"]?.GetValue<string>() ?? "";
                if (o["artistConfirmed"]?.GetValue<string>() is { } when &&
                    DateTime.TryParse(when, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var d)) p.ArtistConfirmed = d;
            }
        }
        catch { }
        return p;
    }

    public void Save()
    {
        var o = new JsonObject
        {
            ["alsoInstagram"] = AlsoInstagram, ["alsoPNG"] = AlsoPNG, ["alsoOriginal"] = AlsoOriginal, ["originalPrefix"] = OriginalPrefix,
            ["printEnabled"] = PrintEnabled, ["printPDF"] = PrintPDF,
        };
        if (SaveFolder != null) o["saveFolder"] = SaveFolder;
        if (SkippedVersion != null) o["skippedVersion"] = SkippedVersion;
        if (ArtistName.Length > 0) o["artistName"] = ArtistName;
        if (ArtistLink.Length > 0) o["artistLink"] = ArtistLink;
        if (ArtistEmail.Length > 0) o["artistEmail"] = ArtistEmail;
        if (ArtistAsked) o["artistAsked"] = true;
        if (FeedbackContact.Length > 0) o["feedbackContact"] = FeedbackContact;
        if (ArtistConfirmed is { } c) o["artistConfirmed"] = c.ToUniversalTime().ToString("o", CultureInfo.InvariantCulture);
        try
        {
            Directory.CreateDirectory(ProjectStore.DataRoot);
            File.WriteAllText(FilePath, o.ToJsonString(new JsonSerializerOptions { WriteIndented = true }));
        }
        catch { }
    }
}

/// Who made a piece and how to reach them, as written into a shared picture (Dec 19). Same rules as the Apple
/// apps' `Signature` (Shared/Artist.swift).
public sealed record Signature(string Artist, string Copyright, string Link, string Email)
{
    /// "© 2026 Name. All rights reserved."
    public static string CopyrightLine(string name, int year) => $"© {year} {name}. All rights reserved.";

    /// The signature for a page shared now: its own artist if it names one, otherwise the profile's; null with no name.
    public static Signature? Make(Preferences p, PageDetails? details, DateTime? when = null)
    {
        string other = (details?.Artist ?? "").Trim();
        string name = other.Length > 0 ? other : p.ArtistName.Trim();
        if (name.Length == 0) return null;
        int year = (when ?? DateTime.Now).Year;
        return new Signature(name, CopyrightLine(name, year), other.Length > 0 ? "" : p.ArtistLink.Trim(), other.Length > 0 ? "" : p.ArtistEmail.Trim());
    }

    /// What the share windows list, label and value.
    public List<(string Label, string Value)> Lines()
    {
        var l = new List<(string, string)> { ("Artist", Artist), ("Copyright", Copyright) };
        if (Link.Length > 0) l.Add(("Website", Link));
        if (Email.Length > 0) l.Add(("Email", Email));
        return l;
    }
}
