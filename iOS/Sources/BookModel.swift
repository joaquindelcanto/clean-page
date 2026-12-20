import SwiftUI
import AVFoundation

// Books (user, Dec 19): what the app keeps about them, the pictures their leaves show, and how adding, taking out,
// moving and turning pages feel (a haptic tap and, if wanted, a small paper sound).

extension AppModel {
    func book(_ id: UUID?) -> BookRecord? { books.first { $0.id == id } }

    func updateBook(_ id: UUID, _ change: (inout BookRecord) -> Void) {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return }
        var b = books[i]
        change(&b)
        books[i] = b
    }

    /// A new, empty book, placed first.
    @discardableResult
    func newBook(with pages: [UUID] = []) -> UUID {
        var b = BookRecord()
        b.pages = pages
        let used = Set(books.map(\.cloth))
        b.cloth = BookCloth.allCases.first { !used.contains($0) } ?? .teal
        books.insert(b, at: 0)
        return b.id
    }

    func deleteBook(_ id: UUID) {
        books.removeAll { $0.id == id }
        cleanUpReceived()
    }

    /// Puts pages into a book (at the end, or at `index`), skipping any already in it.
    func addPages(_ ids: [UUID], to book: UUID, at index: Int? = nil) {
        updateBook(book) { b in
            let new = ids.filter { !b.pages.contains($0) }
            let at = min(max(0, index ?? b.pages.count), b.pages.count)
            b.pages.insert(contentsOf: new, at: at)
        }
    }

    func takeOut(_ id: UUID, from book: UUID) {
        updateBook(book) { $0.pages.removeAll { $0 == id } }
        cleanUpReceived()
    }

    func movePage(_ id: UUID, in book: UUID, to index: Int) {
        updateBook(book) { b in
            guard let from = b.pages.firstIndex(of: id) else { return }
            b.pages.remove(at: from)
            b.pages.insert(id, at: min(max(0, index), b.pages.count))
        }
    }

    /// The books a page is in.
    func booksHolding(_ id: UUID) -> [BookRecord] { books.filter { $0.pages.contains(id) } }

    func pageItem(_ id: UUID) -> PhotoItem? { items.first { $0.id == id } ?? received[id] }

    /// A book's pages that still exist, in order.
    func pageItems(of book: BookRecord) -> [PhotoItem] { book.pages.compactMap { pageItem($0) } }
}

/// The pictures a book's leaves show: each page cleaned, or its print version, at a size for the screen. Made in
/// the background and kept beside the page (so they are quick the next time) and, for the last few, in memory.
final class BookPictures: ObservableObject {
    @Published private(set) var arrived = 0          // goes up as pictures arrive, so leaves showing a stand-in redraw
    private var memory: [String: UIImage] = [:]
    private var order: [String] = []
    private var pending: Set<String> = []
    private let queue = DispatchQueue(label: "cleanpage.bookpictures", qos: .userInitiated)

    /// The picture for a page in a layout, or nil while it's being made (it is started here).
    func picture(_ item: PhotoItem, print: Bool) -> UIImage? {
        let usePrint = print && item.settings.printSpec.isValid && !item.isReceived
        let key = Self.key(item, print: usePrint)
        if let image = memory[key] { return image }
        if !pending.contains(key) {
            pending.insert(key)
            let file = item.folder.appendingPathComponent("book-" + key.split(separator: "-").suffix(2).joined(separator: "-") + ".jpg")
            let url = item.url, quad = item.quad, rotation = item.rotation, settings = item.settings, isReceived = item.isReceived
            queue.async { [weak self] in
                var image: UIImage? = UIImage(contentsOfFile: file.path)?.preparingForDisplay()
                if image == nil, isReceived, let cg = Engine.thumbnail(url, size: 2400) {
                    image = UIImage(cgImage: cg)        // a finished picture from someone's book: shown as it is
                } else if image == nil, let s = PageSession(url: url, quad: quad, rotation: rotation) {
                    let kind: OutputKind = usePrint ? .print(settings.printSpec) : .main
                    if let buffer = Engine.render(s, settings: settings, full: false, output: kind), let cg = buffer.cgImage() {
                        _ = Engine.write(cg, to: file, type: .jpeg, quality: 0.85)
                        image = UIImage(cgImage: cg)
                    }
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.pending.remove(key)
                    if let image { self.keep(image, key) }
                    self.arrived += 1
                }
            }
        }
        return nil
    }

    /// Forgets a page's pictures in memory (its photo was replaced).
    func forget(_ id: UUID) {
        let prefix = id.uuidString
        for k in memory.keys where k.hasPrefix(prefix) { memory[k] = nil }
        order.removeAll { $0.hasPrefix(prefix) }
    }

    private func keep(_ image: UIImage, _ key: String) {
        memory[key] = image
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > 14 { memory[order.removeFirst()] = nil }
    }

    /// Changes to a page's corners, rotation or settings give it a new key, so a stale picture is never shown.
    static func key(_ item: PhotoItem, print: Bool) -> String {
        let text: String = String(describing: item.settings) + "|" + String(item.rotation) + "|" + String(describing: item.quad)
        var h: UInt64 = 1469598103934665603
        for b in text.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return item.id.uuidString + "-" + (print ? "print" : "cleaned") + "-" + String(h, radix: 36)
    }
}

/// How pages feel going into and out of a book, being moved, and turning: a haptic tap, and a small paper sound
/// made on the spot (no sound files), when Book Sounds is on. Sounds follow the phone's silent switch.
final class BookFeel {
    static let shared = BookFeel()
    enum Kind { case snap, unsnap, nudge, turn, close }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var buffers: [Kind: AVAudioPCMBuffer] = [:]
    private var started = false
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!

    static var soundsOn: Bool { UserDefaults.standard.object(forKey: "bookSounds") as? Bool ?? true }

    func play(_ kind: Kind) {
        switch kind {
        case .snap: UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.95)
        case .unsnap: UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
        case .nudge: UISelectionFeedbackGenerator().selectionChanged()
        case .turn: UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.55)
        case .close: UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.9)
        }
        guard Self.soundsOn, kind != .nudge else { return }
        start()
        guard started, let buffer = buffer(kind) else { return }
        player.scheduleBuffer(buffer, at: nil, options: [])
        if !player.isPlaying { player.play() }
    }

    private func start() {
        guard !started else { return }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        do { try engine.start(); started = true } catch { started = false }
    }

    private func buffer(_ kind: Kind) -> AVAudioPCMBuffer? {
        if let b = buffers[kind] { return b }
        let b = Self.synthesize(kind, format: format)
        buffers[kind] = b
        return b
    }

    /// A short thump and click for a page seating, a lighter one for coming out, a breathy rustle for a turn.
    private static func synthesize(_ kind: Kind, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let rate: Double = 44100
        let seconds: Double
        switch kind {
        case .snap: seconds = 0.12
        case .unsnap: seconds = 0.09
        case .turn: seconds = 0.32
        case .close: seconds = 0.25
        case .nudge: seconds = 0.01
        }
        let n = Int(seconds * rate)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)),
              let out = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = AVAudioFrameCount(n)
        var seed: UInt32 = 12345
        func noise() -> Float {
            seed = seed &* 1664525 &+ 1013904223
            return Float(seed >> 8) / Float(1 << 24) * 2 - 1
        }
        var low: Float = 0, prev: Float = 0
        for i in 0..<n {
            let t = Double(i) / rate
            var v: Float = 0
            switch kind {
            case .snap, .unsnap, .close:
                let (freq, body, bodyAmp, clickLen, clickAmp): (Double, Double, Float, Double, Float) =
                    kind == .snap ? (92, 0.045, 0.55, 0.006, 0.40)
                    : kind == .unsnap ? (170, 0.025, 0.30, 0.010, 0.22)
                    : (64, 0.10, 0.75, 0.015, 0.30)
                let thump = Float(sin(2 * .pi * freq * t) * exp(-t / body)) * bodyAmp
                let raw = noise()
                low += 0.35 * (raw - low)                       // soften the click a little
                let click = low * clickAmp * Float(exp(-t / clickLen))
                v = thump + click
            case .turn:
                let raw = noise()
                let high = raw - prev                            // paper: mostly the hiss
                prev = raw
                low += 0.25 * (high - low)
                let attack = min(1, t / 0.05)
                let env = attack * exp(-max(0, t - 0.05) / 0.09)
                let flutter = 0.75 + 0.25 * sin(2 * .pi * 23 * t)
                v = low * Float(env * flutter) * 0.5
            case .nudge:
                v = 0
            }
            out[i] = max(-1, min(1, v))
        }
        return buf
    }
}
