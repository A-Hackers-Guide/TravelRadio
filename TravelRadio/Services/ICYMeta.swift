import Foundation

/// A parsed stream title. Understands plain "Artist - Title", iHeart's tagged
/// `Artist - text="Title" song_spot="M" length="00:03:39"` and `title="…",artist="…"` payloads.
struct ICYMeta: Hashable, Sendable {
    var artist: String
    var title: String
    /// true = music, false = spot/liner/ad, nil = unknown.
    var isMusic: Bool?
    var length: Double?

    var display: String { artist.isEmpty ? title : "\(artist) - \(title)" }

    /// Dynamically inserted ads (iHeart "adCon - <base64>", "adw_ad", long opaque tokens).
    var isAd: Bool {
        let a = artist.lowercased()
        if a == "adcon" || a.hasPrefix("adw") || a == "advert" || a == "ad" { return true }
        if title.count > 30, !title.contains(" "), title.range(of: #"^[A-Za-z0-9+/=_-]+$"#, options: .regularExpression) != nil { return true }
        return false
    }
    var isEmpty: Bool { artist.isEmpty && title.trimmingCharacters(in: .whitespaces).isEmpty }

    nonisolated static func field(_ name: String, in s: String) -> String? {
        guard let r = s.range(of: "\(name)=\"") else { return nil }
        let rest = s[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let v = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
        return v.isEmpty ? nil : v
    }

    nonisolated static func parse(_ raw: String) -> ICYMeta {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.contains("text=\"") {
            let title = field("text", in: s) ?? ""
            var artist = ""
            if let r = s.range(of: "text=\"") {
                artist = String(s[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                if artist.hasSuffix("-") { artist = String(artist.dropLast()).trimmingCharacters(in: .whitespaces) }
            }
            var music: Bool? = field("song_spot", in: s).map { $0.uppercased() == "M" }
            if artist.range(of: #"^zc\d+$"#, options: .regularExpression) != nil { artist = ""; music = false }
            var length: Double?
            if let l = field("length", in: s) {
                let parts = l.split(separator: ":").compactMap { Double($0) }
                length = parts.reduce(0) { $0 * 60 + $1 }
                if length == 0 { length = nil }
            }
            return ICYMeta(artist: artist, title: title, isMusic: music, length: length)
        }
        if s.contains("title=\""), let t = field("title", in: s) {
            return ICYMeta(artist: field("artist", in: s) ?? "", title: t, isMusic: nil, length: nil)
        }
        for sep in [" - ", " – ", " — "] {
            if let r = s.range(of: sep) {
                let a = s[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
                let t = s[r.upperBound...].trimmingCharacters(in: .whitespaces)
                if !a.isEmpty && !t.isEmpty { return ICYMeta(artist: a, title: t, isMusic: nil, length: nil) }
            }
        }
        return ICYMeta(artist: "", title: s, isMusic: nil, length: nil)
    }

    /// Best guess whether this title is a song (vs. a station ID, liner, ad, show name).
    nonisolated func looksLikeSong(callSign: String, frequency: String) -> Bool {
        if isAd || isEmpty { return false }
        if let isMusic { return isMusic }
        guard !artist.isEmpty, !title.isEmpty else { return false }
        let u = display.uppercased()
        let base = callSign.split(separator: "-").first.map { String($0).uppercased() } ?? callSign.uppercased()
        if u.contains(base) || (!frequency.isEmpty && u.contains(frequency)) { return false }
        let l = display.lowercased()
        let junk = ["commercial", "advert", "station id", "stationid", "news", "weather", "traffic", "sweeper", "promo", "spot block",
                    "jingle", "unknown", "liner", "imaging", "legal id", "www.", "http", ".com", ".org", "call us", "podcast", "sponsor"]
        if junk.contains(where: { l.contains($0) }) { return false }
        // All-caps short codes like "IHTTR - QK-SC - 01".
        if display.range(of: #"\d{2,}$"#, options: .regularExpression) != nil && display == display.uppercased() && title.count < 12 { return false }
        return true
    }
}
