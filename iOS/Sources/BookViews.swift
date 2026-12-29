import SwiftUI
import UIKit

// Books on the iPhone (user, Dec 19): the Books grid above All Pages, the cover, and the book itself: a big page
// that turns like paper, with the book's pages in a strip below to jump around; turned sideways, the book opens to
// a two-page spread; Show is the same book with nothing else on screen, for showing someone in person.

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

// MARK: the cover

/// A book's cover: its cloth, a window with the cover page, and the title and subtitle (as much as fits). It fills
/// the width it's given, at the shape of the book's pages.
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
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: w * 0.015, bottomLeadingRadius: w * 0.015,
                                              bottomTrailingRadius: w * 0.045, topTrailingRadius: w * 0.045))
        }
        .aspectRatio(CGFloat(min(1.2, max(0.55, book.leafAspect))), contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(book.subtitle.isEmpty ? book.title : book.title + ", " + book.subtitle)
    }
}

/// The cover page, framed in white, as on a real cover.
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
                Image(uiImage: t).resizable().scaledToFit()
            } else {
                BookTheme.paper
            }
        }
        .frame(maxWidth: width, maxHeight: height)
        .border(BookTheme.paper, width: max(1, width * 0.04))
        .shadow(color: .black.opacity(0.35), radius: max(1, width * 0.02), y: 1)
    }
}

// MARK: the Books grid on the home screen

struct BooksSection: View {
    @EnvironmentObject var model: AppModel
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3)

    var body: some View {
        let shared: [BookRecord] = model.sharedBooks
        let yours: [BookRecord] = model.yourBooks
        VStack(alignment: .leading, spacing: 14) {
            header(shared.isEmpty ? "Books" : "Your Books", yours.count)
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(yours) { book in cover(book) }
                Button {
                    let id = model.newBook()
                    model.bookToSetUp = id
                    model.openBook = id
                } label: {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Theme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .aspectRatio(0.8, contentMode: .fit)
                        .overlay {
                            VStack(spacing: 6) {
                                Image(systemName: "plus").font(.title2.weight(.semibold))
                                Text("New Book").font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(Theme.accent)
                        }
                }
                .buttonStyle(.plain)
            }
            if !shared.isEmpty {
                // books other people sent: view-only (Make a Copy to change one)
                header("Shared With You", shared.count).padding(.top, 10)
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(shared) { book in cover(book) }
                }
            }
        }
    }

    private func header(_ title: String, _ count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(.largeTitle.bold())
            Text(String(count)).font(.title2).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func cover(_ book: BookRecord) -> some View {
        Button {
            model.openBook = book.id
        } label: {
            VStack(spacing: 5) {
                BookCoverView(book: book)
                    .shadow(color: .black.opacity(0.25), radius: 5, y: 3)
                Text(caption(book)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(caption(book))
    }

    private func caption(_ b: BookRecord) -> String {
        let n = model.shownPages(of: b).count
        let pages: String = n == 1 ? "1 page" : String(n) + " pages"
        guard let from = b.from, !from.name.isEmpty else { return pages }
        return from.name
    }
}

// MARK: the book

/// One leaf of a book as it turns.
enum Leaf: Hashable {
    case cover, inside, endpaper, page(UUID)
}

/// The book on screen. Turned sideways, it shows two pages at once.
struct BookScreen: View {
    @EnvironmentObject var model: AppModel
    @State private var index = 0              // which leaf, counting the cover as 0
    @State private var showArrange = false
    @State private var showSettings = false
    @State private var showing = false        // Show mode
    @State private var askSend = false        // To My Other Devices / To Someone Else
    @State private var askRemove = false      // removing someone's shared book

    var body: some View {
        Group {
            if let id = model.openBook, let book = model.book(id) {
                BookReader(bookID: id, book: book, show: false, index: $index,
                           onClose: { close() }, onArrange: { showArrange = true },
                           onSettings: { showSettings = true }, onShow: { showing = true },
                           onSend: { askSend = true }, onCopy: { makeCopy(id) }, onRemove: { askRemove = true })
                    .modifier(SendAndRemoveDialogs(book: book, askSend: $askSend, askRemove: $askRemove, onRemoved: { close() }))
                    .background {
                        Color.clear.fullScreenCover(isPresented: $showArrange) {
                            ArrangeBookView(bookID: id).environmentObject(model)
                        }
                    }
                    .sheet(isPresented: $showSettings) {
                        BookSettingsView(bookID: id, onDelete: { close() }).environmentObject(model)
                    }
                    .fullScreenCover(isPresented: $showing) {
                        ShowBookView(bookID: id, start: index).environmentObject(model)
                    }
                    .onAppear {
                        if model.bookToSetUp == id {          // a new book: name it first
                            model.bookToSetUp = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showSettings = true }
                        }
                        if let screen = model.bookStartScreen {   // the build check's screenshots
                            model.bookStartScreen = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                                switch screen {
                                case "page": index = 1
                                case "arrange": showArrange = true
                                case "cover": showSettings = true
                                case "show": index = 1; showing = true
                                case "spread":
                                    index = 1
                                    for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                                        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
                                    }
                                default: break
                                }
                            }
                        }
                    }
            } else {
                BookTheme.backdrop.ignoresSafeArea()
            }
        }
        .modifier(BookTransferAlerts(active: true))
        .onAppear { OrientationLock.allowLandscape(true) }
        .onDisappear { OrientationLock.allowLandscape(false) }
    }

    private func close() {
        BookFeel.shared.play(.close)
        model.openBook = nil
    }

    /// Someone's shared book, copied into Your Books to make a version of your own.
    private func makeCopy(_ id: UUID) {
        guard let copy = model.copyBook(id) else { return }
        BookFeel.shared.play(.snap)
        index = 0
        model.openBook = copy
        model.bookAlert = .done(title: "Copy Made", message: "The copy is in Your Books. Rearrange it, retitle it or add your own pages; the original stays as it was sent.", undo: nil)
    }
}

/// Send (to your other devices or to someone else) and, for someone's shared book, Remove.
private struct SendAndRemoveDialogs: ViewModifier {
    @EnvironmentObject var model: AppModel
    let book: BookRecord
    @Binding var askSend: Bool
    @Binding var askRemove: Bool
    let onRemoved: () -> Void

    private var title: String { book.title.isEmpty ? "Untitled" : book.title }

    private var removeMessage: String {
        let here: String = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let sender: String = book.from?.name ?? ""
        return "It goes from this " + here + ". " + (sender.isEmpty ? "The sender" : sender) + " can send it again."
    }

    func body(content: Content) -> some View {
        let id: UUID = book.id
        content
            .confirmationDialog("Send “" + title + "”", isPresented: $askSend, titleVisibility: .visible) {
                Button("To My Other Devices") { model.sendBook(id, forOthers: false) }
                Button("To Someone Else") { model.sendBook(id, forOthers: true) }
            } message: {
                Text("To your other devices, the book keeps the original photos and edits, so its pages stay editable there. To someone else, it holds only the finished pictures, signed with the artist's name. Your notes stay here.")
            }
            .confirmationDialog("Remove “" + title + "”?", isPresented: $askRemove, titleVisibility: .visible) {
                Button("Remove Book", role: .destructive) { model.deleteBook(id); onRemoved() }
            } message: {
                Text(removeMessage)
            }
    }
}

/// Show mode: the book and the pages' details, nothing else, for handing the phone to someone.
struct ShowBookView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let bookID: UUID
    @State var index: Int

    init(bookID: UUID, start: Int) {
        self.bookID = bookID
        _index = State(initialValue: start)
    }

    var body: some View {
        if let book = model.book(bookID) {
            BookReader(bookID: bookID, book: book, show: true, index: $index, onClose: { dismiss() },
                       onArrange: {}, onSettings: {}, onShow: {}, onSend: {}, onCopy: {}, onRemove: {})
        }
    }
}

/// The book's page area, its caption, and (outside Show mode) the strip of pages and the tools.
private struct BookReader: View {
    @EnvironmentObject var model: AppModel
    let bookID: UUID
    let book: BookRecord
    let show: Bool
    @Binding var index: Int
    let onClose: () -> Void
    let onArrange: () -> Void
    let onSettings: () -> Void
    let onShow: () -> Void
    let onSend: () -> Void
    let onCopy: () -> Void
    let onRemove: () -> Void

    var body: some View {
        GeometryReader { geo in
            let landscape: Bool = geo.size.width > geo.size.height
            let pages: [PhotoItem] = model.shownPages(of: book)
            ZStack {
                (show ? Color.black : BookTheme.backdrop).ignoresSafeArea()
                if landscape {
                    spread(pages: pages, size: geo.size)
                } else {
                    portrait(pages: pages)
                }
            }
        }
        .foregroundStyle(BookTheme.text)
        .tint(BookTheme.accent)
        .environment(\.colorScheme, .dark)
        .statusBarHidden(show)
    }

    // MARK: portrait: one page at a time

    private func portrait(pages: [PhotoItem]) -> some View {
        let leaves: [Leaf] = [.cover] + pages.map { Leaf.page($0.id) }
        let current: Int = min(index, leaves.count - 1)
        return VStack(spacing: 0) {
            topBar
            Spacer(minLength: 8)
            BookPager(model: model, bookID: bookID, leaves: leaves, spread: false, index: Binding(
                get: { min(index, leaves.count - 1) }, set: { index = $0 }))
                .aspectRatio(CGFloat(book.leafAspect), contentMode: .fit)
                .shadow(color: .black.opacity(0.55), radius: 18, y: 10)
                .padding(.horizontal, show ? 12 : 26)
                .id(book.leafAspect)
            Spacer(minLength: 8)
            caption(leaves: leaves, current: current, pages: pages)
            if pages.isEmpty && !show && !book.isShared {
                Button(action: onArrange) {
                    Label("Add Pages", systemImage: "plus")
                        .font(.headline)
                        .padding(.horizontal, 22).frame(height: 46)
                        .background(BookTheme.accent, in: Capsule())
                        .foregroundStyle(Color.black)
                }
                .padding(.top, 14)
            }
            if show {
                dots(count: leaves.count, current: current).padding(.vertical, 18)
            } else if !pages.isEmpty {
                PageStripView(bookID: bookID, leaves: leaves, index: $index).padding(.top, 10)
            }
            if !show { tools }
        }
    }

    // MARK: sideways: two pages, like an open book

    private func spread(pages: [PhotoItem], size: CGSize) -> some View {
        var leaves: [Leaf] = [.inside, .cover, .endpaper] + pages.map { Leaf.page($0.id) }
        if leaves.count % 2 == 1 { leaves.append(.endpaper) }
        // the same place in the book as the upright view: the cover, or a page
        let target: Int = index == 0 ? 1 : index + 2
        return ZStack(alignment: .topLeading) {
            BookPager(model: model, bookID: bookID, leaves: leaves, spread: true, index: Binding(
                get: { min(target, leaves.count - 1) },
                set: { v in index = v <= 2 ? 0 : v - 2 }))
                .aspectRatio(CGFloat(book.leafAspect * 2), contentMode: .fit)
                .padding(10)
                .background(book.cloth.color, in: RoundedRectangle(cornerRadius: 6))
                .shadow(color: .black.opacity(0.55), radius: 18, y: 10)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(book.leafAspect)
            Button(action: onClose) {
                Label(show ? "Done" : "Books", systemImage: show ? "xmark" : "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(BookTheme.chip, in: Capsule())
            }
            .padding(.leading, 8)
        }
    }

    // MARK: pieces

    private var topBar: some View {
        HStack {
            Button(action: onClose) {
                HStack(spacing: 3) {
                    Image(systemName: show ? "xmark" : "chevron.left").fontWeight(.semibold)
                    Text(show ? "Done" : "Books")
                }
                .padding(.horizontal, 12).frame(height: 40)
                .background(BookTheme.chip, in: Capsule())
            }
            Spacer()
            if !show && book.isShared {
                Button("Make a Copy", action: onCopy)
                    .padding(.horizontal, 14).frame(height: 40)
                    .background(BookTheme.chip, in: Capsule())
            } else if !show {
                Button(action: onSend) {
                    Image(systemName: "square.and.arrow.up").fontWeight(.semibold)
                        .frame(width: 40, height: 40)
                        .background(BookTheme.chip, in: Circle())
                }
                .accessibilityLabel("Send Book")
                Button("Arrange", action: onArrange)
                    .padding(.horizontal, 16).frame(height: 40)
                    .background(BookTheme.chip, in: Capsule())
            }
        }
        .overlay {
            if !show {
                VStack(spacing: 0) {
                    Text(book.title.isEmpty ? "Untitled" : book.title)
                        .font(.system(.headline, design: .serif).weight(.regular)).lineLimit(1)
                    if !book.subtitle.isEmpty {
                        Text(book.subtitle).font(.caption).foregroundStyle(BookTheme.secondary).lineLimit(1)
                    }
                }
                .padding(.horizontal, book.isShared ? 130 : 150)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .tint(BookTheme.accent)
        .foregroundStyle(BookTheme.accent)
    }

    @ViewBuilder
    private func caption(leaves: [Leaf], current: Int, pages: [PhotoItem]) -> some View {
        VStack(spacing: 3) {
            if case .page(let id) = leaves[current], let item = model.pageItem(id) {
                Text(item.name).font(.system(.title3, design: .serif)).lineLimit(1)
                let about: String = [item.details.media, item.details.dateMade]
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
                let place: String = "page " + String(current) + " of " + String(pages.count)
                Text(about.isEmpty ? place : about + " · " + place)
                    .font(.footnote).foregroundStyle(BookTheme.secondary).lineLimit(1)
                if show && !item.details.about.isEmpty {
                    Text(item.details.about).font(.subheadline).foregroundStyle(BookTheme.text.opacity(0.85))
                        .lineLimit(3).multilineTextAlignment(.center).padding(.top, 5)
                }
            } else {
                Text(pages.isEmpty ? "No pages yet" : "Cover")
                    .font(.system(.title3, design: .serif)).lineLimit(1)
                Text(coverLine(pages.count))
                    .font(.footnote).foregroundStyle(BookTheme.secondary)
            }
        }
        .padding(.horizontal, 24)
        .frame(minHeight: 50)
    }

    /// Under the cover: who it's from (a shared book), how many pages, and how to open it.
    private func coverLine(_ count: Int) -> String {
        if count == 0 { return book.isShared ? "No pages" : "Add pages from All Pages, in any order." }
        let pages: String = count == 1 ? "1 page" : String(count) + " pages"
        guard let from = book.from else { return pages + " · swipe to open" }
        let who: String = from.name.isEmpty ? "someone" : from.name
        return "From " + who + " · " + pages + " · swipe to open"
    }

    private func dots(count: Int, current: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<min(count, 30), id: \.self) { i in
                Capsule()
                    .fill(i == current ? BookTheme.accent : Color.white.opacity(0.28))
                    .frame(width: i == current ? 16 : 6, height: 6)
            }
        }
        .accessibilityHidden(true)
    }

    private var tools: some View {
        HStack {
            toolButton("Show", "rectangle.on.rectangle", action: onShow)
            if book.isShared {
                toolButton("Make a Copy", "plus.square.on.square", action: onCopy)
                toolButton("Remove", "trash", action: onRemove)
            } else {
                toolButton("Cover & Pages", "book.closed", action: onSettings)
                toolButton("Arrange", "square.grid.2x2", action: onArrange)
                toolButton("Send", "square.and.arrow.up", action: onSend)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func toolButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 20))
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(BookTheme.accent)
        }
    }
}

/// The book's pages in a row under the big page: the one open is lifted, and a tap turns to any of them.
private struct PageStripView: View {
    @EnvironmentObject var model: AppModel
    let bookID: UUID
    let leaves: [Leaf]
    @Binding var index: Int

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(Array(leaves.enumerated()), id: \.offset) { i, leaf in
                        let on: Bool = i == index
                        Button {
                            if i != index { BookFeel.shared.play(.turn) }
                            index = i
                        } label: {
                            StripThumb(bookID: bookID, leaf: leaf)
                                .frame(width: on ? 54 : 42, height: on ? 72 : 56)
                                .shadow(color: .black.opacity(on ? 0.6 : 0.4), radius: on ? 8 : 3, y: on ? 6 : 2)
                                .overlay(Rectangle().strokeBorder(on ? BookTheme.accent : Color.clear, lineWidth: 2).padding(-4))
                                .offset(y: on ? -6 : 0)
                        }
                        .buttonStyle(.plain)
                        .id(i)
                        .accessibilityLabel(i == 0 ? "Cover" : "Page " + String(i))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: index)
            }
            .onChange(of: index) { _, i in withAnimation(.easeInOut(duration: 0.25)) { scroller.scrollTo(i, anchor: .center) } }
            .onAppear { scroller.scrollTo(index, anchor: .center) }
        }
        .frame(height: 100)
    }
}

private struct StripThumb: View {
    @EnvironmentObject var model: AppModel
    let bookID: UUID
    let leaf: Leaf

    var body: some View {
        switch leaf {
        case .page(let id):
            if let item = model.pageItem(id) { ThumbImage(item: item) } else { BookTheme.paper }
        default:
            if let b = model.book(bookID) { BookCoverView(book: b) } else { BookTheme.paper }
        }
    }
}

private struct ThumbImage: View {
    @ObservedObject var item: PhotoItem
    var body: some View {
        ZStack {
            BookTheme.paper
            if let t = item.thumbnail { Image(uiImage: t).resizable().scaledToFit() }
        }
    }
}

// MARK: a leaf

/// What one leaf shows: the cover, the inside of the cover, a plain endpaper, or a page in the book's layout.
struct LeafView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var pictures: BookPictures
    let bookID: UUID
    let leaf: Leaf

    var body: some View {
        if let book = model.book(bookID) {
            switch leaf {
            case .cover:
                BookCoverView(book: book)
            case .inside:
                book.cloth.color.overlay(Color.black.opacity(0.12))
            case .endpaper:
                Color(red: 0.96, green: 0.93, blue: 0.87)
            case .page(let id):
                if let item = model.pageItem(id) {
                    PageOnLeaf(item: item, book: book, pictures: pictures)
                } else {
                    BookTheme.paper
                }
            }
        } else {
            BookTheme.paper
        }
    }
}

private struct PageOnLeaf: View {
    @ObservedObject var item: PhotoItem
    let book: BookRecord
    @ObservedObject var pictures: BookPictures

    var body: some View {
        GeometryReader { g in
            let margin: CGFloat = book.layout == .bookPage ? g.size.width * CGFloat(book.marginFraction) : 0
            ZStack {
                Color.white
                if let image = pictures.picture(item, print: book.layout == .print) ?? item.thumbnail {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .shadow(color: .black.opacity(book.layout == .print ? 0.12 : 0), radius: 1)
                        .padding(margin)
                }
            }
        }
    }
}

// MARK: turning pages

/// UIKit's page curl, which turns pages like paper under the finger; in a spread, two pages share a spine.
struct BookPager: UIViewControllerRepresentable {
    let model: AppModel
    let bookID: UUID
    let leaves: [Leaf]
    let spread: Bool
    @Binding var index: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let spine: UIPageViewController.SpineLocation = spread ? .mid : .min
        let pvc = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal,
                                       options: [.spineLocation: NSNumber(value: spine.rawValue)])
        pvc.isDoubleSided = spread
        pvc.dataSource = context.coordinator
        pvc.delegate = context.coordinator
        pvc.view.backgroundColor = .clear
        context.coordinator.show(index, in: pvc, animated: false)
        return pvc
    }

    func updateUIViewController(_ pvc: UIPageViewController, context: Context) {
        let c = context.coordinator
        let leavesChanged = c.parent.leaves != leaves
        c.parent = self
        if leavesChanged {
            c.controllers.removeAll()
            c.show(index, in: pvc, animated: false)
        } else if c.firstShown(pvc) != c.first(of: index) {
            c.show(index, in: pvc, animated: true)
        }
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: BookPager
        var controllers: [Int: LeafController] = [:]

        init(_ parent: BookPager) { self.parent = parent }

        /// The first leaf of the view holding `i`: itself, or in a spread the left page of its pair.
        func first(of i: Int) -> Int { parent.spread ? i - i % 2 : i }

        func firstShown(_ pvc: UIPageViewController) -> Int? { (pvc.viewControllers?.first as? LeafController)?.index }

        func controller(_ i: Int) -> LeafController? {
            guard parent.leaves.indices.contains(i) else { return nil }
            if let c = controllers[i], c.leaf == parent.leaves[i] { return c }
            let c = LeafController(index: i, leaf: parent.leaves[i], bookID: parent.bookID, model: parent.model)
            controllers[i] = c
            return c
        }

        var turningByCode = false             // a turn asked for by a tap on the strip, not by a finger on the page

        func show(_ i: Int, in pvc: UIPageViewController, animated: Bool) {
            let start = first(of: i)
            let vcs: [UIViewController] = (parent.spread ? [start, start + 1] : [start]).compactMap { controller($0) }
            guard vcs.count == (parent.spread ? 2 : 1) else { return }
            let forward = (firstShown(pvc) ?? -1) < start
            let animate = animated && pvc.viewControllers?.isEmpty == false
            turningByCode = animate
            pvc.setViewControllers(vcs, direction: forward ? .forward : .reverse, animated: animate) { [weak self] _ in
                self?.turningByCode = false
            }
        }

        func pageViewController(_ pvc: UIPageViewController, viewControllerBefore vc: UIViewController) -> UIViewController? {
            guard let c = vc as? LeafController else { return nil }
            return controller(c.index - 1)
        }

        func pageViewController(_ pvc: UIPageViewController, viewControllerAfter vc: UIViewController) -> UIViewController? {
            guard let c = vc as? LeafController else { return nil }
            return controller(c.index + 1)
        }

        func pageViewController(_ pvc: UIPageViewController, willTransitionTo pending: [UIViewController]) {
            BookFeel.shared.play(.turn)
        }

        func pageViewController(_ pvc: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            guard completed, !turningByCode, let i = firstShown(pvc) else { return }
            let target = parent.spread ? i + 1 : i            // in a spread, its right-hand page stands for it
            DispatchQueue.main.async { self.parent.index = target }
        }

        func pageViewController(_ pvc: UIPageViewController, spineLocationFor orientation: UIInterfaceOrientation) -> UIPageViewController.SpineLocation {
            parent.spread ? .mid : .min
        }
    }
}

/// One leaf, hosted for the page curl. The leaf is the whole page, so it curls whole.
final class LeafController: UIHostingController<AnyView> {
    let index: Int
    let leaf: Leaf

    init(index: Int, leaf: Leaf, bookID: UUID, model: AppModel) {
        self.index = index
        self.leaf = leaf
        super.init(rootView: AnyView(LeafView(pictures: model.bookPictures, bookID: bookID, leaf: leaf).environmentObject(model)))
        view.backgroundColor = UIColor(red: 1, green: 0.992, blue: 0.973, alpha: 1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

// MARK: turning the phone sideways, in a book only

enum OrientationLock {
    static var landscapeAllowed = false

    static func allowLandscape(_ on: Bool) {
        landscapeAllowed = on
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            var vc: UIViewController? = scene.keyWindow?.rootViewController
            while let c = vc {
                c.setNeedsUpdateOfSupportedInterfaceOrientations()
                vc = c.presentedViewController
            }
            if !on { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in } }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        return OrientationLock.landscapeAllowed ? .allButUpsideDown : .portrait
    }
}
