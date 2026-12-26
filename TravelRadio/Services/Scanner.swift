import Foundation
import Observation

/// Car-radio style SCAN: plays each station for a few seconds, then moves on until you tap "Stop here".
@MainActor
@Observable
final class Scanner {
    static let shared = Scanner()

    private(set) var active = false
    private(set) var current: Station?
    private(set) var position = 0
    private(set) var total = 0
    private(set) var dwellStart: Date?
    private(set) var dwellEnd: Date?
    private(set) var skippedDead = 0
    var dwell: Double = 8

    private var list: [Station] = []
    private var task: Task<Void, Never>?

    /// Start scanning upward from the station that is playing now (or from the first one).
    func start(_ stations: [Station], dwell seconds: Double? = nil) {
        var seen = Set<String>()
        list = stations.filter { $0.stream != nil && seen.insert($0.id).inserted }
        guard !list.isEmpty else { return }
        if let s = seconds { dwell = s }
        total = list.count
        skippedDead = 0
        let playing = RadioPlayer.shared.station?.id
        position = ((list.firstIndex { $0.id == playing } ?? -1) + 1) % list.count
        active = true
        tune()
    }

    /// Keep the current station and stop scanning.
    func hold() {
        task?.cancel()
        active = false
        dwellStart = nil; dwellEnd = nil
    }

    /// Stop scanning and stop the radio.
    func cancel() {
        hold()
        RadioPlayer.shared.stop()
    }

    func skip() {
        guard active else { return }
        advance()
    }

    private func advance() {
        position = (position + 1) % max(1, list.count)
        tune()
    }

    private func tune() {
        task?.cancel()
        guard active, list.indices.contains(position) else { return }
        let st = list[position]
        current = st
        dwellStart = nil; dwellEnd = nil
        let player = RadioPlayer.shared
        player.play(st)
        task = Task { [weak self] in
            // Give the stream up to 10 s to start; dead streams are skipped right away.
            var waited = 0.0
            while waited < 10, !Task.isCancelled {
                if player.state == .playing { break }
                if case .failed = player.state { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
                waited += 0.25
            }
            guard let self, !Task.isCancelled, self.active else { return }
            guard player.station?.id == st.id else { self.hold(); return } // user picked something else
            if player.state != .playing {
                self.skippedDead += 1
                if self.skippedDead >= self.list.count { self.hold(); return }
                self.advance()
                return
            }
            self.skippedDead = 0
            let start = Date()
            self.dwellStart = start
            self.dwellEnd = start.addingTimeInterval(self.dwell)
            try? await Task.sleep(nanoseconds: UInt64(self.dwell * 1_000_000_000))
            guard !Task.isCancelled, self.active else { return }
            guard player.station?.id == st.id else { self.hold(); return }
            self.advance()
        }
    }
}
