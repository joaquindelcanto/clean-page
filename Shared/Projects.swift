import Foundation
import CoreGraphics

// Saved projects: each photo the user is working on is kept with its corners, framing and settings, so it can be
// reopened exactly as it was left. Shared by the Mac and iPhone/iPad apps.
//
// On disk: <Application Support>/Clean Page/Projects/<id>/project.json, plus original.<ext>: Clean Page's own copy
// of the photo, so deleting or moving the photo elsewhere never affects the page (user, Dec 17).

/// One saved piece.
struct ProjectRecord: Codable, Identifiable {
    var id: UUID
    var created: Date
    var modified: Date
    var name: String                 // used for the saved files
    var details = PageDetails()      // date or year made, media, description, notes (Dec 17)
    var rotation: Int                // quarter turns clockwise
    var quad: [CGPoint]?             // page corners placed by hand; nil = find the page automatically
    var settings: PhotoSettings
    // The photo: Clean Page's own copy inside the project folder (originalFileName). On the Mac, sourcePath is
    // where it was imported from, only to notice the same photo being added twice. Projects from before Dec 17
    // pointed at the user's own file (sourcePath + sourceBookmark) and have no copy; the Mac drops those.
    var sourcePath: String?
    var sourceBookmark: Data?
    var originalFileName: String?
    // Hidden (Dec 29, owner's idea report): left out of All Pages and kept in the Hidden collection, which opens
    // only with Face ID / Touch ID / the device password. A lock, not encryption (owner's choice).
    var hidden = false

    init(id: UUID = UUID(), created: Date = Date(), name: String, rotation: Int = 0, quad: [CGPoint]? = nil,
         settings: PhotoSettings = PhotoSettings(), sourcePath: String? = nil, sourceBookmark: Data? = nil,
         originalFileName: String? = nil) {
        self.id = id
        self.created = created
        self.modified = Date()
        self.name = name
        self.rotation = rotation
        self.quad = quad
        self.settings = settings
        self.sourcePath = sourcePath
        self.sourceBookmark = sourceBookmark
        self.originalFileName = originalFileName
    }

    // Written by hand so that projects saved by an older version still open after new fields are added.
    enum CodingKeys: String, CodingKey {
        case id, created, modified, name, rotation, quad, settings, sourcePath, sourceBookmark, originalFileName
        case dateMade, media, about = "description", notes, artist
        case hidden
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(created, forKey: .created)
        try c.encode(modified, forKey: .modified)
        try c.encode(name, forKey: .name)
        try c.encode(rotation, forKey: .rotation)
        try c.encodeIfPresent(quad, forKey: .quad)
        try c.encode(settings, forKey: .settings)
        try c.encodeIfPresent(sourcePath, forKey: .sourcePath)
        try c.encodeIfPresent(sourceBookmark, forKey: .sourceBookmark)
        try c.encodeIfPresent(originalFileName, forKey: .originalFileName)
        // details are written only when filled in, so older project files stay as they were
        if !details.dateMade.isEmpty { try c.encode(details.dateMade, forKey: .dateMade) }
        if !details.media.isEmpty { try c.encode(details.media, forKey: .media) }
        if !details.about.isEmpty { try c.encode(details.about, forKey: .about) }
        if !details.notes.isEmpty { try c.encode(details.notes, forKey: .notes) }
        if !details.artist.isEmpty { try c.encode(details.artist, forKey: .artist) }
        if hidden { try c.encode(true, forKey: .hidden) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        modified = try c.decodeIfPresent(Date.self, forKey: .modified) ?? created
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Artwork"
        rotation = try c.decodeIfPresent(Int.self, forKey: .rotation) ?? 0
        quad = try c.decodeIfPresent([CGPoint].self, forKey: .quad)
        settings = (try? c.decodeIfPresent(PhotoSettings.self, forKey: .settings)) ?? PhotoSettings()
        sourcePath = try c.decodeIfPresent(String.self, forKey: .sourcePath)
        sourceBookmark = try c.decodeIfPresent(Data.self, forKey: .sourceBookmark)
        originalFileName = try c.decodeIfPresent(String.self, forKey: .originalFileName)
        details = PageDetails(dateMade: (try? c.decodeIfPresent(String.self, forKey: .dateMade)) ?? "",
                              media: (try? c.decodeIfPresent(String.self, forKey: .media)) ?? "",
                              about: (try? c.decodeIfPresent(String.self, forKey: .about)) ?? "",
                              notes: (try? c.decodeIfPresent(String.self, forKey: .notes)) ?? "",
                              artist: (try? c.decodeIfPresent(String.self, forKey: .artist)) ?? "")
        hidden = (try? c.decodeIfPresent(Bool.self, forKey: .hidden)) ?? false
    }
}

/// What the person knows about a piece, besides its name. All free text. Everything but the notes is also written
/// into the pictures Clean Page saves and shares (see `Engine.export`).
struct PageDetails: Equatable {
    var dateMade = ""      // "2019", "March 2024", "about 2010"
    var media = ""         // "Colored pencil on paper"
    var about = ""         // the description
    var notes = ""         // private: never written into saved pictures
    var artist = ""        // who made it, when not the artist profile's owner (Dec 19); empty = the profile

    /// The text other apps show as the picture's description: the description, then "Media, date."
    func caption() -> String {
        let line = [media, dateMade].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: ", ")
        let parts = [about.trimmingCharacters(in: .whitespacesAndNewlines), line.isEmpty ? "" : line + (line.hasSuffix(".") ? "" : ".")]
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

extension PhotoSettings: Codable {
    enum CodingKeys: String, CodingKey {
        case keepPage, margin, whitening, contrast, vividness, marginL, marginR, marginT, marginB,
             printWidth, printHeight, printMatchOrientation
    }

    // Every field falls back to its default, so older or newer project files always open.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        keepPage = try c.decodeIfPresent(Bool.self, forKey: .keepPage) ?? keepPage
        margin = try c.decodeIfPresent(Double.self, forKey: .margin) ?? margin
        whitening = try c.decodeIfPresent(Double.self, forKey: .whitening) ?? whitening
        // A file without these was written when they started at 1.0 (they are always written now).
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? PhotoSettings.olderNeutral
        vividness = try c.decodeIfPresent(Double.self, forKey: .vividness) ?? PhotoSettings.olderNeutral
        marginL = try c.decodeIfPresent(Bool.self, forKey: .marginL)
        marginR = try c.decodeIfPresent(Bool.self, forKey: .marginR)
        marginT = try c.decodeIfPresent(Bool.self, forKey: .marginT)
        marginB = try c.decodeIfPresent(Bool.self, forKey: .marginB)
        printWidth = try c.decodeIfPresent(Double.self, forKey: .printWidth) ?? printWidth
        printHeight = try c.decodeIfPresent(Double.self, forKey: .printHeight) ?? printHeight
        printMatchOrientation = try c.decodeIfPresent(Bool.self, forKey: .printMatchOrientation) ?? printMatchOrientation
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(keepPage, forKey: .keepPage)
        try c.encode(margin, forKey: .margin)
        try c.encode(whitening, forKey: .whitening)
        try c.encode(contrast, forKey: .contrast)
        try c.encode(vividness, forKey: .vividness)
        try c.encodeIfPresent(marginL, forKey: .marginL)
        try c.encodeIfPresent(marginR, forKey: .marginR)
        try c.encodeIfPresent(marginT, forKey: .marginT)
        try c.encodeIfPresent(marginB, forKey: .marginB)
        try c.encode(printWidth, forKey: .printWidth)
        try c.encode(printHeight, forKey: .printHeight)
        try c.encode(printMatchOrientation, forKey: .printMatchOrientation)
    }
}

/// Reads and writes saved projects. Writing happens on a background queue; reads are quick and synchronous.
final class ProjectStore {
    static let shared = ProjectStore()

    let root: URL
    private let io = DispatchQueue(label: "cleanpage.projects", qos: .utility)

    init() {
        let fm = FileManager.default
        let base = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        root = base.appendingPathComponent(Self.dataFolderName, isDirectory: true).appendingPathComponent("Projects", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// "Clean Page", or "Clean Page Dev" for the Mac's development build (CleanPageDataFolder in its Info.plist),
    /// so testing never touches the real pages.
    static var dataFolderName: String {
        Bundle.main.object(forInfoDictionaryKey: "CleanPageDataFolder") as? String ?? "Clean Page"
    }

    func folder(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    /// All saved projects, oldest first.
    func loadAll() -> [ProjectRecord] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var records: [ProjectRecord] = []
        for f in folders {
            guard let data = try? Data(contentsOf: f.appendingPathComponent("project.json")),
                  let r = try? decoder.decode(ProjectRecord.self, from: data) else { continue }
            records.append(r)
        }
        return records.sorted { $0.created < $1.created }
    }

    func save(_ record: ProjectRecord) {
        var r = record
        r.modified = Date()
        let dir = folder(for: r.id)
        io.async {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(r) else { return }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: dir.appendingPathComponent("project.json"), options: .atomic)
        }
    }

    /// Forgets a project: its folder, with Clean Page's copy of the photo, is removed. The user's own photo files
    /// (on the computer or in the Photos library) are never touched.
    func delete(_ id: UUID) {
        let dir = folder(for: id)
        io.async { try? FileManager.default.removeItem(at: dir) }
    }

    /// Copies a photo file into the project's folder. Returns the file name used. The source file is not changed.
    func copyOriginal(from source: URL, for id: UUID) -> String? {
        let dir = folder(for: id)
        let ext = source.pathExtension.isEmpty ? "jpg" : source.pathExtension.lowercased()
        let name = "original." + ext
        let target = dir.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: source, to: target)
            return name
        } catch {
            return nil
        }
    }

    /// How much room all projects take on disk (their photo copies, mostly). Call off the main thread.
    func usedBytes() -> Int64 {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e {
            let v = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(v?.totalFileAllocatedSize ?? v?.fileSize ?? 0)
        }
        return total
    }

    /// Copies a photo into the project's folder (iPhone/iPad). Returns the file name used.
    func storeOriginal(_ data: Data, fileExtension: String, for id: UUID) -> String? {
        let dir = folder(for: id)
        let name = "original." + (fileExtension.isEmpty ? "jpg" : fileExtension.lowercased())
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: dir.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    /// Where the project's original photo is now, or nil if it cannot be found.
    /// `freshBookmark` is set when the file moved and its bookmark should be saved again.
    func locateOriginal(_ r: ProjectRecord) -> (url: URL?, freshBookmark: Data?) {
        let fm = FileManager.default
        if let name = r.originalFileName {
            let url = folder(for: r.id).appendingPathComponent(name)
            return (fm.fileExists(atPath: url.path) ? url : nil, nil)
        }
        if let b = r.sourceBookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: b, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale),
               fm.fileExists(atPath: url.path) {
                return (url, stale ? Self.bookmark(for: url) : nil)
            }
        }
        if let p = r.sourcePath, fm.fileExists(atPath: p) { return (URL(fileURLWithPath: p), nil) }
        return (nil, nil)
    }

    static func bookmark(for url: URL) -> Data? {
        try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}
