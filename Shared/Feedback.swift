import Foundation
import ImageIO
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

// Send Feedback (Dec 21, 2026): bug reports, ideas and questions go to the owner's own feedback server
// (server/ in this repository, on Cloudflare). A report is saved on the device first ("Outbox"), then sent; one that
// can't be sent yet (offline, or the server not set up) waits and goes the next time the app starts or sends one.
// Nothing is sent that the person hasn't seen listed on the form.

struct FeedbackReport: Codable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case bug, idea, question, other
        var id: String { rawValue }
        var title: String {
            switch self {
            case .bug: return "Problem"
            case .idea: return "Idea"
            case .question: return "Question"
            case .other: return "Other"
            }
        }
    }

    var id = UUID()
    var kind: Kind
    var message: String
    var contact: String = ""        // an email address, only if they'd like a reply
    var platform: String = ""
    var version: String = ""
    var os: String = ""
    var device: String = ""
    var details: String = ""
    var log: String = ""            // recent problems, only if they leave that on
    var pictures: [String: String]? // the page as they saw it, base64, only if they choose it: original, cleaned, transparent

    enum CodingKeys: String, CodingKey { case id, kind, message, contact, platform, version, os, device, details, log, pictures }

    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(id.uuidString.lowercased(), forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(message, forKey: .message)
        try c.encode(contact, forKey: .contact)
        try c.encode(platform, forKey: .platform)
        try c.encode(version, forKey: .version)
        try c.encode(os, forKey: .os)
        try c.encode(device, forKey: .device)
        try c.encode(details, forKey: .details)
        try c.encode(log, forKey: .log)
        try c.encodeIfPresent(pictures, forKey: .pictures)
    }

    init(kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = UUID(uuidString: try c.decode(String.self, forKey: .id)) ?? UUID()
        kind = try c.decode(Kind.self, forKey: .kind)
        message = try c.decode(String.self, forKey: .message)
        contact = (try? c.decode(String.self, forKey: .contact)) ?? ""
        platform = (try? c.decode(String.self, forKey: .platform)) ?? ""
        version = (try? c.decode(String.self, forKey: .version)) ?? ""
        os = (try? c.decode(String.self, forKey: .os)) ?? ""
        device = (try? c.decode(String.self, forKey: .device)) ?? ""
        details = (try? c.decode(String.self, forKey: .details)) ?? ""
        log = (try? c.decode(String.self, forKey: .log)) ?? ""
        pictures = try? c.decodeIfPresent([String: String].self, forKey: .pictures)
    }
}

enum Feedback {
    /// The feedback server's address. Filled in once the owner's Cloudflare account is set up
    /// (macOS/Set Up Feedback.command, then the Feedback server workflow prints the address). Until then, reports
    /// wait on the device.
    static let endpoint: URL? = URL(string: "https://clean-page-feedback.joaquin-delcanto.workers.dev")

    /// Shown on the form, so the person knows what goes with their message.
    struct About {
        var platform: String
        var version: String
        var os: String
        var device: String

        var lines: [(label: String, value: String)] {
            [("App", "Clean Page " + version), ("Device", platform + " (" + device + ")"), ("System", os)]
        }
    }

    static var about: About {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = (info["CFBundleShortVersionString"] as? String ?? "?") + " (" + (info["CFBundleVersion"] as? String ?? "?") + ")"
        #if os(iOS)
        let platform = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let os = "iOS " + UIDevice.current.systemVersion
        var u = utsname()
        uname(&u)
        let model = withUnsafeBytes(of: &u.machine) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
        let device = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? model
        #else
        let platform = "Mac"
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let os = "macOS " + String(v.majorVersion) + "." + String(v.minorVersion) + "." + String(v.patchVersion)
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var bytes = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &bytes, &size, nil, 0)
        let device = String(cString: bytes)
        #endif
        return About(platform: platform, version: version, os: os, device: device)
    }

    /// The privacy policy, and its main points for the form (Dec 21).
    static let privacyURL = URL(string: "https://github.com/joaquindelcanto/clean-page/blob/main/PRIVACY.md")!
    static let privacySummary = "Sent only when you press Send, to Clean Page's own server. Read only by Clean Page's maker, with help from an AI assistant, to fix problems and improve the app. Never sold or shared, and deleted when no longer needed."

    /// The email address typed last time, filled in again (Dec 21). Empty if they sent the last one without.
    static var lastContact: String {
        get { UserDefaults.standard.string(forKey: "feedbackContact") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "feedbackContact") }
    }

    /// The kinds of page picture in the order the form and the reports page show them.
    static let pictureKinds: [(kind: String, title: String)] = [("original", "Original"), ("cleaned", "Cleaned"), ("transparent", "Transparent")]

    /// A small copy of a picture about to be sent, for the form.
    static func preview(_ base64: String, side: Int = 360) -> CGImage? {
        guard let data = Data(base64Encoded: base64),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: outbox

    static var outbox: URL {
        ProjectStore.shared.root.deletingLastPathComponent().appendingPathComponent("Outbox", isDirectory: true)
    }

    private static let queue = DispatchQueue(label: "Feedback")
    private static var sending = false

    /// Saves a report to be sent. Returns false if it couldn't be saved.
    static func save(_ r: FeedbackReport) -> Bool {
        do {
            try FileManager.default.createDirectory(at: outbox, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(r)
            try data.write(to: outbox.appendingPathComponent(r.id.uuidString + ".json"), options: .atomic)
            return true
        } catch {
            ProblemLog.note("Couldn't save a feedback report", error)
            return false
        }
    }

    static var waiting: Int {
        ((try? FileManager.default.contentsOfDirectory(at: outbox, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.count
    }

    /// Sends every waiting report. `done` (on the main thread) gets how many went and how many are still waiting.
    static func sendWaiting(done: ((_ sent: Int, _ left: Int) -> Void)? = nil) {
        queue.async {
            guard !sending else { return }
            sending = true
            var sent = 0
            let files = ((try? FileManager.default.contentsOfDirectory(at: outbox, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "json" }
            if let endpoint {
                for file in files {
                    guard let body = try? Data(contentsOf: file) else { continue }
                    var request = URLRequest(url: endpoint.appendingPathComponent("v1/reports"))
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = body
                    request.timeoutInterval = 30
                    let status = post(request)
                    if (200..<300).contains(status) {
                        try? FileManager.default.removeItem(at: file)
                        sent += 1
                    } else if (400..<500).contains(status) && status != 408 && status != 429 {
                        // the server said no for good (e.g. too large): keep trying would never work
                        ProblemLog.note("The feedback server turned down a report (" + String(status) + ")")
                        try? FileManager.default.removeItem(at: file)
                    } else {
                        break                                   // offline or busy: try again later
                    }
                }
            }
            sending = false
            let left = waiting
            DispatchQueue.main.async { done?(sent, left) }
        }
    }

    private static func post(_ request: URLRequest) -> Int {
        let done = DispatchSemaphore(value: 0)
        var status = 0
        URLSession.shared.dataTask(with: request) { _, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            done.signal()
        }.resume()
        done.wait()
        return status
    }

    // MARK: picture

    /// The page as the person saw it, for a problem report (Dec 21): the photo turned as in the app ("original", as
    /// large as fits 1.85 MB), the cleaned picture the screen showed ("cleaned") and the same with the paper
    /// removed ("transparent"). Base64, by kind. Done in the background; it renders the page.
    static func pagePictures(_ r: ProjectRecord, photo: URL) -> [String: String] {
        var out: [String: String] = [:]
        guard let s = PageSession(url: photo, quad: r.quad, rotation: r.rotation) else {
            if let d = encode(Engine.loadCI(photo, rotation: r.rotation).flatMap { Engine.rasterize($0, maxSide: 4000)?.cgImage() },
                              png: false, sides: [4000, 3200, 2600, 2000, 1400]) { out["original"] = d.base64EncodedString() }
            return out
        }
        autoreleasepool {
            if let d = encode(s.originalFull(), png: false, sides: [4000, 3200, 2600, 2000, 1400, 900]) { out["original"] = d.base64EncodedString() }
            if let main = Engine.render(s, settings: r.settings, full: false, output: .main) {
                if let d = encode(main.cgImage(), png: false, sides: [2400, 1600, 1000]) { out["cleaned"] = d.base64EncodedString() }
                Engine.makeTransparent(main, session: s, settings: r.settings)
                if let d = encode(main.cgImage(alpha: true), png: true, sides: [1400, 1000, 700]) { out["transparent"] = d.base64EncodedString() }
            }
        }
        return out
    }

    /// JPEG (or PNG) bytes of an image, at the first of `sides` (longest side) that fits 1.85 MB.
    private static func encode(_ image: CGImage?, png: Bool, sides: [Int]) -> Data? {
        guard let image else { return nil }
        for (i, side) in sides.enumerated() {
            let data = NSMutableData()
            let type: CFString = (png ? UTType.png : UTType.jpeg).identifier as CFString
            guard let dest = CGImageDestinationCreateWithData(data, type, 1, nil) else { return nil }
            var options: [CFString: Any] = [kCGImageDestinationImageMaxPixelSize: side]
            if !png { options[kCGImageDestinationLossyCompressionQuality] = i == 0 ? 0.85 : 0.78 }
            CGImageDestinationAddImage(dest, image, options as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { return nil }
            if data.length <= 1_850_000 { return data as Data }
        }
        return nil
    }

    /// A page's corners, rotation and adjustments, and its photo's size, as text: with the photo, enough to recreate
    /// exactly what the person sees. No name, description or notes.
    static func pageSettings(_ r: ProjectRecord, photo: URL) -> String {
        struct Settings: Encodable {
            var rotation: Int
            var corners: [[Double]]?
            var foundCorners: [[Double]]?     // where the app found the page by itself, when no corners were placed by hand
            var settings: PhotoSettings
            var photo: String
        }
        var size = ""
        if let source = CGImageSourceCreateWithURL(photo as CFURL, nil),
           let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let w = p[kCGImagePropertyPixelWidth] as? Int ?? 0, h = p[kCGImagePropertyPixelHeight] as? Int ?? 0
            let o = p[kCGImagePropertyOrientation] as? Int ?? 1
            size = String(w) + " × " + String(h) + " pixels, orientation " + String(o)
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: photo.path)[.size] as? NSNumber)?.intValue ?? 0
        // Found again here the same way the page view finds it (Dec 29), so a report about the outline shows which
        // one the app chose: the photo turned as in the app, pixels, origin top left, TL TR BR BL.
        var found: [[Double]]? = nil
        if r.quad == nil, let upright = Engine.loadCI(photo, rotation: 0) {
            let q = Engine.turnQuad(Engine.detectPage(upright), turns: ((r.rotation % 4) + 4) % 4, size: upright.extent.size)
            found = q.map { [(Double($0.x) * 10).rounded() / 10, (Double($0.y) * 10).rounded() / 10] }
        }
        let s = Settings(rotation: r.rotation, corners: r.quad.map { $0.map { [Double($0.x), Double($0.y)] } }, foundCorners: found, settings: r.settings,
                         photo: photo.pathExtension.uppercased() + ", " + String(bytes / 1024) + " KB, " + size
                            + "; the attached original is turned as in the app (rotation quarter turns clockwise from as taken)")
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return "Page settings:\n" + ((try? e.encode(s)).map { String(decoding: $0, as: UTF8.self) } ?? "")
    }
}

/// What the Send Feedback form is about: a page ("Report a Problem with This Page…") or nothing in particular.
struct FeedbackTarget: Identifiable {
    let id = UUID()
    let page: UUID?
}
