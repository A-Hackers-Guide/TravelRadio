import Foundation
import CoreLocation
import SwiftUI

enum Band: String, Codable, CaseIterable, Identifiable {
    case fm = "FM"
    case am = "AM"
    case lpfm = "LPFM"
    case translator = "Translator"
    case online = "Online"

    var id: String { rawValue }
    var isAM: Bool { self == .am }
    var isFMFamily: Bool { self == .fm || self == .lpfm || self == .translator }

    var shortLabel: String {
        switch self {
        case .fm: "FM"
        case .am: "AM"
        case .lpfm: "LP"
        case .translator: "FX"
        case .online: "NET"
        }
    }

    var longName: String {
        switch self {
        case .fm: "Full-power FM"
        case .am: "AM (medium wave)"
        case .lpfm: "Low-power FM"
        case .translator: "FM translator"
        case .online: "Internet radio"
        }
    }

    var color: Color {
        switch self {
        case .fm: .orange
        case .am: .teal
        case .lpfm: .pink
        case .translator: .purple
        case .online: .indigo
        }
    }
}

struct StreamInfo: Codable, Hashable {
    var url: String
    var name: String
    var homepage: String?
    var favicon: String?
    var tags: [String]
    var codec: String?
    var bitrate: Int?
    var language: String?
    var uuid: String?
    var hls: Bool
    var votes: Int?
}

struct Station: Identifiable, Codable, Hashable {
    var id: String
    var callSign: String
    var band: Band
    /// MHz for FM, kHz for AM, 0 for online-only.
    var frequency: Double
    var channel: String?
    var city: String
    var state: String
    var country: String
    var licensee: String
    var facilityID: String?
    var stationClass: String?
    var status: String?
    var hours: String?
    var directional: Bool
    var powerKW: Double?
    var powerVerticalKW: Double?
    var nightPowerKW: Double?
    var haatMeters: Double?
    var latitude: Double
    var longitude: Double
    var applicationID: String?
    var distanceKm: Double = 0
    var bearing: Double = 0
    var stream: StreamInfo?
    var hdStreams: [StreamInfo] = []
    var streamChecked: Bool = false

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }

    var baseCall: String {
        var c = callSign.uppercased()
        for suffix in ["-FM", "-AM", "-LP", "-LD", "-TV", "-HD1", "-HD2"] where c.hasSuffix(suffix) {
            c.removeLast(suffix.count)
        }
        return c
    }

    var frequencyNumber: String {
        switch band {
        case .am: String(format: "%.0f", frequency)
        case .online: "—"
        default: String(format: "%.1f", frequency)
        }
    }

    var frequencyUnit: String {
        switch band {
        case .am: "kHz"
        case .online: ""
        default: "MHz"
        }
    }

    var dialLabel: String {
        switch band {
        case .am: "\(frequencyNumber) AM"
        case .online: "Online"
        default: "\(frequencyNumber) FM"
        }
    }

    var location: String {
        let c = city.capitalized
        if state.isEmpty { return c }
        return "\(c), \(state)"
    }

    var displayName: String {
        if let n = stream?.name, !n.isEmpty, band == .online { return ContentFilter.clean(n) }
        return callSign
    }

    /// The friendliest name we know: stream name (cleaned) or the call sign.
    var friendlyName: String? {
        guard let n = stream?.name.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty else { return nil }
        if n.uppercased() == callSign.uppercased() || n.uppercased() == baseCall { return nil }
        return ContentFilter.clean(n)
    }

    var tags: [String] { stream?.tags ?? [] }

    var compassDirection: String {
        let dirs = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        let i = Int((bearing + 11.25).truncatingRemainder(dividingBy: 360) / 22.5)
        return dirs[max(0, min(15, i))]
    }

    var powerText: String {
        guard let p = powerKW else { return "—" }
        if p < 1 { return String(format: "%.0f W", p * 1000) }
        return String(format: p < 10 ? "%.1f kW" : "%.0f kW", p)
    }

    var fccProfileURL: URL? {
        let svc: String
        switch band {
        case .am: svc = "am-profile"
        case .fm, .lpfm, .translator: svc = "fm-profile"
        case .online: return nil
        }
        return URL(string: "https://publicfiles.fcc.gov/\(svc)/\(callSign.lowercased())")
    }

    var fccQueryURL: URL? {
        guard let f = facilityID else { return nil }
        let path = band == .am ? "amq" : "fmq"
        return URL(string: "https://transition.fcc.gov/fcc-bin/\(path)?facid=\(f)")
    }

    /// Rough estimate of how far the over-the-air signal carries (km), from class / power / height.
    var estimatedRangeKm: Double {
        switch band {
        case .online: return 0
        case .am:
            let kw = max(0.1, powerKW ?? 1)
            // Daytime groundwave, very rough. 50 kW clear channels reach ~200 km+.
            return min(260, 45 * sqrt(kw))
        case .lpfm: return 8
        case .translator:
            let kw = max(0.01, powerKW ?? 0.1)
            return min(25, 10 + 15 * sqrt(kw))
        case .fm:
            let byClass: [String: Double] = ["A": 28, "B1": 45, "B": 65, "C3": 39, "C2": 52, "C1": 72, "C0": 83, "C": 92, "D": 6, "L1": 6]
            if let c = stationClass?.uppercased(), let r = byClass[c] { return r }
            let kw = max(0.1, powerKW ?? 3)
            let h = max(30, haatMeters ?? 100)
            return min(110, 4.12 * (sqrt(h) + sqrt(2)) * pow(kw / 3, 0.15) + 10)
        }
    }

    /// 0...1 estimated reception quality for a car radio at the current distance.
    var signalQuality: Double {
        guard band != .online else { return 1 }
        let r = estimatedRangeKm
        guard r > 0 else { return 0 }
        let x = distanceKm / r
        if x <= 0.5 { return 1 }
        if x >= 1.6 { return 0 }
        return max(0, min(1, 1 - (x - 0.5) / 1.1))
    }

    var signalBars: Int {
        let q = signalQuality
        if band == .online { return 4 }
        if q > 0.85 { return 4 }
        if q > 0.6 { return 3 }
        if q > 0.35 { return 2 }
        if q > 0.08 { return 1 }
        return 0
    }

    var signalLabel: String {
        switch signalBars {
        case 4: "Strong"
        case 3: "Good"
        case 2: "Fair"
        case 1: "Weak"
        default: "Out of range"
        }
    }

    var statusText: String {
        switch status?.uppercased() {
        case "LIC": "Licensed"
        case "CP": "Construction permit"
        case "MOD": "Modification pending"
        case "APP": "Application"
        case "STA": "Special temporary authority"
        case let s?: s
        case nil: "—"
        }
    }

    var hoursText: String? {
        switch hours?.uppercased() {
        case "UNL": "Unlimited (day & night)"
        case "DAY": "Daytime only"
        case "NGT": "Nighttime"
        case "CH": "Critical hours"
        case let h?: h
        case nil: nil
        }
    }

    var genreGuess: String? {
        let t = tags.map { $0.lowercased() }
        let map: [(String, [String])] = [
            ("News / Talk", ["news", "talk", "npr", "public radio"]),
            ("Sports", ["sports", "espn"]),
            ("Country", ["country"]),
            ("Classical", ["classical"]),
            ("Jazz", ["jazz"]),
            ("Rock", ["rock", "classic rock", "alternative"]),
            ("Hip-Hop / R&B", ["hip hop", "hip-hop", "rnb", "r&b", "urban"]),
            ("Pop / Top 40", ["pop", "top 40", "chr", "hits"]),
            ("Christian", ["christian", "gospel", "religious", "worship"]),
            ("Spanish", ["spanish", "latino", "latin", "regional mexican", "tejano"]),
            ("Oldies", ["oldies", "80s", "70s", "60s", "classic hits"]),
            ("College", ["college", "university", "student"]),
            ("Adult Contemporary", ["adult contemporary", "ac", "soft rock"]),
        ]
        for (name, keys) in map where t.contains(where: { tag in keys.contains(where: { tag.contains($0) }) }) {
            return name
        }
        let lic = licensee.lowercased()
        if lic.contains("university") || lic.contains("college") { return "College" }
        if lic.contains("public radio") || lic.contains("public broadcasting") { return "Public Radio" }
        if lic.contains("church") || lic.contains("ministries") || lic.contains("educational media foundation") || lic.contains("calvary") { return "Christian" }
        return nil
    }
}

extension Station {
    static func online(from s: StreamInfo, lat: Double = 0, lon: Double = 0, country: String = "", state: String = "") -> Station {
        Station(id: "NET-\(s.uuid ?? s.url)", callSign: s.name, band: .online, frequency: 0, channel: nil,
                city: "", state: state, country: country, licensee: "", facilityID: nil, stationClass: nil,
                status: nil, hours: nil, directional: false, powerKW: nil, powerVerticalKW: nil, nightPowerKW: nil,
                haatMeters: nil, latitude: lat, longitude: lon, applicationID: nil, stream: s, streamChecked: true)
    }
}

enum Geo {
    /// A position rounded to about 1 km, for anything sent over the network.
    static func coarse(_ degrees: Double) -> Double { (degrees * 100).rounded() / 100 }

    static func distanceKm(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) / 1000
    }

    static func bearing(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let deg = atan2(y, x) * 180 / .pi
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }
}

enum Units: String, Codable, CaseIterable, Identifiable {
    case miles, kilometers
    var id: String { rawValue }
    func format(km: Double) -> String {
        switch self {
        case .miles:
            let mi = km * 0.621371
            return mi < 10 ? String(format: "%.1f mi", mi) : String(format: "%.0f mi", mi)
        case .kilometers:
            return km < 10 ? String(format: "%.1f km", km) : String(format: "%.0f km", km)
        }
    }
}

enum USStates {
    static let names: [String: String] = [
        "AL": "Alabama", "AK": "Alaska", "AZ": "Arizona", "AR": "Arkansas", "CA": "California", "CO": "Colorado",
        "CT": "Connecticut", "DE": "Delaware", "DC": "District of Columbia", "FL": "Florida", "GA": "Georgia",
        "HI": "Hawaii", "ID": "Idaho", "IL": "Illinois", "IN": "Indiana", "IA": "Iowa", "KS": "Kansas",
        "KY": "Kentucky", "LA": "Louisiana", "ME": "Maine", "MD": "Maryland", "MA": "Massachusetts",
        "MI": "Michigan", "MN": "Minnesota", "MS": "Mississippi", "MO": "Missouri", "MT": "Montana",
        "NE": "Nebraska", "NV": "Nevada", "NH": "New Hampshire", "NJ": "New Jersey", "NM": "New Mexico",
        "NY": "New York", "NC": "North Carolina", "ND": "North Dakota", "OH": "Ohio", "OK": "Oklahoma",
        "OR": "Oregon", "PA": "Pennsylvania", "RI": "Rhode Island", "SC": "South Carolina", "SD": "South Dakota",
        "TN": "Tennessee", "TX": "Texas", "UT": "Utah", "VT": "Vermont", "VA": "Virginia", "WA": "Washington",
        "WV": "West Virginia", "WI": "Wisconsin", "WY": "Wyoming", "PR": "Puerto Rico", "VI": "Virgin Islands",
        "GU": "Guam", "AS": "American Samoa", "MP": "Northern Mariana Islands",
        // Canada
        "AB": "Alberta", "BC": "British Columbia", "MB": "Manitoba", "NB": "New Brunswick",
        "NL": "Newfoundland and Labrador", "NS": "Nova Scotia", "NT": "Northwest Territories", "NU": "Nunavut",
        "ON": "Ontario", "PE": "Prince Edward Island", "QC": "Quebec", "SK": "Saskatchewan", "YT": "Yukon",
    ]
}
