import Foundation
import CoreLocation

/// Pulls every licensed AM / FM / LPFM / translator facility near a point from the FCC's
/// public CDBS query tools (covers the US plus Canadian and Mexican border stations).
struct FCCService {
    enum FCCError: LocalizedError {
        case badResponse
        var errorDescription: String? { "The FCC station database didn't answer. Try again in a moment." }
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.httpAdditionalHeaders = ["User-Agent": "TravelRadio/1.0 (iOS)"]
        return URLSession(configuration: c)
    }()

    private static func dms(_ value: Double) -> (Int, Int, Double) {
        let v = abs(value)
        let d = Int(v)
        let mFull = (v - Double(d)) * 60
        let m = Int(mFull)
        let s = (mFull - Double(m)) * 60
        return (d, m, (s * 10).rounded() / 10)
    }

    private static func locationQuery(lat rawLat: Double, lon rawLon: Double, radiusKm: Double) -> String {
        // Privacy: only a coarse (~1 km) position ever leaves the device.
        let lat = Geo.coarse(rawLat), lon = Geo.coarse(rawLon)
        let (la, lam, las) = dms(lat)
        let (lo, lom, los) = dms(lon)
        return "dist=\(Int(radiusKm.rounded()))&dlat2=\(la)&mlat2=\(lam)&slat2=\(las)&NS=\(lat >= 0 ? "N" : "S")"
            + "&dlon2=\(lo)&mlon2=\(lom)&slon2=\(los)&EW=\(lon >= 0 ? "E" : "W")&size=9"
    }

    func fetchAll(near coord: CLLocationCoordinate2D, radiusKm: Double, includeLowPower: Bool, includeTranslators: Bool) async throws -> [Station] {
        async let fm = fetchFM(near: coord, radiusKm: radiusKm)
        // AM signals travel much further than FM, so look a bit wider.
        async let am = fetchAM(near: coord, radiusKm: min(radiusKm * 1.5, 300))
        var all = try await fm + am
        if !includeLowPower { all.removeAll { $0.band == .lpfm } }
        if !includeTranslators { all.removeAll { $0.band == .translator } }
        for i in all.indices {
            all[i].distanceKm = Geo.distanceKm(coord, all[i].coordinate)
            all[i].bearing = Geo.bearing(from: coord, to: all[i].coordinate)
        }
        return all.sorted { $0.distanceKm < $1.distanceKm }
    }

    func fetchFM(near coord: CLLocationCoordinate2D, radiusKm: Double) async throws -> [Station] {
        let q = "call=&freq=0.0&fre2=108.0&serv=&status=&facid=&asrn=&class=&list=4&NextTab=Results+to+Next+Page%2FTab&"
            + Self.locationQuery(lat: coord.latitude, lon: coord.longitude, radiusKm: radiusKm)
        let text = try await get("https://transition.fcc.gov/fcc-bin/fmq?" + q)
        return Self.parse(text, am: false)
    }

    func fetchAM(near coord: CLLocationCoordinate2D, radiusKm: Double) async throws -> [Station] {
        let q = "call=&freq=530&fre2=1700&type=0&facid=&class=&list=4&NextTab=Results+to+Next+Page%2FTab&"
            + Self.locationQuery(lat: coord.latitude, lon: coord.longitude, radiusKm: radiusKm)
        let text = try await get("https://transition.fcc.gov/fcc-bin/amq?" + q)
        return Self.parse(text, am: true)
    }

    /// Look a single station up by call sign anywhere in the database.
    func lookup(call: String) async throws -> [Station] {
        let c = call.uppercased().addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? call
        async let fm = get("https://transition.fcc.gov/fcc-bin/fmq?call=\(c)&list=4&size=9")
        async let am = get("https://transition.fcc.gov/fcc-bin/amq?call=\(c)&list=4&size=9")
        let fmText = (try? await fm) ?? ""
        let amText = (try? await am) ?? ""
        return Self.parse(fmText, am: false) + Self.parse(amText, am: true)
    }

    private func get(_ url: String) async throws -> String {
        guard let u = URL(string: url) else { throw FCCError.badResponse }
        var lastError: Error = FCCError.badResponse
        for attempt in 0..<3 {
            do {
                let (data, resp) = try await Self.session.data(from: u)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw FCCError.badResponse }
                return String(decoding: data, as: UTF8.self)
            } catch {
                lastError = error
                try? await Task.sleep(nanoseconds: UInt64(500_000_000 * (attempt + 1)))
            }
        }
        throw lastError
    }

    // MARK: Parsing

    private static func num(_ s: String) -> Double? {
        let cleaned = s.replacingOccurrences(of: "kW", with: "")
            .replacingOccurrences(of: "MHz", with: "")
            .replacingOccurrences(of: "kHz", with: "")
            .replacingOccurrences(of: "m", with: "")
            .trimmingCharacters(in: .whitespaces)
        return Double(cleaned)
    }

    private static func statusRank(_ s: String) -> Int {
        switch s {
        case "LIC": 0
        case "STA": 1
        case "MOD": 2
        case "CP": 3
        case "APP": 4
        default: 9
        }
    }

    static func parse(_ text: String, am: Bool) -> [Station] {
        var groups: [String: [Station]] = [:]

        for rawLine in text.split(whereSeparator: \.isNewline) {
            var f = rawLine.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard f.count > 27 else { continue }
            if f.first == "" { f.removeFirst() }
            guard f.count > 26 else { continue }

            var call = f[0]
            guard let freq = num(f[1]) else { continue }
            if call.isEmpty || call == "-" || call == "NEW" {
                call = am ? String(format: "AM %.0f", freq) : String(format: "FM %.1f", freq)
            }
            let service = f[2].uppercased()
            let status = f[8].uppercased()

            let band: Band
            if am {
                guard service == "AM" else { continue }
                band = .am
            } else {
                switch service {
                case "FM": band = .fm
                case "FL": band = .lpfm
                case "FX": band = .translator
                default: continue // allotments, boosters, aux, etc.
                }
            }
            guard ["LIC", "CP", "MOD", "STA"].contains(status) else { continue }

            let latD = Double(f[19]) ?? 0, latM = Double(f[20]) ?? 0, latS = Double(f[21]) ?? 0
            let lonD = Double(f[23]) ?? 0, lonM = Double(f[24]) ?? 0, lonS = Double(f[25]) ?? 0
            var lat = latD + latM / 60 + latS / 3600
            var lon = lonD + lonM / 60 + lonS / 3600
            if f[18].uppercased() == "S" { lat = -lat }
            if f[22].uppercased() == "W" { lon = -lon }
            guard lat != 0 || lon != 0 else { continue }

            let facID = f[17].isEmpty ? nil : f[17]
            let key = "\(band.rawValue)-\(facID ?? call)"

            let st = Station(
                id: key, callSign: call, band: band, frequency: freq,
                channel: am ? nil : (f[3].isEmpty ? nil : f[3]),
                city: f[9], state: f[10], country: f[11], licensee: f[26],
                facilityID: facID, stationClass: f[6].isEmpty || f[6] == "-" ? nil : f[6],
                status: status, hours: am ? f[4] : nil,
                directional: am ? (f[14].lowercased().contains("directional") && !f[14].lowercased().contains("non")) : f[4].uppercased() == "DA",
                powerKW: num(f[13]), powerVerticalKW: am ? nil : num(f[14]), nightPowerKW: nil,
                haatMeters: am ? nil : (num(f[15]) ?? num(f[16])),
                latitude: lat, longitude: lon,
                applicationID: f[12].isEmpty ? nil : f[12]
            )

            groups[key, default: []].append(st)
        }

        var result: [Station] = []
        for (_, rows) in groups {
            let best = rows.map { statusRank($0.status ?? "") }.min() ?? 9
            // A construction permit with no call sign is a station that hasn't been built yet.
            if best >= statusRank("CP"), let c = rows.first?.callSign, c.hasPrefix("FM ") || c.hasPrefix("AM ") { continue }
            let current = rows.filter { statusRank($0.status ?? "") == best }
            guard var main = current.first(where: { ($0.hours ?? "").uppercased() == "UNL" })
                    ?? current.first(where: { ($0.hours ?? "").uppercased() == "DAY" })
                    ?? current.first else { continue }
            if am {
                let night = current.first(where: { ($0.hours ?? "").uppercased() == "NGT" })
                let hasDay = current.contains { ($0.hours ?? "").uppercased() == "DAY" }
                if let night {
                    main.nightPowerKW = night.powerKW
                    if hasDay { main.hours = "UNL" }
                } else if (main.hours ?? "").uppercased() == "UNL" {
                    main.nightPowerKW = main.powerKW
                }
            }
            result.append(main)
        }
        return result
    }
}
