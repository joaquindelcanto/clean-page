import SwiftUI
import AppKit

enum ZoomSpace { static let name = "zoomView" }

/// Shows an image that can be zoomed and moved around:
/// pinch or Command-scroll to zoom, drag or two-finger scroll to move, double-click to zoom in on a spot
/// (and again to see the whole image). `overlay` draws on top, given where the whole image sits in the view.
struct ZoomView<Overlay: View>: View {
    @EnvironmentObject var model: AppModel
    let image: CGImage
    let aspect: CGSize
    let checkerboard: Bool
    let overlay: (CGRect) -> Overlay

    @State private var panStart: CGPoint?
    @State private var magnifyStart: CGFloat?

    init(image: CGImage, aspect: CGSize, checkerboard: Bool = false, @ViewBuilder overlay: @escaping (CGRect) -> Overlay) {
        self.image = image
        self.aspect = aspect
        self.checkerboard = checkerboard
        self.overlay = overlay
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let rect = model.displayRect(container: size, aspect: aspect)
            let _ = note(size)
            let part = visiblePart(rect: rect, container: size)
            ZStack(alignment: .topLeading) {
                Color.clear
                if let part = part {
                    ZStack {
                        if checkerboard { Checkerboard() }
                        Image(decorative: part.image, scale: 1)
                            .resizable()
                            .interpolation(.high)
                    }
                    .frame(width: part.frame.width, height: part.frame.height)
                    .shadow(color: .black.opacity(model.zoom <= 1.001 ? 0.25 : 0), radius: 6, y: 2)
                    .position(x: part.frame.midX, y: part.frame.midY)
                }
                overlay(rect)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .coordinateSpace(name: ZoomSpace.name)
            .gesture(pan(rect))
            .simultaneousGesture(magnify)
            .simultaneousGesture(
                SpatialTapGesture(count: 2, coordinateSpace: .named(ZoomSpace.name))
                    .onEnded { value in model.toggleZoom(at: value.location) }
            )
            .onHover { model.pointerOverPreview = $0 }
        }
    }

    /// Tells the model the view size and the image proportions, which it needs for scrolling and zooming.
    private func note(_ size: CGSize) -> Bool {
        model.zoomViewport = size
        model.zoomContent = aspect
        return true
    }

    private func pan(_ rect: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard model.zoom > 1.001, rect.width > 0, rect.height > 0 else { return }
                if panStart == nil { panStart = model.zoomCenter }
                guard let start = panStart else { return }
                model.setZoomCenter(CGPoint(x: start.x - value.translation.width / rect.width,
                                            y: start.y - value.translation.height / rect.height))
            }
            .onEnded { _ in panStart = nil }
    }

    private var magnify: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if magnifyStart == nil { magnifyStart = model.zoom }
                model.setZoom((magnifyStart ?? 1) * value)
            }
            .onEnded { _ in magnifyStart = nil }
    }

    /// Only the part of the image that is on screen is drawn, so even a large zoom stays light.
    private func visiblePart(rect: CGRect, container: CGSize) -> (image: CGImage, frame: CGRect)? {
        guard rect.width > 0.5, rect.height > 0.5 else { return nil }
        let bounds = CGRect(origin: .zero, size: container)
        if bounds.contains(rect) { return (image, rect) }
        let visible = rect.intersection(bounds)
        guard !visible.isNull, visible.width > 0.5, visible.height > 0.5 else { return nil }
        let pw = CGFloat(image.width), ph = CGFloat(image.height)
        var crop = CGRect(x: (visible.minX - rect.minX) / rect.width * pw,
                          y: (visible.minY - rect.minY) / rect.height * ph,
                          width: visible.width / rect.width * pw,
                          height: visible.height / rect.height * ph).integral
        crop = crop.intersection(CGRect(x: 0, y: 0, width: pw, height: ph))
        guard !crop.isNull, crop.width >= 1, crop.height >= 1, let cut = image.cropping(to: crop) else { return nil }
        let frame = CGRect(x: rect.minX + crop.minX / pw * rect.width,
                           y: rect.minY + crop.minY / ph * rect.height,
                           width: crop.width / pw * rect.width,
                           height: crop.height / ph * rect.height)
        return (cut, frame)
    }
}

/// − / Fit / + buttons for the preview bar.
struct ZoomControls: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 4) {
            Button { model.zoomOut() } label: { Image(systemName: "minus.magnifyingglass") }
                .disabled(model.zoom <= 1.001)
                .help("Zoom out (⌘−)")
            Button { model.zoomToFit() } label: {
                Text(verbatim: model.zoomLabel)
                    .monospacedDigit()
                    .frame(minWidth: 34)
            }
            .help("Show the whole image (⌘0)")
            Button { model.zoomIn() } label: { Image(systemName: "plus.magnifyingglass") }
                .disabled(model.zoom >= AppModel.maxZoom - 0.01)
                .help("Zoom in (⌘+). You can also pinch, or double-click a spot.")
        }
        .buttonStyle(.borderless)
        .disabled(model.selectedItem == nil)
    }
}
