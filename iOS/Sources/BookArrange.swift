import SwiftUI
import UniformTypeIdentifiers

// Putting books together (user, Dec 19): Arrange, where pages snap into place as they're dragged, added or taken
// out; the cover and page settings, with the cover shown large; and Add to Book, from a page or a selection.

// MARK: Arrange

struct ArrangeBookView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let bookID: UUID
    @State private var dragging: UUID?
    @State private var showSettings = false
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3)
    static let snap = Animation.spring(response: 0.28, dampingFraction: 0.66)

    var body: some View {
        let book = model.book(bookID) ?? BookRecord()
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(Array(book.pages.enumerated()), id: \.element) { i, id in
                        if let item = model.shownItem(id) {
                            ArrangeTile(item: item, number: i + 1, isCover: id == book.coverID)
                                .opacity(dragging == id ? 0.3 : 1)
                                .onDrag {
                                    dragging = id
                                    BookFeel.shared.play(.unsnap)
                                    return NSItemProvider(object: id.uuidString as NSString)
                                }
                                .onDrop(of: [.text], delegate: TileDrop(target: id, bookID: bookID, model: model, dragging: $dragging))
                                .contextMenu {
                                    Button { model.updateBook(bookID) { $0.coverPage = id } } label: {
                                        Label("Use as Cover", systemImage: "book.closed")
                                    }
                                    Button(role: .destructive) { takeOut(id) } label: {
                                        Label("Take Out of Book", systemImage: "minus.circle")
                                    }
                                }
                        }
                    }
                }
                .animation(Self.snap, value: book.pages)
                .padding(16)
                if book.pages.isEmpty {
                    Text("Tap pages below to put them in this book, or drag them up. Drag a page here to move it; drag it down to take it out.")
                        .font(.subheadline)
                        .foregroundStyle(BookTheme.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                        .padding(.top, 40)
                }
            }
            // a drop anywhere else ends the drag where it is (and an empty book takes its first page here)
            .onDrop(of: [.text], delegate: BackgroundDrop(bookID: bookID, model: model, dragging: $dragging))
            .safeAreaInset(edge: .bottom) { tray(book) }
            .background(BookTheme.backdrop.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cover…") { showSettings = true }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text("Arrange").font(.system(.headline, design: .serif).weight(.regular))
                        Text(book.title + " · " + (book.pages.count == 1 ? "1 page" : String(book.pages.count) + " pages"))
                            .font(.caption).foregroundStyle(BookTheme.secondary).lineLimit(1)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showSettings) {
                BookSettingsView(bookID: bookID, onDelete: { dismiss(); model.openBook = nil }).environmentObject(model)
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(BookTheme.accent)
    }

    /// All Pages, to put into the book or take out of it: a tick shows the ones already in.
    private func tray(_ book: BookRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("All Pages").font(.headline)
                Spacer()
                Text(dragging.map { book.pages.contains($0) } == true ? "Drop here to take it out" : "Tap to add or take out, or drag up")
                    .font(.caption).foregroundStyle(dragging.map { book.pages.contains($0) } == true ? BookTheme.accent : BookTheme.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(model.items.filter { !$0.hidden || model.hiddenUnlocked }.reversed()) { item in
                        let inBook: Bool = book.pages.contains(item.id)
                        Button {
                            if inBook { takeOut(item.id) } else { put(item.id) }
                        } label: {
                            TrayTile(item: item, inBook: inBook)
                        }
                        .buttonStyle(.plain)
                        .onDrag {
                            dragging = item.id
                            return NSItemProvider(object: item.id.uuidString as NSString)
                        }
                        .accessibilityLabel(item.name + (inBook ? ", in this book" : ""))
                        .accessibilityHint(inBook ? "Takes it out of the book" : "Puts it at the end of the book")
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .background(Color(red: 0.08, green: 0.07, blue: 0.06).ignoresSafeArea(edges: .bottom))
        .onDrop(of: [.text], delegate: TrayDrop(bookID: bookID, model: model, dragging: $dragging))
    }

    private func put(_ id: UUID) {
        withAnimation(Self.snap) { model.addPages([id], to: bookID) }
        BookFeel.shared.play(.snap)
    }

    private func takeOut(_ id: UUID) {
        withAnimation(Self.snap) { model.takeOut(id, from: bookID) }
        BookFeel.shared.play(.unsnap)
    }
}

private struct ArrangeTile: View {
    @ObservedObject var item: PhotoItem
    let number: Int
    let isCover: Bool

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                BookTheme.paper
                if let t = item.thumbnail { Image(uiImage: t).resizable().scaledToFit() }
            }
            .aspectRatio(0.75, contentMode: .fit)
            .shadow(color: .black.opacity(0.45), radius: 3, y: 2)
            HStack(spacing: 4) {
                Text(String(number)).font(.caption.monospacedDigit())
                if isCover { Text("· cover").font(.caption) }
            }
            .foregroundStyle(BookTheme.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page " + String(number) + ", " + item.name + (isCover ? ", cover" : ""))
    }
}

private struct TrayTile: View {
    @ObservedObject var item: PhotoItem
    let inBook: Bool

    var body: some View {
        ZStack {
            BookTheme.paper
            if let t = item.thumbnail { Image(uiImage: t).resizable().scaledToFit() }
        }
        .frame(width: 60, height: 80)
        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
        .overlay(alignment: .topTrailing) {
            Image(systemName: inBook ? "checkmark" : "plus")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(Color.black)
                .frame(width: 22, height: 22)
                .background(inBook ? Color(red: 0.56, green: 0.79, blue: 0.63) : BookTheme.accent, in: Circle())
                .offset(x: 7, y: -7)
        }
    }
}

/// Over another page: the dragged page takes its place and the others move up or down to make room. Let go and
/// it snaps in.
private struct TileDrop: DropDelegate {
    let target: UUID
    let bookID: UUID
    let model: AppModel
    @Binding var dragging: UUID?

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != target, let book = model.book(bookID), let to = book.pages.firstIndex(of: target) else { return }
        withAnimation(ArrangeBookView.snap) {
            if book.pages.contains(d) { model.movePage(d, in: bookID, to: to) } else { model.addPages([d], to: bookID, at: to) }
        }
        BookFeel.shared.play(.nudge)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        BookFeel.shared.play(.snap)
        return true
    }
}

/// Dropped on the book but not on a page: the page stays where it last moved to, or goes at the end.
private struct BackgroundDrop: DropDelegate {
    let bookID: UUID
    let model: AppModel
    @Binding var dragging: UUID?

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        if let d = dragging, model.book(bookID)?.pages.contains(d) == false {
            withAnimation(ArrangeBookView.snap) { model.addPages([d], to: bookID) }
        }
        dragging = nil
        BookFeel.shared.play(.snap)
        return true
    }
}

/// Dropped on All Pages: taken out of the book (it stays in All Pages).
private struct TrayDrop: DropDelegate {
    let bookID: UUID
    let model: AppModel
    @Binding var dragging: UUID?

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        guard let d = dragging else { return false }
        dragging = nil
        if model.book(bookID)?.pages.contains(d) == true {
            withAnimation(ArrangeBookView.snap) { model.takeOut(d, from: bookID) }
            BookFeel.shared.play(.unsnap)
        }
        return true
    }
}

// MARK: cover and pages

/// The book's cover, large, above its title, subtitle, cloth, cover page, and how its pages are laid out.
struct BookSettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let bookID: UUID
    let onDelete: () -> Void
    @State private var confirmDelete = false
    @AppStorage("bookSounds") private var sounds = true
    @FocusState private var titleFocused: Bool

    var body: some View {
        let book = model.book(bookID) ?? BookRecord()
        NavigationStack {
            VStack(spacing: 0) {
                BookCoverView(book: book)
                    .frame(width: 190)
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 6)
                    .padding(.vertical, 16)
                    .animation(.easeInOut(duration: 0.2), value: book)
                Form {
                    Section("Cover") {
                        TextField("Title", text: bind(\.title))
                            .focused($titleFocused)
                        TextField("Subtitle (optional)", text: bind(\.subtitle))
                        clothPicker(book)
                        if book.pages.count > 1 { coverPagePicker(book) }
                    }
                    Section {
                        Picker("Each page", selection: bind(\.layout)) {
                            ForEach(BookLayout.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        if book.layout == .bookPage {
                            Picker("Page size", selection: sizeBinding) {
                                ForEach(BookRecord.pageSizes.indices, id: \.self) { i in
                                    Text(BookRecord.pageSizes[i].label).tag(i)
                                }
                            }
                            Stepper(value: bind(\.margin), in: 0...2, step: 0.25) {
                                Text("Margin  " + String(format: "%g", book.margin) + " in")
                            }
                        }
                    } header: {
                        Text("Pages")
                    } footer: {
                        Text(layoutNote(book.layout))
                    }
                    Section {
                        Toggle("Book sounds", isOn: $sounds)
                    } footer: {
                        Text("A soft paper sound as pages snap into place and turn. The phone's silent switch turns them off too.")
                    }
                    Section {
                        Button("Delete Book…", role: .destructive) { confirmDelete = true }
                    } footer: {
                        Text("Deleting a book never deletes its pages: they stay in All Pages.")
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Cover & Pages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if book.title.trimmingCharacters(in: .whitespaces).isEmpty { model.updateBook(bookID) { $0.title = "Untitled" } }
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .confirmationDialog("Delete “" + book.title + "”?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Book", role: .destructive) {
                    model.deleteBook(bookID)
                    dismiss()
                    onDelete()
                }
            } message: {
                Text("Its pages stay in All Pages.")
            }
            .onAppear { if book.pages.isEmpty && book.title == "New Book" { titleFocused = true } }
        }
    }

    private func bind<T>(_ key: WritableKeyPath<BookRecord, T>) -> Binding<T> {
        Binding(get: { (model.book(bookID) ?? BookRecord())[keyPath: key] },
                set: { v in model.updateBook(bookID) { $0[keyPath: key] = v } })
    }

    private var sizeBinding: Binding<Int> {
        Binding(get: {
            let b = model.book(bookID) ?? BookRecord()
            return BookRecord.pageSizes.firstIndex { $0.w == b.pageWidth && $0.h == b.pageHeight } ?? 0
        }, set: { i in
            let s = BookRecord.pageSizes[i]
            model.updateBook(bookID) { $0.pageWidth = s.w; $0.pageHeight = s.h }
        })
    }

    private func layoutNote(_ l: BookLayout) -> String {
        switch l {
        case .cleaned: return "Each page's cleaned picture, as large as the book's page allows."
        case .print: return "Each page's print version, at the print size set for it under Print Size."
        case .bookPage: return "Every picture sits inside the same page size and margin, like a printed book. A PDF of the book would use this too."
        }
    }

    private func clothPicker(_ book: BookRecord) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(BookCloth.allCases) { c in
                    Button {
                        model.updateBook(bookID) { $0.cloth = c }
                    } label: {
                        Circle().fill(c.color)
                            .frame(width: 34, height: 34)
                            .overlay(Circle().strokeBorder(Color.primary, lineWidth: book.cloth == c ? 2.5 : 0).padding(-4))
                            .padding(4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.title + (book.cloth == c ? ", chosen" : ""))
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func coverPagePicker(_ book: BookRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cover page").font(.subheadline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(model.shownPages(of: book)) { item in
                        let on: Bool = item.id == book.coverID
                        Button {
                            model.updateBook(bookID) { $0.coverPage = item.id }
                        } label: {
                            TrayThumb(item: item)
                                .frame(width: 46, height: 61)
                                .overlay(Rectangle().strokeBorder(on ? Theme.accent : Color.clear, lineWidth: 2.5).padding(-4))
                                .padding(4)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.name + (on ? ", on the cover" : ""))
                    }
                }
            }
        }
    }
}

private struct TrayThumb: View {
    @ObservedObject var item: PhotoItem
    var body: some View {
        ZStack {
            Color.white
            if let t = item.thumbnail { Image(uiImage: t).resizable().scaledToFit() }
        }
        .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
    }
}

// MARK: Add to Book

/// A page (or several picked in the grid) into books, or out of them: a tick per book.
struct AddToBookSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let pageIDs: [UUID]
    @State private var naming = false
    @State private var newTitle = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.books) { book in
                        let all: Bool = pageIDs.allSatisfy { book.pages.contains($0) }
                        Button {
                            if all {
                                withAnimation { for id in pageIDs { model.takeOut(id, from: book.id) } }
                                BookFeel.shared.play(.unsnap)
                            } else {
                                withAnimation { model.addPages(pageIDs, to: book.id) }
                                BookFeel.shared.play(.snap)
                            }
                        } label: {
                            HStack(spacing: 14) {
                                BookCoverView(book: book).frame(width: 40)
                                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(book.title).foregroundStyle(.primary)
                                    Text(note(book)).font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: all ? "checkmark.circle.fill" : "circle")
                                    .font(.title2)
                                    .foregroundStyle(all ? Theme.accent : Color(.tertiaryLabel))
                            }
                        }
                        .accessibilityLabel(book.title + (all ? ", in this book" : ""))
                    }
                    Button {
                        newTitle = ""
                        naming = true
                    } label: {
                        Label("New Book…", systemImage: "plus")
                    }
                } footer: {
                    Text(pageIDs.count == 1 ? "A page can be in as many books as you like." : "Ticking a book puts all of these pages in it.")
                }
            }
            .navigationTitle(pageIDs.count == 1 ? "Add to Book" : "Add " + String(pageIDs.count) + " Pages to Book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
            .alert("New Book", isPresented: $naming) {
                TextField("Title", text: $newTitle)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    let id = model.newBook(with: pageIDs)
                    let t = newTitle.trimmingCharacters(in: .whitespaces)
                    model.updateBook(id) { $0.title = t.isEmpty ? "New Book" : t }
                    BookFeel.shared.play(.snap)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func note(_ book: BookRecord) -> String {
        if pageIDs.count == 1, let i = book.pages.firstIndex(of: pageIDs[0]) {
            return "Page " + String(i + 1) + " of " + String(book.pages.count)
        }
        return book.pages.count == 1 ? "1 page" : String(book.pages.count) + " pages"
    }
}
