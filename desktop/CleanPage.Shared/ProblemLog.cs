namespace CleanPage;

/// A short private list of recent problems ("Couldn't open a photo"), kept on this computer only (Dec 21, 2026). It
/// goes nowhere by itself: Send Feedback shows it and includes it only if the person leaves "Include recent problems"
/// on. Entries never hold file names, page names or anything typed: only what went wrong and the kind of error.
/// The newest 100 are kept. Same rules as the Apple apps' ProblemLog (Shared/ProblemLog.swift).
public static class ProblemLog
{
    static readonly object Gate = new();
    const int Keep = 100;

    public static string FilePath => Path.Combine(ProjectStore.DataRoot, "Problems.log");

    /// Notes a problem. `what` is a fixed description written in the code, never user content.
    public static void Note(string what, Exception? error = null)
    {
        string line = DateTime.UtcNow.ToString("yyyy-MM-dd HH:mm", System.Globalization.CultureInfo.InvariantCulture) + " UTC  " + what;
        if (error != null) line += " (" + error.GetType().Name + ")";
        lock (Gate)
        {
            try
            {
                var lines = Read();
                lines.Add(line);
                if (lines.Count > Keep) lines.RemoveRange(0, lines.Count - Keep);
                Directory.CreateDirectory(ProjectStore.DataRoot);
                File.WriteAllText(FilePath, string.Join("\n", lines) + "\n");
            }
            catch { }
        }
    }

    /// The list, oldest first.
    public static List<string> Entries { get { lock (Gate) return Read(); } }

    public static void Clear() { lock (Gate) { try { File.Delete(FilePath); } catch { } } }

    static List<string> Read()
    {
        try { return File.ReadAllLines(FilePath).Where(l => l.Length > 0).ToList(); }
        catch { return new List<string>(); }
    }
}
