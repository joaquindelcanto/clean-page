import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    /// A book file double-clicked in Finder, or sent by AirDrop or Mail.
    func application(_ application: NSApplication, open urls: [URL]) {
        OpenedFiles.waiting.append(contentsOf: urls)
        NotificationCenter.default.post(name: OpenedFiles.arrived, object: nil)
    }
    func applicationDidFinishLaunching(_ notification: Notification) { Updates.shared.start() }
}

@main
struct CleanPageApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Clean Page", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 980, minHeight: 640)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton()
                Button(ArtistProfile.current.isSet ? "Artist Profile…" : "Set Up Artist Profile…") { model.showArtistProfile = true }
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Photos…") { model.showOpenPanel() }
                    .keyboardShortcut("o", modifiers: .command)
                Button("Share / Export…") { model.showShare = true }
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(model.selectedItem == nil)
                Divider()
                Button("New Book") {
                    let id = model.newBook()
                    model.bookToSetUp = id
                    model.openBook = id
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Open Book File…") { model.showOpenBookPanel() }
                Menu("Send Book") {
                    Button("To My Other Devices…") { if let id = model.openBook { model.prepareBookFile(id, forOthers: false) } }
                    Button("To Someone Else…") { if let id = model.openBook { model.prepareBookFile(id, forOthers: true) } }
                }
                .disabled(model.book(model.openBook).map { $0.isShared } ?? true)
            }
            CommandGroup(after: .sidebar) {
                Divider()
                Button("Zoom In") { model.zoomIn() }
                    .keyboardShortcut("=", modifiers: .command)
                Button("Zoom Out") { model.zoomOut() }
                    .keyboardShortcut("-", modifiers: .command)
                Button("Zoom to Fit") { model.zoomToFit() }
                    .keyboardShortcut("0", modifiers: .command)
            }
            CommandGroup(replacing: .help) {
                Button("How to Use Clean Page") { model.showGuide = true }
                Divider()
                Button("Send Feedback…") { model.feedbackFor = FeedbackTarget(page: nil) }
                Button("Report a Problem with This Page…") { model.feedbackFor = FeedbackTarget(page: model.selectedItem?.id) }
                    .disabled(model.selectedItem == nil)
            }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    /// Book files opened from Finder, AirDrop or Mail.
    private func openWaitingFiles() {
        let files = OpenedFiles.waiting
        OpenedFiles.waiting.removeAll()
        if !files.isEmpty { model.add(urls: files) }
    }
    @State private var columns: NavigationSplitViewVisibility = .detailOnly   // the empty list is hidden on the welcome screen

    private var removalShown: Binding<Bool> {
        Binding(get: { model.removalRequest != nil }, set: { if !$0 { model.removalRequest = nil } })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 190, ideal: 230, max: 340)
        } detail: {
            if let bookID = model.openBook {
                BookView(bookID: bookID, pictures: model.bookPictures)
            } else if model.items.isEmpty {
                WelcomeView()
            } else {
                HStack(spacing: 0) {
                    PreviewPane()
                    Divider()
                    Inspector()
                        .frame(width: 290)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.showOpenPanel()
                } label: {
                    Label("Add Photos", systemImage: "plus")
                }
                .help("Add photos of your artwork")
            }
            ToolbarItem(placement: .primaryAction) {
                ArtistProfileButton()
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.showShare = true
                } label: {
                    Label("Share / Export", systemImage: "square.and.arrow.up")
                }
                .help("Share or export this page (⌘E)")
                .disabled(model.selectedItem == nil)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls: urls)
            return true
        }
        .onChange(of: model.items.isEmpty && model.books.isEmpty) { empty in
            withAnimation { columns = empty ? .detailOnly : .all }
        }
        .onAppear { columns = model.items.isEmpty && model.books.isEmpty ? .detailOnly : .all }   // saved photos reopen with the list showing
        .modifier(BookAlerts())
        .onReceive(NotificationCenter.default.publisher(for: OpenedFiles.arrived)) { _ in openWaitingFiles() }
        .onAppear {
            openWaitingFiles()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { model.macDemo() }
        }
        .confirmationDialog(model.removalTitle, isPresented: removalShown, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { [request = model.removalRequest] in model.confirmRemoval(request) }
            Button("Cancel", role: .cancel) { model.removalRequest = nil }
        } message: {
            Text(verbatim: model.removalMessage)
        }
        .sheet(isPresented: $model.showGuide) {
            WelcomeView(inSheet: true)
                .environmentObject(model)
                .frame(width: 740, height: 680)
        }
        .sheet(isPresented: $model.showShare) {
            ShareExportSheet()
                .environmentObject(model)
        }
        // the artist profile opens over the main window, or over Share / Export when that is open
        .sheet(item: $model.feedbackFor) { target in
            FeedbackSheet(pageID: target.page).environmentObject(model)
        }
        .onAppear { Feedback.sendWaiting() }          // feedback saved while offline
        .sheet(isPresented: Binding(get: { model.showArtistProfile && !model.showShare },
                                    set: { if !$0 { model.showArtistProfile = false } })) {
            ArtistProfileSheet()
        }
        .sheet(item: namingShown) { item in
            NewPieceSheet(item: item)
                .environmentObject(model)
        }
        .onChange(of: model.naming?.id) { id in
            if let id { model.selection = id }     // show the new photo behind the sheet
        }
    }

    /// The new photo waiting to be named. Closing the sheet any other way than its buttons keeps the defaults.
    private var namingShown: Binding<PhotoItem?> {
        Binding(get: { model.naming }, set: { new in
            if new == nil, let item = model.naming { model.skipNaming(item.id) }
        })
    }
}

/// What's picked in the sidebar: a page, or a book (Dec 21).
enum SidebarPick: Hashable {
    case page(UUID)
    case book(UUID)
}

struct Sidebar: View {
    @EnvironmentObject var model: AppModel

    private var pick: Binding<SidebarPick?> {
        Binding(get: {
            if let b = model.openBook { return .book(b) }
            return model.selection.map { .page($0) }
        }, set: { value in
            switch value {
            case .book(let id): model.openBook = id
            case .page(let id): model.selection = id
            case nil: break
            }
        })
    }

    var body: some View {
        List(selection: pick) {
            Section(model.sharedBooks.isEmpty ? "Books" : "Your Books") {
                ForEach(model.yourBooks) { book in
                    BookRow(book: book).tag(SidebarPick.book(book.id))
                }
                Button {
                    let id = model.newBook()
                    model.bookToSetUp = id
                    model.openBook = id
                } label: {
                    Label("New Book", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .help("A book: your pages in an order of their own, to show or send. Drag pages onto a book to add them.")
            }
            if !model.sharedBooks.isEmpty {
                Section("Shared With You") {
                    ForEach(model.sharedBooks) { book in
                        BookRow(book: book).tag(SidebarPick.book(book.id))
                    }
                }
            }
            Section("Pages") {
                ForEach(model.visibleItems) { item in
                    PhotoRow(item: item, onRemove: { model.requestRemove(item.id) },
                             onShare: { model.selection = item.id; model.showShare = true })
                        .tag(SidebarPick.page(item.id))
                        .draggable(item.id.uuidString)
                }
            }
            // Hidden pages (Dec 29): a locked row until Touch ID or the password opens it
            if model.items.contains(where: \.hidden) {
                Section("Hidden") {
                    if model.hiddenUnlocked {
                        ForEach(model.items.filter(\.hidden)) { item in
                            PhotoRow(item: item, onRemove: { model.requestRemove(item.id) },
                                     onShare: { model.selection = item.id; model.showShare = true })
                                .tag(SidebarPick.page(item.id))
                                .draggable(item.id.uuidString)
                        }
                        Button { model.lockHidden() } label: { Label("Lock Hidden", systemImage: "lock") }
                            .buttonStyle(.borderless)
                    } else {
                        Button { model.openHidden() } label: {
                            HStack {
                                Label("Hidden", systemImage: "eye.slash")
                                Spacer()
                                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .help("Opens with Touch ID or your Mac's password")
                    }
                }
            }
        }
        .alert("Page Hidden", isPresented: $model.hideReminder) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(AppModel.hideReminderText)
        }
        .onDeleteCommand { model.requestRemoveSelected() }
        .safeAreaInset(edge: .bottom) {
            if !model.visibleItems.isEmpty {
                HStack {
                    Text(verbatim: model.visibleItems.count == 1 ? "1 photo" : String(model.visibleItems.count) + " photos")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Remove All") { model.requestRemoveAll() }
                        .controlSize(.small)
                        .disabled(model.exporting)
                        .help("Clear the list. Your photo files are not deleted.")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
    }
}

struct PhotoRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: PhotoItem
    let onRemove: () -> Void
    var onShare: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Color.gray.opacity(0.18)
                if let t = item.thumbnail {
                    Image(decorative: t, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .rotationEffect(.degrees(Double(item.rotation) * 90))
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.callout)
                    .lineLimit(2)
                if item.missing {
                    Label("Photo not found", systemImage: "questionmark.square.dashed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                switch item.status {
                case .new:
                    EmptyView()
                case .exported:
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                case .failed:
                    Label("Couldn't save", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 4)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .opacity(hovering ? 1 : 0)
            .help("Remove from the list. The photo file is not deleted.")
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Share / Export…", action: onShare)
            Button(item.hidden ? "Unhide" : "Hide") { model.setHidden(item.id, !item.hidden) }
            Button("Report a Problem with This Page…") { model.feedbackFor = FeedbackTarget(page: item.id) }
            Button("Remove from List", action: onRemove)
        }
    }
}

struct PreviewPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if model.editingCorners {
                    Text("Drag the four dots to the corners of the page. Zoom in to place them exactly.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    ZoomControls()
                    Button("Cancel") { model.cancelCorners() }
                    Button("Done") { model.commitCorners() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Picker("View", selection: $model.viewMode) {
                        ForEach(ViewMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 580)
                    Button {
                        model.rotateSelected()
                    } label: {
                        Label("Rotate", systemImage: "rotate.left")
                    }
                    .keyboardShortcut("r", modifiers: .command)
                    .help("Rotate the photo a quarter turn counter-clockwise (⌘R)")
                    .disabled(model.isLoading || model.selectedItem == nil)
                    Spacer()
                    if model.isLoading {
                        ProgressView().controlSize(.small)
                    } else if model.viewMode == .print {
                        Text(verbatim: model.printShortLabel)
                            .foregroundStyle(.secondary)
                    }
                    ZoomControls()
                }
            }
            .padding(10)
            Divider()
            ZStack {
                Color(nsColor: .underPageBackgroundColor)
                if model.editingCorners, let image = model.originalImage {
                    CornerEditor(image: (model.zoomedIn ? model.detailOriginal : nil) ?? image,
                                 photoSize: model.photoSize, quad: $model.editQuad)
                } else if let image = model.preview {
                    ZoomView(image: image, aspect: CGSize(width: image.width, height: image.height),
                             checkerboard: model.previewMode == .transparent) { _ in EmptyView() }
                } else if model.isLoading {
                    ProgressView()
                } else if !model.message.isEmpty {
                    Text(model.message).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// The grey-and-white squares shown behind a transparent image.
struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let square: CGFloat = 12
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            var y: CGFloat = 0
            var row = 0
            while y < size.height {
                var x: CGFloat = row % 2 == 0 ? 0 : square
                while x < size.width {
                    context.fill(Path(CGRect(x: x, y: y, width: square, height: square)), with: .color(Color(white: 0.8)))
                    x += 2 * square
                }
                y += square
                row += 1
            }
        }
    }
}

/// The original photo with four draggable page corners. It can be zoomed like the preview, so a corner can
/// be placed exactly; the dots stay the same size at any zoom.
struct CornerEditor: View {
    let image: CGImage
    let photoSize: CGSize
    @Binding var quad: [CGPoint]

    var body: some View {
        ZoomView(image: image, aspect: photoSize) { rect in
            if quad.count == 4 {
                ZStack(alignment: .topLeading) {
                    Path { p in
                        p.move(to: toView(quad[0], rect))
                        p.addLine(to: toView(quad[1], rect))
                        p.addLine(to: toView(quad[2], rect))
                        p.addLine(to: toView(quad[3], rect))
                        p.closeSubpath()
                    }
                    .stroke(Color.accentColor, lineWidth: 2)
                    ForEach(0..<4, id: \.self) { i in
                        Circle()
                            .fill(Color.white)
                            .overlay(Circle().stroke(Color.accentColor, lineWidth: 3))
                            .frame(width: 20, height: 20)
                            .shadow(radius: 2)
                            .contentShape(Circle().inset(by: -8))
                            .gesture(
                                DragGesture(minimumDistance: 0, coordinateSpace: .named(ZoomSpace.name))
                                    .onChanged { value in
                                        quad[i] = toPhoto(value.location, rect)
                                    }
                            )
                            .position(toView(quad[i], rect))
                    }
                }
            }
        }
    }

    private func toView(_ p: CGPoint, _ rect: CGRect) -> CGPoint {
        guard photoSize.width > 0, photoSize.height > 0 else { return .zero }
        return CGPoint(x: rect.minX + p.x / photoSize.width * rect.width, y: rect.minY + p.y / photoSize.height * rect.height)
    }

    private func toPhoto(_ p: CGPoint, _ rect: CGRect) -> CGPoint {
        guard rect.width > 0, rect.height > 0 else { return .zero }
        let x = (p.x - rect.minX) / rect.width * photoSize.width
        let y = (p.y - rect.minY) / rect.height * photoSize.height
        return CGPoint(x: min(max(x, 0), photoSize.width), y: min(max(y, 0), photoSize.height))
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline)
            Slider(value: $value, in: range)
        }
    }
}

struct Inspector: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let item = model.selectedItem {
                    AdjustmentsPanel(item: item)
                        .id(item.id)
                    Divider()
                }
                statusPanel
            }
            .padding(16)
        }
    }

    /// How exporting is going, photos being copied in, and the room Clean Page's copies take. The choices for
    /// exporting are in the Share / Export sheet.
    private var statusPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.message.isEmpty {
                HStack(spacing: 6) {
                    if model.exporting { ProgressView().controlSize(.small) }
                    Text(model.message).font(.callout)
                }
            }
            if model.lastExportFolder != nil && !model.exporting {
                Button("Show in Finder") { model.showLastExport() }
                    .controlSize(.small)
            }
            if model.importing > 0 {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(model.importing == 1 ? "Copying 1 photo into Clean Page…" : "Copying \(model.importing) photos into Clean Page…")
                        .font(.caption)
                }
            }
            Text(verbatim: storageNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var storageNote: String {
        "Clean Page keeps its own copy of each photo: " + ByteCountFormatter.string(fromByteCount: model.storageUsed, countStyle: .file) + " in all."
    }
}

/// Share / Export for the selected page, like the phone's Share screen: which pictures to make, each with its pixel
/// size and file size, then Share… (AirDrop, Mail, Messages and so on) or Export to a folder. With several pages,
/// all of them can be exported at once.
struct ShareExportSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("alsoInstagram") private var alsoInstagram = true
    @AppStorage("alsoPNG") private var alsoPNG = false
    @AppStorage("alsoOriginal") private var alsoOriginal = false
    @AppStorage("originalPrefix") private var originalPrefix = true
    @AppStorage("saveFolder") private var saveFolderPath = ""      // empty = Pictures › Clean Page; the last folder chosen is kept
    @State private var allPages = false
    @State private var yearlyCheck = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Share / Export").font(.title2.bold())
                Text(verbatim: allPages ? "All \(model.visibleItems.count) pages" : (model.selectedItem?.name ?? ""))
                    .foregroundStyle(.secondary)
            }
            if model.visibleItems.count > 1 {
                Picker("", selection: $allPages) {
                    Text("This Page").tag(false)
                    Text(verbatim: "All \(model.visibleItems.count) Pages").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    row(Toggle("Cleaned picture", isOn: .constant(true)).disabled(true), model.shareFiles?.main)
                    row(Toggle("3:4 version for Instagram", isOn: $alsoInstagram), model.shareFiles?.instagram)
                    row(Toggle("Transparent PNG", isOn: $alsoPNG), model.shareFiles?.png)
                    row(Toggle("Print size version", isOn: $model.printEnabled), model.shareFiles?.print)
                    if model.printEnabled {
                        row(Toggle("Also as a PDF", isOn: $model.printPDF)
                                .help("A PDF page exactly the print size, ready to send to a printer or print shop"),
                            model.shareFiles?.pdf)
                            .padding(.leading, 20)
                        Text(verbatim: allPages ? "Each piece's print size is set under Print Size." : model.printSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 20)
                    }
                    row(Toggle("Original photo", isOn: $alsoOriginal).help("A copy of the photo exactly as it was taken"),
                        model.shareFiles?.original)
                    if alsoOriginal {
                        Toggle("Start its name with [ORIGINAL]", isOn: $originalPrefix)
                            .padding(.leading, 20)
                            .help(originalPrefix ? "Exported as “[ORIGINAL] name”" : "Exported as “name original”")
                    }
                }
                .padding(6)
            }
            HStack(spacing: 6) {
                if !allPages && model.shareFiles == nil { ProgressView().controlSize(.small) }
                Text(verbatim: totalNote).font(.caption).foregroundStyle(.secondary)
            }
            InTheFiles(allPages: allPages)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: destinationNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Choose Folder…") { chooseFolder() }
                    if !saveFolderPath.isEmpty {
                        Button("Use Default") { saveFolderPath = "" }
                    }
                }
                .controlSize(.small)
            }
            HStack {
                if !allPages {
                    ShareLink(items: chosenFiles.map(\.url)) {
                        Label("Share…", systemImage: "square.and.arrow.up")
                    }
                    .disabled(chosenFiles.isEmpty)
                    .help("Send the pictures with AirDrop, Mail, Messages and more")
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Export") {
                    model.export(all: allPages, instagram: alsoInstagram, png: alsoPNG, folder: saveFolder,
                                 original: alsoOriginal, originalPrefix: originalPrefix)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.exporting || (allPages ? model.items.isEmpty : model.selectedItem == nil))
            }
        }
        .padding(22)
        .frame(width: 460)
        .onAppear {
            model.signShare = true
            model.prepareShareFiles()
            if !ArtistProfile.current.isSet && !ArtistProfile.asked {      // the first share: offer to sign pictures
                ArtistProfile.asked = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.showArtistProfile = true }
            } else if ArtistProfile.dueForCheck {                           // once a year: is it still right?
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { yearlyCheck = true }
            }
        }
        .alert("Is your artist profile still right?", isPresented: $yearlyCheck) {
            Button("Still Right") { ArtistProfile.confirm() }
            Button("Update…") { model.showArtistProfile = true }
        } message: {
            Text(ArtistProfile.current.summary + "\n\nIt goes into every picture you share or export.")
        }
        .onChange(of: model.signShare) { _ in model.prepareShareFiles() }
        .sheet(isPresented: Binding(get: { model.showArtistProfile && model.showShare },
                                    set: { if !$0 { model.showArtistProfile = false } }),
               onDismiss: { model.prepareShareFiles() }) {
            ArtistProfileSheet()
        }
    }

    private func row<T: View>(_ toggle: T, _ file: ShareFile?) -> some View {
        HStack {
            toggle
            Spacer(minLength: 12)
            if !allPages, let file {
                Text(verbatim: file.summary).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }

    /// The pictures the switches add up to, for this page.
    private var chosenFiles: [ShareFile] {
        guard let f = model.shareFiles else { return [] }
        return [f.main, alsoInstagram ? f.instagram : nil, alsoPNG ? f.png : nil, model.printEnabled ? f.print : nil,
                model.printEnabled && model.printPDF ? f.pdf : nil, alsoOriginal ? f.original : nil].compactMap { $0 }
    }

    private var totalNote: String {
        if allPages { return "\(model.visibleItems.count) pages." }
        guard model.shareFiles != nil else { return "Making the pictures…" }
        let files = chosenFiles
        return (files.count == 1 ? "1 file" : "\(files.count) files") + ", "
            + ByteCountFormatter.string(fromByteCount: files.reduce(0) { $0 + $1.bytes }, countStyle: .file) + " in all."
    }

    private var saveFolder: URL {
        saveFolderPath.isEmpty ? AppModel.defaultSaveFolder : URL(fileURLWithPath: saveFolderPath, isDirectory: true)
    }

    private var destinationNote: String {
        if saveFolderPath.isEmpty { return "Exported to Pictures › " + ProjectStore.dataFolderName + "." }
        return "Exported to “" + saveFolder.lastPathComponent + "”."
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = saveFolder
        if panel.runModal() == .OK, let url = panel.url { saveFolderPath = url.path }
    }
}

/// What other apps will see in the pictures: the name and details, and the signature (user, Dec 19).
struct InTheFiles: View {
    @EnvironmentObject var model: AppModel
    let allPages: Bool

    var body: some View {
        let profile = ArtistProfile.current
        let item = model.selectedItem
        let signature: Signature? = Signature.make(profile: profile, details: allPages ? nil : item?.details)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("In the files").font(.headline)
                Spacer()
                Button(profile.isSet ? "Edit Artist Profile…" : "Add Your Name…") { model.showArtistProfile = true }
                    .controlSize(.small)
            }
            if signature != nil {
                Toggle("Sign these pictures", isOn: $model.signShare)
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                if allPages {
                    line("Title", "Each page's name")
                    line("Description", "Each page's description, media and date")
                } else {
                    line("Title", item?.name ?? "")
                    let caption = item?.details.caption() ?? ""
                    if !caption.isEmpty { line("Description", caption) }
                }
                if let signature, model.signShare {
                    ForEach(signature.lines, id: \.label) { line($0.label, $0.value) }
                }
            }
            .font(.caption)
        }
    }

    private func line(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(verbatim: value).lineLimit(2)
        }
    }
}

/// Send Feedback (Dec 21, 2026): a problem, an idea, a question. Lists everything that goes with the message, and
/// nothing else is sent. Help > Send Feedback…, or Help > Report a Problem with This Page….
struct FeedbackSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let pageID: UUID?

    @State private var kind: FeedbackReport.Kind
    @State private var message = ""
    @State private var contact = ""
    @State private var includeLog = true
    @State private var includePicture: Bool
    @State private var showLog = false
    @State private var sending = false
    @State private var result: String?
    @State private var pictures: [String: String]?        // the page's pictures, made when the form opens
    @State private var previews: [String: CGImage] = [:]

    private let about = Feedback.about
    private let problems = ProblemLog.entries

    init(pageID: UUID?) {
        self.pageID = pageID
        _kind = State(initialValue: pageID == nil ? .idea : .bug)
        _includePicture = State(initialValue: pageID != nil)
        _contact = State(initialValue: Feedback.lastContact)
    }

    private var page: PhotoItem? { pageID.flatMap { id in model.items.first { $0.id == id } } }
    private var contactLooksWrong: Bool {
        let c = contact.trimmingCharacters(in: .whitespaces)
        return !c.isEmpty && (!c.contains("@") || !c.contains(".") || c.contains(" "))
    }
    private var canSend: Bool {
        !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sending && !contactLooksWrong
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Send Feedback").font(.title2.bold())
            Picker("", selection: $kind) {
                ForEach(FeedbackReport.Kind.allCases) { k in Text(k.title).tag(k) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text(heading).font(.headline)
            TextEditor(text: $message)
                .font(.body)
                .frame(minHeight: 120, maxHeight: 220)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.35)))
            if kind == .bug {
                Text("What you did, what you expected, and what happened instead.").font(.caption).foregroundStyle(.secondary)
            }
            TextField("Email (optional, only if you'd like a reply)", text: $contact)
                .textFieldStyle(.roundedBorder)
            if contactLooksWrong {
                Text("That email address doesn't look right.").font(.caption).foregroundStyle(.red)
            }
            GroupBox("Sent with your message") {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(about.lines, id: \.label) { line in
                        HStack(alignment: .top) {
                            Text(line.label).foregroundStyle(.secondary).frame(width: 60, alignment: .leading)
                            Text(verbatim: line.value)
                        }
                    }
                    if let page {
                        Toggle("“" + page.name + "”: the photo, cleaned and transparent pictures as you see them, with the corners and adjustments", isOn: $includePicture)
                        if includePicture { pictureRow }
                    }
                    if !problems.isEmpty {
                        HStack {
                            Toggle("Recent problems (" + String(problems.count) + ")", isOn: $includeLog)
                            Spacer()
                            Button(showLog ? "Hide" : "Show") { showLog.toggle() }.controlSize(.small)
                        }
                        if showLog {
                            ScrollView {
                                Text(problems.suffix(30).joined(separator: "\n"))
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 110)
                        }
                    }
                    Text("Nothing else is sent: no other pages or photos, and no page names, descriptions or notes." + (problems.isEmpty ? "" : " “Recent problems” lists errors Clean Page ran into on this Mac, such as a photo it couldn't open. It never includes file or page names."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(Feedback.privacySummary).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link("Privacy Policy", destination: Feedback.privacyURL).font(.caption)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if sending { ProgressView().controlSize(.small) }
                Button("Send", action: send).keyboardShortcut(.defaultAction).disabled(!canSend)
            }
        }
        .padding(22)
        .frame(width: 520)
        .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil; dismiss() } })) {
            Button("OK") {}
        }
        .onAppear { preparePictures() }
    }

    /// The three pictures of the page, as they will be sent, small.
    private var pictureRow: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(Feedback.pictureKinds, id: \.kind) { k in
                VStack(spacing: 3) {
                    ZStack {
                        if k.kind == "transparent" { Checkerboard() }
                        if let image = previews[k.kind] {
                            Image(decorative: image, scale: 1).resizable().scaledToFit()
                        } else if pictures == nil {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 90)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    Text(k.title).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func preparePictures() {
        guard let page, pictures == nil else { return }
        let record = page.record, photo = page.url
        DispatchQueue.global(qos: .userInitiated).async {
            let made = Feedback.pagePictures(record, photo: photo)
            var small: [String: CGImage] = [:]
            for (kind, data) in made { small[kind] = Feedback.preview(data) }
            DispatchQueue.main.async {
                pictures = made
                previews = small
            }
        }
    }

    private var heading: String {
        switch kind {
        case .bug: return "What happened?"
        case .idea: return "Your idea"
        case .question: return "Your question"
        case .other: return "Your message"
        }
    }

    private func send() {
        sending = true
        Feedback.lastContact = contact.trimmingCharacters(in: .whitespaces)
        var r = FeedbackReport(kind: kind, message: message.trimmingCharacters(in: .whitespacesAndNewlines))
        r.contact = contact.trimmingCharacters(in: .whitespaces)
        r.platform = about.platform
        r.version = about.version
        r.os = about.os
        r.device = about.device
        r.details = "Pages: " + String(model.items.count) + "\nLanguage: " + (Locale.preferredLanguages.first ?? "")
        if includeLog { r.log = problems.joined(separator: "\n") }
        let photo: URL? = includePicture ? page?.url : nil
        let pageRecord: ProjectRecord? = includePicture ? page?.record : nil
        let ready: [String: String]? = pictures
        DispatchQueue.global(qos: .userInitiated).async {
            if let photo, let record = pageRecord {
                let made = ready ?? Feedback.pagePictures(record, photo: photo)
                if !made.isEmpty { r.pictures = made }
            }
            if let photo, let record = pageRecord { r.details += "\n\n" + Feedback.pageSettings(record, photo: photo) }
            let saved = Feedback.save(r)
            DispatchQueue.main.async {
                guard saved else {
                    sending = false
                    result = "Your message couldn't be saved. Is the Mac's disk full?"
                    return
                }
                Feedback.sendWaiting { _, left in
                    sending = false
                    result = left == 0 ? "Thank you for the feedback!  We have received your message. ✅"
                        : "Thank you for the feedback! Your message is saved and will be sent the next time Clean Page is online."
                }
            }
        }
    }
}

/// The toolbar button for the artist profile. A dot shows while it isn't set up, or once a year when it is time to
/// check it is still right (user, Dec 20).
struct ArtistProfileButton: View {
    @EnvironmentObject var model: AppModel
    @State private var attention = ArtistProfile.needsAttention

    var body: some View {
        Button { model.showArtistProfile = true } label: {
            Label {
                Text("Artist Profile")
            } icon: {
                Image(systemName: "signature")
                    .overlay(alignment: .topTrailing) {
                        if attention {
                            Circle().fill(.orange).frame(width: 7, height: 7).offset(x: 3, y: -2)
                        }
                    }
            }
        }
        .help(attention ? (ArtistProfile.current.isSet ? "Artist profile: time to check it's still right"
                                                        : "Artist profile: not set up yet. Your name goes into shared pictures.")
                        : "Artist profile: your name in shared pictures")
        .onReceive(NotificationCenter.default.publisher(for: ArtistProfile.changed)) { _ in
            attention = ArtistProfile.needsAttention
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            attention = ArtistProfile.needsAttention
        }
    }
}

/// The artist profile: set up once, then written into every picture shared or exported (user, Dec 19).
struct ArtistProfileSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var profile = ArtistProfile.current
    private let firstTime = !ArtistProfile.current.isSet
    private let yearlyCheck = ArtistProfile.dueForCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Artist Profile").font(.title2.bold())
            if yearlyCheck {
                Label("It's been a year. Check these are still right, then Save.", systemImage: "calendar.badge.clock")
                    .foregroundStyle(.orange)
            }
            Text("Added to every picture you share or export, so leave out anything you'd rather not give out. Saved on this Mac, with no account or upload.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Name", text: $profile.name, prompt: Text("As you sign your work"))
                TextField("Website or social", text: $profile.link, prompt: Text("instagram.com/you"))
                TextField("Email (optional)", text: $profile.email, prompt: Text("Goes into every picture you share"))
            }
            GroupBox("Each picture you share will say") {
                VStack(alignment: .leading, spacing: 4) {
                    if let s = Signature.make(profile: profile, details: nil) {
                        ForEach(s.lines, id: \.label) { l in
                            HStack(alignment: .top) {
                                Text(l.label).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
                                Text(verbatim: l.value)
                            }
                        }
                    } else {
                        Text("Type your name to see what your pictures will say.").foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
            Text("The copyright year is the year a picture is shared. Turn off Sign These Pictures to leave it off one share. A piece someone else made can name its own artist under About the Piece.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(firstTime ? "Not Now" : "Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    ArtistProfile.current = profile
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
    }
}

/// Asks about a newly imported photo: its name, when it was made, the media, a description and notes. The fields
/// start with the defaults (the file's name, the photo's date, the last media used); Skip keeps them.
struct NewPieceSheet: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: PhotoItem
    @State private var name = ""
    @State private var dateMade = ""
    @State private var media = ""
    @State private var about = ""
    @State private var notes = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("About This Piece").font(.title2.bold())
                if !model.namingProgress.isEmpty {
                    Text(verbatim: model.namingProgress).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .top, spacing: 20) {
                ZStack {
                    Color.gray.opacity(0.12)
                    if let t = item.thumbnail {
                        Image(decorative: t, scale: 1).resizable().scaledToFit()
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: 200, height: 260)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Name for the saved files", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .focused($nameFocused)
                    VStack(alignment: .leading, spacing: 3) {
                        TextField("Date or year made", text: $dateMade)
                            .textFieldStyle(.roundedBorder)
                        Text("Filled in from the photo's date. Change it to when the piece was made.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 4) {
                        TextField("Media", text: $media)
                            .textFieldStyle(.roundedBorder)
                        let used = model.usedMedia.filter { $0.caseInsensitiveCompare(media) != .orderedSame }
                        if !used.isEmpty {
                            Menu {
                                ForEach(used, id: \.self) { m in Button(m) { media = m } }
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("Media you've used before")
                        }
                    }
                    TextField("Description", text: $about, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...6)
                    TextField("Notes", text: $notes, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...4)
                    Text("The name, date, media and description are added to the saved pictures. Notes stay in Clean Page.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 340)
            }
            HStack {
                if model.namingSeveral {
                    Button("Skip All") { model.skipAllNaming() }
                        .help("Keep the defaults for this and the other new photos")
                }
                Spacer()
                Button("Skip") { model.skipNaming(item.id) }
                    .keyboardShortcut(.cancelAction)
                    .help("Keep the name and details shown when the photo was added")
                Button("Save") {
                    model.finishNaming(item, name: name, details: PageDetails(
                        dateMade: dateMade.trimmingCharacters(in: .whitespacesAndNewlines),
                        media: media.trimmingCharacters(in: .whitespacesAndNewlines),
                        about: about.trimmingCharacters(in: .whitespacesAndNewlines),
                        notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)))
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .onAppear {
            name = item.name
            dateMade = item.details.dateMade
            media = item.details.media
            about = item.details.about
            notes = item.details.notes
            nameFocused = true
        }
    }
}

/// Width and height in inches for this piece's print version, with common sizes and the resolution the photo gives.
struct PrintSizeControls: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: PhotoItem
    private let presets: [(Double, Double)] = [(4, 6), (5, 7), (8, 10), (8.5, 11), (11, 14), (12, 16), (16, 20), (18, 24)]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                TextField("Width", value: $item.settings.printWidth, format: .number.precision(.fractionLength(0...2)))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 54)
                    .help("Width in inches")
                Text("×")
                TextField("Height", value: $item.settings.printHeight, format: .number.precision(.fractionLength(0...2)))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 54)
                    .help("Height in inches")
                Text("in")
                Menu("Sizes") {
                    ForEach(0..<presets.count, id: \.self) { i in
                        Button(PrintSpec.label(presets[i].0, presets[i].1, times: "×")) {
                            item.settings.printWidth = presets[i].0
                            item.settings.printHeight = presets[i].1
                        }
                    }
                }
                .fixedSize()
            }
            Toggle("Turn to match the artwork", isOn: $item.settings.printMatchOrientation)
                .help("Uses the size sideways if the artwork is wider than it is tall")
            Text(verbatim: model.printSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct AdjustmentsPanel: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: PhotoItem

    /// A checkbox for one side's margin: shows the app's own choice until the user changes it.
    private func marginBinding(_ side: WritableKeyPath<PhotoSettings, Bool?>, auto index: Int) -> Binding<Bool> {
        let item = self.item
        let model = self.model
        return Binding<Bool>(
            get: { item.settings[keyPath: side] ?? model.autoMargins[index] },
            set: { item.settings[keyPath: side] = $0 }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Name").font(.headline)
            TextField("Name", text: $item.name)
                .textFieldStyle(.roundedBorder)
            Text("The name is used for the saved files.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            // Visibility (Dec 29, owner's request)
            Picker("Visibility", selection: Binding(get: { item.hidden }, set: { model.setHidden(item.id, $0) })) {
                Text("Visible").tag(false)
                Text("Hidden").tag(true)
            }
            .pickerStyle(.segmented)
            .help("Hidden pages are left out of the Pages list and kept in Hidden, which opens with Touch ID or your Mac's password.")

            Text("About the Piece").font(.headline).padding(.top, 6)
            TextField("Date or year made", text: $item.details.dateMade)
                .textFieldStyle(.roundedBorder)
                .help("Free text, for example 2019 or March 2024")
            HStack(spacing: 4) {
                TextField("Media", text: $item.details.media)
                    .textFieldStyle(.roundedBorder)
                    .help("For example colored pencil on paper")
                let used = model.usedMedia.filter { $0.caseInsensitiveCompare(item.details.media) != .orderedSame }
                if !used.isEmpty {
                    Menu {
                        ForEach(used, id: \.self) { m in Button(m) { item.details.media = m } }
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Media you've used before")
                }
            }
            TextField("Description", text: $item.details.about, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...8)
            TextField(ArtistProfile.current.isSet ? "Artist: you (" + ArtistProfile.current.name + ")" : "Artist: you",
                      text: $item.details.artist)
                .textFieldStyle(.roundedBorder)
                .help("Leave empty for your own work. For someone else's piece, their name goes on the pictures instead of yours.")
            TextField("Notes", text: $item.details.notes, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...6)
            Text("The name, date, media and description are added to the saved pictures. Notes stay in Clean Page.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("Framing").font(.headline).padding(.top, 6)
            Picker("Framing", selection: $item.settings.keepPage) {
                Text("Center artwork").tag(false)
                Text("Keep page").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text(item.settings.keepPage
                 ? "Keeps the whole page, including its empty space."
                 : "Centers the artwork inside an even margin.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LabeledSlider(title: "Margin", value: $item.settings.margin, range: 0.02...0.40)
                .disabled(item.settings.keepPage)
            VStack(alignment: .leading, spacing: 4) {
                Text("Add margin on").font(.subheadline)
                HStack(spacing: 14) {
                    Toggle("Left", isOn: marginBinding(\.marginL, auto: 0))
                    Toggle("Right", isOn: marginBinding(\.marginR, auto: 1))
                }
                HStack(spacing: 14) {
                    Toggle("Top", isOn: marginBinding(\.marginT, auto: 2))
                    Toggle("Bottom", isOn: marginBinding(\.marginB, auto: 3))
                }
            }
            .toggleStyle(.checkbox)
            .disabled(item.settings.keepPage)
            HStack {
                Button("Adjust Corners…") { model.beginEditingCorners() }
                Menu("More") {
                    Button("Find Page Automatically") { model.findPageAutomatically() }
                    Button("Use the Whole Photo") { model.useWholePhoto() }
                }
                .fixedSize()
            }
            .disabled(model.isLoading)

            Text("Color").font(.headline).padding(.top, 6)
            LabeledSlider(title: "Paper whitening", value: $item.settings.whitening, range: 0...1)
            LabeledSlider(title: "Contrast", value: $item.settings.contrast, range: 0.7...1.6)
            LabeledSlider(title: "Vividness", value: $item.settings.vividness, range: 0.5...2.0)
            if model.printEnabled {
                Text("Print Size").font(.headline).padding(.top, 6)
                PrintSizeControls(item: item)
            }
            HStack {
                Button("Reset") { item.settings = PhotoSettings() }
                if model.items.count > 1 {
                    Button("Apply to All") { model.applyToAll(item.settings) }
                }
            }
            .controlSize(.small)
        }
        .onChange(of: item.settings) { _ in
            model.refreshPreview()
        }
    }
}
