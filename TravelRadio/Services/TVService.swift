import CoreLocation
import Foundation
import Observation

/// An over-the-air TV station from the FCC's TV database.
struct TVStation: Identifiable, Hashable, Codable {
    enum Kind: String, Codable, CaseIterable {
        case fullPower = "Full power digital"
        case classA = "Class A digital"
        case lowPower = "Low power digital"
        case translator = "Digital translator"
        case analog = "Analog"

        var short: String {
            switch self {
            case .fullPower: "DTV"
            case .classA: "Class A"
            case .lowPower: "LPTV"
            case .translator: "Translator"
            case .analog: "ATV"
            }
        }
    }

    var id: String { "\(callSign)-\(rfChannel)" }
    var callSign: String
    var kind: Kind
    var service: String          // FCC code: DTV, LPD, DCA, DRT, LPT, CA, TX…
    var rfChannel: Int           // the channel actually transmitted on
    var virtualChannel: Int?     // the number people tune (PSIP)
    var city: String
    var state: String
    var licensee: String
    var erpKW: Double?
    var haatM: Double?
    var facilityID: String
    var latitude: Double
    var longitude: Double
    var distanceKm: Double = 0
    var bearing: Double = 0

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }

    /// What a TV's channel scan shows, e.g. "4" (or "RF 10" when the station has no virtual number).
    var tuneLabel: String { virtualChannel.map(String.init) ?? "RF \(rfChannel)" }

    /// Which part of an antenna's range is needed.
    var antennaBand: String {
        switch rfChannel {
        case 2...6: "VHF-Low"
        case 7...13: "VHF-High"
        default: "UHF"
        }
    }

    /// The real channel's frequency range in MHz.
    var frequencyMHz: String {
        let lo: Int
        switch rfChannel {
        case 2...4: lo = 54 + (rfChannel - 2) * 6
        case 5...6: lo = 76 + (rfChannel - 5) * 6
        case 7...13: lo = 174 + (rfChannel - 7) * 6
        default: lo = 470 + (rfChannel - 14) * 6
        }
        return "\(lo)–\(lo + 6) MHz"
    }

    /// Rough reach: the radio horizon for the tower height, scaled by power.
    var estimatedRangeKm: Double {
        let haat = max(haatM ?? 150, 30)
        let horizon = 4.12 * (haat.squareRoot() + 3)          // 9 m rooftop antenna
        let erp = max(erpKW ?? 15, 0.1)
        let ref: Double = rfChannel <= 6 ? 30 : rfChannel <= 13 ? 160 : 1000
        let factor = min(1.25, max(0.25, pow(erp / ref, 0.22)))
        return horizon * factor
    }

    /// 0–4 bars, from distance against estimated reach.
    var signalBars: Int {
        let r = distanceKm / max(estimatedRangeKm, 1)
        switch r {
        case ..<0.35: return 4
        case ..<0.6: return 3
        case ..<0.85: return 2
        case ..<1.1: return 1
        default: return 0
        }
    }

    var signalWords: String {
        ["Out of range", "Weak: outdoor antenna", "Fair: attic or outdoor antenna", "Good: indoor antenna", "Strong: any antenna"][signalBars]
    }
}

@Observable
@MainActor
final class TVModel {
    static let shared = TVModel()

    private(set) var stations: [TVStation] = []
    private(set) var loading = false
    private(set) var error: String?
    private(set) var fetchedFor: CLLocationCoordinate2D?

    func load(near c: CLLocationCoordinate2D, radiusKm: Double = 160, force: Bool = false) async {
        if !force, let f = fetchedFor, Geo.distanceKm(f, c) < 10, !stations.isEmpty { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            var list = try await TVService.fetch(near: c, radiusKm: radiusKm)
            for i in list.indices {
                list[i].distanceKm = Geo.distanceKm(c, list[i].coordinate)
                list[i].bearing = Geo.bearing(from: c, to: list[i].coordinate)
            }
            stations = list.sorted { ($0.virtualChannel ?? $0.rfChannel, $0.distanceKm) < ($1.virtualChannel ?? $1.rfChannel, $1.distanceKm) }
            fetchedFor = c
        } catch {
            self.error = "Couldn't reach the FCC: \(error.localizedDescription)"
        }
    }
}

enum TVService {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.httpAdditionalHeaders = ["User-Agent": "TravelRadio/1.0"]
        return URLSession(configuration: c)
    }()

    private static func dms(_ value: Double) -> (Int, Int, Double) {
        let v = abs(value), d = Int(v), mFull = (v - Double(d)) * 60, m = Int(mFull)
        return (d, m, (((mFull - Double(m)) * 60) * 10).rounded() / 10)
    }

    static func fetch(near c: CLLocationCoordinate2D, radiusKm: Double) async throws -> [TVStation] {
        let (la, lam, las) = dms(c.latitude), (lo, lom, los) = dms(c.longitude)
        let url = "https://transition.fcc.gov/fcc-bin/tvq?call=&chan=0.0&cha2=69&serv=&status=&facid=&asrn=&list=4"
            + "&dist=\(Int(radiusKm.rounded()))&dlat2=\(la)&mlat2=\(lam)&slat2=\(las)&NS=\(c.latitude >= 0 ? "N" : "S")"
            + "&dlon2=\(lo)&mlon2=\(lom)&slon2=\(los)&EW=\(c.longitude >= 0 ? "E" : "W")&size=9"
        guard let u = URL(string: url) else { return [] }
        var last: Error = URLError(.badServerResponse)
        for attempt in 0..<3 {
            do {
                let (data, resp) = try await session.data(from: u)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                return parse(String(decoding: data, as: UTF8.self))
            } catch {
                last = error
                try? await Task.sleep(nanoseconds: UInt64(600_000_000 * (attempt + 1)))
            }
        }
        throw last
    }

    private static func num(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: "kW", with: "").replacingOccurrences(of: "m", with: "").trimmingCharacters(in: .whitespaces))
    }

    private static func rank(_ status: String) -> Int {
        ["LIC": 0, "STA": 1, "MOD": 2][status] ?? 9
    }

    /// One row per station on the air (licensed or under special temporary authority).
    static func parse(_ text: String) -> [TVStation] {
        var best: [String: (Int, TVStation)] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            var f = raw.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            if f.first == "" { f.removeFirst() }
            guard f.count > 37, let rf = Int(f[3]) else { continue }
            let status = f[8].uppercased()
            guard ["LIC", "STA", "MOD"].contains(status) else { continue }
            let service = f[2].uppercased()
            let kind: TVStation.Kind
            switch service {
            case "DTV", "DD", "DS": kind = .fullPower
            case "DCA": kind = .classA
            case "LPD": kind = .lowPower
            case "DRT", "DTS", "DT": kind = .translator
            case "LPT", "CA", "TX", "TV", "LPA": kind = .analog
            default: continue
            }
            var call = f[0]
            if call.isEmpty || call == "-" || call == "NEW" { call = "Ch \(rf)" }
            guard let latD = Double(f[19]), let latM = Double(f[20]), let latS = Double(f[21]),
                  let lonD = Double(f[23]), let lonM = Double(f[24]), let lonS = Double(f[25]) else { continue }
            var lat = latD + latM / 60 + latS / 3600
            var lon = lonD + lonM / 60 + lonS / 3600
            if f[18] == "S" { lat = -lat }
            if f[22] == "W" { lon = -lon }
            let st = TVStation(callSign: call, kind: kind, service: service, rfChannel: rf,
                               virtualChannel: Int(f[37]).flatMap { $0 > 0 ? $0 : nil },
                               city: f[9].capitalized, state: f[10], licensee: f[26].capitalized,
                               erpKW: num(f[13]), haatM: num(f[15]), facilityID: f[17],
                               latitude: lat, longitude: lon)
            let key = "\(call)-\(rf)"
            let r = rank(status)
            if let have = best[key], have.0 <= r { continue }
            best[key] = (r, st)
        }
        return best.values.map(\.1)
    }
}
