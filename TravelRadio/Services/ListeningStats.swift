import Foundation
import Observation

/// Tracks listening time for the yearly "Wrapped" recap.
@MainActor
@Observable
final class ListeningStats {
    static let shared = ListeningStats()

    struct Entry: Codable, Hashable {
        var stationID: String
        var name: String
        var callSign: String
        var dial: String
        var band: String
        var genre: String?
        var city: String
        var seconds: Double
        var favicon: String?
    }

    struct Day: Codable, Hashable {
        var date: String          // yyyy-MM-dd
        var seconds: Double
        var hours: [Double] = Array(repeating: 0, count: 24)
        var places: [String] = []
    }

    private(set) var entries: [String: Entry] = [:]      // "year|stationKey"
    private(set) var days: [String: Day] = [:]
    private(set) var songCounts: [String: Int] = [:]      // "year|title"
    private var lastSong: String?
    private var dirty = 0

    private static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("listening.json")
    }

    private struct Snapshot: Codable {
        var entries: [String: Entry]
        var days: [String: Day]
        var songCounts: [String: Int]
    }

    init() {
        if let d = try? Data(contentsOf: Self.url), let s = try? JSONDecoder().decode(Snapshot.self, from: d) {
            entries = s.entries; days = s.days; songCounts = s.songCounts
        }
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f
    }()

    func add(seconds: Double, station: Station, stream: StreamInfo?, song: String?) {
        let now = Date()
        let year = Calendar.current.component(.year, from: now)
        let streamKey = stream?.url == station.stream?.url ? station.id : "\(station.id)|\(stream?.name ?? "")"
        let key = "\(year)|\(streamKey)"
        var e = entries[key] ?? Entry(stationID: station.id, name: stream?.name ?? station.displayName, callSign: station.callSign,
                                      dial: station.dialLabel, band: station.band.rawValue, genre: station.genreGuess,
                                      city: station.location, seconds: 0, favicon: stream?.favicon ?? station.stream?.favicon)
        e.seconds += seconds
        entries[key] = e

        let dk = Self.dayFormatter.string(from: now)
        var d = days[dk] ?? Day(date: dk, seconds: 0)
        d.seconds += seconds
        d.hours[Calendar.current.component(.hour, from: now)] += seconds
        let place = StationsModel.shared.placeName
        if !place.isEmpty, place != "Locating…", !d.places.contains(place) { d.places.append(place) }
        days[dk] = d

        if let song, song != lastSong {
            lastSong = song
            songCounts["\(year)|\(song)", default: 0] += 1
        }
        dirty += 1
        if dirty >= 3 { save() }
    }

    func save() {
        dirty = 0
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(Snapshot(entries: entries, days: days, songCounts: songCounts)) {
            try? d.write(to: Self.url, options: .atomic)
        }
    }

    func reset() { entries = [:]; days = [:]; songCounts = [:]; save() }

    // MARK: Wrapped queries

    func topStations(year: Int) -> [Entry] {
        entries.filter { $0.key.hasPrefix("\(year)|") }.map(\.value).sorted { $0.seconds > $1.seconds }
    }

    func totalSeconds(year: Int) -> Double { topStations(year: year).reduce(0) { $0 + $1.seconds } }

    func yearDays(_ year: Int) -> [Day] { days.values.filter { $0.date.hasPrefix("\(year)-") }.sorted { $0.date < $1.date } }

    func topGenres(year: Int) -> [(String, Double)] {
        var g: [String: Double] = [:]
        for e in topStations(year: year) { g[e.genre ?? "Variety", default: 0] += e.seconds }
        return g.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }

    func topSongs(year: Int) -> [(String, Int)] {
        songCounts.filter { $0.key.hasPrefix("\(year)|") }
            .map { (String($0.key.dropFirst("\(year)|".count)), $0.value) }
            .sorted { $0.1 > $1.1 }
    }

    func peakHour(year: Int) -> Int? {
        var h = Array(repeating: 0.0, count: 24)
        for d in yearDays(year) { for i in 0..<24 { h[i] += d.hours[i] } }
        guard let m = h.max(), m > 0 else { return nil }
        return h.firstIndex(of: m)
    }

    func places(year: Int) -> [String] {
        var seen: [String] = []
        for d in yearDays(year) { for p in d.places where !seen.contains(p) { seen.append(p) } }
        return seen
    }

    func streakDays(year: Int) -> Int {
        let ds = Set(yearDays(year).filter { $0.seconds >= 60 }.map(\.date))
        var best = 0, cur = 0
        var date = Calendar.current.date(from: DateComponents(year: year, month: 1, day: 1))!
        let end = Calendar.current.date(from: DateComponents(year: year, month: 12, day: 31))!
        while date <= end {
            if ds.contains(Self.dayFormatter.string(from: date)) { cur += 1; best = max(best, cur) } else { cur = 0 }
            date = Calendar.current.date(byAdding: .day, value: 1, to: date)!
        }
        return best
    }
}
