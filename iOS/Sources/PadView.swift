import SwiftUI

/// iPad: pages in a sidebar, the picture in the middle, adjustments in an inspector on the right.
struct PadRootView: View {
    @EnvironmentObject var model: AppModel
    @State private var showInspector = true
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        GeometryReader { geo in
            split
                .onAppear { fit(geo.size.width) }
                .onChange(of: geo.size.width) { _, w in fit(w) }
        }
    }

    /// Portrait and narrow windows: the list folds away (its button brings it back) so the picture has room.
    private func fit(_ width: CGFloat) {
        columns = width < 1150 && !model.items.isEmpty ? .detailOnly : .all
    }

    private var split: some View {
        NavigationSplitView(columnVisibility: $columns) {
            PadSidebar()
        } detail: {
            if model.items.isEmpty {
                WelcomeView(inSheet: false)
            } else if let item = model.selectedItem {
                PadEditor(item: item, showInspector: $showInspector)
            } else {
                ContentUnavailableView("Choose a page", systemImage: "photo",
                                       description: Text("Pick one from the list, or take a new photo."))
            }
        }
        .onAppear {
            if model.selection == nil { model.selection = model.items.first { !$0.hidden }?.id }
        }
        // a book opens over everything; turned sideways (the iPad's usual way) it shows two pages at once
        .fullScreenCover(isPresented: Binding(get: { model.openBook != nil }, set: { if !$0 { model.openBook = nil } })) {
            BookScreen().environmentObject(model)
        }
    }
}

private struct PadSidebar: View {
    @EnvironmentObject var model: AppModel
    @State private var detailsFor: PhotoItem?
    @State private var addingToBook: [UUID]?

    var body: some View {
        List(selection: $model.selection) {
            Section {
                HStack(spacing: 8) {
                    Button { model.showCamera = true } label: {
                        Label("Take Photo", systemImage: "camera")
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.accent))
                    }
                    Button { model.showLibrary = true } label: {
                        Label("Library", systemImage: "photo")
                            .foregroundStyle(Theme.accent)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.lightAccent))
                    }
                }
                .buttonStyle(.plain)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .font(.subheadline.weight(.semibold))
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 8, trailing: 4))
            }
            // Books (Dec 21): your books, then books other people shared, above the pages
            Section(model.sharedBooks.isEmpty ? "Books" : "Your Books") {
                ForEach(model.yourBooks) { book in PadBookRow(book: book) }
                Button {
                    let id = model.newBook()
                    model.bookToSetUp = id
                    model.openBook = id
                } label: {
                    Label("New Book", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                }
            }
            if !model.sharedBooks.isEmpty {
                Section("Shared With You") {
                    ForEach(model.sharedBooks) { book in PadBookRow(book: book) }
                }
            }
            Section("All Pages") {
                ForEach(model.items.filter { !$0.hidden }) { item in
                    PadRow(item: item)
                        .tag(item.id)
                        .contextMenu { pageMenu(item) }
                }
            }
            // Hidden pages (Dec 29): a locked row until Face ID or the passcode opens it
            if model.items.contains(where: \.hidden) {
                Section("Hidden") {
                    if model.hiddenUnlocked {
                        ForEach(model.items.filter(\.hidden)) { item in
                            PadRow(item: item)
                                .tag(item.id)
                                .contextMenu { pageMenu(item) }
                        }
                        Button { model.closeHidden(lock: true) } label: {
                            Label("Lock Hidden", systemImage: "lock")
                                .font(.subheadline.weight(.semibold))
                        }
                    } else {
                        Button { model.openHidden() } label: {
                            HStack {
                                Label("Hidden", systemImage: "eye.slash")
                                Spacer()
                                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityLabel("Hidden pages, locked")
                        .accessibilityHint("Opens with Face ID or your passcode")
                    }
                }
            }
        }
        .alert("Page Hidden", isPresented: $model.hideReminder) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(AppModel.hideReminderText)
        }
        .navigationTitle("Pages")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ArtistProfileButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.showGuide = true } label: { Image(systemName: "questionmark.circle") }
                    .accessibilityLabel("How to use Clean Page")
            }
        }
        .sheet(isPresented: $model.showArtistProfile) { ArtistProfileView() }
        .sheet(item: $detailsFor) { item in
            PageDetailsView(item: item).environmentObject(model)
        }
        .sheet(isPresented: Binding(get: { addingToBook != nil }, set: { if !$0 { addingToBook = nil } })) {
            AddToBookSheet(pageIDs: addingToBook ?? []).environmentObject(model)
        }
    }

    @ViewBuilder private func pageMenu(_ item: PhotoItem) -> some View {
        Button { detailsFor = item } label: { Label("Name and Details…", systemImage: "pencil") }
        Button { addingToBook = [item.id] } label: { Label("Add to Book…", systemImage: "book.closed") }
        if item.hidden {
            Button { model.setHidden([item.id], false) } label: { Label("Unhide", systemImage: "eye") }
        } else {
            Button { model.setHidden([item.id], true) } label: { Label("Hide", systemImage: "eye.slash") }
        }
        Button { model.feedbackFor = FeedbackTarget(page: item.id) } label: {
            Label("Report a Problem…", systemImage: "exclamationmark.bubble")
        }
        Button(role: .destructive) { model.requestRemove([item.id]) } label: { Label("Remove", systemImage: "trash") }
    }
}

/// A book in the iPad's sidebar: a small cover, the title, and how many pages (or who shared it).
private struct PadBookRow: View {
    @EnvironmentObject var model: AppModel
    let book: BookRecord

    var body: some View {
        Button {
            BookFeel.shared.play(.turn)
            model.openBook = book.id
        } label: {
            let aspect: CGFloat = CGFloat(max(0.55, min(1.2, book.leafAspect)))
            let coverHeight: CGFloat = 44 / aspect
            HStack(spacing: 12) {
                BookCoverView(book: book)
                    .frame(width: 44, height: coverHeight)
                    .frame(width: 48, height: 62)
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title.isEmpty ? "Untitled" : book.title)
                        .font(.subheadline.weight(.semibold)).lineLimit(2)
                        .foregroundStyle(.primary)
                    Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if book.isShared {
                Button { if let id = model.copyBook(book.id) { model.openBook = id } } label: {
                    Label("Make a Copy", systemImage: "plus.square.on.square")
                }
                Button(role: .destructive) { model.deleteBook(book.id) } label: { Label("Remove Book", systemImage: "trash") }
            } else {
                Button { model.sendBook(book.id, forOthers: false) } label: {
                    Label("Send to My Other Devices…", systemImage: "laptopcomputer.and.iphone")
                }
                Button { model.sendBook(book.id, forOthers: true) } label: {
                    Label("Send to Someone Else…", systemImage: "square.and.arrow.up")
                }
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

private struct PadRow: View {
    @ObservedObject var item: PhotoItem

    var body: some View {
        HStack(spacing: 12) {
            Color.white
                .frame(width: 44, height: 56)
                .overlay {
                    if let t = item.thumbnail { Image(uiImage: t).resizable().scaledToFit() }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.black.opacity(0.1), lineWidth: 0.5))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(item.dateLabel).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct PadEditor: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: PhotoItem
    @Binding var showInspector: Bool
    @State private var width: CGFloat = 1000

    var body: some View {
        VStack(spacing: 0) {
            PreviewArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w } })
            HStack {
                Text(model.viewMode == .print ? model.printSummary : "Pinch to zoom · double-tap to look closer")
                Spacer()
                Text("Saved automatically")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $model.viewMode) {
                    ForEach(ViewMode.allCases) { Text(width < 640 ? $0.shortTitle : $0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 520)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { model.feedbackFor = FeedbackTarget(page: item.id) } label: { Image(systemName: "exclamationmark.bubble") }
                    .accessibilityLabel("Report a problem with this page")
                Button { model.rotateSelected() } label: { Image(systemName: "rotate.left") }
                    .accessibilityLabel("Rotate left a quarter turn")
                    .disabled(!model.hasSession)
                Button { model.showShare = true } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    .labelStyle(.titleAndIcon)
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.hasSession)
                Button { showInspector.toggle() } label: { Image(systemName: "sidebar.right") }
                    .accessibilityLabel(showInspector ? "Hide adjustments" : "Show adjustments")
            }
        }
        .inspector(isPresented: $showInspector) {
            PadInspector(item: item, showCorners: $model.showCorners)
                .inspectorColumnWidth(min: 320, ideal: 350, max: 420)
        }
        .sheet(isPresented: $model.showShare) {
            ShareView().environmentObject(model)
        }
        .fullScreenCover(isPresented: $model.showCorners) {
            CornersView().environmentObject(model)
        }
    }
}

private struct PadInspector: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: PhotoItem
    @Binding var showCorners: Bool

    var body: some View {
        Form {
            Section("Name") {
                TextField("Name for the saved pictures", text: $item.name)
            }
            Section {
                TextField("Date or year made", text: $item.details.dateMade)
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Media", text: $item.details.media)
                    MediaSuggestions(typed: item.details.media, used: model.usedMedia) { item.details.media = $0 }
                }
                TextField("Description", text: $item.details.about, axis: .vertical)
                    .lineLimit(2...8)
            } header: {
                Text("About the piece")
            }
            Section {
                TextField("Notes", text: $item.details.notes, axis: .vertical)
                    .lineLimit(2...8)
            } header: {
                Text("Notes")
            } footer: {
                Text("Name, date, media and description are added to the pictures you save and share. Notes stay in Clean Page.")
            }
            Section("Framing") {
                FramingControls(item: item)
                HStack {
                    Text("Page corners")
                    Spacer()
                    Button("Adjust…") { model.showCorners = true }.disabled(!model.hasSession)
                }
            }
            Section("Color") {
                ColorControls(item: item)
            }
            Section("Print size") {
                PrintControls(item: item)
            }
            Section {
                HStack(spacing: 10) {
                    Button("Reset") { model.resetSettings() }
                        .frame(maxWidth: .infinity)
                    if model.items.count > 1 {
                        Button("Apply to All") { model.applyToAll() }
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Button(role: .destructive) { model.requestRemove([item.id]) } label: {
                    Label("Remove Page…", systemImage: "trash")
                }
            }
        }
    }
}
