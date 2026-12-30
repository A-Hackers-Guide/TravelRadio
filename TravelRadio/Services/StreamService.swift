import Foundation
import CoreLocation

/// A station record from the Radio Browser community directory (radio-browser.info).
struct RBStation: Decodable, Hashable {
    var stationuuid: String
    var name: String
    var url: String
    var url_resolved: String?
    var homepage: String?
    var favicon: String?
    var tags: String?
    var state: String?
    var iso_3166_2: String?
    var countrycode: String?
    var codec: String?
    var bitrate: Int?
    var hls: Int?
    var votes: Int?
    var language: String?
    var geo_lat: Double?
    var geo_long: Double?
    var lastcheckok: Int?

    var stream: StreamInfo {
        StreamInfo(url: (url_resolved?.isEmpty == false ? url_resolved! : url),
                   name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                   homepage: homepage?.isEmpty == true ? nil : homepage,
                   favicon: favicon?.isEmpty == true ? nil : favicon,
                   tags: (tags ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                   codec: codec, bitrate: bitrate == 0 ? nil : bitrate,
                   language: language?.isEmpty == true ? nil : language,
                   uuid: stationuuid, hls: hls == 1, votes: votes)
    }
}

actor StreamService {
    static let shared = StreamService()

    private let servers = ["https://de1.api.radio-browser.info", "https://fi1.api.radio-browser.info",
                           "https://de2.api.radio-browser.info", "https://all.api.radio-browser.info"]
    private var serverIndex = 0
    private var statePools: [String: (Date, [RBStation])] = [:]
    private var callCache: [String: [RBStation]] = [:]
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.httpAdditionalHeaders = ["User-Agent": "TravelRadio/1.0"]
        return URLSession(configuration: c)
    }()

    // MARK: Networking

    private func query(_ path: String, _ items: [URLQueryItem]) async throws -> [RBStation] {
        var lastError: Error = URLError(.badServerResponse)
        for _ in 0..<servers.count {
            var comps = URLComponents(string: servers[serverIndex] + path)!
            comps.queryItems = items
            do {
                let (data, resp) = try await session.data(from: comps.url!)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                return try JSONDecoder().decode([RBStation].self, from: data)
            } catch {
                lastError = error
                serverIndex = (serverIndex + 1) % servers.count
            }
        }
        throw lastError
    }

    func search(name: String, country: String? = nil, limit: Int = 50) async throws -> [RBStation] {
        var items = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "hidebroken", value: "true"),
                     URLQueryItem(name: "order", value: "votes"), URLQueryItem(name: "reverse", value: "true"),
                     URLQueryItem(name: "limit", value: String(limit))]
        if let country { items.append(URLQueryItem(name: "countrycode", value: country)) }
        return try await query("/json/stations/search", items)
    }

    func pool(country: String, state: String) async -> [RBStation] {
        let key = "\(country)|\(state)"
        if let (date, list) = statePools[key], Date().timeIntervalSince(date) < 3600 { return list }
        let full = USStates.names[state.uppercased()] ?? state
        let items = [URLQueryItem(name: "countrycode", value: country), URLQueryItem(name: "state", value: full),
                     URLQueryItem(name: "hidebroken", value: "true"), URLQueryItem(name: "limit", value: "3000")]
        let list = (try? await query("/json/stations/search", items)) ?? []
        statePools[key] = (Date(), list)
        return list
    }

    func nearbyOnline(lat: Double, lon: Double, radiusKm: Double, limit: Int = 80) async -> [RBStation] {
        let items = [URLQueryItem(name: "geo_lat", value: String(Geo.coarse(lat))), URLQueryItem(name: "geo_long", value: String(Geo.coarse(lon))),
                     URLQueryItem(name: "geo_distance", value: String(Int(radiusKm * 1000))),
                     URLQueryItem(name: "has_geo_info", value: "true"), URLQueryItem(name: "hidebroken", value: "true"),
                     URLQueryItem(name: "order", value: "votes"), URLQueryItem(name: "reverse", value: "true"),
                     URLQueryItem(name: "limit", value: String(limit))]
        return (try? await query("/json/stations/search", items)) ?? []
    }

    func topStations(country: String?, tag: String? = nil, limit: Int = 60) async -> [RBStation] {
        var items = [URLQueryItem(name: "hidebroken", value: "true"), URLQueryItem(name: "order", value: "votes"),
                     URLQueryItem(name: "reverse", value: "true"), URLQueryItem(name: "limit", value: String(limit))]
        if let country { items.append(URLQueryItem(name: "countrycode", value: country)) }
        if let tag { items.append(URLQueryItem(name: "tag", value: tag)) }
        return (try? await query("/json/stations/search", items)) ?? []
    }

    /// Tell Radio Browser a stream was played (keeps its popularity rankings honest).
    func reportClick(uuid: String) async {
        _ = try? await session.data(from: URL(string: servers[serverIndex] + "/json/url/\(uuid)")!)
    }

    // MARK: Matching

    struct MatchResult {
        var main: [String: StreamInfo] = [:]
        var hd: [String: [StreamInfo]] = [:]
        var unmatchedOnline: [RBStation] = []
    }

    nonisolated static func normalized(_ s: String) -> String {
        s.uppercased().replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
    }

    nonisolated static func tokens(_ s: String) -> Set<String> {
        Set(normalized(s).components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".")).inverted)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
            .filter { !$0.isEmpty })
    }

    nonisolated static func hdNumber(_ name: String) -> Int? {
        let n = normalized(name).replacingOccurrences(of: " ", with: "")
        for i in 2...8 where n.contains("HD\(i)") { return i }
        return nil
    }

    /// "HD2 · Classical 90.3" from names like "WPLN-HD2 · Classical 90.3 WPLN".
    nonisolated static func hdLabel(_ s: StreamInfo) -> String {
        let n = hdNumber(s.name) ?? 2
        var rest = s.name.replacingOccurrences(of: #"\b[KWC][A-Z]{2,3}(-FM)?[ -]?HD\d\b"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\bHD ?\d\b"#, with: "", options: [.regularExpression, .caseInsensitive])
        rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: " ·-|–"))
        return rest.isEmpty ? "HD\(n)" : "HD\(n) · \(rest)"
    }

    nonisolated static func freqKey(_ st: Station) -> String {
        st.band == .am ? String(Int(st.frequency)) : String(format: "%.1f", st.frequency)
    }

    /// Match a region's Radio Browser streams against the FCC stations we found.
    func match(stations: [Station]) async -> MatchResult {
        var result = MatchResult()
        let pairs = Set(stations.filter { $0.band != .online && ["US", "CA"].contains($0.country.uppercased()) }
            .map { "\($0.country.uppercased())|\($0.state.uppercased())" })
        // Busiest states first, capped so we stay quick on the road.
        let counts = Dictionary(grouping: stations, by: { "\($0.country.uppercased())|\($0.state.uppercased())" }).mapValues(\.count)
        let ordered = pairs.sorted { (counts[$0] ?? 0) > (counts[$1] ?? 0) }.prefix(5)

        var pool: [RBStation] = []
        await withTaskGroup(of: [RBStation].self) { group in
            for p in ordered {
                let parts = p.split(separator: "|").map(String.init)
                guard parts.count == 2 else { continue }
                group.addTask { await self.pool(country: parts[0], state: parts[1]) }
            }
            for await list in group { pool += list }
        }

        var usedUUIDs = Set<String>()
        var best: [String: (Int, RBStation)] = [:]
        var logos: [String: (Int, String)] = [:]   // best-voted logo among a station's matched streams

        for rb in pool {
            let toks = Self.tokens(rb.name + " " + (rb.homepage ?? "").replacingOccurrences(of: ".", with: " "))
            let nameToks = Self.tokens(rb.name)
            let rbState = (rb.iso_3166_2 ?? "").uppercased().replacingOccurrences(of: "US-", with: "").replacingOccurrences(of: "CA-", with: "")
            let rbStateName = (rb.state ?? "").uppercased()
            let hd = Self.hdNumber(rb.name)

            var candidates: [(Int, Station)] = []
            for st in stations where st.band != .online {
                var score = 0
                let call = st.baseCall
                if toks.contains(call) || toks.contains(st.callSign.uppercased()) { score += 10 }
                let fk = Self.freqKey(st)
                let freqHit = nameToks.contains(fk)
                if freqHit { score += 5 }
                let full = (USStates.names[st.state.uppercased()] ?? st.state).uppercased()
                let stateHit = rbState == st.state.uppercased() || (!full.isEmpty && rbStateName == full)
                if stateHit { score += 2 }
                let cityHit = !st.city.isEmpty && rb.name.uppercased().contains(st.city.uppercased())
                if cityHit { score += 2 }
                var geoNear = false
                if let la = rb.geo_lat, let lo = rb.geo_long, la != 0 || lo != 0 {
                    let d = Geo.distanceKm(.init(latitude: la, longitude: lo), st.coordinate)
                    geoNear = d < 80
                    if d > 250 && score < 10 { continue }
                }
                if st.band == .am, nameToks.contains("AM") { score += 1 }
                if st.band.isFMFamily, nameToks.contains("FM") { score += 1 }
                // Need either the call sign, or frequency + (state or city).
                let ok = score >= 10 || (freqHit && stateHit && (cityHit || geoNear))
                if ok { candidates.append((score - Int(st.distanceKm / 50), st)) }
            }
            guard let top = candidates.max(by: { $0.0 < $1.0 }) else {
                result.unmatchedOnline.append(rb)
                continue
            }
            let st = top.1
            if let hd {
                var list = result.hd[st.id] ?? []
                if !list.contains(where: { $0.url == rb.stream.url }) {
                    var info = rb.stream
                    info.name = info.name.isEmpty ? "\(st.callSign)-HD\(hd)" : info.name
                    list.append(info)
                }
                result.hd[st.id] = list
                usedUUIDs.insert(rb.stationuuid)
                continue
            }
            let score = top.0 * 1000 + min(999, rb.votes ?? 0)
            if let f = rb.stream.favicon, f.hasPrefix("http"), (logos[st.id]?.0 ?? -1) < score { logos[st.id] = (score, f) }
            if let cur = best[st.id], cur.0 >= score { continue }
            best[st.id] = (score, rb)
        }

        for (id, pair) in best {
            var main = pair.1.stream
            // The best stream may have no logo while another stream for the same station does.
            if !(main.favicon ?? "").hasPrefix("http"), let logo = logos[id]?.1 { main.favicon = logo }
            result.main[id] = main
            usedUUIDs.insert(pair.1.stationuuid)
        }
        result.unmatchedOnline.removeAll { usedUUIDs.contains($0.stationuuid) }
        for (k, v) in result.hd { result.hd[k] = v.sorted { (Self.hdNumber($0.name) ?? 9, $0.name) < (Self.hdNumber($1.name) ?? 9, $1.name) } }
        return result
    }

    /// Slower one-off lookup for a single station (used when the region pass found nothing).
    func deepMatch(_ st: Station) async -> (StreamInfo?, [StreamInfo]) {
        let call = st.baseCall
        let list: [RBStation]
        if let cached = callCache[call] { list = cached } else {
            list = (try? await search(name: call, limit: 40)) ?? []
            callCache[call] = list
        }
        let hits = list.filter { Self.tokens($0.name + " " + ($0.homepage ?? "").replacingOccurrences(of: ".", with: " ")).contains(call) }
        let hd = hits.filter { Self.hdNumber($0.name) != nil }.map(\.stream)
        var main = hits.filter { Self.hdNumber($0.name) == nil }
            .filter { rb in
                // Same call letters on the other band (WSB-AM vs WSB-FM) — prefer the matching frequency if named.
                let toks = Self.tokens(rb.name)
                let other = st.band.isAM ? toks.contains("FM") : toks.contains("AM")
                return !other || toks.contains(Self.freqKey(st))
            }
            .max { ($0.votes ?? 0) < ($1.votes ?? 0) }?.stream
        if var m = main, !(m.favicon ?? "").hasPrefix("http"),
           let logo = hits.filter({ Self.hdNumber($0.name) == nil }).sorted(by: { ($0.votes ?? 0) > ($1.votes ?? 0) })
               .compactMap({ $0.stream.favicon }).first(where: { $0.hasPrefix("http") }) {
            m.favicon = logo; main = m
        }
        if main == nil { main = await ExtraSources.iHeart(for: st) }
        if main == nil { main = await probeTriton(st) }
        return (main, hd)
    }

    // MARK: StreamTheWorld probing

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private lazy var probeSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        return URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
    }()
    private var probeCache: [String: StreamInfo?] = [:]

    /// Many US stations stream from StreamTheWorld under predictable mount names (WIXVFM, WSBAM…).
    func probeTriton(_ st: Station) async -> StreamInfo? {
        let call = st.baseCall
        guard call.range(of: "^[KWC][A-Z]{2,3}$", options: .regularExpression) != nil else { return nil }
        if let c = probeCache[call + st.band.rawValue] { return c }
        let mounts = st.band == .am ? ["\(call)AM", call] : ["\(call)FM", "\(call)FMAAC", call]
        var found: StreamInfo?
        for m in mounts {
            guard let u = URL(string: "https://playerservices.streamtheworld.com/api/livestream-redirect/\(m).mp3") else { continue }
            var req = URLRequest(url: u)
            req.httpMethod = "HEAD"
            if let (_, resp) = try? await probeSession.data(for: req), let code = (resp as? HTTPURLResponse)?.statusCode, code == 302 || code == 200 {
                found = StreamInfo(url: u.absoluteString, name: "\(st.callSign) \(st.dialLabel)", homepage: nil, favicon: nil,
                                   tags: [], codec: "MP3", bitrate: nil, language: nil, uuid: nil, hls: false, votes: nil)
                break
            }
        }
        probeCache[call + st.band.rawValue] = found
        return found
    }

    // MARK: Networks / sister streams

    nonisolated static func brand(for st: Station) -> String? {
        let lic = st.licensee.uppercased()
        let name = st.stream?.name.uppercased() ?? ""
        if lic.contains("EDUCATIONAL MEDIA FOUNDATION") { return name.contains("AIR1") || name.contains("AIR 1") ? "Air1" : "K-LOVE" }
        if name.contains("K-LOVE") || name.contains("K LOVE") || name.contains("KLOVE") { return "K-LOVE" }
        if name.contains("AIR1") { return "Air1" }
        if lic.contains("AMERICAN FAMILY ASSOCIATION") { return "AFR" }
        if lic.contains("FAMILY STATIONS") { return "Family Radio" }
        if lic.contains("MOODY BIBLE") { return "Moody Radio" }
        if lic.contains("BOTT ") { return "Bott Radio" }
        if lic.contains("RELEVANT RADIO") { return "Relevant Radio" }
        if lic.contains("CALVARY CHAPEL") { return "CSN" }
        if lic.contains("SALEM") && name.contains("FISH") { return "The Fish" }
        if lic.contains("IHEART") || lic.contains("CAPSTAR") || lic.contains("CITICASTERS") || lic.contains("CLEAR CHANNEL") { return nil }
        guard let raw = st.stream?.name, !raw.isEmpty else { return nil }
        // Strip call signs, frequencies, band words and the city to find the brand.
        var words = raw.replacingOccurrences(of: "|", with: " ").replacingOccurrences(of: " - ", with: " ").split(separator: " ").map(String.init)
        let skip: Set<String> = ["FM", "AM", "HD", "HD1", "HD2", "HD3", "RADIO", "THE", "-", "&", st.baseCall, st.callSign.uppercased(),
                                 st.city.uppercased(), st.state.uppercased(), (USStates.names[st.state.uppercased()] ?? "").uppercased()]
        words.removeAll { w in
            let u = w.uppercased().trimmingCharacters(in: .punctuationCharacters)
            return skip.contains(u) || Double(u) != nil || u.isEmpty
        }
        let brand = words.prefix(3).joined(separator: " ").trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        return brand.count >= 3 ? brand : nil
    }

    private static let callPattern = try! NSRegularExpression(pattern: "\\b[KWC][A-Z]{2,3}\\b")
    private static let freqPattern = try! NSRegularExpression(pattern: "\\b(8[7-9]|9\\d|10[0-7])\\.\\d\\b|\\b(5[3-9]\\d|[6-9]\\d\\d|1[0-6]\\d\\d|1700)\\b")

    /// Network sister streams such as "K-LOVE Christmas", "K-LOVE 80's", "Air1 Worship".
    func sisterStreams(for st: Station) async -> (brand: String, streams: [StreamInfo])? {
        guard let brand = Self.brand(for: st) else { return nil }
        let results = (try? await search(name: brand, limit: 120)) ?? []
        let b = Self.normalized(brand).replacingOccurrences(of: " ", with: "")
        var seen = Set<String>()
        var out: [StreamInfo] = []
        for rb in results {
            let n = Self.normalized(rb.name).replacingOccurrences(of: " ", with: "")
            guard n.contains(b) else { continue }
            if rb.stream.url == st.stream?.url { continue }
            let range = NSRange(rb.name.startIndex..., in: rb.name)
            // Skip other local affiliates ("90.7 K-LOVE", "WLVU K-Love Nashville").
            if Self.freqPattern.firstMatch(in: rb.name, range: range) != nil { continue }
            if Self.callPattern.firstMatch(in: rb.name.uppercased(), range: range) != nil { continue }
            let key = n.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            out.append(rb.stream)
        }
        out.sort { a, b in
            let aMain = Self.normalized(a.name).replacingOccurrences(of: " ", with: "") == Self.normalized(brand).replacingOccurrences(of: " ", with: "")
            let bMain = Self.normalized(b.name).replacingOccurrences(of: " ", with: "") == Self.normalized(brand).replacingOccurrences(of: " ", with: "")
            if aMain != bMain { return aMain }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return out.isEmpty ? nil : (brand, out)
    }
}
