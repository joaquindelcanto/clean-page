using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using static CleanPage.Windows.Ui;

namespace CleanPage.Windows;

/// The main window, in the Windows 11 style: a photo list on the left, the preview in the middle and the
/// adjustments on the right, with the same layout and wording as the Mac app (macOS/Sources/Views.swift).
/// Books (the list's top part, and an open book in place of the preview) are in Books.cs.
public sealed partial class MainWindow : Window
{
    public AppModel Model { get; }
    readonly ImageCanvas canvas;
    readonly Inspector inspector;
    readonly ListBox list = new() { BorderThickness = new Thickness(0), Background = Brushes.Transparent, HorizontalContentAlignment = HorizontalAlignment.Stretch };
    readonly TextBlock countText = Text("", 12, true);
    readonly ContentControl body = new();
    Button shareButton = null!;
    readonly List<Action> artistDots = new();      // each artist profile button's reminder dot
    bool namingShown;
    readonly Grid workArea = new();
    readonly FrameworkElement welcome;
    readonly Border banner = new() { Visibility = Visibility.Collapsed, Padding = new Thickness(16, 8, 12, 8) };
    readonly TextBlock bannerText = Text("");
    readonly TextBlock overlayText = Text("", 14, true);
    readonly ProgressBar busy = new() { IsIndeterminate = true, Width = 160, Visibility = Visibility.Collapsed };
    readonly Dictionary<ViewMode, ToggleButton> viewButtons = new();
    readonly DockPanel sidebar;
    readonly ScrollViewer inspectorScroll;
    readonly WrapPanel viewBar = new() { Orientation = Orientation.Horizontal };   // wraps to two lines in a narrow window
    readonly TextBlock printLabel = Text("", 13, true);
    readonly StackPanel cornerBar;
    readonly Button zoomButton;
    readonly Button rotateButton;
    readonly Dictionary<Guid, ListBoxItem> rows = new();
    bool updatingList;
    Button removeAllButton = null!;

    public MainWindow()
    {
        Model = new AppModel(new WindowsCodec(), a => Dispatcher.BeginInvoke(a));
        canvas = new ImageCanvas(Model);
        inspector = new Inspector(this);
        // Hidden pages open with Windows Hello or the Windows password (Unlock.cs)
        Model.UnlockMethod = "Windows Hello or your Windows password";
        Model.FileManagerName = "File Explorer";
        Model.Authenticate = (reason, done) => Unlock.Ask(this, reason, done);
        Title = "Clean Page";
        // Fit smaller screens (and scaled-up displays) instead of opening partly off screen.
        var screen = SystemParameters.WorkArea;
        Width = Math.Min(1280, screen.Width - 32); Height = Math.Min(820, screen.Height - 32);
        MinWidth = Math.Min(900, Width); MinHeight = Math.Min(560, Height);
        if (screen.Width < 1100 || screen.Height < 700) WindowState = WindowState.Maximized;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        try { Icon = new BitmapImage(new Uri("pack://application:,,,/Resources/clean-page.png")); } catch { }
        AllowDrop = true;
        Drop += (_, e) =>
        {
            if (e.Data.GetData(DataFormats.FileDrop) is string[] files) OpenPaths(files);
        };
        DragOver += (_, e) => { e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None; e.Handled = true; };

        // ---- the photo list ----
        var addButton = IconBtn(Glyph.Add, "Add photos (Ctrl+O)", ChoosePhotos);
        var listHeader = new DockPanel { Margin = new Thickness(16, 12, 12, 8) };
        DockPanel.SetDock(addButton, Dock.Right);
        listHeader.Children.Add(addButton);
        listHeader.Children.Add(new TextBlock { Text = "Photos", FontSize = 20, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center });
        list.SelectionChanged += (_, _) =>
        {
            if (updatingList || list.SelectedItem is not ListBoxItem li) return;
            if (li.Tag is BookTag book) Model.OpenBook = book.Id;
            else if (li.Tag is Guid id) Model.ShowPage(id);
        };
        list.KeyDown += (_, e) => { if (e.Key == Key.Delete || e.Key == Key.Back) { Model.RequestRemoveSelected(); e.Handled = true; } };
        ScrollViewer.SetHorizontalScrollBarVisibility(list, ScrollBarVisibility.Disabled);
        var removeAll = removeAllButton = Btn("Remove All", () => Model.RequestRemoveAll(), tooltip: "Clear the list. Your photo files are not deleted.");
        var listFooter = new DockPanel { Margin = new Thickness(16, 6, 12, 10) };
        DockPanel.SetDock(removeAll, Dock.Right);
        listFooter.Children.Add(removeAll);
        countText.VerticalAlignment = VerticalAlignment.Center;
        listFooter.Children.Add(countText);
        sidebar = new DockPanel { Width = 270 };
        DockPanel.SetDock(listHeader, Dock.Top);
        DockPanel.SetDock(listFooter, Dock.Bottom);
        sidebar.Children.Add(listHeader);
        sidebar.Children.Add(listFooter);
        sidebar.Children.Add(list);

        // ---- the preview ----
        ToggleButton? previous = null;
        foreach (var mode in ViewModes.All)
        {
            var m = mode;
            var b = new ToggleButton { Content = mode.Title(), Padding = new Thickness(12, 5, 12, 6), Margin = new Thickness(previous == null ? 0 : 2, 0, 0, 2) };
            b.Click += (_, _) => { Model.ViewMode = m; UpdateViewButtons(); };
            viewButtons[mode] = b;
            viewBar.Children.Add(b);
            previous = b;
        }
        rotateButton = IconBtn(Glyph.Rotate, "Rotate the photo a quarter turn counter-clockwise (Ctrl+R)", () => Model.RotateSelected());
        if (rotateButton.Content is TextBlock rotateGlyph)   // the font's Rotate arrow turns right; mirror it to point left
        { rotateGlyph.RenderTransformOrigin = new Point(0.5, 0.5); rotateGlyph.RenderTransform = new ScaleTransform(-1, 1); }
        var moreButton = IconBtn(Glyph.More, "More", () => { });
        moreButton.ContextMenu = MainMenu();
        moreButton.Click += (_, _) => { moreButton.ContextMenu.PlacementTarget = moreButton; moreButton.ContextMenu.Placement = PlacementMode.Bottom; moreButton.ContextMenu.IsOpen = true; };
        var toolbar = new DockPanel { Margin = new Thickness(12, 10, 12, 10) };
        // Share / Export, with Windows' share symbol
        var shareContent = HStack(6, new TextBlock { Text = Glyph.Share, FontFamily = IconFont, FontSize = 16, VerticalAlignment = VerticalAlignment.Center },
                                     new TextBlock { Text = "Share / Export", VerticalAlignment = VerticalAlignment.Center });
        shareButton = new Button { Content = shareContent, Padding = new Thickness(10, 5, 12, 6), ToolTip = "Share or export this page (Ctrl+E)" };
        shareButton.Click += (_, _) => ShowShare();
        var toolsRight = HStack(4, shareButton, ArtistButton(), rotateButton, moreButton);
        DockPanel.SetDock(toolsRight, Dock.Right);
        toolbar.Children.Add(toolsRight);
        viewBar.HorizontalAlignment = HorizontalAlignment.Center;
        toolbar.Children.Add(viewBar);

        var previewArea = new Grid { Background = Res("LayerFillColorDefaultBrush", new SolidColorBrush(Color.FromArgb(20, 0, 0, 0))) };
        previewArea.Children.Add(canvas);
        overlayText.HorizontalAlignment = HorizontalAlignment.Center;
        overlayText.VerticalAlignment = VerticalAlignment.Center;
        overlayText.MaxWidth = 420;
        overlayText.TextAlignment = TextAlignment.Center;
        previewArea.Children.Add(overlayText);
        busy.HorizontalAlignment = HorizontalAlignment.Center;
        busy.VerticalAlignment = VerticalAlignment.Center;
        previewArea.Children.Add(busy);

        zoomButton = Btn("Fit", () => Model.ZoomToFit(), tooltip: "Zoom to fit (Ctrl+0)");
        zoomButton.MinWidth = 64;
        var zoomBox = HStack(2, IconBtn(Glyph.ZoomOut, "Zoom out (Ctrl+−)", () => Model.ZoomOut()), zoomButton,
                                IconBtn(Glyph.ZoomIn, "Zoom in (Ctrl++)", () => Model.ZoomIn()));
        var cornerText = Text("Drag the four dots to the corners of the page. Zoom in to place them exactly.", 13, true);
        cornerText.VerticalAlignment = VerticalAlignment.Center;
        cornerText.MaxWidth = 380;
        cornerBar = HStack(8, cornerText, Btn("Cancel", () => Model.CancelCorners()), Btn("Done", () => Model.CommitCorners(), accent: true));
        cornerBar.Visibility = Visibility.Collapsed;
        var bottomBar = new DockPanel { Margin = new Thickness(16, 8, 12, 8), LastChildFill = true };
        DockPanel.SetDock(zoomBox, Dock.Right);
        bottomBar.Children.Add(zoomBox);
        var leftBottom = new Grid();
        leftBottom.Children.Add(printLabel);
        leftBottom.Children.Add(cornerBar);
        printLabel.VerticalAlignment = VerticalAlignment.Center;
        bottomBar.Children.Add(leftBottom);

        var previewColumn = new DockPanel();
        DockPanel.SetDock(toolbar, Dock.Top);
        DockPanel.SetDock(bottomBar, Dock.Bottom);
        previewColumn.Children.Add(toolbar);
        previewColumn.Children.Add(bottomBar);
        previewColumn.Children.Add(previewArea);

        // ---- the adjustments ----
        inspectorScroll = new ScrollViewer { Content = inspector.Root, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Width = 380 };
        // a slider under the pointer shouldn't catch the mouse wheel while the column scrolls
        inspectorScroll.PreviewMouseWheel += (_, e) =>
        {
            inspectorScroll.ScrollToVerticalOffset(inspectorScroll.VerticalOffset - e.Delta);
            e.Handled = true;
        };

        workArea.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        workArea.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        workArea.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        workArea.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        workArea.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Place(workArea, sidebar, 0);
        Place(workArea, new Border { Width = 1, Background = Divider }, 1);
        Place(workArea, previewColumn, 2);
        var inspectorDivider = new Border { Width = 1, Background = Divider };
        Place(workArea, inspectorDivider, 3);
        Place(workArea, inspectorScroll, 4);
        BuildBookArea(workArea, 2, 3, previewColumn, inspectorDivider, inspectorScroll);

        welcome = new Welcome(this, false).Root;

        // ---- the update notice ----
        banner.Background = AttentionBackground;
        var bannerButtons = HStack(8, Btn("Download", () => { if (Model.AvailableUpdate is { } u) Open(u.DownloadPage); }, accent: true),
                                      Btn("Not Now", () => Model.SkipUpdate()));
        var bannerDock = new DockPanel();
        DockPanel.SetDock(bannerButtons, Dock.Right);
        bannerDock.Children.Add(bannerButtons);
        bannerText.VerticalAlignment = VerticalAlignment.Center;
        bannerDock.Children.Add(bannerText);
        banner.Child = bannerDock;

        var root = new DockPanel();
        DockPanel.SetDock(banner, Dock.Top);
        root.Children.Add(banner);
        root.Children.Add(body);
        Content = WithOverlays(root);

        AddShortcuts();
        Activated += (_, _) => { foreach (var u in artistDots) u(); };
        Model.Changed += OnModelChanged;
        Closing += (_, _) => Model.Shutdown();
        // Hidden locks again when the window is minimised, the session locks or switches, or the computer sleeps
        StateChanged += (_, _) => { if (WindowState == WindowState.Minimized) Model.LockHidden(); };
        Microsoft.Win32.SessionSwitchEventHandler sessionSwitch = (_, _) => Dispatcher.BeginInvoke(Model.LockHidden);
        Microsoft.Win32.PowerModeChangedEventHandler power = (_, e) =>
        {
            if (e.Mode == Microsoft.Win32.PowerModes.Suspend) Dispatcher.BeginInvoke(Model.LockHidden);
        };
        Microsoft.Win32.SystemEvents.SessionSwitch += sessionSwitch;
        Microsoft.Win32.SystemEvents.PowerModeChanged += power;
        Closed += (_, _) => { Microsoft.Win32.SystemEvents.SessionSwitch -= sessionSwitch; Microsoft.Win32.SystemEvents.PowerModeChanged -= power; };
        RebuildList();
        OnModelChanged(Change.Items | Change.Selection | Change.Preview | Change.Loading | Change.Message | Change.Corners | Change.Zoom | Change.Item | Change.Books | Change.OpenBook);
        Loaded += (_, _) => Model.CheckForUpdates(Program.Version, "windows");
        Loaded += async (_, _) => await Feedback.SendWaitingAsync();     // feedback saved while offline
        // Narrow windows (small laptops, large text scaling): slimmer side columns leave room for the picture.
        SizeChanged += (_, _) =>
        {
            bool narrow = ActualWidth < 1200;
            sidebar.Width = narrow ? 220 : 270;
            inspectorScroll.Width = narrow ? 340 : 380;
            foreach (var b in viewButtons.Values) b.Padding = narrow ? new Thickness(8, 5, 8, 6) : new Thickness(12, 5, 12, 6);
        };
    }

    static void Place(Grid g, UIElement e, int column)
    {
        Grid.SetColumn(e, column);
        g.Children.Add(e);
    }

    internal ContextMenu MainMenu()
    {
        var m = new ContextMenu();
        MenuItem Item(string header, Action run, string? gesture = null)
        {
            var i = new MenuItem { Header = header, InputGestureText = gesture ?? "" };
            i.Click += (_, _) => run();
            m.Items.Add(i);
            return i;
        }
        Item("Add Photos…", ChoosePhotos, "Ctrl+O");
        Item("Rotate", () => Model.RotateSelected(), "Ctrl+R");
        Item("Share / Export…", ShowShare, "Ctrl+E");
        m.Items.Add(new Separator());
        AddBookMenuItems(m);
        var artistItem = Item("Artist Profile…", () => new ArtistDialog(this, Model).ShowDialog());
        m.Opened += (_, _) => artistItem.Header = Model.Prefs.ArtistName.Length > 0 ? "Artist Profile…" : "Set Up Artist Profile…";
        m.Items.Add(new Separator());
        Item("Zoom In", () => Model.ZoomIn(), "Ctrl++");
        Item("Zoom Out", () => Model.ZoomOut(), "Ctrl+−");
        Item("Zoom to Fit", () => Model.ZoomToFit(), "Ctrl+0");
        m.Items.Add(new Separator());
        Item("How to Use Clean Page", ShowGuide, "F1");
        Item("Check for Updates", () => Model.CheckForUpdates(Program.Version, "windows", userAsked: true));
        Item("Send Feedback…", () => new FeedbackDialog(this, Model, null).ShowDialog());
        Item("Report a Problem with This Page…", () => new FeedbackDialog(this, Model, Model.SelectedItem).ShowDialog());
        Item("About Clean Page", ShowAbout);
        return m;
    }

    void AddShortcuts()
    {
        PreviewKeyDown += (_, e) =>
        {
            bool ctrl = (Keyboard.Modifiers & ModifierKeys.Control) != 0;
            if (e.OriginalSource is TextBox && !ctrl) return;
            bool shift = (Keyboard.Modifiers & ModifierKeys.Shift) != 0;
            if (!ctrl && BookKey(e)) { e.Handled = true; return; }
            switch (e.Key)
            {
                case Key.N when ctrl && shift: NewBook(); break;
                case Key.O when ctrl: ChoosePhotos(); break;
                case Key.R when ctrl: Model.RotateSelected(); break;
                case Key.E when ctrl: ShowShare(); break;
                case Key.OemPlus or Key.Add when ctrl: Model.ZoomIn(); break;
                case Key.OemMinus or Key.Subtract when ctrl: Model.ZoomOut(); break;
                case Key.D0 or Key.NumPad0 when ctrl: Model.ZoomToFit(); break;
                case Key.F1: ShowGuide(); break;
                case Key.Escape when Model.EditingCorners: Model.CancelCorners(); break;
                case Key.Enter when Model.EditingCorners && e.OriginalSource is not TextBox: Model.CommitCorners(); break;
                default: return;
            }
            e.Handled = true;
        };
    }

    // MARK: reacting to the model

    /// The artist profile button. An orange dot shows while it isn't set up, or once a year when it is time to check
    /// it is still right (user, Dec 20).
    Button ArtistButton()
    {
        var dot = new System.Windows.Shapes.Ellipse
        {
            Width = 7, Height = 7, Fill = new SolidColorBrush(Color.FromRgb(0xF2, 0x8C, 0x28)),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, -2, -3, 0),
        };
        var grid = new Grid();
        grid.Children.Add(new TextBlock { Text = "\uE77B", FontFamily = IconFont, FontSize = 16 });
        grid.Children.Add(dot);
        var b = new Button { Content = grid, Padding = new Thickness(8, 6, 8, 6) };
        b.Click += (_, _) => new ArtistDialog(this, Model).ShowDialog();
        void Update()
        {
            bool attention = Model.ArtistNeedsAttention;
            dot.Visibility = attention ? Visibility.Visible : Visibility.Collapsed;
            b.ToolTip = !attention ? "Artist profile: your name in shared pictures"
                : Model.Prefs.ArtistName.Length == 0 ? "Artist profile: not set up yet. Your name goes into shared pictures."
                : "Artist profile: time to check it's still right";
        }
        artistDots.Add(Update);
        Update();
        return b;
    }

    void OnModelChanged(Change c)
    {
        if ((c & Change.Preferences) != 0) foreach (var u in artistDots) u();
        if ((c & (Change.Items | Change.Books | Change.Hidden)) != 0) RebuildList();
        else if ((c & Change.Rows) != 0) RedrawCovers();
        if ((c & (Change.Rows | Change.Item)) != 0) UpdateRows();
        if ((c & (Change.Items | Change.Selection | Change.Books | Change.OpenBook | Change.Hidden)) != 0) SelectRow();
        OnBooksChanged(c);
        if ((c & Change.Removal) != 0 && Model.PendingRemoval != null) ConfirmRemoval();
        if ((c & Change.HideReminder) != 0) Dispatcher.BeginInvoke(() => Tell(Model.HideReminderTitle, Model.HideReminderText));
        if ((c & Change.Update) != 0) UpdateBanner();
        if ((c & Change.Naming) != 0 && Model.Naming != null && !namingShown)
        {
            namingShown = true;
            Dispatcher.BeginInvoke(ShowNaming);
        }
        shareButton.IsEnabled = Model.SelectedItem != null && !Model.EditingCorners;
        body.Content = Model.Items.Count == 0 && Model.Books.Count == 0 ? welcome : workArea;

        bool editing = Model.EditingCorners;
        viewBar.IsEnabled = !editing;
        cornerBar.Visibility = editing ? Visibility.Visible : Visibility.Collapsed;
        printLabel.Visibility = editing ? Visibility.Collapsed : Visibility.Visible;
        rotateButton.IsEnabled = !Model.IsLoading && Model.SelectedItem != null && !editing;
        UpdateViewButtons();
        busy.Visibility = Model.IsLoading ? Visibility.Visible : Visibility.Collapsed;
        overlayText.Text = Model.IsLoading || Model.Preview != null ? "" : Model.Message;
        printLabel.Text = Model.ViewMode == ViewMode.Print ? Model.PrintShortLabel : "";
        zoomButton.Content = Model.ZoomLabel;
        canvas.Refresh();
        inspector.Update(c);
    }

    void UpdateViewButtons()
    {
        foreach (var (mode, b) in viewButtons) b.IsChecked = mode == Model.ViewMode;
    }

    void RebuildList()
    {
        updatingList = true;
        list.Items.Clear();
        rows.Clear();
        AddBookRows();
        void AddPage(PhotoItem item)
        {
            var li = new ListBoxItem { Tag = item.Id, Content = BuildRow(item), Padding = new Thickness(8, 4, 8, 4) };
            rows[item.Id] = li;
            list.Items.Add(li);
        }
        var visible = Model.VisibleItems;
        foreach (var item in visible) AddPage(item);
        // Hidden pages (Dec 29): a section at the end, locked until Windows Hello or the password opens it
        var hidden = Model.HiddenItems;
        if (hidden.Count > 0)
        {
            var heading = Text("Hidden", 13, true, FontWeights.SemiBold);
            list.Items.Add(new ListBoxItem { Content = heading, Focusable = false, IsHitTestVisible = false, Padding = new Thickness(8, 16, 8, 4) });
            if (Model.HiddenUnlocked)
            {
                foreach (var item in hidden) AddPage(item);
                list.Items.Add(ActionRow(Glyph.Lock, "Lock Hidden", null, "Hide these pages again", Model.LockHidden));
            }
            else list.Items.Add(ActionRow(Glyph.Hide, "Hidden", Glyph.Lock, "Opens with " + Model.UnlockMethod, Model.OpenHidden));
        }
        countText.Text = visible.Count == 1 ? "1 photo" : $"{visible.Count} photos";
        removeAllButton.IsEnabled = visible.Count > 0;
        updatingList = false;
    }

    /// A row in the list that does something when clicked, rather than showing a page. Not selectable, and skipped by
    /// the arrow keys, so moving through the pages never asks for the password by itself.
    static ListBoxItem ActionRow(string glyph, string title, string? trailingGlyph, string tooltip, Action run)
    {
        var g = new Grid();
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Place(g, new TextBlock { Text = glyph, FontFamily = IconFont, FontSize = 16, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(4, 0, 12, 0) }, 0);
        Place(g, Text(title, 14), 1);
        if (trailingGlyph != null)
            Place(g, new TextBlock { Text = trailingGlyph, FontFamily = IconFont, FontSize = 12, Opacity = 0.6, VerticalAlignment = VerticalAlignment.Center }, 2);
        var li = new ListBoxItem { Content = g, Focusable = false, ToolTip = tooltip, Padding = new Thickness(8, 10, 8, 10), Cursor = Cursors.Hand };
        li.MouseLeftButtonUp += (_, e) => { e.Handled = true; run(); };
        return li;
    }

    FrameworkElement BuildRow(PhotoItem item)
    {
        var thumb = new Border { Width = 44, Height = 44, CornerRadius = new CornerRadius(6), Background = CardStroke, ClipToBounds = true };
        if (item.Thumbnail is { } t)
        {
            var src = WindowsCodec.ToImage(SquareThumb(t.Rotated(item.Rotation)));
            thumb.Background = new ImageBrush(src) { Stretch = Stretch.UniformToFill };
        }
        var name = Text(item.Name, 14);
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        name.MaxHeight = 40;
        var texts = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(10, 0, 4, 0) };
        texts.Children.Add(name);
        string status = item.Missing ? "Photo not found" : item.Status switch
        {
            PhotoItem.State.Exported => "✓ Saved",
            PhotoItem.State.Failed => "Couldn't save",
            _ => "",
        };
        if (status.Length > 0)
        {
            var s = Text(status, 12, true);
            if (item.Status == PhotoItem.State.Exported) s.Foreground = Success;
            if (item.Status == PhotoItem.State.Failed) s.Foreground = Caution;
            texts.Children.Add(s);
        }
        var remove = new Button
        {
            Content = new TextBlock { Text = Glyph.Remove, FontFamily = IconFont, FontSize = 10 },
            ToolTip = "Remove from the list. The photo file is not deleted.",
            Padding = new Thickness(6), Opacity = 0, VerticalAlignment = VerticalAlignment.Center,
            Background = Brushes.Transparent, BorderThickness = new Thickness(0),
        };
        remove.Click += (_, _) => Model.RequestRemove(item.Id);
        var g = new Grid();
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Place(g, thumb, 0);
        Place(g, texts, 1);
        Place(g, remove, 2);
        g.MouseEnter += (_, _) => remove.Opacity = 1;
        g.MouseLeave += (_, _) => remove.Opacity = 0;
        var menu = new ContextMenu();
        var share = new MenuItem { Header = "Share / Export…" };
        share.Click += (_, _) => { Model.ShowPage(item.Id); ShowShare(); };
        menu.Items.Add(share);
        menu.Items.Add(AddToBookMenu(item));
        var hide = new MenuItem { Header = item.Hidden ? "Unhide" : "Hide" };
        hide.Click += (_, _) => Model.SetHidden(item.Id, !item.Hidden);
        menu.Items.Add(hide);
        var mi = new MenuItem { Header = "Remove from List" };
        mi.Click += (_, _) => Model.RequestRemove(item.Id);
        menu.Items.Add(mi);
        g.ContextMenu = menu;
        g.Background = Brushes.Transparent;
        BookArt.Draggable(g, item.Id);     // pages can be dragged onto a book
        return g;
    }

    static PixelBuffer SquareThumb(PixelBuffer t)
    {
        int side = Math.Min(t.Width, t.Height);
        return t.Crop((t.Width - side) / 2, (t.Height - side) / 2, side, side).Resized(88, 88);
    }

    void UpdateRows()
    {
        foreach (var item in Model.Items)
            if (rows.TryGetValue(item.Id, out var li)) li.Content = BuildRow(item);
    }

    void SelectRow()
    {
        updatingList = true;
        if (Model.OpenBook is Guid book && bookRows.TryGetValue(book, out var bookRow)) list.SelectedItem = bookRow;
        else list.SelectedItem = Model.OpenBook == null && Model.Selection is Guid id && rows.TryGetValue(id, out var li) ? li : null;
        updatingList = false;
    }

    // MARK: dialogs

    public void ChoosePhotos()
    {
        var exts = string.Join(";", Model.Codec.Extensions.Select(e => "*." + e));
        var dlg = new Microsoft.Win32.OpenFileDialog
        {
            Title = "Choose photos of your artwork",
            Multiselect = true,
            Filter = $"Photos|{exts}|All files|*.*",
        };
        if (dlg.ShowDialog(this) == true) Model.Add(dlg.FileNames);
    }

    public void ChooseFolder()
    {
        var dlg = new Microsoft.Win32.OpenFolderDialog { Title = "Choose where to save" };
        if (dlg.ShowDialog(this) == true) Model.SetSaveFolder(dlg.FolderName);
    }

    /// Asks about each newly imported photo in turn (NamingDialog), showing it in the window behind meanwhile.
    void ShowNaming()
    {
        try
        {
            while (Model.Naming is { } item)
            {
                Model.ShowPage(item.Id);
                new NamingDialog(this, item).ShowDialog();
            }
        }
        finally { namingShown = false; }
    }

    public void ShowShare()
    {
        if (Model.SelectedItem == null || Model.EditingCorners) return;
        new ShareDialog(this).ShowDialog();
    }

    void ConfirmRemoval()
    {
        var request = Model.PendingRemoval;
        bool ok = Ask(Model.RemovalTitle, Model.RemovalMessage, "Remove", "Cancel");
        if (ok) Model.ConfirmRemoval(request); else Model.CancelRemoval();
    }

    /// A small message window with an OK button.
    public void Tell(string title, string message) => Ask(title, message, "OK", null);

    /// A small question window in the Windows 11 style. Returns true for the first button.
    public bool Ask(string title, string message, string yes, string? no)
    {
        var dlg = new Window
        {
            Owner = this, Title = "Clean Page", SizeToContent = SizeToContent.WidthAndHeight, ResizeMode = ResizeMode.NoResize,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, ShowInTaskbar = false, MaxWidth = 480,
        };
        bool result = false;
        var yesButton = Btn(yes, () => { result = true; dlg.Close(); }, accent: true);
        yesButton.MinWidth = 120;
        var buttons = HStack(8, yesButton);
        if (no != null)
        {
            var noButton = Btn(no, () => dlg.Close());
            noButton.MinWidth = 120;
            noButton.IsCancel = true;
            noButton.IsDefault = true;
            buttons.Children.Add(noButton);
        }
        else { yesButton.IsDefault = true; yesButton.IsCancel = true; }
        buttons.HorizontalAlignment = HorizontalAlignment.Right;
        var content = VStack(12, Text(title, 20, false, FontWeights.SemiBold), Text(message, 14), buttons);
        content.Margin = new Thickness(24);
        buttons.Margin = new Thickness(0, 12, 0, 0);
        dlg.Content = content;
        dlg.ShowDialog();
        return result;
    }

    void UpdateBanner()
    {
        if (Model.AvailableUpdate is { } u)
        {
            bannerText.Text = $"Clean Page {u.Version} is available. Download it and run it to update; your photos and settings are kept.";
            banner.Visibility = Visibility.Visible;
        }
        else banner.Visibility = Visibility.Collapsed;
    }

    void ShowGuide()
    {
        var w = new Window
        {
            Owner = this, Title = "How to Use Clean Page", Width = 820, Height = 760,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, ShowInTaskbar = false,
        };
        w.Content = new Welcome(this, true, () => w.Close()).Root;
        w.ShowDialog();
    }

    void ShowAbout()
    {
        var w = new Window
        {
            Owner = this, Title = "About Clean Page", SizeToContent = SizeToContent.WidthAndHeight, ResizeMode = ResizeMode.NoResize,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, ShowInTaskbar = false,
        };
        var icon = new Image { Width = 72, Height = 72 };
        try { icon.Source = new BitmapImage(new Uri("pack://application:,,,/Resources/clean-page.png")); } catch { }
        var link = Btn("github.com/joaquindelcanto/clean-page", () => Open("https://github.com/joaquindelcanto/clean-page"));
        var close = Btn("Close", () => w.Close(), accent: true);
        close.IsCancel = true;
        close.HorizontalAlignment = HorizontalAlignment.Right;
        var p = VStack(10, icon, Text("Clean Page", 24, false, FontWeights.SemiBold), Text("Version " + Program.Version, 14, true),
            Text("Turns phone photos of your drawings into clean, bright images, ready to share or print. Works offline: your photos never leave this computer.", 14),
            Text("Made by Joaquin del Canto.", 14, true), link, close);
        p.Margin = new Thickness(28);
        p.MaxWidth = 420;
        icon.HorizontalAlignment = HorizontalAlignment.Left;
        link.HorizontalAlignment = HorizontalAlignment.Left;
        w.Content = p;
        w.ShowDialog();
    }
}
