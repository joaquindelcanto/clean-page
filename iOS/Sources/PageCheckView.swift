import SwiftUI

/// Right after a photo is taken or chosen (Dec 22): the photo with the page's edges as Clean Page found them,
/// before the cleaned picture. The edges can be accepted, adjusted by hand, reported as a problem, or the photo
/// retaken (or another chosen from the library), which removes the new page.
struct PageCheckView: View {
    @EnvironmentObject var model: AppModel
    let check: PageCheck
    let done: (_ accepted: Bool) -> Void

    @State private var showCorners = false
    @State private var showFeedback = false

    private var ready: Bool { model.selection == check.id && model.hasSession && model.originalImage != nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    let rect = fitRect(model.photoSize, in: geo.size, inset: 16)
                    ZStack {
                        if ready, let image = model.originalImage {
                            Image(decorative: image, scale: 1)
                                .resizable()
                                .frame(width: rect.width, height: rect.height)
                                .position(x: rect.midX, y: rect.midY)
                            outline(rect)
                        } else {
                            ProgressView()
                                .controlSize(.large)
                                .tint(.white)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Button {
                            model.discardNewPage(check.id)
                            done(false)
                        } label: {
                            Label(check.fromCamera ? "Retake" : "Other Photo",
                                  systemImage: check.fromCamera ? "arrow.counterclockwise" : "photo.on.rectangle.angled")
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        Button { showCorners = true } label: {
                            // one short word, so both buttons stay on one line and the same size (Dec 22)
                            Label("Adjust", systemImage: "perspective")
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .disabled(!ready)
                    }
                    .modifier(GlassButton(prominent: false))
                    .tint(.white)
                    Button { done(true) } label: {
                        Label("Capture Page", systemImage: "checkmark")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .modifier(GlassButton(prominent: true))
                    .tint(.green)
                    .disabled(!ready)
                }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .background(Color(white: 0.07).ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showCorners = true } label: { Label("Adjust Edges", systemImage: "perspective") }
                            .disabled(!ready)
                        Button { showFeedback = true } label: { Label("Report a Problem", systemImage: "exclamationmark.bubble") }
                            .disabled(!ready)
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More")
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showCorners) { CornersView().environmentObject(model) }
        .sheet(isPresented: $showFeedback) { FeedbackView(pageID: check.id).environmentObject(model) }
        .interactiveDismissDisabled()
    }

    /// The page as found: shaded outside, and an outline whose shades of blue keep flowing around it clockwise
    /// (still, when Reduce Motion is on).
    private func outline(_ rect: CGRect) -> some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let phase: Double = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate / Self.lap
            Canvas { ctx, _ in
                Self.draw(in: &ctx, quad: model.sessionQuad, photoSize: model.photoSize, rect: rect, phase: phase)
            }
        }
        .allowsHitTesting(false)
        .accessibilityLabel("The page's edges as found")
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static func draw(in ctx: inout GraphicsContext, quad q: [CGPoint], photoSize: CGSize, rect: CGRect, phase: Double) {
        guard q.count == 4, photoSize.width > 0 else { return }
        let s: CGFloat = rect.width / photoSize.width
        let pts: [CGPoint] = q.map { CGPoint(x: rect.minX + $0.x * s, y: rect.minY + $0.y * s) }   // clockwise from top left
        var page = Path()
        page.addLines(pts)
        page.closeSubpath()
        var shadeOutside = Path(rect)
        shadeOutside.addPath(page)
        ctx.fill(shadeOutside, with: .color(.black.opacity(0.5)), style: FillStyle(eoFill: true))

        var lengths: [CGFloat] = []
        for i in 0..<4 {
            let a = pts[i], b = pts[(i + 1) % 4]
            lengths.append(hypot(b.x - a.x, b.y - a.y))
        }
        let total: CGFloat = max(lengths.reduce(0, +), 1)
        let pieces: CGFloat = 160
        let style = StrokeStyle(lineWidth: 3.5, lineCap: .round)
        var walked: CGFloat = 0
        for i in 0..<4 {
            let a = pts[i], b = pts[(i + 1) % 4]
            let n = max(2, Int((pieces * lengths[i] / total).rounded()))
            for k in 0..<n {
                let t0 = CGFloat(k) / CGFloat(n), t1 = CGFloat(k + 1) / CGFloat(n)
                var seg = Path()
                seg.move(to: CGPoint(x: a.x + (b.x - a.x) * t0, y: a.y + (b.y - a.y) * t0))
                seg.addLine(to: CGPoint(x: a.x + (b.x - a.x) * t1, y: a.y + (b.y - a.y) * t1))
                let along = Double((walked + lengths[i] * (t0 + t1) / 2) / total)
                ctx.stroke(seg, with: .color(shade(along - phase)), style: style)
            }
            walked += lengths[i]
        }
    }

    /// Seconds for the light to go once around the page.
    private static let lap = 2.6

    /// The outline's colour at a point `x` of the way around (any number; one lap = 1), with the light's head at 0:
    /// a pale, bright blue at the head, fading to deep blue over a third of a lap behind it, all in the app's blue hue.
    private static func shade(_ x: Double) -> Color {
        var behind = (-x).truncatingRemainder(dividingBy: 1)     // how far behind the head, 0..<1
        if behind < 0 { behind += 1 }
        let glow = behind > 0.97 ? (behind - 0.97) / 0.03        // a soft front edge just ahead of the head
            : pow(max(0, 1 - behind / 0.34), 2)                  // the trail
        return Color(hue: 0.594, saturation: 1 - 0.7 * glow, brightness: 0.62 + 0.38 * glow)
    }
}

/// Apple's glass buttons (iOS 26 and later); the bordered styles before that.
private struct GlassButton: ViewModifier {
    let prominent: Bool
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            if prominent { content.buttonStyle(.glassProminent) } else { content.buttonStyle(.glass) }
        } else {
            if prominent { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        }
    }
}
