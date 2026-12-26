import Foundation

/// Rich info about the song a station is playing: album art, 30-second preview, music video preview and links.
struct SongInfo: Codable, Hashable, Identifiable {
    var id: String { "\(artist)|\(title)" }
    var raw: String
    var title: String
    var artist: String
    var album: String?
    var artworkURL: String?
    var previewURL: String?
    var videoPreviewURL: String?
    var appleMusicURL: String?
    var genre: String?
    var releaseYear: String?
    var durationMs: Int?
    var explicit: Bool?

    var query: String { artist.isEmpty ? title : "\(artist) \(title)" }

    private var encodedQuery: String { query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "" }
    var spotifyURL: URL? { URL(string: "https://open.spotify.com/search/\(encodedQuery)") }
    var spotifyAppURL: URL? { URL(string: "spotify:search:\(encodedQuery)") }
    var youtubeMusicURL: URL? { URL(string: "https://music.youtube.com/search?q=\(encodedQuery)") }
    var youtubeVideoURL: URL? { URL(string: "https://www.youtube.com/results?search_query=\(encodedQuery)+official+video") }
    var appleMusicSearchURL: URL? { URL(string: appleMusicURL ?? "https://music.apple.com/search?term=\(encodedQuery)") }
    var amazonMusicURL: URL? { URL(string: "https://music.amazon.com/search/\(encodedQuery)") }
    var tidalURL: URL? { URL(string: "https://listen.tidal.com/search?q=\(encodedQuery)") }
    var deezerURL: URL? { URL(string: "https://www.deezer.com/search/\(encodedQuery)") }
    var pandoraURL: URL? { URL(string: "https://www.pandora.com/search/\(encodedQuery)/all") }
    var geniusURL: URL? { URL(string: "https://genius.com/search?q=\(encodedQuery)") }
}

actor SongInfoService {
    static let shared = SongInfoService()
    private var cache: [String: SongInfo] = [:]
    private var misses: Set<String> = []

    /// Station-ID jingles, ads and talk segments that aren't songs.
    nonisolated static func looksLikeSong(_ raw: String) -> Bool {
        let l = raw.lowercased()
        let junk = ["commercial", "advert", "station id", "stationid", "news", "weather", "traffic", "live", "sweeper",
                    "promo", "spot block", "jingle", "unknown", "liner", "imaging", "legal id", "break", "www.", "http", ".com", "call us"]
        if junk.contains(where: { l.contains($0) }) && !l.contains(" - ") { return false }
        // Ad-insertion markers some streams send as the title.
        let squashed = l.filter { $0.isLetter }
        let markers = ["preroll", "midroll", "postroll", "adbreak", "interstitial", "underwriting", "targetspot", "adswizz", "tritonad"]
        if markers.contains(where: squashed.contains) { return false }
        if ["ad", "ads", "psa", "spot", "spots", "id", "sponsor", "advertisement", "outro", "intro", "silence", "test"].contains(squashed) { return false }
        return raw.count > 3
    }

    nonisolated static func split(_ raw: String) -> (artist: String, title: String) {
        var s = raw
        // Strip trailing junk like StreamUrl or [Explicit]
        if let r = s.range(of: "StreamUrl", options: .caseInsensitive) { s = String(s[..<r.lowerBound]) }
        s = s.replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        for sep in [" - ", " – ", " — ", " / ", " by "] {
            if let r = s.range(of: sep) {
                let a = s[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
                let t = s[r.upperBound...].trimmingCharacters(in: .whitespaces)
                if sep == " by " { return (t, a) }
                if !a.isEmpty && !t.isEmpty { return (a, t) }
            }
        }
        return ("", s)
    }

    private struct ITunesResponse: Decodable {
        struct Item: Decodable {
            var trackName: String?
            var artistName: String?
            var collectionName: String?
            var artworkUrl100: String?
            var previewUrl: String?
            var trackViewUrl: String?
            var primaryGenreName: String?
            var releaseDate: String?
            var trackTimeMillis: Int?
            var kind: String?
            var trackExplicitness: String?
        }
        var results: [Item]
    }

    nonisolated static func simplify(_ s: String) -> String {
        var t = s.lowercased()
        for cut in ["(", "[", " feat", " ft.", " ft ", " featuring", " with "] {
            if let r = t.range(of: cut) { t = String(t[..<r.lowerBound]) }
        }
        t = t.replacingOccurrences(of: "&", with: " and ")
        let words = t.filter { $0.isLetter || $0.isNumber || $0 == " " }.split(separator: " ")
            // "Rock 'N Roll", "Rock & Roll" and "Rock And Roll" are the same title.
            .map { $0 == "n" ? "and" : String($0) }
        return words.joined(separator: " ")
    }

    private func itunes(_ term: String, entity: String) async -> [ITunesResponse.Item] {
        let cc = Locale.current.region?.identifier.lowercased() ?? "us"
        guard let q = term.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://itunes.apple.com/search?term=\(q)&entity=\(entity)&limit=8&country=\(cc)"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let r = try? JSONDecoder().decode(ITunesResponse.self, from: data) else { return [] }
        return r.results
    }

    /// How closely two simplified names agree: 2 = same, 1 = one contains the other, 0 = no.
    private static func agree(_ x: String, _ y: String) -> Int {
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        if x == y { return 2 }
        // "Contains" only counts for names long enough not to match by accident.
        if min(x.count, y.count) >= 4, x.contains(y) || y.contains(x) { return 1 }
        return 0
    }

    /// The result that is really this song: the title AND the artist must agree (in either order,
    /// since some stations send "Title - Artist"). Without an artist nothing is trusted, so the
    /// app never shows a different singer's song with the same name.
    private func best(_ items: [ITunesResponse.Item], artist: String, title: String) -> ITunesResponse.Item? {
        let a = Self.simplify(artist), t = Self.simplify(title)
        guard !a.isEmpty, !t.isEmpty else { return nil }
        let scored = items.compactMap { it -> (Int, ITunesResponse.Item)? in
            let ia = Self.simplify(it.artistName ?? ""), itn = Self.simplify(it.trackName ?? "")
            let straight = (Self.agree(itn, t), Self.agree(ia, a))
            let swapped = (Self.agree(itn, a), Self.agree(ia, t))
            let score = [straight, swapped].filter { $0.0 > 0 && $0.1 > 0 }.map { $0.0 + $0.1 }.max() ?? 0
            return score > 0 ? (score, it) : nil
        }
        return scored.max { $0.0 < $1.0 }?.1
    }

    func lookup(_ raw: String) async -> SongInfo? {
        let key = raw.lowercased()
        if let c = cache[key] { return c }
        guard Self.looksLikeSong(raw), !misses.contains(key) else { return nil }
        let (artist, title) = Self.split(raw)
        var info = SongInfo(raw: raw, title: title, artist: artist)

        async let songs = itunes("\(artist) \(title)", entity: "song")
        async let videos = itunes("\(artist) \(title)", entity: "musicVideo")
        let s = await songs, v = await videos
        if let m = best(s, artist: artist, title: title) {
            info.title = m.trackName ?? title
            info.artist = m.artistName ?? artist
            info.album = m.collectionName
            info.artworkURL = m.artworkUrl100?.replacingOccurrences(of: "100x100bb", with: "1000x1000bb")
            info.previewURL = m.previewUrl
            info.appleMusicURL = m.trackViewUrl
            info.genre = m.primaryGenreName
            info.releaseYear = m.releaseDate.map { String($0.prefix(4)) }
            info.durationMs = m.trackTimeMillis
            info.explicit = m.trackExplicitness == "explicit"
        }
        if let mv = best(v, artist: info.artist, title: info.title) {
            info.videoPreviewURL = mv.previewUrl
            if info.artworkURL == nil { info.artworkURL = mv.artworkUrl100?.replacingOccurrences(of: "100x100bb", with: "1000x1000bb") }
        }
        if info.artworkURL == nil && info.videoPreviewURL == nil { misses.insert(key) }
        cache[key] = info
        return info
    }
}
