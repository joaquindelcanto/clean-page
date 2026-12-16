using System.Net.Http;
using System.Text.Json.Nodes;

namespace CleanPage;

public sealed record UpdateInfo(string Version, string Notes, string DownloadPage);

/// Finds out whether a newer version has been published. Each release on GitHub carries a small latest.json
/// (written by .github/workflows/release.yml). Windows and Linux copies only tell the user and open the download
/// page; they don't install anything by themselves.
public static class Updates
{
    public const string Feed = "https://github.com/joaquindelcanto/clean-page/releases/latest/download/latest.json";
    public const string ReleasesPage = "https://github.com/joaquindelcanto/clean-page/releases/latest";

    public static async Task<UpdateInfo?> Check(string currentVersion, string platform)
    {
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
            http.DefaultRequestHeaders.UserAgent.ParseAdd("CleanPage/" + currentVersion);
            var json = await http.GetStringAsync(Feed);
            if (JsonNode.Parse(json) is not JsonObject o) return null;
            var version = o["version"]?.GetValue<string>();
            if (version == null || !IsNewer(version, currentVersion)) return null;
            var notes = o["notes"]?.GetValue<string>() ?? "";
            var page = o["downloads"]?[platform]?.GetValue<string>() ?? o["page"]?.GetValue<string>() ?? ReleasesPage;
            if (!page.StartsWith("https://github.com/joaquindelcanto/clean-page/", StringComparison.Ordinal)) page = ReleasesPage;
            return new UpdateInfo(version, notes, page);
        }
        catch
        {
            return null;          // offline, or GitHub unreachable: say nothing
        }
    }

    /// "1.10" is newer than "1.9"; "1.2" is newer than "1.1.1".
    public static bool IsNewer(string candidate, string current)
    {
        int[] Parse(string v) => v.Trim().TrimStart('v', 'V').Split('.', '-', '+')
            .Select(p => int.TryParse(p, out var n) ? n : 0).ToArray();
        var a = Parse(candidate); var b = Parse(current);
        for (int i = 0; i < Math.Max(a.Length, b.Length); i++)
        {
            int x = i < a.Length ? a[i] : 0, y = i < b.Length ? b[i] : 0;
            if (x != y) return x > y;
        }
        return false;
    }
}
