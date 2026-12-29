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
    // Capture Page (Dec 22): the photo's page is straightened into the cleaned page's place, the cleaned page fades
    // in, and the name field appears on the same screen; Continue fades into the page itself.
    @State private var morph = false            // the photo's page bends onto where the page lies in the cleaned picture
    @State private var showResult = false       // the cleaned picture fades in over it at the same time
    @State private var naming = false           // the name field instead of the buttons
    @State private var name = ""
    @FocusState private var nameFocused: Bool
    @State private var resultFrame: CGRect = .zero   // where the cleaned page is, on screen (for the fade into the page)

    private var ready: Bool { model.selection == check.id && model.hasSession && model.originalImage != nil }
    private var busy: Bool { morph || showResult || naming }
    private var cleaned: CGImage? { model.previewMode == .cleaned ? model.preview : nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    let rect = fitRect(model.photoSize, in: geo.size, inset: 16)
                    let target = targetRect(in: geo.size)          // the photo's page lands here ...
                    let landing = finalRect(in: geo.size)          // ... inside the cleaned picture's place
                    ZStack {
                        if ready, let image = model.originalImage {
                            if !showResult || !naming {
                                ZStack {
                                    Image(decorative: image, scale: 1)
                                        .resizable()
                                        .frame(width: rect.width, height: rect.height)
                                        .position(x: rect.midX, y: rect.midY)
                                    outline(rect).opacity(busy ? 0 : 1)
                                    outside(rect).opacity(morph ? 1 : 0)
                                }
                                .frame(width: geo.size.width, height: geo.size.height)
                                .modifier(QuadWarp(t: morph ? 1 : 0, from: quadOnScreen(rect), to: corners(of: target)))
                                .opacity(showResult ? 0 : 1)
                            }
                            if let cleaned {
                                let r2 = landing
                                Image(decorative: cleaned, scale: 1)
                                    .resizable()
                                    .frame(width: r2.width, height: r2.height)
                                    .position(x: r2.midX, y: r2.midY)
                                    .opacity(showResult ? 1 : 0)
                                    .onAppear { resultFrame = r2.offsetBy(dx: geo.frame(in: .global).minX, dy: geo.frame(in: .global).minY) }
                                    .onChange(of: r2) { _, r in resultFrame = r.offsetBy(dx: geo.frame(in: .global).minX, dy: geo.frame(in: .global).minY) }
                            }
                        } else {
                            ProgressView()
                                .controlSize(.large)
                                .tint(.white)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                ZStack {
                    buttons
                        .opacity(busy ? 0 : 1)
                        .allowsHitTesting(!busy)
                    if naming { nameField.transition(.opacity) }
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
                    .opacity(busy ? 0 : 1)
                    .disabled(busy)
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showCorners) { CornersView().environmentObject(model) }
        .sheet(isPresented: $showFeedback) { FeedbackView(pageID: check.id).environmentObject(model) }
        .interactiveDismissDisabled()
        .onAppear { if ready && cleaned == nil { model.refreshPreview() } }
        .onChange(of: ready) { _, r in if r && cleaned == nil { model.refreshPreview() } }
    }

    private var buttons: some View {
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
            Button { capturePage() } label: {
                Label("Capture Page", systemImage: "checkmark")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .modifier(GlassButton(prominent: true))
            .tint(.green)
            .disabled(!ready || cleaned == nil)
        }
    }

    /// Naming the page, on this same screen (it used to be a separate screen sliding up over the picture).
    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Name this page")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                TextField(model.items.first(where: { $0.id == check.id })?.name ?? "", text: $name)
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .onSubmit(finish)
                    .textInputAutocapitalization(.words)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                Button(action: finish) {
                    Text("Continue")
                        .font(.headline)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .frame(minHeight: 36)
                }
                .modifier(GlassButton(prominent: true))
                .tint(Theme.accent)
            }
        }
        .frame(maxWidth: 600)
    }

    /// Capture Page, in one motion: the photo's page bends straight onto exactly where the page lies in the cleaned
    /// picture, while the cleaned picture (with its margins) fades in over it, so it lands on the result; then the
    /// name field appears.
    private func capturePage() {
        guard cleaned != nil else { return }
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.3)) { showResult = true }
        } else {
            withAnimation(.easeInOut(duration: 0.75)) { morph = true }
            withAnimation(.easeInOut(duration: 0.5).delay(0.25)) { showResult = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.35 : 0.8)) {
            withAnimation(.easeInOut(duration: 0.3)) { naming = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { nameFocused = true }
        }
    }

    /// Continue: keep the name, then close without sliding and fade from this picture into the page itself.
    private func finish() {
        if let item = model.items.first(where: { $0.id == check.id }) { model.rename(item, to: name) }
        nameFocused = false
        model.pageNamedInCheck(check.id)
        if let cleaned { model.handoff = Handoff(image: cleaned, frame: resultFrame) }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { done(true) }
    }

    /// Where the cleaned picture goes: as large as fits.
    private func finalRect(in size: CGSize) -> CGRect {
        if let c = cleaned { return fitRect(CGSize(width: c.width, height: c.height), in: size, inset: 16) }
        return fitRect(model.photoSize, in: size, inset: 16)
    }

    /// Where the photo's page lands: where the whole page lies within the cleaned picture (past its edges where
    /// the picture is cropped).
    private func targetRect(in size: CGSize) -> CGRect {
        let f = finalRect(in: size)
        if cleaned != nil, let p = model.pageInPicture {
            return CGRect(x: f.minX + p.minX * f.width, y: f.minY + p.minY * f.height, width: p.width * f.width, height: p.height * f.height)
        }
        return f
    }

    private func quadOnScreen(_ rect: CGRect) -> [CGPoint] {
        let q = model.sessionQuad
        guard q.count == 4, model.photoSize.width > 0 else { return corners(of: rect) }
        let s = rect.width / model.photoSize.width
        return q.map { CGPoint(x: rect.minX + $0.x * s, y: rect.minY + $0.y * s) }
    }

    private func corners(of r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
    }

    /// Dark outside the page's outline (fades in as the page straightens).
    private func outside(_ rect: CGRect) -> some View {
        Canvas { ctx, size in
            let q = model.sessionQuad
            guard q.count == 4, model.photoSize.width > 0 else { return }
            let s = rect.width / model.photoSize.width
            var page = Path()
            page.addLines(q.map { CGPoint(x: rect.minX + $0.x * s, y: rect.minY + $0.y * s) })
            page.closeSubpath()
            var all = Path(CGRect(origin: .zero, size: size).insetBy(dx: -4000, dy: -4000))
            all.addPath(page)
            ctx.fill(all, with: .color(Color(white: 0.07)), style: FillStyle(eoFill: true))
        }
        .allowsHitTesting(false)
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

/// Bends a view so the four points `from` land on `to`, a share `t` of the way (a perspective transform through
/// the in-between corners, so the photo's page straightens smoothly).
struct QuadWarp: GeometryEffect {
    var t: CGFloat
    let from: [CGPoint]
    let to: [CGPoint]
    var animatableData: CGFloat { get { t } set { t = newValue } }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard t > 0.0001, from.count == 4, to.count == 4 else { return ProjectionTransform() }
        let mid = (0..<4).map { CGPoint(x: from[$0].x + (to[$0].x - from[$0].x) * t, y: from[$0].y + (to[$0].y - from[$0].y) * t) }
        guard let h = Self.homography(from, mid) else { return ProjectionTransform() }
        // h maps column vectors (x, y, 1); ProjectionTransform multiplies row vectors, so it takes the transpose
        var m = ProjectionTransform()
        m.m11 = h[0]; m.m21 = h[1]; m.m31 = h[2]
        m.m12 = h[3]; m.m22 = h[4]; m.m32 = h[5]
        m.m13 = h[6]; m.m23 = h[7]; m.m33 = 1
        return m
    }

    /// The 3x3 perspective transform (row by row, last entry 1) taking four points to four others.
    static func homography(_ a: [CGPoint], _ b: [CGPoint]) -> [CGFloat]? {
        var M = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
        for i in 0..<4 {
            let x = Double(a[i].x), y = Double(a[i].y), u = Double(b[i].x), v = Double(b[i].y)
            M[2 * i] = [x, y, 1, 0, 0, 0, -u * x, -u * y, u]
            M[2 * i + 1] = [0, 0, 0, x, y, 1, -v * x, -v * y, v]
        }
        for k in 0..<8 {
            var p = k
            for r in (k + 1)..<8 where abs(M[r][k]) > abs(M[p][k]) { p = r }
            if abs(M[p][k]) < 1e-12 { return nil }
            M.swapAt(k, p)
            for r in 0..<8 where r != k {
                let f = M[r][k] / M[k][k]
                if f != 0 { for c in k..<9 { M[r][c] -= f * M[k][c] } }
            }
        }
        return (0..<8).map { CGFloat(M[$0][8] / M[$0][$0]) }
    }
}

/// The last picture of the page check, laid over everything while it fades into the page beneath (Dec 22).
struct Handoff: Identifiable {
    let id = UUID()
    let image: CGImage
    let frame: CGRect          // on screen
}

struct HandoffView: View {
    let handoff: Handoff
    @State private var shown = true
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(white: 0.07)
            Image(decorative: handoff.image, scale: 1)
                .resizable()
                .frame(width: handoff.frame.width, height: handoff.frame.height)
                .position(x: handoff.frame.midX, y: handoff.frame.midY)
        }
        .ignoresSafeArea()
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(false)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation(.easeOut(duration: 0.45)) { shown = false } } }
    }
}
