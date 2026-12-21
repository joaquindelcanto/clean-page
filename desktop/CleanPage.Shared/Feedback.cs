using System.Net.Http;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace CleanPage;

/// Send Feedback (Dec 21, 2026): bug reports, ideas and questions go to the owner's own feedback server (server/ in
/// this repository, on Cloudflare). A report is saved on the computer first ("Outbox"), then sent; one that can't be
/// sent yet waits and goes the next time the app starts or sends one. Same rules as the Apple apps (Shared/Feedback.swift).
public sealed class FeedbackReport
{
    public Guid Id { get; } = Guid.NewGuid();
    public string Kind = "idea";            // bug, idea, question, other
    public string Message = "";
    public string Contact = "";             // an email address, only if they'd like a reply
    public string Platform = "", Version = "", Os = "", Device = "", Details = "";
    public string Log = "";                 // recent problems, only if they leave that on
    public string? Picture;                 // a small JPEG of a page, base64, only if they choose one

    public static readonly (string Kind, string Title)[] Kinds =
        { ("bug", "Problem"), ("idea", "Idea"), ("question", "Question"), ("other", "Other") };

    public string ToJson()
    {
        var o = new JsonObject
        {
            ["id"] = Id.ToString(), ["kind"] = Kind, ["message"] = Message, ["contact"] = Contact,
            ["platform"] = Platform, ["version"] = Version, ["os"] = Os, ["device"] = Device,
            ["details"] = Details, ["log"] = Log,
        };
        if (Picture != null) o["picture"] = Picture;
        return o.ToJsonString();
    }
}

public static class Feedback
{
    /// The feedback server's address. Filled in once the owner's Cloudflare account is set up; until then, reports
    /// wait on the computer.
    public static readonly string? Endpoint = "https://clean-page-feedback.joaquin-delcanto.workers.dev";

    public static string Outbox => Path.Combine(ProjectStore.DataRoot, "Outbox");

    /// Shown on the form, so the person knows what goes with their message.
    public static (string Platform, string Version, string Os, string Device) About(string version)
    {
        string platform = OperatingSystem.IsWindows() ? "Windows" : "Ubuntu";
        string os = RuntimeInformation.OSDescription.Trim();
        string device = RuntimeInformation.OSArchitecture.ToString().ToLowerInvariant() + " computer";
        return (platform, version, os, device);
    }

    public static bool LooksLikeEmail(string s)
    {
        s = s.Trim();
        return s.Length == 0 || (s.Contains('@') && s.Contains('.') && !s.Contains(' '));
    }

    /// Saves a report to be sent. False if it couldn't be saved.
    public static bool Save(FeedbackReport r)
    {
        try
        {
            Directory.CreateDirectory(Outbox);
            File.WriteAllText(Path.Combine(Outbox, r.Id + ".json"), r.ToJson());
            return true;
        }
        catch (Exception e)
        {
            ProblemLog.Note("Couldn't save a feedback report", e);
            return false;
        }
    }

    public static int Waiting
    {
        get { try { return Directory.Exists(Outbox) ? Directory.GetFiles(Outbox, "*.json").Length : 0; } catch { return 0; } }
    }

    static readonly SemaphoreSlim Gate = new(1, 1);

    /// Sends every waiting report; returns how many are still waiting.
    public static async Task<int> SendWaitingAsync()
    {
        if (!await Gate.WaitAsync(0)) return Waiting;
        try
        {
            if (Endpoint == null || !Directory.Exists(Outbox)) return Waiting;
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
            foreach (var file in Directory.GetFiles(Outbox, "*.json"))
            {
                int status;
                try
                {
                    using var body = new StringContent(await File.ReadAllTextAsync(file), Encoding.UTF8, "application/json");
                    using var response = await http.PostAsync(Endpoint.TrimEnd('/') + "/v1/reports", body);
                    status = (int)response.StatusCode;
                }
                catch { break; }                                    // offline: try again later
                if (status >= 200 && status < 300) { TryDelete(file); }
                else if (status >= 400 && status < 500 && status != 408 && status != 429)
                {
                    ProblemLog.Note("The feedback server turned down a report (" + status + ")");
                    TryDelete(file);                                 // it would never be accepted
                }
                else break;                                         // busy: try again later
            }
            return Waiting;
        }
        finally { Gate.Release(); }
    }

    static void TryDelete(string file) { try { File.Delete(file); } catch { } }

    /// A page's photo as a JPEG for a problem report: as large as fits the server's limit (1.85 MB), so the problem
    /// can be recreated from it with the page's settings.
    public static byte[]? PagePhoto(IImageCodec codec, string path)
    {
        foreach (var (side, quality) in new[] { (4000, 85), (3200, 82), (2600, 80), (2000, 78), (1400, 72), (900, 60) })
        {
            var image = codec.Thumbnail(path, side);
            if (image == null) return null;
            var jpeg = codec.EncodeJpeg(image, quality);
            if (jpeg.Length <= 1_850_000) return jpeg;
        }
        return null;
    }

    /// A page's corners, rotation and adjustments, and its photo's size, as text: with the photo, enough to recreate
    /// exactly what the person sees. No name, description or notes.
    public static string PageSettings(PhotoItem page)
    {
        var all = JsonNode.Parse(page.Record.ToJson())!.AsObject();
        var o = new JsonObject { ["rotation"] = page.Rotation, ["settings"] = all["settings"]?.DeepClone() };
        if (all["quad"] is { } q) o["corners"] = q.DeepClone();
        long bytes = 0;
        try { bytes = new FileInfo(page.Path).Length; } catch { }
        o["photo"] = Path.GetExtension(page.Path).TrimStart('.').ToUpperInvariant() + ", " + bytes / 1024 + " KB";
        return "Page settings:\n" + o.ToJsonString(new JsonSerializerOptions { WriteIndented = true });
    }
}
