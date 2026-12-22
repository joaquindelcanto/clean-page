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
                            ProgressView("Finding the page…")
                                .tint(.white)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                VStack(spacing: 12) {
                    Text("Does the outline follow the edges of the paper?")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 10) {
                        Button { showCorners = true } label: {
                            Label("Adjust Edges", systemImage: "perspective").frame(maxWidth: .infinity, minHeight: 36)
                        }
                        Button { showFeedback = true } label: {
                            Label("Report a Problem", systemImage: "exclamationmark.bubble").frame(maxWidth: .infinity, minHeight: 36)
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .disabled(!ready)
                    Button { done(true) } label: {
                        Text("Use Photo").font(.headline).frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(!ready)
                }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .background(Color(white: 0.07).ignoresSafeArea())
            .navigationTitle("Check the Page Edges")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(check.fromCamera ? "Retake" : "Choose Another") {
                        model.discardNewPage(check.id)
                        done(false)
                    }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showCorners) { CornersView().environmentObject(model) }
        .sheet(isPresented: $showFeedback) { FeedbackView(pageID: check.id).environmentObject(model) }
        .interactiveDismissDisabled()
    }

    /// The page as found: shaded outside, outlined, with a dot at each corner.
    private func outline(_ rect: CGRect) -> some View {
        Canvas { ctx, _ in
            let q = model.sessionQuad
            guard q.count == 4, model.photoSize.width > 0 else { return }
            let s = rect.width / model.photoSize.width
            let pts = q.map { CGPoint(x: rect.minX + $0.x * s, y: rect.minY + $0.y * s) }
            var page = Path()
            page.addLines(pts)
            page.closeSubpath()
            var shade = Path(rect)
            shade.addPath(page)
            ctx.fill(shade, with: .color(.black.opacity(0.5)), style: FillStyle(eoFill: true))
            ctx.stroke(page, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            for p in pts {
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(.white))
            }
        }
        .allowsHitTesting(false)
        .accessibilityLabel("The page's edges as found")
    }
}
