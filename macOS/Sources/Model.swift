import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// One photo in the list. It is a saved project: every change is written to disk (see ProjectStore), so it
/// reopens exactly as it was left, even after quitting the app.
final class PhotoItem: ObservableObject, Identifiable {
    enum Status: Equatable { case new, exported, failed }

    let id: UUID
    let created: Date
    @Published var url: URL {          // changes only if the user renames the original file, or it was moved
        didSet { bookmark = ProjectStore.bookmark(for: url); changed() }
    }
    @Published var thumbnail: CGImage?
    @Published var settings = PhotoSettings() { didSet { changed() } }
    @Published var status: Status = .new
    @Published var name: String { didSet { changed() } }          // used for the saved files
    @Published var rotation = 0 { didSet { changed() } }          // quarter turns clockwise
    var quad: [CGPoint]? { didSet { changed() } }                 // nil = find the page automatically
    var missing = false                // the original photo could not be found
    private var bookmark: Data?
    var onChange: (() -> Void)?

    init(url: URL, created: Date = Date()) {
        self.id = UUID()
        self.created = created
        self.url = url
        self.name = Engine.baseName(for: url)
        self.bookmark = ProjectStore.bookmark(for: url)
    }

    /// Reopens a saved project.
    init(record r: ProjectRecord, url: URL?, freshBookmark: Data?) {
        self.id = r.id
        self.created = r.created
        self.url = url ?? URL(fileURLWithPath: r.sourcePath ?? "/")
        self.name = r.name
        self.rotation = r.rotation
        self.quad = r.quad
        self.settings = r.settings
        self.bookmark = freshBookmark ?? r.sourceBookmark
        self.missing = url == nil
    }

    var record: ProjectRecord {
        ProjectRecord(id: id, created: created, name: name, rotation: rotation, quad: quad, settings: settings,
                      sourcePath: url.path, sourceBookmark: bookmark)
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
    @Published var items: [PhotoItem] = []
    @Published var selection: UUID? { didSet { if selection != oldValue { loadSession() } } }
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
    @Published var showGuide = false        // Help > How to Use Clean Page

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
        loadSavedProjects()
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
            let found = store.locateOriginal(r)
            let item = PhotoItem(record: r, url: found.url, freshBookmark: found.freshBookmark)
            watch(item)
            items.append(item)
            if found.freshBookmark != nil { store.save(item.record) }     // the photo was moved: remember where
            loadThumbnail(item)
        }
        DispatchQueue.main.async { if self.selection == nil { self.selection = self.items.first?.id } }
    }

    /// Save a photo's project shortly after it changes (several quick changes are saved once).
    private func watch(_ item: PhotoItem) {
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

    private func loadThumbnail(_ item: PhotoItem) {
        guard !item.missing else { return }
        let url = item.url
        thumbs.async {
            let t = Engine.thumbnail(url)
            DispatchQueue.main.async { item.thumbnail = t }
        }
    }

    func add(urls: [URL]) {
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
        let existing = Set(items.map { $0.url.standardizedFileURL })
        var seen = Set<URL>()
        let fresh = files
            .map { $0.standardizedFileURL }
            .filter { url in
                guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else { return false }
                return !existing.contains(url) && seen.insert(url).inserted
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !fresh.isEmpty else { return }
        let now = Date()
        let newItems = fresh.enumerated().map { PhotoItem(url: $1, created: now.addingTimeInterval(Double($0) * 0.001)) }
        items.append(contentsOf: newItems)
        for item in newItems {
            watch(item)
            ProjectStore.shared.save(item.record)
            loadThumbnail(item)
        }
        if selection == nil { selection = newItems.first?.id }
    }

    // Removing asks first (the Delete key, the x on a row, the context menu and Remove All all go through these).
    func requestRemove(_ id: UUID) { removalRequest = .one(id) }
    func requestRemoveSelected() { if let id = selection { requestRemove(id) } }
    func requestRemoveAll() { if !items.isEmpty { removalRequest = .all } }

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
            return items.count == 1 ? "Remove 1 photo?" : "Remove all " + String(items.count) + " photos?"
        case nil:
            return ""
        }
    }

    var removalMessage: String {
        if case .all = removalRequest {
            return "Their corners and settings will be forgotten. The photo files themselves are not deleted, and nothing you have already saved is affected."
        }
        return "Its corners and settings will be forgotten. The photo file itself is not deleted, and nothing you have already saved is affected."
    }

    /// Take a photo off the list and forget its saved project. The photo file itself is not touched.
    private func remove(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        pendingSaves[id]?.cancel()
        pendingSaves[id] = nil
        items[index].onChange = nil
        items.remove(at: index)
        ProjectStore.shared.delete(id)
        if selection == id {
            selection = items.isEmpty ? nil : items[min(index, items.count - 1)].id
        }
    }

    private func removeAll() {
        for item in items {
            pendingSaves[item.id]?.cancel()
            item.onChange = nil
            ProjectStore.shared.delete(item.id)
        }
        pendingSaves.removeAll()
        items.removeAll()
        selection = nil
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
                    cp_white_to_alpha(buffer.ptr, Int32(buffer.width), Int32(buffer.height), Int32(buffer.stride))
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

    // MARK: renaming the original file

    /// Rename the original photo on disk to match the name typed in the app. An "[ORIGINAL] " prefix is kept.
    /// Never overwrites another file.
    @discardableResult
    func renameOriginal(_ item: PhotoItem) -> Bool {
        let old = item.url
        let oldBase = old.deletingPathExtension().lastPathComponent
        let prefix = "[ORIGINAL] "
        let newBase = (oldBase.hasPrefix(prefix) ? prefix : "") + Engine.safeName(item.name, fallback: old)
        if newBase == oldBase { return true }
        let ext = old.pathExtension
        let fileName = ext.isEmpty ? newBase : newBase + "." + ext
        let target = old.deletingLastPathComponent().appendingPathComponent(fileName)
        let sameFile = target.path.lowercased() == old.path.lowercased()      // a change of capitals only
        if !sameFile && FileManager.default.fileExists(atPath: target.path) {
            message = "The original wasn't renamed: “" + fileName + "” already exists."
            return false
        }
        do {
            try FileManager.default.moveItem(at: old, to: target)
        } catch {
            message = "The original couldn't be renamed: " + error.localizedDescription
            return false
        }
        item.url = target.standardizedFileURL
        message = "Original renamed to “" + fileName + "”."
        if item.id == selection && isLoading { loadSession() }      // a load in flight was reading the old path
        return true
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

    // MARK: export

    func export(all: Bool, instagram: Bool, png: Bool, folder: URL?, renameOriginals: Bool) {
        let targets: [PhotoItem] = all ? items : (selectedItem.map { [$0] } ?? [])
        guard !targets.isEmpty, !exporting else { return }
        if renameOriginals {
            for item in targets { renameOriginal(item) }
        }
        exporting = true
        message = "Saving…"
        let wantPrint = printEnabled
        let wantPDF = printPDF
        let current = isLoading ? nil : session, currentID = sessionItem
        struct Job { let item: PhotoItem; let url: URL; let quad: [CGPoint]?; let settings: PhotoSettings; let rotation: Int; let name: String }
        let jobs = targets.map { Job(item: $0, url: $0.url, quad: $0.quad, settings: $0.settings, rotation: $0.rotation, name: $0.name) }
        work.async { [weak self] in
            var done = 0, failed = 0
            var lastFolder: URL?
            var usedNames = Set<String>()
            for job in jobs {
                // two photos given the same name must not overwrite each other
                let dirKey = (folder ?? job.url.deletingLastPathComponent()).path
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
                                                           printPDF: wantPDF) {
                        ok = true
                        lastFolder = files.first?.deletingLastPathComponent()
                    }
                    if ok { done += 1 } else { failed += 1 }
                    let d = done + failed, total = jobs.count, saved = ok
                    DispatchQueue.main.async {
                        job.item.status = saved ? .exported : .failed
                        self?.message = "Saving \(d) of \(total)…"
                    }
                }
            }
            let d = done, f = failed, folderURL = lastFolder
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.exporting = false
                self.lastExportFolder = folderURL
                if f == 0 { self.message = d == 1 ? "Saved 1 photo." : "Saved \(d) photos." }
                else { self.message = "Saved \(d). \(f) couldn't be saved." }
            }
        }
    }

    func showLastExport() {
        if let url = lastExportFolder { NSWorkspace.shared.open(url) }
    }
}
