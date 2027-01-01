import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import Vision
import UniformTypeIdentifiers

/// A plain RGBA8 (sRGB) bitmap, top row first.
final class PixelBuffer {
    let width: Int
    let height: Int
    let ptr: UnsafeMutablePointer<UInt8>
    var stride: Int { width * 4 }

    init(width: Int, height: Int) {
        let w = max(1, width), h = max(1, height)
        self.width = w
        self.height = h
        ptr = UnsafeMutablePointer<UInt8>.allocate(capacity: w * h * 4)
        ptr.initialize(repeating: 255, count: w * h * 4)
    }

    deinit { ptr.deallocate() }

    func cgImage(alpha: Bool = false) -> CGImage? {
        let data = Data(bytes: ptr, count: width * height * 4) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        let info = CGBitmapInfo(rawValue: (alpha ? CGImageAlphaInfo.last : CGImageAlphaInfo.noneSkipLast).rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: Engine.srgb, bitmapInfo: info, provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    func resized(width w: Int, height h: Int) -> PixelBuffer {
        let out = PixelBuffer(width: w, height: h)
        cp_resize(ptr, Int32(width), Int32(height), Int32(stride), out.ptr, Int32(out.width), Int32(out.height), Int32(out.stride))
        return out
    }

    /// Quarter turns clockwise, pixel for pixel (nothing is resampled).
    func rotated(_ turns: Int) -> PixelBuffer {
        let t = ((turns % 4) + 4) % 4
        if t == 0 { return self }
        let out = t % 2 == 1 ? PixelBuffer(width: height, height: width) : PixelBuffer(width: width, height: height)
        cp_rotate90(ptr, Int32(width), Int32(height), Int32(stride), Int32(t), out.ptr, Int32(out.stride))
        return out
    }
}

/// Per-photo adjustments.
struct PhotoSettings: Equatable {
    var keepPage = false          // keep the page as photographed instead of centring the artwork
    var margin = 0.20             // fraction of the artwork's size
    var whitening = 0.5           // 0...1
    // New pages start a little punchier: where the owner set the sliders (idea report 3f660324, Dec 30, 2026).
    // Reset goes back to these. Saved pages keep the values stored with them.
    var contrast = 1.3
    var vividness = 1.22
    /// What contrast and vividness were before these defaults: used for a project file that doesn't say.
    static let olderNeutral = 1.0
    // Per-side margin in "Center artwork" mode. nil = decide automatically (no margin where the artwork runs off the page).
    var marginL: Bool? = nil
    var marginR: Bool? = nil
    var marginT: Bool? = nil
    var marginB: Bool? = nil
    // Print size in inches for this piece.
    var printWidth = 8.0
    var printHeight = 10.0
    var printMatchOrientation = true  // turn the size sideways for artwork that is wider than it is tall

    var printSpec: PrintSpec { PrintSpec(width: printWidth, height: printHeight, matchOrientation: printMatchOrientation) }

    var tone: CPTone {
        let k0 = Float(0.975 - 0.12 * whitening)
        return CPTone(knee0: k0, knee1: k0 + 0.06, contrast: Float(contrast), saturation: Float(vividness))
    }
}

/// A print size in inches, as the user typed it.
struct PrintSpec: Equatable {
    var width: Double
    var height: Double
    var matchOrientation: Bool       // turn the size to match each artwork (portrait or landscape)

    static let maxDPI = 600.0        // more is never needed for a print; keeps files a sensible size

    var isValid: Bool {
        width.isFinite && height.isFinite && width >= 0.5 && height >= 0.5 && width <= 100 && height <= 100
    }

    /// The size used for artwork framed as `region`: turned if needed so its orientation matches.
    func oriented(for region: CPRect) -> (width: Double, height: Double) {
        guard matchOrientation, region.w != region.h else { return (width, height) }
        let artLandscape = region.w > region.h
        let sizeLandscape = width > height
        return artLandscape == sizeLandscape || width == height ? (width, height) : (height, width)
    }

    /// "8 x 10 in", "8.5 x 11 in" (an ASCII x so it can be used in file names).
    static func label(_ w: Double, _ h: Double, times: String = "x") -> String {
        inches(w) + " " + times + " " + inches(h) + " in"
    }

    static func inches(_ v: Double) -> String {
        if abs(v - v.rounded()) < 0.005 { return String(Int(v.rounded())) }
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
}

/// What a print of one photo will be: its size in inches and its resolution.
struct PrintInfo {
    let width: Double
    let height: Double
    let nativeDPI: Double            // the resolution the photo actually has at this size
    var savedDPI: Int { max(1, Int(min(nativeDPI, PrintSpec.maxDPI))) }

    var quality: String {
        switch nativeDPI {
        case 300...: return "great for printing"
        case 200..<300: return "good for printing"
        case 150..<200: return "fine for casual prints"
        default: return "low; the print may look soft"
        }
    }
}

enum OutputKind: Equatable { case main, instagram, print(PrintSpec) }

enum Engine {
    static let context = CIContext(options: [.cacheIntermediates: false])
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    // MARK: loading

    /// Loads a photo upright, then applies `rotation` quarter turns clockwise.
    static func loadCI(_ url: URL, rotation: Int = 0) -> CIImage? {
        guard var img = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return nil }
        var e = img.extent
        if e.isInfinite || e.isEmpty { return nil }
        img = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        let turns = ((rotation % 4) + 4) % 4
        for _ in 0..<turns {
            // a quarter turn clockwise (Core Image's y axis points up): (x, y) -> (y, width - x)
            img = img.transformed(by: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: img.extent.width))
            e = img.extent
            img = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        }
        return img
    }

    /// Draw a Core Image image into an RGBA8 sRGB bitmap, optionally shrunk so its long side is at most `maxSide`.
    static func rasterize(_ image: CIImage, maxSide: CGFloat? = nil) -> PixelBuffer? {
        var img = image
        if let m = maxSide {
            let s = m / max(img.extent.width, img.extent.height)
            if s < 1, let f = CIFilter(name: "CILanczosScaleTransform") {
                f.setValue(img, forKey: kCIInputImageKey)
                f.setValue(s, forKey: kCIInputScaleKey)
                f.setValue(1.0, forKey: kCIInputAspectRatioKey)
                if let o = f.outputImage { img = o }
            }
        }
        let e = img.extent
        let x0 = ceil(e.minX), y0 = ceil(e.minY), x1 = floor(e.maxX), y1 = floor(e.maxY)
        let w = Int(x1 - x0), h = Int(y1 - y0)
        guard w > 1, h > 1 else { return nil }
        let rect = CGRect(x: x0, y: y0, width: CGFloat(w), height: CGFloat(h))
        guard let cg = context.createCGImage(img, from: rect, format: .RGBA8, colorSpace: srgb) else { return nil }
        let buf = PixelBuffer(width: w, height: h)
        guard let ctx = CGContext(data: buf.ptr, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    static func thumbnail(_ url: URL, size: Int = 160) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: size]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    // MARK: finding the page

    static func wholeFrame(_ size: CGSize) -> [CGPoint] {
        [CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: 0), CGPoint(x: size.width, y: size.height), CGPoint(x: 0, y: size.height)]
    }

    static func isWholeFrame(_ quad: [CGPoint], _ size: CGSize) -> Bool {
        let full = wholeFrame(size)
        guard quad.count == 4 else { return true }
        for i in 0..<4 where abs(quad[i].x - full[i].x) > 1.5 || abs(quad[i].y - full[i].y) > 1.5 { return false }
        return true
    }

    /// Corners (top-left, top-right, bottom-right, bottom-left, origin top left) after `turns` quarter turns clockwise
    /// of a photo that measured `size` before turning.
    static func turnQuad(_ quad: [CGPoint], turns: Int, size: CGSize) -> [CGPoint] {
        var q = quad, s = size
        for _ in 0..<(((turns % 4) + 4) % 4) {
            let f = { (p: CGPoint) in CGPoint(x: s.height - p.y, y: p.x) }
            q = [f(q[3]), f(q[0]), f(q[1]), f(q[2])]
            s = CGSize(width: s.height, height: s.width)
        }
        return q
    }

    /// The opposite of `turnQuad`: corners on the turned photo back to the photo as taken, which measured `size`.
    static func unturnQuad(_ quad: [CGPoint], turns: Int, size: CGSize) -> [CGPoint] {
        let t = ((turns % 4) + 4) % 4
        var q = quad
        for k in stride(from: t - 1, through: 0, by: -1) {
            let before = k % 2 == 0 ? size : CGSize(width: size.height, height: size.width)   // size before turn k
            let g = { (p: CGPoint) in CGPoint(x: p.y, y: before.height - p.x) }
            q = [g(q[1]), g(q[2]), g(q[3]), g(q[0])]
        }
        return q
    }

    /// The bare surface made transparent, in place: white paper, or a kept surface such as a chalkboard (Dec 22).
    static func makeTransparent(_ b: PixelBuffer, session s: PageSession, settings: PhotoSettings) {
        var a = s.analysis, tone = settings.tone
        cp_surface_to_alpha(&a, &tone, b.ptr, Int32(b.width), Int32(b.height), Int32(b.stride))
    }

    /// Page corners (top-left, top-right, bottom-right, bottom-left) in photo pixels, origin at the top left.
    static func detectPage(_ image: CIImage) -> [CGPoint] {
        let size = image.extent.size
        let full = wholeFrame(size)
        guard let small = rasterize(image, maxSide: 1280) else { return full }
        let sx = size.width / CGFloat(small.width), sy = size.height / CGFloat(small.height)
        // the bright-paper outline and the any-surface one (Dec 22: a chalkboard on a wooden table), already scored
        var qs = [Float](repeating: 0, count: 16), scores = [Float](repeating: 0, count: 2)
        var fills: Int32 = 0
        let n = Int(cp_page_candidates(small.ptr, Int32(small.width), Int32(small.height), Int32(small.stride), &qs, &scores, &fills))
        if n == 0 && fills == 1 { return full }                 // the paper fills the frame
        var best: [CGPoint]? = nil
        var bestScore = 0.3
        for k in 0..<n where Double(scores[k]) > bestScore {
            bestScore = Double(scores[k])
            best = (0..<4).map { CGPoint(x: CGFloat(qs[8 * k + 2 * $0]), y: CGFloat(qs[8 * k + 2 * $0 + 1])) }
        }
        // Apple's document finder, scored the same way: on edges of any colour, or as bright paper as before
        if let v = visionQuad(image) {
            let c = v.map { CGPoint(x: $0.x / sx, y: $0.y / sy) }
            var flat = [Float](repeating: 0, count: 8)
            for i in 0..<4 { flat[2 * i] = Float(c[i].x); flat[2 * i + 1] = Float(c[i].y) }
            var score = Double(cp_surface_score(&flat, small.ptr, Int32(small.width), Int32(small.height), Int32(small.stride)))
            let bright = edgeScore(c, small)
            if bright > 0.3 { score = max(score, bright) }
            if score > bestScore { bestScore = score; best = c }
        }
        guard let b = best else { return full }
        return b.map { CGPoint(x: min(max($0.x * sx, 0), size.width), y: min(max($0.y * sy, 0), size.height)) }
    }

    /// Apple's built-in document detector.
    static func visionQuad(_ image: CIImage) -> [CGPoint]? {
        let request = VNDetectDocumentSegmentationRequest()
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        guard let o = request.results?.first, o.confidence > 0.4 else { return nil }
        let w = image.extent.width, h = image.extent.height
        let pts = [o.topLeft, o.topRight, o.bottomRight, o.bottomLeft].map { CGPoint(x: $0.x * w, y: (1 - $0.y) * h) }
        let area = polygonArea(pts)
        if area < 0.12 * w * h || area > 0.97 * w * h { return nil }
        return pts
    }

    static func polygonArea(_ p: [CGPoint]) -> CGFloat {
        var a: CGFloat = 0
        for i in 0..<p.count {
            let j = (i + 1) % p.count
            a += p[i].x * p[j].y - p[j].x * p[i].y
        }
        return abs(a) / 2
    }

    /// How well an outline sits on a paper edge: the share of border samples that are clearly brighter inside than outside.
    static func edgeScore(_ q: [CGPoint], _ b: PixelBuffer) -> Double {
        guard q.count == 4 else { return 0 }
        let cx = q.map { $0.x }.reduce(0, +) / 4, cy = q.map { $0.y }.reduce(0, +) / 4
        let d = 0.02 * CGFloat(max(b.width, b.height))
        var good = 0.0, total = 0.0
        for i in 0..<4 {
            let p0 = q[i], p1 = q[(i + 1) % 4]
            var nx = -(p1.y - p0.y), ny = p1.x - p0.x
            let len = max(1e-6, (nx * nx + ny * ny).squareRoot())
            nx /= len; ny /= len
            for k in 1..<20 {
                let t = CGFloat(k) / 20
                let p = CGPoint(x: p0.x + (p1.x - p0.x) * t, y: p0.y + (p1.y - p0.y) * t)
                var ax = nx, ay = ny
                if (cx - p.x) * ax + (cy - p.y) * ay < 0 { ax = -ax; ay = -ay }      // point the normal inward
                total += 1
                guard let inside = luminance(b, p.x + ax * d, p.y + ay * d) else { continue }
                if let outside = luminance(b, p.x - ax * d, p.y - ay * d) {
                    if inside - outside > 12 { good += 1 }
                } else {
                    good += 0.6                                                      // edge runs along the frame
                }
            }
        }
        return total > 0 ? good / total : 0
    }

    static func luminance(_ b: PixelBuffer, _ x: CGFloat, _ y: CGFloat) -> Double? {
        let xi = Int(x), yi = Int(y)
        guard xi >= 0, yi >= 0, xi < b.width, yi < b.height else { return nil }
        let p = b.ptr + yi * b.stride + xi * 4
        return (Double(p[0]) + Double(p[1]) + Double(p[2])) / 3
    }

    /// Straighten the page to a rectangle. `inset` (a fraction of the page size) shaves the outline inward;
    /// used for automatically found outlines, never for corners the user placed.
    static func straighten(_ image: CIImage, quad: [CGPoint], inset insetFraction: CGFloat) -> CIImage {
        let size = image.extent.size
        if isWholeFrame(quad, size) { return image }
        guard let f = CIFilter(name: "CIPerspectiveCorrection") else { return image }
        func v(_ p: CGPoint) -> CIVector { CIVector(x: p.x, y: size.height - p.y) }   // Core Image's origin is bottom-left
        f.setValue(image, forKey: kCIInputImageKey)
        f.setValue(v(quad[0]), forKey: "inputTopLeft")
        f.setValue(v(quad[1]), forKey: "inputTopRight")
        f.setValue(v(quad[2]), forKey: "inputBottomRight")
        f.setValue(v(quad[3]), forKey: "inputBottomLeft")
        guard let out = f.outputImage else { return image }
        let e = out.extent
        if e.isInfinite || e.isEmpty || e.width < 16 || e.height < 16 { return image }
        let inset = insetFraction * max(e.width, e.height)
        return inset > 0 ? out.cropped(to: e.insetBy(dx: inset, dy: inset)) : out
    }

    // MARK: rendering

    /// The analysis with the user's per-side margin choices applied.
    static func adjustedAnalysis(_ s: PageSession, _ settings: PhotoSettings) -> CPAnalysis {
        var a = s.analysis
        if let m = settings.marginL { a.bleedL = m ? 0 : 1 }
        if let m = settings.marginR { a.bleedR = m ? 0 : 1 }
        if let m = settings.marginT { a.bleedT = m ? 0 : 1 }
        if let m = settings.marginB { a.bleedB = m ? 0 : 1 }
        return a
    }

    /// The print region in page pixels (full resolution when `full`) and the size in inches it stands for.
    static func printLayout(_ s: PageSession, settings: PhotoSettings, spec: PrintSpec, full: Bool) -> (rect: CPRect, width: Double, height: Double)? {
        guard spec.isValid else { return nil }
        let src = full ? s.page : s.preview
        var a = adjustedAnalysis(s, settings)
        var mainR = CPRect(), igR = CPRect(), r = CPRect()
        let keep: Int32 = settings.keepPage ? 1 : 0
        cp_layout(&a, Int32(src.width), Int32(src.height), keep, Float(settings.margin), &mainR, &igR)
        let size = spec.oriented(for: mainR)
        cp_layout_fit(&a, Int32(src.width), Int32(src.height), keep, Float(settings.margin), size.width / size.height, &r)
        guard r.w > 0, r.h > 0 else { return nil }
        return (r, size.width, size.height)
    }

    /// Size and resolution of the print version of this photo.
    static func printInfo(_ s: PageSession, settings: PhotoSettings, spec: PrintSpec) -> PrintInfo? {
        guard let p = printLayout(s, settings: settings, spec: spec, full: true) else { return nil }
        return PrintInfo(width: p.width, height: p.height, nativeDPI: Double(p.rect.w) / p.width)
    }

    /// Where the whole straightened page lies in the cleaned picture, as fractions of the picture's width and height
    /// (it can reach past the edges where the picture is cropped, or sit inside margins). Used to bend the photo's page
    /// exactly onto the cleaned picture (Dec 29).
    static func pageInPicture(_ s: PageSession, settings: PhotoSettings) -> CGRect? {
        let src = s.preview
        var a = adjustedAnalysis(s, settings)
        var mainR = CPRect(), igR = CPRect()
        cp_layout(&a, Int32(src.width), Int32(src.height), settings.keepPage ? 1 : 0, Float(settings.margin), &mainR, &igR)
        guard mainR.w > 0, mainR.h > 0 else { return nil }
        let w = CGFloat(mainR.w), h = CGFloat(mainR.h)
        return CGRect(x: -CGFloat(mainR.x) / w, y: -CGFloat(mainR.y) / h, width: CGFloat(src.width) / w, height: CGFloat(src.height) / h)
    }

    static func render(_ s: PageSession, settings: PhotoSettings, full: Bool, output: OutputKind) -> PixelBuffer? {
        let src = full ? s.page : s.preview
        var a = adjustedAnalysis(s, settings)
        var mainR = CPRect(), igR = CPRect()
        cp_layout(&a, Int32(src.width), Int32(src.height), settings.keepPage ? 1 : 0, Float(settings.margin), &mainR, &igR)
        var r = mainR
        if output == .instagram { r = igR }
        if case .print(let spec) = output {
            guard let p = printLayout(s, settings: settings, spec: spec, full: full) else { return nil }
            r = p.rect
        }
        guard r.w > 0, r.h > 0, r.w < 30000, r.h < 30000 else { return nil }
        let out = PixelBuffer(width: Int(r.w), height: Int(r.h))
        var tone = settings.tone
        cp_render(s.field, &a, src.ptr, Int32(src.width), Int32(src.height), Int32(src.stride),
                  r.x, r.y, out.ptr, Int32(out.width), Int32(out.height), Int32(out.stride), &tone)
        if output == .instagram { return out.resized(width: 1080, height: 1440) }
        return out
    }

    // MARK: saving

    /// Writes an image file. `dpi`, when given, is stored in the file so other apps print it at the intended size.
    /// The title and description written into saved pictures (from the page's name and details), so Photos,
    /// Lightroom and other apps can show them. The notes are never included.
    struct FileText {
        var title: String
        var caption: String
        var signature: Signature?
        init(name: String, details: PageDetails?, signature: Signature? = nil) {
            title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            caption = details?.caption() ?? ""
            self.signature = signature
        }
    }

    static func write(_ image: CGImage, to url: URL, type: UTType, quality: Double = 0.92, dpi: Int? = nil,
                      text: FileText? = nil) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return false }
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        var tiff: [CFString: Any] = [:]
        if let d = dpi {
            props[kCGImagePropertyDPIWidth] = d
            props[kCGImagePropertyDPIHeight] = d
            props[kCGImagePropertyJFIFDictionary] = [kCGImagePropertyJFIFXDensity: d,
                                                      kCGImagePropertyJFIFYDensity: d,
                                                      kCGImagePropertyJFIFDensityUnit: 1] as [CFString: Any]
            tiff[kCGImagePropertyTIFFXResolution] = d
            tiff[kCGImagePropertyTIFFYResolution] = d
            tiff[kCGImagePropertyTIFFResolutionUnit] = 2
        }
        if let t = text {
            var iptc: [CFString: Any] = [:]
            var png: [CFString: Any] = [:]
            if !t.title.isEmpty {
                iptc[kCGImagePropertyIPTCObjectName] = t.title
                png[kCGImagePropertyPNGTitle] = t.title
            }
            if !t.caption.isEmpty {
                iptc[kCGImagePropertyIPTCCaptionAbstract] = t.caption
                tiff[kCGImagePropertyTIFFImageDescription] = t.caption
                png[kCGImagePropertyPNGDescription] = t.caption
            }
            if let sig = t.signature {
                // the artist and copyright where photo apps, galleries and print shops look for them
                iptc[kCGImagePropertyIPTCByline] = [sig.artist]
                iptc[kCGImagePropertyIPTCCopyrightNotice] = sig.copyright
                var contact: [CFString: Any] = [:]
                if !sig.link.isEmpty { contact[kCGImagePropertyIPTCContactInfoWebURLs] = sig.link }
                if !sig.email.isEmpty { contact[kCGImagePropertyIPTCContactInfoEmails] = sig.email }
                if !contact.isEmpty { iptc[kCGImagePropertyIPTCCreatorContactInfo] = contact }
                tiff[kCGImagePropertyTIFFArtist] = sig.artist
                tiff[kCGImagePropertyTIFFCopyright] = sig.copyright
                png[kCGImagePropertyPNGAuthor] = sig.artist
                png[kCGImagePropertyPNGCopyright] = sig.copyright
            }
            if !iptc.isEmpty { props[kCGImagePropertyIPTCDictionary] = iptc }
            if type == .png && !png.isEmpty { props[kCGImagePropertyPNGDictionary] = png }
        }
        if !tiff.isEmpty { props[kCGImagePropertyTIFFDictionary] = tiff }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    static func baseName(for source: URL) -> String {
        var name = source.deletingPathExtension().lastPathComponent
        let prefix = "[ORIGINAL] "
        if name.hasPrefix(prefix) { name = String(name.dropFirst(prefix.count)) }
        return name.isEmpty ? "Artwork" : name
    }

    /// A file-system-safe version of a name the user typed.
    static func safeName(_ name: String, fallback: URL) -> String {
        var n = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while n.hasPrefix(".") { n.removeFirst() }
        return n.isEmpty ? baseName(for: fallback) : n
    }

    /// Saves the cleaned JPEG and any extras under `name`. Returns the files written, or nil on failure.
    /// Writes a one-page PDF exactly `width` x `height` inches with the image filling the page.
    /// The image is embedded as a JPEG so the PDF stays about the same size as the JPEG file.
    static func writePDF(_ image: CGImage, width: Double, height: Double, to url: URL, title: String, subject: String = "",
                         author: String = "") -> Bool {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        let opts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.95]
        CGImageDestinationAddImage(dest, image, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest), let provider = CGDataProvider(data: data as CFData),
              let jpeg = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return false }
        var box = CGRect(x: 0, y: 0, width: width * 72, height: height * 72)      // PDF units are points: 72 per inch
        var info: [CFString: Any] = [kCGPDFContextTitle: title, kCGPDFContextCreator: "Clean Page"]
        if !subject.isEmpty { info[kCGPDFContextSubject] = subject }
        if !author.isEmpty { info[kCGPDFContextAuthor] = author }
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, info as CFDictionary) else { return false }
        ctx.beginPDFPage(nil)
        ctx.interpolationQuality = .high
        ctx.draw(jpeg, in: box)
        ctx.endPDFPage()
        ctx.closePDF()
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// How a saved copy of the photo as taken is named: "[ORIGINAL] name.jpg" or "name original.jpg".
    enum OriginalNaming { case prefixed, suffixed }

    static func export(_ s: PageSession, settings: PhotoSettings, source: URL, name: String, folder: URL?, instagram: Bool, png: Bool,
                       print: PrintSpec? = nil, printPDF: Bool = false, original: OriginalNaming? = nil,
                       details: PageDetails? = nil, title: String? = nil, signature: Signature? = nil) -> [URL]? {
        let text = FileText(name: title ?? name, details: details, signature: signature)      // title: the page's own name, not "name 2"
        let dir = folder ?? source.deletingLastPathComponent().appendingPathComponent("Cleaned", isDirectory: true)
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) } catch { return nil }
        let base = safeName(name, fallback: source)
        var written: [URL] = []
        guard let main = render(s, settings: settings, full: true, output: .main), let cg = main.cgImage() else { return nil }
        let mainURL = dir.appendingPathComponent(base + ".jpg")
        guard write(cg, to: mainURL, type: .jpeg, text: text) else { return nil }
        written.append(mainURL)
        if png {
            Engine.makeTransparent(main, session: s, settings: settings)
            let url = dir.appendingPathComponent(base + " transparent.png")
            if let a = main.cgImage(alpha: true), write(a, to: url, type: .png, text: text) { written.append(url) }
        }
        if instagram, let ig = render(s, settings: settings, full: true, output: .instagram), let igCG = ig.cgImage() {
            let url = dir.appendingPathComponent(base + " 3x4 IG.jpg")
            if write(igCG, to: url, type: .jpeg, text: text) { written.append(url) }
        }
        if let spec = print, let info = printInfo(s, settings: settings, spec: spec),
           let full = render(s, settings: settings, full: true, output: .print(spec)) {
            // resample to a whole-number resolution so the file prints at exactly the size asked for
            let dpi = info.savedDPI
            let pw = max(1, Int((info.width * Double(dpi)).rounded()))
            let ph = max(1, Int((info.height * Double(dpi)).rounded()))
            let sized = (pw == full.width && ph == full.height) ? full : full.resized(width: pw, height: ph)
            let printName = base + " " + PrintSpec.label(info.width, info.height)
            if let cg = sized.cgImage() {
                let url = dir.appendingPathComponent(printName + ".jpg")
                if write(cg, to: url, type: .jpeg, quality: 0.95, dpi: dpi, text: text) { written.append(url) }
                if printPDF {
                    let pdfURL = dir.appendingPathComponent(printName + ".pdf")
                    if writePDF(cg, width: info.width, height: info.height, to: pdfURL, title: text.title.isEmpty ? base : text.title, subject: text.caption,
                                author: text.signature?.artist ?? "") { written.append(pdfURL) }
                }
            }
        }
        if let naming = original {
            // the photo exactly as it was taken, copied byte for byte
            let ext = source.pathExtension.isEmpty ? "jpg" : source.pathExtension
            let fileName = (naming == .prefixed ? "[ORIGINAL] " + base : base + " original") + "." + ext
            let url = dir.appendingPathComponent(fileName)
            try? FileManager.default.removeItem(at: url)
            if (try? FileManager.default.copyItem(at: source, to: url)) != nil { written.append(url) }
        }
        return written
    }
}

/// Everything heavy for one photo: the straightened page, a smaller copy for the preview, and the lighting analysis.
final class PageSession {
    let page: PixelBuffer
    let preview: PixelBuffer
    let analysis: CPAnalysis
    let field: OpaquePointer
    let original: CGImage?
    let photoSize: CGSize
    let quad: [CGPoint]
    private let source: CIImage          // the photo, upright, for a full-resolution view when zoomed in
    private var fullOriginal: CGImage?

    /// The whole photo at full resolution (made on first use; call from the work queue).
    func originalFull() -> CGImage? {
        if fullOriginal == nil { fullOriginal = Engine.rasterize(source)?.cgImage() }
        return fullOriginal
    }

    init?(url: URL, quad: [CGPoint]?, rotation: Int = 0) {
        // The page is found and straightened on the photo as taken, then turned pixel for pixel, so rotating
        // never moves the corners or changes the picture: only its direction.
        let turns = ((rotation % 4) + 4) % 4
        guard let upright = Engine.loadCI(url, rotation: 0) else { return nil }
        let ci = turns == 0 ? upright : (Engine.loadCI(url, rotation: turns) ?? upright)
        let uprightSize = upright.extent.size
        let size = ci.extent.size
        let q0 = quad.map { Engine.unturnQuad($0, turns: turns, size: uprightSize) } ?? Engine.detectPage(upright)
        let q = Engine.turnQuad(q0, turns: turns, size: uprightSize)
        guard let straight = Engine.rasterize(Engine.straighten(upright, quad: q0, inset: quad == nil ? 0.003 : 0)) else { return nil }
        let page = straight.rotated(turns)
        var a = CPAnalysis()
        guard let f = cp_analyze(page.ptr, Int32(page.width), Int32(page.height), Int32(page.stride), &a) else { return nil }
        let s = 1400.0 / Double(max(page.width, page.height))
        self.preview = s < 1 ? page.resized(width: Int(Double(page.width) * s), height: Int(Double(page.height) * s)) : page
        self.page = page
        self.analysis = a
        self.field = f
        self.photoSize = size
        self.quad = q
        self.original = Engine.rasterize(ci, maxSide: 1600)?.cgImage()
        self.source = ci
    }

    deinit { cp_field_free(field) }
}
