import Foundation
import CoreGraphics

// Book files (user, Dec 20): a book travels between devices, or to other people, as one ".cleanbook" file sent by
// AirDrop, Messages, email or a shared folder. Opening it in Clean Page brings the book in.
//
// Two kinds:
// - For your other devices: each page's original photo and its edits, so the pages stay editable there.
// - For someone else: only the finished picture of each page, signed with the artist's name; the originals and
//   private notes stay home. It arrives in Books Shared With You, view-only, with Make a Copy.
//
// Every book and page keeps its permanent ID, so the same book is recognised wherever it goes. A book's "version"
// is a fingerprint of its title, cover, order, layout and each page's edits, and each device remembers the version
// it last sent or received (BookRecord.exchanged). That tells apart "changed only over there" (update), "changed
// only here" (keep), and "changed on both" (ask: Replace or Keep Both).
//
// On disk: "CLEANBOOK1\n", an 8-byte big-endian length, the manifest as JSON, then each page's file, one after
// another (offsets in the manifest count from the end of the manifest). No compression: the photos are already
// compressed, and a plain format is easy to read on every platform.

/// Who a book came from: their name (artist profile) and the ID of their Clean Page library.
struct BookSender: Codable, Equatable {
    var name: String
    var library: UUID
}

/// This copy of Clean Page's identity, and which other libraries the person said are theirs.
enum Library {
    static var id: UUID {
        if let s = UserDefaults.standard.string(forKey: "libraryID"), let id = UUID(uuidString: s) { return id }
        let id = UUID()
        UserDefaults.standard.set(id.uuidString, forKey: "libraryID")
        return id
    }

    /// Libraries on the person's other devices (they said so when a book first came from one).
    static var mine: Set<UUID> {
        get { Set((UserDefaults.standard.stringArray(forKey: "myLibraries") ?? []).compactMap(UUID.init(uuidString:))) }
        set { UserDefaults.standard.set(newValue.map(\.uuidString).sorted(), forKey: "myLibraries") }
    }

    static func isMine(_ library: UUID) -> Bool { library == id || mine.contains(library) }
}

enum BookFile {
    static let fileExtension = "cleanbook"
    static let typeIdentifier = "app.cleanpage.book"
    private static let magic = Array("CLEANBOOK1\n".utf8)

    enum PageKind: String, Codable {
        case original           // the photo as taken, with its edits
        case picture            // the finished picture only
    }

    struct Page: Codable {
        var id: UUID
        var kind: PageKind
        var record: ProjectRecord   // name, details, edits (a picture page's edits are unused)
        var fileName: String        // e.g. "original.heic" or "picture.jpg"
        var fingerprint: String
        var offset: Int64 = 0
        var length: Int64 = 0
    }

    struct Manifest: Codable {
        var format = 1
        var sent = Date()
        var from: BookSender
        var device: String?         // "iPhone", "iPad", "Mac": names a kept-both copy
        var forOthers: Bool         // finished pictures only, for someone else
        var book: BookRecord
        var version: String
        var pages: [Page]
    }

    enum Problem: Error { case notABook, newerFormat, unreadable }

    /// Writes a book file: the manifest, then each page's file. `files` gives each page's file on disk, by page ID.
    static func write(_ manifest: Manifest, files: [UUID: URL], to url: URL) throws {
        var m = manifest
        var offset: Int64 = 0
        for i in m.pages.indices {
            guard let f = files[m.pages[i].id] else { throw Problem.unreadable }
            let size = (try? FileManager.default.attributesOfItem(atPath: f.path)[.size] as? NSNumber)?.int64Value ?? 0
            m.pages[i].offset = offset
            m.pages[i].length = size
            offset += size
        }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        let json = try e.encode(m)
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let out = try? FileHandle(forWritingTo: url) else { throw Problem.unreadable }
        defer { try? out.close() }
        var head = Data(magic)
        var n = UInt64(json.count).bigEndian
        head.append(Data(bytes: &n, count: 8))
        out.write(head)
        out.write(json)
        for p in m.pages {
            guard let f = files[p.id], let input = try? FileHandle(forReadingFrom: f) else { throw Problem.unreadable }
            while let chunk = try? input.read(upToCount: 1 << 20), !chunk.isEmpty { out.write(chunk) }
            try? input.close()
        }
    }

    /// Reads a book file's manifest. `start` is where the page files begin.
    static func read(_ url: URL) throws -> (manifest: Manifest, start: Int64) {
        guard let input = try? FileHandle(forReadingFrom: url) else { throw Problem.unreadable }
        defer { try? input.close() }
        guard let head = try? input.read(upToCount: magic.count + 8), head.count == magic.count + 8,
              Array(head.prefix(magic.count)) == magic else { throw Problem.notABook }
        var n: UInt64 = 0
        for b in head.suffix(8) { n = n << 8 | UInt64(b) }
        guard n < 64 << 20, let json = try? input.read(upToCount: Int(n)), json.count == Int(n) else { throw Problem.unreadable }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        // a newer Clean Page may add things this one doesn't know; the format number says whether it can still read it
        if let any = try? JSONSerialization.jsonObject(with: json) as? [String: Any], let f = any["format"] as? Int, f > 1 {
            throw Problem.newerFormat
        }
        guard let m = try? d.decode(Manifest.self, from: json) else { throw Problem.unreadable }
        return (m, Int64(magic.count + 8) + Int64(n))
    }

    /// Copies one page's file out of a book file.
    static func extract(_ page: Page, from url: URL, start: Int64, to target: URL) -> Bool {
        guard let input = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? input.close() }
        do {
            try input.seek(toOffset: UInt64(start + page.offset))
            try? FileManager.default.removeItem(at: target)
            guard FileManager.default.createFile(atPath: target.path, contents: nil) else { return false }
            let out = try FileHandle(forWritingTo: target)
            defer { try? out.close() }
            var left = page.length
            while left > 0 {
                guard let chunk = try input.read(upToCount: Int(min(left, 1 << 20))), !chunk.isEmpty else { return false }
                out.write(chunk)
                left -= Int64(chunk.count)
            }
            return true
        } catch {
            return false
        }
    }

    // MARK: fingerprints

    static func hash(_ text: String) -> String {
        var h: UInt64 = 1469598103934665603
        for b in text.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 36)
    }

    /// A page's name, details and edits, and its photo's size: anything that changes how it looks or reads.
    static func fingerprint(_ r: ProjectRecord, fileSize: Int64) -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        let settings = (try? e.encode(r.settings)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let quad = (r.quad ?? []).map { String(format: "%.4f,%.4f", $0.x, $0.y) }.joined(separator: ";")
        let d = r.details
        return hash([r.name, d.dateMade, d.media, d.about, d.notes, d.artist, String(r.rotation), quad, settings,
                     String(fileSize)].joined(separator: "|"))
    }

    /// A book's version: its own settings, its page order and each page's fingerprint.
    static func version(_ b: BookRecord, pageFingerprints: [UUID: String]) -> String {
        let pages = b.pages.compactMap { id in pageFingerprints[id].map { id.uuidString + ":" + $0 } }
        return hash([b.title, b.subtitle, b.cloth.rawValue, b.coverPage?.uuidString ?? "", b.layout.rawValue,
                     String(b.pageWidth), String(b.pageHeight), String(b.margin)].joined(separator: "|")
                    + "#" + pages.joined(separator: ","))
    }

    static func fileSize(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }
}

/// Pictures that came in books from other people (or finished pictures with no photo behind them), kept apart from
/// your own pages: <Clean Page>/Received/<page id>/ with project.json, picture.jpg and received.json.
final class ReceivedStore {
    static let shared = ReceivedStore()
    let root: URL

    struct Info: Codable {
        var fingerprint: String
        var from: BookSender
    }

    init() {
        root = ProjectStore.shared.root.deletingLastPathComponent().appendingPathComponent("Received", isDirectory: true)
    }

    func folder(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    func loadAll() -> [(record: ProjectRecord, info: Info)] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        var out: [(ProjectRecord, Info)] = []
        for f in folders {
            guard let rd = try? Data(contentsOf: f.appendingPathComponent("project.json")),
                  let r = try? d.decode(ProjectRecord.self, from: rd),
                  let idata = try? Data(contentsOf: f.appendingPathComponent("received.json")),
                  let info = try? d.decode(Info.self, from: idata) else { continue }
            out.append((r, info))
        }
        return out
    }

    /// Saves a received page; `picture` is moved into place.
    func save(_ record: ProjectRecord, info: Info, picture: URL) -> Bool {
        let dir = folder(for: record.id)
        let fm = FileManager.default
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            // a changed picture: the old one and anything made from it go
            for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: f) }
            try fm.moveItem(at: picture, to: dir.appendingPathComponent(record.originalFileName ?? "picture.jpg"))
            try e.encode(record).write(to: dir.appendingPathComponent("project.json"), options: .atomic)
            try e.encode(info).write(to: dir.appendingPathComponent("received.json"), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func delete(_ id: UUID) { try? FileManager.default.removeItem(at: folder(for: id)) }
}
