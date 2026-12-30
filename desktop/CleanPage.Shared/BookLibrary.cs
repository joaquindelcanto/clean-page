using System.Globalization;

namespace CleanPage;

// The book rules on Windows and Ubuntu (Dec 30, 2026, while the owner was away): a port of Shared/BookLibrary.swift
// (and the send step of macOS/Sources/MacBooks.swift), so books behave exactly as on the Mac, iPhone and iPad:
// - adding, moving and taking out pages; a page can be in many books; removing a page takes it out of every book;
// - making a book file to send: for your other devices each page's photo and edits; for someone else each page's
//   finished picture, signed, without private notes (and without the hidden flag);
// - opening a book file:
//   - from someone else: it goes to Books Shared With You, view-only; a newer file of the same book updates it;
//   - from your own other device: a new book is added; the same version again changes nothing; a version changed
//     only on the other device updates yours (with Undo); changed on both asks Replace or Keep Both; a page taken out
//     over there leaves the book here but stays in All Pages;
//   - the first book with original photos from an unknown Clean Page asks whether it's the person's own device.
// - hidden pages show in a book only while Hidden is open; sending a book with hidden pages asks first (the app's
//   screen asks; SendBook does the rest, asking for the password when needed).

/// A book file being opened: a private copy of it, and what it holds.
public sealed class BookImport
{
    public string Path { get; }
    public BookFile.Manifest Manifest { get; }
    public long Start { get; }
    public BookImport(string path, BookFile.Manifest manifest, long start) { Path = path; Manifest = manifest; Start = start; }
    public string Title => Manifest.Book.Title.Length == 0 ? "Untitled" : Manifest.Book.Title;
}

/// What a book import changed, so it can be undone.
public sealed class BookUndo
{
    public List<BookRecord> Books = new();
    public List<ProjectRecord> Records = new();     // your pages as they were before their edits were updated
    public List<Guid> NewPages = new();             // pages added to All Pages
}

/// Questions and results when a book file is opened.
public abstract record BookAlert
{
    public sealed record IsThisYou(BookImport Import) : BookAlert;
    public sealed record Conflict(BookImport Import) : BookAlert;
    public sealed record Done(string Title, string Message, BookUndo? Undo) : BookAlert;
}

/// A book file that's been made, waiting to be shared or saved.
public sealed record ReadyBookFile(string Path, bool ForOthers);

public sealed partial class AppModel
{
    readonly BookStore bookStore;
    readonly ReceivedStore receivedStore;

    /// All books: your own and the ones shared with you, newest first.
    public List<BookRecord> Books { get; private set; } = new();
    /// Finished pictures from other people's books, by page ID.
    public Dictionary<Guid, PhotoItem> Received { get; } = new();
    BookAlert? bookAlert;
    public BookAlert? BookAlert { get => bookAlert; set { bookAlert = value; Notify(Change.BookAlert); } }
    string? bookBusy;
    /// "Making the book file…" while it works.
    public string? BookBusy { get => bookBusy; private set { bookBusy = value; Notify(Change.BookAlert); } }
    ReadyBookFile? readyBookFile;
    public ReadyBookFile? ReadyBookFile { get => readyBookFile; set { readyBookFile = value; Notify(Change.BookFile); } }
    /// The pictures the open book's leaves show.
    public BookPictures BookPictures { get; }
    Guid? openBook;
    /// The book shown in the main area instead of a page (null = the selected page).
    public Guid? OpenBook
    {
        get => openBook;
        set { if (openBook != value) { openBook = value; Notify(Change.OpenBook); } }
    }

    /// Shows a page in the main area (closing the open book).
    public void ShowPage(Guid id)
    {
        OpenBook = null;
        Selection = id;
    }

    /// Makes a new book and opens it; the screen then opens its Cover & Pages settings.
    public Guid NewBookAndOpen(IEnumerable<Guid>? pages = null)
    {
        var id = NewBook(pages);
        OpenBook = id;
        return id;
    }

    /// Names a kept-both copy: "Title (from Windows, Dec 30)".
    public string DeviceName => OperatingSystem.IsWindows() ? "Windows" : "Ubuntu";

    void LoadBooks()
    {
        Books = bookStore.Load();
        LoadReceived();
    }

    /// Saves the books and tells the screens.
    void BooksChanged()
    {
        bookStore.Save(Books);
        if (openBook is Guid open && Book(open) == null) { openBook = null; Notify(Change.OpenBook); }
        Notify(Change.Books);
    }

    void TakeOutOfBooks(HashSet<Guid> gone)
    {
        bool changed = false;
        foreach (var b in Books)
        {
            changed |= b.Pages.RemoveAll(gone.Contains) > 0;
            if (b.CoverPage is { } c && gone.Contains(c)) { b.CoverPage = null; changed = true; }
        }
        if (changed) BooksChanged();
    }

    public BookRecord? Book(Guid? id) => Books.FirstOrDefault(b => b.Id == id);

    public void UpdateBook(Guid id, Action<BookRecord> change)
    {
        if (Book(id) is not { } b) return;
        change(b);
        BooksChanged();
    }

    /// A new, empty book (or with these pages), placed first, in a cloth no other book uses yet.
    public Guid NewBook(IEnumerable<Guid>? pages = null)
    {
        var b = new BookRecord();
        if (pages != null) b.Pages.AddRange(pages.Distinct());
        var used = Books.Select(x => x.Cloth).ToHashSet();
        b.Cloth = BookKinds.Cloths.Where(c => !used.Contains(c)).DefaultIfEmpty(BookCloth.Teal).First();
        Books.Insert(0, b);
        BooksChanged();
        return b.Id;
    }

    public void DeleteBook(Guid id)
    {
        Books.RemoveAll(b => b.Id == id);
        CleanUpReceived();
        BooksChanged();
    }

    /// Puts pages into a book (at the end, or at `index`), skipping any already in it.
    public void AddPages(IEnumerable<Guid> ids, Guid book, int? index = null) => UpdateBook(book, b =>
    {
        var fresh = ids.Distinct().Where(id => !b.Pages.Contains(id)).ToList();
        int at = Math.Min(Math.Max(0, index ?? b.Pages.Count), b.Pages.Count);
        b.Pages.InsertRange(at, fresh);
    });

    public void TakeOut(Guid id, Guid book)
    {
        if (Book(book) is not { } b) return;
        b.Pages.Remove(id);
        CleanUpReceived();
        BooksChanged();
    }

    public void MovePage(Guid id, Guid book, int index) => UpdateBook(book, b =>
    {
        int from = b.Pages.IndexOf(id);
        if (from < 0) return;
        b.Pages.RemoveAt(from);
        b.Pages.Insert(Math.Min(Math.Max(0, index), b.Pages.Count), id);
    });

    /// The books a page is in.
    public List<BookRecord> BooksHolding(Guid id) => Books.Where(b => b.Pages.Contains(id)).ToList();

    public PhotoItem? PageItem(Guid id) => Items.FirstOrDefault(i => i.Id == id) ?? Received.GetValueOrDefault(id);

    /// A book's pages that still exist, in order.
    public List<PhotoItem> PageItems(BookRecord book) => book.Pages.Select(PageItem).OfType<PhotoItem>().ToList();

    /// What a book shows: hidden pages only while the Hidden section is open, as in Photos' albums (Dec 29).
    public PhotoItem? ShownItem(Guid id) => PageItem(id) is { } p && (!p.Hidden || HiddenUnlocked) ? p : null;
    public List<PhotoItem> ShownPages(BookRecord book) => book.Pages.Select(ShownItem).OfType<PhotoItem>().ToList();
    /// How many of a book's pages are hidden (asked about when the book is sent).
    public int HiddenCount(BookRecord book) => PageItems(book).Count(p => p.Hidden);

    public List<BookRecord> YourBooks => Books.Where(b => !b.IsShared).ToList();
    public List<BookRecord> SharedBooks => Books.Where(b => b.IsShared).ToList();

    // MARK: received pictures

    void LoadReceived()
    {
        Received.Clear();
        foreach (var (record, info) in receivedStore.LoadAll())
        {
            var item = new PhotoItem(record, receivedStore.Folder(record.Id), info);
            Received[record.Id] = item;
            LoadThumbnail(item);
        }
    }

    /// Finished pictures no book uses any more are deleted.
    void CleanUpReceived()
    {
        var used = Books.SelectMany(b => b.Pages).ToHashSet();
        foreach (var id in Received.Keys.Where(id => !used.Contains(id)).ToList())
        {
            Received.Remove(id);
            receivedStore.Delete(id);
        }
    }

    /// A page's fingerprint: its edits and photo (yours), or as it came (a finished picture).
    public string Fingerprint(PhotoItem item) =>
        item.ReceivedInfo is { } info ? info.Fingerprint : BookFile.Fingerprint(item.Record, BookFile.FileSize(item.Path));

    /// The book's version as it is now on this computer.
    public string VersionOf(BookRecord book) => BookFile.Version(book, PageItems(book).ToDictionary(i => i.Id, Fingerprint));

    /// A copy of someone's shared book in Your Books, to rearrange, retitle or add to.
    public Guid? CopyBook(Guid id)
    {
        if (Book(id) is not { } src) return null;
        var b = src.Copy();
        b.Id = Guid.NewGuid();
        b.From = null;
        b.Exchanged = null;
        b.Created = Json.Now();
        Books.Insert(0, b);
        BooksChanged();
        return b.Id;
    }

    // MARK: sending

    /// Makes a book file and offers it (ReadyBookFile). If the book has hidden pages, the screen first asks
    /// "Include the hidden pages?"; including them needs the person to prove it's them unless Hidden is open.
    /// A book sent to your own devices with all its pages remembers this version.
    public void SendBook(Guid bookID, bool forOthers, bool includeHidden)
    {
        if (Book(bookID) is not { } b) return;
        if (includeHidden && HiddenCount(b) > 0 && !HiddenUnlocked && Authenticate is { } ask)
        {
            ask("send the book's hidden pages", ok => { if (ok) BuildBookFile(bookID, forOthers, true); });
            return;
        }
        BuildBookFile(bookID, forOthers, includeHidden);
    }

    /// The title of a question or result about a book file (as the Mac's BookAlerts).
    public string BookAlertTitle(BookAlert alert) => alert switch
    {
        BookAlert.IsThisYou => "Is This Your Book?",
        BookAlert.Conflict => "Changed on Both Devices",
        BookAlert.Done d => d.Title,
        _ => "",
    };

    public string BookAlertMessage(BookAlert alert)
    {
        switch (alert)
        {
            case BookAlert.IsThisYou q:
            {
                string name = q.Import.Manifest.From.Name;
                string who = name.Length == 0 ? "another Clean Page" : name + "'s Clean Page";
                string device = q.Import.Manifest.Device ?? "device";
                return "“" + q.Import.Title + "” came from " + who + ", with the original photos. Is it you, on another " + device + "? "
                       + "Your own books stay editable; someone else's go to Books Shared With You.";
            }
            case BookAlert.Conflict c:
            {
                string device = c.Import.Manifest.Device ?? "device";
                string there = device == DeviceName ? "other " + device + " computer" : device;
                return "“" + c.Import.Title + "” was changed on this computer and on the " + there + " since it was last sent.";
            }
            case BookAlert.Done d: return d.Message;
            default: return "";
        }
    }

    /// What the Send question explains.
    public const string SendExplanation = "To your other devices, the book keeps the original photos and edits, so its pages stay editable there. "
        + "To someone else, it holds only the finished pictures, signed with the artist's name. Your notes stay here.";

    /// What a ready book file holds.
    public static string ReadyFileText(bool forOthers) => forOthers
        ? "It holds the finished pictures, signed with the artist's name. Your original photos and notes stay here."
        : "It holds the original photos and edits, so the pages stay editable on your other devices. Open it there in Clean Page.";

    /// The question before deleting a book (yours) or removing one (shared with you).
    public (string Title, string Message, string Button) DeleteBookQuestion(BookRecord b)
    {
        string title = b.Title.Length == 0 ? "Untitled" : b.Title;
        return b.IsShared
            ? ("Remove “" + title + "”?", "It goes from this computer. Whoever shared it can send it again.", "Remove Book")
            : ("Delete “" + title + "”?", "The book goes; its pages stay in the list.", "Delete Book");
    }

    /// A book's caption in the sidebar: how many pages, and who shared it.
    public string BookCaption(BookRecord b)
    {
        int n = ShownPages(b).Count;
        string pages = n == 1 ? "1 page" : n + " pages";
        return b.From is { } from ? "From " + (from.Name.Length == 0 ? "someone" : from.Name) + " · " + pages : pages;
    }

    /// The question asked before sending a book with hidden pages: title, message, and the two answers.
    public (string Title, string Message, string Include, string LeaveOut)? HiddenSendQuestion(Guid bookID, bool forOthers)
    {
        if (Book(bookID) is not { } b || HiddenCount(b) is not (> 0 and var n)) return null;
        return (n == 1 ? "Include the Hidden Page?" : $"Include the {n} Hidden Pages?",
                forOthers ? "This book has hidden pages. Whoever you send it to will be able to see them."
                          : "This book has hidden pages. On your other devices they stay hidden.",
                n == 1 ? "Include It" : "Include Them", n == 1 ? "Leave It Out" : "Leave Them Out");
    }

    void BuildBookFile(Guid bookID, bool forOthers, bool includeHidden)
    {
        MakeBookFile(bookID, forOthers, includeHidden, (path, version) =>
        {
            if (path == null)
            {
                ProblemLog.Note("Couldn't make a book file");
                BookAlert = new BookAlert.Done("Couldn't Make the Book File", "Is the disk full?", null);
                return;
            }
            if (!forOthers && includeHidden) UpdateBook(bookID, b => b.Exchanged = version);
            ReadyBookFile = new ReadyBookFile(path, forOthers);
        });
    }

    sealed record SendJob(ProjectRecord Record, string Path, string Fingerprint, bool IsReceived, Signature? Signature);

    /// Makes a book file to send. For your other devices: each page's photo and edits. For someone else: each page's
    /// finished picture, signed, without private notes. Calls back on the UI thread with the file (null on failure).
    public void MakeBookFile(Guid bookID, bool forOthers, bool includeHidden, Action<string?, string> done)
    {
        if (Book(bookID) is not { } original) return;
        var book = original.Copy();
        var jobs = PageItems(book).Where(i => includeHidden || !i.Hidden)
            .Select(i => new SendJob(i.Record, i.Path, Fingerprint(i), i.IsReceived, i.IsReceived ? null : Signature.Make(Prefs, i.Details)))
            .ToList();
        var sender = new BookSender(Prefs.ArtistName.Trim(), Library.Id);
        string device = DeviceName;
        bool usePrint = book.Layout == BookLayout.Print;
        BookBusy = forOthers ? "Making the pictures…" : "Making the book file…";
        Task.Run(() =>
        {
            string dir = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "Clean Page Send");
            try { if (Directory.Exists(dir)) Directory.Delete(dir, true); } catch { }
            Directory.CreateDirectory(dir);
            var files = new Dictionary<Guid, string>();
            var entries = new List<BookFile.Page>();
            var prints = new Dictionary<Guid, string>();
            foreach (var job in jobs)
            {
                var r = job.Record;
                prints[r.Id] = job.Fingerprint;
                if (!forOthers)
                {
                    files[r.Id] = job.Path;
                    entries.Add(new BookFile.Page
                    {
                        Id = r.Id, Kind = job.IsReceived ? BookFile.PageKind.Picture : BookFile.PageKind.Original, Record = r,
                        FileName = r.OriginalFileName ?? "original.jpg", Fingerprint = job.Fingerprint,
                    });
                    continue;
                }
                // for someone else: the finished picture, and nothing private
                string? picture = job.IsReceived ? job.Path : null;
                if (picture == null)
                {
                    try
                    {
                        using var s = PageSession.Open(Codec, job.Path, r.Quad, r.Rotation);
                        PrintSpec? spec = usePrint && r.Settings.PrintSpec.IsValid ? r.Settings.PrintSpec : null;
                        var written = s == null ? null : Engine.Export(Codec, s, r.Settings, job.Path, "picture",
                            System.IO.Path.Combine(dir, Json.Id(r.Id)), false, false, spec, false, null, r.Details, r.Name, job.Signature);
                        picture = written is { Count: > 0 } w ? (spec != null && w.Count > 1 ? w[^1] : w[0]) : null;
                    }
                    catch (Exception e) { Console.Error.WriteLine(e); }
                }
                if (picture == null) continue;
                var details = r.Details with { Notes = "" };
                if (job.Signature?.Artist is { } artist && details.Artist.Length == 0) details = details with { Artist = artist };
                r.Details = details;
                r.Rotation = 0;
                r.Quad = null;
                r.QuadFile = null;
                r.Settings = new PhotoSettings();
                r.Hidden = false;                  // whether to show it is up to them
                r.OriginalFileName = "picture.jpg";
                files[r.Id] = picture;
                entries.Add(new BookFile.Page { Id = r.Id, Kind = BookFile.PageKind.Picture, Record = r, FileName = "picture.jpg", Fingerprint = job.Fingerprint });
            }
            var sent = book.Copy();
            sent.From = null;
            sent.Exchanged = null;
            sent.Pages = entries.Select(e => e.Id).ToList();
            if (forOthers && sent.Layout == BookLayout.Print) sent.Layout = BookLayout.Cleaned;   // the pictures already are the print versions
            string version = BookFile.Version(book, prints);
            var manifest = new BookFile.Manifest { From = sender, Device = device, ForOthers = forOthers, Book = sent, Version = version, Pages = entries };
            string target = System.IO.Path.Combine(dir, Names.SafeName(book.Title, "Book") + "." + BookFile.FileExtension);
            bool ok;
            try { BookFile.Write(manifest, files, target); ok = true; }
            catch (Exception e) { Console.Error.WriteLine(e); ok = false; }
            post(() =>
            {
                BookBusy = null;
                done(ok ? target : null, version);
            });
        });
    }

    // MARK: opening

    /// Whether a file is a book file (by its name).
    public static bool IsBookFile(string path) =>
        string.Equals(System.IO.Path.GetExtension(path).TrimStart('.'), BookFile.FileExtension, StringComparison.OrdinalIgnoreCase);

    /// A book file opened from the file manager, a download or File > Open Book File.
    public void OpenBookFile(string path)
    {
        if (!IsBookFile(path)) return;
        BookBusy = "Opening the book…";
        Task.Run(() =>
        {
            BookImport? imp = null;
            Exception? error = null;
            try
            {
                string dir = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "Clean Page Incoming");
                Directory.CreateDirectory(dir);
                string copy = System.IO.Path.Combine(dir, Guid.NewGuid().ToString("N") + "." + BookFile.FileExtension);
                File.Copy(path, copy, overwrite: true);
                var (m, start) = BookFile.Read(copy);
                imp = new BookImport(copy, m, start);
            }
            catch (Exception e) { error = e; }
            post(() =>
            {
                BookBusy = null;
                if (imp != null) { Decide(imp); return; }
                ProblemLog.Note("Couldn't open a book file", error);
                string text = error is BookFile.Problem { Kind: BookFile.ProblemKind.NewerFormat }
                    ? "This book was made by a newer Clean Page. Update Clean Page to open it."
                    : "This file couldn't be opened as a Clean Page book.";
                BookAlert = new BookAlert.Done("Couldn't Open the Book", text, null);
            });
        });
    }

    void Decide(BookImport imp)
    {
        var m = imp.Manifest;
        if (m.ForOthers)
        {
            if (m.From.Library == Library.Id)
            {
                BookAlert = new BookAlert.Done("Already Here", "This is your own book “" + imp.Title
                                               + "”, made for someone else. Your book is already in Clean Page.", null);
                return;
            }
            ImportShared(imp);
        }
        else if (Library.IsMine(m.From.Library)) ImportMine(imp);
        else BookAlert = new BookAlert.IsThisYou(imp);
    }

    /// The answer to "Is this you on another device?"
    public void AnswerIsThisYou(BookImport imp, bool yes)
    {
        BookAlert = null;
        if (yes)
        {
            Library.AddMine(imp.Manifest.From.Library);
            ImportMine(imp);
        }
        else ImportShared(imp);
    }

    /// Works out what to do with one of your own books from another device.
    void ImportMine(BookImport imp)
    {
        var m = imp.Manifest;
        if (Book(m.Book.Id) is not { IsShared: false } local) { ApplyMine(imp, ImportMode.New); return; }
        string now = VersionOf(local);
        if (now == m.Version)
            BookAlert = new BookAlert.Done("Already Here", "You already have this version of “" + imp.Title + "”.", null);
        else if (local.Exchanged == now)
            ApplyMine(imp, ImportMode.Update);              // changed only over there
        else if (local.Exchanged == m.Version)
            BookAlert = new BookAlert.Done("Kept Your Copy", "Your copy of “" + imp.Title
                                           + "” has changes made after this version was sent, so it was kept as it is.", null);
        else
            BookAlert = new BookAlert.Conflict(imp);        // changed on both
    }

    /// The answer to "changed on both": Replace with this version, or Keep Both.
    public void ResolveConflict(BookImport imp, bool replace)
    {
        BookAlert = null;
        ApplyMine(imp, replace ? ImportMode.Update : ImportMode.KeepBoth);
    }

    enum ImportMode { New, Update, KeepBoth }

    /// What to do with one page of an incoming book (worked out on the UI thread, done in the background).
    abstract record PageAction
    {
        public sealed record Reuse(Guid Id) : PageAction;                                   // already here and the same
        public sealed record CreatePage(BookFile.Page Page, Guid Id) : PageAction;          // a new page in All Pages, with this ID
        public sealed record UpdatePage(BookFile.Page Page, bool ReplacePhoto) : PageAction;  // your page, with the other device's edits
        public sealed record Receive(BookFile.Page Page, Guid Id, bool Render) : PageAction;  // a finished picture (made here if Render)
    }

    void ApplyMine(BookImport imp, ImportMode mode)
    {
        var m = imp.Manifest;
        var idMap = new Dictionary<Guid, Guid>();
        var actions = new List<PageAction>();
        foreach (var p in m.Pages)
        {
            if (p.Kind == BookFile.PageKind.Original)
            {
                if (Items.FirstOrDefault(i => i.Id == p.Id) is { } local)
                {
                    bool same = Fingerprint(local) == p.Fingerprint;
                    if (same || mode == ImportMode.New)
                    {
                        actions.Add(new PageAction.Reuse(p.Id));      // a page already here keeps its own edits in a new book
                        idMap[p.Id] = p.Id;
                    }
                    else if (mode == ImportMode.KeepBoth)
                    {
                        var fresh = Guid.NewGuid();
                        actions.Add(new PageAction.CreatePage(p, fresh));
                        idMap[p.Id] = fresh;
                    }
                    else
                    {
                        bool photoChanged = BookFile.FileSize(local.Path) != p.Length;
                        actions.Add(new PageAction.UpdatePage(p, photoChanged));
                        idMap[p.Id] = p.Id;
                    }
                }
                else
                {
                    actions.Add(new PageAction.CreatePage(p, p.Id));
                    idMap[p.Id] = p.Id;
                }
            }
            else
            {
                if (Received.GetValueOrDefault(p.Id) is { } r && r.ReceivedInfo?.Fingerprint == p.Fingerprint)
                {
                    actions.Add(new PageAction.Reuse(p.Id));
                    idMap[p.Id] = p.Id;
                }
                else
                {
                    var id = mode == ImportMode.KeepBoth && Received.ContainsKey(p.Id) ? Guid.NewGuid() : p.Id;
                    actions.Add(new PageAction.Receive(p, id, false));
                    idMap[p.Id] = id;
                }
            }
        }
        RunImport(imp, actions, (pages, received) =>
        {
            var undo = new BookUndo { Books = Books.Select(b => b.Copy()).ToList() };
            int changedPages = 0;
            bool selectedChanged = false;
            foreach (var a in actions)
            {
                if (a is PageAction.UpdatePage u && Items.FirstOrDefault(i => i.Id == u.Page.Id) is { } item)
                {
                    undo.Records.Add(item.Record);
                    item.TakeEdits(u.Page.Record);
                    if (u.ReplacePhoto) PictureArrived(item);
                    selectedChanged |= item.Id == selection;
                    changedPages++;
                }
            }
            foreach (var item in pages)
            {
                Items.Add(item);
                PageArrived(item);
                undo.NewPages.Add(item.Id);
            }
            foreach (var item in received)
            {
                Received[item.Id] = item;
                PictureArrived(item);
            }
            var b = m.Book.Copy();
            b.Pages = m.Book.Pages.Where(idMap.ContainsKey).Select(id => idMap[id]).ToList();
            b.CoverPage = m.Book.CoverPage is { } c && idMap.TryGetValue(c, out var mapped) ? mapped : null;
            b.From = null;
            switch (mode)
            {
                case ImportMode.New:
                    b.Exchanged = m.Version;
                    Books.Insert(0, b);
                    BookAlert = new BookAlert.Done("Book Added", "“" + imp.Title + "” is in your Books.", undo);
                    break;
                case ImportMode.KeepBoth:
                    b.Id = Guid.NewGuid();
                    b.Exchanged = null;
                    b.Title = imp.Title + " (from " + (m.Device ?? "another device") + ", "
                              + m.Sent.ToLocalTime().ToString("MMM d", CultureInfo.CurrentCulture) + ")";
                    Books.Insert(0, b);
                    BookAlert = new BookAlert.Done("Kept Both", "The book that arrived is “" + b.Title + "”.", undo);
                    break;
                default:
                    var old = Book(b.Id)?.Copy();
                    b.Exchanged = m.Version;
                    int i = Books.FindIndex(x => x.Id == b.Id);
                    if (i >= 0) Books[i] = b; else Books.Insert(0, b);
                    CleanUpReceived();
                    BookAlert = new BookAlert.Done("Book Updated", "“" + imp.Title + "”: "
                                                   + ChangeSummary(old, b, changedPages + received.Count), undo);
                    break;
            }
            BooksChanged();
            Notify(Change.Items);
            if (selectedChanged) LoadSession();
        });
    }

    /// "2 pages added, 1 page changed, new order."
    static string ChangeSummary(BookRecord? old, BookRecord now, int changedPages)
    {
        if (old == null) return "updated.";
        static string Count(int n, string what) => n + " " + what + (n == 1 ? "" : "s");
        var parts = new List<string>();
        int added = now.Pages.Count(p => !old.Pages.Contains(p));
        int gone = old.Pages.Count(p => !now.Pages.Contains(p));
        if (added > 0) parts.Add(Count(added, "page") + " added");
        if (gone > 0) parts.Add(Count(gone, "page") + " taken out");
        if (changedPages > 0) parts.Add(Count(changedPages, "page") + " changed");
        var kept = old.Pages.Where(now.Pages.Contains).ToList();
        if (!kept.SequenceEqual(now.Pages.Where(old.Pages.Contains))) parts.Add("new order");
        if (old.Title != now.Title || old.Subtitle != now.Subtitle || old.Cloth != now.Cloth || old.CoverId != now.CoverId) parts.Add("new cover");
        if (old.Layout != now.Layout || old.PageWidth != now.PageWidth || old.PageHeight != now.PageHeight || old.Margin != now.Margin)
            parts.Add("new page layout");
        return parts.Count == 0 ? "updated." : string.Join(", ", parts) + ".";
    }

    /// Undoes an import: books, page edits and added pages as they were.
    public void UndoImport(BookUndo undo)
    {
        BookAlert = null;
        Books = undo.Books.Select(b => b.Copy()).ToList();
        foreach (var r in undo.Records)
            if (Items.FirstOrDefault(i => i.Id == r.Id) is { } item) item.TakeEdits(r);
        var gone = undo.NewPages.ToHashSet();
        foreach (var item in Items.Where(i => gone.Contains(i.Id)))
        {
            if (pendingSaves.Remove(item.Id, out var cts)) cts.Cancel();
            item.OnChange = null;
        }
        Items.RemoveAll(i => gone.Contains(i.Id));
        foreach (var id in gone) store.Delete(id);
        if (selection is Guid sel && gone.Contains(sel)) Selection = VisibleItems.FirstOrDefault()?.Id;
        CleanUpReceived();
        BooksChanged();
        Notify(Change.Items);
        UpdateStorageUsed();
    }

    /// Someone else's book: into Books Shared With You.
    void ImportShared(BookImport imp)
    {
        var m = imp.Manifest;
        string fromName = m.From.Name.Length == 0 ? "someone" : m.From.Name;
        if (Book(m.Book.Id) is { IsShared: true } local && local.Exchanged == m.Version)
        {
            BookAlert = new BookAlert.Done("Already Here", "You already have this version of “" + imp.Title + "” from " + fromName + ".", null);
            return;
        }
        var actions = new List<PageAction>();
        foreach (var p in m.Pages)
        {
            if (Received.GetValueOrDefault(p.Id) is { } r && r.ReceivedInfo?.Fingerprint == p.Fingerprint) actions.Add(new PageAction.Reuse(p.Id));
            else actions.Add(new PageAction.Receive(p, p.Id, p.Kind == BookFile.PageKind.Original));
        }
        RunImport(imp, actions, (_, received) =>
        {
            foreach (var item in received)
            {
                Received[item.Id] = item;
                PictureArrived(item);
            }
            var b = m.Book.Copy();
            b.From = m.From;
            b.Exchanged = m.Version;
            b.Pages = m.Book.Pages.Where(Received.ContainsKey).ToList();
            bool updating = Book(b.Id)?.IsShared == true;
            int i = Books.FindIndex(x => x.Id == b.Id && x.IsShared);
            if (i >= 0) Books[i] = b; else Books.Insert(0, b);
            CleanUpReceived();
            BooksChanged();
            BookAlert = new BookAlert.Done(updating ? "Book Updated" : "Book Added",
                                           "“" + imp.Title + "” from " + fromName + (updating ? " was updated." : " is in Books Shared With You."), null);
        });
    }

    /// Takes the pages' files out of the book file in the background, then finishes on the UI thread with the new
    /// pages for All Pages and the received pictures.
    void RunImport(BookImport imp, List<PageAction> actions, Action<List<PhotoItem>, List<PhotoItem>> finish)
    {
        BookBusy = "Bringing in the book…";
        var from = imp.Manifest.From;
        Task.Run(() =>
        {
            var pages = new List<ProjectRecord>();
            var got = new List<(ProjectRecord, ReceivedStore.Info)>();
            string work = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "Clean Page Incoming-" + Guid.NewGuid().ToString("N"));
            try { Directory.CreateDirectory(work); } catch { }
            foreach (var a in actions)
            {
                try
                {
                    switch (a)
                    {
                        case PageAction.CreatePage(var p, var id):
                        {
                            var r = ProjectRecord.FromJson(p.Record.ToJson())!;
                            r.Id = id;
                            string ext = System.IO.Path.GetExtension(p.FileName);
                            string name = "original" + (ext.Length > 1 ? ext : ".jpg");
                            r.OriginalFileName = name;
                            string dir = store.Folder(id);
                            Directory.CreateDirectory(dir);
                            if (!BookFile.Extract(p, imp.Path, imp.Start, System.IO.Path.Combine(dir, name))) continue;
                            File.WriteAllText(System.IO.Path.Combine(dir, "project.json"), r.ToJson());
                            pages.Add(r);
                            break;
                        }
                        case PageAction.UpdatePage(var p, var replace):
                        {
                            if (!replace) continue;
                            string dir = store.Folder(p.Id);
                            string name = p.Record.OriginalFileName ?? "original.jpg";
                            // the pictures made from the old photo go with it
                            foreach (var f in Directory.EnumerateFiles(dir))
                            {
                                string n = System.IO.Path.GetFileName(f);
                                if (n.StartsWith("book-", StringComparison.Ordinal) || n == "thumbnail.jpg" || n == "preview.jpg") File.Delete(f);
                            }
                            BookFile.Extract(p, imp.Path, imp.Start, System.IO.Path.Combine(dir, name));
                            break;
                        }
                        case PageAction.Receive(var p, var id, var render):
                        {
                            string raw = System.IO.Path.Combine(work, Json.Id(p.Id) + "-" + System.IO.Path.GetFileName(p.FileName));
                            if (!BookFile.Extract(p, imp.Path, imp.Start, raw)) { ProblemLog.Note("Couldn't take a picture out of a book file"); continue; }
                            var r = ProjectRecord.FromJson(p.Record.ToJson())!;
                            r.Id = id;
                            string picture = raw;
                            if (render)
                            {
                                // original photos from someone else: make the finished pictures here, signed with their name
                                if (r.Details.Artist.Length == 0) r.Details = r.Details with { Artist = from.Name };
                                r.Details = r.Details with { Notes = "" };
                                var signer = new Preferences { ArtistName = from.Name };
                                using var s = PageSession.Open(Codec, raw, r.Quad, r.Rotation);
                                var made = s == null ? null : Engine.Export(Codec, s, r.Settings, raw, "picture", System.IO.Path.Combine(work, Json.Id(id)),
                                                                            false, false, null, false, null, r.Details, r.Name, Signature.Make(signer, r.Details));
                                if (made is not { Count: > 0 }) continue;
                                picture = made[0];
                                r.Rotation = 0;
                                r.Quad = null;
                                r.QuadFile = null;
                                r.Settings = new PhotoSettings();
                                r.Hidden = false;
                            }
                            r.OriginalFileName = "picture.jpg";
                            var info = new ReceivedStore.Info(p.Fingerprint, from);
                            if (receivedStore.Save(r, info, picture)) got.Add((r, info));
                            break;
                        }
                    }
                }
                catch (Exception e) { Console.Error.WriteLine(e); }
            }
            try { Directory.Delete(work, true); } catch { }
            try { File.Delete(imp.Path); } catch { }
            post(() =>
            {
                BookBusy = null;
                var newPages = pages.Select(r => new PhotoItem(r, store.Folder(r.Id))).ToList();
                var newReceived = got.Select(x => new PhotoItem(x.Item1, receivedStore.Folder(x.Item1.Id), x.Item2)).ToList();
                finish(newPages, newReceived);
            });
        });
    }

    /// A new page in All Pages: watch it for changes, load its thumbnail.
    void PageArrived(PhotoItem item)
    {
        Watch(item);
        LoadThumbnail(item);
        UpdateStorageUsed();
    }

    /// A received picture, or a page whose photo changed: its thumbnail again.
    void PictureArrived(PhotoItem item)
    {
        BookPictures.Forget(item.Id);
        item.Thumbnail = null;
        LoadThumbnail(item);
    }
}
