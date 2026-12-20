import Foundation

// Books: collections of pages in an order of their own, like albums in Photos (user, Dec 19). A page can be in any
// number of books; a book only lists its pages, so taking a page out of a book never deletes it.

/// How each page sits on a book's leaf.
enum BookLayout: String, Codable, CaseIterable, Identifiable {
    case cleaned        // the cleaned picture, as large as the leaf allows
    case print          // each page's print version (its print size, set under Print Size)
    case bookPage       // the cleaned picture inside the book's own page size and margin
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cleaned: return "Cleaned"
        case .print: return "Print"
        case .bookPage: return "Book Page"
        }
    }
}

/// The cloth a book is bound in.
enum BookCloth: String, Codable, CaseIterable, Identifiable {
    case teal, oxblood, navy, ochre, forest, plum, charcoal, sand
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// sRGB, 0…1
    var rgb: (Double, Double, Double) {
        switch self {
        case .teal: return (0.12, 0.37, 0.36)
        case .oxblood: return (0.48, 0.18, 0.18)
        case .navy: return (0.18, 0.24, 0.42)
        case .ochre: return (0.62, 0.45, 0.16)
        case .forest: return (0.20, 0.33, 0.20)
        case .plum: return (0.37, 0.20, 0.36)
        case .charcoal: return (0.20, 0.20, 0.21)
        case .sand: return (0.78, 0.71, 0.58)
        }
    }
    /// Light lettering, except on the pale cloth.
    var lettering: (Double, Double, Double) { self == .sand ? (0.20, 0.16, 0.12) : (0.96, 0.93, 0.86) }
}

struct BookRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = "New Book"
    var subtitle = ""
    var cloth: BookCloth = .teal
    var coverPage: UUID?                // the page on the cover; nil = the first page
    var pages: [UUID] = []              // in reading order
    var layout: BookLayout = .cleaned
    var pageWidth = 8.0                 // the book's own page size and margin, in inches (Book Page layout)
    var pageHeight = 10.0
    var margin = 0.75
    var created = Date()
    // Moving books between devices (Dec 20, BookFile.swift):
    var from: BookSender?               // set for a book someone else shared: view-only, in Books Shared With You
    var exchanged: String?              // the version last sent to or received from another device

    init() {}

    /// Someone else's book: it can be read and shown, copied, or removed, not changed.
    var isShared: Bool { from != nil }

    // Unknown or missing keys fall back to the defaults, so older or newer files still open.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Book"
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        cloth = (try? c.decodeIfPresent(BookCloth.self, forKey: .cloth)) ?? .teal
        coverPage = try c.decodeIfPresent(UUID.self, forKey: .coverPage)
        pages = try c.decodeIfPresent([UUID].self, forKey: .pages) ?? []
        layout = (try? c.decodeIfPresent(BookLayout.self, forKey: .layout)) ?? .cleaned
        pageWidth = try c.decodeIfPresent(Double.self, forKey: .pageWidth) ?? 8
        pageHeight = try c.decodeIfPresent(Double.self, forKey: .pageHeight) ?? 10
        margin = try c.decodeIfPresent(Double.self, forKey: .margin) ?? 0.75
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        from = try? c.decodeIfPresent(BookSender.self, forKey: .from)
        exchanged = try? c.decodeIfPresent(String.self, forKey: .exchanged)
    }

    /// The page shown on the cover.
    var coverID: UUID? { coverPage.flatMap { pages.contains($0) ? $0 : nil } ?? pages.first }

    /// Width ÷ height of the book's leaves.
    var leafAspect: Double { pageWidth > 0 && pageHeight > 0 ? pageWidth / pageHeight : 0.8 }

    /// The margin as a share of the page's width (Book Page layout).
    var marginFraction: Double { pageWidth > 0 ? min(0.3, max(0, margin / pageWidth)) : 0.09 }

    static let pageSizes: [(label: String, w: Double, h: Double)] = [
        ("8 × 10 in", 8, 10), ("8.5 × 11 in", 8.5, 11), ("9 × 12 in", 9, 12), ("11 × 14 in", 11, 14),
        ("A4", 8.27, 11.69), ("12 × 12 in", 12, 12)
    ]
}

/// Reads and writes the books, all in one small file beside the pages' folders.
final class BookStore {
    static let shared = BookStore()
    private let url: URL
    private let io = DispatchQueue(label: "cleanpage.books", qos: .utility)

    init() {
        url = ProjectStore.shared.root.deletingLastPathComponent().appendingPathComponent("Books.json")
    }

    func load() -> [BookRecord] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return (try? d.decode([BookRecord].self, from: data)) ?? []
    }

    func save(_ books: [BookRecord]) {
        let target = url
        io.async {
            let e = JSONEncoder()
            e.dateEncodingStrategy = .iso8601
            e.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? e.encode(books) else { return }
            try? data.write(to: target, options: .atomic)
        }
    }
}
