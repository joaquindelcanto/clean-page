using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using static CleanPage.Windows.Ui;

namespace CleanPage.Windows;

/// Asks about a newly imported photo: its name, when it was made, the media, a description and notes. The fields
/// start with the defaults (the file's name, the photo's date, the last media used); Skip keeps them.
/// Same wording as the Mac's NewPieceSheet (macOS/Sources/Views.swift).
public sealed class NamingDialog : Window
{
    readonly AppModel model;
    readonly PhotoItem item;
    readonly Image picture = new() { Width = 200, Height = 260, Stretch = Stretch.Uniform, VerticalAlignment = VerticalAlignment.Top };
    bool decided;

    public NamingDialog(MainWindow owner, PhotoItem item)
    {
        model = owner.Model;
        this.item = item;
        Owner = owner;
        Title = "New Page";
        SizeToContent = SizeToContent.WidthAndHeight;
        ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        ShowInTaskbar = false;

        TextBox Box(string text, bool lines = false) => new()
        {
            Text = text, Width = 340, Padding = new Thickness(8, 5, 8, 6),
            AcceptsReturn = lines, TextWrapping = lines ? TextWrapping.Wrap : TextWrapping.NoWrap,
            MinHeight = lines ? 56 : 0, MaxHeight = 140, VerticalScrollBarVisibility = lines ? ScrollBarVisibility.Auto : ScrollBarVisibility.Disabled,
        };
        var d = item.Details;
        var name = Box(item.Name);
        var date = Box(d.DateMade);
        var media = new ComboBox { IsEditable = true, Text = d.Media, ItemsSource = model.UsedMedia, Width = 340, Padding = new Thickness(6, 4, 6, 5) };
        var about = Box(d.About, true);
        var notes = Box(d.Notes, true);

        var fields = VStack(4,
            Text("Name for the saved files", 12, true), name,
            Gap(Text("Date or year made", 12, true)), date,
            Text("Filled in from the photo's date. Change it to when the piece was made.", 12, true),
            Gap(Text("Media", 12, true)), media,
            Gap(Text("Description", 12, true)), about,
            Gap(Text("Notes", 12, true)), notes,
            Gap(Text("The name, date, media and description are added to the saved pictures. Notes stay in Clean Page.", 12, true)));
        fields.MaxWidth = 340;

        string progress = model.NamingProgress;
        var heading = VStack(2, Text("About This Piece", 20, false, FontWeights.SemiBold));
        if (progress.Length > 0) heading.Children.Add(Text(progress, 12, true));

        var save = Btn("Save", () =>
        {
            decided = true;
            model.FinishNaming(item.Id, name.Text, new PageDetails(date.Text.Trim(), (media.Text ?? "").Trim(), about.Text.Trim(), notes.Text.Trim()));
            Close();
        }, accent: true);
        var skip = Btn("Skip", () => { decided = true; model.SkipNaming(item.Id); Close(); }, tooltip: "Keep the name and details shown when the photo was added");
        save.IsDefault = true;
        skip.IsCancel = true;
        save.MinWidth = 100; skip.MinWidth = 100;
        var buttons = HStack(8, skip, save);
        if (model.NamingSeveral)
        {
            var skipAll = Btn("Skip All", () => { decided = true; model.SkipAllNaming(); Close(); }, tooltip: "Keep the defaults for this and the other new photos");
            skipAll.MinWidth = 100;
            buttons.Children.Insert(0, skipAll);
        }
        buttons.HorizontalAlignment = HorizontalAlignment.Right;
        buttons.Margin = new Thickness(0, 16, 0, 0);

        var pictureFrame = new Border { Child = picture, Margin = new Thickness(0, 0, 20, 0), VerticalAlignment = VerticalAlignment.Top };
        var columns = HStack(0, pictureFrame, fields);
        var content = VStack(14, heading, columns, buttons);
        content.Margin = new Thickness(24);
        Content = content;

        ShowPicture();
        model.Changed += OnModelChanged;
        Closed += (_, _) =>
        {
            model.Changed -= OnModelChanged;
            if (!decided) model.SkipNaming(item.Id);       // closed with the X: keep the defaults
        };
        Loaded += (_, _) => { name.Focus(); name.SelectAll(); };
    }

    static FrameworkElement Gap(FrameworkElement e) { e.Margin = new Thickness(0, 10, 0, 0); return e; }

    void OnModelChanged(Change c) { if ((c & Change.Rows) != 0) ShowPicture(); }

    /// The photo as it was added (its thumbnail arrives a moment after the photo).
    void ShowPicture()
    {
        if (item.Thumbnail is { } t) picture.Source = WindowsCodec.ToImage(t.Rotated(item.Rotation));
    }
}

/// Share / Export for the selected page, like the phone's Share screen: which pictures to make, each with its size,
/// and where they go. With several pages, all of them can be exported at once.
public sealed class ShareDialog : Window
{
    readonly AppModel model;
    readonly MainWindow owner;
    readonly ToggleButton thisPage = new() { Padding = new Thickness(14, 5, 14, 6) }, allPages = new() { Padding = new Thickness(14, 5, 14, 6) };
    readonly CheckBox main = new() { Content = "Cleaned picture", IsChecked = true, IsEnabled = false },
                      ig = new() { Content = "3:4 version for Instagram" }, png = new() { Content = "Transparent PNG" },
                      print = new() { Content = "Print size version" }, pdf = new() { Content = "Also as a PDF", ToolTip = "A page exactly the print size, ready for a printer or print shop" },
                      original = new() { Content = "Original photo", ToolTip = "A copy of the photo exactly as it was taken" },
                      prefix = new() { Content = "Start its name with [ORIGINAL]" };
    readonly Dictionary<CheckBox, TextBlock> sizes = new();
    readonly TextBlock total = Text("", 12, true), folderNote = Text("", 12, true), printNote = Text("", 12, true);
    readonly ProgressBar making = new() { IsIndeterminate = true, Height = 4 };
    readonly Button useDefault, export;
    bool all;

    public ShareDialog(MainWindow owner)
    {
        this.owner = owner;
        model = owner.Model;
        Owner = owner;
        Title = "Share / Export";
        Width = 460;
        SizeToContent = SizeToContent.Height;
        ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        ShowInTaskbar = false;

        var heading = VStack(2, Text("Share / Export", 20, false, FontWeights.SemiBold), Text(model.SelectedItem?.Name ?? "", 13, true));

        thisPage.Content = "This Page";
        allPages.Content = model.ExportAllTitle;
        thisPage.Click += (_, _) => { all = false; Update(); };
        allPages.Click += (_, _) => { all = true; Update(); };
        var scope = HStack(6, thisPage, allPages);
        scope.Visibility = model.Items.Count > 1 ? Visibility.Visible : Visibility.Collapsed;

        void Pref(CheckBox box, Action<bool> set)
        {
            box.Click += (_, _) => { set(box.IsChecked == true); model.SavePrefs(); Update(); };
        }
        Pref(ig, v => model.Prefs.AlsoInstagram = v);
        Pref(png, v => model.Prefs.AlsoPNG = v);
        Pref(print, v => model.Prefs.PrintEnabled = v);
        Pref(pdf, v => model.Prefs.PrintPDF = v);
        Pref(original, v => model.Prefs.AlsoOriginal = v);
        Pref(prefix, v => model.Prefs.OriginalPrefix = v);
        UIElement Line(CheckBox box, double indent = 0)
        {
            var size = Text("", 12, true);
            size.TextWrapping = TextWrapping.NoWrap;
            sizes[box] = size;
            var g = Row("", size);
            ((StackPanel)g.Children[0]).Children.Clear();
            ((StackPanel)g.Children[0]).Children.Add(box);
            g.Margin = new Thickness(indent, 0, 0, 0);
            g.MinHeight = 38;
            return g;
        }
        var prefixRow = new Border { Child = prefix, Margin = new Thickness(24, 0, 0, 10) };
        var card = Card(Line(main), Line(ig), Line(png), VStack(0, Line(print), Line(pdf, 24), printNote), VStack(0, Line(original), prefixRow));
        printNote.Margin = new Thickness(0, 0, 0, 10);

        useDefault = Btn("Use Default", () => { model.SetSaveFolder(null); Update(); });
        var folderButtons = HStack(6, Btn("Choose Folder…", () => { owner.ChooseFolder(); Update(); }), useDefault);
        var folder = VStack(6, folderNote, folderButtons);

        export = Btn("Export", () =>
        {
            model.Export(all);
            Close();
        }, accent: true);
        var cancel = Btn("Cancel", Close);
        export.IsDefault = true;
        cancel.IsCancel = true;
        export.MinWidth = 110; cancel.MinWidth = 110;
        var buttons = HStack(8, cancel, export);
        buttons.HorizontalAlignment = HorizontalAlignment.Right;
        buttons.Margin = new Thickness(0, 8, 0, 0);

        var content = VStack(12, heading, scope, card, making, total, folder, buttons);
        content.Margin = new Thickness(24);
        Content = content;

        model.Changed += OnModelChanged;
        Closed += (_, _) => model.Changed -= OnModelChanged;
        model.PrepareShareFiles();
        Update();
    }

    void OnModelChanged(Change c) { if ((c & (Change.Share | Change.Preferences)) != 0) Update(); }

    void Update()
    {
        var p = model.Prefs;
        thisPage.IsChecked = !all;
        allPages.IsChecked = all;
        ig.IsChecked = p.AlsoInstagram;
        png.IsChecked = p.AlsoPNG;
        print.IsChecked = p.PrintEnabled;
        pdf.IsChecked = p.PrintPDF;
        pdf.IsEnabled = p.PrintEnabled;
        original.IsChecked = p.AlsoOriginal;
        prefix.IsChecked = p.OriginalPrefix;
        prefix.Visibility = p.AlsoOriginal ? Visibility.Visible : Visibility.Collapsed;
        prefix.ToolTip = p.OriginalPrefix ? "Exported as “[ORIGINAL] name”" : "Exported as “name original”";
        printNote.Text = all ? "Each piece's print size is set under Print Size." : model.PrintSummary;
        printNote.Visibility = p.PrintEnabled ? Visibility.Visible : Visibility.Collapsed;

        var f = model.Prepared;
        void Size(CheckBox box, ShareFile? file) => sizes[box].Text = all || file == null ? "" : file.Summary;
        Size(main, f?.Main); Size(ig, f?.Instagram); Size(png, f?.Png); Size(print, f?.Print); Size(pdf, f?.Pdf); Size(original, f?.Original);
        bool ready = all || f != null;
        making.Visibility = ready ? Visibility.Collapsed : Visibility.Visible;
        if (all) total.Text = $"{model.Items.Count} pages.";
        else if (f == null) total.Text = "Making the pictures…";
        else
        {
            var chosen = model.ChosenShareFiles();
            total.Text = (chosen.Count == 1 ? "1 file" : $"{chosen.Count} files") + ", " + Names.FileSize(chosen.Sum(x => x.Bytes)) + " in all.";
        }
        folderNote.Text = model.DestinationNote;
        useDefault.Visibility = string.IsNullOrEmpty(p.SaveFolder) ? Visibility.Collapsed : Visibility.Visible;
        export.IsEnabled = !model.Exporting && (all ? model.Items.Count > 0 : model.SelectedItem != null);
    }
}
