using Gtk;
using static CleanPage.Linux.Ui;

namespace CleanPage.Linux;

/// The column on the right: name, framing, colour, print size and saving. Same controls and wording as the Mac's
/// Inspector and AdjustmentsPanel (macOS/Sources/Views.swift), laid out as GNOME preference groups.
public sealed class Inspector
{
    public Widget Widget { get; }
    readonly MainWindow win;
    AppModel Model => win.Model;
    bool syncing;            // true while controls are being set from the model, so they don't write back
    bool wasExporting;

    readonly Box photoBox;
    readonly Adw.EntryRow nameRow = Adw.EntryRow.New();
    // details: date or year made, media (typed, or picked from media used before), description, notes
    readonly Adw.EntryRow dateRow = Adw.EntryRow.New(), mediaRow = Adw.EntryRow.New();
    readonly MenuButton mediaPick = MenuButton.New();
    readonly Popover mediaPopover = Popover.New();
    readonly TextView aboutView = TextView.New(), notesView = TextView.New();
    readonly ToggleButton centerButton = ToggleButton.NewWithLabel("Center artwork");
    readonly ToggleButton keepButton = ToggleButton.NewWithLabel("Keep page");
    readonly Adw.PreferencesRow framingRow = Adw.PreferencesRow.New();
    readonly Label framingNote = Ui.Text("", "dim-label", "caption");
    readonly Scale margin, whitening, contrast, vividness;
    readonly CheckButton[] sides = { CheckButton.NewWithLabel("Left"), CheckButton.NewWithLabel("Right"), CheckButton.NewWithLabel("Top"), CheckButton.NewWithLabel("Bottom") };
    readonly Adw.ActionRow marginRow = Adw.ActionRow.New();
    readonly Adw.PreferencesGroup printGroup = Adw.PreferencesGroup.New();
    readonly Adw.SpinRow printW = Adw.SpinRow.NewWithRange(0.5, 100, 0.25), printH = Adw.SpinRow.NewWithRange(0.5, 100, 0.25);
    readonly Adw.SwitchRow matchRow = Adw.SwitchRow.New();
    readonly Button applyAll;
    readonly Adw.SwitchRow igRow = Adw.SwitchRow.New(), pngRow = Adw.SwitchRow.New(), printRow = Adw.SwitchRow.New(), pdfRow = Adw.SwitchRow.New(),
        originalRow = Adw.SwitchRow.New(), prefixRow = Adw.SwitchRow.New();
    readonly Label storage = Ui.Text(""), importing = Ui.Text("");
    readonly Adw.ActionRow folderRow = Adw.ActionRow.New();
    readonly Button useDefault, saveAll, saveOne, openFolder;
    readonly Label message = Ui.Text("");
    readonly Spinner spinner = Spinner.New();

    public Inspector(MainWindow win)
    {
        this.win = win;

        // Name
        var nameGroup = Adw.PreferencesGroup.New();
        nameGroup.SetTitle("Name");
        nameRow.SetTitle("Name for the saved files");
        nameRow.OnChanged += (_, _) => { if (!syncing) Model.Rename(nameRow.GetText()); };
        nameGroup.Add(nameRow);

        // About the piece
        var aboutGroup = Adw.PreferencesGroup.New();
        aboutGroup.SetTitle("About the Piece");
        aboutGroup.SetDescription("The name, date, media and description are added to the saved pictures. Notes stay in Clean Page.");
        dateRow.SetTitle("Date or year made");
        dateRow.OnChanged += (_, _) => { if (!syncing) Model.UpdateDetails(d => d with { DateMade = dateRow.GetText() }); };
        mediaRow.SetTitle("Media");
        mediaRow.OnChanged += (_, _) => { if (!syncing) Model.UpdateDetails(d => d with { Media = mediaRow.GetText() }); };
        mediaPick.SetIconName("pan-down-symbolic");
        mediaPick.AddCssClass("flat");
        mediaPick.Valign = Align.Center;
        mediaPick.TooltipText = "Media you've used before";
        mediaPick.SetPopover(mediaPopover);
        mediaPopover.OnShow += (_, _) => FillMediaPopover();
        mediaRow.AddSuffix(mediaPick);
        aboutGroup.Add(dateRow);
        aboutGroup.Add(mediaRow);
        aboutGroup.Add(TextArea("Description", aboutView, t => Model.UpdateDetails(d => d with { About = t })));
        aboutGroup.Add(TextArea("Notes", notesView, t => Model.UpdateDetails(d => d with { Notes = t })));

        // Framing
        var framingGroup = Adw.PreferencesGroup.New();
        framingGroup.SetTitle("Framing");
        keepButton.SetGroup(centerButton);
        centerButton.OnToggled += (b, _) => { if (!syncing && b.Active) Model.UpdateSettings(s => s with { KeepPage = false }); };
        keepButton.OnToggled += (b, _) => { if (!syncing && b.Active) Model.UpdateSettings(s => s with { KeepPage = true }); };
        var framingButtons = HBox(0, centerButton, keepButton);
        framingButtons.AddCssClass("linked");
        framingButtons.Valign = Align.Center;
        framingButtons.Halign = Align.Center;
        framingButtons.MarginTop = 8; framingButtons.MarginBottom = 8;
        framingNote.Justify = Justification.Center;
        framingNote.Xalign = 0.5f;
        var framingBox = VBox(2, framingButtons, framingNote);
        framingBox.MarginBottom = 10;
        framingRow.SetTitle("Framing");
        framingRow.Activatable = false;
        margin = Slider(0.02, 0.40, v => { if (!syncing) Model.UpdateSettings(s => s with { Margin = v }); });
        marginRow.SetTitle("Margin");
        marginRow.AddSuffix(Sized(margin));
        var sideBox = HBox(4);
        for (int i = 0; i < 4; i++)
        {
            int side = i;
            sides[i].OnToggled += (c, _) => { if (!syncing) Model.UpdateSettings(s => s.WithMargin(side, c.Active)); };
            sideBox.Append(sides[i]);
        }
        var sidesBox = VBox(4, Ui.Text("Add margin on"), sideBox);
        Margins(sidesBox, 10);
        sidesBox.MarginStart = 12;
        var cornersRow = Adw.ActionRow.New();
        cornersRow.SetTitle("Page corners");
        var adjust = Btn("Adjust…", () => Model.BeginEditingCorners());
        adjust.Valign = Align.Center;
        var moreMenu = Gio.Menu.New();
        moreMenu.Append("Find Page Automatically", "insp.find-page");
        moreMenu.Append("Use the Whole Photo", "insp.whole-photo");
        var more = MenuButton.New();
        more.Label = "More";
        more.SetMenuModel(moreMenu);
        more.Valign = Align.Center;
        cornersRow.AddSuffix(adjust);
        cornersRow.AddSuffix(more);
        framingGroup.Add(framingRow);
        framingRow.SetChild(framingBox);
        framingGroup.Add(marginRow);
        var sidesListRow = Adw.PreferencesRow.New();
        sidesListRow.SetChild(sidesBox);
        sidesListRow.SetTitle("Add margin on");
        sidesListRow.Activatable = false;
        framingGroup.Add(sidesListRow);
        framingGroup.Add(cornersRow);

        // Color
        var colorGroup = Adw.PreferencesGroup.New();
        colorGroup.SetTitle("Color");
        whitening = Slider(0, 1, v => { if (!syncing) Model.UpdateSettings(s => s with { Whitening = v }); });
        contrast = Slider(0.7, 1.6, v => { if (!syncing) Model.UpdateSettings(s => s with { Contrast = v }); });
        vividness = Slider(0.5, 2.0, v => { if (!syncing) Model.UpdateSettings(s => s with { Vividness = v }); });
        colorGroup.Add(SliderRow("Paper whitening", whitening));
        colorGroup.Add(SliderRow("Contrast", contrast));
        colorGroup.Add(SliderRow("Vividness", vividness));

        // Print size (shown when "Print size version" is on)
        printGroup.SetTitle("Print Size");
        var sizes = Gio.Menu.New();
        for (int i = 0; i < PrintSpec.Presets.Length; i++)
            sizes.Append(PrintSpec.Label(PrintSpec.Presets[i].W, PrintSpec.Presets[i].H, "×"), "insp.size-" + i);
        var sizesButton = MenuButton.New();
        sizesButton.Label = "Sizes";
        sizesButton.SetMenuModel(sizes);
        sizesButton.AddCssClass("flat");
        printGroup.SetHeaderSuffix(sizesButton);
        printW.SetTitle("Width (inches)"); printW.SetDigits(2);
        printH.SetTitle("Height (inches)"); printH.SetDigits(2);
        printW.OnNotify += (_, a) => { if (!syncing && a.Pspec.GetName() == "value") Model.UpdateSettings(s => s with { PrintWidth = printW.GetValue() }); };
        printH.OnNotify += (_, a) => { if (!syncing && a.Pspec.GetName() == "value") Model.UpdateSettings(s => s with { PrintHeight = printH.GetValue() }); };
        matchRow.SetTitle("Turn to match the artwork");
        matchRow.SetSubtitle("Uses the size sideways if the artwork is wider than it is tall");
        matchRow.OnNotify += (_, a) => { if (!syncing && a.Pspec.GetName() == "active") Model.UpdateSettings(s => s with { PrintMatchOrientation = matchRow.GetActive() }); };
        printGroup.Add(printW);
        printGroup.Add(printH);
        printGroup.Add(matchRow);

        var reset = Btn("Reset", () => Model.ResetSettings());
        applyAll = Btn("Apply to All", () => Model.ApplyToAll());
        applyAll.TooltipText = "Use these settings for every photo in the list";
        var settingsButtons = HBox(8, reset, applyAll);

        photoBox = VBox(18, nameGroup, aboutGroup, framingGroup, colorGroup, printGroup, settingsButtons);

        // Save
        var saveGroup = Adw.PreferencesGroup.New();
        saveGroup.SetTitle("Save");
        igRow.SetTitle("3:4 version for Instagram");
        pngRow.SetTitle("Transparent PNG");
        printRow.SetTitle("Print size version");
        pdfRow.SetTitle("Also save as PDF");
        pdfRow.SetSubtitle("A page exactly the print size, ready for a printer or print shop");
        void Pref(Adw.SwitchRow row, Action<bool> set)
        {
            row.OnNotify += (_, a) =>
            {
                if (syncing || a.Pspec.GetName() != "active") return;
                set(row.GetActive());
                Model.SavePrefs();
            };
            saveGroup.Add(row);
        }
        Pref(igRow, v => Model.Prefs.AlsoInstagram = v);
        Pref(pngRow, v => Model.Prefs.AlsoPNG = v);
        Pref(printRow, v => Model.Prefs.PrintEnabled = v);
        Pref(pdfRow, v => Model.Prefs.PrintPDF = v);
        originalRow.SetTitle("Original photo");
        originalRow.SetSubtitle("A copy of the photo exactly as it was taken");
        prefixRow.SetTitle("Start its name with [ORIGINAL]");
        Pref(originalRow, v => Model.Prefs.AlsoOriginal = v);
        Pref(prefixRow, v => Model.Prefs.OriginalPrefix = v);
        folderRow.SetTitle("Save to");
        var choose = Btn("Choose…", () => win.ChooseFolder());
        choose.Valign = Align.Center;
        useDefault = Btn("Default", () => Model.SetSaveFolder(null));
        useDefault.Valign = Align.Center;
        useDefault.TooltipText = "Save in Pictures › Clean Page";
        folderRow.AddSuffix(useDefault);
        folderRow.AddSuffix(choose);
        saveGroup.Add(folderRow);

        saveAll = Btn("Save", () => Model.Export(all: true), "suggested-action", "pill");
        saveOne = Btn("Save This Photo Only", () => Model.Export(all: false), "pill");
        openFolder = Btn("Open Folder", () => { if (Model.LastExportFolder is { } f) win.OpenFolder(f); }, "flat");
        var status = HBox(6, spinner, message);
        message.Hexpand = true;
        storage.AddCssClass("dim-label");
        storage.AddCssClass("caption");
        importing.AddCssClass("caption");
        var saveBox = VBox(10, saveGroup, saveAll, saveOne, status, openFolder, importing, storage);

        var all = VBox(24, photoBox, saveBox);
        Margins(all, 18);
        all.SetSizeRequest(320, -1);
        Widget = all;

        AddActions(all);
    }

    /// A labelled box for several lines of text (description, notes).
    Widget TextArea(string title, TextView view, Action<string> changed)
    {
        view.WrapMode = WrapMode.WordChar;
        view.TopMargin = 6; view.BottomMargin = 6; view.LeftMargin = 8; view.RightMargin = 8;
        view.GetBuffer().OnChanged += (_, _) => { if (!syncing) changed(view.GetBuffer().Text ?? ""); };
        var scroll = ScrolledWindow.New();
        scroll.SetChild(view);
        scroll.SetPolicy(PolicyType.Never, PolicyType.Automatic);
        scroll.SetSizeRequest(-1, 72);
        var frame = Frame.New(null);
        frame.SetChild(scroll);
        var label = Ui.Text(title, "caption", "dim-label");
        label.Halign = Align.Start;
        var box = VBox(4, label, frame);
        box.MarginTop = 10;
        return box;
    }

    /// Lists the media used on other photos; picking one fills in the Media field.
    void FillMediaPopover()
    {
        var list = VBox(2);
        var used = Model.UsedMedia.Where(m => !string.Equals(m, mediaRow.GetText(), StringComparison.OrdinalIgnoreCase)).ToList();
        if (used.Count == 0) list.Append(Ui.Text("No other media yet", "dim-label"));
        foreach (var m in used)
        {
            var b = Button.NewWithLabel(m);
            b.AddCssClass("flat");
            b.OnClicked += (_, _) => { mediaRow.SetText(m); mediaPopover.Popdown(); };
            list.Append(b);
        }
        Margins(list, 6);
        mediaPopover.SetChild(list);
    }

    static Widget Sized(Scale s)
    {
        s.SetSizeRequest(170, -1);
        s.Valign = Align.Center;
        return s;
    }

    static Adw.ActionRow SliderRow(string title, Scale s)
    {
        var row = Adw.ActionRow.New();
        row.SetTitle(title);
        row.AddSuffix(Sized(s));
        return row;
    }

    void AddActions(Widget owner)
    {
        var group = Gio.SimpleActionGroup.New();
        void Add(string name, Action run)
        {
            var a = Gio.SimpleAction.New(name, null);
            a.OnActivate += (_, _) => run();
            group.AddAction(a);
        }
        Add("find-page", () => Model.FindPageAutomatically());
        Add("whole-photo", () => Model.UseWholePhoto());
        for (int i = 0; i < PrintSpec.Presets.Length; i++)
        {
            var p = PrintSpec.Presets[i];
            Add("size-" + i, () => Model.UpdateSettings(s => s with { PrintWidth = p.W, PrintHeight = p.H }));
        }
        owner.InsertActionGroup("insp", group);
    }

    /// Bring the controls in line with the model.
    public void Update(Change c)
    {
        syncing = true;
        try
        {
            var item = Model.SelectedItem;
            photoBox.Visible = item != null;
            if (item != null)
            {
                var s = item.Settings;
                if (nameRow.GetText() != item.Name) nameRow.SetText(item.Name);
                var d = item.Details;
                if (dateRow.GetText() != d.DateMade) dateRow.SetText(d.DateMade);
                if (mediaRow.GetText() != d.Media) mediaRow.SetText(d.Media);
                if ((aboutView.GetBuffer().Text ?? "") != d.About) aboutView.GetBuffer().Text = d.About;
                if ((notesView.GetBuffer().Text ?? "") != d.Notes) notesView.GetBuffer().Text = d.Notes;
                centerButton.Active = !s.KeepPage;
                keepButton.Active = s.KeepPage;
                framingNote.SetText(s.KeepPage ? "Keeps the whole page, including its empty space." : "Centers the artwork inside an even margin.");
                SetValue(margin, s.Margin);
                marginRow.Sensitive = !s.KeepPage;
                for (int i = 0; i < 4; i++)
                {
                    sides[i].Active = s.MarginOn(i, Model.AutoMargins);
                    sides[i].Sensitive = !s.KeepPage;
                }
                SetValue(whitening, s.Whitening);
                SetValue(contrast, s.Contrast);
                SetValue(vividness, s.Vividness);
                printGroup.Visible = Model.Prefs.PrintEnabled;
                if (Math.Abs(printW.GetValue() - s.PrintWidth) > 1e-6) printW.SetValue(s.PrintWidth);
                if (Math.Abs(printH.GetValue() - s.PrintHeight) > 1e-6) printH.SetValue(s.PrintHeight);
                matchRow.SetActive(s.PrintMatchOrientation);
                printGroup.SetDescription(Model.PrintSummary);
                applyAll.Visible = Model.Items.Count > 1;
            }
            igRow.SetActive(Model.Prefs.AlsoInstagram);
            pngRow.SetActive(Model.Prefs.AlsoPNG);
            printRow.SetActive(Model.Prefs.PrintEnabled);
            pdfRow.SetActive(Model.Prefs.PrintPDF);
            pdfRow.Visible = Model.Prefs.PrintEnabled;
            originalRow.SetActive(Model.Prefs.AlsoOriginal);
            prefixRow.SetActive(Model.Prefs.OriginalPrefix);
            prefixRow.Visible = Model.Prefs.AlsoOriginal;
            prefixRow.SetSubtitle(Model.Prefs.OriginalPrefix ? "Saved as “[ORIGINAL] name”" : "Saved as “name original”");
            folderRow.SetSubtitle(Model.DestinationNote);
            useDefault.Visible = !string.IsNullOrEmpty(Model.Prefs.SaveFolder);
            storage.SetText(Model.StorageNote);
            importing.SetText(Model.ImportingNote);
            importing.Visible = Model.Importing > 0;
            saveAll.SetLabel(Model.SaveAllTitle);
            saveAll.Sensitive = !Model.Exporting && Model.Items.Count > 0;
            saveOne.Visible = Model.Items.Count > 1;
            saveOne.Sensitive = !Model.Exporting && Model.SelectedItem != null;
            message.SetText(Model.Message);
            message.Visible = Model.Message.Length > 0;
            spinner.Visible = Model.Exporting;
            spinner.Spinning = Model.Exporting;
            openFolder.Visible = Model.LastExportFolder != null && !Model.Exporting;
            if (wasExporting && !Model.Exporting && Model.LastExportFolder is { } folder)
                win.ShowToast(Model.Message, "Open Folder", () => win.OpenFolder(folder));
            wasExporting = Model.Exporting;
        }
        finally { syncing = false; }
    }

    static void SetValue(Scale s, double v)
    {
        if (Math.Abs(s.GetValue() - v) > 1e-9) s.SetValue(v);
    }
}
