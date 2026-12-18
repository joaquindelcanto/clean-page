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
        editing = false
        pageAnimator.set(0)
        pull = .zero
        pullImage = nil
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
        guard let id = pageShown, flight == nil, !pageClosing else { return }
        pageClosing = true
        // The page may have been swiped to from one whose square is off screen: scroll the grid to it first.
        revealInGrid = id
        let item = items.first { $0.id == id }
        let image: UIImage? = pullImage ?? currentPicture
        // where the picture is now (zoomed in, or pulled down and smaller, included)
        let page: CGRect? = pullImage != nil ? pulledRect : image.flatMap { currentPictureRect(for: $0) }
        // a moment later the grid has scrolled and its squares know where they are
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            if let item, let image, let page, let grid = self.cellFrames[item.id], grid.width > 0 {
                self.flight = PageFlight(id: id, image: image, gridRect: grid, pageRect: page)
            }
            self.pageDebug = "close: flight \(self.flight != nil), page \(Int(self.pictureFrame.width))x\(Int(self.pictureFrame.height))"
            self.pageAnimator.run(to: 0) {
                self.pageShown = nil
                self.flight = nil
                self.pull = .zero
                self.pullImage = nil
                self.editing = false
                self.pageClosing = false
                self.revealInGrid = nil
                if self.selection == id { self.selection = nil }
            }
        }
    }

    /// The picture on screen as an image: the cleaned picture, or what stands in for it.
    var currentPicture: UIImage? {
        (previewMode == .cleaned ? preview.map { UIImage(cgImage: $0) } : nil)
            ?? standIn ?? selection.flatMap { stills[$0] } ?? selectedItem?.thumbnail
    }

    /// Where the picture on screen is drawn, zoom included.
    func currentPictureRect(for image: UIImage) -> CGRect? {
        preview != nil && pictureFrame.width > 0 ? pictureFrame : pageRect(for: image.size)
    }

    // MARK: pulling the picture down to close the page, as in Photos (user, Dec 18)
    // Only the picture follows the finger, getting smaller the further down it goes, while the rest of the page
    // (its bars and background) fades to show the grid. Let go far enough down and the page closes from there.

    func beginPull() {
        guard pullImage == nil, flight == nil, !pageClosing, let image = currentPicture,
              let rect = currentPictureRect(for: image) else { return }
        pullBase = rect
        pullImage = image
    }

    /// Back to where it was, then the page's own picture takes over again.
    func cancelPull() {
        guard pullImage != nil, !pageClosing else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { pull = .zero }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if self.pull == .zero, !self.pageClosing { self.pullImage = nil }
        }
    }

    /// How much the rest of the page has faded (0 … 1).
    var pullFade: CGFloat {
        let down: CGFloat = max(0, pull.height)
        return min(1, down / 260)
    }

    /// Where the pulled picture is: following the finger, and smaller the further down it goes.
    var pulledRect: CGRect {
        let down: CGFloat = max(0, pull.height)
        let s: CGFloat = 1 - min(0.45, down / 800)
        let w: CGFloat = pullBase.width * s
        let h: CGFloat = pullBase.height * s
        let x: CGFloat = pullBase.midX + pull.width - w / 2
        let y: CGFloat = pullBase.midY + pull.height - h / 2
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Where a picture of this shape sits on the page (the same place `ZoomableImage` puts it).
    func pageRect(for size: CGSize) -> CGRect? {
        guard previewFrame.width > 0, size.width > 0 else { return nil }
        return fitRect(size, in: previewFrame.size, inset: 6).offsetBy(dx: previewFrame.minX, dy: previewFrame.minY)
    }

    /// Called by `ZoomableImage` as it lays out. Nothing on screen depends on these, so they aren't published.
    func notePicture(area: CGRect, shown: CGRect?) {
        guard pullImage == nil else { return }    // while pulled down, keep where it was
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

/// The picture while it's pulled down: a white card with the picture fitted inside, where `pulledRect` says.
struct PulledPicture: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        GeometryReader { geo in
            if let image = model.pullImage, model.flight == nil {
                let origin: CGPoint = geo.frame(in: .global).origin
                let r: CGRect = model.pulledRect
                Color.white
                    .overlay { Image(uiImage: image).resizable().scaledToFit() }
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                    .frame(width: max(1, r.width), height: max(1, r.height))
                    .position(x: r.midX - origin.x, y: r.midY - origin.y)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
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
