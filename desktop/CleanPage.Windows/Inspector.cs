using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using static CleanPage.Windows.Ui;

namespace CleanPage.Windows;

/// The column on the right: name, framing, colour, print size and saving. Same controls and wording as the Mac's
/// Inspector and AdjustmentsPanel (macOS/Sources/Views.swift), laid out as Windows 11 settings cards.
public sealed class Inspector
{
    public FrameworkElement Root { get; }
    readonly MainWindow win;
    AppModel Model => win.Model;
    bool syncing;
    bool wasExporting;

    readonly StackPanel photoPanel;
    readonly TextBox nameBox = new() { Padding = new Thickness(8, 5, 8, 6) };
    readonly TextBlock nameNote = Text("The name is used for the saved files.", 12, true);
    // details: date or year made, media (typed, or picked from media used before), description, notes
    readonly TextBox dateBox = new() { Padding = new Thickness(8, 5, 8, 6) };
    readonly ComboBox mediaBox = new() { IsEditable = true, Padding = new Thickness(6, 4, 6, 5) };
    readonly TextBox aboutBox = new() { Padding = new Thickness(8, 5, 8, 6), AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 56, MaxHeight = 160, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    readonly TextBox notesBox = new() { Padding = new Thickness(8, 5, 8, 6), AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 56, MaxHeight = 160, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    readonly ToggleButton center, keep;
    readonly TextBlock framingNote = Text("", 12, true);
    readonly Slider margin, whitening, contrast, vividness;
    readonly CheckBox[] sides = { new() { Content = "Left" }, new() { Content = "Right" }, new() { Content = "Top" }, new() { Content = "Bottom" } };
    readonly FrameworkElement printSection;
    readonly TextBox printW = new() { Width = 64, Padding = new Thickness(6, 4, 6, 5), TextAlignment = TextAlignment.Right };
    readonly TextBox printH = new() { Width = 64, Padding = new Thickness(6, 4, 6, 5), TextAlignment = TextAlignment.Right };
    readonly CheckBox matchBox = new() { Content = "Turn to match the artwork", ToolTip = "Uses the size sideways if the artwork is wider than it is tall" };
    readonly TextBlock printSummary = Text("", 12, true);
    readonly Button applyAll;
    readonly CheckBox igBox = new() { Content = "3:4 version for Instagram" }, pngBox = new() { Content = "Transparent PNG" },
                      printBox = new() { Content = "Print size version" }, pdfBox = new() { Content = "Also save as PDF", ToolTip = "A page exactly the print size, ready for a printer or print shop" },
                      originalBox = new() { Content = "Original photo", ToolTip = "A copy of the photo exactly as it was taken" },
                      prefixBox = new() { Content = "Start its name with [ORIGINAL]" };
    readonly TextBlock storage = Text("", 12, true), importing = Text("", 12);
    readonly TextBlock folderNote = Text("", 12, true);
    readonly Button useDefault, saveAll, saveOne, openFolder;
    readonly TextBlock message = Text("", 13);
    readonly ProgressBar saving = new() { IsIndeterminate = true, Height = 4, Visibility = Visibility.Collapsed };

    public Inspector(MainWindow win)
    {
        this.win = win;

        // Name
        nameBox.TextChanged += (_, _) => { if (!syncing) Model.Rename(nameBox.Text); };
        var nameCard = Card(VStack(6, Text("Name for the saved files", 12, true), nameBox, nameNote));
        ((FrameworkElement)((StackPanel)nameCard.Child).Children[0]).Margin = new Thickness(0, 10, 0, 12);

        // About the piece
        dateBox.TextChanged += (_, _) => { if (!syncing) Model.UpdateDetails(d => d with { DateMade = dateBox.Text }); };
        mediaBox.AddHandler(System.Windows.Controls.Primitives.TextBoxBase.TextChangedEvent,
            new TextChangedEventHandler((_, _) => { if (!syncing) Model.UpdateDetails(d => d with { Media = mediaBox.Text ?? "" }); }));
        mediaBox.SelectionChanged += (_, _) =>
        {
            if (!syncing && mediaBox.SelectedItem is string m) Model.UpdateDetails(d => d with { Media = m });
        };
        mediaBox.DropDownOpened += (_, _) => { syncing = true; try { mediaBox.ItemsSource = Model.UsedMedia; } finally { syncing = false; } };
        aboutBox.TextChanged += (_, _) => { if (!syncing) Model.UpdateDetails(d => d with { About = aboutBox.Text }); };
        notesBox.TextChanged += (_, _) => { if (!syncing) Model.UpdateDetails(d => d with { Notes = notesBox.Text }); };
        var aboutCard = Card(VStack(6,
            Text("Date or year made", 12, true), dateBox,
            Text("Media", 12, true), mediaBox,
            Text("Description", 12, true), aboutBox,
            Text("Notes", 12, true), notesBox,
            Text("The name, date, media and description are added to the saved pictures. Notes stay in Clean Page.", 12, true)));
        ((FrameworkElement)((StackPanel)aboutCard.Child).Children[0]).Margin = new Thickness(0, 10, 0, 0);

        // Framing
        var seg = Segmented("Center artwork", "Keep page");
        center = seg.A; keep = seg.B;
        center.Click += (_, _) => { if (!syncing) Model.UpdateSettings(s => s with { KeepPage = false }); };
        keep.Click += (_, _) => { if (!syncing) Model.UpdateSettings(s => s with { KeepPage = true }); };
        framingNote.TextAlignment = TextAlignment.Center;
        var framingTop = VStack(6, seg.Panel, framingNote);
        framingTop.Margin = new Thickness(0, 12, 0, 10);
        margin = Slider(0.02, 0.40, v => { if (!syncing) Model.UpdateSettings(s => s with { Margin = v }); });
        var sidePanel = new WrapPanel { Margin = new Thickness(0, 4, 0, 0) };
        for (int i = 0; i < 4; i++)
        {
            int side = i;
            sides[i].Margin = new Thickness(0, 0, 14, 4);
            sides[i].Click += (c, _) => { if (!syncing) Model.UpdateSettings(s => s.WithMargin(side, ((CheckBox)c).IsChecked == true)); };
            sidePanel.Children.Add(sides[i]);
        }
        var sidesBlock = VStack(2, Text("Add margin on"), sidePanel);
        sidesBlock.Margin = new Thickness(0, 10, 0, 8);
        var moreButton = Btn("More ▾", () => { });
        var more = new ContextMenu();
        void MoreItem(string header, Action run) { var mi = new MenuItem { Header = header }; mi.Click += (_, _) => run(); more.Items.Add(mi); }
        MoreItem("Find Page Automatically", () => Model.FindPageAutomatically());
        MoreItem("Use the Whole Photo", () => Model.UseWholePhoto());
        moreButton.ContextMenu = more;
        moreButton.Click += (_, _) => { more.PlacementTarget = moreButton; more.Placement = PlacementMode.Bottom; more.IsOpen = true; };
        var framingCard = Card(framingTop, Row("Margin", margin), sidesBlock,
                               Row("Page corners", HStack(6, Btn("Adjust…", () => Model.BeginEditingCorners()), moreButton)));

        // Color
        whitening = Slider(0, 1, v => { if (!syncing) Model.UpdateSettings(s => s with { Whitening = v }); });
        contrast = Slider(0.7, 1.6, v => { if (!syncing) Model.UpdateSettings(s => s with { Contrast = v }); });
        vividness = Slider(0.5, 2.0, v => { if (!syncing) Model.UpdateSettings(s => s with { Vividness = v }); });
        var colorCard = Card(Row("Paper whitening", whitening), Row("Contrast", contrast), Row("Vividness", vividness));

        // Print size
        void SizeBox(TextBox box, Func<PhotoSettings, double, PhotoSettings> set)
        {
            void Apply()
            {
                if (syncing) return;
                if (double.TryParse(box.Text.Replace(',', '.'), NumberStyles.Float, CultureInfo.InvariantCulture, out var v))
                    Model.UpdateSettings(s => set(s, v));
            }
            box.LostFocus += (_, _) => Apply();
            box.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Enter) Apply(); };
        }
        SizeBox(printW, (s, v) => s with { PrintWidth = v });
        SizeBox(printH, (s, v) => s with { PrintHeight = v });
        var sizesButton = Btn("Sizes ▾", () => { });
        var sizes = new ContextMenu();
        foreach (var p in PrintSpec.Presets)
        {
            var preset = p;
            var mi = new MenuItem { Header = PrintSpec.Label(p.W, p.H, "×") };
            mi.Click += (_, _) => Model.UpdateSettings(s => s with { PrintWidth = preset.W, PrintHeight = preset.H });
            sizes.Items.Add(mi);
        }
        sizesButton.ContextMenu = sizes;
        sizesButton.Click += (_, _) => { sizes.PlacementTarget = sizesButton; sizes.Placement = PlacementMode.Bottom; sizes.IsOpen = true; };
        matchBox.Click += (_, _) => { if (!syncing) Model.UpdateSettings(s => s with { PrintMatchOrientation = matchBox.IsChecked == true }); };
        var sizeRow = HStack(6, printW, Text("×"), printH, Text("in"), sizesButton);
        foreach (FrameworkElement e in sizeRow.Children) e.VerticalAlignment = VerticalAlignment.Center;
        var printBlock = VStack(8, sizeRow, matchBox, printSummary);
        printBlock.Margin = new Thickness(0, 10, 0, 10);
        printSection = VStack(8, Heading("Print Size"), Card(printBlock));

        var reset = Btn("Reset", () => Model.ResetSettings());
        applyAll = Btn("Apply to All", () => Model.ApplyToAll(), tooltip: "Use these settings for every photo in the list");
        var settingsButtons = HStack(8, reset, applyAll);

        photoPanel = VStack(8, Heading("Name"), nameCard, Heading("About the Piece"), aboutCard, Heading("Framing"), framingCard, Heading("Color"), colorCard, printSection, settingsButtons);
        foreach (var h in new[] { 2, 4, 6 }) ((FrameworkElement)photoPanel.Children[h]).Margin = new Thickness(0, 18, 0, 0);
        printSection.Margin = new Thickness(0, 18, 0, 0);
        settingsButtons.Margin = new Thickness(0, 12, 0, 0);

        // Save
        void Pref(CheckBox box, Action<bool> set)
        {
            box.Click += (_, _) => { set(box.IsChecked == true); Model.SavePrefs(); };
            box.Margin = new Thickness(0, 6, 0, 6);
        }
        Pref(igBox, v => Model.Prefs.AlsoInstagram = v);
        Pref(pngBox, v => Model.Prefs.AlsoPNG = v);
        Pref(printBox, v => Model.Prefs.PrintEnabled = v);
        Pref(pdfBox, v => Model.Prefs.PrintPDF = v);
        pdfBox.Margin = new Thickness(24, 0, 0, 6);
        Pref(originalBox, v => Model.Prefs.AlsoOriginal = v);
        Pref(prefixBox, v => Model.Prefs.OriginalPrefix = v);
        prefixBox.Margin = new Thickness(24, 0, 0, 6);
        useDefault = Btn("Use Default", () => Model.SetSaveFolder(null));
        var folderButtons = HStack(6, Btn("Choose Folder…", () => win.ChooseFolder()), useDefault);
        var folderBlock = VStack(6, folderNote, folderButtons);
        folderBlock.Margin = new Thickness(0, 10, 0, 10);
        var saveCard = Card(VStack(0, igBox, pngBox, printBox, pdfBox, originalBox, prefixBox), folderBlock);
        saveAll = Btn("Save", () => Model.Export(all: true), accent: true);
        saveOne = Btn("Save This Photo Only", () => Model.Export(all: false));
        openFolder = Btn("Show in File Explorer", () => { if (Model.LastExportFolder is { } f) Open(f); });
        foreach (var b in new[] { saveAll, saveOne }) { b.HorizontalAlignment = HorizontalAlignment.Stretch; b.Padding = new Thickness(12, 8, 12, 9); }
        openFolder.HorizontalAlignment = HorizontalAlignment.Left;
        storage.Margin = new Thickness(0, 10, 0, 0);
        var savePanel = VStack(8, Heading("Save"), saveCard, saveAll, saveOne, saving, message, openFolder, importing, storage);
        saveAll.Margin = new Thickness(0, 12, 0, 0);

        var all = VStack(0, photoPanel, savePanel);
        savePanel.Margin = new Thickness(0, 28, 0, 0);
        all.Margin = new Thickness(18, 16, 22, 24);
        Root = all;
    }

    /// Bring the controls in line with the model.
    public void Update(Change c)
    {
        syncing = true;
        try
        {
            var item = Model.SelectedItem;
            photoPanel.Visibility = item != null ? Visibility.Visible : Visibility.Collapsed;
            if (item != null)
            {
                var s = item.Settings;
                if (nameBox.Text != item.Name) nameBox.Text = item.Name;
                var d = item.Details;
                if (dateBox.Text != d.DateMade) dateBox.Text = d.DateMade;
                if ((mediaBox.Text ?? "") != d.Media) mediaBox.Text = d.Media;
                if (aboutBox.Text != d.About) aboutBox.Text = d.About;
                if (notesBox.Text != d.Notes) notesBox.Text = d.Notes;
                center.IsChecked = !s.KeepPage;
                keep.IsChecked = s.KeepPage;
                framingNote.Text = s.KeepPage ? "Keeps the whole page, including its empty space." : "Centers the artwork inside an even margin.";
                margin.Value = s.Margin;
                margin.IsEnabled = !s.KeepPage;
                for (int i = 0; i < 4; i++) { sides[i].IsChecked = s.MarginOn(i, Model.AutoMargins); sides[i].IsEnabled = !s.KeepPage; }
                whitening.Value = s.Whitening;
                contrast.Value = s.Contrast;
                vividness.Value = s.Vividness;
                printSection.Visibility = Model.Prefs.PrintEnabled ? Visibility.Visible : Visibility.Collapsed;
                if (!printW.IsKeyboardFocused) printW.Text = PrintSpec.Inches(s.PrintWidth);
                if (!printH.IsKeyboardFocused) printH.Text = PrintSpec.Inches(s.PrintHeight);
                matchBox.IsChecked = s.PrintMatchOrientation;
                printSummary.Text = Model.PrintSummary;
                applyAll.Visibility = Model.Items.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
            }
            igBox.IsChecked = Model.Prefs.AlsoInstagram;
            pngBox.IsChecked = Model.Prefs.AlsoPNG;
            printBox.IsChecked = Model.Prefs.PrintEnabled;
            pdfBox.IsChecked = Model.Prefs.PrintPDF;
            pdfBox.Visibility = Model.Prefs.PrintEnabled ? Visibility.Visible : Visibility.Collapsed;
            originalBox.IsChecked = Model.Prefs.AlsoOriginal;
            prefixBox.IsChecked = Model.Prefs.OriginalPrefix;
            prefixBox.Visibility = Model.Prefs.AlsoOriginal ? Visibility.Visible : Visibility.Collapsed;
            prefixBox.ToolTip = Model.Prefs.OriginalPrefix ? "Saved as “[ORIGINAL] name”" : "Saved as “name original”";
            folderNote.Text = Model.DestinationNote;
            useDefault.Visibility = string.IsNullOrEmpty(Model.Prefs.SaveFolder) ? Visibility.Collapsed : Visibility.Visible;
            storage.Text = Model.StorageNote;
            importing.Text = Model.ImportingNote;
            importing.Visibility = Model.Importing > 0 ? Visibility.Visible : Visibility.Collapsed;
            saveAll.Content = Model.SaveAllTitle;
            saveAll.IsEnabled = !Model.Exporting && Model.Items.Count > 0;
            saveOne.Visibility = Model.Items.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
            saveOne.IsEnabled = !Model.Exporting && Model.SelectedItem != null;
            message.Text = Model.Message;
            message.Visibility = Model.Message.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
            saving.Visibility = Model.Exporting ? Visibility.Visible : Visibility.Collapsed;
            openFolder.Visibility = Model.LastExportFolder != null && !Model.Exporting ? Visibility.Visible : Visibility.Collapsed;
            wasExporting = Model.Exporting;
        }
        finally { syncing = false; }
    }
}
