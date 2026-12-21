import SwiftUI
import UniformTypeIdentifiers

// Moving books between devices and sharing them with other people (user, Dec 20). The file format and the rules
// are described in Shared/BookFile.swift. Here: making a book file to send, and opening one that arrives.
//
// Opening a book file:
// - From someone else (sent "To Someone Else"): it goes to Books Shared With You, view-only. A newer file of the
//   same book from them updates it.
// - From your own other device ("To My Other Devices"): a new book is added; the same version again changes
//   nothing; a version changed only on the other device updates yours (with Undo); changed on both asks Replace or
//   Keep Both. A page taken out over there leaves the book here but stays in All Pages.
// - The first book with original photos from an unknown Clean Page asks whether it's the person's own device.

/// A book file being opened: a private copy of it, and what it holds.
final class BookImport {
    let url: URL
    let manifest: BookFile.Manifest
    let start: Int64

    init(url: URL, manifest: BookFile.Manifest, start: Int64) {
        self.url = url
        self.manifest = manifest
        self.start = start
    }

    var title: String { manifest.book.title.isEmpty ? "Untitled" : manifest.book.title }
}

/// What a book import changed, so it can be undone.
struct BookUndo {
    var books: [BookRecord]
    var records: [ProjectRecord]        // your pages as they were before their edits were updated
    var newPages: [UUID]                // pages added to All Pages
}

enum BookAlert: Identifiable {
    case isThisYou(BookImport)
    case conflict(BookImport)
    case done(title: String, message: String, undo: BookUndo?)

    var id: String {
        switch self {
        case .isThisYou(let i): return "you-" + i.url.path
        case .conflict(let i): return "conflict-" + i.url.path
        case .done(let t, let m, _): return "done-" + t + m
        }
    }
}

private enum ImportMode { case new, update, keepBoth }

/// What to do with one page of an incoming book (worked out on the main thread, done in the background).
private enum PageAction {
    case reuse(UUID)                                          // already here and the same
    case createPage(BookFile.Page, UUID)                      // a new page in All Pages, with this ID
    case updatePage(BookFile.Page, replacePhoto: Bool)        // your page, with the other device's edits
    case receive(BookFile.Page, UUID, render: Bool)           // a finished picture (made here from the photo if render)
}

extension AppModel {

    // MARK: received pictures

    func loadReceived() {
        var all: [UUID: PhotoItem] = [:]
        for (record, info) in ReceivedStore.shared.loadAll() {
            let item = PhotoItem(record: record, receivedFolder: ReceivedStore.shared.folder(for: record.id), receivedInfo: info)
            all[record.id] = item
            loadThumbnail(item)
        }
        received = all
    }

    /// Finished pictures no book uses any more are deleted.
    func cleanUpReceived() {
        let used = Set(books.flatMap(\.pages))
        for id in received.keys where !used.contains(id) {
            received[id] = nil
            ReceivedStore.shared.delete(id)
        }
    }

    var yourBooks: [BookRecord] { books.filter { !$0.isShared } }
    var sharedBooks: [BookRecord] { books.filter(\.isShared) }

    /// A page's fingerprint: its edits and photo (yours), or as it came (a finished picture).
    func fingerprint(_ item: PhotoItem) -> String {
        if let info = item.receivedInfo { return info.fingerprint }
        return BookFile.fingerprint(item.record, fileSize: BookFile.fileSize(item.url))
    }

    /// The book's version as it is now on this device.
    func version(of book: BookRecord) -> String {
        var prints: [UUID: String] = [:]
        for item in pageItems(of: book) { prints[item.id] = fingerprint(item) }
        return BookFile.version(book, pageFingerprints: prints)
    }

    /// A copy of someone's shared book in Your Books, to rearrange, retitle or add to.
    @discardableResult
    func copyBook(_ id: UUID) -> UUID? {
        guard var b = book(id) else { return nil }
        b.id = UUID()
        b.from = nil
        b.exchanged = nil
        b.created = Date()
        books.insert(b, at: 0)
        return b.id
    }

    // MARK: sending

    /// Makes a book file to send. For your other devices: each page's photo and edits. For someone else: each
    /// page's finished picture, signed, without private notes.
    func makeBookFile(_ bookID: UUID, forOthers: Bool, done: @escaping (URL?, String) -> Void) {
        guard let book = book(bookID) else { return }
        let pages: [PhotoItem] = pageItems(of: book)
        struct Job { var item: PhotoItem; var record: ProjectRecord; var url: URL; var fingerprint: String; var signature: Signature? }
        let jobs: [Job] = pages.map { item in
            Job(item: item, record: item.record, url: item.url, fingerprint: fingerprint(item),
                signature: item.isReceived ? nil : Signature.make(details: item.details))
        }
        let sender = BookSender(name: ArtistProfile.current.name, library: Library.id)
        let device: String = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let usePrint: Bool = book.layout == .print
        bookBusy = forOthers ? "Making the pictures…" : "Making the book file…"
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let dir = fm.temporaryDirectory.appendingPathComponent("Send", isDirectory: true)
            try? fm.removeItem(at: dir)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var files: [UUID: URL] = [:]
            var entries: [BookFile.Page] = []
            var prints: [UUID: String] = [:]
            for job in jobs {
                var r = job.record
                prints[r.id] = job.fingerprint
                if !forOthers {
                    files[r.id] = job.url
                    entries.append(BookFile.Page(id: r.id, kind: job.item.isReceived ? .picture : .original, record: r,
                                                 fileName: r.originalFileName ?? "original.jpg", fingerprint: job.fingerprint))
                    continue
                }
                // for someone else: the finished picture, and nothing private
                var picture: URL? = job.item.isReceived ? job.url : nil
                if picture == nil, let s = PageSession(url: job.url, quad: r.quad, rotation: r.rotation) {
                    let folder = dir.appendingPathComponent(r.id.uuidString, isDirectory: true)
                    let spec: PrintSpec? = usePrint && r.settings.printSpec.isValid ? r.settings.printSpec : nil
                    let written: [URL]? = autoreleasepool {
                        Engine.export(s, settings: r.settings, source: job.url, name: "picture", folder: folder, instagram: false,
                                      png: false, print: spec, printPDF: false, original: nil, details: r.details,
                                      title: r.name, signature: job.signature)
                    }
                    picture = spec != nil && (written?.count ?? 0) > 1 ? written?.last : written?.first
                }
                guard let file = picture else { continue }
                r.details.notes = ""
                if let artist = job.signature?.artist, r.details.artist.isEmpty { r.details.artist = artist }
                r.rotation = 0
                r.quad = nil
                r.settings = PhotoSettings()
                r.originalFileName = "picture.jpg"
                files[r.id] = file
                entries.append(BookFile.Page(id: r.id, kind: .picture, record: r, fileName: "picture.jpg", fingerprint: job.fingerprint))
            }
            var sent = book
            sent.from = nil
            sent.exchanged = nil
            sent.pages = entries.map(\.id)
            if forOthers && sent.layout == .print { sent.layout = .cleaned }     // the pictures already are the print versions
            let version = BookFile.version(book, pageFingerprints: prints)
            let manifest = BookFile.Manifest(from: sender, device: device, forOthers: forOthers, book: sent,
                                             version: version, pages: entries)
            let name = Engine.safeName(book.title, fallback: URL(fileURLWithPath: "Book")) + "." + BookFile.fileExtension
            let target = dir.appendingPathComponent(name)
            let ok: Bool = (try? BookFile.write(manifest, files: files, to: target)) != nil
            DispatchQueue.main.async {
                self.bookBusy = nil
                done(ok ? target : nil, version)
            }
        }
    }

    /// Opens the share menu with a book file; sent to your own devices, the book remembers the version sent.
    func sendBook(_ bookID: UUID, forOthers: Bool) {
        makeBookFile(bookID, forOthers: forOthers) { url, version in
            guard let url else {
                self.message = "The book file couldn't be made. Is the iPhone full?"
                ProblemLog.note("Couldn't make a book file")
                return
            }
            Presenter.share([url]) { completed in
                if completed && !forOthers { self.updateBook(bookID) { $0.exchanged = version } }
            }
        }
    }

    // MARK: opening

    /// A book file opened from AirDrop, Messages, Mail or Files.
    func openBookFile(_ url: URL) {
        guard url.pathExtension.lowercased() == BookFile.fileExtension else { return }
        bookBusy = "Opening the book…"
        let access = url.startAccessingSecurityScopedResource()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let fm = FileManager.default
            let dir = fm.temporaryDirectory.appendingPathComponent("Incoming", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let copy = dir.appendingPathComponent(UUID().uuidString + "." + BookFile.fileExtension)
            var result: Result<BookImport, Error>
            do {
                try fm.copyItem(at: url, to: copy)
                let (m, start) = try BookFile.read(copy)
                result = .success(BookImport(url: copy, manifest: m, start: start))
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async {
                self.bookBusy = nil
                switch result {
                case .success(let imp): self.decide(imp)
                case .failure(let e):
                    ProblemLog.note("Couldn't open a book file", e)
                    let text: String = (e as? BookFile.Problem) == .newerFormat
                        ? "This book was made by a newer Clean Page. Update Clean Page to open it."
                        : "This file couldn't be opened as a Clean Page book."
                    self.bookAlert = .done(title: "Couldn't Open the Book", message: text, undo: nil)
                }
            }
        }
    }

    private func decide(_ imp: BookImport) {
        let m = imp.manifest
        if m.forOthers {
            if m.from.library == Library.id {
                bookAlert = .done(title: "Already Here", message: "This is your own book “" + imp.title
                                  + "”, made for someone else. Your book is already in Clean Page.", undo: nil)
                return
            }
            importShared(imp)
        } else if Library.isMine(m.from.library) {
            importMine(imp)
        } else {
            bookAlert = .isThisYou(imp)
        }
    }

    /// The answer to "Is this you on another device?"
    func answerIsThisYou(_ imp: BookImport, yes: Bool) {
        if yes {
            Library.mine.insert(imp.manifest.from.library)
            importMine(imp)
        } else {
            importShared(imp)
        }
    }

    /// Works out what to do with one of your own books from another device.
    private func importMine(_ imp: BookImport) {
        let m = imp.manifest
        guard let local = book(m.book.id), !local.isShared else {
            applyMine(imp, mode: .new)
            return
        }
        let now = version(of: local)
        if now == m.version {
            bookAlert = .done(title: "Already Here", message: "You already have this version of “" + imp.title + "”.", undo: nil)
        } else if local.exchanged == now {
            applyMine(imp, mode: .update)                 // changed only over there
        } else if local.exchanged == m.version {
            bookAlert = .done(title: "Kept Your Copy", message: "Your copy of “" + imp.title
                              + "” has changes made after this version was sent, so it was kept as it is.", undo: nil)
        } else {
            bookAlert = .conflict(imp)                    // changed on both
        }
    }

    /// The answer to "changed on both devices": Replace with this version, or Keep Both.
    func resolveConflict(_ imp: BookImport, replace: Bool) {
        applyMine(imp, mode: replace ? .update : .keepBoth)
    }

    private func applyMine(_ imp: BookImport, mode: ImportMode) {
        let m = imp.manifest
        var idMap: [UUID: UUID] = [:]
        var actions: [PageAction] = []
        for p in m.pages {
            switch p.kind {
            case .original:
                if let local = items.first(where: { $0.id == p.id }) {
                    let same: Bool = fingerprint(local) == p.fingerprint
                    if same || mode == .new {
                        actions.append(.reuse(p.id))      // a page already here keeps its own edits in a new book
                        idMap[p.id] = p.id
                    } else if mode == .keepBoth {
                        let new = UUID()
                        actions.append(.createPage(p, new))
                        idMap[p.id] = new
                    } else {
                        let photoChanged: Bool = BookFile.fileSize(local.url) != p.length
                        actions.append(.updatePage(p, replacePhoto: photoChanged))
                        idMap[p.id] = p.id
                    }
                } else {
                    actions.append(.createPage(p, p.id))
                    idMap[p.id] = p.id
                }
            case .picture:
                if let r = received[p.id], r.receivedInfo?.fingerprint == p.fingerprint {
                    actions.append(.reuse(p.id))
                    idMap[p.id] = p.id
                } else {
                    let new: UUID = mode == .keepBoth && received[p.id] != nil ? UUID() : p.id
                    actions.append(.receive(p, new, render: false))
                    idMap[p.id] = new
                }
            }
        }
        runImport(imp, actions: actions) { [self] made in
            let before = books
            var undo = BookUndo(books: before, records: [], newPages: [])
            var changedPages = 0
            for a in actions {
                if case .updatePage(let p, let replaced) = a, let item = items.first(where: { $0.id == p.id }) {
                    undo.records.append(item.record)
                    item.name = p.record.name
                    item.details = p.record.details
                    item.rotation = p.record.rotation
                    item.quad = p.record.quad
                    item.settings = p.record.settings
                    if replaced {
                        bookPictures.forget(item.id)
                        item.thumbnail = nil
                        loadThumbnail(item)
                    }
                    changedPages += 1
                }
            }
            for item in made.pages {
                watch(item)
                items.insert(item, at: 0)
                loadThumbnail(item)
                undo.newPages.append(item.id)
            }
            for item in made.received {
                bookPictures.forget(item.id)
                received[item.id] = item
                loadThumbnail(item)
            }
            var b = m.book
            b.pages = m.book.pages.compactMap { idMap[$0] }
            b.coverPage = m.book.coverPage.flatMap { idMap[$0] }
            b.from = nil
            switch mode {
            case .new:
                b.exchanged = m.version
                books.insert(b, at: 0)
                bookAlert = .done(title: "Book Added", message: "“" + imp.title + "” is in your Books.", undo: undo)
            case .keepBoth:
                b.id = UUID()
                b.exchanged = nil
                let f = DateFormatter()
                f.setLocalizedDateFormatFromTemplate("MMM d")
                b.title = imp.title + " (from " + (m.device ?? "another device") + ", " + f.string(from: m.sent) + ")"
                books.insert(b, at: 0)
                bookAlert = .done(title: "Kept Both", message: "The book that arrived is “" + b.title + "”.", undo: undo)
            case .update:
                let old = book(b.id)
                b.exchanged = m.version
                if let i = books.firstIndex(where: { $0.id == b.id }) { books[i] = b } else { books.insert(b, at: 0) }
                cleanUpReceived()
                bookAlert = .done(title: "Book Updated", message: "“" + imp.title + "”: "
                                  + changeSummary(old: old, new: b, changedPages: changedPages + made.received.count), undo: undo)
            }
        }
    }

    /// "2 pages added, 1 page changed, new order."
    private func changeSummary(old: BookRecord?, new: BookRecord, changedPages: Int) -> String {
        guard let old else { return "updated." }
        func count(_ n: Int, _ what: String) -> String { String(n) + " " + what + (n == 1 ? "" : "s") }
        var parts: [String] = []
        let added = new.pages.filter { !old.pages.contains($0) }.count
        let gone = old.pages.filter { !new.pages.contains($0) }.count
        if added > 0 { parts.append(count(added, "page") + " added") }
        if gone > 0 { parts.append(count(gone, "page") + " taken out") }
        if changedPages > 0 { parts.append(count(changedPages, "page") + " changed") }
        let kept = old.pages.filter { new.pages.contains($0) }
        if kept != new.pages.filter({ old.pages.contains($0) }) { parts.append("new order") }
        if old.title != new.title || old.subtitle != new.subtitle || old.cloth != new.cloth || old.coverID != new.coverID {
            parts.append("new cover")
        }
        if old.layout != new.layout || old.pageWidth != new.pageWidth || old.pageHeight != new.pageHeight || old.margin != new.margin {
            parts.append("new page layout")
        }
        return parts.isEmpty ? "updated." : parts.joined(separator: ", ") + "."
    }

    /// Undoes an import: books, page edits and added pages as they were.
    func undoImport(_ undo: BookUndo) {
        books = undo.books
        for r in undo.records {
            guard let item = items.first(where: { $0.id == r.id }) else { continue }
            item.name = r.name
            item.details = r.details
            item.rotation = r.rotation
            item.quad = r.quad
            item.settings = r.settings
        }
        let gone = Set(undo.newPages)
        items.removeAll { gone.contains($0.id) }
        for id in gone { ProjectStore.shared.delete(id) }
        cleanUpReceived()
    }

    /// Someone else's book: into Books Shared With You.
    private func importShared(_ imp: BookImport) {
        let m = imp.manifest
        let fromName: String = m.from.name.isEmpty ? "someone" : m.from.name
        if let local = book(m.book.id), local.isShared, local.exchanged == m.version {
            bookAlert = .done(title: "Already Here", message: "You already have this version of “" + imp.title
                              + "” from " + fromName + ".", undo: nil)
            return
        }
        var actions: [PageAction] = []
        for p in m.pages {
            if let r = received[p.id], r.receivedInfo?.fingerprint == p.fingerprint {
                actions.append(.reuse(p.id))
            } else {
                actions.append(.receive(p, p.id, render: p.kind == .original))
            }
        }
        runImport(imp, actions: actions) { [self] made in
            for item in made.received {
                bookPictures.forget(item.id)
                received[item.id] = item
                loadThumbnail(item)
            }
            var b = m.book
            b.from = m.from
            b.exchanged = m.version
            b.pages = m.book.pages.filter { id in received[id] != nil }
            let updating: Bool = book(b.id)?.isShared == true
            if let i = books.firstIndex(where: { $0.id == b.id && $0.isShared }) { books[i] = b } else { books.insert(b, at: 0) }
            cleanUpReceived()
            bookAlert = .done(title: updating ? "Book Updated" : "Book Added",
                              message: "“" + imp.title + "” from " + fromName
                                + (updating ? " was updated." : " is in Books Shared With You."), undo: nil)
        }
    }

    /// Takes the pages' files out of the book file in the background, then finishes on the main thread.
    private func runImport(_ imp: BookImport, actions: [PageAction], finish: @escaping ((pages: [PhotoItem], received: [PhotoItem])) -> Void) {
        bookBusy = "Bringing in the book…"
        let from = imp.manifest.from
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let e = JSONEncoder()
            e.dateEncodingStrategy = .iso8601
            e.outputFormatting = [.prettyPrinted, .sortedKeys]
            var pages: [(ProjectRecord)] = []
            var got: [(ProjectRecord, ReceivedStore.Info)] = []
            let work = fm.temporaryDirectory.appendingPathComponent("Incoming-" + UUID().uuidString, isDirectory: true)
            try? fm.createDirectory(at: work, withIntermediateDirectories: true)
            for a in actions {
                switch a {
                case .reuse:
                    continue
                case .createPage(let p, let id):
                    var r = p.record
                    r.id = id
                    let name = "original." + (URL(fileURLWithPath: p.fileName).pathExtension.isEmpty ? "jpg" : URL(fileURLWithPath: p.fileName).pathExtension)
                    r.originalFileName = name
                    let dir = ProjectStore.shared.folder(for: id)
                    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    guard BookFile.extract(p, from: imp.url, start: imp.start, to: dir.appendingPathComponent(name)),
                          let data = try? e.encode(r) else { continue }
                    try? data.write(to: dir.appendingPathComponent("project.json"), options: .atomic)
                    pages.append(r)
                case .updatePage(let p, let replacePhoto):
                    guard replacePhoto else { continue }
                    let dir = ProjectStore.shared.folder(for: p.id)
                    let name = p.record.originalFileName ?? "original.jpg"
                    // the pictures made from the old photo go with it
                    for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
                    where f.lastPathComponent.hasPrefix("book-") || ["thumbnail.jpg", "preview.jpg"].contains(f.lastPathComponent) {
                        try? fm.removeItem(at: f)
                    }
                    _ = BookFile.extract(p, from: imp.url, start: imp.start, to: dir.appendingPathComponent(name))
                case .receive(let p, let id, let render):
                    let raw = work.appendingPathComponent(p.id.uuidString + "-" + p.fileName)
                    guard BookFile.extract(p, from: imp.url, start: imp.start, to: raw) else {
                        ProblemLog.note("Couldn't take a picture out of a book file")
                        continue
                    }
                    var r = p.record
                    r.id = id
                    var picture: URL = raw
                    if render {
                        // original photos from someone else: make the finished pictures here, signed with their name
                        if r.details.artist.isEmpty { r.details.artist = from.name }
                        r.details.notes = ""
                        let signer = ArtistProfile(name: from.name, link: "", email: "")
                        guard let s = PageSession(url: raw, quad: r.quad, rotation: r.rotation),
                              let made = autoreleasepool(invoking: {
                                  Engine.export(s, settings: r.settings, source: raw, name: "picture",
                                                folder: work.appendingPathComponent(id.uuidString, isDirectory: true),
                                                instagram: false, png: false, details: r.details, title: r.name,
                                                signature: Signature.make(profile: signer, details: r.details))
                              })?.first else { continue }
                        picture = made
                        r.rotation = 0
                        r.quad = nil
                        r.settings = PhotoSettings()
                    }
                    r.originalFileName = "picture.jpg"
                    let info = ReceivedStore.Info(fingerprint: p.fingerprint, from: from)
                    if ReceivedStore.shared.save(r, info: info, picture: picture) { got.append((r, info)) }
                }
            }
            try? fm.removeItem(at: work)
            try? fm.removeItem(at: imp.url)
            DispatchQueue.main.async {
                self.bookBusy = nil
                let newPages: [PhotoItem] = pages.map { PhotoItem(record: $0) }
                let newReceived: [PhotoItem] = got.map { r, info in
                    PhotoItem(record: r, receivedFolder: ReceivedStore.shared.folder(for: r.id), receivedInfo: info)
                }
                finish((newPages, newReceived))
            }
        }
    }
}

/// The questions and results of opening a book file, and the "working on it" card. Attached to the home screen
/// and to the open book; only the one on top (`active`) shows them.
struct BookTransferAlerts: ViewModifier {
    @EnvironmentObject var model: AppModel
    let active: Bool

    func body(content: Content) -> some View {
        content
            .alert(alertTitle, isPresented: Binding(get: { active && model.bookAlert != nil }, set: { if !$0 { model.bookAlert = nil } }),
                   presenting: model.bookAlert) { alert in
                switch alert {
                case .isThisYou(let imp):
                    Button("Yes, It's Mine") { model.answerIsThisYou(imp, yes: true) }
                    Button("No, Someone Else") { model.answerIsThisYou(imp, yes: false) }
                case .conflict(let imp):
                    Button("Replace with This Version") { model.resolveConflict(imp, replace: true) }
                    Button("Keep Both") { model.resolveConflict(imp, replace: false) }
                    Button("Cancel", role: .cancel) { try? FileManager.default.removeItem(at: imp.url) }
                case .done(_, _, let undo):
                    Button("OK", role: .cancel) {}
                    if let undo { Button("Undo") { model.undoImport(undo) } }
                }
            } message: { alert in
                Text(messageText(alert))
            }
            .overlay {
                if active, let busy = model.bookBusy {
                    ProgressView(busy)
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
    }

    private func messageText(_ alert: BookAlert) -> String {
        switch alert {
        case .isThisYou(let imp):
            let name: String = imp.manifest.from.name
            let who: String = name.isEmpty ? "another Clean Page" : name + "'s Clean Page"
            let device: String = imp.manifest.device ?? "device"
            var t: String = "“" + imp.title + "” came from " + who
            t += ", with the original photos. Is it you, on another " + device + "? "
            t += "Your own books stay editable; someone else's go to Books Shared With You."
            return t
        case .conflict(let imp):
            let here: String = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
            let device: String = imp.manifest.device ?? "device"
            let there: String = device == here ? "other " + device : device
            var t: String = "“" + imp.title + "” was changed on this " + here
            t += " and on the " + there + " since it was last sent."
            return t
        case .done(_, let message, _):
            return message
        }
    }

    private var alertTitle: String {
        switch model.bookAlert {
        case .isThisYou: return "Is This Your Book?"
        case .conflict: return "Changed on Both Devices"
        case .done(let title, _, _): return title
        case nil: return ""
        }
    }
}

// MARK: the build check's test of book files (screenshots only)

extension AppModel {
    /// `-CPBooks shared|sharedbook|again|conflict|askyou`: sends a sample book and opens the file again, as if it had
    /// arrived, so the build check can photograph each case. Returns false for the other screens.
    func bookFileTest(_ screen: String, a: BookRecord, b: BookRecord) -> Bool {
        let d = UserDefaults.standard
        func asSomeoneElse(_ make: () -> Void) {
            // made-up sender (never the owner's details: the build logs are public)
            let realID = Library.id, realProfile = ArtistProfile.current
            d.set(UUID().uuidString, forKey: "libraryID")
            ArtistProfile.current = ArtistProfile(name: "Sam Rivera", link: "instagram.com/samdraws", email: "")
            make()                                   // the sender is read straight away
            d.set(realID.uuidString, forKey: "libraryID")
            ArtistProfile.current = realProfile
        }
        switch screen {
        case "shared", "sharedbook":
            asSomeoneElse {
                makeBookFile(b.id, forOthers: true) { url, _ in
                    guard let url else { return }
                    self.books.removeAll { $0.id == b.id }          // this device never had Sam's book
                    self.openBookFile(url)
                    if screen == "sharedbook" {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.bookAlert = nil; self.openBook = b.id }
                    }
                }
            }
        case "again":
            makeBookFile(a.id, forOthers: false) { url, _ in if let url { self.openBookFile(url) } }
        case "conflict":
            makeBookFile(a.id, forOthers: false) { url, _ in
                guard let url else { return }
                self.updateBook(a.id) { $0.title = "Spring Studies, Revised"; $0.exchanged = "older" }
                self.openBookFile(url)
            }
        case "askyou":
            asSomeoneElse {
                makeBookFile(a.id, forOthers: false) { url, _ in
                    guard let url else { return }
                    self.books.removeAll { $0.id == a.id }
                    self.openBookFile(url)
                }
            }
        default:
            return false
        }
        return true
    }
}
