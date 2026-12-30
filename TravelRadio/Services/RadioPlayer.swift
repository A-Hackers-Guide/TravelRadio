import Foundation
import AVFoundation
import MediaPlayer
import Observation
#if canImport(UIKit)
import UIKit
#endif

struct HeardSong: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var station: String
    var date: Date
    var info: SongInfo?
}

@MainActor
@Observable
final class RadioPlayer: NSObject {
    static let shared = RadioPlayer()

    enum State: Equatable {
        case idle, loading, playing, paused
        case failed(String)
    }

    private(set) var station: Station?
    private(set) var stream: StreamInfo?
    private(set) var state: State = .idle
    private(set) var nowPlaying: String?
    private(set) var artwork: UIImage?
    private(set) var songInfo: SongInfo?
    private(set) var songArtwork: UIImage?
    /// The raw bytes of the station logo, for widgets, the watch and Live Activities.
    private(set) var artworkData: Data?
    private(set) var mutedForFilter = false
    private(set) var rawNowPlaying: String?
    var queue: [Station] = []
    var sleepEnd: Date?
    var songHistory: [HeardSong] = []
    var onPlayStation: ((Station) -> Void)?

    private var player: AVPlayer?
    private var metadataOutput: AVPlayerItemMetadataOutput?
    private var statusObs: NSKeyValueObservation?
    private var timeControlObs: NSKeyValueObservation?
    private var sleepTask: Task<Void, Never>?
    private var stallRetries = 0
    private var listenTimer: Timer?
    private var feedTask: Task<Void, Never>?
    private var resolvedURL: String?
    #if os(iOS)
    /// Looping lock screen artwork for what's playing now, and what it was made for.
    private var lockAnimated: LockScreenArt.Animated?
    private var lockAnimatedFor: String?
    private var lockTask: Task<Void, Never>?
    #endif
    /// When the stream itself last sent a title; while it does, the slower web feed is ignored.
    private var lastStreamTitleAt: Date?
    /// Songs shown before the current one, so a late feed can't jump back to them.
    private var earlierSongs: [(key: String, at: Date)] = []
    /// Addresses to try for the current stream; when one fails, the next one plays.
    private var candidates: [String] = []
    private var candidateIndex = 0
    private var attemptID = UUID()

    var isPlaying: Bool { state == .playing || state == .loading }
    var title: String { stream?.name.isEmpty == false && stream?.name != station?.callSign ? stream!.name : (station?.callSign ?? "") }
    var subtitle: String {
        guard let st = station else { return "" }
        if st.band == .online { return st.tags.prefix(3).joined(separator: " · ") }
        return "\(st.dialLabel) · \(st.location)"
    }

    override init() {
        super.init()
        loadHistory()
        setupRemoteCommands()
        listenTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .playing, let st = self.station else { return }
                ListeningStats.shared.add(seconds: 10, station: st, stream: self.stream, song: self.nowPlaying)
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(handleInterruption(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
    }

    // MARK: Playback

    func play(_ st: Station, stream chosen: StreamInfo? = nil) {
        guard let s = chosen ?? st.stream else {
            station = st; stream = nil
            state = .failed("No internet stream is known for \(st.callSign).")
            return
        }
        station = st
        stream = s
        nowPlaying = nil
        rawNowPlaying = nil
        mutedForFilter = false
        artwork = nil
        artworkData = nil
        lastStreamTitleAt = nil
        earlierSongs = []
        songInfo = nil
        songArtwork = nil
        state = .loading
        stallRetries = 0
        #if !APPSTORE
        if GeneratedStationPlayer.shared.isPlaying { GeneratedStationPlayer.shared.stop() }
        #endif
        onPlayStation?(st)
        PlaybackEvents.stationStarted(st, stream: s)
        #if !APPSTORE
        GeneratorEngine.shared.evaluate()
        #endif
        Task { await start(s) }
        Task { await loadArtwork(s.favicon) }
        if let uuid = s.uuid { Task { await StreamService.shared.reportClick(uuid: uuid) } }
    }

    private func start(_ s: StreamInfo) async {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        #if os(watchOS)
        // The watch asks the listener to pick headphones or a speaker the first time.
        guard (try? await AVAudioSession.sharedInstance().activate(options: [])) == true else {
            if stream == s { state = .failed("Connect Bluetooth headphones or a speaker to listen on your watch.") }
            return
        }
        #else
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        let list = await ExtraSources.candidates(for: s.url)
        guard stream == s else { return } // user switched meanwhile
        guard !list.isEmpty else {
            state = .failed(s.url.hasPrefix("tunein:") ? "TuneIn didn't return a stream for this station." : "That stream address doesn't work.")
            return
        }
        candidates = list
        candidateIndex = 0
        await playCandidate(s)
    }

    /// Play candidates[candidateIndex], skipping addresses that can't be read.
    private func playCandidate(_ s: StreamInfo) async {
        while candidateIndex < candidates.count {
            if let url = await Self.resolvePlaylist(candidates[candidateIndex]) {
                guard stream == s else { return }
                startPlayer(url, s)
                return
            }
            candidateIndex += 1
        }
        guard stream == s else { return }
        state = .failed("None of this station's stream addresses are working right now.")
    }

    /// The current address failed or never started: move on to the next one.
    private func tryNextCandidate(_ s: StreamInfo, reason: String) {
        guard stream == s else { return }
        candidateIndex += 1
        if candidateIndex < candidates.count {
            state = .loading
            Task { await playCandidate(s) }
        } else {
            teardown()
            state = .failed(reason)
        }
    }

    private func startPlayer(_ url: URL, _ s: StreamInfo) {
        resolvedURL = url.absoluteString
        teardown()
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["Icy-MetaData": "1", "User-Agent": "TravelRadio/1.0"]])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 8
        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        output.setDelegate(self, queue: .main)
        item.add(output)
        metadataOutput = output
        let p = AVPlayer(playerItem: item)
        p.automaticallyWaitsToMinimizeStalling = true
        player = p
        statusObs = item.observe(\.status) { [weak self] item, _ in
            Task { @MainActor in
                guard let self else { return }
                if item.status == .failed {
                    self.tryNextCandidate(s, reason: item.error?.localizedDescription ?? "The stream couldn't be played.")
                }
            }
        }
        timeControlObs = p.observe(\.timeControlStatus) { [weak self] p, _ in
            Task { @MainActor in
                guard let self else { return }
                switch p.timeControlStatus {
                case .playing: self.state = .playing
                case .waitingToPlayAtSpecifiedRate: if self.state != .paused { self.state = .loading }
                case .paused: if case .failed = self.state {} else if self.state != .idle { self.state = .paused }
                @unknown default: break
                }
                self.updateNowPlayingInfo()
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(itemStalled(_:)), name: .AVPlayerItemPlaybackStalled, object: item)
        NotificationCenter.default.addObserver(self, selector: #selector(itemStalled(_:)), name: .AVPlayerItemFailedToPlayToEndTime, object: item)
        p.play()
        updateNowPlayingInfo()
        startFeedPolling(for: s)
        // Some servers accept the connection but never send audio: give up on this address after 15 s.
        let attempt = UUID()
        attemptID = attempt
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self, self.attemptID == attempt, self.stream == s, self.state == .loading else { return }
            self.tryNextCandidate(s, reason: "This station isn't sending any audio right now.")
        }
    }

    /// Poll an out-of-band now-playing feed when the stream itself is silent about songs.
    private func startFeedPolling(for s: StreamInfo) {
        feedTask?.cancel()
        guard let mount = NowPlayingFeeds.tritonMount(for: resolvedURL ?? s.url) else { return }
        feedTask = Task { [weak self] in
            while !Task.isCancelled {
                if let t = await NowPlayingFeeds.tritonNowPlaying(mount: mount) {
                    await MainActor.run { if self?.stream == s { self?.receivedTitle(t, fromFeed: true) } }
                }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    @objc private func itemStalled(_ n: Notification) {
        Task { @MainActor in
            guard let s = self.stream, self.stallRetries < 3, self.state != .paused else { return }
            self.stallRetries += 1
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await self.start(s)
        }
    }

    func togglePlayPause() {
        switch state {
        case .playing, .loading: pause()
        case .paused: resume()
        case .failed, .idle:
            if let st = station { play(st, stream: stream) }
        }
    }

    func pause() {
        if Scanner.shared.active { Scanner.shared.hold() }
        player?.pause()
        state = .paused
        updateNowPlayingInfo()
    }

    func resume() {
        // Live radio: jump back to the live edge instead of resuming stale audio.
        if let s = stream, let st = station { play(st, stream: s) }
    }

    func stop() {
        teardown()
        state = .idle
        station = nil
        stream = nil
        nowPlaying = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        PlaybackEvents.changed()
    }

    /// Volume for this app's audio only (0...1), used by the sleep timer fade and the remote.
    var volume: Float {
        get { player?.volume ?? 1 }
        set { player?.volume = newValue }
    }

    /// Strict filter levels silence songs marked explicit (or with filtered words in the title) until the next title.
    private func applyFilterMute(explicit: Bool) {
        mutedForFilter = explicit
        player?.isMuted = explicit
    }

    private func teardown() {
        feedTask?.cancel()
        player?.pause()
        statusObs = nil
        timeControlObs = nil
        if let item = player?.currentItem {
            NotificationCenter.default.removeObserver(self, name: .AVPlayerItemPlaybackStalled, object: item)
            NotificationCenter.default.removeObserver(self, name: .AVPlayerItemFailedToPlayToEndTime, object: item)
        }
        player = nil
        metadataOutput = nil
    }

    func next() { step(1) }
    func previous() { step(-1) }

    private func step(_ delta: Int) {
        let playable = queue.filter { $0.stream != nil }
        guard !playable.isEmpty else { return }
        let idx = playable.firstIndex { $0.id == station?.id } ?? -1
        let n = (idx + delta + playable.count) % playable.count
        play(playable[n])
    }

    // MARK: Sleep timer

    func setSleep(minutes: Int?) {
        sleepTask?.cancel()
        guard let minutes else { sleepEnd = nil; return }
        sleepEnd = Date().addingTimeInterval(Double(minutes) * 60)
        PlaybackEvents.changed()
        sleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.fadeOutAndPause()
            }
        }
    }

    private func fadeOutAndPause() {
        guard let p = player else { return }
        Task {
            for i in stride(from: 10, through: 0, by: -1) {
                p.volume = Float(i) / 10
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            pause()
            p.volume = 1
            sleepEnd = nil
        }
    }

    // MARK: Helpers

    static func resolvePlaylist(_ urlString: String) async -> URL? {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespaces)) else { return nil }
        let ext = url.pathExtension.lowercased()
        guard ext == "pls" || ext == "m3u" || ext == "asx" else { return url }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return url }
        let text = String(decoding: data, as: UTF8.self)
        for line in text.components(separatedBy: .newlines) {
            let l = line.trimmingCharacters(in: .whitespaces)
            if let r = l.range(of: "http", options: .caseInsensitive) {
                var candidate = String(l[r.lowerBound...])
                if let q = candidate.firstIndex(of: "\"") { candidate = String(candidate[..<q]) }
                if let u = URL(string: candidate) { return u }
            }
        }
        return url
    }

    private func loadArtwork(_ favicon: String?) async {
        defer { if songInfo == nil { refreshLockAnimation() } }
        guard let f = favicon, let u = URL(string: f), let (data, _) = try? await URLSession.shared.data(from: u),
              let img = UIImage(data: data) else { return }
        artwork = img
        artworkData = data
        updateNowPlayingInfo()
    }

    private func updateNowPlayingInfo() {
        guard let st = station else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: songInfo?.title ?? nowPlaying ?? title,
            MPMediaItemPropertyArtist: songInfo.map { $0.artist.isEmpty ? "\(title) · \(st.dialLabel)" : "\($0.artist) · \(title)" }
                ?? (nowPlaying == nil ? subtitle : "\(title) · \(st.dialLabel)"),
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: state == .playing ? 1.0 : 0.0,
        ]
        if let album = songInfo?.album { info[MPMediaItemPropertyAlbumTitle] = album }
        #if os(iOS)
        let img = LockScreenArt.fullSize(songArtwork ?? artwork ?? Self.placeholderArt(for: st))
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        if let a = lockAnimated {
            for (k, v) in LockScreenArt.keys(for: a) { info[k] = v }
        }
        #elseif os(watchOS)
        if let img = songArtwork ?? artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        #else
        let img = songArtwork ?? artwork ?? Self.placeholderArt(for: st)
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        #endif
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #if !os(watchOS)
        MPNowPlayingInfoCenter.default().playbackState = state == .playing ? .playing : .paused
        #endif
        PlaybackEvents.changed()
    }

    #if !os(watchOS)
    static func placeholderArt(for st: Station) -> UIImage {
        let size = CGSize(width: 600, height: 600)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [UIColor(st.band.color).cgColor, UIColor.black.cgColor] as CFArray
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 600, y: 600), options: [])
            let p = NSMutableParagraphStyle(); p.alignment = .center
            (st.frequencyNumber as NSString).draw(in: CGRect(x: 0, y: 190, width: 600, height: 160), withAttributes: [
                .font: UIFont.systemFont(ofSize: 140, weight: .heavy), .foregroundColor: UIColor.white, .paragraphStyle: p])
            ("\(st.band.shortLabel)  \(st.callSign)" as NSString).draw(in: CGRect(x: 0, y: 360, width: 600, height: 60), withAttributes: [
                .font: UIFont.systemFont(ofSize: 44, weight: .semibold), .foregroundColor: UIColor.white.withAlphaComponent(0.8), .paragraphStyle: p])
        }
    }
    #endif

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        #if !APPSTORE
        let gen = GeneratedStationPlayer.shared
        c.playCommand.addTarget { [weak self] _ in if gen.profile != nil { if !gen.isPlaying { gen.toggle() } } else { self?.resume() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in if gen.profile != nil { if gen.isPlaying { gen.toggle() } } else { self?.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in if gen.profile != nil { gen.toggle() } else { self?.togglePlayPause() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in if gen.profile != nil { gen.skip() } else { self?.next() }; return .success }
        #else
        c.playCommand.addTarget { [weak self] _ in self?.resume(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.togglePlayPause(); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        #endif
        c.previousTrackCommand.addTarget { [weak self] _ in self?.previous(); return .success }
        c.stopCommand.addTarget { [weak self] _ in self?.stop(); return .success }
    }

    @objc private func handleInterruption(_ n: Notification) {
        guard let info = n.userInfo, let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        Task { @MainActor in
            if type == .began { self.state = .paused }
            else if let o = info[AVAudioSessionInterruptionOptionKey] as? UInt,
                    AVAudioSession.InterruptionOptions(rawValue: o).contains(.shouldResume) { self.resume() }
        }
    }

    // MARK: Song history

    private static var historyURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("songs.json")
    }

    private func loadHistory() {
        if let d = try? Data(contentsOf: Self.historyURL), let h = try? JSONDecoder().decode([HeardSong].self, from: d) {
            // Drop ad markers and other non-songs saved by older versions.
            songHistory = h.filter { SongInfoService.looksLikeSong($0.title) }
        }
    }

    private func saveHistory() {
        try? FileManager.default.createDirectory(at: Self.historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(songHistory).write(to: Self.historyURL)
    }

    /// The station list learned more about the station that's playing (HD channels, a stream).
    func refreshStationInfo(_ st: Station) {
        guard station?.id == st.id else { return }
        station?.hdStreams = st.hdStreams
        if station?.stream == nil { station?.stream = st.stream }
    }

    func clearHistory() { songHistory = []; saveHistory() }

    /// Between songs (ads, station IDs, talk): drop the old song and show the station.
    private func showStationInstead() {
        guard rawNowPlaying != nil else { return }
        if let k = rawNowPlaying.map(SongInfoService.simplify) { earlierSongs.append((k, Date())) }
        rawNowPlaying = nil; nowPlaying = nil; songInfo = nil; songArtwork = nil
        applyFilterMute(explicit: false)
        updateNowPlayingInfo()
        refreshLockAnimation()
    }

    fileprivate func receivedTitle(_ raw: String, fromFeed: Bool = false) {
        // The stream's own titles are live; the web feed can run minutes behind.
        if fromFeed, let at = lastStreamTitleAt, Date().timeIntervalSince(at) < 300 { return }
        if !fromFeed { lastStreamTitleAt = Date() }
        let meta = ICYMeta.parse(raw)
        // Spots, liners and ads: show the station instead of junk codes.
        if let st = station, !meta.looksLikeSong(callSign: st.callSign, frequency: st.frequencyNumber), meta.isMusic == false || meta.isAd || meta.artist.isEmpty && meta.title.count < 4 {
            showStationInstead()
            return
        }
        let t = meta.display
        // Some servers send their own address as the title.
        let lower = t.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") { return }
        guard !t.isEmpty, t != "-", t.count < 200 else { return }
        // Station IDs, "Spot Block End", "Stream Quick 8" and the like aren't songs.
        let l = lower
        if !SongInfoService.looksLikeSong(t) || ["spot block", "stream quick", "you are listening", "promo"].contains(where: l.contains)
            || (station.map { l.range(of: "\\b\($0.baseCall.lowercased())\\b", options: .regularExpression) != nil } ?? false) {
            showStationInstead()
            return
        }
        // The same song again in different capitals, or a late feed repeating an earlier song.
        let key = SongInfoService.simplify(t)
        if let cur = rawNowPlaying, SongInfoService.simplify(cur) == key { return }
        earlierSongs.removeAll { Date().timeIntervalSince($0.at) > 600 }
        if earlierSongs.contains(where: { $0.key == key }) { return }
        if let cur = rawNowPlaying { earlierSongs.append((SongInfoService.simplify(cur), Date())) }
        rawNowPlaying = t
        nowPlaying = ContentFilter.clean(t)
        applyFilterMute(explicit: ContentFilter.level.mutesExplicit && ContentFilter.contains(t))
        // Drop the old song's picture and video right away; the station shows until the new one is found.
        songInfo = nil
        songArtwork = nil
        updateNowPlayingInfo()
        refreshLockAnimation()
        let name = station?.callSign ?? title
        if SongInfoService.simplify(songHistory.first?.title ?? "") != key {
            songHistory.insert(HeardSong(title: ContentFilter.clean(t), station: name, date: Date()), at: 0)
            if songHistory.count > 300 { songHistory.removeLast(songHistory.count - 300) }
            saveHistory()
        }
        Task {
            guard var info = await SongInfoService.shared.lookup(t), self.rawNowPlaying == t else { return }
            info.title = ContentFilter.clean(info.title)
            info.artist = ContentFilter.clean(info.artist)
            info.album = info.album.map(ContentFilter.clean)
            self.songInfo = info
            if info.explicit == true && ContentFilter.level.mutesExplicit { self.applyFilterMute(explicit: true) }
            if let i = self.songHistory.firstIndex(where: { $0.title == ContentFilter.clean(t) }) { self.songHistory[i].info = info; self.saveHistory() }
            if let a = info.artworkURL, let u = URL(string: a), let (d, _) = try? await URLSession.shared.data(from: u),
               let img = UIImage(data: d), self.rawNowPlaying == t, !(info.explicit == true && ContentFilter.level.mutesExplicit) {
                self.songArtwork = img
            }
            self.updateNowPlayingInfo()
            self.refreshLockAnimation()
        }
    }

    /// Make looping lock screen art for the current song (its music video, else its cover)
    /// or, between songs, for the station's picture.
    func refreshLockAnimation() {
        #if os(iOS)
        guard Store.shared.settings.showVideos, LockScreenArt.supported, let st = station else {
            lockTask?.cancel(); lockAnimated = nil; lockAnimatedFor = nil; return
        }
        let key: String
        let video: URL?
        let cover: UIImage
        if let info = songInfo, let art = songArtwork {
            key = "\(info.artist)-\(info.title)"
            // App Store build: never download music-video previews (see STORE.md); the cover zooms instead.
            video = MediaPolicy.musicVideos ? info.videoPreviewURL.flatMap(URL.init(string:)) : nil
            cover = art
        } else {
            key = "station-\(st.id)"
            video = nil
            cover = LockScreenArt.fullSize(artwork ?? Self.placeholderArt(for: st))
        }
        guard key != lockAnimatedFor else { return }
        lockAnimatedFor = key
        lockAnimated = nil
        lockTask?.cancel()
        lockTask = Task { [weak self] in
            let a = await LockScreenArt.make(id: key, videoURL: video, cover: cover)
            guard let self, !Task.isCancelled, self.lockAnimatedFor == key else { return }
            self.lockAnimated = a
            self.updateNowPlayingInfo()
        }
        #endif
    }
}

extension RadioPlayer: AVPlayerItemMetadataOutputPushDelegate {
    nonisolated func metadataOutput(_ output: AVPlayerItemMetadataOutput, didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup], from track: AVPlayerItemTrack?) {
        let items = groups.flatMap(\.items)
        Task {
            var streamTitle: String?, title: String?, artist: String?, other: String?
            for item in items {
                guard let v = try? await item.load(.stringValue), !v.isEmpty else { continue }
                let id = (item.identifier?.rawValue ?? "").lowercased()
                let common = item.commonKey
                if id.contains("streamtitle") || id.contains("icy") { streamTitle = v }
                else if common == .commonKeyTitle || id.contains("tit2") || id.hasSuffix("/title") { title = v }
                else if common == .commonKeyArtist || id.contains("tpe1") || id.hasSuffix("/artist") { artist = v }
                else if other == nil, !id.contains("priv"), !id.contains("url"), !id.contains("tlen") { other = v }
            }
            var result: String?
            if let streamTitle { result = streamTitle }
            else if let title, let artist, !artist.isEmpty { result = "\(artist) - \(title)" }
            else if let title { result = title }
            else { result = other }
            if let result { await MainActor.run { self.receivedTitle(result) } }
        }
    }

    nonisolated static func field(_ name: String, in s: String) -> String? {
        guard let r = s.range(of: "\(name)=\"") else { return nil }
        let rest = s[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let v = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
        return v.isEmpty ? nil : v
    }
}
