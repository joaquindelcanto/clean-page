import Foundation

/// A short private list of recent problems ("Couldn't open a photo"), kept on this device only (Dec 21, 2026). It goes
/// nowhere by itself: Send Feedback shows it and includes it only if the person leaves "Include recent problems" on.
///
/// Entries never hold file names, page names or anything typed: only what went wrong and the system's error code,
/// e.g. "2026-12-21 14:03  Couldn't open a photo (NSCocoaErrorDomain 260)". The newest 100 are kept.
enum ProblemLog {
    private static let queue = DispatchQueue(label: "ProblemLog")
    private static let keep = 100

    static var file: URL {
        ProjectStore.shared.root.deletingLastPathComponent().appendingPathComponent("Problems.log")
    }

    /// Notes a problem. `what` is a fixed description written in the code, never user content.
    static func note(_ what: String, _ error: Error? = nil) {
        var line = stamp() + "  " + what
        if let e = error as NSError? { line += " (" + e.domain + " " + String(e.code) + ")" }
        queue.async {
            var lines = read()
            lines.append(line)
            if lines.count > keep { lines.removeFirst(lines.count - keep) }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        }
    }

    /// The list, oldest first.
    static var entries: [String] { queue.sync { read() } }

    static func clear() { queue.sync { try? FileManager.default.removeItem(at: file) } }

    private static func read() -> [String] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: Date()) + " UTC"
    }
}
