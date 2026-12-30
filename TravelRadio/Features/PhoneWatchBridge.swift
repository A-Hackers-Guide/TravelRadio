#if canImport(WatchConnectivity) && os(iOS) && !targetEnvironment(macCatalyst)
import Foundation
import WatchConnectivity

/// iPhone side of the watch link: sends what's playing, favorites and nearby stations to
/// the watch, and runs the watch's remote-control commands.
@MainActor
final class PhoneWatchBridge: NSObject, WCSessionDelegate {
    static let shared = PhoneWatchBridge()
    private var lastSent: RemoteState?

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        PlaybackEvents.onChange { PhoneWatchBridge.shared.push() }
    }

    static func state() -> RemoteState {
        let p = RadioPlayer.shared, m = StationsModel.shared
        let nearby = m.stations.filter { $0.stream != nil && $0.signalBars > 0 }
            .sorted { ($0.signalQuality, -$0.distanceKm) > ($1.signalQuality, -$1.distanceKm) }
            .prefix(25).map(\.slim)
        return RemoteState(station: p.station?.slim, song: p.nowPlaying, isPlaying: p.state == .playing,
                           isLoading: p.state == .loading, sleepEnd: p.sleepEnd,
                           favorites: Store.shared.favorites.prefix(30).map(\.slim),
                           nearby: Array(nearby), place: m.placeName)
    }

    func push() {
        let s = WCSession.default
        guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled else { return }
        var state = Self.state()
        var cmp = state; cmp.sent = .distantPast
        if var old = lastSent { old.sent = .distantPast; if old == cmp { return } }
        state.sent = Date()
        lastSent = state
        guard let d = try? JSONEncoder().encode(state) else { return }
        try? s.updateApplicationContext([RemoteState.contextKey: d])
        if s.isReachable { s.sendMessage([RemoteState.contextKey: d], replyHandler: nil, errorHandler: nil) }
    }

    static func run(_ m: RemoteMessage) {
        let p = RadioPlayer.shared
        switch m.command {
        case .toggle: RemoteActions.togglePlayPause()
        case .next: RemoteActions.nextFavorite()
        case .previous: RemoteActions.previousFavorite()
        case .stop: p.stop()
        case .play:
            if let st = m.station { RemoteActions.play(st) } else if let id = m.stationID { RemoteActions.play(id: id) }
        case .nearest: if let st = RemoteActions.strongestNearby() { RemoteActions.play(st) }
        case .sleep: p.setSleep(minutes: m.minutes)
        case .volumeUp: p.volume = min(1, p.volume + 0.1)
        case .volumeDown: p.volume = max(0, p.volume - 0.1)
        case .requestState: break
        }
    }

    // MARK: WCSessionDelegate

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in PhoneWatchBridge.shared.lastSent = nil; PhoneWatchBridge.shared.push() }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let m = RemoteMessage(message)
        Task { @MainActor in
            if let m { PhoneWatchBridge.run(m) }
            // Give the player a moment so the reply shows the new state.
            try? await Task.sleep(nanoseconds: 400_000_000)
            let d = (try? JSONEncoder().encode(PhoneWatchBridge.state())) ?? Data()
            replyHandler([RemoteState.contextKey: d])
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let m = RemoteMessage(message)
        Task { @MainActor in if let m { PhoneWatchBridge.run(m) } }
    }
}
#endif
