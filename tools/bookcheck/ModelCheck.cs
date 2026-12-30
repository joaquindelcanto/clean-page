// The book rules in the shared model (desktop/CleanPage.Shared/BookLibrary.cs), tried on two pretend computers
// ("A" and "B", two data folders) in one process: `dotnet run --project tools/bookcheck -- model <empty dir>`.
// The photos are made-up test patterns in a tiny raw format read by FakeCodec; the C engine really cleans them.
using CleanPage;

static class ModelCheck
{
    static int problems;
    static void Check(bool ok, string what) { Console.WriteLine((ok ? "ok      " : "PROBLEM ") + what); if (!ok) problems++; }

    static readonly Queue<Action> queue = new();
    static void Post(Action a) { lock (queue) queue.Enqueue(a); }

    /// Runs posted work until `done` is true (or 60 s pass).
    static bool Pump(Func<bool> done)
    {
        var until = DateTime.UtcNow.AddSeconds(60);
        while (DateTime.UtcNow < until)
        {
            Action? a = null;
            lock (queue) if (queue.Count > 0) a = queue.Dequeue();
            if (a != null) { a(); continue; }
            if (done()) return true;
            Thread.Sleep(10);
        }
        return done();
    }

    sealed class Computer
    {
        public readonly string Data;
        public readonly AppModel Model;
        public Computer(string root, string name)
        {
            Data = Path.Combine(root, name);
            Library.Folder = Data;
            Model = new AppModel(new FakeCodec(), Post, new ProjectStore(Path.Combine(Data, "Projects")));
        }
        public void Use() => Library.Folder = Data;

        /// Sends a book and returns the file (copied out of the temporary folder, which the next send empties).
        public string Send(Guid book, bool forOthers, bool includeHidden, string copyTo)
        {
            Use();
            Model.ReadyBookFile = null;
            Model.SendBook(book, forOthers, includeHidden);
            Pump(() => Model.ReadyBookFile != null && Model.BookBusy == null);
            File.Copy(Model.ReadyBookFile!.Path, copyTo, true);
            return copyTo;
        }

        public BookAlert? Open(string file)
        {
            Use();
            Model.BookAlert = null;
            Model.OpenBookFile(file);
            Pump(() => Model.BookAlert != null && Model.BookBusy == null);
            return Model.BookAlert;
        }

        /// Opens a book file from the person's other computer, answering "yes, it's mine" if asked.
        public BookAlert? OpenMine(string file)
        {
            var alert = Open(file);
            if (alert is not BookAlert.IsThisYou q) return alert;
            Model.AnswerIsThisYou(q.Import, true);
            Pump(() => Model.BookAlert is not null and not BookAlert.IsThisYou && Model.BookBusy == null);
            return Model.BookAlert;
        }

        public void Settle() => Pump(() => false || queueEmpty());
        static bool queueEmpty() { lock (queue) return queue.Count == 0; }
    }

    public static int Run(string root)
    {
        if (Directory.Exists(root)) Directory.Delete(root, true);
        Directory.CreateDirectory(root);
        string photos = Path.Combine(root, "photos");
        Directory.CreateDirectory(photos);
        for (int i = 1; i <= 3; i++) FakeCodec.WritePattern(Path.Combine(photos, $"Test Pattern {i}.raw"), 600 + 40 * i, 800, i);

        // A: three pages, a book of two
        var a = new Computer(root, "A");
        a.Model.Add(Directory.GetFiles(photos).OrderBy(f => f));
        Pump(() => a.Model.Items.Count == 3);
        var p1 = a.Model.Items[0]; var p2 = a.Model.Items[1]; var p3 = a.Model.Items[2];
        p1.Name = "Sam Rivera Study"; p1.Details = new PageDetails("2026", "Pencil", "A test pattern", "private note", "");
        p2.Quad = new[] { 10.25f, 12.03125f, 650.5f, 11f, 655.77777f, 790.1f, 8f, 795.3333f };
        p2.Settings = p2.Settings with { Margin = 0.1 + 0.2, Whitening = 0.65 };
        a.Model.Prefs.ArtistName = "Sam Rivera";
        var book = a.Model.NewBook(new[] { p1.Id, p2.Id });
        a.Model.UpdateBook(book, b => { b.Title = "Test Book"; b.Layout = BookLayout.BookPage; });
        Check(a.Model.Book(book)!.Pages.Count == 2 && a.Model.BooksHolding(p1.Id).Count == 1, "A: a book of two pages");
        a.Model.AddPages(new[] { p2.Id, p3.Id }, book, 0);
        Check(a.Model.Book(book)!.Pages.SequenceEqual(new[] { p3.Id, p1.Id, p2.Id }), "A: adding skips pages already in the book");
        a.Model.MovePage(p3.Id, book, 2);
        a.Model.TakeOut(p3.Id, book);
        Check(a.Model.Book(book)!.Pages.SequenceEqual(new[] { p1.Id, p2.Id }) && a.Model.Items.Count == 3, "A: move and take out (the page stays in All Pages)");
        a.Settle();

        // A → B, to my other devices
        string f1 = a.Send(book, false, true, Path.Combine(root, "1.cleanbook"));
        string sentVersion = a.Model.Book(book)!.Exchanged ?? "";
        Check(sentVersion == a.Model.VersionOf(a.Model.Book(book)!), "A: the book remembers the version it sent");
        var b = new Computer(root, "B");
        var alert = b.Open(f1);
        Check(alert is BookAlert.IsThisYou, "B: a book from an unknown Clean Page asks whether it's yours");
        b.Model.AnswerIsThisYou(((BookAlert.IsThisYou)alert!).Import, true);
        Pump(() => b.Model.BookAlert is BookAlert.Done && b.Model.BookBusy == null);
        Check(b.Model.BookAlert is BookAlert.Done { Title: "Book Added" }, "B: Book Added");
        var bb = b.Model.Book(book);
        Check(bb != null && b.Model.Items.Count == 2 && bb.Exchanged == sentVersion, "B: same book ID, its two pages, version remembered");
        Check(bb != null && b.Model.VersionOf(bb) == sentVersion, "B: the book's version works out the same on B (fingerprints match)");
        var bp2 = b.Model.PageItem(p2.Id)!;
        Check(bp2.Quad!.SequenceEqual(p2.Quad!) && bp2.Settings == p2.Settings && b.Model.PageItem(p1.Id)!.Details.Notes == "private note",
              "B: corners, settings and notes came along");
        Check(b.Open(f1) is BookAlert.Done { Title: "Already Here" }, "B: the same file again: Already Here");

        // changed only on B → back on A: Book Updated, with Undo
        b.Model.PageItem(p1.Id)!.Name = "Renamed on B";
        b.Model.MovePage(p2.Id, book, 0);
        b.Settle();
        string f2 = b.Send(book, false, true, Path.Combine(root, "2.cleanbook"));
        alert = a.OpenMine(f2);
        Check(alert is BookAlert.Done { Title: "Book Updated" }, "A: Book Updated: " + (alert as BookAlert.Done)?.Message);
        Check(p1.Name == "Renamed on B" && a.Model.Book(book)!.Pages[0] == p2.Id, "A: the rename and the new order arrived");
        a.Model.UndoImport(((BookAlert.Done)alert!).Undo!);
        Check(p1.Name == "Sam Rivera Study" && a.Model.Book(book)!.Pages[0] == p1.Id, "A: Undo puts it back");
        alert = a.Open(f2);
        Check(alert is BookAlert.Done { Title: "Book Updated" } && p1.Name == "Renamed on B", "A: opened again after Undo: updated");
        a.Settle();
        Check(a.Model.Book(book)!.Exchanged == a.Model.VersionOf(a.Model.Book(book)!), "A: in step with B again");

        // changed on both → Keep Both
        a.Model.UpdateBook(book, x => x.Title = "Title from A");
        var bp1 = b.Model.PageItem(p1.Id)!;
        bp1.Settings = bp1.Settings with { Contrast = 1.2 };
        b.Settle();
        string f3 = b.Send(book, false, true, Path.Combine(root, "3.cleanbook"));
        alert = a.Open(f3);
        Check(alert is BookAlert.Conflict, "A: changed on both asks Replace or Keep Both");
        a.Model.ResolveConflict(((BookAlert.Conflict)alert!).Import, false);
        Pump(() => a.Model.BookAlert is BookAlert.Done && a.Model.BookBusy == null);
        var both = a.Model.Books.FirstOrDefault(x => x.Id != book && x.Title.StartsWith("Test Book (from Ubuntu", StringComparison.Ordinal));
        Check(a.Model.BookAlert is BookAlert.Done { Title: "Kept Both" } && both != null, "A: Kept Both: " + (a.Model.BookAlert as BookAlert.Done)?.Message);
        Check(both != null && both.Pages.Count == 2 && both.Pages.Contains(p2.Id) && !both.Pages.Contains(p1.Id) && a.Model.Items.Count == 4,
              "A: the page changed on both became a new page; the unchanged one is shared");
        Check(a.Model.Book(book)!.Title == "Title from A" && p1.Settings.Contrast == 1.0, "A: its own book is as it was");

        // to someone else: finished pictures, no notes, not hidden; arrives in Books Shared With You
        p1.Hidden = true;
        Check(a.Model.HiddenCount(a.Model.Book(book)!) == 1 && a.Model.HiddenSendQuestion(book, true)?.Title == "Include the Hidden Page?",
              "A: a hidden page is asked about before sending");
        Check(a.Model.ShownPages(a.Model.Book(book)!).Count == 1, "A: the book shows only the visible page while Hidden is locked");
        a.Model.Authenticate = (_, answer) => answer(false);
        a.Model.ReadyBookFile = null;
        a.Model.SendBook(book, true, true);
        a.Settle();
        Check(a.Model.ReadyBookFile == null, "A: including hidden pages needs the password (refused: nothing sent)");
        a.Model.Authenticate = (_, answer) => answer(true);
        string before = a.Model.Book(book)!.Exchanged ?? "";
        string fLeave = a.Send(book, false, false, Path.Combine(root, "4.cleanbook"));
        Check(BookFile.Read(fLeave).Manifest.Pages.Count == 1 && a.Model.Book(book)!.Exchanged == before,
              "A: Leave Them Out sends only the visible page and doesn't count as in step");
        string f5 = a.Send(book, true, true, Path.Combine(root, "5.cleanbook"));
        var m5 = BookFile.Read(f5).Manifest;
        Check(m5.ForOthers && m5.Pages.All(p => p.Kind == BookFile.PageKind.Picture && !p.Record.Hidden && p.Record.Details.Notes == "" && p.Record.Quad == null),
              "A: for someone else: finished pictures, no notes, no corners, not hidden");
        Check(m5.Pages.All(p => p.Record.Details.Artist == "Sam Rivera"), "A: each picture names the artist");
        var c = new Computer(root, "C");
        alert = c.Open(f5);
        Check(alert is BookAlert.Done { Title: "Book Added" } && c.Model.SharedBooks.Count == 1 && c.Model.Items.Count == 0 && c.Model.Received.Count == 2,
              "C: someone else's book goes to Shared With You, never into All Pages");
        Check(c.Open(f5) is BookAlert.Done { Title: "Already Here" }, "C: the same file again: Already Here");
        var copy = c.Model.CopyBook(c.Model.SharedBooks[0].Id);
        c.Model.DeleteBook(c.Model.SharedBooks[0].Id);
        Check(c.Model.YourBooks.Count == 1 && c.Model.Received.Count == 2, "C: Make a Copy keeps the pictures after the shared book is removed");
        c.Model.DeleteBook(copy!.Value);
        Check(c.Model.Received.Count == 0 && !Directory.EnumerateDirectories(Path.Combine(c.Data, "Received")).Any(), "C: pictures no book uses are deleted");
        Check(a.Open(f5) is BookAlert.Done { Title: "Already Here" }, "A: its own book made for someone else: Already Here");

        // removing a page takes it out of every book, and the question says so
        a.Use();
        a.Model.RequestRemove(p2.Id);
        Check(a.Model.RemovalMessage.Contains("It will also be taken out of ") && a.Model.RemovalMessage.Contains("“Title from A”")
              && a.Model.RemovalMessage.Contains("“Test Book (from Ubuntu"), "A: the removal question names the books: " + a.Model.RemovalMessage[^80..]);
        a.Model.ConfirmRemoval(a.Model.PendingRemoval);
        Check(a.Model.Books.All(x => !x.Pages.Contains(p2.Id)), "A: a removed page is taken out of every book");
        a.Model.Shutdown();
        var reread = new BookStore(Path.Combine(a.Data, "Books.json")).Load();
        Check(reread.Count == a.Model.Books.Count && reread[0].Title == a.Model.Books[0].Title, "A: Books.json saved");

        Console.WriteLine(problems == 0 ? "All model checks passed." : $"{problems} problems.");
        return problems == 0 ? 0 : 1;
    }
}

/// A made-up photo format for tests: "RAWRGBA1", width and height (4 bytes each), then RGBA. "JPEG" and "PNG"
/// files are the same bytes after a JPEG start marker, so saved pictures can be read back too.
sealed class FakeCodec : IImageCodec
{
    static readonly byte[] Magic = "RAWRGBA1"u8.ToArray();
    public IReadOnlySet<string> Extensions { get; } = new HashSet<string> { "raw", "jpg" };

    public static void WritePattern(string path, int w, int h, int seed)
    {
        var p = new PixelBuffer(w, h);
        var rnd = new Random(seed);
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
            {
                int i = (y * w + x) * 4;
                bool ink = Math.Abs((x - w / 2) * (x - w / 2) + (y - h / 2) * (y - h / 2) - (w / 4) * (w / 4)) < w * 3 && x % 7 != seed;
                byte paper = (byte)(225 + rnd.Next(6) - y * 20 / h);
                p.Data[i] = ink ? (byte)40 : paper; p.Data[i + 1] = ink ? (byte)60 : (byte)(paper - 4); p.Data[i + 2] = ink ? (byte)150 : (byte)(paper - 12); p.Data[i + 3] = 255;
            }
        File.WriteAllBytes(path, Encode(p));
    }

    static byte[] Encode(PixelBuffer p)
    {
        var o = new byte[2 + Magic.Length + 8 + p.Data.Length];
        o[0] = 0xFF; o[1] = 0xD8;
        Magic.CopyTo(o, 2);
        BitConverter.GetBytes(p.Width).CopyTo(o, 10);
        BitConverter.GetBytes(p.Height).CopyTo(o, 14);
        p.Data.CopyTo(o, 18);
        return o;
    }

    public PixelBuffer? Load(string path)
    {
        var d = File.ReadAllBytes(path);
        int at = d.AsSpan().IndexOf(Magic);
        if (at < 0) return null;
        int w = BitConverter.ToInt32(d, at + 8), h = BitConverter.ToInt32(d, at + 12);
        var p = new PixelBuffer(w, h);
        Buffer.BlockCopy(d, at + 16, p.Data, 0, w * h * 4);
        return p;
    }

    public PixelBuffer? Thumbnail(string path, int size) => null;
    public byte[] EncodeJpeg(PixelBuffer image, int quality) => Encode(image);
    public byte[] EncodePng(PixelBuffer image) => Encode(image);
}
