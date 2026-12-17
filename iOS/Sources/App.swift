import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

@main
struct CleanPageApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(Theme.accent)
        }
    }
}

enum Theme {
    /// A slightly deeper blue than the system one, so blue text stays easy to read on white; Apple's Dark Mode blue in Dark Mode.
    static let accent = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1) : UIColor(red: 0.0, green: 0.384, blue: 0.82, alpha: 1) })
    /// Background of light-blue buttons and chips.
    static let lightAccent = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.12, green: 0.2, blue: 0.33, alpha: 1) : UIColor(red: 0.91, green: 0.933, blue: 0.973, alpha: 1) })
}

/// The iPhone gets a stack of screens; the iPad (full screen or a large window) gets a sidebar, the picture and
/// an inspector, like the Mac.
struct RootView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var pickerItem: PhotosPickerItem?
    @State private var importing = false

    var body: some View {
        Group {
            if sizeClass == .regular { PadRootView() } else { PhoneRootView() }
        }
        .fullScreenCover(isPresented: $model.showCamera, onDismiss: { model.cameraClosed() }) {
            CameraScreen().environmentObject(model)
        }
        .fullScreenCover(item: $model.namingItem) { item in
            NamePageView(item: item).environmentObject(model)
        }
        .photosPicker(isPresented: $model.showLibrary, selection: $pickerItem, matching: .images, preferredItemEncoding: .current)
        .onChange(of: pickerItem) { _, item in
            guard let item = item else { return }
            pickerItem = nil
            importing = true
            Task {
                let type = item.supportedContentTypes.first { $0.conforms(to: .image) }
                let data = try? await item.loadTransferable(type: Data.self)
                await MainActor.run {
                    importing = false
                    if let data = data {
                        model.addPhoto(data: data, fileExtension: type?.preferredFilenameExtension ?? "jpg")
                    } else {
                        model.message = "That photo couldn't be opened."
                    }
                }
            }
        }
        .overlay {
            if importing {
                ProgressView("Opening the photo…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .sheet(isPresented: $model.showGuide) {
            NavigationStack {
                WelcomeView(inSheet: true)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { model.showGuide = false } }
                    }
            }
            .environmentObject(model)
        }
        .alert(model.removalTitle, isPresented: Binding(get: { model.removalRequest != nil },
                                                        set: { if !$0 { model.removalRequest = nil } }),
               presenting: model.removalRequest) { request in
            Button("Remove", role: .destructive) { model.confirmRemoval(request) }
            Button("Cancel", role: .cancel) { model.removalRequest = nil }
        } message: { _ in
            Text(model.removalMessage)
        }
    }
}

struct PhoneRootView: View {
    @EnvironmentObject var model: AppModel
    @Namespace private var zoom

    var body: some View {
        NavigationStack {
            Group {
                if model.items.isEmpty { WelcomeView(inSheet: false) } else { ProjectsView(zoom: zoom) }
            }
            .navigationDestination(item: $model.selection) { id in
                EditorView()
                    .zoomTransition(id: id, in: zoom)
            }
        }
    }
}

extension View {
    /// The page grows out of its place in the grid (iOS 18 and later; a plain slide before that).
    @ViewBuilder func zoomTransition(id: UUID, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }

    /// Marks a grid cell as where `zoomTransition` starts and ends.
    @ViewBuilder func zoomSource(id: UUID, in namespace: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let namespace {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }
}

/// Presents UIKit's share sheet and file exporter from SwiftUI.
enum Presenter {
    static func top() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var vc = scene?.keyWindow?.rootViewController ?? scene?.windows.first?.rootViewController
        while let p = vc?.presentedViewController { vc = p }
        return vc
    }

    private static func present(_ controller: UIViewController) {
        guard let top = top() else { return }
        if let pop = controller.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
            pop.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }

    static func share(_ urls: [URL]) {
        present(UIActivityViewController(activityItems: urls, applicationActivities: nil))
    }

    static func saveToFiles(_ urls: [URL]) {
        present(UIDocumentPickerViewController(forExporting: urls, asCopy: true))
    }
}

/// Grey and white squares behind transparent pictures.
struct Checkerboard: View {
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 10
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            var y: CGFloat = 0, row = 0
            while y < size.height {
                var x: CGFloat = row % 2 == 0 ? 0 : s
                while x < size.width {
                    ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(Color(white: 0.86)))
                    x += 2 * s
                }
                y += s; row += 1
            }
        }
    }
}

/// Where an image of `size` sits when fitted inside `container`, `inset` points from each edge.
func fitRect(_ size: CGSize, in container: CGSize, inset: CGFloat) -> CGRect {
    guard size.width > 0, size.height > 0 else { return .zero }
    let w = max(1, container.width - 2 * inset), h = max(1, container.height - 2 * inset)
    let s = min(w / size.width, h / size.height)
    let fw = size.width * s, fh = size.height * s
    return CGRect(x: (container.width - fw) / 2, y: (container.height - fh) / 2, width: fw, height: fh)
}
