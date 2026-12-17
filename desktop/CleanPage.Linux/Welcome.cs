using Gtk;
using static CleanPage.Linux.Ui;

namespace CleanPage.Linux;

/// The guide shown when the photo list is empty, and from the menu's How to Use Clean Page.
/// Same content as macOS/Sources/Welcome.swift.
public sealed class Welcome
{
    public Widget Widget { get; }

    public static string Resource(string name) => System.IO.Path.Combine(AppContext.BaseDirectory, "Resources", name);

    public Welcome(MainWindow win, bool inDialog, Action? close = null)
    {
        // header: icon, name and what it does
        var icon = Image.NewFromFile(Resource("clean-page.png"));
        icon.PixelSize = 56;
        var title = Label.New("Clean Page");
        title.AddCssClass("title-1");
        var header = HBox(12, icon, title);
        header.Halign = Align.Center;
        var purpose = Label.New("Turns phone photos of your drawings into clean, bright images, ready to share or print.");
        purpose.Wrap = true;
        purpose.Justify = Justification.Center;
        purpose.AddCssClass("title-4");
        purpose.AddCssClass("dim-label");

        // one of the artist's own pieces, as photographed and as Clean Page saves it
        var arrow = Image.NewFromIconName("go-next-symbolic");
        arrow.PixelSize = 24;
        arrow.AddCssClass("accent");
        var beforeAfter = HBox(18, Picture("welcome-before.jpg", "Your photo"), arrow, Picture("welcome-after.jpg", "After Clean Page"));
        beforeAfter.Halign = Align.Center;

        var steps = HBox(22,
            Step(1, "Add photos", "Drop photos or a whole folder here, or click Choose Photos."),
            Step(2, "Check each one", "The page is straightened, whitened and framed for you. Fine-tune anything on the right."),
            Step(3, "Share / Export", "Share / Export sends the clean copies to Pictures › Clean Page or another folder. Your own photo files are never changed."));
        steps.Homogeneous = true;

        var choose = Btn("Choose Photos…", () => { close?.Invoke(); win.ChoosePhotos(); }, "suggested-action", "pill");
        var actions = HBox(12, choose);
        if (inDialog) actions.Append(Btn("Done", () => close?.Invoke(), "pill"));
        actions.Halign = Align.Center;
        var actionBox = VBox(8, actions);
        if (!inDialog)
        {
            var hint = Label.New("or drop them anywhere in this window");
            hint.AddCssClass("dim-label");
            actionBox.Append(hint);
        }

        var tipsTitle = Ui.Text("For the best results", "heading");
        var grid = Grid.New();
        grid.RowSpacing = 8;
        grid.ColumnSpacing = 24;
        grid.ColumnHomogeneous = true;
        grid.Attach(Tip("weather-clear-symbolic", "Shoot in soft, even daylight, without flash."), 0, 0, 1, 1);
        grid.Attach(Tip("camera-photo-symbolic", "Hold the phone straight above the page."), 1, 0, 1, 1);
        grid.Attach(Tip("zoom-fit-best-symbolic", "Fit the whole page in the frame."), 0, 1, 1, 1);
        grid.Attach(Tip("x-office-document-symbolic", "Lay the page flat on a darker surface."), 1, 1, 1, 1);
        var tips = VBox(10, tipsTitle, grid);
        Margins(tips, 16);
        var tipsCard = VBox(0, tips);
        tipsCard.AddCssClass("card");

        var lockIcon = Image.NewFromIconName("changes-prevent-symbolic");
        var offline = HBox(6, lockIcon, Ui.Text("Works offline. Your photos never leave this computer.", "dim-label", "caption"));
        offline.Halign = Align.Center;

        var content = VBox(26, VBox(8, header, purpose), beforeAfter, steps, actionBox, tipsCard, offline);
        var clamp = Adw.Clamp.New();
        clamp.SetMaximumSize(680);
        clamp.SetChild(content);
        Margins(clamp, 28);
        clamp.Valign = Align.Center;

        var scroller = ScrolledWindow.New();
        scroller.SetPolicy(PolicyType.Never, PolicyType.Automatic);
        scroller.SetChild(clamp);
        scroller.Vexpand = true;
        Widget = scroller;
    }

    static Widget Picture(string file, string caption)
    {
        var pic = Gtk.Picture.NewForFilename(Resource(file));
        pic.SetSizeRequest(-1, 210);
        pic.ContentFit = ContentFit.Contain;
        pic.CanShrink = true;
        pic.HeightRequest = 210;
        pic.AddCssClass("card");
        pic.Overflow = Overflow.Hidden;
        var label = Label.New(caption);
        label.AddCssClass("dim-label");
        return VBox(8, pic, label);
    }

    static Widget Step(int number, string title, string text)
    {
        var n = Label.New(number.ToString());
        n.AddCssClass("step-number");
        n.SetSizeRequest(24, 24);
        var t = Label.New(title);
        t.AddCssClass("heading");
        var head = HBox(8, n, t);
        var body = Ui.Text(text, "dim-label");
        return VBox(6, head, body);
    }

    static Widget Tip(string icon, string text)
    {
        var i = Image.NewFromIconName(icon);
        i.AddCssClass("accent");
        var l = Ui.Text(text);
        l.Hexpand = true;
        return HBox(8, i, l);
    }
}
