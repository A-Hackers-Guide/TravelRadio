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
        guard MediaPolicy.privateDirectoryAPIs else { return [] }
        guard let u = URL(string: "https://opml.radiotime.com/Browse.ashx?c=local&latlon=\(Geo.coarse(lat)),\(Geo.coarse(lon))&render=json"),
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
        await tuneInURLs(id).first
    }

    /// Tune.ashx answers with numbers (bitrate, reliability), unlike the Browse lists.
    private struct TuneResponse: Decodable {
        struct Item: Decodable { var url: String?; var reliability: Int? }
        var body: [Item]
    }

    /// Every stream TuneIn lists for a station, best first.
    static func tuneInURLs(_ id: String) async -> [String] {
        guard let u = URL(string: "https://opml.radiotime.com/Tune.ashx?id=\(id)&render=json&formats=mp3,aac,ogg,hls"),
              let (data, _) = try? await session.data(from: u),
              let tune = try? JSONDecoder().decode(TuneResponse.self, from: data) else { return [] }
        // Most reliable first.
        return tune.body.sorted { ($0.reliability ?? 0) > ($1.reliability ?? 0) }.compactMap(\.url)
    }

    /// Every address worth trying for a stream, best first. Handles the "tunein:" and "iheart:"
    /// placeholders and old iHeart links (stream.revma.ihrhls.com/zc123), which now return 404.
    static func candidates(for raw: String) async -> [String] {
        let raw = raw.trimmingCharacters(in: .whitespaces)
        if raw.hasPrefix("tunein:") { return MediaPolicy.privateDirectoryAPIs ? await tuneInURLs(String(raw.dropFirst(7))) : [] }
        if let id = iHeartID(raw) {
            guard MediaPolicy.privateDirectoryAPIs else { return raw.hasPrefix("iheart:") ? [] : [raw] }
            let urls = await iHeartURLs(id)
            return urls.isEmpty ? ["https://stream.revma.ihrhls.com/zc\(id)/hls.m3u8"] : urls
        }
        return [raw]
    }

    /// "iheart:123" or a bare https://stream.revma.ihrhls.com/zc123 link → 123.
    static func iHeartID(_ raw: String) -> Int? {
        if raw.hasPrefix("iheart:") { return Int(raw.dropFirst(7)) }
        guard let u = URL(string: raw), u.host?.lowercased() == "stream.revma.ihrhls.com" else { return nil }
        let parts = u.path.split(separator: "/")
        guard parts.count == 1, parts[0].hasPrefix("zc") else { return nil }
        return Int(parts[0].dropFirst(2))
    }

    private struct IHeartLive: Decodable {
        struct Hit: Decodable { var streams: [String: String]? }
        var hits: [Hit]
    }

    /// The station's current stream addresses from iHeart, best first.
    static func iHeartURLs(_ id: Int) async -> [String] {
        guard let u = URL(string: "https://api.iheart.com/api/v2/content/liveStations/\(id)"),
              let (data, _) = try? await session.data(from: u),
              let r = try? JSONDecoder().decode(IHeartLive.self, from: data),
              let streams = r.hits.first?.streams else { return [] }
        let order = ["secure_hls_stream", "secure_shoutcast_stream", "hls_stream", "shoutcast_stream",
                     "secure_mp3_pls_stream", "pls_stream", "secure_pls_stream"]
        var out = order.compactMap { streams[$0] }.filter { !$0.isEmpty }
        for (_, v) in streams.sorted(by: { $0.key < $1.key }) where v.hasPrefix("http") && !out.contains(v) && !v.contains("rtmp") {
            out.append(v)
        }
        return out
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

    /// "WCVQ-HD2" / "WPLN HD3" → ("WCVQ", 2).
    static func hdCall(_ text: String) -> (String, Int)? {
        let up = text.uppercased()
        guard let r = up.range(of: #"\b([KWC][A-Z]{2,3})(?:-FM)?[ -]?HD([2-8])\b"#, options: .regularExpression) else { return nil }
        let m = String(up[r]).replacingOccurrences(of: "-FM", with: "")
        let digits = m.filter(\.isNumber)
        let call = m.prefix { $0.isLetter }
        guard let n = Int(String(digits.suffix(1))), call.count >= 3 else { return nil }
        return (String(call), n)
    }

    /// HD subchannels near a place from iHeart and TuneIn, keyed by the main station's call letters.
    static func hdChannels(city: String, tunein: [TuneInItem]) async -> [String: [StreamInfo]] {
        guard MediaPolicy.privateDirectoryAPIs else { return [:] }
        var out: [String: [(Int, StreamInfo)]] = [:]
        func add(_ call: String, _ n: Int, _ info: StreamInfo) {
            var list = out[call] ?? []
            guard !list.contains(where: { $0.0 == n }) else { return }
            list.append((n, info)); out[call] = list
        }
        for item in tunein {
            guard let (call, n) = hdCall(item.name) else { continue }
            add(call, n, StreamInfo(url: "tunein:\(item.guideID)", name: "\(call)-HD\(n) · \(item.name)", homepage: nil, favicon: item.image,
                                    tags: [item.genre].compactMap { $0 }, codec: item.format?.uppercased(), bitrate: item.bitrate,
                                    language: nil, uuid: nil, hls: false, votes: nil))
        }
        if !city.isEmpty {
            for n in 2...4 {
                let q = "HD\(n) \(city)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                guard let u = URL(string: "https://api.iheart.com/api/v3/search/all?keywords=\(q)&maxRows=30&bundle=false&station=true&artist=false&track=false&playlist=false&podcast=false"),
                      let (data, _) = try? await session.data(from: u),
                      let r = try? JSONDecoder().decode(IHeartSearch.self, from: data) else { continue }
                for h in r.results.stations {
                    guard let (call, num) = hdCall(h.callLetters ?? "") else { continue }
                    add(call, num, StreamInfo(url: "iheart:\(h.id)", name: "\(call)-HD\(num) · \(h.name ?? "")",
                                              homepage: "https://www.iheart.com/live/\(h.id)/", favicon: h.imageUrl,
                                              tags: [h.genre].compactMap { $0 }.filter { !$0.isEmpty },
                                              codec: "AAC", bitrate: nil, language: nil, uuid: nil, hls: false, votes: nil))
                }
            }
        }
        return out.mapValues { $0.sorted { $0.0 < $1.0 }.map(\.1) }
    }

    static func iHeart(for st: Station) async -> StreamInfo? {
        guard MediaPolicy.privateDirectoryAPIs else { return nil }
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
        return StreamInfo(url: "iheart:\(h.id)", name: h.name ?? st.callSign,
                          homepage: "https://www.iheart.com/live/\(h.id)/", favicon: h.imageUrl,
                          tags: [h.genre, h.description].compactMap { $0 }.filter { !$0.isEmpty },
                          codec: "AAC", bitrate: nil, language: nil, uuid: nil, hls: false, votes: nil)
    }
}
