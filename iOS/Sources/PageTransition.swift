import SwiftUI

// iPhone: opening a page grows its picture out of its square in the grid, and closing shrinks it back in.
// This is Clean Page's own animation (user, Dec 17) in place of SwiftUI's zoom transition, which since iOS 26
// jumps at the start and can't be lined up from an app. A copy of the picture travels between the grid square and
// the page (`flight`), while the page fades in or out around it; both follow `pageAnimator.progress` (0 = grid,
// 1 = page), which a display link moves frame by frame (SwiftUI animations of the model skipped the start).

/// The picture travelling between its grid square and the page.
struct PageFlight: Equatable {
    let id: UUID
    let image: UIImage
    var gridRect: CGRect          // the white square in the grid, on screen
    var pageRect: CGRect          // where the picture is on the page, on screen
}

extension AppModel {

    /// Opens a page, growing it out of its grid square when that square is on screen.
    func openPage(_ id: UUID) {
        guard pageShown == nil, let item = items.first(where: { $0.id == id }) else {
            selection = id
            return
        }
        selection = id
        pageShown = id
        pageAnimator.set(0)
        pageDrag = 0
        // the sharp saved copy if there is one, so the picture isn't blurry while it grows
        let image = UIImage(contentsOfFile: item.standInURL.path)?.preparingForDisplay() ?? item.thumbnail
        if let image, let grid = cellFrames[id], grid.width > 0 {
            flight = PageFlight(id: id, image: image, gridRect: grid, pageRect: pageRect(for: image.size) ?? grid)
        }
        pageDebug = "open: image \(image != nil), cell \(cellFrames[id].map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "none"), cells \(cellFrames.count), flight \(flight != nil)"
        // A moment later the page has been laid out, so the picture's place on it is known exactly, and the
        // travelling picture has been drawn once in its grid square. (Started at once, SwiftUI would add the
        // travelling picture already at the end of its journey, faded in.)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            if var f = self.flight, let r = self.pageRect(for: f.image.size) {
                f.pageRect = r
                self.flight = f
            }
            self.pageAnimator.run(to: 1) { self.flight = nil }
        }
    }

    /// Closes the page, shrinking its picture back into its grid square.
    func closePage() {
        guard let id = pageShown, flight == nil else { return }
        let item = items.first { $0.id == id }
        let image: UIImage? = (previewMode == .cleaned ? preview.map { UIImage(cgImage: $0) } : nil)
            ?? standIn ?? item?.thumbnail
        if let item, let image, let grid = cellFrames[item.id], grid.width > 0 {
            // where the picture is now (zoomed in or pulled from the edge included)
            var page = preview != nil && pictureFrame.width > 0 ? pictureFrame : (pageRect(for: image.size) ?? grid)
            page = page.offsetBy(dx: pageDrag, dy: 0)
            flight = PageFlight(id: id, image: image, gridRect: grid, pageRect: page)
        }
        pageDebug = "close: flight \(flight != nil), page \(Int(pictureFrame.width))x\(Int(pictureFrame.height))"
        // as when opening: the travelling picture is drawn once where it starts before it moves
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            self.pageAnimator.run(to: 0) {
                self.pageShown = nil
                self.flight = nil
                self.pageDrag = 0
                if self.selection == id { self.selection = nil }
            }
        }
    }

    /// Where a picture of this shape sits on the page (the same place `ZoomableImage` puts it).
    func pageRect(for size: CGSize) -> CGRect? {
        guard previewFrame.width > 0, size.width > 0 else { return nil }
        return fitRect(size, in: previewFrame.size, inset: 6).offsetBy(dx: previewFrame.minX, dy: previewFrame.minY)
    }

    /// Called by `ZoomableImage` as it lays out. Nothing on screen depends on these, so they aren't published.
    func notePicture(area: CGRect, shown: CGRect?) {
        guard pageDrag == 0 else { return }       // while pulled from the edge, keep where it was
        previewFrame = area
        pictureFrame = shown ?? .zero
    }
}

/// The travelling picture: a white card with the picture fitted inside, moving and resizing from the grid square
/// (progress 0) to its place on the page (progress 1).
struct FlyingPicture: View {
    let flight: PageFlight
    @ObservedObject var animator: PageAnimator

    var body: some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            let a = flight.gridRect, b = flight.pageRect, t = animator.progress
            let r = CGRect(x: a.minX + (b.minX - a.minX) * t, y: a.minY + (b.minY - a.minY) * t,
                           width: a.width + (b.width - a.width) * t, height: a.height + (b.height - a.height) * t)
            Color.white
                .overlay { Image(uiImage: flight.image).resizable().scaledToFit() }
                .clipShape(RoundedRectangle(cornerRadius: 10 * max(0, 1 - t), style: .continuous))
                .shadow(color: .black.opacity(0.12 + 0.06 * t), radius: 2 + 4 * t, y: 1 + t)
                .frame(width: max(1, r.width), height: max(1, r.height))
                .position(x: r.midX - origin.x, y: r.midY - origin.y)
        }
        .ignoresSafeArea()
    }
}

/// A strip along the left edge of the page: pulling it to the right takes the page back to the grid, as the
/// usual back swipe does. The page follows the finger.
struct BackSwipeEdge: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Color.clear
            .frame(width: 22)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .onChanged { v in
                        guard model.flight == nil else { return }
                        model.pageDrag = max(0, v.translation.width)
                    }
                    .onEnded { v in
                        guard model.flight == nil else { return }
                        if v.translation.width > 110 || v.predictedEndTranslation.width > 280 {
                            model.closePage()
                        } else {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { model.pageDrag = 0 }
                        }
                    }
            )
            .accessibilityHidden(true)
    }
}

/// Moves the page's open/close progress smoothly, one display frame at a time, like a spring that starts from rest
/// and settles without bouncing. `-CPSlow YES` (the build check's filmed run) makes it eight times slower.
final class PageAnimator: NSObject, ObservableObject {
    @Published private(set) var progress: CGFloat = 0
    private var link: CADisplayLink?
    private var from: CGFloat = 0, to: CGFloat = 0, start: CFTimeInterval = 0
    private var done: (() -> Void)?
    private let slow: Double = UserDefaults.standard.bool(forKey: "CPSlow") ? 8 : 1
    private var duration: Double { 0.34 * slow }
    private var omega: Double { 18 / slow }          // stiffness: about 95% of the way in a quarter of a second

    /// Jumps straight to a value, stopping any movement (its completion isn't called).
    func set(_ value: CGFloat) {
        link?.invalidate(); link = nil; done = nil
        progress = value
    }

    func run(to target: CGFloat, completion: @escaping () -> Void) {
        link?.invalidate()
        from = progress; to = target; done = completion; start = CACurrentMediaTime()
        let l = CADisplayLink(target: self, selector: #selector(step(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func step(_ l: CADisplayLink) {
        let t = CACurrentMediaTime() - start
        // a critically damped spring from rest, scaled to land exactly at the end (no last-frame jump)
        let spring = { (s: Double) in 1 - (1 + self.omega * s) * exp(-self.omega * s) }
        let x = t >= duration ? 1 : spring(t) / spring(duration)
        progress = from + (to - from) * CGFloat(x)
        if t >= duration {
            l.invalidate(); link = nil
            let d = done; done = nil
            d?()
        }
    }
}
