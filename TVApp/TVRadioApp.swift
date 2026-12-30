import SwiftUI

@main
struct TVRadioApp: App {
    @State private var store = Store.shared
    @State private var model = StationsModel.shared
    @State private var player = RadioPlayer.shared
    @State private var location = LocationManager.shared

    var body: some Scene {
        WindowGroup {
            TVRootView()
                .environment(store)
                .environment(model)
                .environment(player)
                .environment(location)
                .tint(store.settings.accentColor)
                .onAppear {
                    guard !Booted.done else { return }
                    Booted.done = true
                    player.onPlayStation = { st in Store.shared.noteRecent(st) }
                    location.onSignificantMove = { loc in StationsModel.shared.handleMove(loc, settings: Store.shared.settings) }
                    CloudSync.shared.start()
                    ListeningLog.shared.start()
                    ListenTogether.shared.start()
                    if let p = TVArea.saved {
                        model.explore(p, settings: store.settings)
                    } else {
                        location.start()
                    }
                }
                .onContinueUserActivity(Handoff.listeningType) { a in
                    if let st = Handoff.station(from: a.userInfo) { RemoteActions.play(st) }
                }
                .onOpenURL { url in
                    let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value
                    if url.host == "play" { if let id { RemoteActions.play(id: id) } else { RemoteActions.playLastOrFavorite() } }
                }
        }
    }
}

@MainActor enum Booted { static var done = false }

/// The area this Apple TV shows stations for, when the user picked one (Apple TV has no GPS).
enum TVArea {
    private static let key = "tvArea"
    static var saved: SavedPlace? {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(SavedPlace.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }
    }
}
