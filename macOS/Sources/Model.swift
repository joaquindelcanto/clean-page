import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ImageIO
import LocalAuthentication

/// One photo in the list. It is a saved project: every change is written to disk (see ProjectStore), so it
/// reopens exactly as it was left, even after quitting the app.
final class PhotoItem: ObservableObject, Identifiable {
    enum Status: Equatable { case new, exported, failed }

    let id: UUID
    let created: Date
    let url: URL                       // Clean Page's own copy of the photo, inside the project folder
    let originalFileName: String
    let sourcePath: String?            // where it was imported from (only to notice the same photo added twice)
    @Published var thumbnail: CGImage?
    @Published var settings = PhotoSettings() { didSet { changed() } }
    @Published var status: Status = .new
    @Published var name: String { didSet { changed() } }          // used for the saved files
    @Published var details = PageDetails() { didSet { changed() } }   // date or year made, media, description, notes
    @Published var rotation = 0 { didSet { changed() } }          // quarter turns clockwise
    var quad: [CGPoint]? { didSet { changed() } }                 // nil = find the page automatically
    @Published var hidden = false { didSet { changed() } }        // in the Hidden collection (Dec 29)
    var missing = false                // Clean Page's copy of the photo could not be found
    var onChange: (() -> Void)?
    // A finished picture that came in someone's book (Shared/BookLibrary.swift): kept in its own folder, shown as it
    // is, never in the page list.
    let receivedInfo: ReceivedStore.Info?

    /// A newly imported photo, already copied into the project folder as `originalFileName`.
    init(id: UUID, imported source: URL, originalFileName: String, created: Date = Date()) {
        self.receivedInfo = nil
        self.id = id
        self.created = created
        self.originalFileName = originalFileName
        self.url = ProjectStore.shared.folder(for: id).appendingPathComponent(originalFileName)
        self.sourcePath = source.path
        self.name = Engine.baseName(for: source)
    }

    /// Reopens a saved project.
    init(record r: ProjectRecord, originalFileName: String) {
        self.receivedInfo = nil
        self.id = r.id
        self.created = r.created
        self.originalFileName = originalFileName
        self.url = ProjectStore.shared.folder(for: r.id).appendingPathComponent(originalFileName)
        self.sourcePath = r.sourcePath
        self.name = r.name
        self.details = r.details
        self.rotation = r.rotation
        self.quad = r.quad
        self.settings = r.settings
        self.hidden = r.hidden
        self.missing = !FileManager.default.fileExists(atPath: url.path)
    }

    /// A finished picture from someone's book.
    init(received r: ProjectRecord, info: ReceivedStore.Info) {
        self.receivedInfo = info
        self.id = r.id
        self.created = r.created
        self.originalFileName = r.originalFileName ?? "picture.jpg"
        self.url = ReceivedStore.shared.folder(for: r.id).appendingPathComponent(r.originalFileName ?? "picture.jpg")
        self.sourcePath = nil
        self.name = r.name
        self.details = r.details
        self.rotation = r.rotation
        self.quad = r.quad
        self.settings = r.settings
        self.missing = !FileManager.default.fileExists(atPath: url.path)
    }

    var isReceived: Bool { receivedInfo != nil }

    var record: ProjectRecord {
        var r = ProjectRecord(id: id, created: created, name: name, rotation: rotation, quad: quad, settings: settings,
                              sourcePath: sourcePath, originalFileName: originalFileName)
        r.details = details
        r.hidden = hidden
        return r
    }

    private func changed() { onChange?() }
}

/// What the user asked to remove, waiting for them to confirm.
enum RemovalRequest: Identifiable {
    case one(UUID)
    case all
    var id: String {
        switch self {
        case .one(let u): return u.uuidString
        case .all: return "all"
        }
    }
}

enum ViewMode: String, CaseIterable, Identifiable {
    case cleaned = "Cleaned"
    case instagram = "Instagram 3:4"
    case print = "Print"
    case transparent = "Transparent"
    case original = "Original"
    var id: String { rawValue }
}

/// A tiny thread-safe counter used to skip work that has been superseded.
final class Ticket {
    private let lock = NSLock()
    private var current = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; current += 1; return current }
    func isCurrent(_ t: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return t == current }
}

final class AppModel: ObservableObject {
    @Published var items: [PhotoItem] = []              // hidden ones too
    // Hidden pages (Dec 29, owner's idea report): left out of Pages; the Hidden section opens with Touch ID or the
    // Mac's password, and locks again when Clean Page is hidden, the screen locks or the Mac sleeps.
    @Published var hiddenUnlocked = false
    @Published var hideReminder = false
    @Published var selection: UUID? { didSet { if selection != oldValue { loadSession(); if selection != nil { openBook = nil } } } }
    // Books (Dec 21; shared rules in Shared/BookLibrary.swift)
    @Published var books: [BookRecord] = [] { didSet { if books != oldValue { BookStore.shared.save(books) } } }
    @Published var openBook: UUID? { didSet { if openBook != nil && openBook != oldValue { selection = nil } } }
    @Published var received: [UUID: PhotoItem] = [:]   // finished pictures from other people's books, by page ID
    @Published var bookAlert: BookAlert?
    @Published var bookBusy: String?
    @Published var readyBookFile: ReadyBookFile?       // a book file made to send: Share… or Save to a Folder…
    @Published var removingBook: UUID?                 // asking before deleting (or removing a shared) book
    @Published var bookToSetUp: UUID?                  // a new book: Cover & Pages opens first
    var demoLeaf = 0                                   // the build check's screenshots: open a book at this leaf
    var demoSheet = ""                                 // … with Arrange or Cover & Pages open
    let bookPictures = BookPictures()
    @Published var viewMode: ViewMode = .cleaned { didSet { if viewMode != oldValue { zoomToFit(); refreshPreview() } } }
    @Published var preview: CGImage?
    @Published var previewMode: ViewMode = .cleaned     // which view the current preview image was made for
    @Published var originalImage: CGImage?
    @Published var photoSize: CGSize = .zero
    @Published var autoMargins: [Bool] = [true, true, true, true]   // left, right, top, bottom: what the app chose by itself
    @Published var isLoading = false
    @Published var message = ""
    @Published var exporting = false
    @Published var editingCorners = false
    @Published var editQuad: [CGPoint] = []
    @Published var lastExportFolder: URL?
    @Published var storageUsed: Int64 = 0      // room Clean Page's copies of the photos take
    @Published var importing = 0               // photos still being copied in
    @Published var showGuide = false        // Help > How to Use Clean Page
    @Published var showShare = false        // the Share / Export sheet for the selected page

    // MARK: zoom state
    // zoom 1 = the whole image fits the view. zoomCenter is the point of the image (0...1 across and down)
    // shown in the middle of the view.
    @Published private(set) var zoom: CGFloat = 1
    @Published private(set) var zoomCenter = CGPoint(x: 0.5, y: 0.5)
    @Published private(set) var zoomedIn = false        // past this point the preview is shown at full resolution
    @Published var detailOriginal: CGImage?             // the photo at full resolution, for zooming into it
    static let maxZoom: CGFloat = 8
    static let zoomInset: CGFloat = 24
    var zoomViewport = CGSize(width: 800, height: 600)  // set by ZoomView as it lays out
    var zoomContent = CGSize(width: 3, height: 4)       // proportions of what is shown
    var pointerOverPreview = false
    private var scrollMonitor: Any?

    init() {
        let lock: (Notification) -> Void = { [weak self] _ in self?.lockHidden() }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main, using: lock)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didHideNotification, object: nil, queue: .main, using: lock)
        loadSavedProjects()
        books = BookStore.shared.load()
        loadReceived()
        // two-finger scroll (or the mouse wheel) moves around a zoomed-in image; with Command it zooms
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self = self, self.pointerOverPreview else { return event }
            return self.handleScroll(event) ? nil : event
        }
    }

    // Whether a print-size version is saved. The size itself is set per photo (PhotoSettings).
    @Published var printEnabled = UserDefaults.standard.bool(forKey: "printEnabled") {
        didSet { UserDefaults.standard.set(printEnabled, forKey: "printEnabled") }
    }
    @Published var printPDF = UserDefaults.standard.bool(forKey: "printPDF") {
        didSet { UserDefaults.standard.set(printPDF, forKey: "printPDF") }
    }

    private let work = DispatchQueue(label: "cleanpage.work", qos: .userInitiated)
    private let thumbs = DispatchQueue(label: "cleanpage.thumbs", qos: .utility)
    private var session: PageSession?
    private var sessionItem: UUID?
    private let loadTicket = Ticket()
    private let renderTicket = Ticket()

    var selectedItem: PhotoItem? { items.first { $0.id == selection } }

    /// The pages in the Pages list (not hidden).
    var visibleItems: [PhotoItem] { items.filter { !$0.hidden } }

    // MARK: hidden pages

    static let hideReminderText = "Hidden pages are kept in Hidden, at the bottom of the list, which opens with Touch ID or your Mac's password. Your own photo file is not hidden: move or delete it in Finder or Photos too."

    /// Touch ID or the Mac's password; on the main queue, true if it was the owner.
    func authenticate(_ reason: String, then done: @escaping (Bool) -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { done(true); return }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async { done(ok) }
        }
    }

    func openHidden() {
        authenticate("see your hidden pages") { ok in if ok { self.hiddenUnlocked = true } }
    }

    func lockHidden() {
        guard hiddenUnlocked else { return }
        hiddenUnlocked = false
        if selectedItem?.hidden == true { selection = visibleItems.first?.id }
    }

    /// Hides or shows a page. Hiding the selected page while Hidden is locked moves on to the next one.
    func setHidden(_ id: UUID, _ hide: Bool) {
        guard let item = items.first(where: { $0.id == id }), item.hidden != hide else { return }
        if hide && !hiddenUnlocked && selection == id {
            let list = visibleItems
            if let i = list.firstIndex(where: { $0.id == id }) {
                selection = (list[(i + 1)...].first ?? list[..<i].last)?.id
            }
        }
        item.hidden = hide
        if hide { hideReminder = true }
    }

    // MARK: print size

    /// Size and resolution of the selected photo's print version, or nil if there is nothing to show.
    var selectedPrintInfo: PrintInfo? {
        guard let s = session, let item = selectedItem, sessionItem == item.id, !isLoading else { return nil }
        return Engine.printInfo(s, settings: item.settings, spec: item.settings.printSpec)
    }

    /// For example "This photo: 8 x 10 in at 342 dpi, great for printing."
    var printSummary: String {
        guard let item = selectedItem else { return "" }
        guard item.settings.printSpec.isValid else { return "Enter a width and height between 0.5 and 100 inches." }
        guard let info = selectedPrintInfo else { return "Working out the resolution…" }
        let size = PrintSpec.label(info.width, info.height, times: "×")
        let dpi = String(Int(info.nativeDPI.rounded()))
        var text = "This photo: \(size) at \(dpi) dpi, \(info.quality)."
        if info.nativeDPI > PrintSpec.maxDPI { text += " Saved at \(Int(PrintSpec.maxDPI)) dpi." }
        return text
    }

    /// Short version for the preview bar, for example "8 × 10 in · 342 dpi".
    var printShortLabel: String {
        guard let info = selectedPrintInfo else { return "" }
        let size = PrintSpec.label(info.width, info.height, times: "×")
        return "\(size) · \(Int(info.nativeDPI.rounded())) dpi"
    }

    // MARK: adding and removing photos

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image]
        panel.message = "Choose photos of your artwork"
        if panel.runModal() == .OK { add(urls: panel.urls) }
    }

    // MARK: saved projects

    @Published var removalRequest: RemovalRequest?
    private var pendingSaves: [UUID: DispatchWorkItem] = [:]

    private func loadSavedProjects() {
        let store = ProjectStore.shared
        for r in store.loadAll() {
            // projects from before Clean Page kept its own copies only pointed at the photo: dropped (user, Dec 17)
            guard let file = r.originalFileName else { store.delete(r.id); continue }
            let item = PhotoItem(record: r, originalFileName: file)
            watch(item)
            items.append(item)
            loadThumbnail(item)
        }
        updateStorageUsed()
        DispatchQueue.main.async { if self.selection == nil { self.selection = self.visibleItems.first?.id } }
    }

    /// Works out how much room the photo copies take, in the background.
    func updateStorageUsed() {
        thumbs.async {
            let bytes = ProjectStore.shared.usedBytes()
            DispatchQueue.main.async { self.storageUsed = bytes }
        }
    }

    /// Save a photo's project shortly after it changes (several quick changes are saved once).
    func watch(_ item: PhotoItem) {
        item.onChange = { [weak self, weak item] in
            guard let self = self, let item = item else { return }
            self.pendingSaves[item.id]?.cancel()
            let job = DispatchWorkItem { [weak item] in
                guard let item = item else { return }
                ProjectStore.shared.save(item.record)
            }
            self.pendingSaves[item.id] = job
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: job)
        }
    }

    func loadThumbnail(_ item: PhotoItem) {
        guard !item.missing else { return }
        let url = item.url
        thumbs.async {
            let t = Engine.thumbnail(url)
            DispatchQueue.main.async { item.thumbnail = t }
        }
    }

    func add(urls: [URL]) {
        // book files go to Books, not the page list
        let bookFiles = urls.filter { $0.pathExtension.lowercased() == BookFile.fileExtension }
        if let first = bookFiles.first { openBookFile(first) }
        let urls = urls.filter { $0.pathExtension.lowercased() != BookFile.fileExtension }
        guard !urls.isEmpty else { return }
        var files: [URL] = []
        for u in urls {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
                let inside = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                files.append(contentsOf: inside)
            } else {
                files.append(u)
            }
        }
        let existing = Set(items.compactMap { $0.sourcePath.map { URL(fileURLWithPath: $0).standardizedFileURL } })
        var seen = Set<URL>()
        let fresh = files
            .map { $0.standardizedFileURL }
            .filter { url in
                guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else { return false }
                return !existing.contains(url) && seen.insert(url).inserted
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !fresh.isEmpty else { return }
        // Clean Page keeps its own copy of each photo, so the user's file can be moved or deleted later.
        // Copying happens in the background, one photo at a time, and each appears in the list as it's done.
        let now = Date()
        importing += fresh.count
        for (i, source) in fresh.enumerated() {
            let id = UUID()
            let created = now.addingTimeInterval(Double(i) * 0.001)
            thumbs.async {
                let file = ProjectStore.shared.copyOriginal(from: source, for: id)
                let taken = Self.photoDate(source)
                DispatchQueue.main.async {
                    self.importing -= 1
                    guard let file else {
                        ProblemLog.note("Couldn't copy an imported photo into Clean Page")
                        self.message = "“" + source.lastPathComponent + "” couldn't be copied into Clean Page."
                        return
                    }
                    let item = PhotoItem(id: id, imported: source, originalFileName: file, created: created)
                    // the defaults the naming sheet shows, kept if it's skipped: when the photo was taken, and the
                    // media of the last piece that has one
                    item.details.dateMade = Self.dateText(taken)
                    item.details.media = self.lastMedia
                    self.items.append(item)
                    self.watch(item)
                    ProjectStore.shared.save(item.record)
                    self.loadThumbnail(item)
                    if self.selection == nil { self.selection = item.id }
                    if self.importing == 0 { self.updateStorageUsed() }
                    self.namingQueue.append(item.id)
                    self.namingTotal += 1
                }
            }
        }
    }

    // Removing asks first (the Delete key, the x on a row, the context menu and Remove All all go through these).
    func requestRemove(_ id: UUID) { removalRequest = .one(id) }
    func requestRemoveSelected() { if let id = selection { requestRemove(id) } }
    func requestRemoveAll() { if !visibleItems.isEmpty { removalRequest = .all } }   // hidden pages stay

    func confirmRemoval(_ request: RemovalRequest?) {
        removalRequest = nil
        guard let request = request else { return }
        switch request {
        case .one(let id): remove(id)
        case .all: removeAll()
        }
    }

    /// The title and explanation shown before removing.
    var removalTitle: String {
        switch removalRequest {
        case .one(let id):
            let name = items.first { $0.id == id }?.name ?? "this photo"
            return "Remove “" + name + "”?"
        case .all:
            let n = visibleItems.count
            return n == 1 ? "Remove 1 photo?" : "Remove all " + String(n) + " photos?"
        case nil:
            return ""
        }
    }

    var removalMessage: String {
        if case .all = removalRequest {
            return "Clean Page's copies of the photos, with their corners and settings, will be deleted. Your own photo files and anything you've already saved are not affected."
        }
        var text = "Clean Page's copy of the photo, with its corners and settings, will be deleted. Your own photo file and anything you've already saved are not affected."
        if case .one(let id) = removalRequest {
            let holding = books.filter { !$0.isShared && $0.pages.contains(id) }.map { "“" + ($0.title.isEmpty ? "Untitled" : $0.title) + "”" }
            if !holding.isEmpty { text += " It will also be taken out of " + holding.joined(separator: ", ") + "." }
        }
        return text
    }

    /// Take a photo off the list and delete its project, with Clean Page's copy. The user's own file is not touched.
    private func remove(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        pendingSaves[id]?.cancel()
        pendingSaves[id] = nil
        items[index].onChange = nil
        items.remove(at: index)
        ProjectStore.shared.delete(id)
        books = books.map { b in var b = b; b.pages.removeAll { $0 == id }; if b.coverPage == id { b.coverPage = nil }; return b }
        if selection == id {
            let list = items.filter { !$0.hidden || hiddenUnlocked }
            selection = list.isEmpty ? nil : list[min(index, list.count - 1)].id
        }
        updateStorageUsed()
    }

    private func removeAll() {
        let going = visibleItems
        for item in going {
            pendingSaves[item.id]?.cancel()
            pendingSaves[item.id] = nil
            item.onChange = nil
            ProjectStore.shared.delete(item.id)
        }
        let gone = Set(going.map(\.id))
        items.removeAll { gone.contains($0.id) }
        books = books.map { b in var b = b; b.pages.removeAll { gone.contains($0) }; return b }
        selection = nil
        updateStorageUsed()
    }

    // MARK: the selected photo

    private func loadSession() {
        editingCorners = false
        zoomToFit()
        detailOriginal = nil
        guard let item = selectedItem else {
            _ = loadTicket.next()
            session = nil; sessionItem = nil; preview = nil; originalImage = nil; isLoading = false
            return
        }
        let ticket = loadTicket.next()
        isLoading = true
        let url = item.url, quad = item.quad, id = item.id, rotation = item.rotation
        work.async { [weak self] in
            guard let self = self, self.loadTicket.isCurrent(ticket) else { return }
            let s = PageSession(url: url, quad: quad, rotation: rotation)
            DispatchQueue.main.async {
                guard self.loadTicket.isCurrent(ticket) else { return }
                self.isLoading = false
                self.session = s
                self.sessionItem = id
                if s == nil { ProblemLog.note("Couldn't open a page's photo") }
                if let s = s {
                    self.originalImage = s.original
                    self.photoSize = s.photoSize
                    let a = s.analysis
                    self.autoMargins = [a.bleedL == 0, a.bleedR == 0, a.bleedT == 0, a.bleedB == 0]
                    if !self.exporting { self.message = "" }
                    self.refreshPreview()
                } else {
                    self.originalImage = nil
                    self.preview = nil
                    self.message = FileManager.default.fileExists(atPath: url.path)
                        ? "This photo couldn't be opened."
                        : "The original photo can't be found. It may have been moved or deleted. You can remove it from the list."
                }
            }
        }
    }

    func refreshPreview() {
        guard let s = session, let item = selectedItem, sessionItem == item.id else { return }
        let ticket = renderTicket.next()
        if viewMode == .original {
            if zoomedIn { loadDetailOriginal() } else { preview = s.original; previewMode = .original }
            return
        }
        let full = zoomedIn && viewMode != .instagram       // zoomed in: show every detail
        let settings = item.settings
        let mode = viewMode
        var kind: OutputKind = .main
        if mode == .instagram { kind = .instagram }
        if mode == .print && settings.printSpec.isValid { kind = .print(settings.printSpec) }
        work.async { [weak self] in
            guard let self = self, self.renderTicket.isCurrent(ticket) else { return }
            var image: CGImage?
            if let buffer = Engine.render(s, settings: settings, full: full, output: kind) {
                if mode == .transparent {
                    // same step the saved transparent PNG goes through
                    Engine.makeTransparent(buffer, session: s, settings: settings)
                    image = buffer.cgImage(alpha: true)
                } else {
                    image = buffer.cgImage()
                }
            }
            let result = image
            DispatchQueue.main.async {
                if self.renderTicket.isCurrent(ticket) {
                    self.preview = result
                    self.previewMode = mode
                }
            }
        }
    }

    func applyToAll(_ settings: PhotoSettings) {
        // which sides get a margin depends on each photo, so those choices are not copied
        var shared = settings
        shared.marginL = nil; shared.marginR = nil; shared.marginT = nil; shared.marginB = nil
        for item in items where item.id != selection {
            var s = shared
            s.marginL = item.settings.marginL; s.marginR = item.settings.marginR
            s.marginT = item.settings.marginT; s.marginB = item.settings.marginB
            item.settings = s
        }
    }

    /// Media already used on photos, most used first, for suggestions while typing.
    var usedMedia: [String] {
        var counts: [String: (name: String, n: Int)] = [:]
        for item in items {
            let m = item.details.media.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !m.isEmpty else { continue }
            counts[m.lowercased(), default: (m, 0)].n += 1
        }
        return counts.values.sorted { $0.n > $1.n || ($0.n == $1.n && $0.name < $1.name) }.map(\.name)
    }

    // MARK: rotation

    /// Turn the selected photo a quarter turn counter-clockwise (left), like Photos.
    func rotateSelected() {
        guard let item = selectedItem, !editingCorners else { return }
        if let q = item.quad, q.count == 4, sessionItem == item.id, !isLoading, photoSize.height > 0 {
            // carry hand-placed corners along with the photo: (x, y) -> (y, width - x)
            let w = photoSize.width
            let turned = q.map { CGPoint(x: $0.y, y: w - $0.x) }
            item.quad = [turned[1], turned[2], turned[3], turned[0]]
        } else {
            item.quad = nil
        }
        item.rotation = (item.rotation + 3) % 4   // a quarter turn counter-clockwise, like Photos
        loadSession()
    }

    // MARK: page corners

    func beginEditingCorners() {
        guard let s = session else { return }
        zoomToFit()
        editQuad = s.quad
        editingCorners = true
    }

    func commitCorners() {
        guard let item = selectedItem, editQuad.count == 4 else { editingCorners = false; return }
        item.quad = editQuad
        loadSession()
    }

    func cancelCorners() {
        zoomToFit()
        editingCorners = false
    }

    // MARK: zoom

    /// Where the image sits in a view of size `container`, for a given zoom and centre point.
    static func displayRect(container s: CGSize, aspect a: CGSize, zoom z: CGFloat, center c: CGPoint) -> CGRect {
        guard a.width > 0, a.height > 0, s.width > 0, s.height > 0 else { return .zero }
        let fit = min(max(1, s.width - 2 * zoomInset) / a.width, max(1, s.height - 2 * zoomInset) / a.height)
        let w = a.width * fit * z, h = a.height * fit * z
        var x = s.width / 2 - c.x * w, y = s.height / 2 - c.y * h
        if w <= s.width { x = (s.width - w) / 2 } else { x = min(0, max(s.width - w, x)) }
        if h <= s.height { y = (s.height - h) / 2 } else { y = min(0, max(s.height - h, y)) }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    func displayRect(container: CGSize, aspect: CGSize) -> CGRect {
        Self.displayRect(container: container, aspect: aspect, zoom: zoom, center: zoomCenter)
    }

    /// Keeps the centre where the image still covers the view, so panning never runs off the edge.
    private func clampedCenter(_ c: CGPoint, zoom z: CGFloat) -> CGPoint {
        let r = Self.displayRect(container: zoomViewport, aspect: zoomContent, zoom: z, center: CGPoint(x: 0.5, y: 0.5))
        func clamp(_ v: CGFloat, _ d: CGFloat, _ s: CGFloat) -> CGFloat {
            d <= s || d <= 0 ? 0.5 : min(max(v, s / 2 / d), 1 - s / 2 / d)
        }
        return CGPoint(x: clamp(c.x, r.width, zoomViewport.width), y: clamp(c.y, r.height, zoomViewport.height))
    }

    /// Change the zoom. With `keeping`, that point of the view stays over the same spot of the image.
    func setZoom(_ z: CGFloat, keeping point: CGPoint? = nil) {
        let nz = min(max(z, 1), Self.maxZoom)
        var c = zoomCenter
        if let p = point {
            let old = displayRect(container: zoomViewport, aspect: zoomContent)
            let new = Self.displayRect(container: zoomViewport, aspect: zoomContent, zoom: nz, center: CGPoint(x: 0.5, y: 0.5))
            if old.width > 0, old.height > 0, new.width > 0, new.height > 0 {
                let u = CGPoint(x: (p.x - old.minX) / old.width, y: (p.y - old.minY) / old.height)
                c = CGPoint(x: u.x + (zoomViewport.width / 2 - p.x) / new.width, y: u.y + (zoomViewport.height / 2 - p.y) / new.height)
            }
        }
        zoom = nz
        zoomCenter = clampedCenter(c, zoom: nz)
        updateZoomedIn()
    }

    func setZoomCenter(_ c: CGPoint) { zoomCenter = clampedCenter(c, zoom: zoom) }
    func zoomIn() { setZoom(zoom * 1.5) }
    func zoomOut() { setZoom(zoom / 1.5) }
    func zoomToFit() { zoomCenter = CGPoint(x: 0.5, y: 0.5); setZoom(1) }

    /// Double-click: zoom in on that spot, or back out to the whole image.
    func toggleZoom(at point: CGPoint) {
        if zoom < 1.9 { setZoom(3, keeping: point) } else { zoomToFit() }
    }

    var zoomLabel: String { zoom <= 1.001 ? "Fit" : String(format: "%.1f×", Double(zoom)) }

    private func handleScroll(_ e: NSEvent) -> Bool {
        var dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
        if !e.hasPreciseScrollingDeltas { dx *= 12; dy *= 12 }
        if e.modifierFlags.contains(.command) {
            setZoom(zoom * exp(dy * 0.01))
            return true
        }
        guard zoom > 1.001 else { return false }
        let r = displayRect(container: zoomViewport, aspect: zoomContent)
        guard r.width > 0, r.height > 0 else { return false }
        setZoomCenter(CGPoint(x: zoomCenter.x - dx / r.width, y: zoomCenter.y - dy / r.height))
        return true
    }

    private func updateZoomedIn() {
        let z = zoom > 1.25
        guard z != zoomedIn else { return }
        zoomedIn = z
        if z && editingCorners { loadDetailOriginal() }
        if !editingCorners { refreshPreview() }
    }

    /// Fetch the full-resolution photo (once per photo) for the Original view and the corner editor.
    private func loadDetailOriginal() {
        guard let s = session, let id = sessionItem else { return }
        if let d = detailOriginal { showDetailOriginal(d); return }
        work.async { [weak self] in
            let image = s.originalFull()
            DispatchQueue.main.async {
                guard let self = self, self.sessionItem == id, self.session === s, let image = image else { return }
                self.detailOriginal = image
                self.showDetailOriginal(image)
            }
        }
    }

    private func showDetailOriginal(_ image: CGImage) {
        if viewMode == .original && zoomedIn {
            preview = image
            previewMode = .original
        }
    }

    func findPageAutomatically() {
        guard let item = selectedItem else { return }
        item.quad = nil
        loadSession()
    }

    func useWholePhoto() {
        guard let item = selectedItem, photoSize.width > 0 else { return }
        item.quad = Engine.wholeFrame(photoSize)
        loadSession()
    }

    // MARK: naming new photos

    // Right after a photo is imported, a sheet asks for its name, when it was made and so on, one photo at a time.
    @Published private(set) var namingQueue: [UUID] = []
    private var namingTotal = 0

    /// The photo waiting to be named, if any.
    var naming: PhotoItem? {
        for id in namingQueue { if let item = items.first(where: { $0.id == id }) { return item } }
        return nil
    }

    private var namingLeft: Int { namingQueue.filter { id in items.contains { $0.id == id } }.count }

    /// "Photo 2 of 5" while several are waiting; empty for one.
    var namingProgress: String {
        let left = namingLeft
        return namingTotal > 1 && left > 0 ? "Photo \(namingTotal - left + 1) of \(namingTotal)" : ""
    }

    var namingSeveral: Bool { namingLeft > 1 }

    /// Saves what was typed for a new photo and moves on to the next.
    func finishNaming(_ item: PhotoItem, name: String, details: PageDetails) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { item.name = n }
        item.details = details
        nextNaming(item.id)
    }

    /// Keeps the photo's default name and details and moves on to the next.
    func skipNaming(_ id: UUID) { nextNaming(id) }

    /// Keeps the defaults for every photo still waiting.
    func skipAllNaming() { namingQueue.removeAll(); namingTotal = 0 }

    private func nextNaming(_ id: UUID) {
        namingQueue.removeAll { $0 == id }
        if naming == nil { namingQueue.removeAll(); namingTotal = 0 }
    }

    /// The media of the most recently added piece that has one, as the default for a new photo.
    var lastMedia: String {
        items.filter { !$0.details.media.trimmingCharacters(in: .whitespaces).isEmpty }
            .max { $0.created < $1.created }?.details.media.trimmingCharacters(in: .whitespaces) ?? ""
    }

    /// When the photo was taken (from the camera's information in the file), or else when the file was last changed.
    static func photoDate(_ url: URL) -> Date {
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
           let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            if let d = f.date(from: text) { return d }
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attrs?[.modificationDate] as? Date ?? Date()
    }

    /// A date the way the date-made field shows it, for example "Dec 14, 2026".
    static func dateText(_ d: Date) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMdyyyy")
        return f.string(from: d)
    }

    // MARK: share / export

    /// Every kind of picture the Share / Export sheet offers for the selected page, made when it opens so each one's
    /// size can be shown and sharing is instant. Nil while they're being made.
    @Published var shareFiles: ShareFiles?
    @Published var signShare = true          // sign this share or export with the artist profile; on again each time
    @Published var showArtistProfile = false
    @Published var feedbackFor: FeedbackTarget?    // the Send Feedback form, about a page or not
    private var shareTicket = 0

    func prepareShareFiles() {
        shareFiles = nil
        guard let item = selectedItem else { return }
        shareTicket += 1
        let ticket = shareTicket
        let current = !isLoading && sessionItem == item.id ? session : nil
        let url = item.url, quad = item.quad, rotation = item.rotation, settings = item.settings, name = item.name, details = item.details
        let signature: Signature? = signShare ? Signature.make(details: details) : nil
        let print: PrintSpec? = settings.printSpec.isValid ? settings.printSpec : nil
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Share", isDirectory: true)
        work.async { [weak self] in
            try? FileManager.default.removeItem(at: dir)
            let folder = dir.appendingPathComponent(UUID().uuidString, isDirectory: true)
            var made = ShareFiles()
            autoreleasepool {
                if let s = current ?? PageSession(url: url, quad: quad, rotation: rotation),
                   let written = Engine.export(s, settings: settings, source: url, name: name, folder: folder,
                                               instagram: true, png: true, print: print, printPDF: print != nil,
                                               original: .prefixed, details: details, title: name, signature: signature) {
                    for (i, file) in written.enumerated() {
                        let f = ShareFile(file), last = file.lastPathComponent
                        if i == 0 { made.main = f }
                        else if last.hasPrefix("[ORIGINAL] ") { made.original = f }
                        else if file.pathExtension.lowercased() == "pdf" { made.pdf = f }
                        else if last.hasSuffix(" transparent.png") { made.png = f }
                        else if last.hasSuffix(" 3x4 IG.jpg") { made.instagram = f }
                        else { made.print = f }
                    }
                }
            }
            if made.main == nil { ProblemLog.note("Couldn't make the pictures to share") }
            DispatchQueue.main.async {
                guard let self, self.shareTicket == ticket else { return }
                self.shareFiles = made
            }
        }
    }

    // MARK: export

    /// Where pictures are saved unless the user chose another folder: Pictures › Clean Page.
    static var defaultSaveFolder: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        return pictures.appendingPathComponent(ProjectStore.dataFolderName, isDirectory: true)   // "Clean Page Dev" for dev builds
    }

    /// Saves the chosen pictures into `folder`. `original` also saves a copy of the photo as it was taken, named
    /// "[ORIGINAL] name" when `originalPrefix` is on, otherwise "name original".
    func export(all: Bool, instagram: Bool, png: Bool, folder: URL, original: Bool, originalPrefix: Bool) {
        let targets: [PhotoItem] = all ? visibleItems : (selectedItem.map { [$0] } ?? [])   // hidden pages only one by one
        guard !targets.isEmpty, !exporting else { return }
        let sign = signShare
        exporting = true
        message = "Exporting…"
        let wantPrint = printEnabled
        let wantPDF = printPDF
        let current = isLoading ? nil : session, currentID = sessionItem
        struct Job { let item: PhotoItem; let url: URL; let quad: [CGPoint]?; let settings: PhotoSettings; let rotation: Int; let name: String
                     let details: PageDetails }
        let jobs = targets.map { Job(item: $0, url: $0.url, quad: $0.quad, settings: $0.settings, rotation: $0.rotation, name: $0.name,
                                     details: $0.details) }
        work.async { [weak self] in
            var done = 0, failed = 0
            var lastFolder: URL?
            var usedNames = Set<String>()
            for job in jobs {
                // two photos given the same name must not overwrite each other
                let dirKey = folder.path
                let wanted = Engine.safeName(job.name, fallback: job.url)
                var name = wanted
                var suffix = 2
                while !usedNames.insert(dirKey + "/" + name.lowercased()).inserted {
                    name = wanted + " " + String(suffix)
                    suffix += 1
                }
                let saveName = name
                autoreleasepool {
                    let s = (job.item.id == currentID ? current : nil) ?? PageSession(url: job.url, quad: job.quad, rotation: job.rotation)
                    var ok = false
                    if let s = s, let files = Engine.export(s, settings: job.settings, source: job.url, name: saveName, folder: folder, instagram: instagram, png: png,
                                                           print: wantPrint && job.settings.printSpec.isValid ? job.settings.printSpec : nil,
                                                           printPDF: wantPDF, original: original ? (originalPrefix ? .prefixed : .suffixed) : nil,
                                                           details: job.details, title: job.name,
                                                           signature: sign ? Signature.make(details: job.details) : nil) {
                        ok = true
                        lastFolder = files.first?.deletingLastPathComponent()
                    }
                    if ok { done += 1 } else { failed += 1 }
                    let d = done + failed, total = jobs.count, saved = ok
                    DispatchQueue.main.async {
                        job.item.status = saved ? .exported : .failed
                        self?.message = "Exporting \(d) of \(total)…"
                    }
                }
            }
            let d = done, f = failed, folderURL = lastFolder
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.exporting = false
                self.lastExportFolder = folderURL
                if f == 0 { self.message = d == 1 ? "Exported 1 page." : "Exported \(d) pages." }
                else {
                    ProblemLog.note("Couldn't export " + String(f) + (f == 1 ? " page" : " pages"))
                    self.message = "Exported \(d). \(f) couldn’t be exported."
                }
            }
        }
    }

    func showLastExport() {
        if let url = lastExportFolder { NSWorkspace.shared.open(url) }
    }
}

/// One picture made for sharing or exporting, with what the Share / Export sheet shows about it.
struct ShareFile {
    let url: URL
    let bytes: Int64
    let width: Int
    let height: Int

    init(_ url: URL) {
        self.url = url
        bytes = ((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize).map(Int64.init) ?? 0
        var w = 0, h = 0
        if url.pathExtension.lowercased() != "pdf", let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
            h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        }
        width = w
        height = h
    }

    /// "3024 × 4032 · 2.1 MB", or just the size when the dimensions aren't known.
    var summary: String {
        (width > 0 ? "\(width) × \(height) · " : "") + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

struct ShareFiles {
    var main: ShareFile?
    var instagram: ShareFile?
    var png: ShareFile?
    var print: ShareFile?
    var pdf: ShareFile?
    var original: ShareFile?
}
