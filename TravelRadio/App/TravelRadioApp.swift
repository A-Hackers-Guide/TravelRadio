import SwiftUI

@main
struct TravelRadioApp: App {
    @State private var store = Store.shared
    @State private var model = StationsModel.shared
    @State private var player = RadioPlayer.shared
    @State private var location = LocationManager.shared
    @State private var playlists = PlaylistStore.shared
    @State private var preview = PreviewPlayer.shared
    @State private var scanner = Scanner.shared
    @State private var alarms = WakeAlarms.shared
    #if !APPSTORE
    @State private var updates = UpdateChecker.shared
    @State private var engine = GeneratorEngine.shared
    @State private var genPlayer = GeneratedStationPlayer.shared
    @State private var recordings = RecordingStore.shared
    @State private var recPlayer = RecordingPlayer.shared
    @State private var clipRecorder = ClipRecorder.shared
    #endif
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            shared(RootView())
                .onAppear(perform: boot)
                .onOpenURL(perform: handle)
                .onContinueUserActivity(Handoff.listeningType) { activity in
                    if let st = Handoff.station(from: activity.userInfo) { RemoteActions.play(st) }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            #if !APPSTORE
            if phase == .active { updates.checkIfDue() }
            engine.evaluate(appActive: phase == .active)
            #endif
        }
        #if os(visionOS)
        WindowGroup("Now Playing", id: VisionWindows.nowPlaying) {
            shared(NowPlayingView())
        }
        .defaultSize(width: 520, height: 760)
        WindowGroup("Station Map", id: VisionWindows.stationMap) {
            shared(StationMapView())
        }
        .defaultSize(width: 1100, height: 760)
        #endif
    }

    /// Everything a window needs from the environment.
    private func shared<V: View>(_ v: V) -> some View {
        var view = AnyView(v
            .environment(store)
            .environment(model)
            .environment(player)
            .environment(location)
            .environment(playlists)
            .environment(preview)
            .environment(scanner)
            .environment(alarms))
        #if !APPSTORE
        view = AnyView(view
            .environment(updates)
            .environment(engine)
            .environment(genPlayer)
            .environment(recordings)
            .environment(recPlayer)
            .environment(clipRecorder))
        #endif
        return view.tint(store.settings.accentColor)
    }

    private func boot() {
        guard !Booted.done else { return }
        Booted.done = true
        player.onPlayStation = { st in if !Scanner.shared.active { Store.shared.noteRecent(st) } }
        location.onSignificantMove = { loc in
            StationsModel.shared.handleMove(loc, settings: Store.shared.settings)
        }
        location.start()
        CloudSync.shared.start()
        ListeningLog.shared.start()
        WidgetBridge.start()
        #if canImport(ActivityKit) && os(iOS) && !targetEnvironment(macCatalyst)
        LiveActivityController.start()
        #endif
        #if canImport(WatchConnectivity) && os(iOS) && !targetEnvironment(macCatalyst)
        PhoneWatchBridge.shared.start()
        #endif
        ListenTogether.shared.start()
        #if !APPSTORE
        updates.checkIfDue()
        #endif
        if store.settings.autoPlayLast, let id = store.lastPlayedID,
           let st = store.favorites.first(where: { $0.id == id }) ?? store.recents.first(where: { $0.id == id }) {
            player.play(st)
        }
    }

    /// travelradio://play?call=WBGO  ·  travelradio://play?id=…  ·  travelradio://toggle  ·  travelradio://scan  ·  travelradio://refresh
    private func handle(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.host {
        case "play":
            if let id = items.first(where: { $0.name == "id" })?.value {
                RemoteActions.play(id: id)
            } else if let call = items.first(where: { $0.name == "call" })?.value?.uppercased(),
               let st = (model.stations + store.favorites).first(where: { $0.callSign.uppercased() == call || $0.baseCall == call }) {
                player.play(st)
            } else {
                RemoteActions.playLastOrFavorite()
            }
        case "toggle":
            RemoteActions.togglePlayPause()
        case "scan":
            Scanner.shared.start(model.stations.sorted { $0.frequency < $1.frequency })
        case "refresh":
            model.refresh(settings: store.settings)
        default: break
        }
    }
}

@MainActor enum Booted { static var done = false }

enum VisionWindows {
    static let nowPlaying = "now-playing"
    static let stationMap = "station-map"
}

#if !APPSTORE
struct WhatsNewItem: Identifiable { let update: UpdateChecker.Update; var id: String { update.version } }
#endif

enum AppTab: Hashable { case nearby, dial, studio, trips, favorites, search }

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(RadioPlayer.self) private var player
    #if !APPSTORE
    @Environment(UpdateChecker.self) private var updates
    #endif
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
            #if APPSTORE
            Tab("Trips", systemImage: "car.rear.road.lane.dashed", value: .trips) {
                NavigationStack {
                    RoutePlannerView()
                        .navigationDestination(for: Station.self) { StationDetailView(station: $0) }
                }
            }
            #else
            Tab("Studio", systemImage: "wand.and.sparkles", value: .studio) {
                StudioView()
            }
            #endif
            Tab("Library", systemImage: "star", value: .favorites) {
                LibraryView()
            }
            Tab(value: .search, role: .search) {
                SearchView()
            }
        }
        #if os(visionOS)
        .ornament(attachmentAnchor: .scene(.bottom), contentAlignment: .top) {
            VisionPlayerOrnament(showPlayer: $showPlayer)
        }
        #else
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            MiniPlayer(showPlayer: $showPlayer)
        }
        #endif
        .sheet(isPresented: $showPlayer) {
            NowPlayingView()
                .presentationDragIndicator(.visible)
        }
        #if !APPSTORE
        .sheet(isPresented: $showUpdate) { UpdateView() }
        .sheet(item: Binding(get: { updates.justUpdated.map { WhatsNewItem(update: $0) } }, set: { if $0 == nil { updates.justUpdated = nil } })) {
            WhatsNewView(update: $0.update)
        }
        .onChange(of: updates.showBanner) { _, show in if show { showUpdate = true } }
        #endif
        .userActivity(Handoff.listeningType, isActive: player.station != nil) { activity in
            guard let st = player.station else { return }
            activity.title = "Listening to \(st.displayName)"
            activity.userInfo = Handoff.userInfo(for: st)
            activity.isEligibleForHandoff = true
        }
        .overlay(alignment: .top) {
            if let notice = model.leftRangeNotice {
                Text(notice)
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .liquidGlass(.regular, in: .capsule)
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
