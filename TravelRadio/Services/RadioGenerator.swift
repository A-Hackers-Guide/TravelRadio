#if !APPSTORE
// Sideload build only: compiled out of the App Store build (see STORE.md).
import Foundation
import AVFoundation
import MediaPlayer
import Observation

/// What the generator learned about a station's format: how it mixes music and breaks.
struct FormatClock: Codable, Hashable {
    var songsPerBreak: Double = 3
    var avgSongSeconds: Double = 210
    var avgBreakSeconds: Double = 25
    var breaksPerHour: Double = 8
    var topOfHourID = true
    var observedSongs = 0
    var observedBreaks = 0
    var observedSeconds: Double = 0
    var confidence: Double { min(1, Double(observedSongs + observedBreaks) / 40) }

    var summary: String {
        observedSongs + observedBreaks == 0
            ? "Still learning…"
            : String(format: "%.1f songs per break · breaks ≈ %.0fs · %.0f breaks/hour", songsPerBreak, avgBreakSeconds, breaksPerHour)
    }
}

struct GeneratorEvent: Codable, Hashable {
    enum Kind: String, Codable { case song, segment }
    var kind: Kind
    var start: Date
    var duration: Double
    var title: String
    var category: SegmentCategory?
}

/// One step of the generated program — the "instructions" the device follows when it plays the station.
struct RundownItem: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case song, recording, imaging, preview }
    var id = UUID()
    var kind: Kind
    var title: String
    var subtitle: String
    var recordingID: UUID?
    var url: String?
    var artwork: String?
}

struct RadioGeneratorProfile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var playlistID: UUID
    var station: Station
    var stream: StreamInfo
    var learnWhileAppOpen = false
    var learning = true
    var events: [GeneratorEvent] = []
    var clipIDs: [UUID] = []
    var created = Date()
    var clock = FormatClock()
    var lastStatus: String = "Waiting to hear the station"

    mutating func recomputeClock() {
        var c = FormatClock()
        let songs = events.filter { $0.kind == .song && $0.duration > 60 && $0.duration < 900 }
        let breaks = events.filter { $0.kind == .segment && $0.duration > 3 && $0.duration < 900 }
        c.observedSongs = songs.count
        c.observedBreaks = breaks.count
        c.observedSeconds = events.reduce(0) { $0 + $1.duration }
        if !songs.isEmpty { c.avgSongSeconds = songs.map(\.duration).reduce(0, +) / Double(songs.count) }
        if !breaks.isEmpty { c.avgBreakSeconds = breaks.map(\.duration).reduce(0, +) / Double(breaks.count) }
        // Songs between breaks: count runs of consecutive songs.
        var runs: [Int] = [], run = 0
        for e in events {
            if e.kind == .song { run += 1 } else if run > 0 { runs.append(run); run = 0 }
        }
        if !runs.isEmpty { c.songsPerBreak = Double(runs.reduce(0, +)) / Double(runs.count) }
        if c.observedSeconds > 600 { c.breaksPerHour = Double(breaks.count) / (c.observedSeconds / 3600) }
        clock = c
    }
}

/// Learns stations in the background and plays generated stations from playlists.
@MainActor
@Observable
final class GeneratorEngine {
    static let shared = GeneratorEngine()

    var profiles: [RadioGeneratorProfile] = [] { didSet { save() } }
    private(set) var activeLearnerID: UUID?
    private(set) var learnerNote: String?

    private var listener: StationListener?
    private var processing = Task<Void, Never> {}

    private static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("generators.json")
    }

    init() {
        if let d = try? Data(contentsOf: Self.url), let p = try? JSONDecoder().decode([RadioGeneratorProfile].self, from: d) { profiles = p }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(profiles) { try? d.write(to: Self.url, options: .atomic) }
    }

    func create(name: String, playlist: Playlist, station: Station) -> RadioGeneratorProfile? {
        guard let s = station.stream else { return nil }
        let p = RadioGeneratorProfile(name: name.isEmpty ? "\(playlist.name) Radio" : name, playlistID: playlist.id, station: station, stream: s)
        profiles.insert(p, at: 0)
        Task { _ = await SpeechLabeler.requestAccess() }
        evaluate()
        return p
    }

    func delete(_ id: UUID) {
        if activeLearnerID == id { stopLearning() }
        if let p = profiles.first(where: { $0.id == id }) { RecordingStore.shared.delete(Set(p.clipIDs)) }
        profiles.removeAll { $0.id == id }
    }

    // MARK: Learning

    /// Decide which (if any) profile should be learning right now. Called when playback or app state changes.
    func evaluate(appActive: Bool = true) {
        let playing = RadioPlayer.shared.station
        let candidate = profiles.first { p in
            p.learning && (playing?.id == p.station.id || (p.learnWhileAppOpen && appActive))
        }
        if candidate?.id == activeLearnerID { return }
        stopLearning()
        if let c = candidate { Task { await startLearning(c.id) } }
    }

    private func update(_ id: UUID, _ change: (inout RadioGeneratorProfile) -> Void) {
        guard let i = profiles.firstIndex(where: { $0.id == id }) else { return }
        change(&profiles[i])
    }

    private func startLearning(_ id: UUID) async {
        guard let p = profiles.first(where: { $0.id == id }) else { return }
        guard let url = await StationListener.resolve(p.stream) else {
            update(id) { $0.lastStatus = "This station streams in a format that can't be studied yet." }
            return
        }
        activeLearnerID = id
        learnerNote = "Listening to \(p.station.callSign)…"
        let l = StationListener(station: p.station, url: url)
        l.rotateWithoutTitles = true
        update(id) { $0.lastStatus = "Learning live from \(p.station.callSign)" }
        l.onStatus = { [weak self] m in self?.learnerNote = m }
        l.onTitle = { [weak self] t, song in
            let meta = ICYMeta.parse(t)
            let words = SmartSplitter.cleanWords(meta.display, station: p.station)
            self?.learnerNote = song ? "Hearing \(ContentFilter.clean(meta.display))"
                : meta.isAd ? "Ad break — skipping" : "Capturing: \(words.isEmpty ? "station break" : words)"
        }
        l.onFail = { [weak self] m in
            self?.update(id) { $0.lastStatus = m }
            self?.stopLearning()
        }
        l.onSegment = { [weak self] seg in self?.learn(seg, id: id, station: p.station) }
        listener = l
        l.start()
    }

    func stopLearning() {
        listener?.stop(flush: false)
        listener = nil
        activeLearnerID = nil
        learnerNote = nil
    }

    private func learn(_ seg: StationListener.Segment, id: UUID, station: Station) {
        let (cat, name) = SmartSplitter.classify(seg, station: station)
        if seg.meta != nil || seg.inferredBreak {
            update(id) {
                $0.events.append(GeneratorEvent(kind: cat == .song ? .song : .segment, start: seg.start, duration: seg.duration,
                                                title: ContentFilter.clean(name), category: cat))
                if $0.events.count > 2000 { $0.events.removeFirst($0.events.count - 2000) }
                $0.recomputeClock()
            }
        }
        // Keep the station's own sound — IDs, features (e.g. Verse of the Day), DJ breaks, news — never songs or ads.
        let keep = cat != .song && cat != .ad && (seg.meta != nil || seg.inferredBreak || cat == .stationID)
        guard keep else { try? FileManager.default.removeItem(at: seg.url); return }
        let previous = processing
        processing = Task { [weak self] in
            await previous.value
            let saved = await SmartSplitter.process([seg], station: station, options: .init(keepSongs: false, maxNonSongSeconds: 150, bitrate: 48_000))
            guard let self else { return }
            self.update(id) { p in
                for r in saved { p.clipIDs.append(r.id) }
                if saved.isEmpty {
                    p.lastStatus = "Heard \(name) — already saved"
                } else {
                    p.lastStatus = "Saved \(saved.map(\.name).joined(separator: ", "))"
                }
                self.trim(&p)
            }
        }
    }

    /// Keep at most 60 clips, favoring variety: features and IDs first, the oldest talk goes first.
    private func trim(_ p: inout RadioGeneratorProfile) {
        let clips = p.clipIDs.compactMap { RecordingStore.shared.recording($0) }
        p.clipIDs = clips.map(\.id)
        guard clips.count > 60 else { return }
        let rank: (Recording) -> Int = { r in
            switch r.cat { case .stationID: 0; case .feature: 1; case .talk: 2; case .news: 3; default: 4 }
        }
        let sorted = clips.sorted { (rank($0), -$0.date.timeIntervalSince1970) < (rank($1), -$1.date.timeIntervalSince1970) }
        let drop = Set(sorted.dropFirst(60).map(\.id))
        RecordingStore.shared.delete(drop)
        p.clipIDs.removeAll { drop.contains($0) }
    }

    // MARK: Rundown

    /// Build the program: playlist songs in the station's rhythm, with its imaging between sets.
    func rundown(for p: RadioGeneratorProfile, offlineOnly: Bool) -> [RundownItem] {
        guard let list = PlaylistStore.shared.playlists.first(where: { $0.id == p.playlistID }) else { return [] }
        var music: [RundownItem] = []
        for rid in list.recordingIDs {
            if let r = RecordingStore.shared.recording(rid) {
                music.append(RundownItem(kind: .recording, title: r.name, subtitle: r.stationName, recordingID: r.id))
            }
        }
        if !offlineOnly {
            for s in list.songs where s.previewURL != nil {
                music.append(RundownItem(kind: .preview, title: s.title, subtitle: s.artist, url: s.previewURL, artwork: s.artworkURL))
            }
        }
        music.shuffle()
        guard !music.isEmpty else { return [] }
        let clips = p.clipIDs.compactMap { RecordingStore.shared.recording($0) }
        func item(_ r: Recording) -> RundownItem {
            RundownItem(kind: .imaging, title: r.name, subtitle: "\(r.cat.label) · \(p.station.callSign)", recordingID: r.id)
        }
        // Weighted pick: things the station airs more often come up more often; avoid immediate repeats.
        var recent: [UUID] = []
        func pick(_ pool: [Recording]) -> Recording? {
            let fresh = pool.filter { !recent.contains($0.id) }
            let from = fresh.isEmpty ? pool : fresh
            let total = from.reduce(0) { $0 + ($1.heardCount ?? 1) }
            guard total > 0 else { return nil }
            var roll = Int.random(in: 0..<total)
            for r in from { roll -= r.heardCount ?? 1; if roll < 0 { recent.append(r.id); if recent.count > 4 { recent.removeFirst() }; return r } }
            return from.last
        }
        let ids = clips.filter { $0.cat == .stationID }
        let talk = clips.filter { $0.cat == .talk || $0.cat == .other }
        let features = clips.filter { $0.cat == .feature || $0.cat == .news }
        var out: [RundownItem] = []
        if let toh = ids.first(where: { $0.kind == .topOfHour }) ?? pick(ids) { out.append(item(toh)) }
        let per = max(1, Int(p.clock.songsPerBreak.rounded()))
        var breakNo = 0
        for (i, m) in music.enumerated() {
            out.append(m)
            guard (i + 1) % per == 0, i < music.count - 1 else { continue }
            breakNo += 1
            if breakNo % 3 == 0, let f = pick(features) { out.append(item(f)) }
            if Bool.random(), let t = pick(talk) { out.append(item(t)) }
            if let id = pick(ids) ?? pick(talk) { out.append(item(id)) }
        }
        return out
    }

    func exportInstructions(_ p: RadioGeneratorProfile) -> String {
        struct Export: Codable { var name: String; var station: String; var clock: FormatClock; var rundown: [RundownItem] }
        let e = Export(name: p.name, station: "\(p.station.callSign) \(p.station.dialLabel)", clock: p.clock, rundown: rundown(for: p, offlineOnly: false))
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: (try? enc.encode(e)) ?? Data(), as: UTF8.self)
    }
}

/// Plays a generated station.
@MainActor
@Observable
final class GeneratedStationPlayer {
    static let shared = GeneratedStationPlayer()
    private(set) var profile: RadioGeneratorProfile?
    private(set) var rundown: [RundownItem] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?

    var current: RundownItem? { rundown.indices.contains(index) ? rundown[index] : nil }

    func run(_ p: RadioGeneratorProfile, offlineOnly: Bool) -> Bool {
        let r = GeneratorEngine.shared.rundown(for: p, offlineOnly: offlineOnly)
        guard !r.isEmpty else { return false }
        RadioPlayer.shared.stop()
        GeneratorEngine.shared.evaluate()
        profile = p
        rundown = r
        index = 0
        playCurrent()
        return true
    }

    private func playCurrent() {
        guard let item = current else { stop(); return }
        let url: URL?
        if let rid = item.recordingID { url = RecordingStore.shared.recording(rid)?.url } else { url = item.url.flatMap(URL.init(string:)) }
        guard let url else { skip(); return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        let av = AVPlayerItem(url: url)
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: av, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.skip() }
        }
        if player == nil { player = AVPlayer() }
        player?.replaceCurrentItem(with: av)
        player?.play()
        isPlaying = true
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: "\(item.subtitle) · \(profile?.name ?? "")",
        ]
    }

    func skip() {
        index += 1
        if index >= rundown.count, let p = profile {
            rundown = GeneratorEngine.shared.rundown(for: p, offlineOnly: false)
            index = 0
        }
        playCurrent()
    }

    func toggle() {
        guard let player else { return }
        if isPlaying { player.pause() } else { player.play() }
        isPlaying.toggle()
    }

    func stop() {
        player?.pause()
        player = nil
        isPlaying = false
        profile = nil
        rundown = []
    }
}

#endif
