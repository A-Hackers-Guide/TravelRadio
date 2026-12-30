import Foundation
import CoreLocation
import MapKit
import Observation

/// Road Trip planner: picks a chain of over-the-air stations that cover a drive with as few
/// switches as possible, then (in Drive mode) hands off from one to the next as you go.
@MainActor
@Observable
final class RoutePlanner {
    static let shared = RoutePlanner()

    struct Point: Codable, Hashable {
        var lat: Double
        var lon: Double
        var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    }

    struct Leg: Codable, Identifiable, Hashable {
        var id = UUID()
        var station: Station
        var fromKm: Double
        var toKm: Double
        var fromMinutes: Double
        var toMinutes: Double
        var nearPlace: String?
        /// Average estimated reception along this leg, 0...1.
        var quality: Double
    }

    struct Trip: Codable, Hashable {
        var destination: String
        var totalKm: Double
        var totalMinutes: Double
        var path: [Point]
        /// Sampled points along the path with their distance from the start.
        var samples: [Point]
        var sampleKm: [Double]
        var legs: [Leg]
        var created = Date()
        var genre: String?
    }

    var trip: Trip? { didSet { save() } }
    var planning = false
    var progress: Double = 0
    var error: String?
    var driving = false
    var autoHandoff = true
    var preferFavorites = true
    var genre: String = ""
    /// Index of the leg the car is in now (Drive mode).
    private(set) var currentLeg: Int?
    private(set) var upcoming: (leg: Leg, minutes: Double)?
    private var driveTask: Task<Void, Never>?

    static let genres = ["", "News / Talk", "Country", "Rock", "Pop / Top 40", "Christian", "Classical", "Jazz",
                         "Hip-Hop / R&B", "Oldies", "Sports", "Spanish", "Public Radio", "College", "Adult Contemporary"]

    private static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("trip.json")
    }

    init() {
        if let d = try? Data(contentsOf: Self.url), let t = try? JSONDecoder().decode(Trip.self, from: d) { trip = t }
    }

    private func save() {
        guard let trip else { try? FileManager.default.removeItem(at: Self.url); return }
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(trip).write(to: Self.url, options: .atomic)
    }

    // MARK: Planning

    func plan(to destination: MKMapItem, from origin: CLLocationCoordinate2D?) async {
        planning = true; error = nil; progress = 0
        defer { planning = false }
        let req = MKDirections.Request()
        if let origin { req.source = MKMapItem(location: CLLocation(latitude: origin.latitude, longitude: origin.longitude), address: nil) }
        else { req.source = MKMapItem.forCurrentLocation() }
        req.destination = destination
        req.transportType = .automobile
        let route: MKRoute
        do {
            guard let r = try await MKDirections(request: req).calculate().routes.first else { error = "No driving route was found."; return }
            route = r
        } catch {
            self.error = "Couldn't get directions: \(error.localizedDescription)"
            return
        }
        let path = Self.points(of: route.polyline)
        let totalKm = route.distance / 1000
        let totalMinutes = route.expectedTravelTime / 60
        // Sample every ~25 km (at most 40 samples) and look for stations around each.
        let step = max(25, totalKm / 40)
        let (samples, sampleKm) = Self.resample(path, everyKm: step)
        var candidates: [[Station]] = Array(repeating: [], count: samples.count)
        var byID: [String: Station] = [:]
        let fcc = FCCService()
        var done = 0
        await withTaskGroup(of: (Int, [Station]).self) { group in
            var next = 0
            func add() {
                guard next < samples.count else { return }
                let i = next; next += 1
                let c = samples[i].coordinate
                group.addTask { (i, (try? await fcc.fetchAll(near: c, radiusKm: 90, includeLowPower: false, includeTranslators: true)) ?? []) }
            }
            for _ in 0..<4 { add() }
            for await (i, list) in group {
                candidates[i] = list.filter { $0.status?.uppercased() != "CP" }
                for st in list where byID[st.id] == nil { byID[st.id] = st }
                done += 1
                progress = Double(done) / Double(max(1, samples.count)) * 0.8
                add()
            }
        }
        // Which stations stream? Favorites already know; match the rest in one pass.
        let pool = Array(byID.values)
        let matched = await StreamService.shared.match(stations: pool)
        progress = 0.95
        func withStream(_ st: Station) -> Station {
            var s = st
            if let fav = Store.shared.favorites.first(where: { $0.id == st.id }) { s.stream = fav.stream; s.hdStreams = fav.hdStreams }
            if s.stream == nil { s.stream = matched.main[st.id] }
            if let hd = matched.hd[st.id] { s.hdStreams = hd }
            s.streamChecked = true
            return s
        }
        let favIDs = Set(Store.shared.favorites.map(\.id))
        let wanted = genre.lowercased()
        func quality(_ st: Station, at i: Int) -> Double {
            var s = st
            s.distanceKm = Geo.distanceKm(samples[i].coordinate, st.coordinate)
            return s.signalQuality
        }
        func bonus(_ st: Station) -> Double {
            var b = 0.0
            if !wanted.isEmpty, let g = st.genreGuess?.lowercased(), g == wanted { b += 3 }
            else if !wanted.isEmpty, st.tags.contains(where: { $0.lowercased().contains(wanted.components(separatedBy: " ").first ?? wanted) }) { b += 2 }
            if preferFavorites && favIDs.contains(st.id) { b += 4 }
            if matched.main[st.id] != nil || favIDs.contains(st.id) { b += 1 }
            return b
        }
        // Greedy: stay on a station while it's listenable; when it fades, pick the candidate
        // that will carry us furthest (weighted by genre/favorite preference).
        var legs: [Leg] = []
        var i = 0
        while i < samples.count {
            let options = candidates[i].filter { quality($0, at: i) >= 0.35 }
            guard !options.isEmpty else { i += 1; continue }
            var best: (Station, Int, Double)?
            for st in options {
                var j = i
                var q = 0.0
                while j < samples.count, quality(st, at: j) >= 0.35 { q += quality(st, at: j); j += 1 }
                let reach = j - i
                let score = Double(reach) + bonus(st) + q / Double(max(1, reach))
                if best == nil || score > best!.2 { best = (st, reach, score) }
            }
            guard let (st, reach, _) = best else { i += 1; continue }
            let endIndex = min(samples.count - 1, i + reach - 1)
            let avgQ = (i...endIndex).map { quality(st, at: $0) }.reduce(0, +) / Double(endIndex - i + 1)
            let fromKm = sampleKm[i], toKm = i + reach >= samples.count ? totalKm : sampleKm[min(samples.count - 1, i + reach)]
            legs.append(Leg(station: withStream(st), fromKm: fromKm, toKm: toKm,
                            fromMinutes: totalMinutes * fromKm / max(totalKm, 0.1),
                            toMinutes: totalMinutes * toKm / max(totalKm, 0.1),
                            nearPlace: st.location, quality: avgQ))
            i += max(1, reach)
        }
        // Merge neighbours that ended up on the same station.
        var merged: [Leg] = []
        for l in legs {
            if var last = merged.last, last.station.id == l.station.id {
                last.toKm = l.toKm; last.toMinutes = l.toMinutes
                merged[merged.count - 1] = last
            } else { merged.append(l) }
        }
        progress = 1
        trip = Trip(destination: destination.name ?? "Destination", totalKm: totalKm, totalMinutes: totalMinutes,
                    path: path.count > 600 ? stride(from: 0, to: path.count, by: path.count / 600 + 1).map { path[$0] } : path,
                    samples: samples, sampleKm: sampleKm, legs: merged, genre: genre.isEmpty ? nil : genre)
        if merged.isEmpty { error = "No over-the-air stations were found along this route." }
    }

    func clear() { stopDriving(); trip = nil }

    // MARK: Drive mode

    func startDriving() {
        guard trip != nil else { return }
        driving = true
        LocationManager.shared.start()
        driveTask?.cancel()
        driveTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.driveTick()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
    }

    func stopDriving() {
        driving = false
        driveTask?.cancel(); driveTask = nil
        currentLeg = nil; upcoming = nil
    }

    /// Where along the trip we are (km from start), from the nearest sampled point.
    func progressKm(at c: CLLocationCoordinate2D) -> Double? {
        guard let t = trip, !t.samples.isEmpty else { return nil }
        var best = (0, Double.infinity)
        for (i, p) in t.samples.enumerated() {
            let d = Geo.distanceKm(c, p.coordinate)
            if d < best.1 { best = (i, d) }
        }
        guard best.1 < 40 else { return nil } // off the route
        return t.sampleKm[best.0]
    }

    private func driveTick() {
        guard let t = trip, let loc = LocationManager.shared.location, let km = progressKm(at: loc.coordinate) else { return }
        guard let idx = t.legs.firstIndex(where: { km >= $0.fromKm - 1 && km < $0.toKm }) ?? t.legs.lastIndex(where: { km >= $0.fromKm }) else { return }
        let leg = t.legs[idx]
        if idx + 1 < t.legs.count {
            let next = t.legs[idx + 1]
            let speed = max(LocationManager.shared.speedMps * 3.6, 50)
            upcoming = (next, max(0, (next.fromKm - km) / speed * 60))
        } else { upcoming = nil }
        let changedLeg = currentLeg != idx
        currentLeg = idx
        guard autoHandoff, changedLeg, leg.station.stream != nil else { return }
        let player = RadioPlayer.shared
        // Only hand off when you're listening to the trip's stations (or nothing at all).
        let onTrip = player.station == nil || t.legs.contains { $0.station.id == player.station?.id }
        if onTrip, player.station?.id != leg.station.id {
            player.play(leg.station)
        }
    }

    // MARK: Geometry

    static func points(of line: MKPolyline) -> [Point] {
        var coords = [CLLocationCoordinate2D](repeating: .init(), count: line.pointCount)
        line.getCoordinates(&coords, range: NSRange(location: 0, length: line.pointCount))
        return coords.map { Point(lat: $0.latitude, lon: $0.longitude) }
    }

    static func resample(_ path: [Point], everyKm step: Double) -> ([Point], [Double]) {
        guard let first = path.first else { return ([], []) }
        var out = [first], kms = [0.0]
        var travelled = 0.0, sinceLast = 0.0
        for k in 1..<max(1, path.count) {
            let d = Geo.distanceKm(path[k - 1].coordinate, path[k].coordinate)
            travelled += d; sinceLast += d
            if sinceLast >= step { out.append(path[k]); kms.append(travelled); sinceLast = 0 }
        }
        if let last = path.last, sinceLast > step * 0.3 { out.append(last); kms.append(travelled) }
        return (out, kms)
    }
}
