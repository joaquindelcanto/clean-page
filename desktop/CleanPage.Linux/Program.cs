using System.Diagnostics;
using System.Reflection;

namespace CleanPage.Linux;

public static class Program
{
    public const string AppId = "app.cleanpage.CleanPage";

    public static string Version =>
        typeof(Program).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion.Split('+')[0] ?? "1.0";

    public static int Main(string[] args)
    {
        if (args.Length > 0 && args[0] == "--version") { Console.WriteLine("Clean Page " + Version); return 0; }
        if (args.Length > 1 && args[0] == "--process") return Process(args[1], args.Skip(2).ToArray());
        return App.Run(args);
    }

    /// Cleans photos without opening a window, with the default settings and every extra file:
    ///   clean-page --process <output folder> <photos...>
    /// Used to check the engine on build machines and to compare results with the Mac.
    static int Process(string outDir, string[] files)
    {
        GdkPixbuf.Module.Initialize();
        var codec = new LinuxCodec();
        int failed = 0;
        foreach (var f in files)
        {
            var sw = Stopwatch.StartNew();
            using var s = PageSession.Open(codec, f, null, 0);
            if (s == null) { Console.Error.WriteLine("could not open " + f); failed++; continue; }
            double open = sw.Elapsed.TotalSeconds;
            var written = Engine.Export(codec, s, new PhotoSettings(), f, Names.BaseName(f), outDir, true, true, new PrintSpec(8, 10, true), true);
            if (written == null) { Console.Error.WriteLine("could not save " + f); failed++; continue; }
            var q = s.Quad;
            Console.WriteLine($"{Names.BaseName(f)}: page {s.Page.Width}x{s.Page.Height}, quad [{string.Join(",", q.Select(v => v.ToString("0")))}], " +
                              $"open {open:0.00}s, save {sw.Elapsed.TotalSeconds - open:0.00}s, {written.Count} files");
        }
        return failed == 0 ? 0 : 1;
    }
}
