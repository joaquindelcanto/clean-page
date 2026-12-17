import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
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
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Photos…") { model.showOpenPanel() }
                    .keyboardShortcut("o", modifiers: .command)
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
            }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var columns: NavigationSplitViewVisibility = .detailOnly   // the empty list is hidden on the welcome screen

    private var removalShown: Binding<Bool> {
        Binding(get: { model.removalRequest != nil }, set: { if !$0 { model.removalRequest = nil } })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 190, ideal: 230, max: 340)
        } detail: {
            if model.items.isEmpty {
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
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls: urls)
            return true
        }
        .onChange(of: model.items.isEmpty) { empty in
            withAnimation { columns = empty ? .detailOnly : .all }
        }
        .onAppear { columns = model.items.isEmpty ? .detailOnly : .all }      // saved photos reopen with the list showing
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
    }
}

struct Sidebar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        List(model.items, selection: $model.selection) { item in
            PhotoRow(item: item) { model.requestRemove(item.id) }
        }
        .onDeleteCommand { model.requestRemoveSelected() }
        .safeAreaInset(edge: .bottom) {
            if !model.items.isEmpty {
                HStack {
                    Text(verbatim: model.items.count == 1 ? "1 photo" : String(model.items.count) + " photos")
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
    @ObservedObject var item: PhotoItem
    let onRemove: () -> Void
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
    @AppStorage("alsoInstagram") private var alsoInstagram = true
    @AppStorage("alsoPNG") private var alsoPNG = false
    @AppStorage("alsoOriginal") private var alsoOriginal = false
    @AppStorage("originalPrefix") private var originalPrefix = true
    @AppStorage("saveFolder") private var saveFolderPath = ""      // empty = Pictures › Clean Page; the last folder chosen is kept

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let item = model.selectedItem {
                    AdjustmentsPanel(item: item)
                        .id(item.id)
                    Divider()
                }
                exportPanel
            }
            .padding(16)
        }
    }

    private var exportPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Save").font(.headline)
            Toggle("3:4 version for Instagram", isOn: $alsoInstagram)
            Toggle("Transparent PNG", isOn: $alsoPNG)
            Toggle("Print size version", isOn: $model.printEnabled)
            if model.printEnabled {
                Toggle("Also save as PDF", isOn: $model.printPDF)
                    .padding(.leading, 20)
                    .help("A PDF page exactly the print size, ready to send to a printer or print shop")
                Text("Each piece's print size is set under Print Size above.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Original photo", isOn: $alsoOriginal)
                .help("A copy of the photo exactly as it was taken")
            if alsoOriginal {
                Toggle("Start its name with [ORIGINAL]", isOn: $originalPrefix)
                    .padding(.leading, 20)
                    .help(originalPrefix ? "Saved as “[ORIGINAL] name”" : "Saved as “name original”")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: destinationNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Choose Folder…") { chooseFolder() }
                    if !saveFolderPath.isEmpty {
                        Button("Use Default") { saveFolderPath = "" }
                    }
                }
                .controlSize(.small)
            }
            Button {
                model.export(all: true, instagram: alsoInstagram, png: alsoPNG, folder: saveFolder, original: alsoOriginal, originalPrefix: originalPrefix)
            } label: {
                Text(verbatim: saveAllTitle)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.exporting || model.items.isEmpty)
            if model.items.count > 1 {
                Button {
                    model.export(all: false, instagram: alsoInstagram, png: alsoPNG, folder: saveFolder, original: alsoOriginal, originalPrefix: originalPrefix)
                } label: {
                    Text("Save This Photo Only").frame(maxWidth: .infinity)
                }
                .disabled(model.exporting || model.selectedItem == nil)
            }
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
                .padding(.top, 6)
        }
    }

    private var saveFolder: URL {
        saveFolderPath.isEmpty ? AppModel.defaultSaveFolder : URL(fileURLWithPath: saveFolderPath, isDirectory: true)
    }

    private var storageNote: String {
        "Clean Page keeps its own copy of each photo: " + ByteCountFormatter.string(fromByteCount: model.storageUsed, countStyle: .file) + " in all."
    }

    private var saveAllTitle: String {
        model.items.count == 1 ? "Save Photo" : "Save All " + String(model.items.count) + " Photos"
    }

    private var destinationNote: String {
        if saveFolderPath.isEmpty { return "Saved in Pictures › " + ProjectStore.dataFolderName + "." }
        return "Saved in “" + saveFolder.lastPathComponent + "”."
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
