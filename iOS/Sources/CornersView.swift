import SwiftUI

/// Dragging the page corners by hand, with a magnifier that shows exactly where the corner lands.
struct CornersView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var quad: [CGPoint] = []         // photo pixels, top-left, top-right, bottom-right, bottom-left
    @State private var active: Int?
    @State private var dragStart: CGPoint = .zero    // where the dragged corner was, in view points
    @State private var edited = false

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let rect = fitRect(model.photoSize, in: geo.size, inset: 20)
                ZStack {
                    if let image = model.originalImage {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    }
                    if quad.count == 4 {
                        Canvas { ctx, size in
                            var outline = Path()
                            outline.addLines((0..<4).map { viewPoint($0, rect) })
                            outline.closeSubpath()
                            var shade = Path(rect)
                            shade.addPath(outline)
                            ctx.fill(shade, with: .color(.black.opacity(0.45)), style: FillStyle(eoFill: true))
                            ctx.stroke(outline, with: .color(.white), lineWidth: 2)
                        }
                        .allowsHitTesting(false)
                        ForEach(0..<4, id: \.self) { i in
                            handle(i, rect)
                        }
                        if let i = active, let image = model.originalImage {
                            let p = viewPoint(i, rect)
                            Loupe(image: image, rect: rect, point: p)
                                .position(loupePosition(p, in: geo.size))
                                .allowsHitTesting(false)
                        }
                    }
                }
                .coordinateSpace(name: "corners")
            }
            .background(Color(white: 0.07))
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 14) {
                    Text("Drag each dot to a corner of the paper. The magnifier shows exactly where it lands.")
                        .font(.subheadline)
                        .foregroundStyle(Color(white: 0.8))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    HStack(spacing: 10) {
                        Button {
                            edited = false
                            model.findPageAutomatically()
                        } label: { Text("Find Page Again").frame(maxWidth: .infinity, minHeight: 36) }
                        Button {
                            quad = model.wholePhotoQuad()
                            edited = true
                        } label: { Text("Use Whole Photo").frame(maxWidth: .infinity, minHeight: 36) }
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 12)
            }
            .navigationTitle("Page Corners")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if edited { model.setCorners(quad) }
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .onAppear { quad = model.sessionQuad }
        .onChange(of: model.sessionQuad) { _, q in if !edited { quad = q } }
    }

    private func viewPoint(_ i: Int, _ rect: CGRect) -> CGPoint {
        guard quad.count == 4, model.photoSize.width > 0 else { return .zero }
        let s = rect.width / model.photoSize.width
        return CGPoint(x: rect.minX + quad[i].x * s, y: rect.minY + quad[i].y * s)
    }

    private func handle(_ i: Int, _ rect: CGRect) -> some View {
        let p = viewPoint(i, rect)
        let isActive = active == i
        return Circle()
            .fill(Theme.accent.opacity(isActive ? 0.55 : 0.3))
            .overlay(Circle().stroke(isActive ? Theme.accent : .white, lineWidth: 3))
            .frame(width: isActive ? 30 : 24, height: isActive ? 30 : 24)
            .frame(width: 48, height: 48)
            .contentShape(Circle())
            .position(p)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("corners"))
                    .onChanged { v in
                        if active != i { active = i; dragStart = p }
                        let target = CGPoint(x: dragStart.x + v.translation.width, y: dragStart.y + v.translation.height)
                        let s = model.photoSize.width / max(rect.width, 1)
                        let x = min(max((target.x - rect.minX) * s, 0), model.photoSize.width)
                        let y = min(max((target.y - rect.minY) * s, 0), model.photoSize.height)
                        quad[i] = CGPoint(x: x, y: y)
                        edited = true
                    }
                    .onEnded { _ in active = nil }
            )
            .accessibilityLabel(["Top left corner", "Top right corner", "Bottom right corner", "Bottom left corner"][i])
    }

    /// Above the finger, or below it near the top of the screen.
    private func loupePosition(_ p: CGPoint, in size: CGSize) -> CGPoint {
        let r: CGFloat = 60, gap: CGFloat = 50
        var y = p.y - gap - r
        if y - r < 0 { y = p.y + gap + r }
        let x = min(max(p.x, r + 8), size.width - r - 8)
        return CGPoint(x: x, y: y)
    }
}

/// A circle showing the photo three times larger around `point`.
struct Loupe: View {
    let image: CGImage
    let rect: CGRect
    let point: CGPoint
    var zoom: CGFloat = 3
    var size: CGFloat = 120

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .frame(width: rect.width * zoom, height: rect.height * zoom)
                .offset(x: size / 2 - (point.x - rect.minX) * zoom, y: size / 2 - (point.y - rect.minY) * zoom)
        }
        .frame(width: size, height: size, alignment: .topLeading)
        .clipShape(Circle())
        .overlay {
            ZStack {
                Rectangle().fill(Theme.accent).frame(width: 2, height: 40)
                Rectangle().fill(Theme.accent).frame(width: 40, height: 2)
            }
        }
        .overlay(Circle().stroke(.white, lineWidth: 3))
        .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
    }
}
