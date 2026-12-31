using System.Globalization;
using System.IO;
using System.Runtime.CompilerServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using static CleanPage.Windows.Ui;

namespace CleanPage.Windows;

// Books on Windows (Dec 31, 2026, while the owner was away): the same books as on the Mac, iPhone, iPad and Ubuntu,
// with the Mac's screens (macOS/Sources/MacBooks.swift) in the Windows 11 look. The rules are shared with Ubuntu
// (CleanPage.Shared/BookLibrary.cs); the Ubuntu screens are CleanPage.Linux/Books.cs. In the list: Books (+ New Book),
// Shared With You, then the pages. A book opens in the main area: one page at a time in a narrow window, two side by
// side (an open book) in a wide one; the arrow keys, the arrows or a click on either side turn the pages, and the
// strip below jumps to any page.

/// An element that draws itself with `draw` (covers, leaves, thumbnails).
sealed class ArtView : FrameworkElement
{
    readonly Action<DrawingContext, double, double> draw;

    public ArtView(Action<DrawingContext, double, double> draw)
    {
        this.draw = draw;
        RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.HighQuality);   // large pictures drawn small stay smooth
    }

    public ArtView(double width, double height, Action<DrawingContext, double, double> draw) : this(draw)
    {
        Width = width;
        Height = height;
    }

    protected override void OnRender(DrawingContext dc)
    {
        double w = ActualWidth, h = ActualHeight;
        if (w <= 0 || h <= 0) return;
        BookArt.PixelsPerDip = VisualTreeHelper.GetDpi(this).PixelsPerDip;
        dc.DrawRectangle(Brushes.Transparent, null, new Rect(0, 0, w, h));   // so clicks anywhere on it count
        draw(dc, w, h);
    }
}

/// Drawing books with WPF: covers, leaves, pictures. Same proportions as the Ubuntu and Mac versions.
static class BookArt
{
    public static readonly Color Backdrop = Color.FromRgb(0x1c, 0x19, 0x16);
    public static readonly Color Paper = Color.FromRgb(255, 253, 248);
    public static readonly Color Accent = Color.FromRgb(0xe8, 0xc2, 0x7a);
    public static double PixelsPerDip = 1;
    /// The data kind used when a page is dragged onto a book or into Arrange.
    public const string PageFormat = "CleanPage.Page";

    static readonly ConditionalWeakTable<PixelBuffer, BitmapSource> images = new();

    public static BitmapSource Image(PixelBuffer p)
    {
        if (images.TryGetValue(p, out var cached)) return cached;
        var b = WindowsCodec.ToImage(p);
        images.AddOrUpdate(p, b);
        return b;
    }

    public static SolidColorBrush Brush(Color c, double alpha = 1)
    {
        var b = new SolidColorBrush(Color.FromArgb((byte)Math.Round(Math.Clamp(alpha, 0, 1) * 255), c.R, c.G, c.B));
        b.Freeze();
        return b;
    }

    public static Color Rgb((double R, double G, double B) c) =>
        Color.FromRgb((byte)Math.Round(c.R * 255), (byte)Math.Round(c.G * 255), (byte)Math.Round(c.B * 255));

    /// Width ÷ height of a book's leaves, kept sensible.
    public static double Aspect(BookRecord b) => Math.Min(1.2, Math.Max(0.55, b.LeafAspect));

    /// A picture fitted (centred) into a box, turned `turns` quarter turns clockwise. Returns where it went.
    public static Rect Fit(DrawingContext dc, PixelBuffer image, int turns, double x, double y, double w, double h, double alpha = 1)
    {
        turns = ((turns % 4) + 4) % 4;
        double iw = turns % 2 == 0 ? image.Width : image.Height, ih = turns % 2 == 0 ? image.Height : image.Width;
        if (iw <= 0 || ih <= 0 || w <= 0 || h <= 0) return new Rect(x, y, 0, 0);
        double scale = Math.Min(w / iw, h / ih);
        double dw = iw * scale, dh = ih * scale, dx = x + (w - dw) / 2, dy = y + (h - dh) / 2;
        double ow = image.Width * scale, oh = image.Height * scale;
        dc.PushTransform(new TranslateTransform(dx + dw / 2, dy + dh / 2));
        dc.PushTransform(new RotateTransform(turns * 90));
        if (alpha < 1) dc.PushOpacity(alpha);
        dc.DrawImage(Image(image), new Rect(-ow / 2, -oh / 2, ow, oh));
        if (alpha < 1) dc.Pop();
        dc.Pop();
        dc.Pop();
        return new Rect(dx, dy, dw, dh);
    }

    /// A soft shadow under a leaf or picture, like a book lying on a dark table.
    public static void Shadow(DrawingContext dc, double x, double y, double w, double h, double size)
    {
        var shade = Brush(Colors.Black, 0.06);
        for (int i = 6; i >= 1; i--)
        {
            double s = size * i / 6;
            dc.DrawRoundedRectangle(shade, null, new Rect(x - s / 2, y - s / 2 + size * 0.4, w + s, h + s), s, s);
        }
    }

    /// Text in a serif face, centred in a width, at most `lines` lines. Returns its height.
    static double Lettering(DrawingContext dc, string text, double x, double y, double width, double size, bool italic, int lines, Color color, double alpha)
    {
        if (width < 4 || text.Length == 0) return 0;
        var face = new Typeface(new FontFamily("Georgia, Cambria, Times New Roman"), italic ? FontStyles.Italic : FontStyles.Normal, FontWeights.Normal, FontStretches.Normal);
        var ft = new FormattedText(text, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, face, size, Brush(color, alpha), PixelsPerDip)
        {
            MaxTextWidth = width, MaxLineCount = lines, TextAlignment = TextAlignment.Center, Trimming = TextTrimming.CharacterEllipsis,
        };
        dc.DrawText(ft, new Point(x, y));
        return ft.Height;
    }

    /// A book's cover: its cloth, a window with the cover page, and the title and subtitle (as much as fits).
    public static void Cover(DrawingContext dc, double x, double y, double w, double h, BookRecord book, PhotoItem? cover)
    {
        if (w <= 0 || h <= 0) return;
        dc.PushClip(new RectangleGeometry(new Rect(x, y, w, h), w * 0.03, w * 0.03));
        dc.DrawRectangle(Brush(Rgb(book.Cloth.Rgb())), null, new Rect(x, y, w, h));
        dc.DrawRectangle(Brush(Colors.Black, 0.22), null, new Rect(x, y, w * 0.06, h));
        dc.DrawRectangle(Brush(Colors.White, 0.10), null, new Rect(x + w * 0.06, y, Math.Max(1, w * 0.012), h));
        double left = x + w * 0.11, right = x + w - w * 0.06, inner = right - left;
        double top = y + h * 0.09;
        // the window with the cover page, framed in paper
        double ww = w * 0.56, wh = h * 0.5;
        double used;
        var thumb = cover?.Thumbnail;
        if (thumb != null)
        {
            double border = Math.Max(1, ww * 0.04);
            int turns = cover!.IsReceived ? 0 : cover.Rotation;
            double iw = turns % 2 == 0 ? thumb.Width : thumb.Height, ih = turns % 2 == 0 ? thumb.Height : thumb.Width;
            double scale = Math.Min((ww - 2 * border) / iw, (wh - 2 * border) / ih);
            double pw = iw * scale + 2 * border, ph = ih * scale + 2 * border;
            double px = left + (inner - pw) / 2;
            if (w > 60) Shadow(dc, px, top, pw, ph, Math.Max(1, ww * 0.03));
            dc.DrawRectangle(Brush(Paper), null, new Rect(px, top, pw, ph));
            Fit(dc, thumb, turns, px + border, top + border, pw - 2 * border, ph - 2 * border);
            used = ph;
        }
        else
        {
            double pw = ww * 0.8, ph = wh * 0.8;
            dc.DrawRectangle(Brush(Paper, 0.9), null, new Rect(left + (inner - pw) / 2, top, pw, ph));
            used = ph;
        }
        if (w >= 40)
        {
            double ty = top + used + w * 0.05;
            var ink = Rgb(book.Cloth.Lettering());
            ty += Lettering(dc, book.Title.Length == 0 ? "Untitled" : book.Title, left, ty, inner, Math.Max(6, w * 0.1), false, 2, ink, 1);
            if (book.Subtitle.Length > 0)
                Lettering(dc, book.Subtitle, left, ty + w * 0.02, inner, Math.Max(5, w * 0.066), true, 2, ink, 0.85);
        }
        dc.Pop();
    }

    /// One page on its leaf, as the book's layout says: its picture, or the thumbnail (faded) while that is made.
    public static void Leaf(DrawingContext dc, double x, double y, double w, double h, BookRecord book, PhotoItem? item, AppModel model)
    {
        dc.DrawRectangle(Brush(Paper), null, new Rect(x, y, w, h));
        if (item == null) return;
        double margin = book.Layout == BookLayout.BookPage ? w * book.MarginFraction : w * 0.04;
        var picture = model.BookPictures.Picture(item, book.Layout == BookLayout.Print);
        if (picture != null) Fit(dc, picture, 0, x + margin, y + margin, w - 2 * margin, h - 2 * margin);
        else if (item.Thumbnail is { } t) Fit(dc, t, item.IsReceived ? 0 : item.Rotation, x + margin, y + margin, w - 2 * margin, h - 2 * margin, 0.6);
    }

    /// A small page picture (the strip, Arrange): paper with the thumbnail.
    public static void Thumb(DrawingContext dc, double w, double h, PhotoItem item, double inset = 0)
    {
        dc.PushClip(new RectangleGeometry(new Rect(0, 0, w, h), 3, 3));
        dc.DrawRectangle(Brush(Paper), null, new Rect(0, 0, w, h));
        if (item.Thumbnail is { } t) Fit(dc, t, item.IsReceived ? 0 : item.Rotation, inset, inset, w - 2 * inset, h - 2 * inset);
        dc.Pop();
    }

    /// A round button (the page-turning arrows).
    public static Button RoundButton(string glyph, string tooltip, Action run)
    {
        var border = new FrameworkElementFactory(typeof(Border));
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(20));
        border.SetBinding(Border.BackgroundProperty, new Binding("Background") { RelativeSource = RelativeSource.TemplatedParent });
        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Center);
        content.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
        border.AppendChild(content);
        var normal = Brush(Colors.White, 0.09);
        var hover = Brush(Colors.White, 0.18);
        var b = new Button
        {
            Template = new ControlTemplate(typeof(Button)) { VisualTree = border },
            Content = new TextBlock { Text = glyph, FontFamily = IconFont, FontSize = 16, Foreground = Brush(Color.FromRgb(0xf2, 0xed, 0xe3)) },
            Width = 40, Height = 40, Background = normal, ToolTip = tooltip, Cursor = Cursors.Hand, Focusable = false,
        };
        b.MouseEnter += (_, _) => b.Background = hover;
        b.MouseLeave += (_, _) => b.Background = normal;
        b.IsEnabledChanged += (_, _) => b.Opacity = b.IsEnabled ? 1 : 0.25;
        b.Click += (_, _) => run();
        return b;
    }

    /// Lets a page be dragged (onto a book in the list, or within Arrange).
    public static void Draggable(FrameworkElement e, Guid id)
    {
        Point? start = null;
        e.PreviewMouseLeftButtonDown += (_, a) => start = a.GetPosition(e);
        e.PreviewMouseLeftButtonUp += (_, _) => start = null;
        e.MouseMove += (_, a) =>
        {
            if (start is not Point s || a.LeftButton != MouseButtonState.Pressed) return;
            var p = a.GetPosition(e);
            if (Math.Abs(p.X - s.X) < SystemParameters.MinimumHorizontalDragDistance
                && Math.Abs(p.Y - s.Y) < SystemParameters.MinimumVerticalDragDistance) return;
            start = null;
            DragDrop.DoDragDrop(e, new DataObject(PageFormat, id.ToString()), DragDropEffects.Copy | DragDropEffects.Move);
        };
    }

    static Guid? DraggedPage(DragEventArgs a) =>
        a.Data.GetDataPresent(PageFormat) && Guid.TryParse(a.Data.GetData(PageFormat) as string, out var id) ? id : null;

    /// Accepts pages dropped on an element. `highlight` shows where it would go; `drop` returns whether it was used.
    public static void DropTarget(FrameworkElement e, Func<Guid, bool> drop, Action<bool>? highlight = null)
    {
        e.AllowDrop = true;
        e.DragEnter += (_, a) =>
        {
            if (DraggedPage(a) == null) return;
            highlight?.Invoke(true);
            a.Effects = DragDropEffects.Copy;
            a.Handled = true;
        };
        e.DragOver += (_, a) =>
        {
            if (DraggedPage(a) == null) return;
            a.Effects = DragDropEffects.Copy;
            a.Handled = true;
        };
        e.DragLeave += (_, _) => highlight?.Invoke(false);
        e.Drop += (_, a) =>
        {
            highlight?.Invoke(false);
            if (DraggedPage(a) is Guid id && drop(id)) a.Handled = true;
        };
    }

    public static string TitleOf(BookRecord b) => b.Title.Length == 0 ? "Untitled" : b.Title;
}

/// An open book in the main area. Leaf 0 is the cover; leaf k is page k-1.
sealed class BookView
{
    public FrameworkElement Root { get; }
    readonly MainWindow window;
    readonly AppModel model;
    readonly TextBlock title = Text("", 20, false, FontWeights.SemiBold);
    readonly TextBlock subtitle = Text("", 12, true);
    readonly ArtView leaves;
    readonly TextBlock caption = new()
    {
        FontFamily = new FontFamily("Georgia, Cambria, Times New Roman"), FontSize = 15, TextWrapping = TextWrapping.Wrap,
        TextTrimming = TextTrimming.CharacterEllipsis, TextAlignment = TextAlignment.Center, MaxHeight = 44, Height = 44,
        Margin = new Thickness(40, 4, 40, 4), Foreground = BookArt.Brush(Color.FromRgb(0xb5, 0xad, 0xa1)),
    };
    readonly StackPanel stripPanel = new() { Orientation = Orientation.Horizontal, Margin = new Thickness(20, 10, 20, 10) };
    readonly ScrollViewer strip;
    readonly Button back, forward;
    readonly StackPanel ownButtons, sharedButtons;
    readonly List<Border> stripItems = new();
    Guid? shownBook;
    int leaf;
    bool spread;

    public BookView(MainWindow window)
    {
        this.window = window;
        model = window.Model;

        // the top bar: title, and for your own books Cover & Pages, Arrange, Send; for someone else's Make a Copy, Remove
        title.TextWrapping = TextWrapping.NoWrap;
        title.TextTrimming = TextTrimming.CharacterEllipsis;
        subtitle.TextWrapping = TextWrapping.NoWrap;
        subtitle.TextTrimming = TextTrimming.CharacterEllipsis;
        var titles = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        titles.Children.Add(title);
        titles.Children.Add(subtitle);
        var sendContent = HStack(6, new TextBlock { Text = Glyph.Share, FontFamily = IconFont, FontSize = 16, VerticalAlignment = VerticalAlignment.Center },
                                    new TextBlock { Text = "Send…", VerticalAlignment = VerticalAlignment.Center });
        var send = new Button { Content = sendContent, Padding = new Thickness(10, 5, 12, 6), ToolTip = "Send this book to your other devices or to someone else" };
        send.Click += (_, _) => { if (shownBook is Guid id) window.AskSend(id); };
        ownButtons = HStack(4,
            Btn("Cover & Pages…", () => { if (shownBook is Guid id) window.ShowBookSettings(id); }),
            Btn("Arrange…", () => { if (shownBook is Guid id) window.ShowArrange(id); }),
            send);
        sharedButtons = HStack(4,
            Btn("Make a Copy", () => { if (shownBook is Guid id && model.CopyBook(id) is Guid copy) model.OpenBook = copy; }),
            Btn("Remove…", () => { if (shownBook is Guid id) window.AskDeleteBook(id); }));
        var more = IconBtn(Glyph.More, "More", () => { });
        more.ContextMenu = window.MainMenu();
        more.Click += (_, _) => { more.ContextMenu.PlacementTarget = more; more.ContextMenu.Placement = PlacementMode.Bottom; more.ContextMenu.IsOpen = true; };
        var right = HStack(4, ownButtons, sharedButtons, more);
        right.VerticalAlignment = VerticalAlignment.Center;
        var toolbar = new DockPanel { Margin = new Thickness(16, 8, 12, 8), MinHeight = 40 };
        DockPanel.SetDock(right, Dock.Right);
        toolbar.Children.Add(right);
        toolbar.Children.Add(titles);

        // the leaves, with the arrows over them
        leaves = new ArtView(Draw) { Cursor = Cursors.Hand };
        leaves.MouseLeftButtonUp += (_, a) =>
        {
            double w = leaves.ActualWidth;
            if (w > 0) Turn(a.GetPosition(leaves).X < w / 2 ? -1 : 1);
        };
        back = BookArt.RoundButton("\uE76B", "Previous page (←)", () => Turn(-1));
        forward = BookArt.RoundButton("\uE76C", "Next page (→)", () => Turn(1));
        back.HorizontalAlignment = HorizontalAlignment.Left;
        forward.HorizontalAlignment = HorizontalAlignment.Right;
        back.Margin = forward.Margin = new Thickness(14);
        back.VerticalAlignment = forward.VerticalAlignment = VerticalAlignment.Center;
        var stage = new Grid();
        stage.Children.Add(leaves);
        stage.Children.Add(back);
        stage.Children.Add(forward);

        strip = new ScrollViewer
        {
            Content = stripPanel, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Background = BookArt.Brush(Colors.Black, 0.25), Height = 96,
        };
        // the mouse wheel scrolls the strip sideways
        strip.PreviewMouseWheel += (_, e) => { strip.ScrollToHorizontalOffset(strip.HorizontalOffset - e.Delta); e.Handled = true; };

        var body = new DockPanel { Background = BookArt.Brush(BookArt.Backdrop), LastChildFill = true };
        DockPanel.SetDock(strip, Dock.Bottom);
        DockPanel.SetDock(caption, Dock.Bottom);
        body.Children.Add(strip);
        body.Children.Add(caption);
        body.Children.Add(stage);

        var root = new DockPanel();
        DockPanel.SetDock(toolbar, Dock.Top);
        root.Children.Add(toolbar);
        root.Children.Add(body);
        Root = root;
    }

    BookRecord? Book => model.Book(model.OpenBook);
    List<PhotoItem> Pages => Book is { } b ? model.ShownPages(b) : new();

    /// After the model changed: the title, buttons, strip and leaves again.
    public void Update(Change c)
    {
        if (Book is not { } book) return;
        if (shownBook != book.Id) { shownBook = book.Id; leaf = 0; c |= Change.Books; }
        var pages = Pages;
        leaf = Math.Min(leaf, pages.Count);
        if ((c & (Change.Books | Change.OpenBook | Change.Hidden | Change.Items)) != 0)
        {
            title.Text = BookArt.TitleOf(book);
            subtitle.Text = book.From is { } from ? "Shared by " + (from.Name.Length == 0 ? "someone" : from.Name) + " · view only" : book.Subtitle;
            subtitle.Visibility = subtitle.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
            ownButtons.Visibility = book.IsShared ? Visibility.Collapsed : Visibility.Visible;
            sharedButtons.Visibility = book.IsShared ? Visibility.Visible : Visibility.Collapsed;
            BuildStrip(book, pages);
        }
        else if ((c & Change.Rows) != 0) foreach (var b in stripItems) (b.Child as UIElement)?.InvalidateVisual();
        Refresh();
    }

    void Refresh()
    {
        if (Book is not { } book) return;
        var pages = Pages;
        back.IsEnabled = leaf > 0;
        forward.IsEnabled = leaf < pages.Count;
        string text;
        if (pages.Count == 0) text = book.IsShared ? "No pages" : "Add pages from a page's right-click menu, drag them onto this book in the list, or click Arrange.";
        else if (leaf == 0) text = (pages.Count == 1 ? "1 page" : pages.Count + " pages") + " · press → to open";
        else
        {
            var item = pages[Math.Min(leaf, pages.Count) - 1];
            string details = item.Details.Caption();
            text = item.Name + (details.Length == 0 ? "" : " — " + details.Replace("\n\n", " · "));
        }
        caption.Text = text;
        var accent = BookArt.Brush(BookArt.Accent);
        for (int i = 0; i < stripItems.Count; i++)
        {
            bool current = spread && leaf > 0 ? (i == SpreadStart(leaf) || i == SpreadStart(leaf) + 1) : i == leaf;
            stripItems[i].Background = current ? accent : Brushes.Transparent;
        }
        if (leaf < stripItems.Count) stripItems[leaf].BringIntoView();
        leaves.InvalidateVisual();
    }

    void BuildStrip(BookRecord book, List<PhotoItem> pages)
    {
        stripPanel.Children.Clear();
        stripItems.Clear();
        var id = book.Id;
        AddStrip(new ArtView(46, 60, (dc, w, h) =>
        {
            if (model.Book(id) is { } b) BookArt.Cover(dc, 0, 0, w, h, b, b.CoverId is { } c ? model.ShownItem(c) : null);
        }), "Cover", 0);
        for (int i = 0; i < pages.Count; i++)
        {
            var item = pages[i];
            AddStrip(new ArtView(46, 60, (dc, w, h) => BookArt.Thumb(dc, w, h, item)), item.Name, i + 1);
        }
    }

    void AddStrip(ArtView art, string tooltip, int target)
    {
        var b = new Border
        {
            Child = art, Padding = new Thickness(2), CornerRadius = new CornerRadius(5), Margin = new Thickness(0, 0, 8, 0),
            ToolTip = tooltip, Cursor = Cursors.Hand, Background = Brushes.Transparent,
        };
        b.MouseLeftButtonUp += (_, _) => Go(target);
        stripItems.Add(b);
        stripPanel.Children.Add(b);
    }

    /// In a spread the cover sits alone on the right; then pages pair up: (1,2), (3,4), …
    static int SpreadStart(int l) => l == 0 ? 0 : l % 2 == 1 ? l : l - 1;

    void Go(int l)
    {
        leaf = Math.Max(0, Math.Min(Pages.Count, l));
        Refresh();
    }

    public void Turn(int direction)
    {
        int count = Pages.Count;
        int step = spread && leaf > 0 ? 2 : 1;
        int next = leaf + direction * step;
        if (spread)
        {
            if (direction > 0 && leaf == 0) next = 1;
            next = SpreadStart(Math.Max(0, next));
        }
        next = Math.Max(0, Math.Min(count, next));
        if (next == leaf) return;
        Go(next);
    }

    void Draw(DrawingContext dc, double w, double h)
    {
        if (Book is not { } book) return;
        var pages = Pages;
        bool wasSpread = spread;
        spread = w > h * 1.25 && pages.Count > 0;
        if (spread != wasSpread) leaves.Dispatcher.BeginInvoke(Refresh, DispatcherPriority.Background);
        double aspect = BookArt.Aspect(book);
        PhotoItem? Page(int l) => l >= 1 && l - 1 < pages.Count ? pages[l - 1] : null;
        void LeafAt(int l, double x, double y, double lw, double lh)
        {
            if (l == 0) BookArt.Cover(dc, x, y, lw, lh, book, book.CoverId is { } c ? model.ShownItem(c) : null);
            else BookArt.Leaf(dc, x, y, lw, lh, book, Page(l), model);
        }
        if (spread)
        {
            int start = SpreadStart(leaf);
            double lh = Math.Min(h - 30, (w - 140) / 2.0 / aspect), lw = lh * aspect;
            if (lh <= 0) return;
            double x = (w - 2 * lw - 2) / 2, y = (h - lh) / 2;
            if (start == 0)
            {
                BookArt.Shadow(dc, x + lw + 2, y, lw, lh, 14);
                LeafAt(0, x + lw + 2, y, lw, lh);
                return;
            }
            BookArt.Shadow(dc, x, y, 2 * lw + 2, lh, 14);
            LeafAt(start, x, y, lw, lh);
            if (start + 1 <= pages.Count) LeafAt(start + 1, x + lw + 2, y, lw, lh);
            else dc.DrawRectangle(BookArt.Brush(BookArt.Paper, 0.96), null, new Rect(x + lw + 2, y, lw, lh));
            dc.DrawRectangle(BookArt.Brush(Colors.Black, 0.35), null, new Rect(x + lw, y, 2, lh));
        }
        else
        {
            double lh = Math.Min(h - 30, (w - 140) / aspect), lw = lh * aspect;
            if (lh <= 0) return;
            double x = (w - lw) / 2, y = (h - lh) / 2;
            BookArt.Shadow(dc, x, y, lw, lh, 14);
            LeafAt(leaf, x, y, lw, lh);
        }
    }
}

/// Tells a book row in the list apart from a page row.
sealed record BookTag(Guid Id);

public sealed partial class MainWindow
{
    BookView bookView = null!;
    readonly List<UIElement> pageParts = new();          // the preview and inspector, hidden while a book is open
    readonly Dictionary<Guid, ListBoxItem> bookRows = new();
    readonly List<ArtView> bookCovers = new();
    BookAlert? shownBookAlert;
    readonly TextBlock busyText = Text("", 14);
    Border busyCard = null!;
    Border toast = null!;
    readonly TextBlock toastText = Text("", 14);
    readonly Button toastButton = Btn("Show", () => { });
    Action? toastAction;
    readonly DispatcherTimer toastTimer = new() { Interval = TimeSpan.FromSeconds(5) };
    readonly List<Action> bookWatchers = new();          // open Arrange and Cover & Pages windows

    /// The open book, placed over the preview and inspector columns.
    void BuildBookArea(Grid work, int column, int span, params UIElement[] parts)
    {
        bookView = new BookView(this);
        Grid.SetColumn(bookView.Root, column);
        Grid.SetColumnSpan(bookView.Root, span);
        bookView.Root.Visibility = Visibility.Collapsed;
        work.Children.Add(bookView.Root);
        pageParts.AddRange(parts);
    }

    /// The window's content with "Making the book file…" and short notices over it.
    UIElement WithOverlays(UIElement content)
    {
        var bar = new ProgressBar { IsIndeterminate = true, Width = 180 };
        var card = VStack(12, bar, busyText);
        busyCard = new Border
        {
            Child = card, Padding = new Thickness(24), CornerRadius = new CornerRadius(12),
            Background = Res("SolidBackgroundFillColorBaseBrush", Brushes.White), BorderBrush = CardStroke, BorderThickness = new Thickness(1),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Visibility = Visibility.Collapsed,
            Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 18, ShadowDepth = 2, Opacity = 0.3 },
        };
        toastText.VerticalAlignment = VerticalAlignment.Center;
        toastText.MaxWidth = 460;
        toastButton.Click += (_, _) => { toast.Visibility = Visibility.Collapsed; toastAction?.Invoke(); };
        toast = new Border
        {
            Child = HStack(12, toastText, toastButton), Padding = new Thickness(16, 8, 10, 8), CornerRadius = new CornerRadius(8),
            Background = Res("SolidBackgroundFillColorBaseBrush", Brushes.White), BorderBrush = CardStroke, BorderThickness = new Thickness(1),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(0, 0, 0, 24),
            Visibility = Visibility.Collapsed,
            Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 14, ShadowDepth = 2, Opacity = 0.25 },
        };
        toastTimer.Tick += (_, _) => { toastTimer.Stop(); toast.Visibility = Visibility.Collapsed; };
        var g = new Grid();
        g.Children.Add(content);
        g.Children.Add(busyCard);
        g.Children.Add(toast);
        return g;
    }

    /// A short notice at the bottom of the window, with an optional button.
    public void ShowToast(string text, string? button = null, Action? run = null)
    {
        toastText.Text = text;
        toastAction = run;
        toastButton.Content = button ?? "";
        toastButton.Visibility = button == null ? Visibility.Collapsed : Visibility.Visible;
        toast.Visibility = Visibility.Visible;
        toastTimer.Stop();
        toastTimer.Start();
    }

    void AddBookMenuItems(ContextMenu m)
    {
        MenuItem Item(string header, Action run, string? gesture = null)
        {
            var i = new MenuItem { Header = header, InputGestureText = gesture ?? "" };
            i.Click += (_, _) => run();
            m.Items.Add(i);
            return i;
        }
        Item("New Book", NewBook, "Ctrl+Shift+N");
        Item("Open Book File…", ChooseBookFile);
        var send = Item("Send Book…", () => { if (Model.OpenBook is Guid id) AskSend(id); });
        m.Opened += (_, _) => send.IsEnabled = Model.Book(Model.OpenBook) is { IsShared: false };
    }

    void OnBooksChanged(Change c)
    {
        if ((c & (Change.OpenBook | Change.Books | Change.Items)) != 0)
        {
            bool open = Model.OpenBook != null;
            bookView.Root.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
            foreach (var p in pageParts) p.Visibility = open ? Visibility.Collapsed : Visibility.Visible;
        }
        if (Model.OpenBook != null && (c & (Change.Books | Change.OpenBook | Change.BookPicture | Change.Rows | Change.Hidden | Change.Items)) != 0)
            bookView.Update(c);
        if ((c & (Change.Books | Change.Rows | Change.Hidden | Change.Items)) != 0) foreach (var w in bookWatchers.ToList()) w();
        if ((c & Change.BookAlert) != 0)
        {
            busyCard.Visibility = Model.BookBusy != null ? Visibility.Visible : Visibility.Collapsed;
            busyText.Text = Model.BookBusy ?? "";
            if (Model.BookAlert is { } alert && !ReferenceEquals(alert, shownBookAlert))
            {
                shownBookAlert = alert;
                Dispatcher.BeginInvoke(() => { if (ReferenceEquals(Model.BookAlert, alert)) ShowBookAlert(alert); });
            }
        }
        if ((c & Change.BookFile) != 0 && Model.ReadyBookFile is { } file)
        {
            Model.ReadyBookFile = null;
            Dispatcher.BeginInvoke(() => ShowReadyFile(file));
        }
        // with books but no pages (only books shared with you), show a book rather than an empty page
        if (Model.Items.Count == 0 && Model.OpenBook == null && Model.Books.Count > 0)
        {
            var first = Model.Books[0].Id;
            Dispatcher.BeginInvoke(() => { if (Model.Items.Count == 0 && Model.OpenBook == null && Model.Book(first) != null) Model.OpenBook = first; });
        }
    }

    /// The left and right arrow keys turn the open book's pages (not while typing).
    bool BookKey(KeyEventArgs e)
    {
        if (Model.OpenBook == null || e.OriginalSource is TextBox || e.OriginalSource is ComboBox) return false;
        if (e.Key == Key.Left) { bookView.Turn(-1); return true; }
        if (e.Key == Key.Right) { bookView.Turn(1); return true; }
        return false;
    }

    // MARK: the list

    /// Books (+ New Book) and Shared With You, above the pages.
    void AddBookRows()
    {
        bookRows.Clear();
        bookCovers.Clear();
        var your = Model.YourBooks;
        var shared = Model.SharedBooks;
        list.Items.Add(HeadingRow(shared.Count == 0 ? "Books" : "Your Books", 4));
        foreach (var b in your) AddBookRow(b);
        list.Items.Add(ActionRow(Glyph.Add, "New Book", null,
            "A book: your pages in an order of their own, to show or send. Drag pages onto a book to add them.", NewBook));
        if (shared.Count > 0)
        {
            list.Items.Add(HeadingRow("Shared With You", 16));
            foreach (var b in shared) AddBookRow(b);
        }
        if (Model.Items.Count > 0) list.Items.Add(HeadingRow("Pages", 16));
    }

    static ListBoxItem HeadingRow(string text, double top) =>
        new() { Content = Text(text, 13, true, FontWeights.SemiBold), Focusable = false, IsHitTestVisible = false, Padding = new Thickness(8, top, 8, 4) };

    void RedrawCovers()
    {
        foreach (var c in bookCovers) c.InvalidateVisual();
    }

    void AddBookRow(BookRecord book)
    {
        var id = book.Id;
        var cover = new ArtView(34, 44, (dc, w, h) =>
        {
            if (Model.Book(id) is { } b) BookArt.Cover(dc, 0, 0, w, h, b, b.CoverId is { } c ? Model.ShownItem(c) : null);
        });
        bookCovers.Add(cover);
        var name = Text(BookArt.TitleOf(book), 14);
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        name.MaxHeight = 40;
        var info = Text(Model.BookCaption(book), 12, true);
        info.TextWrapping = TextWrapping.NoWrap;
        info.TextTrimming = TextTrimming.CharacterEllipsis;
        var texts = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(12, 0, 4, 0) };
        texts.Children.Add(name);
        texts.Children.Add(info);
        var g = new Grid();
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Place(g, cover, 0);
        Place(g, texts, 1);
        cover.Margin = new Thickness(5, 0, 5, 0);

        // right-click menu
        var menu = new ContextMenu();
        void Item(string header, Action run)
        {
            var mi = new MenuItem { Header = header };
            mi.Click += (_, _) => run();
            menu.Items.Add(mi);
        }
        if (book.IsShared)
        {
            Item("Make a Copy", () => { if (Model.CopyBook(id) is Guid copy) Model.OpenBook = copy; });
            Item("Remove Book…", () => AskDeleteBook(id));
        }
        else
        {
            Item("Send to My Other Devices…", () => StartSend(id, false));
            Item("Send to Someone Else…", () => StartSend(id, true));
            Item("Cover & Pages…", () => { Model.OpenBook = id; ShowBookSettings(id); });
            Item("Arrange…", () => { Model.OpenBook = id; ShowArrange(id); });
            Item("Delete Book…", () => AskDeleteBook(id));
        }
        g.ContextMenu = menu;

        var frame = new Border { Child = g, CornerRadius = new CornerRadius(6), BorderThickness = new Thickness(2), BorderBrush = Brushes.Transparent, Padding = new Thickness(0, 2, 0, 2) };
        var li = new ListBoxItem { Tag = new BookTag(id), Content = frame, Padding = new Thickness(6, 2, 6, 2) };
        // pages dragged from the list onto your own book are added to it
        if (!book.IsShared)
            BookArt.DropTarget(li, page =>
            {
                if (!Model.Items.Any(i => i.Id == page)) return false;
                Model.AddPages(new[] { page }, id);
                ShowToast("Added to “" + (Model.Book(id) is { } b ? BookArt.TitleOf(b) : "") + "”");
                return true;
            }, on => frame.BorderBrush = on ? Res("AccentFillColorDefaultBrush", Brushes.DodgerBlue) : Brushes.Transparent);
        bookRows[id] = li;
        list.Items.Add(li);
    }

    /// The page row's "Add to Book" submenu: each of your books, then a new one.
    MenuItem AddToBookMenu(PhotoItem item)
    {
        var sub = new MenuItem { Header = "Add to Book" };
        foreach (var b in Model.YourBooks)
        {
            bool inIt = b.Pages.Contains(item.Id);
            var bookId = b.Id;
            var mi = new MenuItem { Header = BookArt.TitleOf(b), IsChecked = inIt, IsEnabled = !inIt };
            mi.Click += (_, _) =>
            {
                Model.AddPages(new[] { item.Id }, bookId);
                ShowToast("Added to “" + (Model.Book(bookId) is { } bk ? BookArt.TitleOf(bk) : "") + "”");
            };
            sub.Items.Add(mi);
        }
        if (sub.Items.Count > 0) sub.Items.Add(new Separator());
        var nb = new MenuItem { Header = "New Book with This Page" };
        nb.Click += (_, _) => { var id = Model.NewBookAndOpen(new[] { item.Id }); ShowBookSettings(id); };
        sub.Items.Add(nb);
        return sub;
    }

    void NewBook()
    {
        var id = Model.NewBookAndOpen();
        ShowBookSettings(id);
    }

    // MARK: questions

    /// A small question window in the Windows 11 style with any number of buttons. Returns the button's index, or
    /// `cancel` when the window is closed. `accent` (or -1) is the highlighted button.
    public int Choose(string title, string message, string[] buttons, int accent, int cancel)
    {
        var dlg = new Window
        {
            Owner = this, Title = "Clean Page", SizeToContent = SizeToContent.WidthAndHeight, ResizeMode = ResizeMode.NoResize,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, ShowInTaskbar = false, MaxWidth = 560,
        };
        int result = cancel;
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 12, 0, 0) };
        for (int i = 0; i < buttons.Length; i++)
        {
            int index = i;
            var b = Btn(buttons[i], () => { result = index; dlg.Close(); }, accent: i == accent);
            b.MinWidth = 110;
            if (i > 0) b.Margin = new Thickness(8, 0, 0, 0);
            if (i == cancel) b.IsCancel = true;
            if (i == (accent >= 0 ? accent : cancel)) b.IsDefault = true;
            row.Children.Add(b);
        }
        var content = VStack(12, Text(title, 20, false, FontWeights.SemiBold), Text(message, 14), row);
        content.Margin = new Thickness(24);
        dlg.Content = content;
        dlg.ShowDialog();
        return result;
    }

    // MARK: sending and opening book files

    /// Send…: to your other devices or to someone else (as the Mac asks).
    public void AskSend(Guid id)
    {
        if (Model.Book(id) is not { IsShared: false } b) return;
        int r = Choose("Send “" + BookArt.TitleOf(b) + "”", AppModel.SendExplanation,
                       new[] { "To My Other Devices", "To Someone Else", "Cancel" }, 0, 2);
        if (r == 0) StartSend(id, false);
        else if (r == 1) StartSend(id, true);
    }

    /// Send: a book with hidden pages first asks whether to include them.
    void StartSend(Guid id, bool forOthers)
    {
        if (Model.Book(id) is not { IsShared: false }) return;
        if (Model.HiddenSendQuestion(id, forOthers) is not { } q) { Model.SendBook(id, forOthers, true); return; }
        int r = Choose(q.Title, q.Message, new[] { q.Include, q.LeaveOut, "Cancel" }, -1, 2);
        if (r == 0) Model.SendBook(id, forOthers, true);
        else if (r == 1) Model.SendBook(id, forOthers, false);
    }

    /// A book file that's been made: save it somewhere to send it on (email, a USB stick, a shared folder).
    void ShowReadyFile(ReadyBookFile file)
    {
        int r = Choose("“" + Path.GetFileNameWithoutExtension(file.Path) + "” Is Ready",
                       AppModel.ReadyFileText(file.ForOthers) + "\n\nSave it, then send it the way you like: by email, a shared folder or a USB stick.",
                       new[] { "Save to a Folder…", "Done" }, 0, 1);
        if (r == 0) SaveBookFile(file.Path);
    }

    static string StartFolder()
    {
        string docs = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
        return docs.Length > 0 && Directory.Exists(docs) ? docs : Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
    }

    void SaveBookFile(string path)
    {
        var dlg = new Microsoft.Win32.SaveFileDialog
        {
            Title = "Save the book file", FileName = Path.GetFileName(path), InitialDirectory = StartFolder(),
            DefaultExt = "." + BookFile.FileExtension, Filter = $"Clean Page books|*.{BookFile.FileExtension}",
        };
        if (dlg.ShowDialog(this) != true) return;
        try
        {
            string target = dlg.FileName;
            File.Copy(path, target, overwrite: true);
            ShowToast("Saved “" + Path.GetFileName(target) + "”", "Show", () =>
            {
                try { System.Diagnostics.Process.Start("explorer.exe", "/select,\"" + target + "\""); } catch { }
            });
        }
        catch (Exception e)
        {
            ProblemLog.Note("Couldn't save a book file", e);
            ShowToast("The book file couldn't be saved there.");
        }
    }

    void ChooseBookFile()
    {
        var dlg = new Microsoft.Win32.OpenFileDialog
        {
            Title = "Choose a Clean Page book file (.cleanbook)", InitialDirectory = StartFolder(),
            Filter = $"Clean Page books|*.{BookFile.FileExtension}|All files|*.*",
        };
        if (dlg.ShowDialog(this) == true) Model.OpenBookFile(dlg.FileName);
    }

    /// Files opened or dropped: book files open as books, the rest are photos.
    public void OpenPaths(IEnumerable<string> paths)
    {
        var all = paths.ToList();
        foreach (var b in all.Where(AppModel.IsBookFile)) Model.OpenBookFile(b);
        var photos = all.Where(p => !AppModel.IsBookFile(p)).ToList();
        if (photos.Count > 0) Model.Add(photos);
    }

    /// The questions and results of opening a book file.
    void ShowBookAlert(BookAlert alert)
    {
        string title = Model.BookAlertTitle(alert), message = Model.BookAlertMessage(alert);
        switch (alert)
        {
            case BookAlert.IsThisYou q:
            {
                int r = Choose(title, message, new[] { "Yes, It's Mine", "No, Someone Else" }, 0, 1);
                Model.AnswerIsThisYou(q.Import, r == 0);
                break;
            }
            case BookAlert.Conflict c:
            {
                int r = Choose(title, message, new[] { "Replace with This Version", "Keep Both", "Cancel" }, -1, 2);
                if (r == 0) Model.ResolveConflict(c.Import, true);
                else if (r == 1) Model.ResolveConflict(c.Import, false);
                else { try { File.Delete(c.Import.Path); } catch { } Model.BookAlert = null; }
                break;
            }
            case BookAlert.Done d:
            {
                int r = d.Undo != null ? Choose(title, message, new[] { "OK", "Undo" }, 0, 0) : Choose(title, message, new[] { "OK" }, 0, 0);
                if (r == 1 && d.Undo != null) Model.UndoImport(d.Undo);
                else if (ReferenceEquals(Model.BookAlert, alert)) Model.BookAlert = null;
                break;
            }
        }
    }

    public void AskDeleteBook(Guid id)
    {
        if (Model.Book(id) is not { } b) return;
        var q = Model.DeleteBookQuestion(b);
        if (Choose(q.Title, q.Message, new[] { q.Button, "Cancel" }, -1, 1) == 0) Model.DeleteBook(id);
    }

    // MARK: Cover & Pages, Arrange

    /// Keeps an open settings or Arrange window up to date while it's open.
    public void WatchBooks(Window w, Action refresh)
    {
        bookWatchers.Add(refresh);
        w.Closed += (_, _) => bookWatchers.Remove(refresh);
    }

    public void ShowBookSettings(Guid id)
    {
        if (Model.Book(id) is not { IsShared: false }) return;
        new BookSettingsDialog(this, id).ShowDialog();
    }

    public void ShowArrange(Guid id)
    {
        if (Model.Book(id) is not { IsShared: false }) return;
        new ArrangeDialog(this, id).ShowDialog();
    }

    /// For the screenshots on GitHub (desktop.yml): `"Clean Page.exe" --demo book|page|settings|arrange`. Once the
    /// pages have their thumbnails, makes a book of them (only the first time; made-up title) and shows that screen.
    /// Does nothing without the argument.
    public void Demo(string screen)
    {
        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(0.5) };
        int tries = 0;
        timer.Tick += (_, _) =>
        {
            bool ready = Model.Items.Count > 0 && Model.Items.All(i => i.Thumbnail != null);
            if (!ready && ++tries < 40) return;
            timer.Stop();
            if (Model.YourBooks.FirstOrDefault()?.Id is not Guid book)
            {
                book = Model.NewBook(Model.Items.Select(i => i.Id));
                Model.UpdateBook(book, b => { b.Title = "Sketchbook"; b.Subtitle = "Sam Rivera, 2026"; });
            }
            Model.OpenBook = book;
            switch (screen)
            {
                case "page": Dispatcher.BeginInvoke(() => bookView.Turn(1), DispatcherPriority.Background); break;
                case "settings": Dispatcher.BeginInvoke(() => ShowBookSettings(book), DispatcherPriority.Background); break;
                case "arrange": Dispatcher.BeginInvoke(() => ShowArrange(book), DispatcherPriority.Background); break;
            }
        };
        timer.Start();
    }
}

/// Cover & Pages: the book's title, subtitle, cloth, cover page and how its pages are shown.
sealed class BookSettingsDialog : Window
{
    public BookSettingsDialog(MainWindow owner, Guid id)
    {
        var model = owner.Model;
        var book = model.Book(id)!;
        Owner = owner;
        Title = "Cover & Pages";
        SizeToContent = SizeToContent.Height;
        Width = 760;
        ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        ShowInTaskbar = false;

        var coverArt = new ArtView(200, 250, (dc, w, h) =>
        {
            if (model.Book(id) is not { } b) return;
            double aspect = BookArt.Aspect(b);
            double cw = Math.Min(w - 16, (h - 16) * aspect), ch = cw / aspect;
            BookArt.Shadow(dc, (w - cw) / 2, 4, cw, ch, 8);
            BookArt.Cover(dc, (w - cw) / 2, 4, cw, ch, b, b.CoverId is { } c ? model.ShownItem(c) : null);
        }) { VerticalAlignment = VerticalAlignment.Top };

        TextBox Box(string text) => new() { Text = text, Width = 300, Padding = new Thickness(8, 5, 8, 6) };
        var titleBox = Box(book.Title);
        titleBox.TextChanged += (_, _) => { string t = titleBox.Text; model.UpdateBook(id, b => b.Title = t); };
        var subtitleBox = Box(book.Subtitle);
        subtitleBox.TextChanged += (_, _) => { string t = subtitleBox.Text; model.UpdateBook(id, b => b.Subtitle = t); };

        // cloth swatches
        var swatches = new StackPanel { Orientation = Orientation.Horizontal };
        var rings = new Dictionary<BookCloth, Border>();
        foreach (var cloth in BookKinds.Cloths)
        {
            var c = cloth;
            var dot = new System.Windows.Shapes.Ellipse { Width = 22, Height = 22, Fill = BookArt.Brush(BookArt.Rgb(c.Rgb())) };
            var ring = new Border
            {
                Child = dot, CornerRadius = new CornerRadius(15), BorderThickness = new Thickness(2), Padding = new Thickness(2),
                Margin = new Thickness(0, 0, 4, 0), ToolTip = c.Title(), Cursor = Cursors.Hand, Background = Brushes.Transparent,
            };
            ring.MouseLeftButtonUp += (_, _) => model.UpdateBook(id, b => b.Cloth = c);
            rings[c] = ring;
            swatches.Children.Add(ring);
        }

        // the cover page: one of the book's pages
        var coverPick = new ComboBox { Width = 300 };
        List<Guid> coverIds = new();
        bool settingCover = false;
        coverPick.SelectionChanged += (_, _) =>
        {
            if (settingCover) return;
            int i = coverPick.SelectedIndex;
            if (i >= 0 && i < coverIds.Count) { var pick = coverIds[i]; model.UpdateBook(id, b => b.CoverPage = pick); }
        };

        var layouts = new[] { BookLayout.Cleaned, BookLayout.Print, BookLayout.BookPage };
        var layoutPick = new ComboBox { Width = 300, ItemsSource = layouts.Select(l => l.Title()).ToList(), SelectedIndex = Array.IndexOf(layouts, book.Layout) };
        layoutPick.SelectionChanged += (_, _) =>
        {
            if (layoutPick.SelectedIndex < 0) return;
            var l = layouts[layoutPick.SelectedIndex];
            model.UpdateBook(id, b => b.Layout = l);
        };

        var sizePick = new ComboBox { Width = 300, ItemsSource = BookRecord.PageSizes.Select(s => s.Label).ToList() };
        sizePick.SelectedIndex = Math.Max(0, Array.FindIndex(BookRecord.PageSizes, s => s.W == book.PageWidth && s.H == book.PageHeight));
        sizePick.SelectionChanged += (_, _) =>
        {
            if (sizePick.SelectedIndex < 0) return;
            var s = BookRecord.PageSizes[sizePick.SelectedIndex];
            model.UpdateBook(id, b => { b.PageWidth = s.W; b.PageHeight = s.H; });
        };

        // margins from 0 to 2 inches in quarters (plus the book's own, if it's something else)
        var margins = Enumerable.Range(0, 9).Select(i => i * 0.25).ToList();
        if (!margins.Any(m => Math.Abs(m - book.Margin) < 1e-9)) { margins.Add(book.Margin); margins.Sort(); }
        var marginPick = new ComboBox
        {
            Width = 300, ItemsSource = margins.Select(m => m.ToString("0.##", CultureInfo.CurrentCulture) + " in").ToList(),
            SelectedIndex = margins.FindIndex(m => Math.Abs(m - book.Margin) < 1e-9),
        };
        marginPick.SelectionChanged += (_, _) =>
        {
            if (marginPick.SelectedIndex < 0) return;
            double v = margins[marginPick.SelectedIndex];
            model.UpdateBook(id, b => b.Margin = v);
        };

        var sizeRow = Row("Page size", sizePick);
        var marginRow = Row("Margin", marginPick);
        var card = Card(
            Row("Title", titleBox),
            Row("Subtitle", subtitleBox, "Optional"),
            Row("Cloth", swatches),
            Row("Cover page", coverPick),
            Row("Pages", layoutPick, "Each page as cleaned, its print version, or on a book page with margins"),
            sizeRow,
            marginRow);

        void Refresh()
        {
            if (model.Book(id) is not { } b) { Close(); return; }
            var fg = Res("TextFillColorPrimaryBrush", Brushes.Black);
            foreach (var (c, ring) in rings) ring.BorderBrush = c == b.Cloth ? fg : Brushes.Transparent;
            var shown = model.ShownPages(b);
            var ids = shown.Select(p => p.Id).ToList();
            settingCover = true;
            if (!ids.SequenceEqual(coverIds))
            {
                coverIds = ids;
                coverPick.ItemsSource = shown.Select(p => p.Name).ToList();
            }
            coverPick.SelectedIndex = b.CoverId is { } cid ? coverIds.IndexOf(cid) : -1;
            settingCover = false;
            coverPick.IsEnabled = coverIds.Count > 0;
            bool bookPage = b.Layout == BookLayout.BookPage;
            sizeRow.Visibility = marginRow.Visibility = bookPage ? Visibility.Visible : Visibility.Collapsed;
            // the card's dividers sit just before these rows
            if (card.Child is StackPanel rows)
                for (int i = 1; i < rows.Children.Count; i++)
                    if (rows.Children[i] == sizeRow || rows.Children[i] == marginRow) rows.Children[i - 1].Visibility = sizeRow.Visibility;
            coverArt.InvalidateVisual();
        }
        Refresh();
        owner.WatchBooks(this, Refresh);

        var delete = Btn("Delete Book…", () => { Close(); owner.AskDeleteBook(id); });
        var done = Btn("Done", Close, accent: true);
        done.IsDefault = true;
        done.MinWidth = 110;
        var buttons = new DockPanel { Margin = new Thickness(0, 16, 0, 0) };
        DockPanel.SetDock(done, Dock.Right);
        buttons.Children.Add(done);
        delete.HorizontalAlignment = HorizontalAlignment.Left;
        buttons.Children.Add(delete);

        var form = new StackPanel();
        form.Children.Add(card);
        form.Children.Add(buttons);
        var body = new DockPanel { Margin = new Thickness(24) };
        DockPanel.SetDock(coverArt, Dock.Left);
        coverArt.Margin = new Thickness(0, 0, 24, 0);
        body.Children.Add(coverArt);
        body.Children.Add(form);
        Content = body;
        PreviewKeyDown += (_, e) => { if (e.Key == Key.Escape) { Close(); e.Handled = true; } };
        Loaded += (_, _) => { titleBox.Focus(); titleBox.SelectAll(); };
    }
}

/// Arrange: the book's pages to drag into order (or move with their menu), and All Pages to add from.
sealed class ArrangeDialog : Window
{
    public ArrangeDialog(MainWindow owner, Guid id)
    {
        var model = owner.Model;
        var book = model.Book(id)!;
        Owner = owner;
        Title = "Arrange “" + BookArt.TitleOf(book) + "”";
        Width = 960;
        Height = 680;
        MinWidth = 640;
        MinHeight = 420;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        ShowInTaskbar = false;
        var accentBrush = Res("AccentFillColorDefaultBrush", Brushes.DodgerBlue);

        var tiles = new WrapPanel { Margin = new Thickness(16) };
        var empty = Text("Drag pages here from the right, or click their +.", 14, true);
        empty.HorizontalAlignment = HorizontalAlignment.Center;
        empty.Margin = new Thickness(0, 40, 0, 0);
        var left = new StackPanel();
        left.Children.Add(tiles);
        left.Children.Add(empty);
        var leftScroll = new ScrollViewer { Content = left, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Background = Brushes.Transparent };
        // dropping a page on the empty space adds it (or moves it) to the end
        BookArt.DropTarget(leftScroll, page =>
        {
            if (model.Book(id) is not { } b) return false;
            if (b.Pages.Contains(page)) model.MovePage(page, id, b.Pages.Count);
            else model.AddPages(new[] { page }, id);
            return true;
        });

        var all = new StackPanel { Margin = new Thickness(8, 0, 8, 8) };
        var allScroll = new ScrollViewer { Content = all, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        var allHeading = Text("All Pages", 14, false, FontWeights.SemiBold);
        allHeading.Margin = new Thickness(16, 12, 12, 8);
        var right = new DockPanel { Width = 290 };
        DockPanel.SetDock(allHeading, Dock.Top);
        right.Children.Add(allHeading);
        right.Children.Add(allScroll);

        var hint = Text("Drag pages to change their order. Right-click a page to make it the cover, move it or take it out; it stays in All Pages.", 12, true);
        hint.VerticalAlignment = VerticalAlignment.Center;
        var done = Btn("Done", Close, accent: true);
        done.IsDefault = true;
        done.IsCancel = true;
        done.MinWidth = 110;
        var bottom = new DockPanel { Margin = new Thickness(16, 10, 16, 12) };
        DockPanel.SetDock(done, Dock.Right);
        bottom.Children.Add(done);
        bottom.Children.Add(hint);

        // where a page dropped on tile i goes in the book's own list (hidden pages not shown keep their places)
        int BookIndex(BookRecord b, List<PhotoItem> shown, int i) => i < shown.Count ? Math.Max(0, b.Pages.IndexOf(shown[i].Id)) : b.Pages.Count;

        void Rebuild()
        {
            if (model.Book(id) is not { } b) { Close(); return; }
            var shown = model.ShownPages(b);
            tiles.Children.Clear();
            for (int i = 0; i < shown.Count; i++)
            {
                var item = shown[i];
                int index = i;
                bool isCover = b.CoverId == item.Id;
                var picture = new ArtView(100, 128, (dc, w, h) => BookArt.Thumb(dc, w, h, item, 4));
                var number = new Border
                {
                    Child = new TextBlock { Text = (i + 1).ToString(), FontSize = 11, FontWeight = FontWeights.Bold, HorizontalAlignment = HorizontalAlignment.Center },
                    MinWidth = 20, Height = 20, CornerRadius = new CornerRadius(10), Padding = new Thickness(5, 2, 5, 0),
                    Background = Res("SolidBackgroundFillColorBaseBrush", Brushes.White), Opacity = 0.9,
                    HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(4),
                };
                var pic = new Grid();
                pic.Children.Add(picture);
                pic.Children.Add(number);
                var name = Text(isCover ? "Cover" : item.Name, 12, !isCover);
                if (isCover) name.Foreground = accentBrush;
                name.TextWrapping = TextWrapping.NoWrap;
                name.TextTrimming = TextTrimming.CharacterEllipsis;
                name.TextAlignment = TextAlignment.Center;
                name.MaxWidth = 104;
                name.Margin = new Thickness(0, 4, 0, 0);
                var stack = new StackPanel();
                stack.Children.Add(pic);
                stack.Children.Add(name);
                var tile = new Border
                {
                    Child = stack, Padding = new Thickness(4), Margin = new Thickness(0, 0, 10, 12), CornerRadius = new CornerRadius(6),
                    BorderThickness = new Thickness(2), BorderBrush = Brushes.Transparent, Background = Brushes.Transparent, ToolTip = item.Name,
                };
                BookArt.Draggable(tile, item.Id);
                BookArt.DropTarget(tile, page =>
                {
                    if (model.Book(id) is not { } bk) return false;
                    int at = BookIndex(bk, model.ShownPages(bk), index);
                    if (bk.Pages.Contains(page)) model.MovePage(page, id, at);
                    else model.AddPages(new[] { page }, id, at);
                    return true;
                }, on => tile.BorderBrush = on ? accentBrush : Brushes.Transparent);
                var menu = new ContextMenu();
                void Item(string header, bool enabled, Action run)
                {
                    var mi = new MenuItem { Header = header, IsEnabled = enabled };
                    mi.Click += (_, _) => run();
                    menu.Items.Add(mi);
                }
                int count = shown.Count;
                Item("Use as Cover", !isCover, () => model.UpdateBook(id, x => x.CoverPage = item.Id));
                Item("Move Earlier", index > 0, () => { if (model.Book(id) is { } bk) model.MovePage(item.Id, id, BookIndex(bk, model.ShownPages(bk), index - 1)); });
                Item("Move Later", index < count - 1, () =>
                {
                    if (model.Book(id) is not { } bk) return;
                    var now = model.ShownPages(bk);
                    // after the next shown page
                    int next = index + 1 < now.Count ? bk.Pages.IndexOf(now[index + 1].Id) : bk.Pages.Count - 1;
                    model.MovePage(item.Id, id, next);
                });
                menu.Items.Add(new Separator());
                Item("Take Out of Book", true, () => model.TakeOut(item.Id, id));
                tile.ContextMenu = menu;
                tiles.Children.Add(tile);
            }
            empty.Visibility = shown.Count == 0 ? Visibility.Visible : Visibility.Collapsed;

            all.Children.Clear();
            foreach (var item in model.Items.Where(i => !i.Hidden || model.HiddenUnlocked))
            {
                var page = item;
                var thumb = new ArtView(34, 44, (dc, w, h) => BookArt.Thumb(dc, w, h, page));
                var name = Text(page.Name, 14);
                name.TextTrimming = TextTrimming.CharacterEllipsis;
                name.MaxHeight = 40;
                name.VerticalAlignment = VerticalAlignment.Center;
                name.Margin = new Thickness(10, 0, 8, 0);
                FrameworkElement end;
                if (b.Pages.Contains(page.Id))
                    end = new TextBlock { Text = "\uE73E", FontFamily = IconFont, FontSize = 14, Foreground = Success, ToolTip = "In the book", Margin = new Thickness(0, 0, 8, 0) };
                else
                    end = IconBtn(Glyph.Add, "Add to the book", () => model.AddPages(new[] { page.Id }, id));
                end.VerticalAlignment = VerticalAlignment.Center;
                var row = new Grid { Background = Brushes.Transparent, Margin = new Thickness(0, 3, 0, 3) };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                Grid.SetColumn(name, 1);
                Grid.SetColumn(end, 2);
                row.Children.Add(thumb);
                row.Children.Add(name);
                row.Children.Add(end);
                BookArt.Draggable(row, page.Id);
                all.Children.Add(row);
            }
        }
        Rebuild();
        owner.WatchBooks(this, Rebuild);

        var body = new Grid();
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var divider = new Border { Width = 1, Background = Divider };
        Grid.SetColumn(divider, 1);
        Grid.SetColumn(right, 2);
        body.Children.Add(leftScroll);
        body.Children.Add(divider);
        body.Children.Add(right);
        var root = new DockPanel();
        DockPanel.SetDock(bottom, Dock.Bottom);
        var line = new Border { Height = 1, Background = Divider };
        DockPanel.SetDock(line, Dock.Bottom);
        root.Children.Add(bottom);
        root.Children.Add(line);
        root.Children.Add(body);
        Content = root;
    }
}
