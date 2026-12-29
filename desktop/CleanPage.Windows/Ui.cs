using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;

namespace CleanPage.Windows;

/// Small helpers for building the screens in code, using the Fluent theme's own brushes and styles.
static class Ui
{
    public static Brush Res(string key, Brush fallback) =>
        Application.Current?.TryFindResource(key) as Brush ?? fallback;

    public static Brush Secondary => Res("TextFillColorSecondaryBrush", Brushes.Gray);
    public static Brush CardBackground => Res("CardBackgroundFillColorDefaultBrush", new SolidColorBrush(Color.FromArgb(180, 255, 255, 255)));
    public static Brush CardStroke => Res("CardStrokeColorDefaultBrush", new SolidColorBrush(Color.FromArgb(30, 0, 0, 0)));
    public static Brush Divider => Res("DividerStrokeColorDefaultBrush", new SolidColorBrush(Color.FromArgb(30, 0, 0, 0)));
    public static Brush Success => Res("SystemFillColorSuccessBrush", Brushes.SeaGreen);
    public static Brush Caution => Res("SystemFillColorCautionBrush", Brushes.DarkOrange);
    public static Brush AttentionBackground => Res("SystemFillColorAttentionBackgroundBrush", new SolidColorBrush(Color.FromArgb(40, 0, 103, 192)));

    public static TextBlock Text(string s, double size = 14, bool secondary = false, FontWeight? weight = null)
    {
        var t = new TextBlock { Text = s, FontSize = size, TextWrapping = TextWrapping.Wrap };
        if (secondary) t.Foreground = Secondary;
        if (weight is { } w) t.FontWeight = w;
        return t;
    }

    public static TextBlock Heading(string s) => Text(s, 14, false, FontWeights.SemiBold);

    public static Button Btn(string label, Action onClick, bool accent = false, string? tooltip = null)
    {
        var b = new Button { Content = label, Padding = new Thickness(12, 5, 12, 6) };
        if (accent && Application.Current?.TryFindResource("AccentButtonStyle") is Style s) b.Style = s;
        if (tooltip != null) b.ToolTip = tooltip;
        b.Click += (_, _) => onClick();
        return b;
    }

    /// A button showing a Segoe Fluent Icons symbol (Windows 11's icon font; Windows 10 has the similar MDL2 font).
    public static Button IconBtn(string glyph, string tooltip, Action onClick)
    {
        var b = new Button
        {
            Content = new TextBlock { Text = glyph, FontFamily = IconFont, FontSize = 16 },
            ToolTip = tooltip,
            Padding = new Thickness(8, 6, 8, 6),
        };
        b.Click += (_, _) => onClick();
        return b;
    }

    public static readonly FontFamily IconFont = new("Segoe Fluent Icons, Segoe MDL2 Assets");

    public static class Glyph
    {
        public const string Add = "", Rotate = "", More = "", ZoomIn = "", ZoomOut = "",
            Remove = "", Sun = "", Camera = "", Fit = "", Page = "", Lock = "", Forward = "", Share = "\uE72D", Hide = "\uED1A";
    }

    public static Slider Slider(double min, double max, Action<double> changed)
    {
        var s = new Slider { Minimum = min, Maximum = max, Width = 170, VerticalAlignment = VerticalAlignment.Center, IsMoveToPointEnabled = true };
        s.ValueChanged += (_, e) => changed(e.NewValue);
        return s;
    }

    /// A rounded card that groups related settings, as in Windows 11's Settings app.
    public static Border Card(params UIElement[] rows)
    {
        var panel = new StackPanel();
        for (int i = 0; i < rows.Length; i++)
        {
            if (i > 0) panel.Children.Add(new Border { Height = 1, Background = Divider, Margin = new Thickness(-12, 0, -12, 0) });
            panel.Children.Add(rows[i]);
        }
        return new Border
        {
            Background = CardBackground, BorderBrush = CardStroke, BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(8), Padding = new Thickness(12, 2, 12, 2), Child = panel,
        };
    }

    /// One row in a card: a title on the left, a control on the right.
    public static Grid Row(string title, UIElement? control, string? subtitle = null)
    {
        var g = new Grid { MinHeight = 44 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var texts = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 8, 12, 8) };
        texts.Children.Add(Text(title));
        if (subtitle != null) texts.Children.Add(Text(subtitle, 12, true));
        g.Children.Add(texts);
        if (control is FrameworkElement fe)
        {
            fe.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(fe, 1);
            g.Children.Add(fe);
        }
        return g;
    }

    public static StackPanel HStack(double spacing, params UIElement[] children)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var c in children)
        {
            if (p.Children.Count > 0 && c is FrameworkElement fe) fe.Margin = new Thickness(spacing, fe.Margin.Top, fe.Margin.Right, fe.Margin.Bottom);
            p.Children.Add(c);
        }
        return p;
    }

    public static StackPanel VStack(double spacing, params UIElement[] children)
    {
        var p = new StackPanel();
        foreach (var c in children)
        {
            if (p.Children.Count > 0 && c is FrameworkElement fe) fe.Margin = new Thickness(fe.Margin.Left, spacing, fe.Margin.Right, fe.Margin.Bottom);
            p.Children.Add(c);
        }
        return p;
    }

    /// Two buttons that work like one switch with two positions (like the Mac's segmented control).
    public static (StackPanel Panel, ToggleButton A, ToggleButton B) Segmented(string a, string b)
    {
        var ta = new ToggleButton { Content = a, Padding = new Thickness(12, 5, 12, 6), MinWidth = 120 };
        var tb = new ToggleButton { Content = b, Padding = new Thickness(12, 5, 12, 6), MinWidth = 120, Margin = new Thickness(4, 0, 0, 0) };
        var p = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
        p.Children.Add(ta);
        p.Children.Add(tb);
        return (p, ta, tb);
    }

    public static void Open(string target)
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(target) { UseShellExecute = true }); } catch { }
    }
}
