using System.Collections.Concurrent;

namespace CleanPage;

/// One photo in the list. It is a saved project: every change is written to disk shortly after it happens.
public sealed class PhotoItem
{
    public enum State { New, Exported, Failed }

    public Guid Id { get; }
    public DateTime Created { get; }
    public string Path { get; }                // Clean Page's own copy of the photo, inside the project folder
    public string OriginalFileName { get; }
    public string? SourcePath { get; }         // where it was imported from (only to notice the same photo added twice)
    string name;
    int rotation;
    float[]? quad;
    double[]? quadFile;                        // the corners exactly as read from the project file (see ProjectRecord.QuadFile)
    PhotoSettings settings = new();

    public string Name { get => name; set { if (name != value) { name = value; Changed(); } } }
    PageDetails details = new();
    public PageDetails Details { get => details; set { if (details != value) { details = value; Changed(); } } }   // date, media, description, notes
    public int Rotation { get => rotation; set { rotation = value; Changed(); } }          // quarter turns clockwise
    public float[]? Quad { get => quad; set { quad = value; Changed(); } }                // null = find the page automatically
    public PhotoSettings Settings { get => settings; set { if (!settings.Equals(value)) { settings = value; Changed(); } } }
    bool hidden;
    public bool Hidden { get => hidden; set { if (hidden != value) { hidden = value; Changed(); } } }   // in the Hidden collection (Dec 29)
    public State Status { get; set; } = State.New;
    public bool Missing { get; set; }                         // Clean Page's copy of the photo could not be found
    public PixelBuffer? Thumbnail { get; set; }
    internal Action<PhotoItem>? OnChange;

    /// A newly imported photo, already copied into its project folder as `originalFileName`.
    public PhotoItem(Guid id, string source, string originalFileName, string folder, DateTime created)
    {
        Id = id;
        Created = created;
        OriginalFileName = originalFileName;
        Path = System.IO.Path.Combine(folder, originalFileName);
        SourcePath = source;
        name = Names.BaseName(source);
    }

    /// Reopens a saved project, or (with `received`) a finished picture that came in someone's book: kept in its own
    /// folder (ReceivedStore), shown as it is, never in the page list.
    public PhotoItem(ProjectRecord r, string folder, ReceivedStore.Info? received = null)
    {
        ReceivedInfo = received;
        Id = r.Id; Created = r.Created; name = r.Name; details = r.Details;
        OriginalFileName = r.OriginalFileName ?? "";
        Path = System.IO.Path.Combine(folder, OriginalFileName);
        SourcePath = r.SourcePath;
        rotation = r.Rotation; quad = r.Quad; quadFile = r.QuadFile; settings = r.Settings; hidden = r.Hidden;
        Missing = !File.Exists(Path);
    }

    /// Set for a finished picture from someone's book (Books.cs, BookLibrary.cs).
    public ReceivedStore.Info? ReceivedInfo { get; }
    public bool IsReceived => ReceivedInfo != null;

    /// Takes another device's edits of this page (a book that arrived), corners exactly as they came.
    internal void TakeEdits(ProjectRecord r)
    {
        Name = r.Name; Details = r.Details; Rotation = r.Rotation;
        quadFile = r.QuadFile;
        Quad = r.Quad;
        Settings = r.Settings;
    }

    public ProjectRecord Record => new()
    {
        Id = Id, Created = Created, Name = Name, Details = Details, Rotation = Rotation, Quad = Quad, QuadFile = quadFile, Settings = Settings,
        SourcePath = SourcePath, OriginalFileName = OriginalFileName, Hidden = Hidden,
    };

    void Changed() => OnChange?.Invoke(this);
}

/// What changed, so a screen can refresh only what it needs.
[Flags]
public enum Change
{
    None = 0,
    Items = 1,          // photos added or removed
    Selection = 2,
    Preview = 4,
    Loading = 8,
    Message = 16,
    Exporting = 32,
    Corners = 64,       // corner editing started, ended, or a corner moved
    Zoom = 128,
    Item = 256,         // the selected photo's name, settings or margins changed
    Rows = 512,         // a row's thumbnail or status changed
    Removal = 1024,     // a request to remove is waiting for confirmation
    Preferences = 2048,
    Update = 4096,      // a newer version was found
    Storage = 8192,     // photos being copied in, or the room they take, changed
    Naming = 16384,     // a newly imported photo is waiting to be named, or that's done
    Share = 32768,      // the Share / Export window's pictures are ready (or being made)
    Hidden = 65536,     // the Hidden section opened or locked, or a page was hidden or shown
    HideReminder = 131072,  // a page was just hidden: remind that the person's own photo file isn't
    Books = 262144,         // books added, removed or changed, or received pictures arrived
    BookAlert = 524288,     // a question or result about a book file, or "Making the book file…" started or ended
    BookFile = 1048576,     // a book file is ready to share or save
    OpenBook = 2097152,     // a book was opened in the main area, or closed
    BookPicture = 4194304,  // a picture for a book's leaf is ready
}

public enum RemovalKind { One, All }
public readonly record struct RemovalRequest(RemovalKind Kind, Guid Id);

/// The app's state and everything it does, shared by the Windows and Linux screens. Mirrors AppModel in
/// macOS/Sources/Model.swift. All members are used on the UI thread; heavy work runs on one background thread
/// and comes back through `post`.
public sealed partial class AppModel
{
    public IImageCodec Codec { get; }
    readonly Action<Action> post;                          // run on the UI thread
    public event Action<Change>? Changed;

    public List<PhotoItem> Items { get; } = new();          // hidden pages too
    Guid? selection;
    ViewMode viewMode = ViewMode.Cleaned;
    public PixelBuffer? Preview { get; private set; }
    public ViewMode PreviewMode { get; private set; } = ViewMode.Cleaned;     // what the current preview was made for
    public bool IsLoading { get; private set; }
    public string Message { get; private set; } = "";
    public bool Exporting { get; private set; }
    public bool EditingCorners { get; private set; }
    public float[] EditQuad { get; private set; } = Array.Empty<float>();
    public string? LastExportFolder { get; private set; }
    public bool[] AutoMargins { get; private set; } = { true, true, true, true };   // left, right, top, bottom: the app's own choice
    public RemovalRequest? PendingRemoval { get; private set; }
    public Preferences Prefs { get; }
    public long StorageUsed { get; private set; }     // room Clean Page's copies of the photos take
    public int Importing { get; private set; }        // photos still being copied in

    readonly BlockingCollection<Action> work = new();
    readonly BlockingCollection<Action> thumbs = new();
    PageSession? session;
    Guid? sessionItem;
    int loadTicket, renderTicket;
    readonly Dictionary<Guid, CancellationTokenSource> pendingSaves = new();
    readonly ProjectStore store;

    public AppModel(IImageCodec codec, Action<Action> post, ProjectStore? store = null)
    {
        Codec = codec;
        this.post = post;
        this.store = store ?? ProjectStore.Shared;
        // books, received pictures and this library's ID live beside the Projects folder, as on the Apple apps
        string data = System.IO.Path.GetDirectoryName(this.store.Root) ?? ProjectStore.DataRoot;
        bookStore = new BookStore(System.IO.Path.Combine(data, "Books.json"));
        receivedStore = new ReceivedStore(System.IO.Path.Combine(data, "Received"));
        Library.Folder = data;
        Prefs = Preferences.Load();
        StartThread(work, "Clean Page work");
        StartThread(thumbs, "Clean Page thumbnails");
        BookPictures = new BookPictures(codec, post);
        BookPictures.Arrived += () => Notify(Change.BookPicture);
        LoadSavedProjects();
        LoadBooks();
    }

    static void StartThread(BlockingCollection<Action> q, string name)
    {
        var t = new Thread(() => { foreach (var job in q.GetConsumingEnumerable()) { try { job(); } catch (Exception e) { Console.Error.WriteLine(e); } } })
        { IsBackground = true, Name = name };
        t.Start();
    }

    void Notify(Change c) => Changed?.Invoke(c);

    public PhotoItem? SelectedItem => Items.FirstOrDefault(i => i.Id == selection);

    // MARK: hidden pages (Dec 29, as on the Mac: owner's idea report)
    // Hidden pages are left out of the page list and kept in a Hidden section at its end, which opens only after the
    // person proves it's them (Windows Hello or the Windows password; the account password on Ubuntu) and locks again
    // when the window is minimised (and on Windows when the session locks). A lock, not encryption.

    /// The pages in the page list (not hidden).
    public List<PhotoItem> VisibleItems => Items.Where(i => !i.Hidden).ToList();
    public List<PhotoItem> HiddenItems => Items.Where(i => i.Hidden).ToList();
    /// Everything that can be selected right now: the visible pages, and the hidden ones while Hidden is open.
    List<PhotoItem> ShownItems => Items.Where(i => !i.Hidden || HiddenUnlocked).ToList();
    public bool HiddenUnlocked { get; private set; }

    /// Set by each app: asks the person to prove it's them, with `reason` ("see your hidden pages"), and calls back on
    /// the UI thread with true if it was them. Without one, Hidden opens without asking.
    public Action<string, Action<bool>>? Authenticate;
    /// How Hidden opens, for the texts: for example "Windows Hello or your Windows password".
    public string UnlockMethod = "your password";
    /// Where the person's own photo files are, for the reminder: for example "File Explorer".
    public string FileManagerName = "your file manager";

    public string HideReminderTitle => "Page Hidden";
    public string HideReminderText => $"Hidden pages are kept in Hidden, at the bottom of the list, which opens with {UnlockMethod}. Your own photo file is not hidden: move or delete it in {FileManagerName} too.";
    public string HiddenHelp => $"Hidden pages are left out of the page list and kept in Hidden, which opens with {UnlockMethod}.";

    bool authenticating;

    public void OpenHidden()
    {
        if (HiddenUnlocked || authenticating) return;
        if (Authenticate is not { } ask) { Unlock(); return; }
        authenticating = true;
        ask("see your hidden pages", ok => { authenticating = false; if (ok) Unlock(); });
    }

    void Unlock()
    {
        HiddenUnlocked = true;
        Notify(Change.Hidden | Change.Items);
    }

    public void LockHidden()
    {
        if (!HiddenUnlocked) return;
        HiddenUnlocked = false;
        Notify(Change.Hidden | Change.Items);
        if (SelectedItem?.Hidden == true) Selection = VisibleItems.FirstOrDefault()?.Id;
    }

    /// Hides or shows a page. Hiding the selected page while Hidden is locked moves on to the next one.
    public void SetHidden(Guid id, bool hide)
    {
        if (Items.FirstOrDefault(i => i.Id == id) is not { } item || item.Hidden == hide) return;
        if (hide && !HiddenUnlocked && selection == id)
        {
            var list = VisibleItems;
            int i = list.FindIndex(x => x.Id == id);
            if (i >= 0) Selection = (i + 1 < list.Count ? list[i + 1] : i > 0 ? list[i - 1] : null)?.Id;
        }
        item.Hidden = hide;
        Notify(Change.Hidden | Change.Items | Change.Item | (hide ? Change.HideReminder : Change.None));
    }
    public PageSession? Session => session != null && sessionItem == selection && !IsLoading ? session : null;

    public Guid? Selection
    {
        get => selection;
        set { if (selection != value) { selection = value; Notify(Change.Selection); LoadSession(); } }
    }

    public ViewMode ViewMode
    {
        get => viewMode;
        set { if (viewMode != value) { viewMode = value; ZoomToFit(); RefreshPreview(); Notify(Change.Preview); } }
    }

    /// Called when the app quits.
    public void Shutdown()
    {
        foreach (var item in Items.ToList())
            if (pendingSaves.Remove(item.Id, out var cts)) { cts.Cancel(); store.Save(item.Record); }
        store.Flush();
        bookStore.Flush();
    }

    // MARK: saving preferences

    public void SavePrefs() { Prefs.Save(); Notify(Change.Preferences); }

    // MARK: print size

    public PrintInfo? SelectedPrintInfo =>
        Session is { } s && SelectedItem is { } item ? Engine.GetPrintInfo(s, item.Settings, item.Settings.PrintSpec) : null;

    /// For example "This photo: 8 × 10 in at 342 dpi, great for printing."
    public string PrintSummary
    {
        get
        {
            if (SelectedItem is not { } item) return "";
            if (!item.Settings.PrintSpec.IsValid) return "Enter a width and height between 0.5 and 100 inches.";
            if (SelectedPrintInfo is not { } info) return "Working out the resolution…";
            var text = $"This photo: {PrintSpec.Label(info.Width, info.Height, "×")} at {Math.Round(info.NativeDPI):0} dpi, {info.Quality}.";
            if (info.NativeDPI > PrintSpec.MaxDPI) text += $" Saved at {PrintSpec.MaxDPI:0} dpi.";
            return text;
        }
    }

    /// Short version for the preview bar, for example "8 × 10 in · 342 dpi".
    public string PrintShortLabel => SelectedPrintInfo is { } info ? $"{PrintSpec.Label(info.Width, info.Height, "×")} · {Math.Round(info.NativeDPI):0} dpi" : "";

    // MARK: adding and removing photos

    void LoadSavedProjects()
    {
        foreach (var r in store.LoadAll())
        {
            // projects from before Clean Page kept its own copies only pointed at the photo: dropped (user, Dec 17)
            if (r.OriginalFileName == null) { store.Delete(r.Id); continue; }
            var item = new PhotoItem(r, store.Folder(r.Id));
            Watch(item);
            Items.Add(item);
            LoadThumbnail(item);
        }
        if (VisibleItems.FirstOrDefault() is { } first) Selection = first.Id;
        UpdateStorageUsed();
    }

    /// Works out how much room the photo copies take, in the background.
    public void UpdateStorageUsed()
    {
        thumbs.Add(() =>
        {
            long bytes = store.UsedBytes();
            post(() => { StorageUsed = bytes; Notify(Change.Storage); });
        });
    }

    /// For example "Clean Page keeps its own copy of each photo: 84 MB in all."
    public string StorageNote => "Clean Page keeps its own copy of each photo: " + Names.FileSize(StorageUsed) + " in all.";

    public string ImportingNote => Importing == 0 ? "" : Importing == 1 ? "Copying 1 photo into Clean Page…" : $"Copying {Importing} photos into Clean Page…";

    /// Save a photo's project shortly after it changes (several quick changes are saved once).
    void Watch(PhotoItem item)
    {
        item.OnChange = it =>
        {
            if (pendingSaves.Remove(it.Id, out var old)) old.Cancel();
            var cts = new CancellationTokenSource();
            pendingSaves[it.Id] = cts;
            Task.Delay(500, cts.Token).ContinueWith(t =>
            {
                if (t.IsCanceled) return;
                post(() =>
                {
                    if (cts.IsCancellationRequested) return;
                    pendingSaves.Remove(it.Id);
                    store.Save(it.Record);
                });
            }, TaskScheduler.Default);
        };
    }

    void LoadThumbnail(PhotoItem item)
    {
        if (item.Missing) return;
        string path = item.Path;
        thumbs.Add(() =>
        {
            var t = Codec.Thumbnail(path, 160);
            post(() => { item.Thumbnail = t; Notify(Change.Rows); });
        });
    }

    /// Whether the file looks like a photo this system can open.
    public bool IsImage(string path) => Codec.Extensions.Contains(System.IO.Path.GetExtension(path).TrimStart('.').ToLowerInvariant());

    public void Add(IEnumerable<string> paths)
    {
        var files = new List<string>();
        foreach (var p in paths)
        {
            try
            {
                if (Directory.Exists(p))
                    files.AddRange(Directory.EnumerateFiles(p).Where(f => !System.IO.Path.GetFileName(f).StartsWith('.')));
                else if (File.Exists(p)) files.Add(p);
            }
            catch { }
        }
        var existing = new HashSet<string>(Items.Where(i => i.SourcePath != null).Select(i => System.IO.Path.GetFullPath(i.SourcePath!)), PathComparer);
        var seen = new HashSet<string>(PathComparer);
        var fresh = files.Select(System.IO.Path.GetFullPath)
            .Where(f => IsImage(f) && !existing.Contains(f) && seen.Add(f))
            .OrderBy(f => System.IO.Path.GetFileName(f), NaturalComparer.Instance)
            .ToList();
        if (fresh.Count == 0) return;
        // Clean Page keeps its own copy of each photo, so the user's file can be moved or deleted later.
        // Copying happens in the background, one photo at a time, and each appears in the list as it's done.
        var now = DateTime.UtcNow;
        Importing += fresh.Count;
        Notify(Change.Storage);
        for (int i = 0; i < fresh.Count; i++)
        {
            string source = fresh[i];
            var id = Guid.NewGuid();
            var created = now.AddMilliseconds(i);
            thumbs.Add(() =>
            {
                string? file = store.CopyOriginal(source, id);
                post(() =>
                {
                    Importing--;
                    if (file == null)
                    {
                        ProblemLog.Note("Couldn't copy an imported photo into Clean Page");
                        Message = "“" + System.IO.Path.GetFileName(source) + "” couldn't be copied into Clean Page.";
                        Notify(Change.Message | Change.Storage);
                        return;
                    }
                    var item = new PhotoItem(id, source, file, store.Folder(id), created);
                    // the defaults the naming window shows, kept if it's skipped: when the photo was taken, and
                    // the media of the last piece that has one
                    item.Details = item.Details with { DateMade = PhotoFile.DateText(PhotoFile.Taken(source)), Media = LastMedia };
                    Items.Add(item);
                    Watch(item);
                    store.Save(item.Record);
                    LoadThumbnail(item);
                    Notify(Change.Items | Change.Storage);
                    if (selection == null) Selection = item.Id;
                    if (Importing == 0) UpdateStorageUsed();
                    namingQueue.Add(item.Id);
                    namingTotal++;
                    Notify(Change.Naming);
                });
            });
        }
    }

    static StringComparer PathComparer => OperatingSystem.IsWindows() ? StringComparer.OrdinalIgnoreCase : StringComparer.Ordinal;

    // Removing asks first (the Delete key, the remove button on a row, the menu and Remove All all go through these).
    public void RequestRemove(Guid id) { PendingRemoval = new RemovalRequest(RemovalKind.One, id); Notify(Change.Removal); }
    public void RequestRemoveSelected() { if (selection is Guid id) RequestRemove(id); }
    // Remove All leaves hidden pages alone
    public void RequestRemoveAll() { if (VisibleItems.Count > 0) { PendingRemoval = new RemovalRequest(RemovalKind.All, Guid.Empty); Notify(Change.Removal); } }

    public void ConfirmRemoval(RemovalRequest? request)
    {
        PendingRemoval = null;
        if (request is not { } r) return;
        if (r.Kind == RemovalKind.One) Remove(r.Id); else RemoveAll();
    }

    public void CancelRemoval() => PendingRemoval = null;

    /// The title and explanation shown before removing.
    public string RemovalTitle => PendingRemoval switch
    {
        { Kind: RemovalKind.One } r => "Remove “" + (Items.FirstOrDefault(i => i.Id == r.Id)?.Name ?? "this photo") + "”?",
        { Kind: RemovalKind.All } => VisibleItems.Count == 1 ? "Remove 1 photo?" : $"Remove all {VisibleItems.Count} photos?",
        _ => "",
    };

    public string RemovalMessage
    {
        get
        {
            if (PendingRemoval is { Kind: RemovalKind.All })
                return "Clean Page's copies of the photos, with their corners and settings, will be deleted. Your own photo files and anything you've already saved are not affected.";
            string text = "Clean Page's copy of the photo, with its corners and settings, will be deleted. Your own photo file and anything you've already saved are not affected.";
            if (PendingRemoval is { Kind: RemovalKind.One } r)
            {
                var holding = Books.Where(b => !b.IsShared && b.Pages.Contains(r.Id)).Select(b => "“" + (b.Title.Length == 0 ? "Untitled" : b.Title) + "”").ToList();
                if (holding.Count > 0) text += " It will also be taken out of " + string.Join(", ", holding) + ".";
            }
            return text;
        }
    }

    /// Take a photo off the list and delete its project, with Clean Page's copy. The user's own file is not touched.
    void Remove(Guid id)
    {
        int index = Items.FindIndex(i => i.Id == id);
        if (index < 0) return;
        if (pendingSaves.Remove(id, out var cts)) cts.Cancel();
        Items[index].OnChange = null;
        // the next page in the same list (visible pages, or visible and hidden while Hidden is open)
        var before = ShownItems;
        int shownIndex = Math.Max(0, before.FindIndex(i => i.Id == id));
        Items.RemoveAt(index);
        store.Delete(id);
        TakeOutOfBooks(new HashSet<Guid> { id });
        Notify(Change.Items);
        if (selection == id)
        {
            var list = ShownItems;
            Selection = list.Count == 0 ? null : list[Math.Min(shownIndex, list.Count - 1)].Id;
        }
        UpdateStorageUsed();
    }

    void RemoveAll()
    {
        var going = VisibleItems;                 // hidden pages stay
        foreach (var item in going)
        {
            if (pendingSaves.Remove(item.Id, out var cts)) cts.Cancel();
            item.OnChange = null;
            store.Delete(item.Id);
        }
        var gone = going.Select(i => i.Id).ToHashSet();
        Items.RemoveAll(i => gone.Contains(i.Id));
        TakeOutOfBooks(gone);
        Notify(Change.Items);
        Selection = null;
        UpdateStorageUsed();
    }

    // MARK: the selected photo

    void LoadSession()
    {
        EditingCorners = false;
        ZoomToFit();
        var item = SelectedItem;
        int ticket = ++loadTicket;
        if (item == null)
        {
            session?.Dispose(); session = null; sessionItem = null; Preview = null; IsLoading = false;
            Notify(Change.Preview | Change.Loading | Change.Corners);
            return;
        }
        IsLoading = true;
        Notify(Change.Loading | Change.Corners);
        string path = item.Path;
        var quad = item.Quad;
        var id = item.Id;
        int rotation = item.Rotation;
        work.Add(() =>
        {
            if (ticket != Volatile.Read(ref loadTicket)) return;
            PageSession? s = null;
            try { s = PageSession.Open(Codec, path, quad, rotation); } catch (Exception e) { Console.Error.WriteLine(e); }
            post(() =>
            {
                if (ticket != loadTicket) { s?.Dispose(); return; }
                IsLoading = false;
                var old = session;
                session = s;
                sessionItem = id;
                if (old != null && old != s) work.Add(old.Dispose);       // after any render still using it
                if (s != null)
                {
                    var a = s.Analysis;
                    AutoMargins = new[] { a.BleedL == 0, a.BleedR == 0, a.BleedT == 0, a.BleedB == 0 };
                    if (!Exporting) Message = "";
                    RefreshPreview();
                }
                else
                {
                    Preview = null;
                    ProblemLog.Note(File.Exists(path) ? "Couldn't open a page's photo" : "A page's photo is missing");
                    Message = File.Exists(path)
                        ? "This photo couldn't be opened."
                        : "The original photo can't be found. It may have been moved or deleted. You can remove it from the list.";
                }
                Notify(Change.Loading | Change.Preview | Change.Message | Change.Item);
            });
        });
    }

    public void RefreshPreview()
    {
        if (session is not { } s || SelectedItem is not { } item || sessionItem != item.Id) return;
        int ticket = ++renderTicket;
        if (viewMode == ViewMode.Original)
        {
            Preview = ZoomedIn ? s.Photo : s.Original;
            PreviewMode = ViewMode.Original;
            Notify(Change.Preview);
            return;
        }
        bool full = ZoomedIn && viewMode != ViewMode.Instagram;       // zoomed in: show every detail
        var settings = item.Settings;
        var mode = viewMode;
        var kind = mode switch { ViewMode.Instagram => OutputKind.Instagram, ViewMode.Print when settings.PrintSpec.IsValid => OutputKind.Print, _ => OutputKind.Main };
        work.Add(() =>
        {
            if (ticket != Volatile.Read(ref renderTicket)) return;
            var buffer = Engine.Render(s, settings, full, kind, settings.PrintSpec);
            if (buffer != null)
            {
                if (mode == ViewMode.Transparent) buffer.SurfaceToAlpha(s.Analysis, settings.Tone);     // the same step the saved transparent PNG goes through
                else buffer.Opaque();
            }
            post(() =>
            {
                if (ticket != renderTicket) return;
                Preview = buffer;
                PreviewMode = mode;
                Notify(Change.Preview);
            });
        });
    }

    /// Change the selected photo's settings (and show the result).
    public void UpdateSettings(Func<PhotoSettings, PhotoSettings> change)
    {
        if (SelectedItem is not { } item) return;
        var next = change(item.Settings);
        if (next.Equals(item.Settings)) return;
        item.Settings = next;
        Notify(Change.Item);
        RefreshPreview();
    }

    public void ResetSettings() => UpdateSettings(_ => new PhotoSettings());

    public void ApplyToAll()
    {
        if (SelectedItem is not { } current) return;
        // which sides get a margin depends on each photo, so those choices are not copied
        var shared = current.Settings;
        foreach (var item in Items.Where(i => i.Id != current.Id))
            item.Settings = shared with { MarginL = item.Settings.MarginL, MarginR = item.Settings.MarginR, MarginT = item.Settings.MarginT, MarginB = item.Settings.MarginB };
        Message = Items.Count == 2 ? "Settings copied to the other photo." : $"Settings copied to the other {Items.Count - 1} photos.";
        Notify(Change.Message);
    }

    public void Rename(string name)
    {
        if (SelectedItem is not { } item) return;
        item.Name = name;
        Notify(Change.Rows);
    }

    /// Changes the selected photo's details (date, media, description, notes).
    public void UpdateDetails(Func<PageDetails, PageDetails> change)
    {
        if (SelectedItem is not { } item) return;
        item.Details = change(item.Details);
    }

    // MARK: naming new photos

    // Right after a photo is imported, a window asks for its name, when it was made and so on, one photo at a time.
    readonly List<Guid> namingQueue = new();
    int namingTotal;

    /// The photo waiting to be named, if any.
    public PhotoItem? Naming => namingQueue.Select(id => Items.FirstOrDefault(i => i.Id == id)).FirstOrDefault(i => i != null);

    /// "Photo 2 of 5" while several are waiting; empty for one.
    public string NamingProgress
    {
        get
        {
            int left = namingQueue.Count(id => Items.Any(i => i.Id == id));
            return namingTotal > 1 && left > 0 ? $"Photo {namingTotal - left + 1} of {namingTotal}" : "";
        }
    }

    public bool NamingSeveral => namingQueue.Count(id => Items.Any(i => i.Id == id)) > 1;

    /// Saves what was typed for a new photo and moves on to the next.
    public void FinishNaming(Guid id, string name, PageDetails details)
    {
        if (Items.FirstOrDefault(i => i.Id == id) is { } item)
        {
            if (name.Trim().Length > 0) item.Name = name.Trim();
            item.Details = details;
        }
        NextNaming(id);
        Notify(Change.Item | Change.Rows);
    }

    /// Keeps the photo's default name and details and moves on to the next.
    public void SkipNaming(Guid id) => NextNaming(id);

    /// Keeps the defaults for every photo still waiting.
    public void SkipAllNaming()
    {
        namingQueue.Clear();
        namingTotal = 0;
        Notify(Change.Naming);
    }

    void NextNaming(Guid id)
    {
        namingQueue.Remove(id);
        if (Naming == null) { namingQueue.Clear(); namingTotal = 0; }
        Notify(Change.Naming);
    }

    /// The media of the most recently added piece that has one, as the default for a new photo.
    public string LastMedia => Items.Where(i => i.Details.Media.Trim().Length > 0).OrderByDescending(i => i.Created)
        .Select(i => i.Details.Media.Trim()).FirstOrDefault() ?? "";

    /// Media already used on other photos, most used first, for suggestions while typing.
    public List<string> UsedMedia => Items.Select(i => i.Details.Media.Trim()).Where(m => m.Length > 0)
        .GroupBy(m => m, StringComparer.OrdinalIgnoreCase).OrderByDescending(g => g.Count()).Select(g => g.First()).ToList();

    // MARK: rotation

    /// Turn the selected photo a quarter turn counter-clockwise (left), like Photos.
    public void RotateSelected()
    {
        if (SelectedItem is not { } item || EditingCorners) return;
        if (item.Quad is { Length: 8 } q && Session is { } s)
        {
            // carry hand-placed corners along with the photo: (x, y) -> (y, width - x)
            float w = s.PhotoWidth;
            var turned = new float[8];
            for (int i = 0; i < 4; i++) { turned[2 * i] = q[2 * i + 1]; turned[2 * i + 1] = w - q[2 * i]; }
            item.Quad = new[] { turned[2], turned[3], turned[4], turned[5], turned[6], turned[7], turned[0], turned[1] };
        }
        else item.Quad = null;
        item.Rotation = (item.Rotation + 3) % 4;   // a quarter turn counter-clockwise, like Photos
        Notify(Change.Rows);
        LoadSession();
    }

    // MARK: page corners

    public void BeginEditingCorners()
    {
        if (Session is not { } s) return;
        ZoomToFit();
        EditQuad = (float[])s.Quad.Clone();
        EditingCorners = true;
        Notify(Change.Corners);
    }

    public void MoveCorner(int index, float x, float y)
    {
        if (!EditingCorners || session == null || index < 0 || index > 3) return;
        EditQuad[2 * index] = Math.Clamp(x, 0, session.PhotoWidth);
        EditQuad[2 * index + 1] = Math.Clamp(y, 0, session.PhotoHeight);
        Notify(Change.Corners);
    }

    public void CommitCorners()
    {
        if (SelectedItem is not { } item || EditQuad.Length != 8) { EditingCorners = false; Notify(Change.Corners); return; }
        item.Quad = (float[])EditQuad.Clone();
        LoadSession();
    }

    public void CancelCorners()
    {
        ZoomToFit();
        EditingCorners = false;
        Notify(Change.Corners);
    }

    public void FindPageAutomatically()
    {
        if (SelectedItem is not { } item) return;
        item.Quad = null;
        LoadSession();
    }

    public void UseWholePhoto()
    {
        if (SelectedItem is not { } item || Session is not { } s) return;
        item.Quad = Engine.WholeFrame(s.PhotoWidth, s.PhotoHeight);
        LoadSession();
    }

    // MARK: zoom
    // Zoom 1 = the whole image fits the view. ZoomCenter is the point of the image (0...1 across and down) shown in
    // the middle of the view.

    public const double MaxZoom = 8, ZoomInset = 24;
    public double Zoom { get; private set; } = 1;
    public (double X, double Y) ZoomCenter { get; private set; } = (0.5, 0.5);
    public bool ZoomedIn { get; private set; }          // past this point the preview is shown at full resolution
    public (double W, double H) Viewport = (800, 600);  // set by the screen as it lays out
    public (double W, double H) Content = (3, 4);       // proportions of what is shown

    public readonly record struct Rect(double X, double Y, double W, double H);

    /// Where the image sits in a view of the given size, for a given zoom and centre point.
    public static Rect DisplayRect((double W, double H) view, (double W, double H) aspect, double zoom, (double X, double Y) c)
    {
        if (aspect.W <= 0 || aspect.H <= 0 || view.W <= 0 || view.H <= 0) return default;
        double fit = Math.Min(Math.Max(1, view.W - 2 * ZoomInset) / aspect.W, Math.Max(1, view.H - 2 * ZoomInset) / aspect.H);
        double w = aspect.W * fit * zoom, h = aspect.H * fit * zoom;
        double x = view.W / 2 - c.X * w, y = view.H / 2 - c.Y * h;
        x = w <= view.W ? (view.W - w) / 2 : Math.Min(0, Math.Max(view.W - w, x));
        y = h <= view.H ? (view.H - h) / 2 : Math.Min(0, Math.Max(view.H - h, y));
        return new Rect(x, y, w, h);
    }

    public Rect CurrentRect => DisplayRect(Viewport, Content, Zoom, ZoomCenter);

    (double, double) Clamped((double X, double Y) c, double z)
    {
        var r = DisplayRect(Viewport, Content, z, (0.5, 0.5));
        static double Clamp(double v, double d, double s) => d <= s || d <= 0 ? 0.5 : Math.Min(Math.Max(v, s / 2 / d), 1 - s / 2 / d);
        return (Clamp(c.X, r.W, Viewport.W), Clamp(c.Y, r.H, Viewport.H));
    }

    /// Change the zoom. With `keep`, that point of the view stays over the same spot of the image.
    public void SetZoom(double z, (double X, double Y)? keep = null)
    {
        double nz = Math.Clamp(z, 1, MaxZoom);
        var c = ZoomCenter;
        if (keep is { } p)
        {
            var old = CurrentRect;
            var nr = DisplayRect(Viewport, Content, nz, (0.5, 0.5));
            if (old.W > 0 && old.H > 0 && nr.W > 0 && nr.H > 0)
            {
                double ux = (p.X - old.X) / old.W, uy = (p.Y - old.Y) / old.H;
                c = (ux + (Viewport.W / 2 - p.X) / nr.W, uy + (Viewport.H / 2 - p.Y) / nr.H);
            }
        }
        Zoom = nz;
        ZoomCenter = Clamped(c, nz);
        UpdateZoomedIn();
        Notify(Change.Zoom);
    }

    public void SetZoomCenter((double X, double Y) c) { ZoomCenter = Clamped(c, Zoom); Notify(Change.Zoom); }

    /// Move a zoomed-in image by a distance in view pixels.
    public void Pan(double dx, double dy)
    {
        var r = CurrentRect;
        if (Zoom <= 1.001 || r.W <= 0 || r.H <= 0) return;
        SetZoomCenter((ZoomCenter.X - dx / r.W, ZoomCenter.Y - dy / r.H));
    }

    public void ZoomIn() => SetZoom(Zoom * 1.5);
    public void ZoomOut() => SetZoom(Zoom / 1.5);
    public void ZoomToFit() { ZoomCenter = (0.5, 0.5); SetZoom(1); }

    /// Double-click: zoom in on that spot, or back out to the whole image.
    public void ToggleZoom((double X, double Y) point) { if (Zoom < 1.9) SetZoom(3, point); else ZoomToFit(); }

    public string ZoomLabel => Zoom <= 1.001 ? "Fit" : $"{Zoom:0.0}×";

    void UpdateZoomedIn()
    {
        bool z = Zoom > 1.25;
        if (z == ZoomedIn) return;
        ZoomedIn = z;
        if (!EditingCorners) RefreshPreview();
    }

    /// The photo shown in the corner editor: full size when zoomed in, so a corner can be placed exactly.
    public PixelBuffer? CornerImage => Session is { } s ? (ZoomedIn ? s.Photo : s.Original) : null;

    // MARK: export

    public void Export(bool all)
    {
        var targets = all ? VisibleItems :           // hidden pages only one by one
                       (SelectedItem is { } sel ? new List<PhotoItem> { sel } : new());
        if (targets.Count == 0 || Exporting) return;
        bool sign = SignShare;
        Exporting = true;
        Message = "Exporting…";
        Notify(Change.Exporting | Change.Message);
        bool wantPrint = Prefs.PrintEnabled, wantPDF = Prefs.PrintPDF, instagram = Prefs.AlsoInstagram, png = Prefs.AlsoPNG;
        bool? original = Prefs.AlsoOriginal ? Prefs.OriginalPrefix : null;
        string folder = SaveFolder;
        var current = Session;
        var currentID = sessionItem;
        var jobs = targets.Select(i => (Item: i, i.Path, i.Quad, i.Settings, i.Rotation, i.Name, i.Details)).ToList();
        work.Add(() =>
        {
            int done = 0, failed = 0;
            string? lastFolder = null;
            var usedNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var job in jobs)
            {
                // two photos given the same name must not overwrite each other
                string dirKey = folder;
                string wanted = Names.SafeName(job.Name, job.Path), name = wanted;
                for (int suffix = 2; !usedNames.Add(dirKey + "/" + name); suffix++) name = wanted + " " + suffix;
                bool ok = false;
                PageSession? s = job.Item.Id == currentID ? current : null;
                bool own = s == null;
                try
                {
                    s ??= PageSession.Open(Codec, job.Path, job.Quad, job.Rotation);
                    if (s != null && Engine.Export(Codec, s, job.Settings, job.Path, name, folder, instagram, png,
                                                   wantPrint && job.Settings.PrintSpec.IsValid ? job.Settings.PrintSpec : null, wantPDF, original,
                                                   job.Details, job.Name, sign ? Signature.Make(Prefs, job.Details) : null) is { } files)
                    {
                        ok = true;
                        lastFolder = System.IO.Path.GetDirectoryName(files[0]);
                    }
                }
                catch (Exception e) { Console.Error.WriteLine(e); }
                finally { if (own) s?.Dispose(); }
                if (ok) done++; else failed++;
                int d = done + failed, total = jobs.Count;
                bool saved = ok;
                post(() =>
                {
                    job.Item.Status = saved ? PhotoItem.State.Exported : PhotoItem.State.Failed;
                    Message = $"Exporting {d} of {total}…";
                    Notify(Change.Rows | Change.Message);
                });
            }
            int dd = done, ff = failed;
            post(() =>
            {
                Exporting = false;
                LastExportFolder = lastFolder;
                if (ff > 0) ProblemLog.Note("Couldn't export " + ff + (ff == 1 ? " page" : " pages"));
                Message = ff == 0 ? (dd == 1 ? "Exported 1 page." : $"Exported {dd} pages.") : $"Exported {dd}. {ff} couldn’t be exported.";
                Notify(Change.Exporting | Change.Message);
            });
        });
    }

    /// Every kind of picture the Share / Export window offers for the selected page, made when it opens so each
    /// one's size can be shown. Null while they're being made.
    public ShareFiles? Prepared { get; private set; }
    /// Sign this share or export with the artist profile; set on again each time the window opens.
    public bool SignShare = true;

    public void SaveArtist(string name, string link, string email)
    {
        Prefs.ArtistName = name.Trim(); Prefs.ArtistLink = link.Trim(); Prefs.ArtistEmail = email.Trim();
        Prefs.ArtistConfirmed = DateTime.Now;
        SavePrefs();
        Notify(Change.Preferences);
    }

    /// The profile is set but nobody has checked it for a year (user, Dec 20). A profile from before the check
    /// existed counts from the first time this is asked.
    public bool ArtistDueForCheck
    {
        get
        {
            if (Prefs.ArtistName.Length == 0) return false;
            if (Prefs.ArtistConfirmed is not { } when) { Prefs.ArtistConfirmed = DateTime.Now; Prefs.Save(); return false; }
            return DateTime.Now >= when.AddYears(1);
        }
    }

    /// The profile button shows a dot: not set up yet, or due for its yearly check.
    public bool ArtistNeedsAttention => Prefs.ArtistName.Length == 0 || ArtistDueForCheck;

    /// The person said the profile is still right.
    public void ConfirmArtist()
    {
        Prefs.ArtistConfirmed = DateTime.Now;
        SavePrefs();
    }

    /// The profile as one line per field, for the yearly question.
    public string ArtistSummary => string.Join("\n", new[] { Prefs.ArtistName, Prefs.ArtistLink, Prefs.ArtistEmail }.Where(x => x.Length > 0));
    int shareTicket;

    public void PrepareShareFiles()
    {
        Prepared = null;
        Notify(Change.Share);
        if (SelectedItem is not { } item) return;
        int ticket = ++shareTicket;
        var current = sessionItem == item.Id ? Session : null;
        var job = (item.Path, item.Quad, item.Rotation, item.Settings, item.Name, item.Details);
        var signature = SignShare ? Signature.Make(Prefs, item.Details) : null;
        string dir = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "Clean Page Share");
        work.Add(() =>
        {
            var made = new ShareFiles();
            try { if (Directory.Exists(dir)) Directory.Delete(dir, true); } catch { }
            string folder = System.IO.Path.Combine(dir, Guid.NewGuid().ToString("N"));
            PageSession? s = current;
            bool own = s == null;
            try
            {
                s ??= PageSession.Open(Codec, job.Path, job.Quad, job.Rotation);
                var spec = job.Settings.PrintSpec;
                if (s != null && Engine.Export(Codec, s, job.Settings, job.Path, job.Name, folder, true, true,
                                               spec.IsValid ? spec : null, spec.IsValid, true, job.Details, job.Name, signature) is { } files)
                {
                    for (int i = 0; i < files.Count; i++)
                    {
                        string f = files[i], file = System.IO.Path.GetFileName(f);
                        var sf = ShareFile.Of(f);
                        if (i == 0) made.Main = sf;
                        else if (file.StartsWith("[ORIGINAL] ")) made.Original = sf;
                        else if (file.EndsWith(".pdf", StringComparison.OrdinalIgnoreCase)) made.Pdf = sf;
                        else if (file.EndsWith(" transparent.png")) made.Png = sf;
                        else if (file.EndsWith(" 3x4 IG.jpg")) made.Instagram = sf;
                        else made.Print = sf;
                    }
                }
            }
            catch (Exception e) { Console.Error.WriteLine(e); ProblemLog.Note("Couldn't make the pictures to share", e); }
            finally { if (own) s?.Dispose(); }
            post(() =>
            {
                if (ticket != shareTicket) return;
                Prepared = made;
                Notify(Change.Share);
            });
        });
    }

    /// The files the chosen options add up to, for the selected page.
    public List<ShareFile> ChosenShareFiles()
    {
        if (Prepared is not { } f) return new();
        return new[] { f.Main, Prefs.AlsoInstagram ? f.Instagram : null, Prefs.AlsoPNG ? f.Png : null,
                       Prefs.PrintEnabled ? f.Print : null, Prefs.PrintEnabled && Prefs.PrintPDF ? f.Pdf : null,
                       Prefs.AlsoOriginal ? f.Original : null }
            .Where(x => x != null).Select(x => x!).ToList();
    }

    public string ExportAllTitle => $"All {VisibleItems.Count} Pages";     // hidden pages are left out

    /// Where pictures are saved unless the user chose another folder: Pictures/Clean Page.
    public static string DefaultSaveFolder
    {
        get
        {
            string pictures = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures);
            if (string.IsNullOrEmpty(pictures))
                pictures = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Pictures");
            return System.IO.Path.Combine(pictures, "Clean Page");
        }
    }

    /// The folder pictures are saved in: the one chosen last, or Pictures/Clean Page.
    public string SaveFolder => string.IsNullOrEmpty(Prefs.SaveFolder) ? DefaultSaveFolder : Prefs.SaveFolder;

    /// Remembers the folder the user chose (null goes back to Pictures/Clean Page).
    public void SetSaveFolder(string? folder)
    {
        Prefs.SaveFolder = string.IsNullOrEmpty(folder) ? null : folder;
        SavePrefs();
    }

    public string DestinationNote => string.IsNullOrEmpty(Prefs.SaveFolder)
        ? "Exported to Pictures › Clean Page."
        : "Exported to “" + System.IO.Path.GetFileName(Prefs.SaveFolder.TrimEnd(System.IO.Path.DirectorySeparatorChar)) + "”.";

    // MARK: updates

    public UpdateInfo? AvailableUpdate { get; private set; }

    /// Looks once for a newer version (the only time Clean Page uses the internet). Quietly does nothing offline.
    public void CheckForUpdates(string currentVersion, string platform, bool userAsked = false)
    {
        Task.Run(async () =>
        {
            var info = await Updates.Check(currentVersion, platform);
            post(() =>
            {
                if (info != null && (userAsked || info.Version != Prefs.SkippedVersion))
                {
                    AvailableUpdate = info;
                    Notify(Change.Update);
                }
                else if (userAsked)
                {
                    Message = info == null ? "Clean Page is up to date." : "";
                    Notify(Change.Message);
                }
            });
        });
    }

    public void SkipUpdate()
    {
        if (AvailableUpdate is { } u) { Prefs.SkippedVersion = u.Version; Prefs.Save(); }
        AvailableUpdate = null;
        Notify(Change.Update);
    }
}

/// Sorts "Photo 2" before "Photo 10", like a file browser.
public sealed class NaturalComparer : IComparer<string>
{
    public static readonly NaturalComparer Instance = new();
    public int Compare(string? a, string? b)
    {
        a ??= ""; b ??= "";
        int i = 0, j = 0;
        while (i < a.Length && j < b.Length)
        {
            if (char.IsDigit(a[i]) && char.IsDigit(b[j]))
            {
                int si = i, sj = j;
                while (i < a.Length && char.IsDigit(a[i])) i++;
                while (j < b.Length && char.IsDigit(b[j])) j++;
                var na = a[si..i].TrimStart('0'); var nb = b[sj..j].TrimStart('0');
                if (na.Length != nb.Length) return na.Length.CompareTo(nb.Length);
                int c = string.CompareOrdinal(na, nb);
                if (c != 0) return c;
            }
            else
            {
                int c = string.Compare(a[i].ToString(), b[j].ToString(), StringComparison.CurrentCultureIgnoreCase);
                if (c != 0) return c;
                i++; j++;
            }
        }
        return (a.Length - i).CompareTo(b.Length - j);
    }
}
