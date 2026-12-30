import Foundation

/// Keeps favorites and saved places the same on every device signed in to the same iCloud
/// account (iPhone, iPad, Mac, Apple TV, Apple Watch, Vision Pro), using iCloud key-value
/// storage. Nothing goes to any server of ours.
@MainActor
final class CloudSync {
    static let shared = CloudSync()

    private let kvs = NSUbiquitousKeyValueStore.default
    private var applying = false
    private var started = false

    private enum Key {
        static let favorites = "favorites.v1"
        static let places = "places.v1"
        static let favoritesStamp = "favorites.stamp"
    }

    /// Begin listening for changes from other devices and push what this device has.
    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: kvs, queue: .main) { _ in
            Task { @MainActor in CloudSync.shared.pull() }
        }
        kvs.synchronize()
        pull()
    }

    /// Store changed on this device: upload.
    func push(favorites: [Station], places: [SavedPlace]) {
        guard started, !applying else { return }
        // Keep the payload small: stream lists and distances aren't needed to rebuild a favorite.
        let slim = favorites.map { st -> Station in
            var s = st
            s.distanceKm = 0; s.bearing = 0
            return s
        }
        if let d = try? JSONEncoder().encode(slim), d.count < 900_000 { kvs.set(d, forKey: Key.favorites) }
        if let d = try? JSONEncoder().encode(places) { kvs.set(d, forKey: Key.places) }
        kvs.set(Date().timeIntervalSince1970, forKey: Key.favoritesStamp)
    }

    private func pull() {
        let store = Store.shared
        applying = true
        defer { applying = false }
        if let d = kvs.data(forKey: Key.favorites), let remote = try? JSONDecoder().decode([Station].self, from: d) {
            if remote.map(\.id) != store.favorites.map(\.id) {
                // Keep local copies (they may hold fresher stream info), add the rest in the remote order.
                let local = Dictionary(store.favorites.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                store.favorites = remote.map { local[$0.id] ?? $0 }
            }
        }
        if let d = kvs.data(forKey: Key.places), let remote = try? JSONDecoder().decode([SavedPlace].self, from: d),
           remote.map(\.id) != store.places.map(\.id) {
            store.places = remote
        }
    }
}
