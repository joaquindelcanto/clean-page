using System.Globalization;

namespace CleanPage;

/// Per-photo adjustments (same fields and defaults as PhotoSettings in Shared/Engine.swift on the Mac).
public sealed record PhotoSettings
{
    public bool KeepPage { get; init; }                 // keep the page as photographed instead of centring the artwork
    public double Margin { get; init; } = 0.20;         // fraction of the artwork's size
    public double Whitening { get; init; } = 0.5;       // 0...1
    // New pages start a little punchier: where the owner set the sliders (idea report 3f660324, Dec 30, 2026).
    // Reset goes back to these. Saved pages keep the values stored with them.
    public double Contrast { get; init; } = 1.3;
    public double Vividness { get; init; } = 1.22;
    /// What contrast and vividness were before these defaults: used for a project file that doesn't say.
    public const double OlderNeutral = 1.0;
    // Per-side margin in "Center artwork" mode. null = decide automatically (no margin where the artwork runs off the page).
    public bool? MarginL { get; init; }
    public bool? MarginR { get; init; }
    public bool? MarginT { get; init; }
    public bool? MarginB { get; init; }
    // Print size in inches for this piece.
    public double PrintWidth { get; init; } = 8.0;
    public double PrintHeight { get; init; } = 10.0;
    public bool PrintMatchOrientation { get; init; } = true;

    public PrintSpec PrintSpec => new(PrintWidth, PrintHeight, PrintMatchOrientation);

    public CPTone Tone
    {
        get
        {
            float k0 = (float)(0.975 - 0.12 * Whitening);
            return new CPTone { Knee0 = k0, Knee1 = k0 + 0.06f, Contrast = (float)Contrast, Saturation = (float)Vividness };
        }
    }

    /// The margin choice shown for a side: the user's, or the app's own if the user hasn't changed it.
    public bool MarginOn(int side, bool[] auto) => side switch
    {
        0 => MarginL ?? auto[0],
        1 => MarginR ?? auto[1],
        2 => MarginT ?? auto[2],
        _ => MarginB ?? auto[3],
    };

    public PhotoSettings WithMargin(int side, bool on) => side switch
    {
        0 => this with { MarginL = on },
        1 => this with { MarginR = on },
        2 => this with { MarginT = on },
        _ => this with { MarginB = on },
    };
}

/// A print size in inches, as the user typed it.
public readonly record struct PrintSpec(double Width, double Height, bool MatchOrientation)
{
    public const double MaxDPI = 600;    // more is never needed for a print; keeps files a sensible size

    public bool IsValid => double.IsFinite(Width) && double.IsFinite(Height) && Width >= 0.5 && Height >= 0.5 && Width <= 100 && Height <= 100;

    /// The size used for artwork framed as `region`: turned if needed so its orientation matches.
    public (double W, double H) Oriented(CPRect region)
    {
        if (!MatchOrientation || region.W == region.H) return (Width, Height);
        bool artLandscape = region.W > region.H, sizeLandscape = Width > Height;
        return artLandscape == sizeLandscape || Width == Height ? (Width, Height) : (Height, Width);
    }

    /// "8 x 10 in", "8.5 x 11 in" (an ASCII x so it can be used in file names).
    public static string Label(double w, double h, string times = "x") => Inches(w) + " " + times + " " + Inches(h) + " in";

    public static string Inches(double v)
    {
        if (Math.Abs(v - Math.Round(v)) < 0.005) return ((int)Math.Round(v)).ToString(CultureInfo.InvariantCulture);
        var s = v.ToString("0.##", CultureInfo.InvariantCulture);
        return s;
    }

    public static readonly (double W, double H)[] Presets = { (4, 6), (5, 7), (8, 10), (8.5, 11), (11, 14), (12, 16), (16, 20), (18, 24) };
}

/// What a print of one photo will be: its size in inches and its resolution.
public readonly record struct PrintInfo(double Width, double Height, double NativeDPI)
{
    public int SavedDPI => Math.Max(1, (int)Math.Min(NativeDPI, PrintSpec.MaxDPI));

    public string Quality => NativeDPI switch
    {
        >= 300 => "great for printing",
        >= 200 => "good for printing",
        >= 150 => "fine for casual prints",
        _ => "low; the print may look soft",
    };
}

public enum OutputKind { Main, Instagram, Print }

public enum ViewMode { Cleaned, Instagram, Print, Transparent, Original }

public static class ViewModes
{
    public static readonly ViewMode[] All = { ViewMode.Cleaned, ViewMode.Instagram, ViewMode.Print, ViewMode.Transparent, ViewMode.Original };

    public static string Title(this ViewMode m) => m switch
    {
        ViewMode.Cleaned => "Cleaned",
        ViewMode.Instagram => "Instagram 3:4",
        ViewMode.Print => "Print",
        ViewMode.Transparent => "Transparent",
        _ => "Original",
    };
}
