import SwiftUI

@main
struct TravelRadioApp: App {
    @State private var store = Store.shared
    @State private var model = StationsModel.shared
    @State private var player = RadioPlayer.shared
    @State private var location = LocationManager.shared
    @State private var updates = UpdateChecker.shared
    @State private var playlists = PlaylistStore.shared
    @State private var preview = PreviewPlayer.shared
    @State private var engine = GeneratorEngine.shared
    @State private var genPlayer = GeneratedStationPlayer.shared
    @State private var recordings = RecordingStore.shared
    @State private var recPlayer = RecordingPlayer.shared
    @State private var clipRecorder = ClipRecorder.shared
    @State private var scanner = Scanner.shared
    @State private var alarms = WakeAlarms.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(model)
                .environment(player)
                .environment(location)
                .environment(updates)
                .environment(playlists)
                .environment(preview)
                .environment(engine)
                .environment(genPlayer)
                .environment(recordings)
                .environment(recPlayer)
                .environment(clipRecorder)
                .environment(scanner)
                .environment(alarms)
                .tint(store.settings.accentColor)
                .onAppear(perform: boot)
                .onOpenURL(perform: handle)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { updates.checkIfDue() }
            engine.evaluate(appActive: phase == .active)
        }
    }

    private func boot() {
        player.onPlayStation = { st in if !Scanner.shared.active { Store.shared.noteRecent(st) } }
        location.onSignificantMove = { loc in
            StationsModel.shared.handleMove(loc, settings: Store.shared.settings)
        }
        location.start()
        updates.checkIfDue()
        if store.settings.autoPlayLast, let id = store.lastPlayedID,
           let st = store.favorites.first(where: { $0.id == id }) ?? store.recents.first(where: { $0.id == id }) {
            player.play(st)
        }
    }

    /// travelradio://play?call=WBGO  ·  travelradio://refresh
    private func handle(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.host {
        case "play":
            if let call = items.first(where: { $0.name == "call" })?.value?.uppercased(),
               let st = (model.stations + store.favorites).first(where: { $0.callSign.uppercased() == call || $0.baseCall == call }) {
                player.play(st)
            }
        case "scan":
            Scanner.shared.start(model.stations.sorted { $0.frequency < $1.frequency })
        case "refresh":
            model.refresh(settings: store.settings)
        default: break
        }
    }
}

struct WhatsNewItem: Identifiable { let update: UpdateChecker.Update; var id: String { update.version } }

enum AppTab: Hashable { case nearby, dial, studio, favorites, search }

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(RadioPlayer.self) private var player
    @Environment(UpdateChecker.self) private var updates
    @Environment(StationsModel.self) private var model
    @State private var tab: AppTab = .nearby
    @State private var showPlayer = false
    @State private var showUpdate = false

    var body: some View {
        TabView(selection: $tab) {
            Tab("Nearby", systemImage: "antenna.radiowaves.left.and.right", value: .nearby) {
                NearbyView()
            }
            Tab("Dial", systemImage: "dial.medium", value: .dial) {
                DialView()
            }
            Tab("Studio", systemImage: "wand.and.sparkles", value: .studio) {
                StudioView()
            }
            Tab("Library", systemImage: "star", value: .favorites) {
                LibraryView()
            }
            Tab(value: .search, role: .search) {
                SearchView()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            MiniPlayer(showPlayer: $showPlayer)
        }
        .sheet(isPresented: $showPlayer) {
            NowPlayingView()
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showUpdate) { UpdateView() }
        .sheet(item: Binding(get: { updates.justUpdated.map { WhatsNewItem(update: $0) } }, set: { if $0 == nil { updates.justUpdated = nil } })) {
            WhatsNewView(update: $0.update)
        }
        .onChange(of: updates.showBanner) { _, show in if show { showUpdate = true } }
        .overlay(alignment: .top) {
            if let notice = model.leftRangeNotice {
                Text(notice)
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.top, 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task {
                        try? await Task.sleep(nanoseconds: 6_000_000_000)
                        withAnimation { model.leftRangeNotice = nil }
                    }
                    .onTapGesture { withAnimation { model.leftRangeNotice = nil } }
            }
        }
        .animation(.spring, value: model.leftRangeNotice)
    }
}
