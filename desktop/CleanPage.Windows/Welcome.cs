using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using static CleanPage.Windows.Ui;

namespace CleanPage.Windows;

/// The guide shown when the photo list is empty, and from the menu's How to Use Clean Page.
/// Same content as macOS/Sources/Welcome.swift.
public sealed class Welcome
{
    public FrameworkElement Root { get; }

    static ImageSource? Resource(string name)
    {
        try { return new BitmapImage(new Uri("pack://application:,,,/Resources/" + name)); } catch { return null; }
    }

    public Welcome(MainWindow win, bool inDialog, Action? close = null)
    {
        var icon = new Image { Source = Resource("clean-page.png"), Width = 56, Height = 56, Margin = new Thickness(0, 0, 12, 0) };
        var title = new TextBlock { Text = "Clean Page", FontSize = 32, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center };
        var header = HStack(0, icon, title);
        header.HorizontalAlignment = HorizontalAlignment.Center;
        var purpose = Text("Turns phone photos of your drawings into clean, bright images, ready to share or print.", 18, true);
        purpose.TextAlignment = TextAlignment.Center;
        purpose.Margin = new Thickness(0, 8, 0, 0);

        var arrow = new TextBlock { Text = Glyph.Forward, FontFamily = IconFont, FontSize = 22, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(18, 0, 18, 28) };
        arrow.SetResourceReference(TextBlock.ForegroundProperty, "AccentTextFillColorPrimaryBrush");
        var beforeAfter = HStack(0, Picture("welcome-before.jpg", "Your photo"), arrow, Picture("welcome-after.jpg", "After Clean Page"));
        beforeAfter.HorizontalAlignment = HorizontalAlignment.Center;

        var steps = new UniformGrid3(
            Step(1, "Add photos", "Drop photos or a whole folder here, or click Choose Photos."),
            Step(2, "Check each one", "The page is straightened, whitened and framed for you. Fine-tune anything on the right."),
            Step(3, "Share / Export", "Share / Export sends the clean copies to Pictures › Clean Page or another folder. Your own photo files are never changed."));

        var choose = Btn("Choose Photos…", () => { close?.Invoke(); win.ChoosePhotos(); }, accent: true);
        choose.Padding = new Thickness(20, 8, 20, 9);
        var actions = HStack(12, choose);
        if (inDialog)
        {
            var done = Btn("Done", () => close?.Invoke());
            done.Padding = new Thickness(20, 8, 20, 9);
            done.IsCancel = true;
            actions.Children.Add(done);
            done.Margin = new Thickness(12, 0, 0, 0);
        }
        actions.HorizontalAlignment = HorizontalAlignment.Center;
        var actionBlock = VStack(8, actions);
        if (!inDialog)
        {
            var hint = Text("or drop them anywhere in this window", 14, true);
            hint.HorizontalAlignment = HorizontalAlignment.Center;
            actionBlock.Children.Add(hint);
            hint.Margin = new Thickness(0, 8, 0, 0);
        }

        var tipsGrid = new Grid();
        tipsGrid.ColumnDefinitions.Add(new ColumnDefinition());
        tipsGrid.ColumnDefinitions.Add(new ColumnDefinition());
        tipsGrid.RowDefinitions.Add(new RowDefinition());
        tipsGrid.RowDefinitions.Add(new RowDefinition());
        void Tip(string glyph, string text, int row, int col)
        {
            var i = new TextBlock { Text = glyph, FontFamily = IconFont, FontSize = 16, Margin = new Thickness(0, 2, 10, 0) };
            i.SetResourceReference(TextBlock.ForegroundProperty, "AccentTextFillColorPrimaryBrush");
            var t = HStack(0, i, Text(text));
            ((TextBlock)t.Children[1]).MaxWidth = 250;
            t.Margin = new Thickness(0, 4, 16, 4);
            Grid.SetRow(t, row); Grid.SetColumn(t, col);
            tipsGrid.Children.Add(t);
        }
        Tip(Glyph.Sun, "Shoot in soft, even daylight, without flash.", 0, 0);
        Tip(Glyph.Camera, "Hold the phone straight above the page.", 0, 1);
        Tip(Glyph.Fit, "Fit the whole page in the frame.", 1, 0);
        Tip(Glyph.Page, "Lay the page flat on a darker surface.", 1, 1);
        var tipsCard = new Border
        {
            Background = CardBackground, BorderBrush = CardStroke, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8),
            Padding = new Thickness(16), Child = VStack(10, Heading("For the best results"), tipsGrid),
        };

        var lockIcon = new TextBlock { Text = Glyph.Lock, FontFamily = IconFont, FontSize = 12, Foreground = Secondary, Margin = new Thickness(0, 2, 6, 0) };
        var offline = HStack(0, lockIcon, Text("Works offline. Your photos never leave this computer.", 12, true));
        offline.HorizontalAlignment = HorizontalAlignment.Center;

        var content = VStack(26, VStack(0, header, purpose), beforeAfter, steps, actionBlock, tipsCard, offline);
        content.MaxWidth = 680;
        content.Margin = new Thickness(32, 28, 32, 28);
        content.VerticalAlignment = VerticalAlignment.Center;
        Root = new ScrollViewer { Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    }

    static FrameworkElement Picture(string file, string caption)
    {
        var img = new Image { Source = Resource(file), Height = 210, Stretch = Stretch.Uniform };
        var frame = new Border
        {
            CornerRadius = new CornerRadius(8), ClipToBounds = true, Child = img,
            Effect = new DropShadowEffect { BlurRadius = 12, ShadowDepth = 3, Opacity = 0.18, Direction = 270 },
        };
        var label = Text(caption, 14, true);
        label.HorizontalAlignment = HorizontalAlignment.Center;
        var p = VStack(8, frame, label);
        return p;
    }

    static FrameworkElement Step(int number, string title, string text)
    {
        var n = new Border
        {
            Width = 24, Height = 24, CornerRadius = new CornerRadius(12),
            Child = new TextBlock { Text = number.ToString(), Foreground = Brushes.White, FontWeight = FontWeights.Bold, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
        };
        n.SetResourceReference(Border.BackgroundProperty, "AccentFillColorDefaultBrush");
        var head = HStack(8, n, Heading(title));
        ((FrameworkElement)head.Children[1]).VerticalAlignment = VerticalAlignment.Center;
        return VStack(6, head, Text(text, 14, true));
    }

    /// Three equal columns.
    sealed class UniformGrid3 : Grid
    {
        public UniformGrid3(params FrameworkElement[] children)
        {
            for (int i = 0; i < children.Length; i++)
            {
                ColumnDefinitions.Add(new ColumnDefinition());
                children[i].Margin = new Thickness(i == 0 ? 0 : 11, 0, i == children.Length - 1 ? 0 : 11, 0);
                SetColumn(children[i], i);
                Children.Add(children[i]);
            }
        }
    }
}
