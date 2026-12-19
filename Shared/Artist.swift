import Foundation

// Signing shared pictures (user, Dec 19): a one-time artist profile on this device. Every picture Clean Page
// shares or exports carries the artist's name, an automatic copyright line with the year it is shared, and the
// website or social link and email given. A page made by someone else names its own artist instead (its details),
// and then carries none of the profile's contact details.

struct ArtistProfile: Codable, Equatable {
    var name = ""
    var link = ""          // website or social, e.g. instagram.com/name
    var email = ""

    var isSet: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private static let key = "artistProfile"

    /// The profile kept on this device.
    static var current: ArtistProfile {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let p = try? JSONDecoder().decode(ArtistProfile.self, from: data) else { return ArtistProfile() }
            return p
        }
        set {
            var p = newValue
            p.name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
            p.link = p.link.trimmingCharacters(in: .whitespacesAndNewlines)
            p.email = p.email.trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = try? JSONEncoder().encode(p) { UserDefaults.standard.set(data, forKey: key) }
        }
    }

    /// Whether the person has been asked once to set it up (so the share screen asks only the first time).
    static var asked: Bool {
        get { UserDefaults.standard.bool(forKey: "artistProfileAsked") }
        set { UserDefaults.standard.set(newValue, forKey: "artistProfileAsked") }
    }

    /// "© 2026 Name. All rights reserved."
    static func copyright(_ name: String, year: Int) -> String { "© " + String(year) + " " + name + ". All rights reserved." }
}

/// Who made a piece and how to reach them, as written into a shared picture.
struct Signature: Equatable {
    var artist: String
    var copyright: String
    var link = ""
    var email = ""

    /// The signature for a page shared now: its own artist if it names one, otherwise the profile's. Nil when
    /// there is no name to sign with.
    static func make(profile: ArtistProfile = .current, details: PageDetails?, date: Date = Date()) -> Signature? {
        let other = (details?.artist ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = other.isEmpty ? profile.name.trimmingCharacters(in: .whitespacesAndNewlines) : other
        guard !name.isEmpty else { return nil }
        let year = Calendar.current.component(.year, from: date)
        return Signature(artist: name, copyright: ArtistProfile.copyright(name, year: year),
                         link: other.isEmpty ? profile.link : "", email: other.isEmpty ? profile.email : "")
    }

    /// What the share screens list, label and value.
    var lines: [(label: String, value: String)] {
        var l: [(String, String)] = [("Artist", artist), ("Copyright", copyright)]
        if !link.isEmpty { l.append(("Website", link)) }
        if !email.isEmpty { l.append(("Email", email)) }
        return l
    }
}
