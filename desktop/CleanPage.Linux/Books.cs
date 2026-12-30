using System.Runtime.CompilerServices;
using Gtk;
using static CleanPage.Linux.Ui;

namespace CleanPage.Linux;

// Books on Ubuntu (Dec 30, 2026, while the owner was away): the same books as on the Mac, iPhone and iPad, with the
// Mac's screens (macOS/Sources/MacBooks.swift) in GNOME's look. The rules are shared with Windows
// (CleanPage.Shared/BookLibrary.cs). In the sidebar: Books (+ New Book), Shared With You, then the pages. A book
// opens in the main area: one page at a time in a narrow window, two side by side (an open book) in a wide one; the
// arrow keys, the arrows or a click on either side turn the pages, and the strip below jumps to any page.

/// Drawing books with Cairo: covers, leaves, pictures.
static class BookArt
{
    public static readonly (double R, double G, double B) Backdrop = (0.11, 0.098, 0.086);
    public static readonly (double R, double G, double B) Paper = (1.0, 0.992, 0.973);
    public static readonly (double R, double G, double B) Accent = (0.91, 0.76, 0.48);

    static readonly ConditionalWeakTable<PixelBuffer, Cairo.ImageSurface> surfaces = new();

    /// Cairo wants premultiplied BGRA; converted once per picture.
    public static Cairo.ImageSurface Surface(PixelBuffer image)
    {
        if (surfaces.TryGetValue(image, out var cached)) return cached;
        var s = new Cairo.ImageSurface(Cairo.Format.Argb32, image.Width, image.Height);
        s.Flush();
        var dst = s.GetData();
        var src = image.Data;
        int stride = image.Width * 4;      // the row length Cairo uses for 32-bit pixels
        for (int y = 0; y < image.Height; y++)
        {
            int si = y * image.Stride, di = y * stride;
            for (int x = 0; x < image.Width; x++, si += 4, di += 4)
            {
                int a = src[si + 3];
                dst[di] = (byte)(src[si + 2] * a / 255); dst[di + 1] = (byte)(src[si + 1] * a / 255);
                dst[di + 2] = (byte)(src[si] * a / 255); dst[di + 3] = (byte)a;
            }
        }
        s.MarkDirty();
        surfaces.AddOrUpdate(image, s);
        return s;
    }

    /// Width ÷ height of a book's leaves, kept sensible.
    public static double Aspect(BookRecord b) => Math.Min(1.2, Math.Max(0.55, b.LeafAspect));

    /// A picture fitted (centred) into a box, turned `turns` quarter turns clockwise. Returns where it went.
    public static (double X, double Y, double W, double H) Fit(Cairo.Context cr, PixelBuffer image, int turns,
                                                               double x, double y, double w, double h, double alpha = 1)
    {
        turns = ((turns % 4) + 4) % 4;
        double iw = turns % 2 == 0 ? image.Width : image.Height, ih = turns % 2 == 0 ? image.Height : image.Width;
        if (iw <= 0 || ih <= 0 || w <= 0 || h <= 0) return (x, y, 0, 0);
        double scale = Math.Min(w / iw, h / ih);
        double dw = iw * scale, dh = ih * scale, dx = x + (w - dw) / 2, dy = y + (h - dh) / 2;
        cr.Save();
        cr.Translate(dx + dw / 2, dy + dh / 2);
        cr.Rotate(turns * Math.PI / 2);
        cr.Scale(scale, scale);
        cr.SetSourceSurface(Surface(image), -image.Width / 2.0, -image.Height / 2.0);
        if (alpha >= 1) cr.Paint(); else cr.PaintWithAlpha(alpha);
        cr.Restore();
        return (dx, dy, dw, dh);
    }

    public static void RoundedRect(Cairo.Context cr, double x, double y, double w, double h, double r)
    {
        r = Math.Max(0, Math.Min(r, Math.Min(w, h) / 2));
        cr.NewSubPath();
        cr.Arc(x + w - r, y + r, r, -Math.PI / 2, 0);
        cr.Arc(x + w - r, y + h - r, r, 0, Math.PI / 2);
        cr.Arc(x + r, y + h - r, r, Math.PI / 2, Math.PI);
        cr.Arc(x + r, y + r, r, Math.PI, 3 * Math.PI / 2);
        cr.ClosePath();
    }

    /// A soft shadow under a leaf or picture, like a book lying on a dark table.
    public static void Shadow(Cairo.Context cr, double x, double y, double w, double h, double size)
    {
        for (int i = 6; i >= 1; i--)
        {
            double s = size * i / 6;
            cr.SetSourceRgba(0, 0, 0, 0.06);
            RoundedRect(cr, x - s / 2, y - s / 2 + size * 0.4, w + s, h + s, s);
            cr.Fill();
        }
    }

    static void Rgb(Cairo.Context cr, (double R, double G, double B) c, double a = 1) => cr.SetSourceRgba(c.R, c.G, c.B, a);

    /// Text in a serif face, centred in a width, at most `lines` lines. Returns its height.
    static double Lettering(Cairo.Context cr, string text, double x, double y, double width, double size, bool italic, int lines,
                            (double R, double G, double B) color, double alpha)
    {
        var layout = PangoCairo.Functions.CreateLayout(cr);
        var font = Pango.FontDescription.FromString("Serif" + (italic ? " Italic" : ""));
        font.SetAbsoluteSize(size * Pango.Constants.SCALE);
        layout.SetFontDescription(font);
        layout.SetWidth((int)(width * Pango.Constants.SCALE));
        layout.SetAlignment(Pango.Alignment.Center);
        layout.SetWrap(Pango.WrapMode.WordChar);
        layout.SetEllipsize(Pango.EllipsizeMode.End);
        layout.SetHeight(-lines);
        layout.SetText(text, -1);
        layout.GetPixelSize(out _, out int th);
        cr.MoveTo(x, y);
        Rgb(cr, color, alpha);
        PangoCairo.Functions.ShowLayout(cr, layout);
        return th;
    }

    /// A book's cover: its cloth, a window with the cover page, and the title and subtitle (as much as fits).
    public static void Cover(Cairo.Context cr, double x, double y, double w, double h, BookRecord book, PhotoItem? cover)
    {
        cr.Save();
        RoundedRect(cr, x, y, w, h, w * 0.03);
        cr.Clip();
        Rgb(cr, book.Cloth.Rgb());
        cr.Paint();
        cr.SetSourceRgba(0, 0, 0, 0.22);
        cr.Rectangle(x, y, w * 0.06, h);
        cr.Fill();
        cr.SetSourceRgba(1, 1, 1, 0.10);
        cr.Rectangle(x + w * 0.06, y, Math.Max(1, w * 0.012), h);
        cr.Fill();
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
            if (w > 60) Shadow(cr, px, top, pw, ph, Math.Max(1, ww * 0.03));
            Rgb(cr, Paper);
            cr.Rectangle(px, top, pw, ph);
            cr.Fill();
            Fit(cr, thumb, turns, px + border, top + border, pw - 2 * border, ph - 2 * border);
            used = ph;
        }
        else
        {
            double pw = ww * 0.8, ph = wh * 0.8;
            Rgb(cr, Paper, 0.9);
            cr.Rectangle(left + (inner - pw) / 2, top, pw, ph);
            cr.Fill();
            used = ph;
        }
        if (w >= 40)
        {
            double ty = top + used + w * 0.05;
            var ink = book.Cloth.Lettering();
            ty += Lettering(cr, book.Title.Length == 0 ? "Untitled" : book.Title, left, ty, inner, Math.Max(6, w * 0.1), false, 2, ink, 1);
            if (book.Subtitle.Length > 0)
                Lettering(cr, book.Subtitle, left, ty + w * 0.02, inner, Math.Max(5, w * 0.066), true, 2, ink, 0.85);
        }
        cr.Restore();
    }

    /// One page on its leaf, as the book's layout says: its picture, or the thumbnail (faded) while that is made.
    public static void Leaf(Cairo.Context cr, double x, double y, double w, double h, BookRecord book, PhotoItem? item, AppModel model)
    {
        Rgb(cr, Paper);
        cr.Rectangle(x, y, w, h);
        cr.Fill();
        if (item == null) return;
        double margin = book.Layout == BookLayout.BookPage ? w * book.MarginFraction : w * 0.04;
        var picture = model.BookPictures.Picture(item, book.Layout == BookLayout.Print);
        if (picture != null) Fit(cr, picture, 0, x + margin, y + margin, w - 2 * margin, h - 2 * margin);
        else if (item.Thumbnail is { } t) Fit(cr, t, item.IsReceived ? 0 : item.Rotation, x + margin, y + margin, w - 2 * margin, h - 2 * margin, 0.6);
    }

    /// A small page picture (the strip, Arrange): paper with the thumbnail.
    public static void Thumb(Cairo.Context cr, double w, double h, PhotoItem item, double inset = 0)
    {
        RoundedRect(cr, 0, 0, w, h, 3);
        cr.Clip();
        Rgb(cr, Paper);
        cr.Paint();
        if (item.Thumbnail is { } t) Fit(cr, t, item.IsReceived ? 0 : item.Rotation, inset, inset, w - 2 * inset, h - 2 * inset);
    }

    /// A drawing area of a fixed size that draws with `draw`.
    public static DrawingArea Area(int w, int h, Action<Cairo.Context, int, int> draw)
    {
        var a = DrawingArea.New();
        a.SetSizeRequest(w, h);
        a.SetContentWidth(w);
        a.SetContentHeight(h);
        a.Halign = Align.Center;
        a.Valign = Align.Center;
        a.SetDrawFunc((_, cr, aw, ah) => draw(cr, aw, ah));
        return a;
    }

    /// CSS for the book screens and the cloth swatches.
    public static string Css()
    {
        var sb = new System.Text.StringBuilder(@"
            .book-backdrop { background-color: #1c1916; color: #f2ede3; }
            .book-caption { color: #b5ada1; font-family: serif; font-size: 1.05em; }
            .book-turn { background: alpha(white, 0.09); color: #f2ede3; min-width: 40px; min-height: 40px; border-radius: 999px; padding: 0; }
            .book-turn:hover { background: alpha(white, 0.18); }
            .book-turn:disabled { opacity: 0.25; }
            .book-strip { background-color: alpha(black, 0.25); }
            .book-thumb { padding: 2px; border-radius: 5px; background: none; box-shadow: none; min-height: 0; min-width: 0; }
            .book-thumb.current { background: #e8c27a; }
            .cloth-dot { min-width: 24px; min-height: 24px; border-radius: 999px; padding: 0; }
            .cloth-dot.chosen { box-shadow: 0 0 0 2px @window_bg_color, 0 0 0 4px @window_fg_color; }
            .drop-here { box-shadow: inset 0 0 0 2px @accent_color; border-radius: 6px; }
            .tile-number { background: alpha(@window_bg_color, 0.85); border-radius: 999px; min-width: 20px; min-height: 20px; font-size: 0.8em; font-weight: bold; }
            .busy-card { background: @popover_bg_color; border-radius: 14px; padding: 24px; box-shadow: 0 2px 12px alpha(black, 0.3); }
        ");
        foreach (var c in BookKinds.Cloths)
        {
            var (r, g, b) = c.Rgb();
            sb.Append($".cloth-{c.Raw()} {{ background: rgb({(int)(r * 255)},{(int)(g * 255)},{(int)(b * 255)}); }}\n");
        }
        return sb.ToString();
    }
}

/// An open book in the main area. Leaf 0 is the cover; leaf k is page k-1.
sealed class BookView
{
    public Widget Widget { get; }
    readonly MainWindow window;
    readonly AppModel model;
    readonly Adw.WindowTitle title = Adw.WindowTitle.New("", "");
    readonly DrawingArea leaves = DrawingArea.New();
    readonly Label caption = Ui.Text("", "book-caption");
    readonly Box stripBox = Box.New(Orientation.Horizontal, 8);
    readonly ScrolledWindow strip = ScrolledWindow.New();
    readonly Button back, forward;
    readonly Box ownButtons, sharedButtons;
    readonly List<Button> stripButtons = new();
    Guid? shownBook;
    int leaf;
    bool spread;

    public BookView(MainWindow window, Widget sidebarToggle, Widget menu)
    {
        this.window = window;
        model = window.Model;

        var header = Adw.HeaderBar.New();
        header.PackStart(sidebarToggle);
        header.SetTitleWidget(title);
        header.PackEnd(menu);
        // your own books: Cover & Pages, Arrange, Send; someone else's: Make a Copy, Remove
        var send = Button.New();
        var sendContent = Adw.ButtonContent.New();
        sendContent.SetIconName("send-to-symbolic");
        sendContent.SetLabel("Send…");
        send.SetChild(sendContent);
        send.OnClicked += (_, _) => { if (shownBook is Guid id) window.AskSend(id); };
        ownButtons = HBox(6,
            Btn("Cover & Pages…", () => { if (shownBook is Guid id) window.ShowBookSettings(id); }),
            Btn("Arrange…", () => { if (shownBook is Guid id) window.ShowArrange(id); }),
            send);
        sharedButtons = HBox(6,
            Btn("Make a Copy", () => { if (shownBook is Guid id && model.CopyBook(id) is Guid copy) model.OpenBook = copy; }),
            Btn("Remove…", () => { if (shownBook is Guid id) window.AskDeleteBook(id); }));
        header.PackEnd(ownButtons);
        header.PackEnd(sharedButtons);

        leaves.Hexpand = true;
        leaves.Vexpand = true;
        leaves.SetDrawFunc((_, cr, w, h) => Draw(cr, w, h));
        var click = GestureClick.New();
        click.OnReleased += (_, a) =>
        {
            int w = leaves.GetAllocatedWidth();
            if (w > 0) Turn(a.X < w / 2.0 ? -1 : 1);
        };
        leaves.AddController(click);

        back = IconBtn("go-previous-symbolic", "Previous page (←)", () => Turn(-1));
        forward = IconBtn("go-next-symbolic", "Next page (→)", () => Turn(1));
        foreach (var b in new[] { back, forward })
        {
            b.AddCssClass("book-turn");
            b.Valign = Align.Center;
            b.MarginStart = 14; b.MarginEnd = 14;
        }
        back.Halign = Align.Start;
        forward.Halign = Align.End;
        var overlay = Overlay.New();
        overlay.SetChild(leaves);
        overlay.AddOverlay(back);
        overlay.AddOverlay(forward);
        overlay.Vexpand = true;

        caption.Justify = Justification.Center;
        caption.Xalign = 0.5f;
        caption.Lines = 2;
        caption.Ellipsize = Pango.EllipsizeMode.End;
        caption.MaxWidthChars = 90;
        caption.SetSizeRequest(-1, 44);
        caption.MarginStart = 40; caption.MarginEnd = 40;
        caption.Halign = Align.Fill;
        caption.Hexpand = true;

        stripBox.MarginStart = 20; stripBox.MarginEnd = 20; stripBox.MarginTop = 10; stripBox.MarginBottom = 10;
        strip.SetPolicy(PolicyType.Automatic, PolicyType.Never);
        strip.SetChild(stripBox);
        strip.AddCssClass("book-strip");
        strip.SetSizeRequest(-1, 88);

        var body = VBox(0, overlay, caption, strip);
        body.AddCssClass("book-backdrop");

        var view = Adw.ToolbarView.New();
        view.AddTopBar(header);
        view.SetContent(body);
        Widget = view;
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
            title.SetTitle(book.Title.Length == 0 ? "Untitled" : book.Title);
            title.SetSubtitle(book.From is { } from ? "Shared by " + (from.Name.Length == 0 ? "someone" : from.Name) + " · view only" : book.Subtitle);
            ownButtons.Visible = !book.IsShared;
            sharedButtons.Visible = book.IsShared;
            BuildStrip(book, pages);
        }
        else if ((c & Change.Rows) != 0) foreach (var b in stripButtons) b.GetChild()?.QueueDraw();
        Refresh();
    }

    void Refresh()
    {
        if (Book is not { } book) return;
        var pages = Pages;
        back.Sensitive = leaf > 0;
        forward.Sensitive = leaf < pages.Count;
        string text;
        if (pages.Count == 0) text = book.IsShared ? "No pages" : "Add pages from a page's right-click menu, drag them onto this book in the list, or click Arrange.";
        else if (leaf == 0) text = (pages.Count == 1 ? "1 page" : pages.Count + " pages") + " · press → to open";
        else
        {
            var item = pages[Math.Min(leaf, pages.Count) - 1];
            string details = item.Details.Caption();
            text = item.Name + (details.Length == 0 ? "" : " — " + details.Replace("\n\n", " · "));
        }
        caption.SetText(text);
        for (int i = 0; i < stripButtons.Count; i++)
        {
            bool current = spread && leaf > 0 ? (i == SpreadStart(leaf) || i == SpreadStart(leaf) + 1) : i == leaf;
            if (current) stripButtons[i].AddCssClass("current"); else stripButtons[i].RemoveCssClass("current");
        }
        ScrollStripTo(leaf);
        leaves.QueueDraw();
    }

    void BuildStrip(BookRecord book, List<PhotoItem> pages)
    {
        while (stripBox.GetFirstChild() is { } child) stripBox.Remove(child);
        stripButtons.Clear();
        var cover = Button.New();
        cover.SetChild(BookArt.Area(46, 60, (cr, w, h) => BookArt.Cover(cr, 0, 0, w, h, book, book.CoverId is { } c ? model.ShownItem(c) : null)));
        cover.TooltipText = "Cover";
        AddStrip(cover, 0);
        for (int i = 0; i < pages.Count; i++)
        {
            var item = pages[i];
            var b = Button.New();
            b.SetChild(BookArt.Area(46, 60, (cr, w, h) => BookArt.Thumb(cr, w, h, item)));
            b.TooltipText = item.Name;
            AddStrip(b, i + 1);
        }
    }

    void AddStrip(Button b, int target)
    {
        b.AddCssClass("book-thumb");
        b.OnClicked += (_, _) => Go(target);
        stripButtons.Add(b);
        stripBox.Append(b);
    }

    void ScrollStripTo(int l)
    {
        if (l < 0 || l >= stripButtons.Count) return;
        var adj = strip.GetHadjustment();
        if (adj == null) return;
        double x = 20 + l * 58, page = adj.GetPageSize();
        if (page <= 0) return;
        double v = adj.GetValue();
        if (x < v) adj.SetValue(Math.Max(0, x - 20));
        else if (x + 58 > v + page) adj.SetValue(Math.Min(adj.GetUpper() - page, x + 58 - page + 20));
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

    void Draw(Cairo.Context cr, int w, int h)
    {
        if (Book is not { } book) return;
        var pages = Pages;
        bool wasSpread = spread;
        spread = w > h * 1.25 && pages.Count > 0;
        if (spread != wasSpread) GLib.Functions.IdleAdd(GLib.Constants.PRIORITY_DEFAULT_IDLE, () => { Refresh(); return false; });
        double aspect = BookArt.Aspect(book);
        PhotoItem? Page(int l) => l >= 1 && l - 1 < pages.Count ? pages[l - 1] : null;
        void LeafAt(int l, double x, double y, double lw, double lh)
        {
            if (l == 0) BookArt.Cover(cr, x, y, lw, lh, book, book.CoverId is { } c ? model.ShownItem(c) : null);
            else BookArt.Leaf(cr, x, y, lw, lh, book, Page(l), model);
        }
        if (spread)
        {
            int start = SpreadStart(leaf);
            double lh = Math.Min(h - 30, (w - 140) / 2.0 / aspect), lw = lh * aspect;
            if (lh <= 0) return;
            double x = (w - 2 * lw - 2) / 2, y = (h - lh) / 2;
            if (start == 0)
            {
                BookArt.Shadow(cr, x + lw + 2, y, lw, lh, 14);
                LeafAt(0, x + lw + 2, y, lw, lh);
                return;
            }
            BookArt.Shadow(cr, x, y, 2 * lw + 2, lh, 14);
            LeafAt(start, x, y, lw, lh);
            if (start + 1 <= pages.Count) LeafAt(start + 1, x + lw + 2, y, lw, lh);
            else { cr.SetSourceRgba(BookArt.Paper.R, BookArt.Paper.G, BookArt.Paper.B, 0.96); cr.Rectangle(x + lw + 2, y, lw, lh); cr.Fill(); }
            cr.SetSourceRgba(0, 0, 0, 0.35);
            cr.Rectangle(x + lw, y, 2, lh);
            cr.Fill();
        }
        else
        {
            double lh = Math.Min(h - 30, (w - 140) / aspect), lw = lh * aspect;
            if (lh <= 0) return;
            double x = (w - lw) / 2, y = (h - lh) / 2;
            BookArt.Shadow(cr, x, y, lw, lh, 14);
            LeafAt(leaf, x, y, lw, lh);
        }
    }
}

public sealed partial class MainWindow
{
    BookView bookView = null!;
    readonly Stack contentStack = Stack.New();         // "page" or "book"
    readonly List<(Guid Id, bool Shared, ListBoxRow Row)> bookRows = new();
    ListBoxRow? newBookRow;
    BookAlert? shownBookAlert;
    readonly Label busyLabel = Ui.Text("");
    Box busyCard = null!;
    readonly List<System.Action> bookWatchers = new();   // open Arrange and Cover & Pages windows

    /// The main area: the page (preview and inspector) or the open book.
    Widget BuildMainArea()
    {
        contentStack.AddNamed(BuildContent(), "page");
        bookView = new BookView(this, SidebarToggle(), MainMenuButton());
        contentStack.AddNamed(bookView.Widget, "book");
        contentStack.TransitionType = StackTransitionType.Crossfade;
        return contentStack;
    }

    /// "Making the book file…" over the window while it works.
    Widget WithBusyCard(Widget child)
    {
        var spin = Spinner.New();
        spin.Spinning = true;
        spin.SetSizeRequest(24, 24);
        busyCard = VBox(12, spin, busyLabel);
        busyCard.AddCssClass("busy-card");
        busyCard.Halign = Align.Center;
        busyCard.Valign = Align.Center;
        busyCard.Visible = false;
        var overlay = Overlay.New();
        overlay.SetChild(child);
        overlay.AddOverlay(busyCard);
        return overlay;
    }

    void AddBookActions(Action<string, System.Action, string[]> action)
    {
        action("new-book", NewBook, new[] { "<Control><Shift>n" });
        action("open-book", ChooseBookFile, Array.Empty<string>());
        action("send-book", () => { if (Model.OpenBook is Guid id) AskSend(id); }, Array.Empty<string>());
    }

    void OnBooksChanged(Change c)
    {
        if ((c & (Change.OpenBook | Change.Books)) != 0)
        {
            contentStack.SetVisibleChildName(Model.OpenBook != null ? "book" : "page");
            if (Window.LookupAction("send-book") is Gio.SimpleAction send) send.SetEnabled(Model.Book(Model.OpenBook) is { IsShared: false });
        }
        if (Model.OpenBook != null && (c & (Change.Books | Change.OpenBook | Change.BookPicture | Change.Rows | Change.Hidden | Change.Items)) != 0)
            bookView.Update(c);
        if ((c & (Change.Books | Change.Rows | Change.Hidden | Change.Items)) != 0) foreach (var w in bookWatchers.ToList()) w();
        if ((c & Change.BookAlert) != 0)
        {
            busyCard.Visible = Model.BookBusy != null;
            busyLabel.SetText(Model.BookBusy ?? "");
            if (Model.BookAlert is { } alert && !ReferenceEquals(alert, shownBookAlert)) ShowBookAlert(alert);
        }
        if ((c & Change.BookFile) != 0 && Model.ReadyBookFile is { } file)
        {
            Model.ReadyBookFile = null;
            ShowReadyFile(file);
        }
    }

    /// The left and right arrow keys turn the open book's pages (not while typing).
    bool BookKey(uint key)
    {
        if (Model.OpenBook == null || Window.GetFocus() is Editable || Window.GetFocus() is Text) return false;
        if (key == Gdk.Constants.KEY_Left) { bookView.Turn(-1); return true; }
        if (key == Gdk.Constants.KEY_Right) { bookView.Turn(1); return true; }
        return false;
    }

    // MARK: the sidebar

    /// Books (+ New Book) and Shared With You, above the pages.
    void AddBookRows()
    {
        bookRows.Clear();
        var your = Model.YourBooks;
        var shared = Model.SharedBooks;
        list.Append(Heading(shared.Count == 0 ? "Books" : "Your Books", 6));
        foreach (var b in your) AddBookRow(b);
        newBookRow = ActionRow("list-add-symbolic", "New Book", null, "A book: your pages in an order of their own, to show or send. Drag pages onto a book to add them.");
        list.Append(newBookRow);
        if (shared.Count > 0)
        {
            list.Append(Heading("Shared With You", 14));
            foreach (var b in shared) AddBookRow(b);
        }
        if (Model.Items.Count > 0) list.Append(Heading("Pages", 14));
    }

    static void RedrawCover(ListBoxRow row)
    {
        if (row.GetChild() is Box box && box.GetFirstChild() is DrawingArea cover) cover.QueueDraw();
    }

    static ListBoxRow Heading(string text, int top)
    {
        var heading = Ui.Text(text, "heading", "dim-label");
        heading.MarginTop = top; heading.MarginStart = 6; heading.MarginBottom = 2;
        var row = ListBoxRow.New();
        row.SetChild(heading);
        row.SetSelectable(false);
        row.SetActivatable(false);
        return row;
    }

    void AddBookRow(BookRecord book)
    {
        var id = book.Id;
        var cover = BookArt.Area(34, 44, (cr, w, h) =>
        {
            if (Model.Book(id) is { } b) BookArt.Cover(cr, 0, 0, w, h, b, b.CoverId is { } c ? Model.ShownItem(c) : null);
        });
        var name = Ui.Text(book.Title.Length == 0 ? "Untitled" : book.Title);
        name.Lines = 2;
        name.Ellipsize = Pango.EllipsizeMode.End;
        var info = Ui.Text(Model.BookCaption(book), "caption", "dim-label");
        info.Ellipsize = Pango.EllipsizeMode.End;
        var texts = VBox(2, name, info);
        texts.Valign = Align.Center;
        texts.Hexpand = true;
        var box = HBox(10, cover, texts);
        box.MarginTop = 4; box.MarginBottom = 4; box.MarginStart = 4;

        // right-click menu
        var menuModel = Gio.Menu.New();
        var group = Gio.SimpleActionGroup.New();
        void Item(string label, string name, System.Action run)
        {
            menuModel.Append(label, "book." + name);
            var a = Gio.SimpleAction.New(name, null);
            a.OnActivate += (_, _) => run();
            group.AddAction(a);
        }
        if (book.IsShared)
        {
            Item("Make a Copy", "copy", () => { if (Model.CopyBook(id) is Guid copy) Model.OpenBook = copy; });
            Item("Remove Book…", "delete", () => AskDeleteBook(id));
        }
        else
        {
            Item("Send to My Other Devices…", "send-mine", () => StartSend(id, false));
            Item("Send to Someone Else…", "send-others", () => StartSend(id, true));
            Item("Cover & Pages…", "settings", () => { Model.OpenBook = id; ShowBookSettings(id); });
            Item("Arrange…", "arrange", () => { Model.OpenBook = id; ShowArrange(id); });
            Item("Delete Book…", "delete", () => AskDeleteBook(id));
        }
        box.InsertActionGroup("book", group);
        AttachMenu(box, menuModel);

        var row = ListBoxRow.New();
        row.SetChild(box);
        // pages dragged from the list onto your own book are added to it
        if (!book.IsShared)
        {
            var drop = DropTarget.New(GObject.Type.String, Gdk.DragAction.Copy);
            drop.OnEnter += (_, _) => { box.AddCssClass("drop-here"); return Gdk.DragAction.Copy; };
            drop.OnLeave += (_, _) => box.RemoveCssClass("drop-here");
            drop.OnDrop += (_, a) =>
            {
                box.RemoveCssClass("drop-here");
                if (Guid.TryParse(a.Value.GetString(), out var page) && Model.Items.Any(i => i.Id == page))
                {
                    Model.AddPages(new[] { page }, id);
                    ShowToast("Added to “" + (Model.Book(id)?.Title ?? "") + "”");
                    return true;
                }
                return false;
            };
            row.AddController(drop);
        }
        bookRows.Add((id, book.IsShared, row));
        list.Append(row);
    }

    /// A right-click menu on a widget.
    static void AttachMenu(Widget w, Gio.Menu menuModel)
    {
        var popover = PopoverMenu.NewFromModel(menuModel);
        popover.SetParent(w);
        popover.HasArrow = false;
        var right = GestureClick.New();
        right.Button = 3;
        right.OnPressed += (_, a) =>
        {
            popover.SetPointingTo(new Gdk.Rectangle { X = (int)a.X, Y = (int)a.Y, Width = 1, Height = 1 });
            popover.Popup();
        };
        w.AddController(right);
    }

    /// The page row's "Add to Book" submenu: each of your books, then a new one.
    void AddToBookMenu(Gio.Menu menuModel, Gio.SimpleActionGroup group, PhotoItem item)
    {
        var sub = Gio.Menu.New();
        var books = Model.YourBooks;
        for (int i = 0; i < books.Count; i++)
        {
            var b = books[i];
            bool inIt = b.Pages.Contains(item.Id);
            string name = "addto" + i;
            sub.Append((b.Title.Length == 0 ? "Untitled" : b.Title) + (inIt ? " ✓" : ""), "row." + name);
            var a = Gio.SimpleAction.New(name, null);
            a.Enabled = !inIt;
            var bookId = b.Id;
            a.OnActivate += (_, _) => { Model.AddPages(new[] { item.Id }, bookId); ShowToast("Added to “" + (Model.Book(bookId)?.Title ?? "") + "”"); };
            group.AddAction(a);
        }
        sub.Append("New Book with This Page", "row.newbook");
        var nb = Gio.SimpleAction.New("newbook", null);
        nb.OnActivate += (_, _) => { var id = Model.NewBookAndOpen(new[] { item.Id }); ShowBookSettings(id); };
        group.AddAction(nb);
        menuModel.AppendSubmenu("Add to Book", sub);
    }

    /// Page rows can be dragged onto a book.
    static void MakeDraggable(Widget w, Guid id)
    {
        var drag = DragSource.New();
        drag.Actions = Gdk.DragAction.Copy;
        drag.OnPrepare += (_, _) => Gdk.ContentProvider.NewForValue(new GObject.Value(id.ToString()));
        w.AddController(drag);
    }

    void NewBook()
    {
        var id = Model.NewBookAndOpen();
        ShowBookSettings(id);
    }

    // MARK: sending and opening book files

    /// Send…: to your other devices or to someone else (as the Mac asks).
    public void AskSend(Guid id)
    {
        if (Model.Book(id) is not { IsShared: false } b) return;
        var dialog = Adw.AlertDialog.New("Send “" + (b.Title.Length == 0 ? "Untitled" : b.Title) + "”", AppModel.SendExplanation);
        dialog.AddResponse("cancel", "Cancel");
        dialog.AddResponse("others", "To Someone Else");
        dialog.AddResponse("mine", "To My Other Devices");
        dialog.SetResponseAppearance("mine", Adw.ResponseAppearance.Suggested);
        dialog.SetCloseResponse("cancel");
        dialog.OnResponse += (_, a) =>
        {
            if (a.Response == "mine") StartSend(id, false);
            else if (a.Response == "others") StartSend(id, true);
        };
        dialog.Present(Window);
    }

    /// Send: a book with hidden pages first asks whether to include them.
    void StartSend(Guid id, bool forOthers)
    {
        if (Model.Book(id) is not { IsShared: false }) return;
        if (Model.HiddenSendQuestion(id, forOthers) is not { } q) { Model.SendBook(id, forOthers, true); return; }
        var dialog = Adw.AlertDialog.New(q.Title, q.Message);
        dialog.AddResponse("cancel", "Cancel");
        dialog.AddResponse("leave", q.LeaveOut);
        dialog.AddResponse("include", q.Include);
        dialog.SetCloseResponse("cancel");
        dialog.OnResponse += (_, a) =>
        {
            if (a.Response == "include") Model.SendBook(id, forOthers, true);
            else if (a.Response == "leave") Model.SendBook(id, forOthers, false);
        };
        dialog.Present(Window);
    }

    /// A book file that's been made: save it somewhere to send it on (email, a USB stick, a shared folder).
    void ShowReadyFile(ReadyBookFile file)
    {
        string name = System.IO.Path.GetFileName(file.Path);
        var dialog = Adw.AlertDialog.New("“" + System.IO.Path.GetFileNameWithoutExtension(file.Path) + "” Is Ready",
            AppModel.ReadyFileText(file.ForOthers) + "\n\nSave it, then send it the way you like: by email, a shared folder or a USB stick.");
        dialog.AddResponse("done", "Done");
        dialog.AddResponse("save", "Save to a Folder…");
        dialog.SetResponseAppearance("save", Adw.ResponseAppearance.Suggested);
        dialog.SetDefaultResponse("save");
        dialog.SetCloseResponse("done");
        dialog.OnResponse += (_, a) => { if (a.Response == "save") SaveBookFile(file.Path, name); };
        dialog.Present(Window);
    }

    /// Where the file windows start: Documents if there is one, else the home folder.
    static string StartFolder()
    {
        string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        string docs = GLib.Functions.GetUserSpecialDir(GLib.UserDirectory.DirectoryDocuments) ?? "";
        return docs.Length > 0 && Directory.Exists(docs) ? docs : home;
    }

    async void SaveBookFile(string path, string name)
    {
        var dialog = FileDialog.New();
        dialog.SetTitle("Save the book file");
        dialog.SetInitialFolder(Gio.FileHelper.NewForPath(StartFolder()));
        dialog.SetInitialName(name);
        try
        {
            var f = await dialog.SaveAsync(Window);
            if (f?.GetPath() is not { } target) return;
            File.Copy(path, target, overwrite: true);
            string folder = System.IO.Path.GetDirectoryName(target) ?? "";
            ShowToast("Saved “" + System.IO.Path.GetFileName(target) + "”", "Show", () => OpenFolder(folder));
        }
        catch (GLib.GException) { /* cancelled */ }
        catch (Exception e)
        {
            ProblemLog.Note("Couldn't save a book file", e);
            ShowToast("The book file couldn't be saved there.");
        }
    }

    void ChooseBookFile()
    {
        var dialog = FileDialog.New();
        dialog.SetTitle("Choose a Clean Page book file (.cleanbook)");
        dialog.SetInitialFolder(Gio.FileHelper.NewForPath(StartFolder()));
        var filter = FileFilter.New();
        filter.SetName("Clean Page books");
        filter.AddSuffix(BookFile.FileExtension);
        var filters = Gio.ListStore.New(FileFilter.GetGType());
        filters.Append(filter);
        dialog.SetFilters(filters);
        dialog.SetDefaultFilter(filter);
        OpenBook(dialog);
    }

    async void OpenBook(FileDialog dialog)
    {
        try
        {
            var f = await dialog.OpenAsync(Window);
            if (f?.GetPath() is { } p) Model.OpenBookFile(p);
        }
        catch (GLib.GException) { }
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
        shownBookAlert = alert;
        var dialog = Adw.AlertDialog.New(Model.BookAlertTitle(alert), Model.BookAlertMessage(alert));
        switch (alert)
        {
            case BookAlert.IsThisYou q:
                dialog.AddResponse("no", "No, Someone Else");
                dialog.AddResponse("yes", "Yes, It's Mine");
                dialog.SetResponseAppearance("yes", Adw.ResponseAppearance.Suggested);
                dialog.SetCloseResponse("no");
                dialog.OnResponse += (_, a) => Model.AnswerIsThisYou(q.Import, a.Response == "yes");
                break;
            case BookAlert.Conflict c:
                dialog.AddResponse("cancel", "Cancel");
                dialog.AddResponse("both", "Keep Both");
                dialog.AddResponse("replace", "Replace with This Version");
                dialog.SetCloseResponse("cancel");
                dialog.OnResponse += (_, a) =>
                {
                    if (a.Response == "replace") Model.ResolveConflict(c.Import, true);
                    else if (a.Response == "both") Model.ResolveConflict(c.Import, false);
                    else { try { File.Delete(c.Import.Path); } catch { } Model.BookAlert = null; }
                };
                break;
            case BookAlert.Done d:
                if (d.Undo != null) dialog.AddResponse("undo", "Undo");
                dialog.AddResponse("ok", "OK");
                dialog.SetDefaultResponse("ok");
                dialog.SetCloseResponse("ok");
                dialog.OnResponse += (_, a) =>
                {
                    if (a.Response == "undo" && d.Undo != null) Model.UndoImport(d.Undo);
                    else if (ReferenceEquals(Model.BookAlert, alert)) Model.BookAlert = null;
                };
                break;
        }
        dialog.Present(Window);
    }

    public void AskDeleteBook(Guid id)
    {
        if (Model.Book(id) is not { } b) return;
        var q = Model.DeleteBookQuestion(b);
        var dialog = Adw.AlertDialog.New(q.Title, q.Message);
        dialog.AddResponse("cancel", "Cancel");
        dialog.AddResponse("delete", q.Button);
        dialog.SetResponseAppearance("delete", Adw.ResponseAppearance.Destructive);
        dialog.SetDefaultResponse("cancel");
        dialog.SetCloseResponse("cancel");
        dialog.OnResponse += (_, a) => { if (a.Response == "delete") Model.DeleteBook(id); };
        dialog.Present(Window);
    }

    // MARK: Cover & Pages

    public void ShowBookSettings(Guid id)
    {
        if (Model.Book(id) is not { IsShared: false }) return;
        var dialog = Adw.Dialog.New();
        dialog.SetTitle("Cover & Pages");
        dialog.SetContentWidth(700);

        var coverArea = DrawingArea.New();
        coverArea.SetSizeRequest(200, 250);
        coverArea.Valign = Align.Start;
        coverArea.SetDrawFunc((_, cr, w, h) =>
        {
            if (Model.Book(id) is not { } b) return;
            double aspect = BookArt.Aspect(b);
            double cw = Math.Min(w - 16, (h - 16) * aspect), ch = cw / aspect;
            BookArt.Shadow(cr, (w - cw) / 2, 4, cw, ch, 8);
            BookArt.Cover(cr, (w - cw) / 2, 4, cw, ch, b, b.CoverId is { } c ? Model.ShownItem(c) : null);
        });

        var book = Model.Book(id)!;
        var group = Adw.PreferencesGroup.New();
        var titleRow = Adw.EntryRow.New();
        titleRow.SetTitle("Title");
        titleRow.SetText(book.Title);
        titleRow.OnChanged += (e, _) => { string t = e.GetText(); Model.UpdateBook(id, b => b.Title = t); };
        group.Add(titleRow);
        var subtitleRow = Adw.EntryRow.New();
        subtitleRow.SetTitle("Subtitle (optional)");
        subtitleRow.SetText(book.Subtitle);
        subtitleRow.OnChanged += (e, _) => { string t = e.GetText(); Model.UpdateBook(id, b => b.Subtitle = t); };
        group.Add(subtitleRow);

        // cloth
        var clothRow = Adw.ActionRow.New();
        clothRow.SetTitle("Cloth");
        var swatches = HBox(8);
        swatches.Valign = Align.Center;
        var dots = new Dictionary<BookCloth, Button>();
        foreach (var cloth in BookKinds.Cloths)
        {
            var c = cloth;
            var dot = Button.New();
            dot.AddCssClass("cloth-dot");
            dot.AddCssClass("cloth-" + c.Raw());
            dot.TooltipText = c.Title();
            dot.OnClicked += (_, _) => Model.UpdateBook(id, b => b.Cloth = c);
            dots[c] = dot;
            swatches.Append(dot);
        }
        clothRow.AddSuffix(swatches);
        group.Add(clothRow);

        // the cover page: one of the book's pages
        var coverRow = Adw.ComboRow.New();
        coverRow.SetTitle("Cover page");
        List<Guid> coverIds = new();
        bool settingCover = false;
        coverRow.OnNotify += (_, a) =>
        {
            if (a.Pspec.GetName() != "selected" || settingCover) return;
            int i = (int)coverRow.GetSelected();
            if (i >= 0 && i < coverIds.Count) { var pick = coverIds[i]; Model.UpdateBook(id, b => b.CoverPage = pick); }
        };
        group.Add(coverRow);

        var layoutRow = Adw.ComboRow.New();
        layoutRow.SetTitle("Pages");
        layoutRow.SetSubtitle("Each page as cleaned, its print version, or on a book page with margins");
        var layouts = new[] { BookLayout.Cleaned, BookLayout.Print, BookLayout.BookPage };
        layoutRow.SetModel(StringList.New(layouts.Select(l => l.Title()).ToArray()));
        layoutRow.SetSelected((uint)Array.IndexOf(layouts, book.Layout));
        group.Add(layoutRow);

        var sizeRow = Adw.ComboRow.New();
        sizeRow.SetTitle("Page size");
        sizeRow.SetModel(StringList.New(BookRecord.PageSizes.Select(s => s.Label).ToArray()));
        int sizeIndex = Array.FindIndex(BookRecord.PageSizes, s => s.W == book.PageWidth && s.H == book.PageHeight);
        sizeRow.SetSelected((uint)Math.Max(0, sizeIndex));
        sizeRow.OnNotify += (_, a) =>
        {
            if (a.Pspec.GetName() != "selected") return;
            var s = BookRecord.PageSizes[Math.Min((int)sizeRow.GetSelected(), BookRecord.PageSizes.Length - 1)];
            Model.UpdateBook(id, b => { b.PageWidth = s.W; b.PageHeight = s.H; });
        };
        group.Add(sizeRow);

        var marginRow = Adw.SpinRow.NewWithRange(0, 2, 0.25);
        marginRow.SetTitle("Margin (inches)");
        marginRow.SetDigits(2);
        marginRow.SetValue(book.Margin);
        marginRow.OnNotify += (_, a) =>
        {
            if (a.Pspec.GetName() != "value") return;
            double v = marginRow.GetValue();
            Model.UpdateBook(id, b => b.Margin = v);
        };
        group.Add(marginRow);

        layoutRow.OnNotify += (_, a) =>
        {
            if (a.Pspec.GetName() != "selected") return;
            var l = layouts[Math.Min((int)layoutRow.GetSelected(), layouts.Length - 1)];
            Model.UpdateBook(id, b => b.Layout = l);
        };

        void Refresh()
        {
            if (Model.Book(id) is not { } b) { dialog.Close(); return; }
            foreach (var (c, dot) in dots) { if (c == b.Cloth) dot.AddCssClass("chosen"); else dot.RemoveCssClass("chosen"); }
            var shown = Model.ShownPages(b);
            var ids = shown.Select(p => p.Id).ToList();
            if (!ids.SequenceEqual(coverIds))
            {
                coverIds = ids;
                settingCover = true;
                coverRow.SetModel(StringList.New(shown.Select(p => p.Name).ToArray()));
                settingCover = false;
            }
            settingCover = true;
            int ci = b.CoverId is { } cid ? coverIds.IndexOf(cid) : -1;
            if (ci >= 0) coverRow.SetSelected((uint)ci);
            settingCover = false;
            coverRow.Sensitive = coverIds.Count > 0;
            bool bookPage = b.Layout == BookLayout.BookPage;
            sizeRow.Visible = bookPage;
            marginRow.Visible = bookPage;
            coverArea.QueueDraw();
        }
        Refresh();
        bookWatchers.Add(Refresh);
        dialog.OnClosed += (_, _) => bookWatchers.Remove(Refresh);

        var delete = Btn("Delete Book…", () => { dialog.Close(); AskDeleteBook(id); }, "destructive-action");
        var done = Btn("Done", () => dialog.Close(), "suggested-action");
        var spacer = Box.New(Orientation.Horizontal, 0);
        spacer.Hexpand = true;
        var buttons = HBox(8, delete, spacer, done);
        var form = VBox(18, group, buttons);
        form.Hexpand = true;
        var body = HBox(24, coverArea, form);
        Margins(body, 24);
        body.MarginTop = 6;

        var view = Adw.ToolbarView.New();
        view.AddTopBar(Adw.HeaderBar.New());
        view.SetContent(body);
        dialog.SetChild(view);
        dialog.SetDefaultWidget(done);
        dialog.Present(Window);
        titleRow.GrabFocus();
    }

    // MARK: Arrange

    /// The book's pages to drag into order (or move with their menu), and All Pages to add from.
    public void ShowArrange(Guid id)
    {
        if (Model.Book(id) is not { IsShared: false } book) return;
        var dialog = Adw.Dialog.New();
        dialog.SetTitle("Arrange “" + (book.Title.Length == 0 ? "Untitled" : book.Title) + "”");
        dialog.SetContentWidth(900);
        dialog.SetContentHeight(640);

        var tiles = FlowBox.New();
        tiles.SetSelectionMode(SelectionMode.None);
        tiles.SetHomogeneous(true);
        tiles.SetColumnSpacing(14);
        tiles.SetRowSpacing(16);
        tiles.SetMaxChildrenPerLine(20);
        tiles.Valign = Align.Start;
        Margins(tiles, 16);
        var empty = Ui.Text("Drag pages here from the right, or click their +.", "dim-label");
        empty.Halign = Align.Center;
        empty.MarginTop = 40;
        var left = VBox(0, tiles, empty);
        var leftScroll = ScrolledWindow.New();
        leftScroll.SetPolicy(PolicyType.Never, PolicyType.Automatic);
        leftScroll.SetChild(left);
        leftScroll.Hexpand = true;
        leftScroll.Vexpand = true;
        // dropping a page from All Pages on the empty space adds it at the end
        var dropEnd = DropTarget.New(GObject.Type.String, Gdk.DragAction.Copy | Gdk.DragAction.Move);
        dropEnd.OnDrop += (_, a) =>
        {
            if (!Guid.TryParse(a.Value.GetString(), out var page) || Model.Book(id) is not { } b) return false;
            if (b.Pages.Contains(page)) Model.MovePage(page, id, b.Pages.Count);
            else Model.AddPages(new[] { page }, id);
            return true;
        };
        leftScroll.AddController(dropEnd);

        var all = ListBox.New();
        all.SetSelectionMode(SelectionMode.None);
        all.AddCssClass("navigation-sidebar");
        var allScroll = ScrolledWindow.New();
        allScroll.SetPolicy(PolicyType.Never, PolicyType.Automatic);
        allScroll.SetChild(all);
        allScroll.Vexpand = true;
        var allHeading = Ui.Text("All Pages", "heading");
        Margins(allHeading, 12);
        var right = VBox(0, allHeading, allScroll);
        right.SetSizeRequest(270, -1);

        var hint = Ui.Text("Drag pages to change their order. Right-click a page to make it the cover, move it or take it out; it stays in All Pages.", "caption", "dim-label");
        hint.MaxWidthChars = 120;
        hint.Halign = Align.Center;
        Margins(hint, 10);

        // where a page dropped on tile i goes in the book's own list (hidden pages not shown keep their places)
        int BookIndex(BookRecord b, List<PhotoItem> shown, int i) => i < shown.Count ? Math.Max(0, b.Pages.IndexOf(shown[i].Id)) : b.Pages.Count;

        void Rebuild()
        {
            if (Model.Book(id) is not { } b) { dialog.Close(); return; }
            var shown = Model.ShownPages(b);
            tiles.RemoveAll();
            for (int i = 0; i < shown.Count; i++)
            {
                var item = shown[i];
                int index = i;
                bool isCover = b.CoverId == item.Id;
                var picture = BookArt.Area(100, 128, (cr, w, h) => BookArt.Thumb(cr, w, h, item, 4));
                var number = Ui.Text((i + 1).ToString(), "tile-number");
                number.Xalign = 0.5f;
                number.Halign = Align.Start;
                number.Valign = Align.Start;
                number.MarginStart = 4; number.MarginTop = 4;
                var overlay = Overlay.New();
                overlay.SetChild(picture);
                overlay.AddOverlay(number);
                var name = Ui.Text(isCover ? "Cover" : item.Name, "caption");
                if (isCover) name.AddCssClass("accent");
                name.Xalign = 0.5f;
                name.Ellipsize = Pango.EllipsizeMode.End;
                name.MaxWidthChars = 14;
                name.Lines = 1;
                var tile = VBox(4, overlay, name);
                MakeDraggable(tile, item.Id);
                var drop = DropTarget.New(GObject.Type.String, Gdk.DragAction.Copy | Gdk.DragAction.Move);
                drop.OnEnter += (_, _) => { tile.AddCssClass("drop-here"); return Gdk.DragAction.Copy; };
                drop.OnLeave += (_, _) => tile.RemoveCssClass("drop-here");
                drop.OnDrop += (_, a) =>
                {
                    tile.RemoveCssClass("drop-here");
                    if (!Guid.TryParse(a.Value.GetString(), out var page) || Model.Book(id) is not { } bk) return false;
                    var now = Model.ShownPages(bk);
                    int at = BookIndex(bk, now, index);
                    if (bk.Pages.Contains(page)) Model.MovePage(page, id, at);
                    else Model.AddPages(new[] { page }, id, at);
                    return true;
                };
                tile.AddController(drop);
                var menuModel = Gio.Menu.New();
                var group = Gio.SimpleActionGroup.New();
                void Item(string label, string actionName, bool enabled, System.Action run)
                {
                    menuModel.Append(label, "tile." + actionName);
                    var a = Gio.SimpleAction.New(actionName, null);
                    a.Enabled = enabled;
                    a.OnActivate += (_, _) => run();
                    group.AddAction(a);
                }
                int count = shown.Count;
                Item("Use as Cover", "cover", !isCover, () => Model.UpdateBook(id, x => x.CoverPage = item.Id));
                Item("Move Earlier", "earlier", index > 0, () => { if (Model.Book(id) is { } bk) Model.MovePage(item.Id, id, BookIndex(bk, Model.ShownPages(bk), index - 1)); });
                Item("Move Later", "later", index < count - 1, () =>
                {
                    if (Model.Book(id) is not { } bk) return;
                    var now = Model.ShownPages(bk);
                    // after the next shown page
                    int next = index + 1 < now.Count ? bk.Pages.IndexOf(now[index + 1].Id) : bk.Pages.Count - 1;
                    Model.MovePage(item.Id, id, next);
                });
                Item("Take Out of Book", "out", true, () => Model.TakeOut(item.Id, id));
                tile.InsertActionGroup("tile", group);
                AttachMenu(tile, menuModel);
                tiles.Append(tile);
            }
            empty.Visible = shown.Count == 0;

            all.RemoveAll();
            foreach (var item in Model.Items.Where(i => !i.Hidden || Model.HiddenUnlocked))
            {
                var page = item;
                var thumb = BookArt.Area(34, 44, (cr, w, h) => BookArt.Thumb(cr, w, h, page));
                var name = Ui.Text(page.Name);
                name.Lines = 2;
                name.Ellipsize = Pango.EllipsizeMode.End;
                name.Hexpand = true;
                Widget end;
                if (b.Pages.Contains(page.Id))
                {
                    var check = Image.NewFromIconName("object-select-symbolic");
                    check.AddCssClass("success");
                    check.TooltipText = "In the book";
                    end = check;
                }
                else
                {
                    var add = IconBtn("list-add-symbolic", "Add to the book", () => Model.AddPages(new[] { page.Id }, id));
                    add.AddCssClass("flat");
                    add.AddCssClass("circular");
                    end = add;
                }
                end.Valign = Align.Center;
                var row = HBox(10, thumb, name, end);
                row.MarginTop = 2; row.MarginBottom = 2;
                MakeDraggable(row, page.Id);
                all.Append(row);
            }
        }
        Rebuild();
        bookWatchers.Add(Rebuild);
        dialog.OnClosed += (_, _) => bookWatchers.Remove(Rebuild);

        var header = Adw.HeaderBar.New();
        header.SetShowEndTitleButtons(false);
        var done = Btn("Done", () => dialog.Close(), "suggested-action");
        header.PackEnd(done);
        var body = HBox(0, leftScroll, Separator.New(Orientation.Vertical), right);
        body.Vexpand = true;
        var view = Adw.ToolbarView.New();
        view.AddTopBar(header);
        view.SetContent(VBox(0, body, Separator.New(Orientation.Horizontal), hint));
        dialog.SetChild(view);
        dialog.SetDefaultWidget(done);
        dialog.Present(Window);
    }
}
