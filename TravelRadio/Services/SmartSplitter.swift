#if !APPSTORE
// Sideload build only: compiled out of the App Store build (see STORE.md).
import Foundation
import AVFoundation

/// What a piece of radio is.
enum SegmentCategory: String, Codable, CaseIterable, Identifiable {
    case song, feature, stationID, talk, news, ad, other
    var id: String { rawValue }
    var label: String {
        switch self {
        case .song: "Song"
        case .feature: "Feature"
        case .stationID: "Station ID"
        case .talk: "DJ talk"
        case .news: "News & info"
        case .ad: "Ad"
        case .other: "Segment"
        }
    }
    var symbol: String {
        switch self {
        case .song: "music.note"
        case .feature: "book.pages"
        case .stationID: "megaphone.fill"
        case .talk: "mic.fill"
        case .news: "newspaper"
        case .ad: "dollarsign.circle"
        case .other: "waveform"
        }
    }
}

/// Listens to one station: pulls the stream, follows its titles, and hands back audio cut at every
/// boundary — title changes, plus inferred song ends for stations that leave the title up through breaks.
@MainActor
final class StationListener {
    struct Segment {
        var url: URL
        var bytes: Int
        var rawTitle: String?
        var meta: ICYMeta?
        var start: Date
        var duration: Double
        var isSong: Bool
        var inferredBreak: Bool
        var expectedLength: Double?
        var partialStart: Bool
    }

    let station: Station
    private let url: URL
    private var capture: StreamCapture?
    private var currentTitle: String?
    private var currentStart = Date()
    private var isSong = false
    private var inferred = false
    private var expected: Double?
    private var firstSegment = true
    private var gotICY = false
    private var songEndTask: Task<Void, Never>?
    private var feedTask: Task<Void, Never>?
    private var minuteTask: Task<Void, Never>?
    /// Rotate every minute when the station sends no titles (so a top-of-hour ID can be caught).
    var rotateWithoutTitles = false

    var onSegment: ((Segment) -> Void)?
    var onTitle: ((String, Bool) -> Void)?
    var onStatus: ((String) -> Void)?
    var onFail: ((String) -> Void)?
    private(set) var segmentCount = 0

    init(station: Station, url: URL) {
        self.station = station
        self.url = url
    }

    /// Resolves TuneIn / playlist URLs. Returns nil for streams that can't be captured (HLS).
    static func resolve(_ stream: StreamInfo) async -> URL? {
        var raw = stream.url
        let options = await ExtraSources.candidates(for: raw)
        raw = options.first { !$0.lowercased().contains(".m3u8") } ?? options.first ?? raw
        guard let u = await RadioPlayer.resolvePlaylist(raw), u.pathExtension.lowercased() != "m3u8" else { return nil }
        return u
    }

    func start() {
        let cap = StreamCapture(url: url)
        cap.onEvent = { [weak self] e in
            Task { @MainActor in self?.handle(e) }
        }
        capture = cap
        currentStart = Date()
        cap.start()
        if let mount = NowPlayingFeeds.tritonMount(for: url.absoluteString) {
            feedTask = Task { [weak self] in
                while !Task.isCancelled {
                    if let t = await NowPlayingFeeds.tritonNowPlaying(mount: mount) {
                        await MainActor.run { if self?.gotICY == false { self?.titleChanged(t) } }
                    }
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                }
            }
        }
        minuteTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                await MainActor.run {
                    guard let self, self.rotateWithoutTitles, self.currentTitle == nil else { return }
                    self.emit(at: Date())
                }
            }
        }
    }

    /// Stops listening. With `flush`, the audio since the last boundary is returned as a final segment.
    func stop(flush: Bool) {
        songEndTask?.cancel(); feedTask?.cancel(); minuteTask?.cancel()
        capture?.stop()
        if flush { emit(at: Date(), final: true) }
        else if let u = capture?.segmentURL { try? FileManager.default.removeItem(at: u) }
        capture = nil
    }

    private func handle(_ e: StreamCapture.Event) {
        switch e {
        case .title(let t): gotICY = true; titleChanged(t)
        case .failed(let m): onFail?(m)
        case .started: onStatus?("Listening live")
        case .ended: break
        }
    }

    private func titleChanged(_ t: String) {
        // Some streams (EMF/K-LOVE) blink an empty title, then resend the same one: ignore the blink.
        guard t != currentTitle, !ICYMeta.parse(t).isEmpty else { return }
        songEndTask?.cancel()
        let now = Date()
        if currentTitle != nil || segmentCount > 0 || now.timeIntervalSince(currentStart) > 2 { emit(at: now) }
        else { capture?.rotateSegment().map { try? FileManager.default.removeItem(at: $0.url) } }
        currentTitle = t
        currentStart = now
        inferred = false
        expected = nil
        let meta = ICYMeta.parse(t)
        isSong = meta.looksLikeSong(callSign: station.callSign, frequency: station.frequencyNumber)
        onTitle?(t, isSong)
        if isSong { scheduleSongEnd(t, meta: meta) }
    }

    private func scheduleSongEnd(_ t: String, meta: ICYMeta) {
        let started = currentStart
        songEndTask = Task { [weak self] in
            var length = meta.length
            if length == nil, let ms = await SongInfoService.shared.lookup(meta.display)?.durationMs { length = Double(ms) / 1000 }
            guard let length, length > 60, length < 900 else { return }
            await MainActor.run { if self?.currentTitle == t { self?.expected = length } }
            let wait = started.addingTimeInterval(length + 2).timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.currentTitle == t, self.isSong else { return }
                self.emit(at: Date())
                self.isSong = false
                self.inferred = true
                self.onStatus?("Song ended — capturing the break")
            }
        }
    }

    private func emit(at now: Date, final: Bool = false) {
        guard let cap = capture else { return }
        let seg: (url: URL, bytes: Int)?
        if final {
            seg = cap.segmentURL.map { ($0, cap.segmentBytes) }
        } else {
            seg = cap.rotateSegment()
        }
        guard let seg else { return }
        let s = Segment(url: seg.url, bytes: seg.bytes, rawTitle: inferred ? nil : currentTitle,
                        meta: inferred ? nil : currentTitle.map(ICYMeta.parse),
                        start: currentStart, duration: now.timeIntervalSince(currentStart),
                        isSong: isSong, inferredBreak: inferred, expectedLength: expected, partialStart: firstSegment)
        firstSegment = false
        segmentCount += 1
        currentStart = now
        onSegment?(s)
    }
}

/// Splits, labels, de-duplicates and names captured radio.
enum SmartSplitter {
    struct Options {
        var keepSongs = true
        var keepAds = false
        var maxNonSongSeconds: Double = 240
        var group: String?
        var bitrate = 64_000
    }

    /// Category and a clean, human name for a captured segment.
    static func classify(_ s: StationListener.Segment, station: Station) -> (SegmentCategory, String) {
        let brand = station.friendlyName ?? station.callSign
        if s.isSong, let m = s.meta { return (.song, m.display) }
        if s.inferredBreak {
            return s.duration > 100 ? (.ad, "Commercial break") : (.other, "Station break")
        }
        if let m = s.meta, m.isAd { return (.ad, "Ad") }
        guard let m = s.meta, !m.isEmpty else {
            let minute = Calendar.current.component(.minute, from: s.start.addingTimeInterval(s.duration / 2))
            if minute >= 58 || minute <= 1 { return (.stationID, "\(station.callSign) top-of-hour ID") }
            return (.other, "\(brand) · \(s.start.formatted(date: .omitted, time: .shortened))")
        }
        let raw = m.display
        let l = raw.lowercased()
        let words = cleanWords(raw, station: station)

        if l.contains("spot") && m.isMusic == false && m.artist.isEmpty && l.contains("commercial")
            || ["commercial", "advert", "sponsor", "paid program", "spot block", "promo code", "call now"].contains(where: l.contains) {
            return (.ad, "Ad · \(words.isEmpty ? brand : words)")
        }
        let features = ["verse of the day", "verse", "devotion", "scripture", "prayer", "encouraging word", "encouragement", "story", "minute",
                        "moment", "word of the day", "thought", "tip", "fun fact", "this day in", "birthday", "countdown", "spotlight", "interview"]
        if let f = features.first(where: { l.contains($0) }) {
            let name = words.isEmpty ? f.capitalized : words
            return (.feature, name)
        }
        if ["news", "weather", "traffic", "forecast", "sports", "headlines", "report", "update", "ihttr", "ttwn"].contains(where: l.contains) {
            return (.news, words.isEmpty ? "News & info" : words)
        }
        if raw.range(of: #"\bVT\b"#, options: .regularExpression) != nil || l.contains("voice track") || l.contains("voicetrack") {
            let dj = raw.components(separatedBy: " VT").first?.trimmingCharacters(in: .whitespaces) ?? ""
            return (.talk, dj.isEmpty || dj.count > 30 ? "DJ break" : "DJ break · \(dj)")
        }
        if ["liner", "toh", "top of hour", "legal id", "station id", "sweeper", "imaging", "jingle", "sing", "id "].contains(where: l.contains)
            || l.contains(station.baseCall.lowercased()) || (s.duration < 15 && m.isMusic != true) {
            let isTOH = l.contains("toh") || l.contains("top of hour") || l.contains("legal")
            return (.stationID, isTOH ? "\(station.callSign) top-of-hour ID" : (words.isEmpty ? "\(brand) station ID" : "\(brand) ID · \(words)"))
        }
        if s.duration > 120 && m.isMusic == false { return (.talk, words.isEmpty ? "Show segment" : words) }
        return (.other, words.isEmpty ? "\(brand) segment" : words)
    }

    /// Strips automation codes ("A-", "JON-WRVW-LINER", dates, "zc123") down to readable words.
    static func cleanWords(_ raw: String, station: Station) -> String {
        var s = raw
        for pat in [#":\s*\d{4}-\d{2}-\d{2}.*$"#, #"\bzc\d+\b"#, #"\b[A-Z]{2,}-[A-Z0-9-]*LINER\b"#, #"\bLINER\b"#, #"\bTOH\b"#, #"\b[A-Z]-(?=[A-Z])"#,
                    #"\s*-\s*\d{1,3}$"#, #"\b\d{1,3}$"#] {
            s = s.replacingOccurrences(of: pat, with: "", options: [.regularExpression, .caseInsensitive])
        }
        s = s.replacingOccurrences(of: station.callSign, with: "").replacingOccurrences(of: station.baseCall, with: "")
        s = s.replacingOccurrences(of: #"[\s\-–:|]+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if s == s.uppercased(), s.count > 3 { s = s.capitalized }
        return s.count < 3 ? "" : String(s.prefix(60))
    }

    /// Compress, fingerprint and store each useful segment. Duplicates bump the original's count instead.
    @MainActor
    static func process(_ segments: [StationListener.Segment], station: Station, options: Options) async -> [Recording] {
        var saved: [Recording] = []
        for s in segments {
            defer { try? FileManager.default.removeItem(at: s.url) }
            var (cat, name) = classify(s, station: station)
            guard s.bytes > (cat == .song ? 16_000 : 6_000), s.duration >= (cat == .song ? 20 : 1.5) else { continue }
            if cat == .ad && !options.keepAds { continue }
            if cat == .song {
                guard options.keepSongs else { continue }
                if let exp = s.expectedLength, s.duration < exp * 0.6 { continue }   // cut-off piece of a song
                if s.partialStart && s.expectedLength == nil && s.duration < 90 { continue }
                // Proper names from the catalog instead of the station's ALL-CAPS automation text.
                if let m = s.meta, let info = await SongInfoService.shared.lookup(m.display) {
                    name = "\(info.artist) – \(info.title)"
                } else if name == name.uppercased() {
                    name = name.capitalized
                }
                if let exp = s.expectedLength, s.duration < exp * 0.9 { name += " (partial)" }
            } else if s.duration > options.maxNonSongSeconds {
                continue
            }
            let file = "\(UUID().uuidString).m4a"
            let dst = RecordingStore.folder.appendingPathComponent(file)
            guard let dur = try? await AudioCompressor.compress(s.url, to: dst, bitrate: cat == .song ? max(options.bitrate, 64_000) : options.bitrate) else { continue }
            var transcript: String?
            if cat != .song, dur <= 150 {
                transcript = await SpeechLabeler.transcribe(dst)
                if let t = transcript, !t.isEmpty {
                    (cat, name) = SpeechLabeler.refine(cat, name, transcript: t, station: station, duration: dur, date: s.start)
                    if cat == .ad && !options.keepAds { try? FileManager.default.removeItem(at: dst); continue }
                }
            }
            let print = await Fingerprint.make(dst)
            if let dup = RecordingStore.shared.duplicate(of: print, duration: dur, stationID: station.id, category: cat) {
                try? FileManager.default.removeItem(at: dst)
                RecordingStore.shared.noteHeardAgain(dup)
                continue
            }
            if cat != .song, let same = RecordingStore.shared.recordings.first(where: { $0.stationID == station.id && $0.name == name }) {
                // Same name but different audio (e.g. a new day's Verse of the Day): keep it, number it.
                let n = RecordingStore.shared.recordings.filter { $0.stationID == station.id && $0.name.hasPrefix(same.name) }.count + 1
                name += cat == .feature ? " · \(s.start.formatted(.dateTime.month(.abbreviated).day()))" : " #\(n)"
            }
            let bytes = (try? FileManager.default.attributesOfItem(atPath: dst.path)[.size] as? Int) ?? 0
            var rec = Recording(name: ContentFilter.clean(name), stationName: station.friendlyName ?? station.callSign, callSign: station.callSign,
                                stationID: station.id, date: s.start, duration: dur, fileName: file,
                                kind: cat == .song ? .clip : (cat == .stationID && name.contains("top-of-hour") ? .topOfHour : .imaging),
                                songTitle: cat == .song ? s.meta?.display : nil, bytes: bytes)
            rec.category = cat
            rec.group = options.group
            rec.fingerprint = print
            rec.heardCount = 1
            rec.transcript = transcript
            RecordingStore.shared.add(rec)
            saved.append(rec)
        }
        return saved
    }
}

/// A tiny loudness-envelope fingerprint (10 frames/second) used to spot repeated IDs, liners and features.
enum Fingerprint {
    static func make(_ url: URL) async -> [UInt8] {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else { return [] }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 8_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(out)
        guard reader.startReading() else { return [] }
        var env: [Float] = []
        var acc: Float = 0, n = 0
        while let buf = out.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buf) {
            var len = 0
            var ptr: UnsafeMutablePointer<CChar>?
            CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr)
            guard let ptr else { continue }
            ptr.withMemoryRebound(to: Int16.self, capacity: len / 2) { p in
                for i in 0..<(len / 2) {
                    let v = Float(p[i]) / 32768
                    acc += v * v; n += 1
                    if n == 800 { env.append(sqrt(acc / 800)); acc = 0; n = 0 }
                }
            }
        }
        let mx = max(env.max() ?? 1, 0.0001)
        return env.map { UInt8(min(255, $0 / mx * 255)) }
    }

    /// Best normalized correlation across small time shifts (0…1).
    static func similarity(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count > 20, b.count > 20 else { return 0 }
        func norm(_ x: ArraySlice<UInt8>) -> [Double] {
            let d = x.map(Double.init); let m = d.reduce(0, +) / Double(d.count)
            let c = d.map { $0 - m }; let s = sqrt(c.reduce(0) { $0 + $1 * $1 })
            return s == 0 ? c : c.map { $0 / s }
        }
        var best = 0.0
        for shift in -15...15 {
            let a0 = max(0, shift), b0 = max(0, -shift)
            let len = min(a.count - a0, b.count - b0)
            guard len > 20 else { continue }
            let x = norm(a[a0..<(a0 + len)]), y = norm(b[b0..<(b0 + len)])
            best = max(best, zip(x, y).reduce(0) { $0 + $1.0 * $1.1 })
        }
        return best
    }
}

#endif
