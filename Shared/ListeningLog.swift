import Foundation
import Observation

/// A dated diary of every station you tuned to: when, for how long, and which songs played.
@MainActor
@Observable
final class ListeningLog {
    static let shared = ListeningLog()

    struct Session: Codable, Identifiable, Hashable {
        var id = UUID()
        var station: Station
        var streamName: String
        var start: Date
        var end: Date
        var songs: [String] = []
        var place: String?

        var minutes: Int { max(1, Int(end.timeIntervalSince(start) / 60)) }
    }

    private(set) var sessions: [Session] = []
    private var current: UUID?
    private var lastTick = Date()

    private static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("history.json")
    }

    init() {
        if let d = try? Data(contentsOf: Self.url), let s = try? JSONDecoder().decode([Session].self, from: d) { sessions = s }
    }

    /// Hook into playback. Call once at launch.
    func start() {
        PlaybackEvents.onStationStarted { st, stream in ListeningLog.shared.begin(st, stream: stream) }
        PlaybackEvents.onChange { ListeningLog.shared.tick() }
    }

    private func begin(_ st: Station, stream: StreamInfo) {
        // Quick channel flips (under 20 s) replace the session instead of piling up.
        if let id = current, let i = sessions.firstIndex(where: { $0.id == id }),
           sessions[i].end.timeIntervalSince(sessions[i].start) < 20 {
            sessions.remove(at: i)
        }
        let place = StationsModel.shared.placeName
        let s = Session(station: st, streamName: stream.name, start: Date(), end: Date(),
                        place: place == "Locating…" ? nil : place)
        sessions.insert(s, at: 0)
        current = s.id
        if sessions.count > 1000 { sessions.removeLast(sessions.count - 1000) }
        save()
    }

    private func tick() {
        let p = RadioPlayer.shared
        guard let id = current, let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        guard p.station?.id == sessions[i].station.id else { current = nil; return }
        if p.state == .playing { sessions[i].end = Date() }
        if let song = p.nowPlaying, sessions[i].songs.last != song {
            sessions[i].songs.append(song)
            if sessions[i].songs.count > 60 { sessions[i].songs.removeFirst() }
        }
        if Date().timeIntervalSince(lastTick) > 30 { lastTick = Date(); save() }
    }

    func delete(_ ids: Set<UUID>) { sessions.removeAll { ids.contains($0.id) }; save() }
    func clear() { sessions = []; current = nil; save() }

    /// Sessions grouped by calendar day, newest first.
    var byDay: [(day: Date, sessions: [Session])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: sessions) { cal.startOfDay(for: $0.start) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!.sorted { $0.start > $1.start }) }
    }

    func save() {
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(sessions).write(to: Self.url, options: .atomic)
    }
}
