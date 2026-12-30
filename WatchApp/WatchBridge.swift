import Foundation
import Observation
import WatchConnectivity

/// Watch side of the iPhone link: receives what the iPhone is playing (plus its favorites
/// and nearby stations) and sends remote-control commands back.
@MainActor
@Observable
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()

    private(set) var remote: RemoteState?
    private(set) var reachable = false
    private(set) var sending = false

    var phoneNearby: [Station] { remote?.nearby ?? [] }

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ m: RemoteMessage) {
        let s = WCSession.default
        guard s.activationState == .activated, s.isReachable else { reachable = false; return }
        sending = true
        s.sendMessage(m.dictionary, replyHandler: { reply in
            let state = (reply[RemoteState.contextKey] as? Data).flatMap { try? JSONDecoder().decode(RemoteState.self, from: $0) }
            Task { @MainActor in WatchBridge.shared.sending = false; if let state { WatchBridge.shared.apply(state) } }
        }, errorHandler: { _ in
            Task { @MainActor in WatchBridge.shared.sending = false }
        })
    }

    private func apply(_ s: RemoteState) {
        remote = s
        // Favorites from the iPhone fill in any the watch doesn't have yet (iCloud also syncs them).
        let store = Store.shared
        let known = Set(store.favorites.map(\.id))
        let missing = s.favorites.filter { !known.contains($0.id) }
        if !missing.isEmpty { store.favorites += missing }
    }

    private func decode(_ dict: [String: Any]) -> RemoteState? {
        (dict[RemoteState.contextKey] as? Data).flatMap { try? JSONDecoder().decode(RemoteState.self, from: $0) }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let ctx = session.receivedApplicationContext
        let reach = session.isReachable
        Task { @MainActor in
            WatchBridge.shared.reachable = reach
            if let s = WatchBridge.shared.decode(ctx) { WatchBridge.shared.apply(s) }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reach = session.isReachable
        Task { @MainActor in
            WatchBridge.shared.reachable = reach
            if reach { WatchBridge.shared.send(RemoteMessage(.requestState)) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let data = applicationContext[RemoteState.contextKey] as? Data
        Task { @MainActor in
            if let d = data, let s = try? JSONDecoder().decode(RemoteState.self, from: d) { WatchBridge.shared.apply(s) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let data = message[RemoteState.contextKey] as? Data
        Task { @MainActor in
            if let d = data, let s = try? JSONDecoder().decode(RemoteState.self, from: d) { WatchBridge.shared.apply(s) }
        }
    }
}
