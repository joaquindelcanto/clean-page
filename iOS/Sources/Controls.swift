import SwiftUI

/// Center artwork / Keep page, the margin, and which sides get one. Used on the iPhone's Framing panel and the
/// iPad's inspector.
struct FramingControls: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: PhotoItem

    var body: some View {
        VStack(spacing: 10) {
            Picker("Framing", selection: Binding(get: { item.settings.keepPage },
                                                 set: { v in model.update { $0.keepPage = v } })) {
                Text("Center artwork").tag(false)
                Text("Keep page").tag(true)
            }
            .pickerStyle(.segmented)
            Text(item.settings.keepPage ? "Keeps the whole page, including its empty space."
                                        : "Centers the artwork inside an even margin.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            HStack(spacing: 12) {
                Text("Margin").fixedSize()
                Slider(value: Binding(get: { item.settings.margin }, set: { v in model.update { $0.margin = v } }),
                       in: 0.02...0.40)
                    .accessibilityLabel("Margin")
            }
            .disabled(item.settings.keepPage)
            Text("Add margin on")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { side in
                    SideChip(title: ["Left", "Right", "Top", "Bottom"][side], on: model.marginOn(side)) {
                        model.setMargin(side, !model.marginOn(side))
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)     // four chips must fit on one line, even with large text
            .disabled(item.settings.keepPage)
        }
    }
}

/// One of the four "Add margin on" switches: tinted with a check mark when on, outlined when off.
struct SideChip: View {
    let title: String
    let on: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if on { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                Text(title)
            }
            .font(.subheadline.weight(on ? .semibold : .regular))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 4)
            .foregroundStyle(on ? Theme.accent : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 10).fill(on ? Theme.lightAccent : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Color.clear : Color(.systemGray4), lineWidth: 1))
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "on" : "off")
    }
}

struct ColorControls: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: PhotoItem

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            row("Paper whitening", value: Binding(get: { item.settings.whitening }, set: { v in model.update { $0.whitening = v } }), range: 0...1)
            row("Contrast", value: Binding(get: { item.settings.contrast }, set: { v in model.update { $0.contrast = v } }), range: 0.7...1.6)
            row("Vividness", value: Binding(get: { item.settings.vividness }, set: { v in model.update { $0.vividness = v } }), range: 0.5...2.0)
        }
    }

    private func row(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        GridRow {
            Text(title).fixedSize()
            Slider(value: value, in: range).accessibilityLabel(title)
        }
    }
}

struct PrintControls: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: PhotoItem

    static let presets: [(Double, Double)] = [(4, 6), (5, 7), (8, 10), (8.5, 11), (11, 14), (12, 16), (16, 20), (18, 24)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { sizeFields; Spacer(minLength: 8); sizesMenu }
                VStack(alignment: .leading, spacing: 8) { HStack(spacing: 8) { sizeFields }; sizesMenu }
            }
            Text(model.printSummary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var sizeFields: some View {
                TextField("Width", value: Binding(get: { item.settings.printWidth }, set: { v in model.update { $0.printWidth = v } }),
                          format: .number.precision(.fractionLength(0...2)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.center)
                    .frame(width: 64)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Width in inches")
                Text("×")
                TextField("Height", value: Binding(get: { item.settings.printHeight }, set: { v in model.update { $0.printHeight = v } }),
                          format: .number.precision(.fractionLength(0...2)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.center)
                    .frame(width: 64)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Height in inches")
                Text("in").fixedSize()
    }

    /// Common sizes. Landscape artwork automatically gets the size sideways (10 × 8 for 8 × 10).
    private var sizesMenu: some View {
        Menu("Sizes") {
            ForEach(Self.presets.indices, id: \.self) { i in
                let p = Self.presets[i]
                Button(PrintSpec.label(p.0, p.1, times: "×")) {
                    model.update { $0.printWidth = p.0; $0.printHeight = p.1; $0.printMatchOrientation = true }
                }
            }
        }
        .fixedSize()
    }
}

/// The picture, which can be pinched, double-tapped and dragged. Past 1.25× the model draws it at full resolution.
struct ZoomableImage: View {
    @EnvironmentObject var model: AppModel
    let image: CGImage?
    let checker: Bool
    let resetKey: String
    var turns = 0                          // quarter turns to the left, animated, while a rotated picture is drawn

    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag: CGSize = .zero
    @State private var container: CGSize = .zero
    @State private var aspect: CGSize = CGSize(width: 3, height: 4)

    var body: some View {
        GeometryReader { geo in
            // the picture's own shape when there is one, so a new picture never shows a frame at the old shape
            let shape = image.map { CGSize(width: $0.width, height: $0.height) } ?? aspect
            let rect = fitRect(shape, in: geo.size, inset: 6)
            // while turned sideways, shrink or grow so the turned picture fits the way the new one will
            let turned = fitRect(CGSize(width: shape.height, height: shape.width), in: geo.size, inset: 6)
            let turnScale = turns % 2 != 0 && rect.height > 0 ? turned.width / rect.height : 1
            ZStack {
                if let image = image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: rect.width, height: rect.height)
                        .background { if checker { Checkerboard() } else { Color.white } }
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                        .rotationEffect(.degrees(-90 * Double(turns)))
                        .scaleEffect(turnScale)
                        .scaleEffect(scale * pinch)
                        .offset(x: offset.width + drag.width, y: offset.height + drag.height)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
            }
            .background(DismissGestureGuard(active: scale > 1.01))
            .onAppear { container = geo.size }
            .onChange(of: geo.size) { _, s in container = s }
        }
        .contentShape(Rectangle())
        .clipped()
        .gesture(
            MagnifyGesture()
                .updating($pinch) { v, state, _ in state = v.magnification }
                .onEnded { v in
                    scale = min(max(scale * v.magnification, 1), 8)
                    settle()
                }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 8)
                .updating($drag) { v, state, _ in if scale > 1.01 { state = v.translation } }
                .onEnded { v in
                    guard scale > 1.01 else { return }
                    offset = CGSize(width: offset.width + v.translation.width, height: offset.height + v.translation.height)
                    settle()
                }
        )
        .onTapGesture(count: 2) {
            withAnimation(.easeInOut(duration: 0.25)) {
                if scale > 1.01 { scale = 1 } else { scale = 3 }
                settle()
            }
        }
        .onChange(of: image.map { CGSize(width: $0.width, height: $0.height) }) { _, size in
            if let s = size, s.width > 0, s.height > 0 {
                let a = CGSize(width: s.width, height: s.height)
                if abs(a.width / a.height - aspect.width / aspect.height) > 0.001 { aspect = a }
            }
        }
        .onAppear {
            if let i = image { aspect = CGSize(width: i.width, height: i.height) }
        }
        .onChange(of: resetKey) { _, _ in
            scale = 1; offset = .zero
            model.zoomedIn = false
        }
    }

    /// Keep the picture covering the view when zoomed, centred when not, and tell the model.
    private func settle() {
        let rect = fitRect(aspect, in: container, inset: 6)
        let maxX = max(0, (rect.width * scale - container.width) / 2)
        let maxY = max(0, (rect.height * scale - container.height) / 2)
        offset = CGSize(width: min(max(offset.width, -maxX), maxX), height: min(max(offset.height, -maxY), maxY))
        if scale <= 1.01 { scale = 1; offset = .zero }
        model.zoomedIn = scale > 1.25
    }
}

/// The picture area: the zoomable picture, or a spinner or message while there is none.
struct PreviewArea: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            ZoomableImage(image: model.preview,
                          checker: model.previewMode == .transparent,
                          resetKey: (model.selection?.uuidString ?? "") + model.viewMode.rawValue,
                          turns: model.pendingTurns)
            if model.preview == nil {
                if model.viewMode == .cleaned, let thumb = model.standIn ?? model.selectedItem?.thumbnail, model.isLoading || model.message.isEmpty {
                    // the last cleaned picture stands in until the full one is ready, so opening a page has no blank moment
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFit()
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                        .padding(6)
                } else if model.isLoading || model.message.isEmpty {
                    ProgressView("Cleaning up…")
                } else {
                    Text(model.message)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(32)
                }
            }
        }
    }
}

/// While the picture is zoomed in, pinching in or dragging it must move the picture, not close the page.
/// The zoom transition back to the grid listens for those same gestures on the views around the editor, and SwiftUI
/// has no switch for that, so while `active` this turns off the pinch, pan and transition gestures of the views
/// that contain the picture (never SwiftUI's own, which do the zooming, nor the swipe from the screen edge).
struct DismissGestureGuard: UIViewRepresentable {
    let active: Bool

    final class Coordinator { var disabled: [UIGestureRecognizer] = []; var wanted = false }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        return v
    }

    func updateUIView(_ view: UIView, context: Context) {
        let c = context.coordinator
        c.wanted = active
        if active {
            guard c.disabled.isEmpty else { return }
            DispatchQueue.main.async {          // once the view is in its window
                guard c.wanted, c.disabled.isEmpty else { return }
                var v = view.superview
                while let current = v {
                    for g in current.gestureRecognizers ?? [] where g.isEnabled && Self.closesPage(g) {
                        g.isEnabled = false
                        c.disabled.append(g)
                    }
                    v = current.superview
                }
            }
        } else {
            Self.restore(c)
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.wanted = false
        restore(coordinator)
    }

    private static func restore(_ c: Coordinator) {
        for g in c.disabled { g.isEnabled = true }
        c.disabled.removeAll()
    }

    private static func closesPage(_ g: UIGestureRecognizer) -> Bool {
        let name = NSStringFromClass(type(of: g))
        if name.contains("SwiftUI") || g is UIScreenEdgePanGestureRecognizer { return false }
        return g is UIPinchGestureRecognizer || g is UIPanGestureRecognizer
            || name.contains("Zoom") || name.contains("Transition") || name.contains("Dismiss")
    }
}
