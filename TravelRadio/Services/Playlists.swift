import Foundation
import Observation

struct Playlist: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var emoji: String = "🎵"
    var songs: [SongInfo] = []
    var stations: [Station] = []
    var recordingIDs: [UUID] = []
    var created = Date()

    init(name: String, emoji: String = "🎵") { self.name = name; self.emoji = emoji }

    enum CodingKeys: String, CodingKey { case id, name, emoji, songs, stations, recordingIDs, created }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "Playlist"
        emoji = (try? c.decode(String.self, forKey: .emoji)) ?? "🎵"
        songs = (try? c.decode([SongInfo].self, forKey: .songs)) ?? []
        stations = (try? c.decode([Station].self, forKey: .stations)) ?? []
        recordingIDs = (try? c.decode([UUID].self, forKey: .recordingIDs)) ?? []
        created = (try? c.decode(Date.self, forKey: .created)) ?? Date()
    }

    /// Plain-text track list that playlist import tools (TuneMyMusic, SongShift, Soundiiz) understand.
    var exportText: String {
        var s = "\(name)\n"
        for song in songs { s += song.artist.isEmpty ? "\(song.title)\n" : "\(song.artist) - \(song.title)\n" }
        return s
    }

    var csv: String {
        var s = "Title,Artist,Album,Apple Music\n"
        func q(_ v: String?) -> String { "\"\((v ?? "").replacingOccurrences(of: "\"", with: "\"\""))\"" }
        for song in songs { s += [q(song.title), q(song.artist), q(song.album), q(song.appleMusicURL)].joined(separator: ",") + "\n" }
        return s
    }
}

@MainActor
@Observable
final class PlaylistStore {
    static let shared = PlaylistStore()
    var playlists: [Playlist] = [] { didSet { save() } }

    private static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("playlists.json")
    }

    init() {
        if let d = try? Data(contentsOf: Self.url), let p = try? JSONDecoder().decode([Playlist].self, from: d) { playlists = p }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(playlists) { try? d.write(to: Self.url, options: .atomic) }
    }

    @discardableResult
    func create(_ name: String, emoji: String = "🎵") -> Playlist {
        let p = Playlist(name: name.isEmpty ? "New Playlist" : name, emoji: emoji)
        playlists.insert(p, at: 0)
        return p
    }

    func add(_ song: SongInfo, to id: Playlist.ID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        if !playlists[i].songs.contains(where: { $0.id == song.id }) { playlists[i].songs.append(song) }
    }

    func add(_ station: Station, to id: Playlist.ID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        if !playlists[i].stations.contains(where: { $0.id == station.id }) { playlists[i].stations.append(station) }
    }

    func add(recording id: UUID, to playlist: Playlist.ID) {
        guard let i = playlists.firstIndex(where: { $0.id == playlist }) else { return }
        if !playlists[i].recordingIDs.contains(id) { playlists[i].recordingIDs.append(id) }
    }

    /// "Heard on the road": every song from the history, newest first.
    func makeFromHistory(_ songs: [HeardSong], name: String) {
        var p = Playlist(name: name, emoji: "🚗")
        var seen = Set<String>()
        for h in songs {
            let info = h.info ?? {
                let parts = SongInfoService.split(h.title)
                return SongInfo(raw: h.title, title: parts.title, artist: parts.artist)
            }()
            guard SongInfoService.looksLikeSong(h.title), !seen.contains(info.id) else { continue }
            seen.insert(info.id)
            p.songs.append(info)
        }
        playlists.insert(p, at: 0)
    }
}
