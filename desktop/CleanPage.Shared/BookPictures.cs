using System.Collections.Concurrent;
using System.Text;

namespace CleanPage;

/// The pictures a book's leaves show on Windows and Ubuntu (Dec 30, 2026; port of BookPictures in
/// macOS/Sources/MacBooks.swift): each page cleaned, or its print version, at a size for the screen. Made in the
/// background and kept beside the page as `book-<kind>-<hash>.jpg` (so they are quick the next time; the hash covers
/// the page's settings, rotation and corners, so an edited page gets a new picture) and, for the last few, in memory.
/// A finished picture from someone else's book is shown as it came.
public sealed class BookPictures
{
    readonly IImageCodec codec;
    readonly Action<Action> post;
    readonly Dictionary<string, PixelBuffer> memory = new();
    readonly List<string> order = new();
    readonly HashSet<string> pending = new();
    readonly BlockingCollection<Action> queue = new();

    /// Called on the UI thread whenever a picture is ready.
    public event Action? Arrived;

    public BookPictures(IImageCodec codec, Action<Action> post)
    {
        this.codec = codec;
        this.post = post;
        var t = new Thread(() => { foreach (var job in queue.GetConsumingEnumerable()) { try { job(); } catch (Exception e) { Console.Error.WriteLine(e); } } })
        { IsBackground = true, Name = "Clean Page book pictures" };
        t.Start();
    }

    /// The picture if it's ready; otherwise starts making it and returns null (Arrived follows).
    public PixelBuffer? Picture(PhotoItem item, bool print)
    {
        bool usePrint = print && item.Settings.PrintSpec.IsValid && !item.IsReceived;
        string key = Key(item, usePrint);
        if (memory.TryGetValue(key, out var image)) return image;
        if (item.Missing || !pending.Add(key)) return null;
        string folder = System.IO.Path.GetDirectoryName(item.Path) ?? "";
        string file = System.IO.Path.Combine(folder, "book-" + key[(key.IndexOf('|') + 1)..] + ".jpg");
        string path = item.Path;
        var quad = item.Quad;
        int rotation = item.Rotation;
        var settings = item.Settings;
        bool received = item.IsReceived;
        queue.Add(() =>
        {
            PixelBuffer? made = null;
            try
            {
                if (File.Exists(file)) made = codec.Thumbnail(file, 2400);
                if (made == null && received) made = codec.Thumbnail(path, 2400);       // as it came
                else if (made == null)
                {
                    using var s = PageSession.Open(codec, path, quad, rotation);
                    if (s != null)
                    {
                        made = usePrint ? Engine.Render(s, settings, false, OutputKind.Print, settings.PrintSpec)
                                        : Engine.Render(s, settings, false, OutputKind.Main);
                        if (made != null)
                            try { File.WriteAllBytes(file, codec.EncodeJpeg(made, 85)); } catch (Exception e) { Console.Error.WriteLine(e); }
                    }
                }
            }
            catch (Exception e) { Console.Error.WriteLine(e); }
            post(() =>
            {
                pending.Remove(key);
                if (made != null) Keep(made, key);
                Arrived?.Invoke();
            });
        });
        return null;
    }

    /// Forgets a page's pictures in memory (its photo changed).
    public void Forget(Guid id)
    {
        string prefix = Json.Id(id);
        foreach (var k in memory.Keys.Where(k => k.StartsWith(prefix, StringComparison.Ordinal)).ToList()) memory.Remove(k);
        order.RemoveAll(k => k.StartsWith(prefix, StringComparison.Ordinal));
    }

    void Keep(PixelBuffer image, string key)
    {
        memory[key] = image;
        order.Remove(key);
        order.Add(key);
        while (order.Count > 24) { memory.Remove(order[0]); order.RemoveAt(0); }
    }

    /// "<page id>|cleaned-<hash>" or "<page id>|print-<hash>".
    public static string Key(PhotoItem item, bool print)
    {
        string text = item.Settings + "|" + item.Rotation + "|" + (item.Quad == null ? "auto" : string.Join(",", item.Quad.Select(v => v.ToString("R", System.Globalization.CultureInfo.InvariantCulture))));
        ulong h = 1469598103934665603;
        foreach (byte b in Encoding.UTF8.GetBytes(text)) h = (h ^ b) * 1099511628211;
        return Json.Id(item.Id) + "|" + (print ? "print" : "cleaned") + "-" + ToBase36(h);
    }

    static string ToBase36(ulong v)
    {
        const string digits = "0123456789abcdefghijklmnopqrstuvwxyz";
        if (v == 0) return "0";
        var sb = new StringBuilder();
        while (v > 0) { sb.Insert(0, digits[(int)(v % 36)]); v /= 36; }
        return sb.ToString();
    }
}
