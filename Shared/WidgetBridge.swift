import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Writes the widget snapshot to the App Group and asks WidgetKit to redraw.
@MainActor
enum WidgetBridge {
    private static var last: WidgetSnapshot?

    static func start() {
        PlaybackEvents.onChange { WidgetBridge.update() }
        update()
    }

    static func mini(_ st: Station) -> WidgetSnapshot.Mini {
        let color: String
        switch st.band {
        case .fm: color = "orange"
        case .am: color = "teal"
        case .lpfm: color = "pink"
        case .translator: color = "purple"
        case .online: color = "indigo"
        }
        return .init(id: st.id, call: st.callSign, name: st.friendlyName ?? st.displayName, dial: st.dialLabel,
                     band: st.band.shortLabel, frequency: st.frequencyNumber, colorName: color)
    }

    static func current() -> WidgetSnapshot {
        let p = RadioPlayer.shared
        return WidgetSnapshot(favorites: Store.shared.favorites.prefix(8).map(mini),
                              nowPlaying: p.station.map(mini),
                              song: p.nowPlaying,
                              isPlaying: p.isPlaying,
                              sleepEnd: p.sleepEnd)
    }

    static func update() {
        var snap = current()
        // Only redraw when something visible changed (the date always differs).
        var cmp = snap; cmp.updated = .distantPast
        if var old = last { old.updated = .distantPast; if old == cmp { return } }
        snap.updated = Date()
        last = snap
        snap.save()
        #if canImport(WidgetKit) && !os(tvOS)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
