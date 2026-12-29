import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Books on the Mac (Dec 21, 2026): the same books as on iPhone and iPad (Shared/Books.swift), with the same rules for
// sending and opening book files (Shared/BookLibrary.swift). In the sidebar: Your Books, Shared With You, then the
// pages. A book opens in the main area: one page at a time in a narrow window, two side by side (an open book) in a
// wide one; arrow keys or the arrows turn the pages, and the strip below jumps to any page. Drag a page from the
// list onto a book to add it.

extension PhotoItem: BookPageItem {}

extension AppModel: BookLibrary {
    var deviceName: String { "Mac" }

    func makePage(_ record: ProjectRecord) -> PhotoItem {
        PhotoItem(record: record, originalFileName: record.originalFileName ?? "original.jpg")
    }

    func makeReceived(_ record: ProjectRecord, info: ReceivedStore.Info) -> PhotoItem {
        PhotoItem(received: record, info: info)
    }

    func pageArrived(_ page: PhotoItem) {
        watch(page)
        loadThumbnail(page)
        updateStorageUsed()
    }

    func pictureArrived(_ page: PhotoItem) {
        bookPictures.forget(page.id)
        page.thumbnail = nil
        loadThumbnail(page)
    }

    /// Makes a book file, then offers it to share or save. A book sent to your own devices remembers this version.
    /// A book with hidden pages first asks whether to send them (Dec 29); including them needs Touch ID or the
    /// password unless Hidden is open.
    func prepareBookFile(_ bookID: UUID, forOthers: Bool) {
        guard let b = book(bookID), hiddenCount(of: b) > 0 else { return buildBookFile(bookID, forOthers: forOthers, includeHidden: true) }
        let n = hiddenCount(of: b)
        let alert = NSAlert()
        alert.messageText = n == 1 ? "Include the Hidden Page?" : "Include the \(n) Hidden Pages?"
        alert.informativeText = forOthers ? "This book has hidden pages. Whoever you send it to will be able to see them."
            : "This book has hidden pages. On your other devices they stay hidden."
        alert.addButton(withTitle: n == 1 ? "Include It" : "Include Them")
        alert.addButton(withTitle: n == 1 ? "Leave It Out" : "Leave Them Out")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if hiddenUnlocked { buildBookFile(bookID, forOthers: forOthers, includeHidden: true) }
            else { authenticate("send the book's hidden pages") { ok in if ok { self.buildBookFile(bookID, forOthers: forOthers, includeHidden: true) } } }
        case .alertSecondButtonReturn:
            buildBookFile(bookID, forOthers: forOthers, includeHidden: false)
        default: break
        }
    }

    private func buildBookFile(_ bookID: UUID, forOthers: Bool, includeHidden: Bool) {
        makeBookFile(bookID, forOthers: forOthers, includeHidden: includeHidden) { url, version in
            guard let url else {
                ProblemLog.note("Couldn't make a book file")
                self.bookAlert = .done(title: "Couldn't Make the Book File", message: "Is the Mac's disk full?", undo: nil)
                return
            }
            if !forOthers && includeHidden { self.updateBook(bookID) { $0.exchanged = version } }
            self.readyBookFile = ReadyBookFile(url: url, forOthers: forOthers)
        }
    }

    /// File > Open Book File…
    func showOpenBookPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: BookFile.fileExtension) ?? .data]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a Clean Page book file (.cleanbook)"
        if panel.runModal() == .OK, let url = panel.url { openBookFile(url) }
    }
}

/// A book file that's been made, waiting to be shared or saved.
struct ReadyBookFile: Identifiable {
    let id = UUID()
    let url: URL
    let forOthers: Bool
}

/// Book files opened before the window was ready (double-clicked in Finder while Clean Page was closed).
enum OpenedFiles {
    static var waiting: [URL] = []
    static let arrived = Notification.Name("CleanPageOpenedFiles")
}

// MARK: pictures

/// The pictures a book's leaves show: each page cleaned, or its print version, at a size for the screen. Made in
/// the background and kept beside the page (so they are quick the next time) and, for the last few, in memory.
final class BookPictures: ObservableObject {
    @Published private(set) var arrived = 0
    private var memory: [String: CGImage] = [:]
    private var order: [String] = []
    private var pending: Set<String> = []
    private let queue = DispatchQueue(label: "cleanpage.bookpictures", qos: .userInitiated)

    func picture(_ item: PhotoItem, print: Bool) -> CGImage? {
        let usePrint: Bool = print && item.settings.printSpec.isValid && !item.isReceived
        let key = Self.key(item, print: usePrint)
        if let image = memory[key] { return image }
        if !pending.contains(key) {
            pending.insert(key)
            let file = item.url.deletingLastPathComponent()
                .appendingPathComponent("book-" + key.split(separator: "-").suffix(2).joined(separator: "-") + ".jpg")
            let url = item.url, quad = item.quad, rotation = item.rotation, settings = item.settings
            let received: Bool = item.isReceived
            queue.async { [weak self] in
                var image: CGImage? = Engine.thumbnail(file, size: 2400)
                if image == nil, received {
                    image = Engine.thumbnail(url, size: 2400)          // a finished picture from someone's book, as it is
                } else if image == nil, let s = PageSession(url: url, quad: quad, rotation: rotation) {
                    let kind: OutputKind = usePrint ? .print(settings.printSpec) : .main
                    if let buffer = Engine.render(s, settings: settings, full: false, output: kind), let cg = buffer.cgImage() {
                        _ = Engine.write(cg, to: file, type: .jpeg, quality: 0.85)
                        image = cg
                    }
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.pending.remove(key)
                    if let image { self.keep(image, key) }
                    self.arrived += 1
                }
            }
        }
        return nil
    }

    func forget(_ id: UUID) {
        let prefix = id.uuidString
        for k in memory.keys where k.hasPrefix(prefix) { memory[k] = nil }
        order.removeAll { $0.hasPrefix(prefix) }
    }

    private func keep(_ image: CGImage, _ key: String) {
        memory[key] = image
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > 24 { memory[order.removeFirst()] = nil }
    }

    static func key(_ item: PhotoItem, print: Bool) -> String {
        let text: String = String(describing: item.settings) + "|" + String(item.rotation) + "|" + String(describing: item.quad)
        var h: UInt64 = 1469598103934665603
        for b in text.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return item.id.uuidString + "-" + (print ? "print" : "cleaned") + "-" + String(h, radix: 36)
    }
}

// MARK: look

extension BookCloth {
    var color: Color { Color(red: rgb.0, green: rgb.1, blue: rgb.2) }
    var ink: Color { Color(red: lettering.0, green: lettering.1, blue: lettering.2) }
}

enum BookTheme {
    static let backdrop = Color(red: 0.11, green: 0.098, blue: 0.086)
    static let text = Color(red: 0.95, green: 0.93, blue: 0.89)
    static let secondary = Color(red: 0.71, green: 0.68, blue: 0.63)
    static let accent = Color(red: 0.91, green: 0.76, blue: 0.48)
    static let paper = Color(red: 1.0, green: 0.992, blue: 0.973)
    static let chip = Color.white.opacity(0.09)
}

/// A book's cover: its cloth, a window with the cover page, and the title and subtitle (as much as fits).
struct BookCoverView: View {
    @EnvironmentObject var model: AppModel
    let book: BookRecord

    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width
            let h: CGFloat = g.size.height
            ZStack(alignment: .top) {
                book.cloth.color
                HStack(spacing: 0) {
                    Color.black.opacity(0.22).frame(width: w * 0.06)
                    Color.white.opacity(0.10).frame(width: max(1, w * 0.012))
                    Spacer(minLength: 0)
                }
                VStack(spacing: w * 0.05) {
                    CoverWindow(item: book.coverID.flatMap { model.shownItem($0) }, width: w * 0.56, height: h * 0.5)
                    Text(book.title.isEmpty ? "Untitled" : book.title)
                        .font(.system(size: max(6, w * 0.1), weight: .regular, design: .serif))
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                    if !book.subtitle.isEmpty {
                        Text(book.subtitle)
                            .font(.system(size: max(5, w * 0.066), design: .serif).italic())
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                            .opacity(0.85)
                    }
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(book.cloth.ink)
                .padding(.top, h * 0.09)
                .padding(.leading, w * 0.11)
                .padding(.trailing, w * 0.06)
            }
            .clipShape(RoundedRectangle(cornerRadius: w * 0.03))
        }
        .aspectRatio(CGFloat(min(1.2, max(0.55, book.leafAspect))), contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(book.subtitle.isEmpty ? book.title : book.title + ", " + book.subtitle)
    }
}

private struct CoverWindow: View {
    let item: PhotoItem?
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        if let item {
            CoverPicture(item: item, width: width, height: height)
        } else {
            BookTheme.paper.opacity(0.9).frame(width: width * 0.8, height: height * 0.8)
        }
    }
}

private struct CoverPicture: View {
    @ObservedObject var item: PhotoItem
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        Group {
            if let t = item.thumbnail {
                Image(decorative: t, scale: 1).resizable().scaledToFit()
                    .rotationEffect(.degrees(item.isReceived ? 0 : Double(item.rotation) * 90))
            } else {
                BookTheme.paper
            }
        }
        .frame(maxWidth: width, maxHeight: height)
        .border(BookTheme.paper, width: max(1, width * 0.04))
        .shadow(color: .black.opacity(0.35), radius: max(1, width * 0.02), y: 1)
    }
}

// MARK: sidebar

/// A book in the sidebar: a small cover, the title, and how many pages (or who shared it). Drop pages on it to add them.
struct BookRow: View {
    @EnvironmentObject var model: AppModel
    let book: BookRecord
    @State private var targeted = false

    var body: some View {
        HStack(spacing: 10) {
            BookCoverView(book: book)
                .frame(width: 34, height: 44)
                .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title.isEmpty ? "Untitled" : book.title).font(.callout).lineLimit(2)
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: targeted ? 2 : 0))
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { texts, _ in
            guard !book.isShared else { return false }
            let ids: [UUID] = texts.compactMap { UUID(uuidString: $0) }.filter { id in model.items.contains { $0.id == id } }
            guard !ids.isEmpty else { return false }
            model.addPages(ids, to: book.id)
            return true
        } isTargeted: { targeted = $0 && !book.isShared }
        .contextMenu {
            if book.isShared {
                Button("Make a Copy") { if let id = model.copyBook(book.id) { model.openBook = id } }
                Button("Remove Book…") { model.removingBook = book.id }
            } else {
                Button("Send to My Other Devices…") { model.prepareBookFile(book.id, forOthers: false) }
                Button("Send to Someone Else…") { model.prepareBookFile(book.id, forOthers: true) }
                Divider()
                Button("Delete Book…") { model.removingBook = book.id }
            }
        }
    }

    private var caption: String {
        let n: Int = model.shownPages(of: book).count
        let pages: String = n == 1 ? "1 page" : String(n) + " pages"
        guard let from = book.from else { return pages }
        return "From " + (from.name.isEmpty ? "someone" : from.name) + " · " + pages
    }
}

// MARK: the open book

/// A book in the main area. Leaf 0 is the cover; leaf k is page k-1.
struct BookView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var pictures: BookPictures
    let bookID: UUID
    @State private var leaf = 0
    @State private var forward = true
    @State private var showArrange = false
    @State private var showSettings = false
    @State private var askSend = false

    init(bookID: UUID, pictures: BookPictures) {
        self.bookID = bookID
        self.pictures = pictures
    }

    var body: some View {
        if let book = model.book(bookID) {
            let pages: [PhotoItem] = model.shownPages(of: book)
            GeometryReader { geo in
                let spread: Bool = geo.size.width > geo.size.height * 1.25 && !pages.isEmpty
                VStack(spacing: 0) {
                    header(book)
                    ZStack {
                        leaves(book, pages: pages, spread: spread, size: CGSize(width: geo.size.width, height: max(200, geo.size.height - 210)))
                            .id(spread ? spreadStart(leaf) : leaf)
                            .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                                                    removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                        HStack {
                            turnButton("chevron.left", enabled: leaf > 0) { turn(-1, pages: pages, spread: spread) }
                            Spacer()
                            turnButton("chevron.right", enabled: leaf < pages.count) { turn(1, pages: pages, spread: spread) }
                        }
                        .padding(.horizontal, 14)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    caption(book, pages: pages, spread: spread)
                    strip(book, pages: pages)
                }
                .background(BookTheme.backdrop)
                .foregroundStyle(BookTheme.text)
                .background(KeyTurner { direction in turn(direction, pages: pages, spread: spread) })
            }
            .onChange(of: bookID) { id in
                leaf = 0
                if model.bookToSetUp == id {
                    model.bookToSetUp = nil
                    showSettings = true
                }
            }
            .onChange(of: pages.count) { n in leaf = min(leaf, n) }
            .sheet(isPresented: $showArrange) { MacArrangeView(bookID: bookID).environmentObject(model) }
            .sheet(isPresented: $showSettings) { MacBookSettingsView(bookID: bookID).environmentObject(model) }
            .onAppear {
                if model.bookToSetUp == bookID {
                    model.bookToSetUp = nil
                    showSettings = true
                }
                if model.demoLeaf > 0 { leaf = model.demoLeaf; model.demoLeaf = 0 }
                if model.demoSheet == "arrange" { showArrange = true }
                if model.demoSheet == "settings" { showSettings = true }
                model.demoSheet = ""
            }
        } else {
            Text("This book is no longer here.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func header(_ book: BookRecord) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(book.title.isEmpty ? "Untitled" : book.title).font(.system(.title2, design: .serif)).lineLimit(1)
                if let from = book.from {
                    Text("Shared by " + (from.name.isEmpty ? "someone" : from.name) + " · view only")
                        .font(.caption).foregroundStyle(BookTheme.secondary)
                } else if !book.subtitle.isEmpty {
                    Text(book.subtitle).font(.system(.callout, design: .serif).italic()).foregroundStyle(BookTheme.secondary).lineLimit(1)
                }
            }
            Spacer()
            if book.isShared {
                chip("Make a Copy", "plus.square.on.square") { if let id = model.copyBook(book.id) { model.openBook = id } }
                chip("Remove…", "trash") { model.removingBook = book.id }
            } else {
                chip("Cover & Pages…", "book.closed") { showSettings = true }
                chip("Arrange…", "square.grid.2x2") { showArrange = true }
                chip("Send…", "square.and.arrow.up") { askSend = true }
                    .help("To your other devices, with the original photos and edits; or to someone else, as finished pictures signed with the artist's name.")
                    .confirmationDialog("Send “" + (book.title.isEmpty ? "Untitled" : book.title) + "”", isPresented: $askSend) {
                        Button("To My Other Devices") { model.prepareBookFile(book.id, forOthers: false) }
                        Button("To Someone Else") { model.prepareBookFile(book.id, forOthers: true) }
                    } message: {
                        Text("To your other devices, the book keeps the original photos and edits, so its pages stay editable there. To someone else, it holds only the finished pictures, signed with the artist's name. Your notes stay here.")
                    }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func chip(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .padding(.horizontal, 12).frame(height: 28)
                .background(BookTheme.chip, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func turnButton(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 20, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(BookTheme.chip, in: Circle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.25)
        .disabled(!enabled)
    }

    /// In a spread the cover sits alone on the right; then pages pair up: (1,2), (3,4), …
    private func spreadStart(_ l: Int) -> Int { l == 0 ? 0 : (l % 2 == 1 ? l : l - 1) }

    @ViewBuilder
    private func leaves(_ book: BookRecord, pages: [PhotoItem], spread: Bool, size: CGSize) -> some View {
        let aspect: CGFloat = CGFloat(min(1.2, max(0.55, book.leafAspect)))
        if spread {
            let start: Int = spreadStart(leaf)
            let leafHeight: CGFloat = min(size.height - 30, (size.width - 140) / 2 / aspect)
            HStack(spacing: 0) {
                Group {
                    if start == 0 { Color.clear } else { leafView(book, pages: pages, leaf: start) }
                }
                .frame(width: leafHeight * aspect, height: leafHeight)
                Rectangle().fill(.black.opacity(0.35)).frame(width: 2, height: leafHeight)
                Group {
                    if start == 0 { leafView(book, pages: pages, leaf: 0) }
                    else if start + 1 <= pages.count { leafView(book, pages: pages, leaf: start + 1) }
                    else { BookTheme.paper.opacity(0.96) }
                }
                .frame(width: leafHeight * aspect, height: leafHeight)
            }
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let leafHeight: CGFloat = min(size.height - 30, (size.width - 140) / aspect)
            leafView(book, pages: pages, leaf: leaf)
                .frame(width: leafHeight * aspect, height: leafHeight)
                .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func leafView(_ book: BookRecord, pages: [PhotoItem], leaf l: Int) -> some View {
        if l == 0 {
            BookCoverView(book: book)
        } else if l - 1 < pages.count {
            MacLeaf(item: pages[l - 1], book: book, pictures: pictures)
        } else {
            BookTheme.paper
        }
    }

    private func caption(_ book: BookRecord, pages: [PhotoItem], spread: Bool) -> some View {
        let text: String
        if pages.isEmpty {
            text = book.isShared ? "No pages" : "Drag pages from the list onto this book, or click Arrange."
        } else if leaf == 0 {
            text = (pages.count == 1 ? "1 page" : String(pages.count) + " pages") + " · press → to open"
        } else {
            let item = pages[min(leaf, pages.count) - 1]
            let details: String = item.details.caption()
            text = item.name + (details.isEmpty ? "" : " — " + details.replacingOccurrences(of: "\n\n", with: " · "))
        }
        return Text(text)
            .font(.system(.callout, design: .serif))
            .foregroundStyle(BookTheme.secondary)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 40)
            .frame(height: 44)
    }

    private func strip(_ book: BookRecord, pages: [PhotoItem]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button { go(to: 0) } label: {
                        BookCoverView(book: book).frame(width: 46, height: 60)
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(BookTheme.accent, lineWidth: leaf == 0 ? 2 : 0))
                    }
                    .buttonStyle(.plain)
                    .id(0)
                    ForEach(Array(pages.enumerated()), id: \.element.id) { i, item in
                        Button { go(to: i + 1) } label: {
                            StripThumb(item: item)
                                .overlay(RoundedRectangle(cornerRadius: 3).stroke(BookTheme.accent, lineWidth: leaf == i + 1 ? 2 : 0))
                        }
                        .buttonStyle(.plain)
                        .help(item.name)
                        .id(i + 1)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
            .frame(height: 84)
            .background(Color.black.opacity(0.25))
            .onChange(of: leaf) { l in withAnimation { proxy.scrollTo(l, anchor: .center) } }
        }
    }

    private func go(to l: Int) {
        forward = l >= leaf
        withAnimation(.easeInOut(duration: 0.28)) { leaf = l }
    }

    private func turn(_ direction: Int, pages: [PhotoItem], spread: Bool) {
        let step: Int = spread && leaf > 0 ? 2 : 1
        var next: Int = leaf + direction * step
        if spread {
            if direction > 0 && leaf == 0 { next = 1 }
            next = spreadStart(max(0, next))
        }
        next = max(0, min(pages.count, next))
        guard next != leaf else { return }
        go(to: next)
    }
}

/// One page on its leaf, as the book's layout says.
private struct MacLeaf: View {
    @ObservedObject var item: PhotoItem
    let book: BookRecord
    @ObservedObject var pictures: BookPictures

    var body: some View {
        GeometryReader { g in
            let margin: CGFloat = book.layout == .bookPage ? g.size.width * CGFloat(book.marginFraction) : g.size.width * 0.04
            ZStack {
                BookTheme.paper
                Group {
                    if let image = pictures.picture(item, print: book.layout == .print) {
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                    } else if let t = item.thumbnail {
                        Image(decorative: t, scale: 1).resizable().scaledToFit()
                            .rotationEffect(.degrees(item.isReceived ? 0 : Double(item.rotation) * 90))
                            .opacity(0.6)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .padding(margin)
            }
        }
        .id(pictures.arrived)
    }
}

private struct StripThumb: View {
    @ObservedObject var item: PhotoItem

    var body: some View {
        ZStack {
            BookTheme.paper
            if let t = item.thumbnail {
                Image(decorative: t, scale: 1).resizable().scaledToFit()
                    .rotationEffect(.degrees(item.isReceived ? 0 : Double(item.rotation) * 90))
            }
        }
        .frame(width: 46, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}

/// Left and right arrow keys turn the pages while a book is open.
private struct KeyTurner: NSViewRepresentable {
    let onTurn: (Int) -> Void

    func makeNSView(context: Context) -> KeyView {
        let v = KeyView()
        v.onTurn = onTurn
        return v
    }

    func updateNSView(_ v: KeyView, context: Context) { v.onTurn = onTurn }

    final class KeyView: NSView {
        var onTurn: ((Int) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, self.window?.isKeyWindow == true, self.window?.attachedSheet == nil,
                      !(self.window?.firstResponder is NSTextView) else { return e }
                switch e.keyCode {
                case 123: self.onTurn?(-1); return nil      // left arrow
                case 124: self.onTurn?(1); return nil       // right arrow
                default: return e
                }
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

// MARK: arranging

/// The book's pages to drag into order, and All Pages to add from.
struct MacArrangeView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let bookID: UUID
    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 130), spacing: 14)]

    var body: some View {
        let book: BookRecord? = model.book(bookID)
        let pages: [PhotoItem] = book.map { model.shownPages(of: $0) } ?? []
        VStack(spacing: 0) {
            HStack {
                Text("Arrange “" + (book?.title ?? "") + "”").font(.title3.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
            HStack(spacing: 0) {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(Array(pages.enumerated()), id: \.element.id) { i, item in
                            ArrangeTile(item: item, number: i + 1, isCover: book?.coverID == item.id)
                                .draggable(item.id.uuidString)
                                .dropDestination(for: String.self) { texts, _ in
                                    guard let s = texts.first, let id = UUID(uuidString: s) else { return false }
                                    if book?.pages.contains(id) == true { model.movePage(id, in: bookID, to: i) }
                                    else { model.addPages([id], to: bookID, at: i) }
                                    return true
                                }
                                .contextMenu {
                                    Button("Use as Cover") { model.updateBook(bookID) { $0.coverPage = item.id } }
                                    Button("Take Out of Book") { model.takeOut(item.id, from: bookID) }
                                }
                        }
                    }
                    .padding(16)
                    if pages.isEmpty {
                        Text("Drag pages here from the right, or click their +.").foregroundStyle(.secondary).padding(40)
                    }
                }
                .frame(minWidth: 420)
                .dropDestination(for: String.self) { texts, _ in
                    let ids: [UUID] = texts.compactMap { UUID(uuidString: $0) }
                    let new: [UUID] = ids.filter { id in book?.pages.contains(id) != true }
                    if !new.isEmpty { model.addPages(new, to: bookID) }
                    return !new.isEmpty
                }
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    Text("All Pages").font(.headline).padding(12)
                    List(model.items.filter { !$0.hidden || model.hiddenUnlocked }) { item in
                        HStack {
                            StripThumb(item: item).frame(width: 34, height: 44).scaleEffect(0.74)
                            Text(item.name).lineLimit(2)
                            Spacer()
                            if book?.pages.contains(item.id) == true {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            } else {
                                Button { model.addPages([item.id], to: bookID) } label: { Image(systemName: "plus.circle") }
                                    .buttonStyle(.borderless)
                                    .help("Add to the book")
                            }
                        }
                        .draggable(item.id.uuidString)
                    }
                }
                .frame(width: 260)
            }
            Text("Drag pages to change their order. Right-click a page to make it the cover or take it out; it stays in All Pages.")
                .font(.caption).foregroundStyle(.secondary).padding(10)
        }
        .frame(width: 860, height: 600)
    }
}

private struct ArrangeTile: View {
    @ObservedObject var item: PhotoItem
    let number: Int
    let isCover: Bool

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topLeading) {
                ZStack {
                    Color.white
                    if let t = item.thumbnail {
                        Image(decorative: t, scale: 1).resizable().scaledToFit()
                            .rotationEffect(.degrees(item.isReceived ? 0 : Double(item.rotation) * 90))
                    }
                }
                .frame(width: 100, height: 128)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                Text(String(number)).font(.caption2.bold()).padding(4).background(.thinMaterial, in: Circle()).padding(4)
            }
            Text(isCover ? "Cover" : item.name).font(.caption).lineLimit(1).frame(width: 104)
                .foregroundStyle(isCover ? Color.accentColor : .primary)
        }
    }
}

// MARK: cover & pages

struct MacBookSettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let bookID: UUID

    var body: some View {
        if let book = model.book(bookID) {
            HStack(alignment: .top, spacing: 24) {
                BookCoverView(book: book)
                    .frame(width: 200)
                    .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                VStack(alignment: .leading, spacing: 14) {
                    Text("Cover & Pages").font(.title2.bold())
                    Form {
                        TextField("Title", text: binding(\.title))
                        TextField("Subtitle (optional)", text: binding(\.subtitle))
                        LabeledContent("Cloth") {
                            HStack(spacing: 6) {
                                ForEach(BookCloth.allCases) { c in
                                    Button { model.updateBook(bookID) { $0.cloth = c } } label: {
                                        Circle().fill(c.color).frame(width: 22, height: 22)
                                            .overlay(Circle().stroke(Color.primary, lineWidth: book.cloth == c ? 2 : 0).padding(-3))
                                    }
                                    .buttonStyle(.plain)
                                    .help(c.title)
                                }
                            }
                        }
                        Picker("Cover page", selection: Binding(get: { book.coverID }, set: { id in model.updateBook(bookID) { $0.coverPage = id } })) {
                            ForEach(model.shownPages(of: book), id: \.id) { item in Text(item.name).tag(Optional(item.id)) }
                        }
                        .disabled(book.pages.isEmpty)
                        Picker("Pages", selection: binding(\.layout)) {
                            ForEach(BookLayout.allCases) { l in Text(l.title).tag(l) }
                        }
                        .pickerStyle(.segmented)
                        if book.layout == .bookPage {
                            Picker("Page size", selection: Binding(get: { sizeLabel(book) }, set: { label in
                                if let s = BookRecord.pageSizes.first(where: { $0.label == label }) {
                                    model.updateBook(bookID) { $0.pageWidth = s.w; $0.pageHeight = s.h }
                                }
                            })) {
                                ForEach(BookRecord.pageSizes, id: \.label) { s in Text(s.label).tag(s.label) }
                            }
                            Stepper("Margin: " + String(format: "%.2f", book.margin) + " in", value: binding(\.margin), in: 0...2, step: 0.25)
                        }
                    }
                    .formStyle(.grouped)
                    HStack {
                        Button("Delete Book…", role: .destructive) { model.removingBook = bookID; dismiss() }
                        Spacer()
                        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                    }
                }
                .frame(width: 400)
            }
            .padding(24)
        }
    }

    private func binding<T>(_ path: WritableKeyPath<BookRecord, T>) -> Binding<T> {
        Binding(get: { (model.book(bookID) ?? BookRecord())[keyPath: path] }, set: { v in model.updateBook(bookID) { $0[keyPath: path] = v } })
    }

    private func sizeLabel(_ b: BookRecord) -> String {
        BookRecord.pageSizes.first { $0.w == b.pageWidth && $0.h == b.pageHeight }?.label ?? BookRecord.pageSizes[0].label
    }
}

// MARK: a book file, ready

struct ReadyBookFileSheet: View {
    @Environment(\.dismiss) private var dismiss
    let file: ReadyBookFile

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("“" + file.url.deletingPathExtension().lastPathComponent + "” is ready", systemImage: "book.closed")
                .font(.title3.bold())
            Text(file.forOthers
                 ? "It holds the finished pictures, signed with the artist's name. Your original photos and notes stay here."
                 : "It holds the original photos and edits, so the pages stay editable on your other devices. Open it there in Clean Page.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                ShareLink(item: file.url) { Label("Share…", systemImage: "square.and.arrow.up") }
                Button("Save to a Folder…") { save() }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.url.lastPathComponent
        panel.allowedContentTypes = [UTType(filenameExtension: BookFile.fileExtension) ?? .data]
        guard panel.runModal() == .OK, let target = panel.url else { return }
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.copyItem(at: file.url, to: target)
            NSWorkspace.shared.activateFileViewerSelecting([target])
        } catch {
            ProblemLog.note("Couldn't save a book file", error)
        }
    }
}

// MARK: questions and results

/// The questions and results of opening a book file, and the "working on it" card.
struct BookAlerts: ViewModifier {
    @EnvironmentObject var model: AppModel

    func body(content: Content) -> some View {
        content
            .alert(alertTitle, isPresented: Binding(get: { model.bookAlert != nil }, set: { if !$0 { model.bookAlert = nil } }),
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
            .sheet(item: $model.readyBookFile) { file in ReadyBookFileSheet(file: file) }
            .confirmationDialog(removeTitle, isPresented: Binding(get: { model.removingBook != nil }, set: { if !$0 { model.removingBook = nil } }),
                                titleVisibility: .visible) {
                Button(model.book(model.removingBook)?.isShared == true ? "Remove Book" : "Delete Book", role: .destructive) {
                    if let id = model.removingBook {
                        if model.openBook == id { model.openBook = nil }
                        model.deleteBook(id)
                    }
                    model.removingBook = nil
                }
            } message: {
                Text(model.book(model.removingBook)?.isShared == true
                     ? "It goes from this Mac. Whoever shared it can send it again."
                     : "The book goes; its pages stay in the list.")
            }
            .overlay {
                if let busy = model.bookBusy {
                    ProgressView(busy)
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
    }

    private var removeTitle: String {
        let b = model.book(model.removingBook)
        let title: String = (b?.title.isEmpty ?? true) ? "Untitled" : b!.title
        return (b?.isShared == true ? "Remove “" : "Delete “") + title + "”?"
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
            let device: String = imp.manifest.device ?? "device"
            let there: String = device == "Mac" ? "other Mac" : device
            return "“" + imp.title + "” was changed on this Mac and on the " + there + " since it was last sent."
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

// MARK: the build check's screenshots

extension AppModel {
    /// `-CPMacDemo book|spread|arrange|settings|shared|sharedbook|feedback`: sample pages (from the welcome picture) and
    /// two sample books, opened the way the build check photographs them. Only the GitHub build check uses it.
    func macDemo() {
        guard let screen = UserDefaults.standard.string(forKey: "CPMacDemo"),
              let sample = Bundle.main.url(forResource: "welcome-before", withExtension: "jpg") else { return }
        NSApp.windows.first?.setFrame(NSRect(x: 40, y: 40, width: 1440, height: 900), display: true)
        if items.isEmpty {
            for (name, media) in [("Heart Energies", "Colored pencil"), ("Second Drawing", "Ink"), ("Garden Study", "Graphite")] {
                let id = UUID()
                guard let file = ProjectStore.shared.copyOriginal(from: sample, for: id) else { continue }
                let item = PhotoItem(id: id, imported: sample, originalFileName: file)
                item.name = name
                item.details.media = media
                item.details.dateMade = "Dec 14, 2026"
                ProjectStore.shared.save(item.record)
                watch(item)
                items.append(item)
                loadThumbnail(item)
            }
        }
        guard items.count >= 3 else { return }
        var a = BookRecord()
        a.title = "Spring Studies"
        a.subtitle = "Drawings from the garden"
        a.pages = items.map(\.id)
        var b = BookRecord()
        b.title = "Portfolio 2026"
        b.cloth = .oxblood
        b.layout = .bookPage
        b.pages = [items[1].id, items[2].id]
        books = [a, b]
        switch screen {
        case "book": openBook = a.id
        case "spread": demoLeaf = 1; openBook = a.id
        case "arrange": demoSheet = "arrange"; openBook = a.id
        case "settings": demoSheet = "settings"; openBook = b.id
        case "feedback": selection = items.first?.id; feedbackFor = FeedbackTarget(page: items.first?.id)
        case "shared", "sharedbook":
            // as if Sam (made up; never the owner's details: build logs are public) had sent "Portfolio 2026"
            let d = UserDefaults.standard
            let realID = Library.id, realProfile = ArtistProfile.current
            d.set(UUID().uuidString, forKey: "libraryID")
            ArtistProfile.current = ArtistProfile(name: "Sam Rivera", link: "instagram.com/samdraws", email: "")
            makeBookFile(b.id, forOthers: true) { url, _ in
                guard let url else { return }
                self.books.removeAll { $0.id == b.id }
                self.openBookFile(url)
                if screen == "sharedbook" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.bookAlert = nil; self.openBook = b.id; self.demoLeaf = 1 }
                }
            }
            d.set(realID.uuidString, forKey: "libraryID")
            ArtistProfile.current = realProfile
        default: break
        }
    }
}
