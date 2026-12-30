import Foundation

/// One place where playback news fans out to the features that care about it: listening
/// history, widgets, the Live Activity, the watch, Handoff and SharePlay.
@MainActor
enum PlaybackEvents {
    private static var startHandlers: [(Station, StreamInfo) -> Void] = []
    private static var changeHandlers: [() -> Void] = []
    private static var pending: Task<Void, Never>?

    /// Called when a station starts (before audio arrives).
    static func onStationStarted(_ handler: @escaping (Station, StreamInfo) -> Void) { startHandlers.append(handler) }

    /// Called (coalesced, at most a few times a second) when anything about playback changes.
    static func onChange(_ handler: @escaping () -> Void) { changeHandlers.append(handler) }

    static func stationStarted(_ st: Station, stream: StreamInfo) {
        for h in startHandlers { h(st, stream) }
        changed()
    }

    static func changed() {
        guard pending == nil else { return }
        pending = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            pending = nil
            for h in changeHandlers { h() }
        }
    }
}
