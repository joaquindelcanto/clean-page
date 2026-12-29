using Gtk;
using static CleanPage.Linux.Ui;

namespace CleanPage.Linux;

/// Asks about a newly imported photo: its name, when it was made, the media, a description and notes. The fields
/// start with the defaults (the file's name, the photo's date, the last media used); Skip keeps them.
/// Same wording as the Mac's NewPieceSheet (macOS/Sources/Views.swift).
public sealed class NamingDialog
{
    readonly Adw.Dialog dialog = Adw.Dialog.New();
    readonly AppModel model;
    readonly PhotoItem item;
    readonly Picture picture = Picture.New();
    bool decided;

    public NamingDialog(MainWindow win, PhotoItem item, System.Action closed)
    {
        model = win.Model;
        this.item = item;
        dialog.SetTitle("About This Piece");
        dialog.SetContentWidth(640);

        var d = item.Details;
        var name = Adw.EntryRow.New();
        name.SetTitle("Name for the saved files");
        name.SetText(item.Name);
        var date = Adw.EntryRow.New();
        date.SetTitle("Date or year made");
        date.SetText(d.DateMade);
        var media = Adw.EntryRow.New();
        media.SetTitle("Media");
        media.SetText(d.Media);
        var used = model.UsedMedia;
        if (used.Count > 0)
        {
            var list = VBox(2);
            var popover = Popover.New();
            foreach (var m in used)
            {
                var b = Button.NewWithLabel(m);
                b.AddCssClass("flat");
                b.OnClicked += (_, _) => { media.SetText(m); popover.Popdown(); };
                list.Append(b);
            }
            Margins(list, 6);
            popover.SetChild(list);
            var pick = MenuButton.New();
            pick.SetIconName("pan-down-symbolic");
            pick.AddCssClass("flat");
            pick.Valign = Align.Center;
            pick.TooltipText = "Media you've used before";
            pick.SetPopover(popover);
            media.AddSuffix(pick);
        }
        var group = Adw.PreferencesGroup.New();
        group.Add(name);
        group.Add(date);
        group.Add(media);
        var dateNote = Ui.Text("The date is filled in from the photo's date. Change it to when the piece was made.", "dim-label", "caption");
        TextView about = TextView.New(), notes = TextView.New();
        about.GetBuffer().Text = d.About;
        notes.GetBuffer().Text = d.Notes;
        var note = Ui.Text("The name, date, media and description are added to the saved pictures. Notes stay in Clean Page.", "dim-label", "caption");
        var fields = VBox(10, group, dateNote, Area("Description", about), Area("Notes", notes), note);
        fields.Hexpand = true;

        picture.ContentFit = ContentFit.Contain;
        picture.SetSizeRequest(200, 260);
        picture.Valign = Align.Start;
        ShowPicture();

        var skip = Btn("Skip", () => { decided = true; model.SkipNaming(item.Id); dialog.Close(); });
        skip.TooltipText = "Keep the name and details shown when the photo was added";
        var save = Btn("Save", () =>
        {
            decided = true;
            model.FinishNaming(item.Id, name.GetText(), new PageDetails(date.GetText().Trim(), media.GetText().Trim(),
                (about.GetBuffer().Text ?? "").Trim(), (notes.GetBuffer().Text ?? "").Trim()));
            dialog.Close();
        }, "suggested-action");
        var header = Adw.HeaderBar.New();
        header.ShowStartTitleButtons = false;
        header.ShowEndTitleButtons = false;
        header.PackStart(skip);
        header.PackEnd(save);
        if (model.NamingProgress is { Length: > 0 } progress)
        {
            var title = Adw.WindowTitle.New("About This Piece", progress);
            header.SetTitleWidget(title);
        }

        var body = HBox(20, picture, fields);
        Margins(body, 18);
        var content = VBox(0, body);
        if (model.NamingSeveral)
        {
            var skipAll = Btn("Skip All", () => { decided = true; model.SkipAllNaming(); dialog.Close(); }, "flat");
            skipAll.TooltipText = "Keep the defaults for this and the other new photos";
            skipAll.Halign = Align.End;
            skipAll.MarginEnd = 18; skipAll.MarginBottom = 12;
            content.Append(skipAll);
        }
        var scroll = ScrolledWindow.New();
        scroll.SetPolicy(PolicyType.Never, PolicyType.Automatic);
        scroll.SetChild(content);
        scroll.PropagateNaturalHeight = true;
        var view = Adw.ToolbarView.New();
        view.AddTopBar(header);
        view.SetContent(scroll);
        dialog.SetChild(view);
        dialog.SetDefaultWidget(save);
        name.OnEntryActivated += (_, _) => save.Activate();

        model.Changed += OnModelChanged;
        dialog.OnClosed += (_, _) =>
        {
            model.Changed -= OnModelChanged;
            if (!decided) model.SkipNaming(item.Id);       // closed with Escape: keep the defaults
            closed();
        };
        dialog.Present(win.Window);
        name.GrabFocus();
    }

    static Widget Area(string title, TextView view)
    {
        view.WrapMode = WrapMode.WordChar;
        view.TopMargin = 6; view.BottomMargin = 6; view.LeftMargin = 8; view.RightMargin = 8;
        var scroll = ScrolledWindow.New();
        scroll.SetChild(view);
        scroll.SetPolicy(PolicyType.Never, PolicyType.Automatic);
        scroll.SetSizeRequest(-1, 64);
        var frame = Frame.New(null);
        frame.SetChild(scroll);
        var label = Ui.Text(title, "caption", "dim-label");
        return VBox(4, label, frame);
    }

    void OnModelChanged(Change c) { if ((c & Change.Rows) != 0) ShowPicture(); }

    /// The photo as it was added (its thumbnail arrives a moment after the photo).
    void ShowPicture()
    {
        if (item.Thumbnail is { } t) picture.SetPaintable(MainWindow.Texture(t.Rotated(item.Rotation)));
    }
}

/// Share / Export for the selected page, like the phone's Share screen: which pictures to make, each with its size,
/// and where they go. With several pages, all of them can be exported at once.
public sealed class ShareDialog
{
    readonly Adw.Dialog dialog = Adw.Dialog.New();
    readonly AppModel model;
    readonly MainWindow win;
    readonly ToggleButton thisPage = ToggleButton.NewWithLabel("This Page"), allPages = ToggleButton.NewWithLabel("");
    readonly Adw.ActionRow mainRow = Adw.ActionRow.New();
    readonly Adw.SwitchRow igRow = Adw.SwitchRow.New(), pngRow = Adw.SwitchRow.New(), printRow = Adw.SwitchRow.New(), pdfRow = Adw.SwitchRow.New(),
        originalRow = Adw.SwitchRow.New(), prefixRow = Adw.SwitchRow.New();
    readonly Adw.PreferencesGroup files = Adw.PreferencesGroup.New();
    readonly Adw.ActionRow folderRow = Adw.ActionRow.New();
    readonly Button useDefault, export;
    readonly Spinner spinner = Spinner.New();
    readonly Adw.PreferencesGroup inFiles = Adw.PreferencesGroup.New();
    readonly Adw.SwitchRow signRow = Adw.SwitchRow.New();
    readonly Button profileButton;
    readonly List<Widget> fileLines = new();
    bool all, syncing;

    public ShareDialog(MainWindow win)
    {
        this.win = win;
        model = win.Model;
        dialog.SetTitle("Share / Export");
        dialog.SetContentWidth(460);

        var header = Adw.HeaderBar.New();
        header.SetTitleWidget(Adw.WindowTitle.New("Share / Export", model.SelectedItem?.Name ?? ""));

        allPages.SetLabel(model.ExportAllTitle);
        allPages.SetGroup(thisPage);
        thisPage.Active = true;
        thisPage.OnToggled += (_, _) => { if (!syncing) { all = !thisPage.Active; Update(); } };
        var scope = HBox(0, thisPage, allPages);
        scope.AddCssClass("linked");
        scope.Halign = Align.Center;
        scope.Visible = model.VisibleItems.Count > 1;

        mainRow.SetTitle("Cleaned picture");
        files.SetHeaderSuffix(spinner);
        files.Add(mainRow);
        void Pref(Adw.SwitchRow row, string title, Action<bool> set)
        {
            row.SetTitle(title);
            row.OnNotify += (_, a) =>
            {
                if (syncing || a.Pspec.GetName() != "active") return;
                set(row.GetActive());
                model.SavePrefs();
                Update();
            };
            files.Add(row);
        }
        Pref(igRow, "3:4 version for Instagram", v => model.Prefs.AlsoInstagram = v);
        Pref(pngRow, "Transparent PNG", v => model.Prefs.AlsoPNG = v);
        Pref(printRow, "Print size version", v => model.Prefs.PrintEnabled = v);
        Pref(pdfRow, "Also as a PDF", v => model.Prefs.PrintPDF = v);
        Pref(originalRow, "Original photo", v => model.Prefs.AlsoOriginal = v);
        Pref(prefixRow, "Start its name with [ORIGINAL]", v => model.Prefs.OriginalPrefix = v);

        // what other apps will see in the pictures (user, Dec 19)
        model.SignShare = true;
        inFiles.SetTitle("In the files");
        profileButton = Btn("Edit Artist Profile…", () => new ArtistDialog(win.Window, model, () => { model.PrepareShareFiles(); Update(); }), "flat");
        profileButton.Valign = Align.Center;
        inFiles.SetHeaderSuffix(profileButton);
        signRow.SetTitle("Sign these pictures");
        signRow.OnNotify += (_, a) =>
        {
            if (syncing || a.Pspec.GetName() != "active") return;
            model.SignShare = signRow.GetActive();
            model.PrepareShareFiles();
            Update();
        };
        inFiles.Add(signRow);

        var place = Adw.PreferencesGroup.New();
        folderRow.SetTitle("Export to");
        var choose = Btn("Choose…", () => win.ChooseFolder());
        choose.Valign = Align.Center;
        useDefault = Btn("Default", () => model.SetSaveFolder(null));
        useDefault.Valign = Align.Center;
        useDefault.TooltipText = "Export to Pictures › Clean Page";
        folderRow.AddSuffix(useDefault);
        folderRow.AddSuffix(choose);
        place.Add(folderRow);

        export = Btn("Export", () => { model.Export(all); dialog.Close(); }, "suggested-action", "pill");
        export.Halign = Align.Center;

        var body = VBox(18, scope, files, inFiles, place, export);
        Margins(body, 18);
        var scroll = ScrolledWindow.New();
        scroll.SetPolicy(PolicyType.Never, PolicyType.Automatic);
        scroll.SetChild(body);
        scroll.PropagateNaturalHeight = true;
        var view = Adw.ToolbarView.New();
        view.AddTopBar(header);
        view.SetContent(scroll);
        dialog.SetChild(view);
        dialog.SetDefaultWidget(export);

        model.Changed += OnModelChanged;
        dialog.OnClosed += (_, _) => model.Changed -= OnModelChanged;
        model.PrepareShareFiles();
        Update();
        dialog.Present(win.Window);
        if (model.Prefs.ArtistName.Length == 0 && !model.Prefs.ArtistAsked)     // the first share: offer to sign pictures
        {
            model.Prefs.ArtistAsked = true;
            model.SavePrefs();
            new ArtistDialog(win.Window, model, () => { model.PrepareShareFiles(); Update(); });
        }
        else if (model.ArtistDueForCheck)                                       // once a year: is it still right?
        {
            var check = Adw.AlertDialog.New("Is your artist profile still right?",
                model.ArtistSummary + "\n\nIt goes into every picture you share or export.");
            check.AddResponse("update", "Update…");
            check.AddResponse("right", "Still Right");
            check.SetDefaultResponse("right");
            check.SetCloseResponse("right");
            check.OnResponse += (_, a) =>
            {
                if (a.Response == "update") new ArtistDialog(win.Window, model, () => { model.PrepareShareFiles(); Update(); });
                else model.ConfirmArtist();
            };
            check.Present(win.Window);
        }
    }

    void OnModelChanged(Change c) { if ((c & (Change.Share | Change.Preferences)) != 0) Update(); }

    void Update()
    {
        syncing = true;
        try
        {
            var p = model.Prefs;
            igRow.SetActive(p.AlsoInstagram);
            pngRow.SetActive(p.AlsoPNG);
            printRow.SetActive(p.PrintEnabled);
            pdfRow.SetActive(p.PrintPDF);
            pdfRow.Visible = p.PrintEnabled;
            originalRow.SetActive(p.AlsoOriginal);
            prefixRow.SetActive(p.OriginalPrefix);
            prefixRow.Visible = p.AlsoOriginal;

            var f = model.Prepared;
            string Size(ShareFile? file) => all || file == null ? "" : file.Summary;
            mainRow.SetSubtitle(Size(f?.Main));
            igRow.SetSubtitle(Size(f?.Instagram));
            pngRow.SetSubtitle(Size(f?.Png));
            printRow.SetSubtitle(all ? "Each piece's print size is set under Print Size." : (f?.Print?.Summary is { } s ? s + " · " : "") + model.PrintSummary);
            pdfRow.SetSubtitle(Size(f?.Pdf) is { Length: > 0 } pdf ? pdf : "A page exactly the print size, ready for a printer or print shop");
            originalRow.SetSubtitle(Size(f?.Original) is { Length: > 0 } o ? o : "A copy of the photo exactly as it was taken");
            prefixRow.SetSubtitle(p.OriginalPrefix ? "Exported as “[ORIGINAL] name”" : "Exported as “name original”");
            bool ready = all || f != null;
            spinner.Visible = !ready;
            spinner.Spinning = !ready;
            if (all) files.SetDescription($"{model.VisibleItems.Count} pages.");
            else if (f == null) files.SetDescription("Making the pictures…");
            else
            {
                var chosen = model.ChosenShareFiles();
                files.SetDescription((chosen.Count == 1 ? "1 file" : $"{chosen.Count} files") + ", " + Names.FileSize(chosen.Sum(x => x.Bytes)) + " in all.");
            }
            var item = model.SelectedItem;
            var signature = Signature.Make(p, all ? null : item?.Details);
            signRow.Visible = signature != null;
            signRow.SetActive(model.SignShare);
            profileButton.SetLabel(p.ArtistName.Length > 0 ? "Edit Artist Profile…" : "Add Your Name…");
            foreach (var w in fileLines) inFiles.Remove(w);
            fileLines.Clear();
            var lines = new List<(string, string)>();
            if (all) { lines.Add(("Title", "Each page's name")); lines.Add(("Description", "Each page's description, media and date")); }
            else if (item != null)
            {
                lines.Add(("Title", item.Name));
                if (item.Details.Caption() is { Length: > 0 } c) lines.Add(("Description", c.Replace("\n\n", " ")));
            }
            if (signature != null && model.SignShare) lines.AddRange(signature.Lines());
            foreach (var (label, value) in lines)
            {
                var row = Adw.ActionRow.New();
                row.SetTitle(GLib.Markup.EscapeText(value));
                row.SetSubtitle(label);
                row.AddCssClass("property");
                inFiles.Add(row);
                fileLines.Add(row);
            }
            folderRow.SetSubtitle(model.DestinationNote);
            useDefault.Visible = !string.IsNullOrEmpty(p.SaveFolder);
            export.Sensitive = !model.Exporting && (all ? model.VisibleItems.Count > 0 : model.SelectedItem != null);
        }
        finally { syncing = false; }
    }
}

/// The artist profile: set up once, then written into every picture shared or exported (user, Dec 19).
public sealed class ArtistDialog
{
    public ArtistDialog(Gtk.Window parent, AppModel model, Action? done)
    {
        var dialog = Adw.Dialog.New();
        dialog.SetTitle("Artist Profile");
        dialog.SetContentWidth(440);
        var p = model.Prefs;
        bool firstTime = p.ArtistName.Length == 0, yearly = model.ArtistDueForCheck;
        Adw.EntryRow Field(string title, string value) { var r = Adw.EntryRow.New(); r.SetTitle(title); r.SetText(value); return r; }
        var name = Field("Name", p.ArtistName);
        var link = Field("Website or social", p.ArtistLink);
        var email = Field("Email (optional)", p.ArtistEmail);
        var group = Adw.PreferencesGroup.New();
        group.SetDescription((yearly ? "It's been a year. Check these are still right, then Save.\n\n" : "") +
                             "Added to every picture you share or export, so leave out anything you'd rather not give out. Saved on this computer, with no account or upload.");
        group.Add(name); group.Add(link); group.Add(email);
        var preview = Text("");
        preview.Wrap = true;
        preview.Xalign = 0;
        preview.Selectable = true;
        var previewGroup = Adw.PreferencesGroup.New();
        previewGroup.SetTitle("Each picture you share will say");
        previewGroup.SetDescription("The copyright year is the year a picture is shared. Turn off Sign These Pictures to leave it off one share. A piece someone else made can name its own artist under About the Piece.");
        var frame = Frame.New(null);
        Margins(preview, 12);
        frame.SetChild(preview);
        previewGroup.Add(frame);
        void Show()
        {
            var probe = new Preferences { ArtistName = name.GetText(), ArtistLink = link.GetText(), ArtistEmail = email.GetText() };
            preview.SetText(Signature.Make(probe, null) is { } s
                ? string.Join("\n", s.Lines().Select(l => l.Label + ": " + l.Value))
                : "Type your name to see what your pictures will say.");
        }
        name.OnChanged += (_, _) => Show(); link.OnChanged += (_, _) => Show(); email.OnChanged += (_, _) => Show();
        Show();
        var header = Adw.HeaderBar.New();
        header.SetShowEndTitleButtons(false);
        header.SetShowStartTitleButtons(false);
        var cancel = Btn(firstTime ? "Not Now" : "Cancel", () => dialog.Close());
        var save = Btn("Save", () => { model.SaveArtist(name.GetText(), link.GetText(), email.GetText()); dialog.Close(); }, "suggested-action");
        header.PackStart(cancel);
        header.PackEnd(save);
        var body = VBox(18, group, previewGroup);
        Margins(body, 18);
        var view = Adw.ToolbarView.New();
        view.AddTopBar(header);
        view.SetContent(body);
        dialog.SetChild(view);
        dialog.SetDefaultWidget(save);
        dialog.OnClosed += (_, _) => done?.Invoke();
        dialog.Present(parent);
    }
}

/// Send Feedback (Dec 21, 2026): a problem, an idea, a question. Lists everything that goes with the message.
public sealed class FeedbackDialog
{
    public FeedbackDialog(Gtk.Window parent, AppModel model, PhotoItem? page)
    {
        var dialog = Adw.Dialog.New();
        dialog.SetTitle("Send Feedback");
        dialog.SetContentWidth(500);
        var about = Feedback.About(Program.Version);
        var problems = ProblemLog.Entries;

        var kind = Adw.ComboRow.New();
        kind.SetTitle("Kind");
        kind.SetModel(StringList.New(FeedbackReport.Kinds.Select(k => k.Title).ToArray()));
        kind.SetSelected(page != null ? 0u : 1u);
        var kindGroup = Adw.PreferencesGroup.New();
        kindGroup.Add(kind);

        var message = TextView.New();
        message.WrapMode = WrapMode.WordChar;
        message.TopMargin = message.BottomMargin = 8;
        message.LeftMargin = message.RightMargin = 10;
        var scroll = ScrolledWindow.New();
        scroll.SetChild(message);
        scroll.SetSizeRequest(-1, 140);
        scroll.AddCssClass("card");
        var messageGroup = Adw.PreferencesGroup.New();
        messageGroup.SetTitle("Your message");
        messageGroup.Add(scroll);

        var contact = Adw.EntryRow.New();
        contact.SetTitle("Email (optional)");
        contact.SetText(model.Prefs.FeedbackContact);
        var contactGroup = Adw.PreferencesGroup.New();
        contactGroup.SetDescription("Only if you'd like a reply.");
        contactGroup.Add(contact);

        var sentWith = Adw.PreferencesGroup.New();
        sentWith.SetTitle("Sent with your message");
        sentWith.SetDescription("Nothing else is sent: no other pages or photos, and no page names, descriptions or notes." + (problems.Count == 0 ? "" : " “Recent problems” lists errors Clean Page ran into on this computer, such as a photo it couldn't open. It never includes file or page names."));
        foreach (var (label, value) in new[] { ("App", "Clean Page " + about.Version), ("Device", about.Platform + " (" + about.Device + ")"), ("System", about.Os) })
        {
            var row = Adw.ActionRow.New();
            row.SetTitle(GLib.Markup.EscapeText(value));
            row.SetSubtitle(label);
            row.AddCssClass("property");
            sentWith.Add(row);
        }
        var picture = Adw.SwitchRow.New();
        if (page != null)
        {
            picture.SetTitle(GLib.Markup.EscapeText("“" + page.Name + "”: pictures and settings"));
            picture.SetSubtitle("The photo, cleaned and transparent pictures as you see them, with the corners and adjustments");
            picture.SetActive(true);
            sentWith.Add(picture);
        }
        // the page's three pictures, made now so the form can show them small, and sent as they are
        Dictionary<string, string>? pictures = null;
        var thumbs = Box.New(Orientation.Horizontal, 10);
        thumbs.Homogeneous = true;
        Margins(thumbs, 10);
        var thumbPictures = new Dictionary<string, Picture>();
        foreach (var (k, title) in Feedback.PictureKinds)
        {
            var pic = Picture.New();
            pic.ContentFit = ContentFit.Contain;
            pic.SetSizeRequest(-1, 90);
            pic.Overflow = Overflow.Hidden;
            pic.AddCssClass("thumb");
            if (k == "transparent") pic.AddCssClass("checkerboard");
            thumbPictures[k] = pic;
            var caption = Label.New(title);
            caption.AddCssClass("caption"); caption.AddCssClass("dim-label");
            thumbs.Append(VBox(4, pic, caption));
        }
        var thumbRow = Adw.PreferencesRow.New();
        thumbRow.Activatable = false;
        thumbRow.SetChild(thumbs);
        if (page != null)
        {
            sentWith.Add(thumbRow);
            picture.OnNotify += (_, e) => { if (e.Pspec.GetName() == "active") thumbRow.Visible = picture.GetActive(); };
            Task.Run(() =>
            {
                var made = Feedback.PagePictures(model.Codec, page);
                GLib.Functions.IdleAdd(GLib.Constants.PRIORITY_DEFAULT_IDLE, () =>
                {
                    pictures = made;
                    foreach (var (k, data) in made)
                        if (thumbPictures.TryGetValue(k, out var pic))
                            try { pic.SetPaintable(Gdk.Texture.NewFromBytes(GLib.Bytes.New(Convert.FromBase64String(data)))); } catch { }
                    return false;
                });
            });
        }
        var log = Adw.SwitchRow.New();
        if (problems.Count > 0)
        {
            log.SetTitle("Recent problems (" + problems.Count + ")");
            log.SetActive(true);
            sentWith.Add(log);
            var list = Adw.ExpanderRow.New();
            list.SetTitle("Show recent problems");
            var text = Label.New(string.Join("\n", problems.TakeLast(30)));
            text.Wrap = true; text.Xalign = 0; text.Selectable = true;
            text.AddCssClass("monospace"); text.AddCssClass("caption");
            Margins(text, 10);
            list.AddRow(text);
            sentWith.Add(list);
        }

        var header = Adw.HeaderBar.New();
        header.SetShowEndTitleButtons(false);
        header.SetShowStartTitleButtons(false);
        var cancel = Btn("Cancel", () => dialog.Close());
        var send = Btn("Send", () => { }, "suggested-action");
        header.PackStart(cancel);
        header.PackEnd(send);
        string Typed() { message.Buffer!.GetBounds(out var a, out var b); return message.Buffer.GetText(a, b, false).Trim(); }
        void Check()
        {
            bool emailOk = Feedback.LooksLikeEmail(contact.GetText());
            contactGroup.SetDescription(emailOk ? "Only if you'd like a reply." : "That email address doesn't look right.");
            send.Sensitive = Typed().Length > 0 && emailOk;
        }
        message.Buffer!.OnChanged += (_, _) => Check();
        contact.OnChanged += (_, _) => Check();
        Check();
        send.OnClicked += (_, _) =>
        {
            send.Sensitive = false;
            var r = new FeedbackReport
            {
                Kind = FeedbackReport.Kinds[(int)Math.Min(kind.GetSelected(), 3u)].Kind,
                Message = Typed(), Contact = contact.GetText().Trim(),
                Platform = about.Platform, Version = about.Version, Os = about.Os, Device = about.Device,
                Details = "Pages: " + model.Items.Count + "\nLanguage: " + System.Globalization.CultureInfo.CurrentUICulture.Name,
                Log = problems.Count > 0 && log.GetActive() ? string.Join("\n", problems) : "",
            };
            string? photo = page != null && picture.GetActive() ? page.Path : null;
            model.Prefs.FeedbackContact = contact.GetText().Trim();
            model.SavePrefs();
            var ready = pictures;
            Task.Run(async () =>
            {
                if (photo != null && page != null && (ready ?? Feedback.PagePictures(model.Codec, page)) is { Count: > 0 } made) r.Pictures = made;
                if (photo != null && page != null) r.Details += "\n\n" + Feedback.PageSettings(page);
                bool saved = Feedback.Save(r);
                int left = saved ? await Feedback.SendWaitingAsync() : -1;
                GLib.Functions.IdleAdd(GLib.Constants.PRIORITY_DEFAULT_IDLE, () =>
                {
                    string text = left < 0 ? "Your message couldn't be saved. Is the disk full?"
                        : left == 0 ? "Thank you for the feedback!  We have received your message. ✅"
                        : "Thank you for the feedback! Your message is saved and will be sent the next time Clean Page is online.";
                    var done = Adw.AlertDialog.New("Send Feedback", text);
                    done.AddResponse("ok", "OK");
                    done.OnResponse += (_, _) => { if (left >= 0) dialog.Close(); else send.Sensitive = true; };
                    done.Present(parent);
                    return false;
                });
            });
        };

        var privacyGroup = Adw.PreferencesGroup.New();
        privacyGroup.SetTitle("Your privacy");
        privacyGroup.SetDescription(Feedback.PrivacySummary);
        var policy = Adw.ActionRow.New();
        policy.SetTitle("Privacy Policy");
        policy.Activatable = true;
        policy.AddSuffix(Image.NewFromIconName("adw-external-link-symbolic"));
        policy.OnActivated += (_, _) => _ = UriLauncher.New(Feedback.PrivacyUrl).LaunchAsync(parent);
        privacyGroup.Add(policy);

        var body = VBox(18, kindGroup, messageGroup, contactGroup, sentWith, privacyGroup);
        Margins(body, 18);
        var page2 = ScrolledWindow.New();
        page2.SetChild(body);
        page2.SetPropagateNaturalHeight(true);
        var view = Adw.ToolbarView.New();
        view.AddTopBar(header);
        view.SetContent(page2);
        dialog.SetChild(view);
        dialog.Present(parent);
        message.GrabFocus();
    }
}
