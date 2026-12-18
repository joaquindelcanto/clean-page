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
    // when a pinch or drag ends, what the finger left glides into place instead of jumping
    private static let settleSpring = Animation.spring(response: 0.32, dampingFraction: 0.86)
    @GestureState(resetTransaction: Transaction(animation: ZoomableImage.settleSpring)) private var pinch: CGFloat = 1
    @GestureState(resetTransaction: Transaction(animation: ZoomableImage.settleSpring)) private var drag: CGSize = .zero

    /// The size shown while pinching: past the smallest (whole picture) or largest zoom it gives way only a
    /// little, like a rubber band, then springs back when the fingers lift.
    private var shownScale: CGFloat {
        let s = scale * pinch
        if s < 1 { return 1 - (1 - s) * 0.4 }
        if s > 8 { return 8 + (s - 8) * 0.3 }
        return s
    }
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
                        .scaleEffect(shownScale)
                        .offset(x: offset.width + drag.width, y: offset.height + drag.height)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
            }
            .background {
                // where the picture area and the picture are on screen, for the page's open and close animation
                let area = geo.frame(in: .global)
                let s = shownScale
                let shown = CGRect(x: area.minX + area.width / 2 - rect.width * s / 2 + offset.width + drag.width,
                                   y: area.minY + area.height / 2 - rect.height * s / 2 + offset.height + drag.height,
                                   width: rect.width * s, height: rect.height * s)
                Color.clear
                    .onAppear { model.notePicture(area: area, shown: image == nil ? nil : shown) }
                    .onChange(of: area) { _, a in model.notePicture(area: a, shown: image == nil ? nil : shown) }
                    .onChange(of: shown) { _, r in model.notePicture(area: area, shown: image == nil ? nil : r) }
            }
            .onAppear { container = geo.size }
            .onChange(of: geo.size) { _, s in container = s }
        }
        .contentShape(Rectangle())
        .clipped()
        .gesture(
            MagnifyGesture()
                .updating($pinch) { v, state, _ in state = v.magnification }
                .onEnded { v in
                    withAnimation(Self.settleSpring) {
                        scale = min(max(scale * v.magnification, 1), 8)
                        settle()
                    }
                }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 8)
                .updating($drag) { v, state, _ in if scale > 1.01 { state = v.translation } }
                .onEnded { v in
                    guard scale > 1.01 else { return }
                    withAnimation(Self.settleSpring) {
                        offset = CGSize(width: offset.width + v.translation.width, height: offset.height + v.translation.height)
                        settle()
                    }
                },
            // only while zoomed in, so the iPhone's swipe to the next page and pull down to close get the finger
            including: scale > 1.01 ? .all : .subviews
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
            model.magnified = false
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
        model.magnified = scale > 1.01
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
                .opacity(model.flight == nil && model.pullImage == nil ? 1 : 0)   // the travelling or pulled copy is shown instead
            if model.preview == nil {
                if model.viewMode == .cleaned, let thumb = model.standIn ?? model.selectedItem?.thumbnail, model.isLoading || model.message.isEmpty {
                    // the last cleaned picture stands in until the full one is ready, so opening a page has no blank moment
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFit()
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                        .padding(6)
                        .opacity(model.flight == nil && model.pullImage == nil ? 1 : 0)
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
