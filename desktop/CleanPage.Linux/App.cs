using Gtk;
using static CleanPage.Linux.Ui;

namespace CleanPage.Linux;

public static class App
{
    public static int Run(string[] args)
    {
        var app = Adw.Application.New(Program.AppId, Gio.ApplicationFlags.HandlesOpen);
        MainWindow? window = null;
        app.OnStartup += (_, _) => Styles();
        app.OnActivate += (_, _) =>
        {
            window ??= new MainWindow(app);
            window.Window.Present();
        };
        // photos opened with "Open With > Clean Page" in the file manager
        app.OnOpen += (_, a) =>
        {
            window ??= new MainWindow(app);
            window.Window.Present();
            window.OpenPaths(a.Files.Select(f => f.GetPath()).Where(p => p != null)!);
        };
        return app.RunWithSynchronizationContext(new[] { "clean-page" }.Concat(args).ToArray());
    }

    /// The few touches the standard GNOME styles don't cover.
    static void Styles()
    {
        var css = CssProvider.New();
        css.LoadFromString(@"
            .step-number { background-color: @accent_bg_color; color: @accent_fg_color; border-radius: 999px;
                           font-weight: bold; min-width: 24px; min-height: 24px; }
            .accent { color: @accent_color; }
            .checkerboard { background-color: white;
                            background-image: linear-gradient(45deg, #ccc 25%, transparent 25%, transparent 75%, #ccc 75%),
                                              linear-gradient(45deg, #ccc 25%, transparent 25%, transparent 75%, #ccc 75%);
                            background-size: 16px 16px; background-position: 0 0, 8px 8px; }
            .thumb { border-radius: 6px; }
        " + BookArt.Css());
        StyleContext.AddProviderForDisplay(Gdk.Display.GetDefault()!, css, 600);
    }
}

static partial class AppStyles { }

/// Small helpers that keep the window code readable.
static class Ui
{
    public static Label Text(string s, params string[] classes)
    {
        var l = Label.New(s);
        l.Wrap = true;
        l.Xalign = 0;
        l.MaxWidthChars = 36;           // wrapped text shouldn't ask for more room than it needs
        foreach (var c in classes) l.AddCssClass(c);
        return l;
    }

    public static Box VBox(int spacing, params Widget[] children)
    {
        var b = Box.New(Orientation.Vertical, spacing);
        foreach (var c in children) b.Append(c);
        return b;
    }

    public static Box HBox(int spacing, params Widget[] children)
    {
        var b = Box.New(Orientation.Horizontal, spacing);
        foreach (var c in children) b.Append(c);
        return b;
    }

    public static Button Btn(string label, Action onClick, params string[] classes)
    {
        var b = Button.NewWithLabel(label);
        b.OnClicked += (_, _) => onClick();
        foreach (var c in classes) b.AddCssClass(c);
        return b;
    }

    public static Button IconBtn(string icon, string tooltip, Action onClick)
    {
        var b = Button.NewFromIconName(icon);
        b.TooltipText = tooltip;
        b.OnClicked += (_, _) => onClick();
        return b;
    }

    public static Scale Slider(double min, double max, Action<double> changed)
    {
        var s = Scale.NewWithRange(Orientation.Horizontal, min, max, (max - min) / 100);
        s.DrawValue = false;
        s.Hexpand = true;
        s.GetAdjustment()!.OnValueChanged += (a, _) => changed(a.GetValue());
        return s;
    }

    public static T Margins<T>(T w, int all) where T : Widget
    {
        w.MarginTop = all; w.MarginBottom = all; w.MarginStart = all; w.MarginEnd = all;
        return w;
    }
}

/// The main window. GNOME-style: a photo list on the left, the preview in the middle and the adjustments on the
/// right, following the same layout and wording as the Mac app (macOS/Sources/Views.swift).
public sealed partial class MainWindow
{
    public Adw.ApplicationWindow Window { get; }
    public AppModel Model { get; }
    readonly Adw.Application app;
    readonly Adw.ToastOverlay toasts = Adw.ToastOverlay.New();
    readonly Adw.OverlaySplitView split = Adw.OverlaySplitView.New();
    readonly Stack mainStack = Stack.New();            // "welcome" or "work"
    readonly ListBox list = ListBox.New();
    readonly Label countLabel = Ui.Text("", "dim-label", "caption");
    readonly ImageView imageView;
    readonly Adw.Banner banner = Adw.Banner.New("");
    readonly Label overlayMessage = Ui.Text("", "dim-label");
    readonly Spinner spinner = Spinner.New();
    readonly Inspector inspector;
    readonly Dictionary<Guid, ListBoxRow> rows = new();
    readonly Dictionary<ViewMode, ToggleButton> viewButtons = new();
    Box viewBar = null!, cornerBar = null!;
    Label printLabel = null!;
    Button zoomButton = null!;
    Button rotateButton = null!, shareButton = null!;
    readonly List<System.Action> artistDots = new();      // each artist profile button's reminder dot
    bool namingShown;
    bool updatingList;
    ListBoxRow? hiddenRow, lockRow;
    Button removeAllButton = null!;

    public MainWindow(Adw.Application app)
    {
        this.app = app;
        var sync = SynchronizationContext.Current;
        Model = new AppModel(new LinuxCodec(), action => { if (sync != null) sync.Post(_ => action(), null); else action(); });
        imageView = new ImageView(Model);
        inspector = new Inspector(this);
        // Hidden pages open with the account password (Unlock.cs)
        Model.UnlockMethod = "your account password";
        Model.FileManagerName = "Files";
        Model.Authenticate = (reason, done) => UnlockDialog.Ask(Window!, reason, done);

        Window = Adw.ApplicationWindow.New(app);
        Window.SetTitle("Clean Page");
        Window.SetDefaultSize(1240, 800);
        Window.SetSizeRequest(760, 520);
        Window.SetIconName(Program.AppId);

        split.SetSidebar(BuildSidebar());
        split.SetContent(BuildMainArea());
        split.SetMinSidebarWidth(220);
        split.SetMaxSidebarWidth(320);

        mainStack.AddNamed(BuildWelcome(), "welcome");
        mainStack.AddNamed(split, "work");
        mainStack.TransitionType = StackTransitionType.Crossfade;
        toasts.SetChild(WithBusyCard(mainStack));
        Window.SetContent(toasts);

        AddActions();
        AddDrop(Window);

        Model.Changed += OnModelChanged;
        Window.OnCloseRequest += (_, _) => { Model.Shutdown(); return false; };
        // Hidden locks again when the window is minimised (GTK calls that "suspended")
        Window.OnNotify += (_, a) => { if (a.Pspec.GetName() == "suspended" && Window.Suspended) Model.LockHidden(); };
        // ← and → turn an open book's pages
        var bookKeys = EventControllerKey.New();
        bookKeys.OnKeyPressed += (_, a) => BookKey(a.Keyval);
        Window.AddController(bookKeys);
        RebuildList();
        OnModelChanged(Change.Items | Change.Selection | Change.Preview | Change.Loading | Change.Message | Change.Corners | Change.Zoom | Change.Item | Change.Books | Change.OpenBook);
        Model.CheckForUpdates(Program.Version, "linux");
        Task.Run(Feedback.SendWaitingAsync);                 // feedback saved while offline
    }

    // MARK: layout

    Widget BuildSidebar()
    {
        var header = Adw.HeaderBar.New();
        header.SetTitleWidget(Adw.WindowTitle.New("Photos", ""));
        header.PackStart(IconBtn("list-add-symbolic", "Add photos (Ctrl+O)", ChoosePhotos));

        list.AddCssClass("navigation-sidebar");
        list.SetSelectionMode(SelectionMode.Single);
        list.OnRowSelected += (_, a) =>
        {
            if (updatingList || a.Row == null) return;
            var book = bookRows.FirstOrDefault(b => b.Row == a.Row);
            if (book.Row != null) { Model.OpenBook = book.Id; return; }
            var id = rows.FirstOrDefault(kv => kv.Value == a.Row).Key;
            if (id != Guid.Empty) Model.ShowPage(id);
        };
        // the Hidden section's rows: "Hidden" (locked) opens it, "Lock Hidden" closes it
        list.OnRowActivated += (_, a) =>
        {
            if (a.Row == hiddenRow) Model.OpenHidden();
            else if (a.Row == lockRow) Model.LockHidden();
            else if (a.Row == newBookRow) NewBook();
        };
        var keys = EventControllerKey.New();
        keys.OnKeyPressed += (_, a) =>
        {
            if (a.Keyval == Gdk.Constants.KEY_Delete || a.Keyval == Gdk.Constants.KEY_BackSpace) { Model.RequestRemoveSelected(); return true; }
            return false;
        };
        list.AddController(keys);
        var scroller = ScrolledWindow.New();
        scroller.SetPolicy(PolicyType.Never, PolicyType.Automatic);
        scroller.SetChild(list);
        scroller.Vexpand = true;

        var removeAll = removeAllButton = Btn("Remove All", () => Model.RequestRemoveAll(), "flat");
        removeAll.TooltipText = "Clear the list. Your photo files are not deleted.";
        countLabel.Hexpand = true;
        var bottom = HBox(6, countLabel, removeAll);
        Margins(bottom, 6);
        bottom.MarginStart = 12;

        var view = Adw.ToolbarView.New();
        view.AddTopBar(header);
        view.SetContent(scroller);
        view.AddBottomBar(bottom);
        return view;
    }

    /// The button that shows and hides the sidebar (one in each main area's header bar).
    ToggleButton SidebarToggle()
    {
        var sidebarToggle = ToggleButton.New();
        sidebarToggle.IconName = "sidebar-show-symbolic";
        sidebarToggle.TooltipText = "Show the photo list";
        sidebarToggle.Active = true;
        sidebarToggle.OnToggled += (b, _) => { if (split.GetShowSidebar() != b.Active) split.SetShowSidebar(b.Active); };
        split.OnNotify += (_, a) => { if (a.Pspec.GetName() == "show-sidebar") sidebarToggle.Active = split.GetShowSidebar(); };
        return sidebarToggle;
    }

    Widget BuildContent()
    {
        var header = Adw.HeaderBar.New();
        header.PackStart(SidebarToggle());

        // Cleaned / Instagram 3:4 / Print / Transparent / Original
        viewBar = Box.New(Orientation.Horizontal, 0);
        viewBar.AddCssClass("linked");
        ToggleButton? first = null;
        foreach (var mode in ViewModes.All)
        {
            var b = ToggleButton.NewWithLabel(mode.Title());
            if (first == null) first = b; else b.SetGroup(first);
            var m = mode;
            b.OnToggled += (t, _) => { if (t.Active) Model.ViewMode = m; };
            viewButtons[mode] = b;
            viewBar.Append(b);
        }
        header.SetTitleWidget(viewBar);

        header.PackEnd(MainMenuButton());
        header.PackEnd(ArtistButton());
        rotateButton = IconBtn("object-rotate-left-symbolic", "Rotate the photo a quarter turn counter-clockwise (Ctrl+R)", () => Model.RotateSelected());
        header.PackEnd(rotateButton);
        // Share / Export, with the share symbol
        shareButton = Button.New();
        var shareContent = Adw.ButtonContent.New();
        shareContent.SetIconName("send-to-symbolic");
        shareContent.SetLabel("Share / Export");
        shareButton.SetChild(shareContent);
        shareButton.TooltipText = "Share or export this page (Ctrl+E)";
        shareButton.OnClicked += (_, _) => ShowShare();
        header.PackEnd(shareButton);

        // the preview, with a spinner or a message on top when there is nothing to show
        var overlay = Overlay.New();
        overlay.SetChild(imageView.Widget);
        spinner.Halign = Align.Center; spinner.Valign = Align.Center;
        spinner.SetSizeRequest(32, 32);
        overlay.AddOverlay(spinner);
        overlayMessage.Halign = Align.Center; overlayMessage.Valign = Align.Center;
        overlayMessage.Justify = Justification.Center;
        overlayMessage.MaxWidthChars = 50;
        overlay.AddOverlay(overlayMessage);
        overlay.AddCssClass("view");
        overlay.Hexpand = true;

        // under the preview: zoom controls and the print size; while adjusting corners, the instructions
        printLabel = Ui.Text("", "dim-label");
        printLabel.Hexpand = true;
        zoomButton = Btn("Fit", () => Model.ZoomToFit());
        zoomButton.TooltipText = "Zoom to fit (Ctrl+0)";
        zoomButton.SetSizeRequest(64, -1);
        var zoomBox = HBox(0, IconBtn("zoom-out-symbolic", "Zoom out (Ctrl+−)", () => Model.ZoomOut()), zoomButton,
                              IconBtn("zoom-in-symbolic", "Zoom in (Ctrl++)", () => Model.ZoomIn()));
        zoomBox.AddCssClass("linked");
        var cornerText = Ui.Text("Drag the four dots to the corners of the page. Zoom in to place them exactly.", "dim-label");
        cornerText.Hexpand = true;
        cornerText.MaxWidthChars = 60;
        var cancel = Btn("Cancel", () => Model.CancelCorners());
        var done = Btn("Done", () => Model.CommitCorners(), "suggested-action");
        cancel.Valign = Align.Center;
        done.Valign = Align.Center;
        zoomBox.Valign = Align.Center;
        cornerBar = HBox(8, cornerText, cancel, done);
        cornerBar.Hexpand = true;
        cornerBar.Visible = false;
        var bottomBar = HBox(8, printLabel, cornerBar, zoomBox);
        Margins(bottomBar, 6);
        bottomBar.MarginStart = 12;

        var previewColumn = VBox(0, overlay, Separator.New(Orientation.Horizontal), bottomBar);
        previewColumn.Hexpand = true;

        var inspectorScroll = ScrolledWindow.New();
        inspectorScroll.SetPolicy(PolicyType.Never, PolicyType.Automatic);
        inspectorScroll.SetChild(inspector.Widget);
        inspectorScroll.SetSizeRequest(360, -1);
        inspectorScroll.Hexpand = false;
        // Scrolling over the inspector always scrolls it: without this, a slider under the pointer would catch the
        // scroll and change the photo's settings.
        var inspectorWheel = EventControllerScroll.New(EventControllerScrollFlags.Vertical);
        inspectorWheel.SetPropagationPhase(PropagationPhase.Capture);
        inspectorWheel.OnScroll += (c, a) =>
        {
            var adj = inspectorScroll.GetVadjustment()!;
            double step = c.GetUnit() == Gdk.ScrollUnit.Wheel ? 60 : 1;
            adj.SetValue(Math.Clamp(adj.GetValue() + a.Dy * step, adj.GetLower(), adj.GetUpper() - adj.GetPageSize()));
            return true;
        };
        inspectorScroll.AddController(inspectorWheel);

        var body = HBox(0, previewColumn, Separator.New(Orientation.Vertical), inspectorScroll);

        banner.SetButtonLabel("Download");
        banner.OnButtonClicked += (_, _) => { if (Model.AvailableUpdate is { } u) OpenUri(u.DownloadPage); };

        var view = Adw.ToolbarView.New();
        view.AddTopBar(header);
        view.AddTopBar(banner);
        view.SetContent(body);
        return view;
    }

    MenuButton MainMenuButton()
    {
        var menu = Gio.Menu.New();
        var section1 = Gio.Menu.New();
        section1.Append("Add Photos…", "win.add");
        section1.Append("Rotate", "win.rotate");
        section1.Append("Share / Export…", "win.share");
        section1.Append("Artist Profile…", "win.artist");
        menu.AppendSection(null, section1);
        var books = Gio.Menu.New();
        books.Append("New Book", "win.new-book");
        books.Append("Open Book File…", "win.open-book");
        books.Append("Send Book…", "win.send-book");
        menu.AppendSection(null, books);
        var section2 = Gio.Menu.New();
        section2.Append("Zoom In", "win.zoom-in");
        section2.Append("Zoom Out", "win.zoom-out");
        section2.Append("Zoom to Fit", "win.zoom-fit");
        menu.AppendSection(null, section2);
        var section3 = Gio.Menu.New();
        section3.Append("How to Use Clean Page", "win.guide");
        section3.Append("Check for Updates", "win.updates");
        section3.Append("Send Feedback…", "win.feedback");
        section3.Append("Report a Problem with This Page…", "win.report");
        section3.Append("About Clean Page", "win.about");
        menu.AppendSection(null, section3);
        var menuButton = MenuButton.New();
        menuButton.IconName = "open-menu-symbolic";
        menuButton.TooltipText = "Main menu";
        menuButton.SetMenuModel(menu);
        menuButton.Primary = true;
        return menuButton;
    }

    /// The welcome screen with its own header bar (no photo list yet).
    Widget BuildWelcome()
    {
        var header = Adw.HeaderBar.New();
        header.PackStart(IconBtn("list-add-symbolic", "Add photos (Ctrl+O)", ChoosePhotos));
        header.PackEnd(MainMenuButton());
        header.PackEnd(ArtistButton());
        var view = Adw.ToolbarView.New();
        view.AddTopBar(header);
        view.SetContent(new Welcome(this, false).Widget);
        return view;
    }

    void AddActions()
    {
        void Action(string name, System.Action run, params string[] accels)
        {
            var a = Gio.SimpleAction.New(name, null);
            a.OnActivate += (_, _) => run();
            Window.AddAction(a);
            if (accels.Length > 0) app.SetAccelsForAction("win." + name, accels);
        }
        Action("add", ChoosePhotos, "<Control>o");
        Action("rotate", () => Model.RotateSelected(), "<Control>r");
        Action("share", ShowShare, "<Control>e");
        Action("zoom-in", () => Model.ZoomIn(), "<Control>plus", "<Control>equal");
        Action("zoom-out", () => Model.ZoomOut(), "<Control>minus");
        Action("zoom-fit", () => Model.ZoomToFit(), "<Control>0");
        Action("guide", ShowGuide, "F1");
        Action("updates", () => Model.CheckForUpdates(Program.Version, "linux", userAsked: true));
        Action("feedback", () => new FeedbackDialog(Window, Model, null));
        Action("report", () => new FeedbackDialog(Window, Model, Model.SelectedItem));
        Action("artist", () => new ArtistDialog(Window, Model, null));
        Action("about", ShowAbout);
        AddBookActions((name, run, accels) => Action(name, run, accels));
        Action("close", () => Window.Close(), "<Control>w");
        app.SetAccelsForAction("app.quit", new[] { "<Control>q" });
        var quit = Gio.SimpleAction.New("quit", null);
        quit.OnActivate += (_, _) => { Model.Shutdown(); app.Quit(); };
        app.AddAction(quit);
    }

    /// Photos and folders dropped anywhere on the window.
    void AddDrop(Widget target)
    {
        var drop = DropTarget.New(Gdk.FileList.GetGType(), Gdk.DragAction.Copy);
        drop.OnDrop += (_, a) =>
        {
            try
            {
                if (a.Value.GetBoxed(Gdk.FileList.GetGType()) is IntPtr ptr && ptr != IntPtr.Zero)
                {
                    var files = FileListPaths(ptr);
                    OpenPaths(files);
                    return true;
                }
            }
            catch (Exception e) { Console.Error.WriteLine(e); }
            return false;
        };
        target.AddController(drop);
    }

    [System.Runtime.InteropServices.DllImport("libgtk-4.so.1")]
    static extern IntPtr gdk_file_list_get_files(IntPtr list);
    [System.Runtime.InteropServices.DllImport("libgio-2.0.so.0")]
    static extern IntPtr g_file_get_path(IntPtr file);
    [System.Runtime.InteropServices.DllImport("libglib-2.0.so.0")]
    static extern void g_slist_free(IntPtr list);
    [System.Runtime.InteropServices.DllImport("libglib-2.0.so.0")]
    static extern void g_free(IntPtr p);

    /// The paths in a GdkFileList (read directly, as GirCore has no wrapper for its file list yet).
    static List<string> FileListPaths(IntPtr fileList)
    {
        var paths = new List<string>();
        IntPtr head = gdk_file_list_get_files(fileList);
        for (IntPtr node = head; node != IntPtr.Zero; node = System.Runtime.InteropServices.Marshal.ReadIntPtr(node, IntPtr.Size))
        {
            IntPtr file = System.Runtime.InteropServices.Marshal.ReadIntPtr(node);
            IntPtr p = g_file_get_path(file);
            if (p != IntPtr.Zero)
            {
                var s = System.Runtime.InteropServices.Marshal.PtrToStringUTF8(p);
                g_free(p);
                if (s != null) paths.Add(s);
            }
        }
        g_slist_free(head);
        return paths;
    }

    // MARK: reacting to the model

    /// The artist profile button. A dot shows while it isn't set up, or once a year when it is time to check it is
    /// still right (user, Dec 20).
    Widget ArtistButton()
    {
        var b = Button.NewFromIconName("avatar-default-symbolic");
        b.OnClicked += (_, _) => new ArtistDialog(Window, Model, null);
        var dot = Label.New("●");
        dot.AddCssClass("warning");
        dot.AddCssClass("caption");
        dot.Halign = Align.End;
        dot.Valign = Align.Start;
        dot.CanTarget = false;
        var overlay = Overlay.New();
        overlay.SetChild(b);
        overlay.AddOverlay(dot);
        void Update()
        {
            bool attention = Model.ArtistNeedsAttention;
            dot.Visible = attention;
            b.TooltipText = !attention ? "Artist profile: your name in shared pictures"
                : Model.Prefs.ArtistName.Length == 0 ? "Artist profile: not set up yet. Your name goes into shared pictures."
                : "Artist profile: time to check it's still right";
        }
        artistDots.Add(Update);
        Update();
        return overlay;
    }

    void OnModelChanged(Change c)
    {
        if ((c & Change.Preferences) != 0) foreach (var u in artistDots) u();
        if ((c & (Change.Items | Change.Books | Change.Hidden)) != 0) RebuildList();
        else if ((c & Change.Rows) != 0) foreach (var b in bookRows) RedrawCover(b.Row);
        if ((c & (Change.Rows | Change.Item)) != 0) UpdateRows();
        if ((c & (Change.Items | Change.Selection | Change.Books | Change.OpenBook | Change.Hidden)) != 0) SelectRow();
        OnBooksChanged(c);
        if ((c & Change.Removal) != 0 && Model.PendingRemoval != null) ConfirmRemoval();
        if ((c & Change.HideReminder) != 0) ShowHideReminder();
        if ((c & Change.Update) != 0) UpdateBanner();
        if ((c & Change.Naming) != 0 && Model.Naming != null && !namingShown)
        {
            namingShown = true;
            GLib.Functions.IdleAdd(GLib.Constants.PRIORITY_DEFAULT_IDLE, () => { ShowNaming(); return false; });
        }
        shareButton.Sensitive = Model.SelectedItem != null && !Model.EditingCorners;
        mainStack.SetVisibleChildName(Model.Items.Count == 0 && Model.Books.Count == 0 ? "welcome" : "work");
        // with books but no pages (only books shared with you), show a book rather than an empty page
        if (Model.Items.Count == 0 && Model.OpenBook == null && Model.Books.Count > 0)
        {
            var first = Model.Books[0].Id;
            GLib.Functions.IdleAdd(GLib.Constants.PRIORITY_DEFAULT_IDLE, () => { if (Model.Items.Count == 0 && Model.OpenBook == null && Model.Book(first) != null) Model.OpenBook = first; return false; });
        }

        bool editing = Model.EditingCorners;
        viewBar.Sensitive = !editing;
        cornerBar.Visible = editing;
        printLabel.Visible = !editing;
        rotateButton.Sensitive = !Model.IsLoading && Model.SelectedItem != null && !editing;
        if (viewButtons.TryGetValue(Model.ViewMode, out var vb) && !vb.Active) vb.Active = true;
        spinner.Visible = Model.IsLoading;
        spinner.Spinning = Model.IsLoading;
        overlayMessage.SetText(Model.IsLoading || Model.Preview != null ? "" : Model.Message);
        printLabel.SetText(Model.ViewMode == ViewMode.Print && !editing ? Model.PrintShortLabel : "");
        zoomButton.SetLabel(Model.ZoomLabel);
        imageView.Refresh();
        inspector.Update(c);
    }

    void RebuildList()
    {
        updatingList = true;
        list.RemoveAll();
        rows.Clear();
        hiddenRow = lockRow = newBookRow = null;
        AddBookRows();
        void AddPage(PhotoItem item)
        {
            var row = ListBoxRow.New();
            row.SetChild(BuildRow(item));
            rows[item.Id] = row;
            list.Append(row);
        }
        var visible = Model.VisibleItems;
        foreach (var item in visible) AddPage(item);
        // Hidden pages (Dec 29): a section at the end, locked until the account password opens it
        var hidden = Model.HiddenItems;
        if (hidden.Count > 0)
        {
            var heading = Ui.Text("Hidden", "heading", "dim-label");
            heading.MarginTop = 14; heading.MarginStart = 6; heading.MarginBottom = 2;
            var headingRow = ListBoxRow.New();
            headingRow.SetChild(heading);
            headingRow.SetSelectable(false);
            headingRow.SetActivatable(false);
            list.Append(headingRow);
            if (Model.HiddenUnlocked)
            {
                foreach (var item in hidden) AddPage(item);
                lockRow = ActionRow("changes-prevent-symbolic", "Lock Hidden", null, "Hide these pages again");
                list.Append(lockRow);
            }
            else
            {
                hiddenRow = ActionRow("view-conceal-symbolic", "Hidden", "changes-prevent-symbolic", "Opens with " + Model.UnlockMethod);
                list.Append(hiddenRow);
            }
        }
        countLabel.SetText(visible.Count == 1 ? "1 photo" : $"{visible.Count} photos");
        removeAllButton.Sensitive = visible.Count > 0;
        updatingList = false;
    }

    /// A row in the list that does something when clicked, rather than showing a page.
    static ListBoxRow ActionRow(string icon, string title, string? trailingIcon, string tooltip)
    {
        var image = Image.NewFromIconName(icon);
        var label = Ui.Text(title);
        label.Hexpand = true;
        var box = HBox(10, image, label);
        if (trailingIcon != null)
        {
            var t = Image.NewFromIconName(trailingIcon);
            t.AddCssClass("dim-label");
            box.Append(t);
        }
        box.MarginTop = 8; box.MarginBottom = 8; box.MarginStart = 6; box.MarginEnd = 6;
        var row = ListBoxRow.New();
        row.SetChild(box);
        row.SetSelectable(false);
        row.SetActivatable(true);
        row.TooltipText = tooltip;
        return row;
    }

    void ShowHideReminder()
    {
        var dialog = Adw.AlertDialog.New(Model.HideReminderTitle, Model.HideReminderText);
        dialog.AddResponse("ok", "OK");
        dialog.Present(Window);
    }

    Widget BuildRow(PhotoItem item)
    {
        var pic = Picture.New();
        pic.SetSizeRequest(44, 44);
        pic.ContentFit = ContentFit.Cover;
        pic.AddCssClass("card");
        pic.Overflow = Overflow.Hidden;
        pic.CanShrink = true;
        if (item.Thumbnail is { } t) pic.SetPaintable(Texture(SquareThumb(t.Rotated(item.Rotation))));
        var name = Ui.Text(item.Name);
        name.Lines = 2;
        name.Ellipsize = Pango.EllipsizeMode.End;
        var status = Ui.Text(item.Missing ? "Photo not found" : item.Status switch
        {
            PhotoItem.State.Exported => "✓ Saved",
            PhotoItem.State.Failed => "Couldn't save",
            _ => "",
        }, "caption");
        status.AddCssClass(item.Status == PhotoItem.State.Exported ? "success" : item.Status == PhotoItem.State.Failed ? "warning" : "dim-label");
        status.Visible = status.GetText().Length > 0;
        var texts = VBox(2, name, status);
        texts.Valign = Align.Center;
        texts.Hexpand = true;
        var remove = IconBtn("window-close-symbolic", "Remove from the list. The photo file is not deleted.", () => Model.RequestRemove(item.Id));
        remove.AddCssClass("flat");
        remove.AddCssClass("circular");
        remove.Valign = Align.Center;
        remove.Opacity = 0;
        var box = HBox(10, pic, texts, remove);
        box.MarginTop = 4; box.MarginBottom = 4;
        var hover = EventControllerMotion.New();
        hover.OnEnter += (_, _) => remove.Opacity = 1;
        hover.OnLeave += (_, _) => remove.Opacity = 0;
        box.AddController(hover);
        // right-click menu
        var menuModel = Gio.Menu.New();
        var group = Gio.SimpleActionGroup.New();
        menuModel.Append("Share / Export…", "row.share");
        AddToBookMenu(menuModel, group, item);
        menuModel.Append(item.Hidden ? "Unhide" : "Hide", "row.hide");
        menuModel.Append("Remove from List", "row.remove");
        var popover = PopoverMenu.NewFromModel(menuModel);
        popover.SetParent(box);
        popover.HasArrow = false;
        var removeAction = Gio.SimpleAction.New("remove", null);
        removeAction.OnActivate += (_, _) => Model.RequestRemove(item.Id);
        group.AddAction(removeAction);
        var shareAction = Gio.SimpleAction.New("share", null);
        shareAction.OnActivate += (_, _) => { Model.ShowPage(item.Id); ShowShare(); };
        group.AddAction(shareAction);
        var hideAction = Gio.SimpleAction.New("hide", null);
        hideAction.OnActivate += (_, _) => Model.SetHidden(item.Id, !item.Hidden);
        group.AddAction(hideAction);
        box.InsertActionGroup("row", group);
        var right = GestureClick.New();
        right.Button = 3;
        right.OnPressed += (_, a) =>
        {
            popover.SetPointingTo(new Gdk.Rectangle { X = (int)a.X, Y = (int)a.Y, Width = 1, Height = 1 });
            popover.Popup();
        };
        box.AddController(right);
        MakeDraggable(box, item.Id);
        return box;
    }

    void UpdateRows()
    {
        foreach (var item in Model.Items)
            if (rows.TryGetValue(item.Id, out var row)) row.SetChild(BuildRow(item));
    }

    void SelectRow()
    {
        updatingList = true;
        if (Model.OpenBook is Guid book && bookRows.FirstOrDefault(b => b.Id == book && b.Shared == Model.Book(book)?.IsShared).Row is { } bookRow) list.SelectRow(bookRow);
        else if (Model.OpenBook == null && Model.Selection is Guid id && rows.TryGetValue(id, out var row)) list.SelectRow(row);
        else list.UnselectAll();
        updatingList = false;
    }

    /// The middle square of a thumbnail, 88 px (44 points on a sharp screen).
    static PixelBuffer SquareThumb(PixelBuffer t)
    {
        int side = Math.Min(t.Width, t.Height);
        return t.Crop((t.Width - side) / 2, (t.Height - side) / 2, side, side).Resized(88, 88);
    }

    public static Gdk.Texture Texture(PixelBuffer b)
    {
        var bytes = GLib.Bytes.New(b.Data);
        return Gdk.MemoryTexture.New(b.Width, b.Height, Gdk.MemoryFormat.R8g8b8a8, bytes, (nuint)b.Stride);
    }

    // MARK: dialogs and windows

    public void ChoosePhotos()
    {
        var dialog = FileDialog.New();
        dialog.SetTitle("Choose photos of your artwork");
        var filter = FileFilter.New();
        filter.SetName("Photos");
        foreach (var e in Model.Codec.Extensions) { filter.AddSuffix(e); }
        var filters = Gio.ListStore.New(FileFilter.GetGType());
        filters.Append(filter);
        dialog.SetFilters(filters);
        dialog.SetDefaultFilter(filter);
        OpenFiles(dialog);
    }

    async void OpenFiles(FileDialog dialog)
    {
        try
        {
            var model = await dialog.OpenMultipleAsync(Window);
            if (model == null) return;
            var paths = new List<string>();
            for (uint i = 0; i < model.GetNItems(); i++)
                if (model.GetObject(i) is Gio.File f && f.GetPath() is { } p) paths.Add(p);
            Model.Add(paths);
        }
        catch (GLib.GException) { /* cancelled */ }
    }

    public async void ChooseFolder()
    {
        var dialog = FileDialog.New();
        dialog.SetTitle("Choose where to save");
        dialog.SetAcceptLabel("Choose");
        try
        {
            var f = await dialog.SelectFolderAsync(Window);
            if (f?.GetPath() is { } p) Model.SetSaveFolder(p);
        }
        catch (GLib.GException) { }
    }

    /// Asks about each newly imported photo in turn (NamingDialog), showing it in the window behind meanwhile.
    void ShowNaming()
    {
        if (Model.Naming is not { } item) { namingShown = false; return; }
        Model.ShowPage(item.Id);
        _ = new NamingDialog(this, item, () =>
            GLib.Functions.IdleAdd(GLib.Constants.PRIORITY_DEFAULT_IDLE, () => { ShowNaming(); return false; }));
    }

    public void ShowShare()
    {
        if (Model.SelectedItem == null || Model.EditingCorners) return;
        _ = new ShareDialog(this);
    }

    void ConfirmRemoval()
    {
        var request = Model.PendingRemoval;
        var dialog = Adw.AlertDialog.New(Model.RemovalTitle, Model.RemovalMessage);
        dialog.AddResponse("cancel", "Cancel");
        dialog.AddResponse("remove", "Remove");
        dialog.SetResponseAppearance("remove", Adw.ResponseAppearance.Destructive);
        dialog.SetDefaultResponse("cancel");
        dialog.SetCloseResponse("cancel");
        dialog.OnResponse += (_, a) =>
        {
            if (a.Response == "remove") Model.ConfirmRemoval(request); else Model.CancelRemoval();
        };
        dialog.Present(Window);
    }

    void UpdateBanner()
    {
        if (Model.AvailableUpdate is { } u)
        {
            banner.SetTitle($"Clean Page {u.Version} is available.");
            banner.SetRevealed(true);
        }
        else banner.SetRevealed(false);
    }

    public void OpenUri(string uri)
    {
        var l = UriLauncher.New(uri);
        _ = l.LaunchAsync(Window);
    }

    public void OpenFolder(string path) => OpenUri(new Uri(path).AbsoluteUri);

    public void ShowToast(string text, string? button = null, System.Action? onButton = null)
    {
        var t = Adw.Toast.New(text);
        if (button != null && onButton != null)
        {
            t.SetButtonLabel(button);
            t.OnButtonClicked += (_, _) => onButton();
        }
        toasts.AddToast(t);
    }

    void ShowGuide()
    {
        var dialog = Adw.Dialog.New();
        dialog.SetTitle("How to Use Clean Page");
        dialog.SetContentWidth(760);
        dialog.SetContentHeight(700);
        var view = Adw.ToolbarView.New();
        view.AddTopBar(Adw.HeaderBar.New());
        view.SetContent(new Welcome(this, true, () => dialog.Close()).Widget);
        dialog.SetChild(view);
        dialog.Present(Window);
    }

    void ShowAbout()
    {
        var about = Adw.AboutDialog.New();
        about.SetApplicationName("Clean Page");
        about.SetApplicationIcon(Program.AppId);
        about.SetVersion(Program.Version);
        about.SetDeveloperName("Joaquin del Canto");
        about.SetComments("Turns phone photos of your drawings into clean, bright images, ready to share or print. Works offline: your photos never leave this computer.");
        about.SetWebsite("https://github.com/joaquindelcanto/clean-page");
        about.SetIssueUrl("https://github.com/joaquindelcanto/clean-page/issues");
        about.Present(Window);
    }
}
