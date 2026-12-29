using System.IO;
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
    readonly Button useDefault, export, profileButton;
    readonly CheckBox sign = new() { Content = "Sign these pictures" };
    readonly TextBlock inFiles = Text("", 12, true);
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
        scope.Visibility = model.VisibleItems.Count > 1 ? Visibility.Visible : Visibility.Collapsed;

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

        // what other apps will see in the pictures (user, Dec 19)
        model.SignShare = true;
        sign.Click += (_, _) => { model.SignShare = sign.IsChecked == true; model.PrepareShareFiles(); Update(); };
        profileButton = Btn("Edit Artist Profile…", () => { new ArtistDialog(this, model).ShowDialog(); model.PrepareShareFiles(); Update(); });
        inFiles.TextWrapping = TextWrapping.Wrap;
        var filesTop = new DockPanel();
        DockPanel.SetDock(profileButton, Dock.Right);
        filesTop.Children.Add(profileButton);
        filesTop.Children.Add(Text("In the files", 14, false, FontWeights.SemiBold));
        var inFilesBox = VStack(6, filesTop, sign, inFiles);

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

        var content = VStack(12, heading, scope, card, making, total, inFilesBox, folder, buttons);
        content.Margin = new Thickness(24);
        Content = content;

        model.Changed += OnModelChanged;
        Closed += (_, _) => model.Changed -= OnModelChanged;
        model.PrepareShareFiles();
        Update();
        if (model.Prefs.ArtistName.Length == 0 && !model.Prefs.ArtistAsked)     // the first share: offer to sign pictures
        {
            model.Prefs.ArtistAsked = true;
            model.SavePrefs();
            Loaded += (_, _) => Dispatcher.BeginInvoke(() => { new ArtistDialog(this, model).ShowDialog(); model.PrepareShareFiles(); Update(); });
        }
        else if (model.ArtistDueForCheck)                                       // once a year: is it still right?
        {
            Loaded += (_, _) => Dispatcher.BeginInvoke(() =>
            {
                var answer = MessageBox.Show(this,
                    model.ArtistSummary + "\n\nIt goes into every picture you share or export.\n\nChoose Yes if it's still right, or No to update it.",
                    "Is your artist profile still right?", MessageBoxButton.YesNo, MessageBoxImage.Question);
                if (answer == MessageBoxResult.Yes) model.ConfirmArtist();
                else { new ArtistDialog(this, model).ShowDialog(); model.PrepareShareFiles(); Update(); }
            });
        }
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
        if (all) total.Text = $"{model.VisibleItems.Count} pages.";
        else if (f == null) total.Text = "Making the pictures…";
        else
        {
            var chosen = model.ChosenShareFiles();
            total.Text = (chosen.Count == 1 ? "1 file" : $"{chosen.Count} files") + ", " + Names.FileSize(chosen.Sum(x => x.Bytes)) + " in all.";
        }
        var item = model.SelectedItem;
        var signature = Signature.Make(p, all ? null : item?.Details);
        sign.Visibility = signature != null ? Visibility.Visible : Visibility.Collapsed;
        sign.IsChecked = model.SignShare;
        profileButton.Content = p.ArtistName.Length > 0 ? "Edit Artist Profile…" : "Add Your Name…";
        var lines = new List<string>();
        if (all) lines.Add("Title: each page's name\nDescription: each page's description, media and date");
        else if (item != null)
        {
            lines.Add("Title: " + item.Name);
            if (item.Details.Caption() is { Length: > 0 } c) lines.Add("Description: " + c.Replace("\n\n", " "));
        }
        if (signature != null && model.SignShare) foreach (var (label, value) in signature.Lines()) lines.Add(label + ": " + value);
        inFiles.Text = string.Join("\n", lines);
        folderNote.Text = model.DestinationNote;
        useDefault.Visibility = string.IsNullOrEmpty(p.SaveFolder) ? Visibility.Collapsed : Visibility.Visible;
        export.IsEnabled = !model.Exporting && (all ? model.VisibleItems.Count > 0 : model.SelectedItem != null);
    }
}

/// The artist profile: set up once, then written into every picture shared or exported (user, Dec 19).
public sealed class ArtistDialog : Window
{
    public ArtistDialog(Window owner, AppModel model)
    {
        Owner = owner;
        Title = "Artist Profile";
        Width = 440;
        SizeToContent = SizeToContent.Height;
        ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        ShowInTaskbar = false;
        var p = model.Prefs;
        bool firstTime = p.ArtistName.Length == 0, yearly = model.ArtistDueForCheck;
        TextBox Field(string value) => new() { Text = value, Padding = new Thickness(8, 5, 8, 6) };
        var name = Field(p.ArtistName); var link = Field(p.ArtistLink); var email = Field(p.ArtistEmail);
        var preview = Text("", 13);
        preview.TextWrapping = TextWrapping.Wrap;
        void Show()
        {
            var probe = new Preferences { ArtistName = name.Text, ArtistLink = link.Text, ArtistEmail = email.Text };
            preview.Text = Signature.Make(probe, null) is { } s
                ? string.Join("\n", s.Lines().Select(l => l.Label + ": " + l.Value))
                : "Type your name to see what your pictures will say.";
        }
        name.TextChanged += (_, _) => Show(); link.TextChanged += (_, _) => Show(); email.TextChanged += (_, _) => Show();
        Show();
        var intro = Text("Added to every picture you share or export, so leave out anything you'd rather not give out. Saved on this computer, with no account or upload.", 13, true);
        intro.TextWrapping = TextWrapping.Wrap;
        var note = Text("The copyright year is the year a picture is shared. Turn off Sign These Pictures to leave it off one share. A piece someone else made can name its own artist under About the Piece.", 12, true);
        note.TextWrapping = TextWrapping.Wrap;
        var save = Btn("Save", () => { model.SaveArtist(name.Text, link.Text, email.Text); Close(); }, accent: true);
        var cancel = Btn(firstTime ? "Not Now" : "Cancel", Close);
        save.IsDefault = true; cancel.IsCancel = true; save.MinWidth = 110; cancel.MinWidth = 110;
        var buttons = HStack(8, cancel, save);
        buttons.HorizontalAlignment = HorizontalAlignment.Right;
        var due = Text("It's been a year. Check these are still right, then Save.", 13);
        due.Foreground = new SolidColorBrush(Color.FromRgb(0xC8, 0x6A, 0x10));
        due.Visibility = yearly ? Visibility.Visible : Visibility.Collapsed;
        var content = VStack(10, Text("Artist Profile", 20, false, FontWeights.SemiBold), due, intro,
            Text("Name", 12, true), name, Text("Website or social", 12, true), link, Text("Email (optional)", 12, true), email,
            Card(VStack(4, Text("Each picture you share will say", 12, true), preview)), note, buttons);
        content.Margin = new Thickness(24);
        Content = content;
        Loaded += (_, _) => name.Focus();
    }
}

/// Send Feedback (Dec 21, 2026): a problem, an idea, a question. Lists everything that goes with the message.
public sealed class FeedbackDialog : Window
{
    public FeedbackDialog(Window owner, AppModel model, PhotoItem? page)
    {
        Owner = owner;
        Title = "Send Feedback";
        Width = 520;
        SizeToContent = SizeToContent.Height;
        ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        ShowInTaskbar = false;
        var about = Feedback.About(Program.Version);
        var problems = ProblemLog.Entries;

        var kinds = new ComboBox { Padding = new Thickness(8, 5, 8, 6) };
        foreach (var (_, title) in FeedbackReport.Kinds) kinds.Items.Add(title);
        kinds.SelectedIndex = page != null ? 0 : 1;
        var message = new TextBox
        {
            AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 120, MaxHeight = 240,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(8, 5, 8, 6),
        };
        var contact = new TextBox { Padding = new Thickness(8, 5, 8, 6), Text = model.Prefs.FeedbackContact };
        var contactNote = Text("Only if you'd like a reply.", 12, true);
        var picture = new CheckBox { Content = page != null ? "“" + page.Name + "”: the photo, cleaned and transparent pictures as you see them, with the corners and adjustments" : "", IsChecked = page != null };
        picture.Visibility = page != null ? Visibility.Visible : Visibility.Collapsed;
        var log = new CheckBox { Content = "Recent problems (" + problems.Count + ")", IsChecked = true };
        log.Visibility = problems.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        var logText = new TextBox
        {
            Text = string.Join("\n", problems.TakeLast(30)), IsReadOnly = true, FontFamily = new FontFamily("Consolas"), FontSize = 11,
            MaxHeight = 120, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Visibility = Visibility.Collapsed,
        };
        var showLog = Btn("Show", () => logText.Visibility = logText.Visibility == Visibility.Visible ? Visibility.Collapsed : Visibility.Visible);
        showLog.Visibility = log.Visibility;
        var logRow = new DockPanel();
        DockPanel.SetDock(showLog, Dock.Right);
        logRow.Children.Add(showLog);
        logRow.Children.Add(log);
        // the page's three pictures, made now so the form can show them small, and sent as they are
        Dictionary<string, string>? pictures = null;
        var thumbs = new UniformGrid { Columns = 3, Visibility = page != null ? Visibility.Visible : Visibility.Collapsed, Margin = new Thickness(0, 4, 0, 4) };
        var thumbImages = new Dictionary<string, Image>();
        foreach (var (kind, title) in Feedback.PictureKinds)
        {
            var img = new Image { Height = 90, Stretch = Stretch.Uniform };
            thumbImages[kind] = img;
            var holder = new Border { Height = 90, Margin = new Thickness(3, 0, 3, 0), Child = img,
                Background = kind == "transparent" ? ImageCanvas.CheckerBrush : Brushes.Transparent };
            thumbs.Children.Add(VStack(3, holder, Text(title, 11, true)));
        }
        picture.Click += (_, _) => thumbs.Visibility = picture.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
        if (page != null)
            Task.Run(() => Feedback.PagePictures(model.Codec, page)).ContinueWith(t =>
            {
                pictures = t.Result;
                foreach (var (kind, data) in pictures)
                {
                    if (!thumbImages.TryGetValue(kind, out var img)) continue;
                    var bmp = new System.Windows.Media.Imaging.BitmapImage();
                    bmp.BeginInit();
                    bmp.StreamSource = new MemoryStream(Convert.FromBase64String(data));
                    bmp.DecodePixelHeight = 180;
                    bmp.CacheOption = System.Windows.Media.Imaging.BitmapCacheOption.OnLoad;
                    bmp.EndInit();
                    img.Source = bmp;
                }
            }, TaskScheduler.FromCurrentSynchronizationContext());
        var privacy = Text(Feedback.PrivacySummary + " ", 12, true);
        privacy.TextWrapping = TextWrapping.Wrap;
        var policy = new System.Windows.Documents.Hyperlink(new System.Windows.Documents.Run("Privacy Policy"));
        policy.Click += (_, _) => Ui.Open(Feedback.PrivacyUrl);
        privacy.Inlines.Add(policy);
        var aboutText = Text("App: Clean Page " + about.Version + "\nDevice: " + about.Platform + " (" + about.Device + ")\nSystem: " + about.Os, 13);
        var note = Text("Nothing else is sent: no other pages or photos, and no page names, descriptions or notes." + (problems.Count == 0 ? "" : " “Recent problems” lists errors Clean Page ran into on this computer, such as a photo it couldn't open. It never includes file or page names."), 12, true);
        note.TextWrapping = TextWrapping.Wrap;

        var send = Btn("Send", () => { }, accent: true);
        var cancel = Btn("Cancel", Close);
        send.IsDefault = true; cancel.IsCancel = true; send.MinWidth = 110; cancel.MinWidth = 110;
        void Check()
        {
            bool emailOk = Feedback.LooksLikeEmail(contact.Text);
            contactNote.Text = emailOk ? "Only if you'd like a reply." : "That email address doesn't look right.";
            send.IsEnabled = message.Text.Trim().Length > 0 && emailOk;
        }
        message.TextChanged += (_, _) => Check();
        contact.TextChanged += (_, _) => Check();
        Check();
        send.Click += async (_, _) =>
        {
            send.IsEnabled = false;
            var r = new FeedbackReport
            {
                Kind = FeedbackReport.Kinds[Math.Max(0, kinds.SelectedIndex)].Kind,
                Message = message.Text.Trim(), Contact = contact.Text.Trim(),
                Platform = about.Platform, Version = about.Version, Os = about.Os, Device = about.Device,
                Details = "Pages: " + model.Items.Count + "\nLanguage: " + System.Globalization.CultureInfo.CurrentUICulture.Name,
                Log = log.IsChecked == true ? string.Join("\n", problems) : "",
            };
            string? photo = picture.IsChecked == true ? page?.Path : null;
            model.Prefs.FeedbackContact = contact.Text.Trim();
            model.SavePrefs();
            var ready = pictures;
            bool saved = await Task.Run(() =>
            {
                if (photo != null && page != null && (ready ?? Feedback.PagePictures(model.Codec, page)) is { Count: > 0 } made) r.Pictures = made;
                if (photo != null && page != null) r.Details += "\n\n" + Feedback.PageSettings(page);
                return Feedback.Save(r);
            });
            if (!saved)
            {
                MessageBox.Show(this, "Your message couldn't be saved. Is the disk full?", "Send Feedback");
                send.IsEnabled = true;
                return;
            }
            int left = await Feedback.SendWaitingAsync();
            MessageBox.Show(this, left == 0 ? "Thank you for the feedback!  We have received your message. ✅"
                : "Thank you for the feedback! Your message is saved and will be sent the next time Clean Page is online.", "Send Feedback");
            Close();
        };
        var buttons = HStack(8, cancel, send);
        buttons.HorizontalAlignment = HorizontalAlignment.Right;
        var content = VStack(10, Text("Send Feedback", 20, false, FontWeights.SemiBold), kinds,
            Text("Your message", 12, true), message, Text("Email (optional)", 12, true), contact, contactNote,
            Card(VStack(6, Text("Sent with your message", 12, true), aboutText, picture, thumbs, logRow, logText, note)), privacy, buttons);
        content.Margin = new Thickness(24);
        Content = content;
        Loaded += (_, _) => message.Focus();
    }
}
