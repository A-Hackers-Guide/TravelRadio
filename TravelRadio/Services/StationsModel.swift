import Foundation
import CoreLocation
import Observation
import MapKit

@MainActor
@Observable
final class StationsModel {
    static let shared = StationsModel()

    var stations: [Station] = []
    var onlineNearby: [Station] = []
    var loading = false
    var matchingStreams = false
    var error: String?
    var origin: CLLocationCoordinate2D?
    var placeName: String = "Locating…"
    var customPlace: SavedPlace?
    var lastFetch: Date?
    var leftRangeNotice: String?

    private var lastFetchLocation: CLLocation?
    private let fcc = FCCService()
    private var fetchTask: Task<Void, Never>?

    private static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("stations-cache.json")
    }

    private struct Cache: Codable {
        var stations: [Station]
        var online: [Station]
        var lat: Double
        var lon: Double
        var place: String
        var date: Date
    }

    init() {
        if let d = try? Data(contentsOf: Self.cacheURL), let c = try? JSONDecoder().decode(Cache.self, from: d) {
            // Older caches can hold permits for stations that were never built.
            stations = c.stations.filter { !(($0.status ?? "") == "CP" && ($0.callSign.hasPrefix("FM ") || $0.callSign.hasPrefix("AM "))) }
            onlineNearby = c.online
            origin = .init(latitude: c.lat, longitude: c.lon)
            placeName = c.place
            lastFetch = c.date
        }
    }

    var hdCount: Int { stations.filter { !$0.hdStreams.isEmpty }.count }
    var streamCount: Int { stations.filter { $0.stream != nil }.count }

    func filtered(band: BandFilter, query: String, settings: AppSettings) -> [Station] {
        var list = stations
        if ContentFilter.level.hidesExplicitStreams {
            for i in list.indices where !ContentFilter.streamAllowed(list[i].stream) { list[i].stream = nil }
        }
        switch band {
        case .all: break
        case .fm: list = list.filter { $0.band.isFMFamily }
        case .am: list = list.filter { $0.band == .am }
        case .hd: list = list.filter { !$0.hdStreams.isEmpty }
        case .streaming: list = list.filter { $0.stream != nil }
        }
        if settings.hideOutOfRange { list = list.filter { $0.signalBars > 0 } }
        if settings.onlyWithStreams { list = list.filter { $0.stream != nil } }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            list = list.filter { st in
                st.callSign.lowercased().contains(q) || st.frequencyNumber.contains(q)
                    || (st.stream?.name.lowercased().contains(q) ?? false) || st.city.lowercased().contains(q)
                    || st.licensee.lowercased().contains(q) || st.tags.contains { $0.lowercased().contains(q) }
                    || (st.genreGuess?.lowercased().contains(q) ?? false)
            }
        }
        switch settings.sort {
        case .distance: list.sort { $0.distanceKm < $1.distanceKm }
        case .frequency: list.sort { ($0.band.isAM ? 0 : 1, $0.frequency) < ($1.band.isAM ? 0 : 1, $1.frequency) }
        case .signal: list.sort { ($0.signalQuality, -$0.distanceKm) > ($1.signalQuality, -$1.distanceKm) }
        case .name: list.sort { $0.callSign < $1.callSign }
        }
        return list
    }

    // MARK: Loading

    func handleMove(_ loc: CLLocation, settings: AppSettings) {
        guard customPlace == nil else { return }
        let fetchedFrom = lastFetchLocation ?? origin.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        let movedKm = fetchedFrom.map { loc.distance(from: $0) / 1000 } ?? .infinity
        let stale = lastFetch.map { Date().timeIntervalSince($0) > 1800 } ?? true
        let farFromData = movedKm > settings.radiusKm / 3
        if stations.isEmpty || farFromData || (settings.autoRefresh && (movedKm >= settings.autoRefreshKm || (lastFetchLocation == nil && stale))) {
            refresh(at: loc.coordinate, settings: settings)
        } else {
            updateDistances(from: loc.coordinate)
            if lastFetchLocation == nil {
                lastFetchLocation = fetchedFrom
                Task { await self.reverseGeocode(loc.coordinate) }
            }
        }
    }

    struct AheadStation: Identifiable {
        var station: Station
        var minutes: Double
        var kmUntil: Double
        var id: String { station.id }
    }

    /// Over-the-air stations you'll drive into range of soon, given direction of travel and speed.
    func ahead(course: Double, speedMps: Double, limit: Int = 8) -> [AheadStation] {
        guard speedMps > 3, customPlace == nil else { return [] }
        let kmh = speedMps * 3.6
        var out: [AheadStation] = []
        for st in stations where st.band != .online && st.signalBars <= 1 {
            var diff = abs(st.bearing - course).truncatingRemainder(dividingBy: 360)
            if diff > 180 { diff = 360 - diff }
            guard diff < 40 else { continue }
            let rad = diff * .pi / 180
            let along = st.distanceKm * cos(rad)
            let cross = st.distanceKm * sin(rad)
            let reach = st.estimatedRangeKm * 0.8
            guard cross < reach else { continue }
            let kmUntil = along - sqrt(max(0, reach * reach - cross * cross))
            guard kmUntil > 0.5 else { continue }
            let minutes = kmUntil / kmh * 60
            guard minutes <= 120 else { continue }
            out.append(AheadStation(station: st, minutes: minutes, kmUntil: kmUntil))
        }
        return Array(out.sorted { $0.minutes < $1.minutes }.prefix(limit))
    }

    /// Re-measure distance/bearing as we drive, without hitting the network.
    func updateDistances(from coord: CLLocationCoordinate2D) {
        guard customPlace == nil, !stations.isEmpty else { return }
        let playing = RadioPlayer.shared.station
        let wasInRange = playing.flatMap { p in stations.first { $0.id == p.id } }?.signalBars ?? 0
        for i in stations.indices {
            stations[i].distanceKm = Geo.distanceKm(coord, stations[i].coordinate)
            stations[i].bearing = Geo.bearing(from: coord, to: stations[i].coordinate)
        }
        origin = coord
        if let p = playing, let now = stations.first(where: { $0.id == p.id }), wasInRange > 0, now.signalBars == 0 {
            leftRangeNotice = "You've left \(now.callSign)'s broadcast area. TravelRadio keeps streaming it online."
        }
    }

    func refresh(at coord: CLLocationCoordinate2D? = nil, settings: AppSettings) {
        let target = coord ?? customPlace?.coordinate ?? LocationManager.shared.location?.coordinate ?? origin
        guard let target else { return }
        fetchTask?.cancel()
        fetchTask = Task { await load(at: target, settings: settings) }
    }

    func explore(_ place: SavedPlace?, settings: AppSettings) {
        customPlace = place
        if let place {
            placeName = place.name
            refresh(at: place.coordinate, settings: settings)
        } else {
            refresh(settings: settings)
        }
    }

    private func load(at coord: CLLocationCoordinate2D, settings: AppSettings) async {
        loading = true
        error = nil
        defer { loading = false }
        if customPlace == nil {
            lastFetchLocation = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
            Task { await reverseGeocode(coord) }
        }
        do {
            var list = try await fcc.fetchAll(near: coord, radiusKm: settings.radiusKm,
                                               includeLowPower: settings.includeLowPower, includeTranslators: settings.includeTranslators)
            guard !Task.isCancelled else { return }
            // Keep stream info we already learned so the list doesn't flicker.
            let old = Dictionary(stations.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for i in list.indices {
                if let o = old[list[i].id] {
                    list[i].stream = o.stream; list[i].hdStreams = o.hdStreams; list[i].streamChecked = o.streamChecked
                }
            }
            stations = list
            origin = coord
            lastFetch = Date()
            matchingStreams = true
            let result = await StreamService.shared.match(stations: list)
            guard !Task.isCancelled else { return }
            for i in stations.indices {
                stations[i].stream = result.main[stations[i].id]
                // Keep what we knew until the HD pass below runs again, so playing stations don't lose them.
                stations[i].hdStreams = result.hd[stations[i].id] ?? stations[i].hdStreams
                stations[i].streamChecked = true
            }
            // TuneIn's local list fills gaps (matched by band + frequency, nearest tower wins).
            let tunein = await ExtraSources.tuneInLocal(lat: coord.latitude, lon: coord.longitude)
            for item in tunein {
                let candidates = stations.indices.filter {
                    stations[$0].stream == nil && stations[$0].band.isAM == (item.band == .am)
                        && abs(stations[$0].frequency - item.frequency) < (item.band == .am ? 1 : 0.05)
                }
                guard let i = candidates.min(by: { stations[$0].distanceKm < stations[$1].distanceKm }) else { continue }
                stations[i].stream = StreamInfo(url: "tunein:\(item.guideID)", name: item.name, homepage: nil, favicon: item.image,
                                                tags: [item.genre, item.subtext].compactMap { $0 }, codec: item.format?.uppercased(),
                                                bitrate: item.bitrate, language: nil, uuid: nil, hls: false, votes: nil)
            }
            // HD2/HD3… channels that Radio Browser doesn't list.
            let city = placeName.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
            let extraHD = await ExtraSources.hdChannels(city: city == "Locating…" ? "" : city, tunein: tunein)
            for (call, subs) in extraHD {
                let idx = stations.indices.filter { stations[$0].baseCall == call && stations[$0].band.isFMFamily && stations[$0].band != .translator }
                guard let i = idx.min(by: { stations[$0].distanceKm < stations[$1].distanceKm }) else { continue }
                for sub in subs {
                    let n = StreamService.hdNumber(sub.name)
                    if !stations[i].hdStreams.contains(where: { StreamService.hdNumber($0.name) == n }) { stations[i].hdStreams.append(sub) }
                }
                stations[i].hdStreams.sort { (StreamService.hdNumber($0.name) ?? 9) < (StreamService.hdNumber($1.name) ?? 9) }
            }
            if let id = RadioPlayer.shared.station?.id, let st = stations.first(where: { $0.id == id }) { RadioPlayer.shared.refreshStationInfo(st) }
            var online = result.unmatchedOnline
            if list.isEmpty || settings.showOnlineNearby {
                // Outside North America the FCC has nothing, so lean on geotagged streams.
                let geo = await StreamService.shared.nearbyOnline(lat: coord.latitude, lon: coord.longitude, radiusKm: settings.radiusKm)
                let known = Set(online.map(\.stationuuid))
                online += geo.filter { !known.contains($0.stationuuid) }
            }
            onlineNearby = online.sorted { ($0.votes ?? 0) > ($1.votes ?? 0) }.prefix(150).map { rb in
                var s = Station.online(from: rb.stream, lat: rb.geo_lat ?? 0, lon: rb.geo_long ?? 0,
                                       country: rb.countrycode ?? "", state: rb.state ?? "")
                if let la = rb.geo_lat, let lo = rb.geo_long, la != 0 || lo != 0 {
                    s.distanceKm = Geo.distanceKm(coord, .init(latitude: la, longitude: lo))
                    s.bearing = Geo.bearing(from: coord, to: .init(latitude: la, longitude: lo))
                }
                return s
            }
            matchingStreams = false
            Store.shared.refreshSaved(with: stations)
            saveCache()
            await deepMatchMissing()
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
            matchingStreams = false
        }
    }

    /// Second pass: search by call sign for the closest stations still missing a stream.
    private func deepMatchMissing() async {
        let missing = stations.filter { $0.stream == nil && $0.band != .translator && $0.signalBars > 0 }.prefix(80)
        await withTaskGroup(of: (String, StreamInfo?, [StreamInfo]).self) { group in
            var it = missing.makeIterator()
            var running = 0
            func addNext() -> Bool {
                guard let st = it.next() else { return false }
                group.addTask { let r = await StreamService.shared.deepMatch(st); return (st.id, r.0, r.1) }
                return true
            }
            while running < 6, addNext() { running += 1 }
            for await (id, main, hd) in group {
                if Task.isCancelled { break }
                if let i = stations.firstIndex(where: { $0.id == id }) {
                    if let main { stations[i].stream = main }
                    if !hd.isEmpty && stations[i].hdStreams.isEmpty { stations[i].hdStreams = hd }
                }
                _ = addNext()
            }
        }
        saveCache()
    }

    func resolveStream(for st: Station) async -> Station {
        var s = st
        let r = await StreamService.shared.deepMatch(st)
        if s.stream == nil { s.stream = r.0 }
        if s.hdStreams.isEmpty { s.hdStreams = r.1 }
        s.streamChecked = true
        if let i = stations.firstIndex(where: { $0.id == st.id }) { stations[i] = s }
        return s
    }

    private func reverseGeocode(_ coord: CLLocationCoordinate2D) async {
        guard customPlace == nil else { return }
        let loc = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        guard let pm = try? await CLGeocoder().reverseGeocodeLocation(loc).first else { return }
        let city = pm.locality ?? pm.subAdministrativeArea ?? pm.name ?? ""
        let region = pm.administrativeArea ?? pm.country ?? ""
        placeName = [city, region].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func saveCache() {
        guard let o = origin else { return }
        let c = Cache(stations: stations, online: onlineNearby, lat: o.latitude, lon: o.longitude, place: placeName, date: lastFetch ?? Date())
        if let d = try? JSONEncoder().encode(c) { try? d.write(to: Self.cacheURL, options: .atomic) }
    }
}
