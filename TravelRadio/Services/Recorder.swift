#if !APPSTORE
// Sideload build only: compiled out of the App Store build (see STORE.md).
import Foundation
import AVFoundation
import Observation

struct Recording: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case clip, imaging, topOfHour }
    var id = UUID()
    var name: String
    var stationName: String
    var callSign: String
    var stationID: String
    var date = Date()
    var duration: Double
    var fileName: String
    var kind: Kind = .clip
    var songTitle: String?
    var bytes: Int
    var category: SegmentCategory?
    var group: String?
    var fingerprint: [UInt8]?
    var heardCount: Int?
    var lastHeard: Date?
    var transcript: String?

    var cat: SegmentCategory { category ?? (kind == .clip ? .other : .stationID) }

    var url: URL { RecordingStore.folder.appendingPathComponent(fileName) }
    var kindLabel: String {
        if let category { return category.label }
        switch kind {
        case .clip: return "Clip"
        case .imaging: return "Station imaging"
        case .topOfHour: return "Top-of-hour ID"
        }
    }
}

/// Saved recordings (compressed AAC, kept offline on the device).
@MainActor
@Observable
final class RecordingStore {
    static let shared = RecordingStore()
    var recordings: [Recording] = [] { didSet { save() } }

    nonisolated static var folder: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private static var indexURL: URL { folder.appendingPathComponent("index.json") }

    init() {
        if let d = try? Data(contentsOf: Self.indexURL), let r = try? JSONDecoder().decode([Recording].self, from: d) {
            recordings = r.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(recordings) { try? d.write(to: Self.indexURL, options: .atomic) }
    }

    var totalBytes: Int { recordings.reduce(0) { $0 + $1.bytes } }
    /// Your own recordings (not generator imaging).
    var clips: [Recording] { recordings.filter { $0.kind == .clip || $0.group != nil } }

    func duplicate(of print: [UInt8], duration: Double, stationID: String, category: SegmentCategory) -> Recording? {
        guard !print.isEmpty else { return nil }
        return recordings.first { r in
            guard let fp = r.fingerprint, r.stationID == stationID, r.cat == category || category == .other || r.cat == .other,
                  abs(r.duration - duration) < max(2, duration * 0.08) else { return false }
            return Fingerprint.similarity(fp, print) > 0.9
        }
    }

    func noteHeardAgain(_ r: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == r.id }) else { return }
        recordings[i].heardCount = (recordings[i].heardCount ?? 1) + 1
        recordings[i].lastHeard = Date()
    }

    /// Finds repeats among existing recordings (fingerprinting any that lack one). Returns how many were removed.
    func removeDuplicates() async -> Int {
        for i in recordings.indices where recordings[i].fingerprint == nil {
            recordings[i].fingerprint = await Fingerprint.make(recordings[i].url)
        }
        var keep: [Recording] = []
        var drop = Set<UUID>()
        for r in recordings.sorted(by: { $0.date < $1.date }) {
            if let fp = r.fingerprint, let k = keep.firstIndex(where: { o in
                o.stationID == r.stationID && abs(o.duration - r.duration) < max(2, r.duration * 0.08)
                    && Fingerprint.similarity(o.fingerprint ?? [], fp) > 0.9 }) {
                drop.insert(r.id)
                keep[k].heardCount = (keep[k].heardCount ?? 1) + (r.heardCount ?? 1)
            } else { keep.append(r) }
        }
        for k in keep { if let i = recordings.firstIndex(where: { $0.id == k.id }) { recordings[i].heardCount = k.heardCount } }
        // Generator profiles point at kept copies.
        delete(drop)
        return drop.count
    }

    func add(_ r: Recording) { recordings.insert(r, at: 0) }

    func delete(_ ids: Set<UUID>) {
        for r in recordings where ids.contains(r.id) { try? FileManager.default.removeItem(at: r.url) }
        recordings.removeAll { ids.contains($0.id) }
    }

    func recording(_ id: UUID) -> Recording? { recordings.first { $0.id == id } }
}

/// Re-encodes captured stream audio to small AAC files.
enum AudioCompressor {
    enum Failure: Error { case noAudio, failed }

    /// Returns duration in seconds of the written file.
    static func compress(_ src: URL, to dst: URL, bitrate: Int = 64_000) async throws -> Double {
        let asset = AVURLAsset(url: src)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure.noAudio }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: bitrate < 64_000 ? 1 : 2,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(output)
        try? FileManager.default.removeItem(at: dst)
        let writer = try AVAssetWriter(outputURL: dst, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: bitrate < 64_000 ? 1 : 2, AVEncoderBitRateKey: bitrate,
        ])
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { throw Failure.failed }
        writer.startSession(atSourceTime: .zero)
        var last = CMTime.zero
        let queue = DispatchQueue(label: "compress")
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) {
                while input.isReadyForMoreMediaData {
                    if let buf = output.copyNextSampleBuffer() {
                        last = CMSampleBufferGetPresentationTimeStamp(buf) + CMSampleBufferGetDuration(buf)
                        input.append(buf)
                    } else {
                        input.markAsFinished()
                        cont.resume()
                        return
                    }
                }
            }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.failed }
        return last.seconds
    }
}

/// Pulls a live Shoutcast/Icecast stream directly (separate from playback), stripping ICY metadata
/// and reporting title changes, so audio can be cut into segments at song boundaries.
final class StreamCapture: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Event { case title(String), started(bitrateKbps: Int?, contentType: String?), failed(String), ended }

    private let url: URL
    private var session: URLSession!
    private var task: URLSessionDataTask?
    private var metaInt = 0
    private var bytesUntilMeta = 0
    private var metaRemaining = -1
    private var metaBuffer = Data()
    private var handle: FileHandle?
    private(set) var segmentURL: URL?
    private(set) var segmentBytes = 0
    private(set) var ext = "mp3"
    private let lock = NSLock()
    var onEvent: ((Event) -> Void)?

    init(url: URL) {
        self.url = url
        super.init()
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 60 * 60 * 12
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }

    func start() {
        var req = URLRequest(url: url)
        req.setValue("1", forHTTPHeaderField: "Icy-MetaData")
        req.setValue("TravelRadio/1.0", forHTTPHeaderField: "User-Agent")
        task = session.dataTask(with: req)
        task?.resume()
    }

    func stop() {
        task?.cancel()
        session.invalidateAndCancel()
        lock.lock(); try? handle?.close(); handle = nil; lock.unlock()
    }

    /// Begin writing audio into a fresh temp file; returns the previous segment (closed) if any.
    @discardableResult
    func rotateSegment() -> (url: URL, bytes: Int)? {
        lock.lock(); defer { lock.unlock() }
        var previous: (URL, Int)?
        if let u = segmentURL { try? handle?.close(); previous = (u, segmentBytes) }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("cap-\(UUID().uuidString).\(ext)")
        FileManager.default.createFile(atPath: u.path, contents: nil)
        handle = try? FileHandle(forWritingTo: u)
        segmentURL = u
        segmentBytes = 0
        return previous
    }

    // MARK: URLSession

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let http = response as? HTTPURLResponse
        let type = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if type.contains("mpegurl") || type.contains("x-scpls") || type.contains("text/html") {
            onEvent?(.failed("This stream type can't be recorded."))
            completionHandler(.cancel)
            return
        }
        ext = type.contains("aac") || type.contains("aacp") ? "aac" : (type.contains("ogg") ? "ogg" : "mp3")
        metaInt = Int(http?.value(forHTTPHeaderField: "icy-metaint") ?? "") ?? 0
        bytesUntilMeta = metaInt
        let br = Int(http?.value(forHTTPHeaderField: "icy-br")?.split(separator: ",").first ?? "")
        onEvent?(.started(bitrateKbps: br, contentType: type))
        rotateSegment()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard metaInt > 0 else { write(data); return }
        var i = data.startIndex
        while i < data.endIndex {
            if metaRemaining >= 0 {
                if metaRemaining == 0 {
                    // first byte of a metadata block = length / 16
                    let len = Int(data[i]) * 16
                    i += 1
                    if len == 0 { metaRemaining = -1; bytesUntilMeta = metaInt; continue }
                    metaRemaining = len
                    metaBuffer.removeAll(keepingCapacity: true)
                    continue
                }
                let n = min(metaRemaining, data.endIndex - i)
                metaBuffer.append(data[i..<(i + n)])
                i += n
                metaRemaining -= n
                if metaRemaining == 0 {
                    metaRemaining = -1
                    bytesUntilMeta = metaInt
                    handleMeta(metaBuffer)
                }
                continue
            }
            let n = min(bytesUntilMeta, data.endIndex - i)
            write(data[i..<(i + n)])
            i += n
            bytesUntilMeta -= n
            if bytesUntilMeta == 0 { metaRemaining = 0 }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let e = error as? URLError, e.code == .cancelled { onEvent?(.ended); return }
        onEvent?(error.map { .failed($0.localizedDescription) } ?? .ended)
    }

    private func write(_ d: Data) {
        lock.lock(); defer { lock.unlock() }
        handle?.write(d)
        segmentBytes += d.count
    }

    private func handleMeta(_ d: Data) {
        let s = String(decoding: d, as: UTF8.self).replacingOccurrences(of: "\0", with: "")
        guard let r = s.range(of: "StreamTitle='") else { return }
        let rest = s[r.upperBound...]
        let end = rest.range(of: "';")?.lowerBound ?? rest.endIndex
        onEvent?(.title(String(rest[..<end]).trimmingCharacters(in: .whitespaces)))
    }
}

/// Manual "record this station". Everything heard is cut at song/segment boundaries by the smart splitter,
/// labelled, de-duplicated and named; ads and cut-off songs are dropped.
@MainActor
@Observable
final class ClipRecorder {
    static let shared = ClipRecorder()
    private(set) var isRecording = false
    private(set) var startedAt: Date?
    private(set) var lastError: String?
    private(set) var saving = false
    private(set) var pieces: [(String, Bool)] = []
    private(set) var lastSaved: [Recording] = []
    private var listener: StationListener?
    private var segments: [StationListener.Segment] = []
    private var stopTask: Task<Void, Never>?

    var stationName: String? { listener.map { $0.station.friendlyName ?? $0.station.callSign } }

    func start(station: Station, stream: StreamInfo, maxMinutes: Int = 60) async {
        guard !isRecording else { return }
        lastError = nil
        _ = await SpeechLabeler.requestAccess()
        guard let url = await StationListener.resolve(stream) else { lastError = "This station's stream type can't be recorded."; return }
        let l = StationListener(station: station, url: url)
        l.onSegment = { [weak self] seg in self?.segments.append(seg) }
        l.onTitle = { [weak self] t, song in self?.pieces.append((ContentFilter.clean(ICYMeta.parse(t).display), song)) }
        l.onFail = { [weak self] m in self?.lastError = m; self?.cancel() }
        listener = l
        segments = []
        pieces = []
        l.start()
        isRecording = true
        startedAt = Date()
        stopTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(maxMinutes) * 60 * 1_000_000_000)
            if !Task.isCancelled { await self?.stop(name: nil) }
        }
    }

    func cancel() {
        stopTask?.cancel()
        listener?.stop(flush: false)
        segments.forEach { try? FileManager.default.removeItem(at: $0.url) }
        segments = []
        listener = nil
        isRecording = false
        startedAt = nil
    }

    /// Stops, splits, compresses and saves. Returns the saved pieces.
    @discardableResult
    func stop(name: String?, keepSongs: Bool = true) async -> [Recording] {
        stopTask?.cancel()
        guard let l = listener else { return [] }
        isRecording = false
        saving = true
        defer { saving = false; startedAt = nil }
        l.stop(flush: true)
        listener = nil
        let segs = segments
        segments = []
        let group = name?.isEmpty == false ? name! : "\(l.station.callSign) · \(Date().formatted(date: .abbreviated, time: .shortened))"
        var saved = await SmartSplitter.process(segs, station: l.station, options: .init(keepSongs: keepSongs, group: group))
        if saved.isEmpty && segs.allSatisfy({ $0.meta == nil }) {
            // No titles at all: keep it whole rather than lose it.
            var opts = SmartSplitter.Options(group: group); opts.maxNonSongSeconds = .infinity
            saved = await SmartSplitter.process(segs.map { var s = $0; s.partialStart = false; return s }, station: l.station, options: opts)
        }
        lastSaved = saved
        if saved.isEmpty { lastError = "Nothing new to keep — it was all ads, repeats or partial songs." }
        return saved
    }
}

#endif
