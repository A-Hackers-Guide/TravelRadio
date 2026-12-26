import Foundation

/// Out-of-band "now playing" feeds for streams that don't send song titles inside the audio.
enum NowPlayingFeeds {
    /// StreamTheWorld / Triton mount name, e.g. ".../WRLTFMAAC_SC" → "WRLTFM".
    static func tritonMount(for url: String) -> String? {
        guard url.lowercased().contains("streamtheworld.com") else { return nil }
        guard var last = URL(string: url)?.lastPathComponent, !last.isEmpty else { return nil }
        if let dot = last.firstIndex(of: ".") { last = String(last[..<dot]) }
        var m = last.uppercased()
        for suffix in ["_SC", "_S01", "_ADP", "AACIHR", "AAC_IHR", "AAC", "_IHR", "IHR", "MP3"] where m.hasSuffix(suffix) {
            m.removeLast(suffix.count)
        }
        return m.isEmpty ? nil : m
    }

    static func tritonNowPlaying(mount: String) async -> String? {
        guard let u = URL(string: "https://np.tritondigital.com/public/nowplaying?mountName=\(mount)&numberToFetch=1&eventType=track"),
              let (data, _) = try? await URLSession.shared.data(from: u) else { return nil }
        let xml = String(decoding: data, as: UTF8.self)
        func prop(_ name: String) -> String? {
            guard let r = xml.range(of: "name=\"\(name)\"><![CDATA[") else { return nil }
            let rest = xml[r.upperBound...]
            guard let e = rest.range(of: "]]>") else { return nil }
            let v = String(rest[..<e.lowerBound]).trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : v
        }
        guard let title = prop("cue_title") else { return nil }
        let artist = prop("track_artist_name")
        func nice(_ s: String) -> String { s == s.uppercased() ? s.capitalized : s }
        return artist.map { "\(nice($0)) - \(nice(title))" } ?? nice(title)
    }
}
