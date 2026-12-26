import Foundation

/// Additional stream directories used to fill in stations Radio Browser doesn't know.
enum ExtraSources {
    struct TuneInItem {
        var band: Band
        var frequency: Double
        var name: String
        var genre: String?
        var subtext: String?
        var guideID: String
        var image: String?
        var bitrate: Int?
        var format: String?
    }

    private struct OPML: Decodable {
        struct Item: Decodable {
            var text: String?
            var guide_id: String?
            var subtext: String?
            var image: String?
            var bitrate: String?
            var formats: String?
            var item: String?
            var children: [Item]?
            var url: String?
            var media_type: String?
            enum CodingKeys: String, CodingKey { case text, guide_id, subtext, image, bitrate, formats, item, children, url, media_type }
        }
        var body: [Item]
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()

    /// TuneIn's "local radio" list for a coordinate: "95.5 | I-95 (Rock)".
    static func tuneInLocal(lat: Double, lon: Double) async -> [TuneInItem] {
        guard let u = URL(string: "https://opml.radiotime.com/Browse.ashx?c=local&latlon=\(lat),\(lon)&render=json"),
              let (data, _) = try? await session.data(from: u),
              let opml = try? JSONDecoder().decode(OPML.self, from: data) else { return [] }
        var out: [TuneInItem] = []
        for group in opml.body {
            let title = (group.text ?? "").uppercased()
            guard title == "FM" || title == "AM" else { continue }
            for e in group.children ?? [] where e.item == "station" {
                guard let text = e.text, let id = e.guide_id else { continue }
                let parts = text.components(separatedBy: " | ")
                guard parts.count >= 2, let f = Double(parts[0].trimmingCharacters(in: .whitespaces)) else { continue }
                var name = parts[1...].joined(separator: " | ")
                var genre: String?
                if let open = name.lastIndex(of: "("), name.hasSuffix(")") {
                    genre = String(name[name.index(after: open)..<name.index(before: name.endIndex)])
                    name = String(name[..<open]).trimmingCharacters(in: .whitespaces)
                }
                out.append(TuneInItem(band: title == "AM" ? .am : .fm, frequency: f, name: name, genre: genre, subtext: e.subtext,
                                      guideID: id, image: e.image, bitrate: Int(e.bitrate ?? ""), format: e.formats))
            }
        }
        return out
    }

    /// Turn a "tunein:s12345" placeholder into a real (short-lived) stream URL.
    static func resolveTuneIn(_ id: String) async -> String? {
        guard let u = URL(string: "https://opml.radiotime.com/Tune.ashx?id=\(id)&render=json&formats=mp3,aac,ogg,hls"),
              let (data, _) = try? await session.data(from: u),
              let opml = try? JSONDecoder().decode(OPML.self, from: data) else { return nil }
        return opml.body.compactMap(\.url).first
    }

    // MARK: iHeartRadio

    private struct IHeartSearch: Decodable {
        struct Results: Decodable { var stations: [Station] }
        struct Station: Decodable {
            var id: Int
            var name: String?
            var description: String?
            var callLetters: String?
            var frequency: String?
            var imageUrl: String?
            var genre: String?
        }
        var results: Results
    }

    static func iHeart(for st: Station) async -> StreamInfo? {
        let call = st.baseCall
        guard let u = URL(string: "https://api.iheart.com/api/v3/search/all?keywords=\(call)&maxRows=8&bundle=false&station=true&artist=false&track=false&playlist=false&podcast=false"),
              let (data, _) = try? await session.data(from: u),
              let r = try? JSONDecoder().decode(IHeartSearch.self, from: data) else { return nil }
        let wantSuffix = st.band == .am ? "AM" : "FM"
        let hit = r.results.stations.first { s in
            let cl = (s.callLetters ?? "").uppercased()
            return cl == "\(call)-\(wantSuffix)" || (cl == call && (s.frequency.flatMap(Double.init).map { abs($0 - st.frequency) < 0.05 } ?? false))
        }
        guard let h = hit else { return nil }
        return StreamInfo(url: "https://stream.revma.ihrhls.com/zc\(h.id)", name: h.name ?? st.callSign,
                          homepage: "https://www.iheart.com/live/\(h.id)/", favicon: h.imageUrl,
                          tags: [h.genre, h.description].compactMap { $0 }.filter { !$0.isEmpty },
                          codec: "AAC", bitrate: nil, language: nil, uuid: nil, hls: false, votes: nil)
    }
}
