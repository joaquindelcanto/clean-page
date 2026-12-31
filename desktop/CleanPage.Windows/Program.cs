using System.Diagnostics;
using System.Reflection;
using System.Windows;

namespace CleanPage.Windows;

public static class Program
{
    public static string Version =>
        typeof(Program).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion.Split('+')[0] ?? "1.0";

    [STAThread]
    public static int Main(string[] args)
    {
        if (args.Length > 1 && args[0] == "--process") return Process(args[1], args.Skip(2).ToArray());
        var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
        app.ThemeMode = ThemeMode.System;           // the Windows 11 (Fluent) look, light or dark as Windows is set
        var window = new MainWindow();
        app.MainWindow = window;
        window.Show();
        int demo = Array.IndexOf(args, "--demo");
        if (demo >= 0 && demo + 1 < args.Length) window.Demo(args[demo + 1]);     // screenshots on GitHub only
        var files = args.Where((a, i) => !a.StartsWith("--") && !(demo >= 0 && i == demo + 1)).ToList();
        if (files.Count > 0) window.OpenPaths(files);      // photos, or book files (.cleanbook) opened with Clean Page
        return app.Run();
    }

    /// Cleans photos without opening a window, with the default settings and every extra file:
    ///   "Clean Page.exe" --process <output folder> <photos...>
    /// Used to check the engine on GitHub's Windows machines.
    static int Process(string outDir, string[] files)
    {
        var codec = new WindowsCodec();
        int failed = 0;
        foreach (var f in files)
        {
            var sw = Stopwatch.StartNew();
            using var s = PageSession.Open(codec, f, null, 0);
            if (s == null) { Console.Error.WriteLine("could not open " + f); failed++; continue; }
            double open = sw.Elapsed.TotalSeconds;
            var written = Engine.Export(codec, s, new PhotoSettings(), f, Names.BaseName(f), outDir, true, true, new PrintSpec(8, 10, true), true);
            if (written == null) { Console.Error.WriteLine("could not save " + f); failed++; continue; }
            Console.WriteLine($"{Names.BaseName(f)}: page {s.Page.Width}x{s.Page.Height}, open {open:0.00}s, save {sw.Elapsed.TotalSeconds - open:0.00}s, {written.Count} files");
        }
        return failed == 0 ? 0 : 1;
    }
}
