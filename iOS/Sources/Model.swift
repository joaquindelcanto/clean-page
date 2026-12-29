import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ImageIO
import LocalAuthentication

/// One page the user is working on. It is a saved project: the photo is copied into the project's folder and
/// every change is written to disk (ProjectStore), so it reopens exactly as it was left.
final class PhotoItem: ObservableObject, Identifiable {
    let id: UUID
    let created: Date
    let originalFileName: String
    @Published var name: String { didSet { changed() } }
    @Published var details: PageDetails { didSet { changed() } }    // date or year made, media, description, notes
    @Published var rotation: Int { didSet { changed() } }           // quarter turns clockwise
    @Published var settings: PhotoSettings { didSet { changed() } }
    var quad: [CGPoint]? { didSet { changed() } }                   // nil = find the page automatically
    @Published var hidden: Bool { didSet { changed() } }            // in the Hidden collection (Dec 29)
    @Published var thumbnail: UIImage?
    var onChange: (() -> Void)?
    // A finished picture that came in someone's book (BookTransfer.swift): kept in its own folder, shown as it is,
    // never in All Pages.
    let receivedFolder: URL?
    let receivedInfo: ReceivedStore.Info?

    init(record r: ProjectRecord, receivedFolder: URL? = nil, receivedInfo: ReceivedStore.Info? = nil) {
        self.receivedFolder = receivedFolder
        self.receivedInfo = receivedInfo
        id = r.id
        created = r.created
        originalFileName = r.originalFileName ?? "original.jpg"
        name = r.name
        details = r.details
        rotation = r.rotation
        quad = r.quad
        settings = r.settings
        hidden = r.hidden
    }

    var folder: URL { receivedFolder ?? ProjectStore.shared.folder(for: id) }
    var isReceived: Bool { receivedFolder != nil }
    var url: URL { folder.appendingPathComponent(originalFileName) }
    var thumbURL: URL { folder.appendingPathComponent("thumbnail.jpg") }
    var standInURL: URL { folder.appendingPathComponent("preview.jpg") }   // sharper stand-in shown while a page opens
    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    var record: ProjectRecord {
        var r = ProjectRecord(id: id, created: created, name: name, rotation: rotation, quad: quad, settings: settings,
                              originalFileName: originalFileName)
        r.details = details
        r.hidden = hidden
        return r
    }

    /// "Today", "Yesterday" or a short date.
    var dateLabel: String {
        let cal = Calendar.current
        if cal.isDateInToday(created) { return "Today" }
        if cal.isDateInYesterday(created) { return "Yesterday" }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(cal.isDate(created, equalTo: Date(), toGranularity: .year) ? "MMM d" : "MMM d, yyyy")
        return f.string(from: created)
    }

    private func changed() { onChange?() }
}

/// A new page waiting for its edges to be checked (Dec 22): after the camera or the photo library.
struct PageCheck: Identifiable {
    let id: UUID
    let fromCamera: Bool
}

enum RemovalRequest: Identifiable {
    case some([UUID])
    var id: String {
        switch self { case .some(let ids): return ids.map { $0.uuidString }.joined(separator: ",") }
    }
    var ids: [UUID] { switch self { case .some(let ids): return ids } }
}

enum ViewMode: String, CaseIterable, Identifiable {
    case cleaned, instagram, print, transparent, original
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cleaned: return "Cleaned"
        case .instagram: return "Instagram 3:4"
        case .print: return "Print"
        case .transparent: return "Transparent"
        case .original: return "Original"
        }
    }
    /// For the narrow iPhone switcher.
    var shortTitle: String {
        switch self {
        case .cleaned: return "Cleaned"
        case .instagram: return "3:4"
        case .print: return "Print"
        case .transparent: return "PNG"
        case .original: return "Original"
        }
    }
}

/// A tiny thread-safe counter used to skip work that has been superseded.
final class Ticket {
    private let lock = NSLock()
    private var current = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; current += 1; return current }
    func isCurrent(_ t: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return t == current }
}

final class AppModel: ObservableObject {
    @Published var items: [PhotoItem] = []                  // newest first, hidden ones too
    // Hidden pages (Dec 29, owner's idea report): left out of All Pages; the Hidden collection opens with Face ID,
    // Touch ID or the passcode, and locks again when Clean Page goes to the background.
    @Published var hiddenUnlocked = false
    @Published var showingHidden = false                    // the grid (and swiping between pages) shows the Hidden collection
    @Published var hideReminder = false                     // "the original may still be in Photos", after hiding a page
    @Published var sendQuestion: SendQuestion?              // "include the hidden pages?" before a book is sent
    @Published var selection: UUID? {
        didSet {
            guard selection != oldValue else { return }
            if selection == nil, let old = oldValue {
                // closing a page: keep it on screen while the editor shrinks back into the grid, then let go
                lingering = old
                saveStandIn(for: old)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                    guard let self, self.selection == nil, self.lingering == old else { return }
                    self.lingering = nil
                    self.loadSession()
                }
                return
            }
            lingering = nil
            saveStandIn(for: oldValue)
            // opening from the grid: let the zoom animation run before the heavy loading starts; swiping to
            // another page: wait a moment, so flicking quickly past pages doesn't clean up each one
            loadSession(delay: oldValue == nil ? 0.35 : nextLoadDelay)
            nextLoadDelay = 0
            preloadNeighbours()
        }
    }
    @Published var standIn: UIImage?                // the last cleaned picture, shown until the new one is drawn
    @Published var pendingTurns = 0                 // quarter turns to the left shown on the old picture while the new one is drawn
    private var turnEnds = Date.distantPast
    private var lingering: UUID?
    @Published var viewMode: ViewMode = .cleaned { didSet { if viewMode != oldValue { refreshPreview() } } }
    @Published var preview: CGImage?
    @Published var previewMode: ViewMode = .cleaned
    @Published var originalImage: CGImage?
    @Published var photoSize: CGSize = .zero
    @Published var sessionQuad: [CGPoint] = []
    @Published var autoMargins: [Bool] = [true, true, true, true]   // left, right, top, bottom: what the app chose
    @Published var isLoading = false
    @Published var message = ""
    @Published var zoomedIn = false { didSet { if zoomedIn != oldValue { refreshPreview() } } }
    @Published var magnified = false                // zoomed in at all, so dragging moves the picture, not to the next page
    @Published var removalRequest: RemovalRequest?
    @Published var printInfo: PrintInfo?

    // What is on screen. Kept here so the camera, library and share sheet can be opened from anywhere.
    @Published var showCamera = false
    @Published var showLibrary = false
    @Published var pageCheck: PageCheck?            // a photo from the library, edges to be checked
    @Published var handoff: Handoff?                // the page check's last picture, fading into the page (Dec 22)
    @Published var showShare = false
    @Published var showGuide = false
    @Published var feedbackFor: FeedbackTarget?      // the Send Feedback form, about a page or not
    @Published var showCorners = false
    @Published var requestedTool: EditTool?          // a panel the iPhone editor should open when it appears
    @Published var namingItem: PhotoItem?            // a new page waiting for its name (asked right after adding it)

    // Opening and closing a page on iPhone, Clean Page's own animation (PageTransition.swift)
    @Published var pageShown: UUID?                  // the page on screen, kept while it shrinks back into the grid
    let pageAnimator = PageAnimator()                // how far the page is open: 0 = in the grid, 1 = the whole screen
    @Published var flight: PageFlight?               // the picture travelling between its grid square and the page
    // Books (BookModel.swift, BookViews.swift)
    @Published var books: [BookRecord] = [] { didSet { if books != oldValue { BookStore.shared.save(books) } } }
    @Published var openBook: UUID?                   // the book on screen (iPhone)
    @Published var received: [UUID: PhotoItem] = [:] // finished pictures from other people's books, by page ID
    @Published var bookAlert: BookAlert?             // questions and results when a book file is opened
    @Published var bookBusy: String?                 // "Making the book file…" while it works
    var bookToSetUp: UUID?
    var bookStartScreen: String?                     // screenshots only: which of the book's screens to show                           // a new book: its cover and title are asked for when it opens
    let bookPictures = BookPictures()
    @Published var pull: CGSize = .zero              // how far the picture has been pulled, down towards the grid
    @Published var pullImage: UIImage?               // the picture being pulled, drawn by `PulledPicture`; nil when not
    var pullBase: CGRect = .zero                     // where the picture was when the pull started
    @Published var editing = false                   // the page's view switcher and tools are showing (Edit … Done)
    @Published var revealInGrid: UUID?               // the grid scrolls to this page, so a closing page has a square to shrink into
    @Published private(set) var stills: [UUID: UIImage] = [:]   // pages' last cleaned pictures, for swiping between pages
    private var stillOrder: [UUID] = []
    private var nextLoadDelay: Double = 0
    var pageClosing = false
    var cellFrames: [UUID: CGRect] = [:]             // where each grid square is on screen
    var previewFrame: CGRect = .zero                 // where the editor's picture area is on screen
    var pictureFrame: CGRect = .zero                 // where the editor's picture is drawn (zoom included)
    @Published var pageDebug = ""                    // what the last open/close did (shown only with -CPAnimate)
    private var nameAfterCamera: PhotoItem?

    // What the Share sheet makes. Kept between launches.
    @Published var shareMain: Bool { didSet { UserDefaults.standard.set(shareMain, forKey: "shareMain") } }
    @Published var shareInstagram: Bool { didSet { UserDefaults.standard.set(shareInstagram, forKey: "shareInstagram") } }
    @Published var sharePNG: Bool { didSet { UserDefaults.standard.set(sharePNG, forKey: "sharePNG") } }
    @Published var sharePrint: Bool { didSet { UserDefaults.standard.set(sharePrint, forKey: "sharePrint") } }
    @Published var sharePDF: Bool { didSet { UserDefaults.standard.set(sharePDF, forKey: "sharePDF") } }
    @Published var shareOriginal: Bool { didSet { UserDefaults.standard.set(shareOriginal, forKey: "shareOriginal") } }
    @Published var autoCapture: Bool { didSet { UserDefaults.standard.set(autoCapture, forKey: "autoCapture") } }

    private let work = DispatchQueue(label: "cleanpage.work", qos: .userInitiated)
    private let thumbs = DispatchQueue(label: "cleanpage.thumbs", qos: .utility)
    private var session: PageSession?
    /// Where the selected page's whole straightened page lies in its cleaned picture (fractions; see Engine).
    var pageInPicture: CGRect? {
        guard let s = session, let item = selectedItem, sessionItem == item.id else { return nil }
        return Engine.pageInPicture(s, settings: item.settings)
    }
    private var sessionItem: UUID?
    private let loadTicket = Ticket()
    private let renderTicket = Ticket()
    private var pendingSaves: [UUID: DispatchWorkItem] = [:]

    init() {
        let d = UserDefaults.standard
        func flag(_ key: String, _ def: Bool) -> Bool { d.object(forKey: key) as? Bool ?? def }
        shareMain = flag("shareMain", true)
        shareInstagram = flag("shareInstagram", true)
        sharePNG = flag("sharePNG", false)
        sharePrint = flag("sharePrint", false)
        sharePDF = flag("sharePDF", false)
        shareOriginal = flag("shareOriginal", false)
        autoCapture = flag("autoCapture", true)
        loadSavedProjects()
        books = BookStore.shared.load()
        loadReceived()
        openForScreenshots()
    }

    /// GitHub's build check starts the app in the simulator with, for example, `-CPOpen <project id> -CPScreen share`
    /// to take pictures of each screen. Nothing happens without those launch arguments.
    private func openForScreenshots() {
        let d = UserDefaults.standard
        if d.bool(forKey: "CPAnimate") {
            // `-CPAnimate YES -CPSlow YES`: open the first page from the grid and close it again, slowly, so the
            // build check can photograph the animation step by step
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {     // start from the grid, whatever opened before
                self.flight = nil; self.pageShown = nil; self.pageAnimator.set(0); self.selection = nil
            }
            // open the first page, swipe to the next, edit it, Done, then go back to the grid
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                guard let first = self.items.first else { return }
                self.openPage(first.id)
                func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
                after(5) { if self.items.count > 1 { self.showPage(self.items[1].id) } }
                after(9) { withAnimation(.easeInOut(duration: 0.3 * 8)) { self.editing = true } }
                after(14) { withAnimation(.easeInOut(duration: 0.3 * 8)) { self.editing = false } }
                // pull the picture down, as a finger would, and let go
                after(19) {
                    self.beginPull()
                    for i in 1...40 {       // in small steps, as a finger moves
                        after(Double(i) * 0.06) {
                            self.pull = CGSize(width: 0.6 * Double(i), height: 5.5 * Double(i))
                            self.pageDebug = "pull \(Int(self.pull.height)) · picture \(Int(self.pulledRect.width))x\(Int(self.pulledRect.height)) at \(Int(self.pulledRect.minY)) · shown \(self.pullImage != nil)"
                        }
                    }
                }
                after(22) { self.closePage(velocity: CGSize(width: 10, height: 92)) }   // the finger still moving as it lets go
            }
            return
        }
        if let screen = d.string(forKey: "CPBooks") {
            // `-CPBooks home|book|page|arrange|cover|show|spread`: two sample books made from the seeded pages
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let ids = self.items.map(\.id)
                var a = BookRecord(); a.title = "Spring Studies"; a.subtitle = "Drawings from the garden"; a.pages = ids
                var b = BookRecord(); b.title = "Portfolio 2026"; b.cloth = .oxblood; b.pages = Array(ids.prefix(1)); b.layout = .bookPage
                self.books = [a, b]
                if self.bookFileTest(screen, a: a, b: b) { return }
                guard screen != "home" else { return }
                self.bookStartScreen = screen
                self.openBook = a.id
            }
            return
        }
        guard let s = d.string(forKey: "CPOpen"), let id = UUID(uuidString: s) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.selection = id
            switch d.string(forKey: "CPScreen") ?? "" {
            case "share": DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.showShare = true }
            case "feedback":
                ProblemLog.note("Couldn't open a page's photo")          // an example entry for the screenshot
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.feedbackFor = FeedbackTarget(page: id) }
            case "signed":
                // a made-up artist, so the share screen shows what goes into the files (never the owner's details:
                // the build logs are public)
                ArtistProfile.current = ArtistProfile(name: "Sam Rivera", link: "instagram.com/samdraws", email: "")
                ArtistProfile.asked = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.showShare = true }
            case "corners": DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.showCorners = true }
            case "check": DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.pageCheck = PageCheck(id: id, fromCamera: true) }
            case "edit": self.editing = true
            case "print": self.requestedTool = .print
            case "framing": self.requestedTool = .framing
            case "name": DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.namingItem = self.selectedItem }
            default: break
            }
        }
    }

    /// The pages the grid shows and that can be swiped through: All Pages, or the Hidden collection.
    var shownItems: [PhotoItem] { items.filter { $0.hidden == showingHidden } }

    /// Opens the Hidden collection after Face ID, Touch ID or the passcode.
    func openHidden() {
        if hiddenUnlocked { showingHidden = true; return }
        authenticate("See your hidden pages.") { ok in
            guard ok else { return }
            self.hiddenUnlocked = true
            self.showingHidden = true
        }
    }

    /// Face ID, Touch ID or the device passcode; on the main queue, true if it was the owner. A device with no
    /// passcode has nothing to check against, so it opens, as Photos does.
    func authenticate(_ reason: String, then done: @escaping (Bool) -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { done(true); return }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async { done(ok) }
        }
    }

    /// Back to All Pages from the Hidden collection; `lock` closes it until it is unlocked again.
    func closeHidden(lock: Bool) {
        if lock, let item = selectedItem, item.hidden { leavePageAtOnce() }
        showingHidden = false
        if lock { hiddenUnlocked = false }
    }

    /// Clean Page went to the background: hidden pages are put away, and books show them only after unlocking.
    func lockHidden() {
        guard hiddenUnlocked || showingHidden else { return }
        closeHidden(lock: true)
    }

    /// Closes the open page without its animation (a hidden page, when Clean Page is put away).
    private func leavePageAtOnce() {
        flight = nil
        pageShown = nil
        pageAnimator.set(0)
        editing = false
        if UIDevice.current.userInterfaceIdiom == .pad { selection = shownItems.first { !$0.hidden }?.id ?? items.first { !$0.hidden }?.id } else { selection = nil }
    }

    static let hideReminderText = "Hidden pages are kept in Hidden, at the bottom of All Pages, which opens with Face ID or your passcode. If the photo came from your photo library, the original is still there and not hidden: hide or delete it in the Photos app too."

    /// Hides or shows pages. Hiding the open page while browsing All Pages moves on to the next one, as removing does.
    func setHidden(_ ids: [UUID], _ hide: Bool) {
        let changing = items.filter { ids.contains($0.id) && $0.hidden != hide }
        guard !changing.isEmpty else { return }
        if let sel = selection, changing.contains(where: { $0.id == sel }) {
            let list = shownItems
            if let i = list.firstIndex(where: { $0.id == sel }),
               let next = (list[(i + 1)...].first { !ids.contains($0.id) } ?? list[..<i].last { !ids.contains($0.id) }) {
                if pageShown != nil { preview = nil; editing = false; showPage(next.id) } else { selection = next.id }
            } else if pageShown != nil {
                closePage()
            }
        }
        for item in changing { item.hidden = hide }
        if hide { hideReminder = true }
    }

    /// The page on screen: the selection, or for a moment after closing, the page whose editor is still animating away.
    var shownID: UUID? { selection ?? lingering }
    var selectedItem: PhotoItem? { items.first { $0.id == shownID } }
    var hasSession: Bool { session != nil && sessionItem == shownID && !isLoading }

    // MARK: projects

    private func loadSavedProjects() {
        for r in ProjectStore.shared.loadAll().reversed() {
            guard r.originalFileName != nil else { continue }
            let item = PhotoItem(record: r)
            watch(item)
            items.append(item)
            loadThumbnail(item)
        }
    }

    /// Save a project shortly after it changes (several quick changes are saved once).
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
        let thumb = item.thumbURL, url = item.url
        thumbs.async {
            var image = UIImage(contentsOfFile: thumb.path)
            if image == nil, let cg = Engine.thumbnail(url, size: 400) { image = UIImage(cgImage: cg) }
            DispatchQueue.main.async { item.thumbnail = image }
        }
    }

    /// A name for a new page, such as "Page Dec 16".
    static func newName() -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMM d")
        return "Page " + f.string(from: Date())
    }

    /// Adds a photo (from the camera or the library) as a new project and opens it. Returns its ID, or nil if it can't be stored.
    @discardableResult
    func addPhoto(data: Data, fileExtension: String) -> UUID? {
        let id = UUID()
        guard let file = ProjectStore.shared.storeOriginal(data, fileExtension: fileExtension, for: id) else {
            message = "The photo couldn't be saved. Is the iPhone full?"
            ProblemLog.note("Couldn't save a new photo")
            return nil
        }
        var record = ProjectRecord(id: id, name: Self.newName(), originalFileName: file)
        record.modified = Date()
        let item = PhotoItem(record: record)
        watch(item)
        ProjectStore.shared.save(item.record)
        items.insert(item, at: 0)
        loadThumbnail(item)
        viewMode = .cleaned
        selection = id
        // check the page's edges first (the camera screen does that itself), then ask for a name once the camera
        // or photo picker has gone away
        if showCamera {
            nameAfterCamera = item
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.pageCheck = PageCheck(id: id, fromCamera: false) }
        }
        return id
    }

    /// A new page was named on the page check screen (Dec 22), so it isn't asked again when the camera closes.
    func pageNamedInCheck(_ id: UUID) {
        if nameAfterCamera?.id == id { nameAfterCamera = nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { if self.handoff != nil { self.handoff = nil } }
    }

    /// A new page whose photo is being retaken or chosen again: it goes, without asking.
    func discardNewPage(_ id: UUID) {
        if nameAfterCamera?.id == id { nameAfterCamera = nil }
        confirmRemoval(.some([id]))
    }

    /// Media already used on pages, most used first, for suggestions while typing.
    var usedMedia: [String] {
        var counts: [String: (name: String, n: Int)] = [:]
        for item in items {
            let m = item.details.media.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !m.isEmpty else { continue }
            counts[m.lowercased(), default: (m, 0)].n += 1
        }
        return counts.values.sorted { $0.n > $1.n || ($0.n == $1.n && $0.name < $1.name) }.map(\.name)
    }

    /// Called when the camera screen has finished closing.
    func cameraClosed() {
        if let item = nameAfterCamera, items.contains(where: { $0.id == item.id }) { namingItem = item }
        nameAfterCamera = nil
    }

    func rename(_ item: PhotoItem, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { item.name = n }
    }

    func requestRemove(_ ids: [UUID]) { if !ids.isEmpty { removalRequest = .some(ids) } }

    var removalTitle: String {
        guard let ids = removalRequest?.ids else { return "" }
        if ids.count == 1 {
            return "Remove “" + (items.first { $0.id == ids[0] }?.name ?? "this page") + "”?"
        }
        return "Remove " + String(ids.count) + " pages?"
    }

    var removalMessage: String {
        let many = (removalRequest?.ids.count ?? 0) > 1
        return (many ? "Their photos, corners and settings" : "Its photo, corners and settings")
            + " will be deleted from Clean Page. Pictures you already saved to Photos or Files are not affected."
            + inBooksNote
    }

    /// " It is also in 2 books, …": removing a page takes it out of every book it is in.
    private var inBooksNote: String {
        guard let ids = removalRequest?.ids else { return "" }
        let holding = books.filter { !Set($0.pages).isDisjoint(with: ids) }
        guard !holding.isEmpty else { return "" }
        let names = holding.prefix(3).map { "“" + $0.title + "”" }.joined(separator: ", ")
        let what = ids.count > 1 ? "Some are" : "It is"
        return "\n\n" + what + " also in " + (holding.count == 1 ? "the book " : String(holding.count) + " books: ") + names
            + (holding.count > 3 ? " and more" : "") + ", and will be taken out of " + (holding.count == 1 ? "it." : "them.")
    }

    func confirmRemoval(_ request: RemovalRequest?) {
        removalRequest = nil
        guard let ids = request?.ids else { return }
        // removing the page on screen (iPhone): show the next page instead, or the one before, as Photos does
        let list = shownItems
        if pageShown != nil, let sel = selection, ids.contains(sel), let i = list.firstIndex(where: { $0.id == sel }),
           let next = (list[(i + 1)...].first { !ids.contains($0.id) } ?? list[..<i].last { !ids.contains($0.id) }) {
            preview = nil                       // nothing to keep of a page that is going away
            editing = false
            showPage(next.id)
        }
        // a removed page leaves every book it was in
        if books.contains(where: { !Set($0.pages).isDisjoint(with: ids) }) {
            books = books.map { b in var b = b; b.pages.removeAll { ids.contains($0) }; return b }
        }
        for id in ids {
            guard let index = items.firstIndex(where: { $0.id == id }) else { continue }
            pendingSaves[id]?.cancel()
            pendingSaves[id] = nil
            items[index].onChange = nil
            items.remove(at: index)
            ProjectStore.shared.delete(id)
            stills[id] = nil
            stillOrder.removeAll { $0 == id }
            if selection == id { selection = nil }
        }
    }

    // MARK: the open page

    /// Opens the selected page. `keepPicture` leaves the current picture on screen (rotating), `delay` waits before
    /// the heavy work so an opening animation stays smooth.
    private func loadSession(keepPicture: Bool = false, delay: Double = 0) {
        isLoading = true                       // first, so nothing redraws from the old session meanwhile
        zoomedIn = false
        guard let item = selectedItem else {
            _ = loadTicket.next()
            session = nil; sessionItem = nil; preview = nil; originalImage = nil; isLoading = false; printInfo = nil
            standIn = nil; pendingTurns = 0
            return
        }
        let ticket = loadTicket.next()
        if !keepPicture {
            preview = nil
            standIn = stills[item.id]           // already in memory after swiping past it
            pendingTurns = 0
            let standInURL = item.standInURL
            if standIn == nil { thumbs.async { [weak self] in
                guard let image = UIImage(contentsOfFile: standInURL.path)?.preparingForDisplay() else { return }
                DispatchQueue.main.async {
                    guard let self = self, self.loadTicket.isCurrent(ticket), self.preview == nil else { return }
                    self.standIn = image
                }
            } }
        }
        message = ""
        let url = item.url, quad = item.quad, id = item.id, rotation = item.rotation
        work.asyncAfter(deadline: .now() + delay) { [weak self] in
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
                    self.sessionQuad = s.quad
                    let a = s.analysis
                    self.autoMargins = [a.bleedL == 0, a.bleedR == 0, a.bleedT == 0, a.bleedB == 0]
                    self.refreshPreview()
                } else {
                    self.originalImage = nil
                    self.preview = nil
                    self.pendingTurns = 0
                    self.message = FileManager.default.fileExists(atPath: url.path)
                        ? "This photo couldn't be opened." : "This page's photo is missing."
                }
            }
        }
    }

    func refreshPreview() {
        guard let s = session, let item = selectedItem, sessionItem == item.id, !isLoading else { return }
        let ticket = renderTicket.next()
        let settings = item.settings
        printInfo = settings.printSpec.isValid ? Engine.printInfo(s, settings: settings, spec: settings.printSpec) : nil
        let mode = viewMode
        let full = zoomedIn && mode != .instagram
        if mode == .original {
            if full {
                work.async { [weak self] in
                    let image = s.originalFull()
                    DispatchQueue.main.async {
                        guard let self = self, self.renderTicket.isCurrent(ticket) else { return }
                        self.preview = image; self.previewMode = .original
                    }
                }
            } else {
                show(s.original, mode: .original, ticket: ticket)
            }
            return
        }
        var kind: OutputKind = .main
        if mode == .instagram { kind = .instagram }
        if mode == .print && settings.printSpec.isValid { kind = .print(settings.printSpec) }
        let thumbURL = item.thumbURL
        work.async { [weak self] in
            guard let self = self, self.renderTicket.isCurrent(ticket) else { return }
            var image: CGImage?
            if let buffer = Engine.render(s, settings: settings, full: full, output: kind) {
                if mode == .transparent {
                    Engine.makeTransparent(buffer, session: s, settings: settings)
                    image = buffer.cgImage(alpha: true)
                } else {
                    image = buffer.cgImage()
                }
                // the Pages grid shows each page as it was last cleaned
                if mode == .cleaned && !full, self.renderTicket.isCurrent(ticket) {
                    let scale = 400.0 / Double(max(buffer.width, buffer.height))
                    let small = scale < 1 ? buffer.resized(width: Int(Double(buffer.width) * scale), height: Int(Double(buffer.height) * scale)) : buffer
                    if let cg = small.cgImage(), Engine.write(cg, to: thumbURL, type: .jpeg, quality: 0.8) {
                        let thumb = UIImage(cgImage: cg)
                        DispatchQueue.main.async { item.thumbnail = thumb }
                    }
                }
            }
            let result = image
            DispatchQueue.main.async { self.show(result, mode: mode, ticket: ticket) }
        }
    }

    /// Puts a newly drawn picture on screen. After a rotation it waits for the turning animation to finish,
    /// then swaps the turned old picture for the new upright one in the same frame, so nothing jumps.
    private func show(_ image: CGImage?, mode: ViewMode, ticket: Int) {
        let wait = turnEnds.timeIntervalSinceNow
        if pendingTurns != 0 && wait > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.show(image, mode: mode, ticket: ticket) }
            return
        }
        guard renderTicket.isCurrent(ticket) else { return }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            preview = image
            previewMode = mode
            pendingTurns = 0
            standIn = nil
        }
    }

    /// Keeps a sharp copy of a page's cleaned picture to show at once the next time it opens.
    private func saveStandIn(for id: UUID?) {
        guard let id, let item = items.first(where: { $0.id == id }), previewMode == .cleaned, let image = preview else { return }
        keepStill(UIImage(cgImage: image), for: id)     // at once, so swiping back shows it as it is now
        let url = item.standInURL
        thumbs.async {
            let longest = Double(max(image.width, image.height))
            let scale = min(1, 1400 / longest)
            let w = Int(Double(image.width) * scale), h = Int(Double(image.height) * scale)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            if let small = ctx.makeImage() { _ = Engine.write(small, to: url, type: .jpeg, quality: 0.8) }
        }
    }

    /// Change the open page's settings and redraw.
    func update(_ change: (inout PhotoSettings) -> Void) {
        guard let item = selectedItem else { return }
        var s = item.settings
        change(&s)
        guard s != item.settings else { return }
        item.settings = s
        refreshPreview()
    }

    func resetSettings() {
        update { $0 = PhotoSettings() }
    }

    func applyToAll() {
        guard let source = selectedItem else { return }
        // which sides get a margin depends on each page, so those choices are not copied
        for item in items where item.id != source.id {
            var s = source.settings
            s.marginL = item.settings.marginL; s.marginR = item.settings.marginR
            s.marginT = item.settings.marginT; s.marginB = item.settings.marginB
            item.settings = s
        }
        message = "These settings now apply to every page."
    }

    func marginOn(_ side: Int) -> Bool {
        guard let s = selectedItem?.settings else { return true }
        let manual = [s.marginL, s.marginR, s.marginT, s.marginB][side]
        return manual ?? autoMargins[side]
    }

    func setMargin(_ side: Int, _ on: Bool) {
        update { s in
            switch side {
            case 0: s.marginL = on
            case 1: s.marginR = on
            case 2: s.marginT = on
            default: s.marginB = on
            }
        }
    }

    func rotateSelected() {
        guard let item = selectedItem else { return }
        if let q = item.quad, q.count == 4, hasSession, photoSize.height > 0 {
            // carry hand-placed corners along with the photo: (x, y) -> (y, width - x)
            let w = photoSize.width
            let turned = q.map { CGPoint(x: $0.y, y: w - $0.x) }
            item.quad = [turned[1], turned[2], turned[3], turned[0]]
        } else {
            item.quad = nil
        }
        item.rotation = (item.rotation + 3) % 4   // a quarter turn counter-clockwise, like Photos
        // turn the picture on screen smoothly while the new one is drawn
        if preview != nil {
            turnEnds = Date().addingTimeInterval(0.3)
            withAnimation(.easeInOut(duration: 0.3)) { pendingTurns += 1 }
            loadSession(keepPicture: true)
        } else {
            loadSession()
        }
    }

    func setCorners(_ quad: [CGPoint]) {
        guard let item = selectedItem, quad.count == 4 else { return }
        item.quad = quad
        loadSession()
    }

    func findPageAutomatically() {
        guard let item = selectedItem else { return }
        item.quad = nil
        loadSession()
    }

    func wholePhotoQuad() -> [CGPoint] { Engine.wholeFrame(photoSize) }

    // MARK: print size

    var printSummary: String {
        guard let item = selectedItem else { return "" }
        guard item.settings.printSpec.isValid else { return "Enter a width and height between 0.5 and 100 inches." }
        guard let info = printInfo else { return "Working out the resolution…" }
        var text = "\(Int(info.nativeDPI.rounded())) dpi: \(info.quality)."
        if info.nativeDPI > PrintSpec.maxDPI { text += " Saved at \(Int(PrintSpec.maxDPI)) dpi." }
        return text
    }

    // MARK: swiping between pages (iPhone)

    /// Shows another page in the open page's place (swiping left or right).
    func showPage(_ id: UUID) {
        guard selection != id, items.contains(where: { $0.id == id }) else { return }
        nextLoadDelay = 0.15
        pageShown = id
        selection = id
        zoomedIn = false
        magnified = false
    }

    private func keepStill(_ image: UIImage, for id: UUID) {
        stills[id] = image
        stillOrder.removeAll { $0 == id }
        stillOrder.append(id)
        while stillOrder.count > 5 { stills[stillOrder.removeFirst()] = nil }
    }

    /// Reads a page's saved cleaned picture into memory, if it isn't there yet.
    func loadStill(_ item: PhotoItem) {
        guard stills[item.id] == nil else { return }
        let url = item.standInURL, id = item.id
        thumbs.async { [weak self] in
            guard let image = UIImage(contentsOfFile: url.path)?.preparingForDisplay() else { return }
            DispatchQueue.main.async {
                guard let self, self.stills[id] == nil, self.items.contains(where: { $0.id == id }) else { return }
                self.keepStill(image, for: id)
            }
        }
    }

    /// The pages on either side of the open one, ready before they are swiped to.
    private func preloadNeighbours() {
        let list = shownItems
        guard pageShown != nil, let i = list.firstIndex(where: { $0.id == selection }) else { return }
        for j in [i + 1, i - 1] where list.indices.contains(j) { loadStill(list[j]) }
    }

    // MARK: sharing and saving

    var shareCount: Int {
        [shareMain, shareInstagram, sharePNG, sharePrint, sharePrint && sharePDF, shareOriginal].filter { $0 }.count
    }

    /// Every kind of picture the Share screen offers for the open page, made when it opens so each one's size can be
    /// shown and sharing is instant. Nil while they're being made.
    @Published var shareFiles: ShareFiles?
    @Published var signShare = true        // sign this share with the artist profile; on again each time Share opens
    @Published var showArtistProfile = false
    private var shareTicket = Ticket()

    func prepareShareFiles() {
        shareFiles = nil
        guard let item = selectedItem else { return }
        let ticket = shareTicket.next()
        let current = hasSession ? session : nil
        let url = item.url, quad = item.quad, rotation = item.rotation, settings = item.settings, name = item.name
        let details = item.details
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
                                               original: .prefixed, details: details, signature: signature) {
                    for (i, file) in written.enumerated() {
                        let f = ShareFile(file)
                        let ext = file.pathExtension.lowercased()
                        if i == 0 { made.main = f }                                 // the cleaned JPEG is always first
                        else if file.lastPathComponent.hasPrefix("[ORIGINAL] ") { made.original = f }   // the photo as taken
                        else if ext == "pdf" { made.pdf = f }
                        else if ext == "png" { made.png = f }
                        else if file.lastPathComponent.hasSuffix(" 3x4 IG.jpg") { made.instagram = f }
                        else { made.print = f }
                    }
                }
            }
            if made.main == nil { ProblemLog.note("Couldn't make the pictures to share") }
            DispatchQueue.main.async {
                guard let self, self.shareTicket.isCurrent(ticket) else { return }
                self.shareFiles = made
            }
        }
    }

    /// The made pictures that are switched on.
    var chosenShareFiles: [ShareFile] {
        guard let f = shareFiles else { return [] }
        return [shareMain ? f.main : nil, shareInstagram ? f.instagram : nil, sharePNG ? f.png : nil,
                sharePrint ? f.print : nil, sharePrint && sharePDF ? f.pdf : nil, shareOriginal ? f.original : nil].compactMap { $0 }
    }

}

/// One picture made for sharing, with what the Share screen shows about it.
struct ShareFile {
    let url: URL
    let bytes: Int64
    let width: Int
    let height: Int

    init(_ url: URL) {
        self.url = url
        bytes = ((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize).map(Int64.init) ?? 0
        var w = 0, h = 0
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
            h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        }
        width = w
        height = h
    }

    var sizeText: String { ShareFile.text(bytes) }
    static func text(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

struct ShareFiles {
    var main: ShareFile?
    var instagram: ShareFile?
    var png: ShareFile?
    var print: ShareFile?
    var pdf: ShareFile?
    var original: ShareFile?           // the photo exactly as it was taken (Dec 21)
}
