import Foundation

/// Commands that arrive from outside the app's own screens: widgets, controls, the Live
/// Activity, the watch, Siri, deep links and Handoff.
@MainActor
enum RemoteActions {
    static func station(id: String) -> Station? {
        let s = Store.shared, m = StationsModel.shared
        return (s.favorites + s.recents + m.stations + m.onlineNearby).first { $0.id == id }
    }

    static func play(id: String) {
        guard let st = station(id: id) else { playLastOrFavorite(); return }
        Scanner.shared.hold()
        RadioPlayer.shared.play(st)
    }

    static func play(_ st: Station) {
        Scanner.shared.hold()
        RadioPlayer.shared.play(st)
    }

    static func playLastOrFavorite() {
        let s = Store.shared
        let last = s.lastPlayedID.flatMap { id in (s.recents + s.favorites).first { $0.id == id } }
        if let st = last ?? s.favorites.first ?? s.recents.first { RadioPlayer.shared.play(st) }
    }

    static func togglePlayPause() {
        let p = RadioPlayer.shared
        if p.station == nil { playLastOrFavorite() } else { p.togglePlayPause() }
    }

    static func nextFavorite() {
        let favs = Store.shared.favorites.filter { $0.stream != nil }
        guard !favs.isEmpty else { return }
        let i = favs.firstIndex { $0.id == RadioPlayer.shared.station?.id } ?? -1
        RadioPlayer.shared.play(favs[(i + 1) % favs.count])
    }

    static func previousFavorite() {
        let favs = Store.shared.favorites.filter { $0.stream != nil }
        guard !favs.isEmpty else { return }
        let i = favs.firstIndex { $0.id == RadioPlayer.shared.station?.id } ?? 0
        RadioPlayer.shared.play(favs[(i - 1 + favs.count) % favs.count])
    }

    /// The strongest nearby over-the-air station that also streams.
    static func strongestNearby(genre: String? = nil) -> Station? {
        var list = StationsModel.shared.stations.filter { $0.stream != nil && $0.signalBars > 0 }
        if let g = genre?.lowercased(), !g.isEmpty {
            list = list.filter { ($0.genreGuess?.lowercased().contains(g) ?? false) || $0.tags.contains { $0.lowercased().contains(g) } }
        }
        return list.max { ($0.signalQuality, -$0.distanceKm) < ($1.signalQuality, -$1.distanceKm) }
    }
}
