import Foundation
import Observation
import CoreLocation
import SwiftUI

enum SortOrder: String, Codable, CaseIterable, Identifiable {
    case distance = "Distance", frequency = "Dial position", signal = "Signal", name = "Call sign"
    var id: String { rawValue }
}

enum BandFilter: String, Codable, CaseIterable, Identifiable {
    case all = "All", fm = "FM", am = "AM", hd = "HD", streaming = "Streams"
    var id: String { rawValue }
}

struct AppSettings: Codable, Equatable {
    var units: Units = Locale.current.measurementSystem == .metric ? .kilometers : .miles
    var radiusKm: Double = 120
    var includeLowPower = true
    var includeTranslators = true
    var hideOutOfRange = false
    var onlyWithStreams = false
    var autoRefreshKm: Double = 25
    var autoRefresh = true
    var checkUpdates = true
    var sort: SortOrder = .distance
    var accent: String = "orange"
    var showOnlineNearby = true
    var autoPlayLast = false
    var dimInCar = false
    var showVideos = true
    var videoSound = false
    var albumArt = true
    var filterLevel: FilterLevel = .off
    var scanSeconds: Double = 8
    var showAhead = true
    var liveActivity = true

    init() {}
    init(accent: String) { self.accent = accent }

    enum CodingKeys: String, CodingKey {
        case units, radiusKm, includeLowPower, includeTranslators, hideOutOfRange, onlyWithStreams, autoRefreshKm, autoRefresh,
             checkUpdates, sort, accent, showOnlineNearby, autoPlayLast, dimInCar, showVideos, videoSound, albumArt, filterLevel, scanSeconds, showAhead, liveActivity
    }

    /// Tolerant decoding: settings added in newer versions fall back to their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        units = (try? c.decode(Units.self, forKey: .units)) ?? d.units
        radiusKm = (try? c.decode(Double.self, forKey: .radiusKm)) ?? d.radiusKm
        includeLowPower = (try? c.decode(Bool.self, forKey: .includeLowPower)) ?? d.includeLowPower
        includeTranslators = (try? c.decode(Bool.self, forKey: .includeTranslators)) ?? d.includeTranslators
        hideOutOfRange = (try? c.decode(Bool.self, forKey: .hideOutOfRange)) ?? d.hideOutOfRange
        onlyWithStreams = (try? c.decode(Bool.self, forKey: .onlyWithStreams)) ?? d.onlyWithStreams
        autoRefreshKm = (try? c.decode(Double.self, forKey: .autoRefreshKm)) ?? d.autoRefreshKm
        autoRefresh = (try? c.decode(Bool.self, forKey: .autoRefresh)) ?? d.autoRefresh
        checkUpdates = (try? c.decode(Bool.self, forKey: .checkUpdates)) ?? d.checkUpdates
        sort = (try? c.decode(SortOrder.self, forKey: .sort)) ?? d.sort
        accent = (try? c.decode(String.self, forKey: .accent)) ?? d.accent
        showOnlineNearby = (try? c.decode(Bool.self, forKey: .showOnlineNearby)) ?? d.showOnlineNearby
        autoPlayLast = (try? c.decode(Bool.self, forKey: .autoPlayLast)) ?? d.autoPlayLast
        dimInCar = (try? c.decode(Bool.self, forKey: .dimInCar)) ?? d.dimInCar
        showVideos = (try? c.decode(Bool.self, forKey: .showVideos)) ?? d.showVideos
        videoSound = (try? c.decode(Bool.self, forKey: .videoSound)) ?? d.videoSound
        albumArt = (try? c.decode(Bool.self, forKey: .albumArt)) ?? d.albumArt
        filterLevel = (try? c.decode(FilterLevel.self, forKey: .filterLevel)) ?? d.filterLevel
        scanSeconds = (try? c.decode(Double.self, forKey: .scanSeconds)) ?? d.scanSeconds
        showAhead = (try? c.decode(Bool.self, forKey: .showAhead)) ?? d.showAhead
        liveActivity = (try? c.decode(Bool.self, forKey: .liveActivity)) ?? d.liveActivity
    }

    var accentColor: Color {
        switch accent {
        case "teal": .teal
        case "pink": .pink
        case "purple": .purple
        case "blue": .blue
        case "green": .green
        case "red": .red
        case "indigo": .indigo
        default: .orange
        }
    }
}

struct SavedPlace: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

/// Favorites, recents, saved places and settings, persisted as JSON.
@MainActor
@Observable
final class Store {
    static let shared = Store()

    var favorites: [Station] = [] { didSet { save(); syncCloud(); PlaybackEvents.changed() } }
    var recents: [Station] = [] { didSet { save() } }
    var places: [SavedPlace] = [] { didSet { save(); syncCloud() } }
    var settings = AppSettings() { didSet { ContentFilter.level = settings.filterLevel; save() } }
    var lastPlayedID: String?

    private struct Snapshot: Codable {
        var favorites: [Station]
        var recents: [Station]
        var places: [SavedPlace]
        var settings: AppSettings
        var lastPlayedID: String?
    }

    private var loading = false
    private static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("store.json")
    }

    init() {
        loading = true
        if let d = try? Data(contentsOf: Self.url), let s = try? JSONDecoder().decode(Snapshot.self, from: d) {
            favorites = s.favorites; recents = s.recents; places = s.places; settings = s.settings; lastPlayedID = s.lastPlayedID
        }
        ContentFilter.level = settings.filterLevel
        loading = false
    }

    private func save() {
        guard !loading else { return }
        let snap = Snapshot(favorites: favorites, recents: recents, places: places, settings: settings, lastPlayedID: lastPlayedID)
        guard let data = try? JSONEncoder().encode(snap) else { return }
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.url, options: .atomic)
    }

    private func syncCloud() {
        guard !loading else { return }
        CloudSync.shared.push(favorites: favorites, places: places)
    }

    func isFavorite(_ st: Station) -> Bool { favorites.contains { $0.id == st.id } }

    func toggleFavorite(_ st: Station) {
        if let i = favorites.firstIndex(where: { $0.id == st.id }) { favorites.remove(at: i) }
        else { favorites.append(st) }
    }

    func noteRecent(_ st: Station) {
        recents.removeAll { $0.id == st.id }
        recents.insert(st, at: 0)
        if recents.count > 40 { recents.removeLast(recents.count - 40) }
        lastPlayedID = st.id
        save()
    }

    /// Keep saved copies fresh (new stream info) without losing user ordering.
    func refreshSaved(with stations: [Station]) {
        let byID = Dictionary(stations.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var changed = false
        var favs = favorites
        for i in favs.indices {
            if let n = byID[favs[i].id], n.stream != nil, n.stream != favs[i].stream || n.hdStreams != favs[i].hdStreams {
                favs[i].stream = n.stream; favs[i].hdStreams = n.hdStreams; changed = true
            }
        }
        if changed { favorites = favs }
    }

    // MARK: Backup

    func exportData() -> Data? {
        try? JSONEncoder().encode(Snapshot(favorites: favorites, recents: recents, places: places, settings: settings, lastPlayedID: lastPlayedID))
    }

    func importData(_ data: Data) -> Bool {
        guard let s = try? JSONDecoder().decode(Snapshot.self, from: data) else { return false }
        loading = true
        favorites = s.favorites; recents = s.recents; places = s.places; settings = s.settings
        loading = false
        save()
        return true
    }
}
