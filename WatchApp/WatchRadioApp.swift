import SwiftUI

@main
struct WatchRadioApp: App {
    @State private var store = Store.shared
    @State private var model = StationsModel.shared
    @State private var player = RadioPlayer.shared
    @State private var location = LocationManager.shared
    @State private var bridge = WatchBridge.shared

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(store)
                .environment(model)
                .environment(player)
                .environment(location)
                .environment(bridge)
                .tint(store.settings.accentColor)
                .onAppear {
                    guard !Booted.done else { return }
                    Booted.done = true
                    player.onPlayStation = { st in Store.shared.noteRecent(st) }
                    location.onSignificantMove = { loc in StationsModel.shared.handleMove(loc, settings: Store.shared.settings) }
                    CloudSync.shared.start()
                    ListeningLog.shared.start()
                    WidgetBridge.start()
                    bridge.start()
                }
                .onOpenURL { url in
                    let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value
                    switch url.host {
                    case "play": if let id { RemoteActions.play(id: id) } else { RemoteActions.playLastOrFavorite() }
                    case "toggle": RemoteActions.togglePlayPause()
                    default: break
                    }
                }
        }
    }
}

@MainActor enum Booted { static var done = false }
