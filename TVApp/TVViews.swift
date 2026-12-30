import SwiftUI
import MapKit

enum TVTab: Hashable { case nowPlaying, nearby, genres, favorites, search, settings }

struct TVRootView: View {
    @Environment(RadioPlayer.self) private var player
    @State private var tab: TVTab = .nearby

    var body: some View {
        TabView(selection: $tab) {
            Tab("Now Playing", systemImage: "play.circle", value: .nowPlaying) { TVNowPlaying() }
            Tab("Near You", systemImage: "antenna.radiowaves.left.and.right", value: .nearby) { TVNearby() }
            Tab("Genres", systemImage: "square.grid.2x2", value: .genres) { TVGenres() }
            Tab("Favorites", systemImage: "star", value: .favorites) { TVFavorites() }
            Tab(value: .search, role: .search) { TVSearch() }
            Tab("Settings", systemImage: "gear", value: .settings) { TVSettings() }
        }
        .onChange(of: player.station?.id) { old, new in
            // Starting a station from a list jumps to the big Now Playing screen.
            if new != nil, old != new { tab = .nowPlaying }
        }
        .userActivity(Handoff.listeningType, isActive: player.station != nil) { a in
            guard let st = player.station else { return }
            a.title = "Listening to \(st.displayName)"
            a.userInfo = Handoff.userInfo(for: st)
            a.isEligibleForHandoff = true
        }
    }
}

// MARK: Cards

struct TVStationCard: View {
    var station: Station
    @Environment(RadioPlayer.self) private var player
    @Environment(Store.self) private var store

    var body: some View {
        Button { player.play(station) } label: {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .topTrailing) {
                    TVStationArt(station: station)
                        .frame(width: 300, height: 180)
                    if player.station?.id == station.id && player.isPlaying {
                        Image(systemName: "waveform").font(.title3.weight(.bold)).foregroundStyle(.white)
                            .padding(10).symbolEffect(.variableColor.iterative)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(station.band == .online ? station.displayName : "\(station.dialLabel) · \(station.callSign)")
                        .font(.headline).lineLimit(1)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(width: 300, alignment: .leading)
                .padding([.horizontal, .bottom], 12)
            }
        }
        .buttonStyle(.card)
        .disabled(station.stream == nil && station.streamChecked)
        .contextMenu {
            Button(store.isFavorite(station) ? "Remove Favorite" : "Add to Favorites", systemImage: store.isFavorite(station) ? "star.slash" : "star") {
                store.toggleFavorite(station)
            }
            ForEach(station.hdStreams, id: \.url) { hd in
                Button("Play \(StreamService.hdLabel(hd))") { player.play(station, stream: hd) }
            }
        }
        .accessibilityLabel("\(station.dialLabel), \(station.displayName), \(subtitle)")
    }

    private var subtitle: String {
        if station.band == .online { return station.tags.prefix(2).joined(separator: " · ").capitalized }
        return [station.friendlyName, station.genreGuess, station.location].compactMap { $0 }.prefix(2).joined(separator: " · ")
    }
}

struct TVStationArt: View {
    var station: Station
    var stream: StreamInfo? = nil

    var body: some View {
        ZStack {
            LinearGradient(colors: [station.band.color, station.band.color.opacity(0.45), .black.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 0) {
                Text(station.band == .online ? "WEB" : station.frequencyNumber)
                    .font(.system(size: 64, weight: .heavy)).monospacedDigit().foregroundStyle(.white)
                Text(station.band == .online ? station.displayName : "\(station.band.shortLabel)  \(station.callSign)")
                    .font(.title3.weight(.semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
            }
            .padding()
            if let f = (stream ?? station.stream)?.favicon, let u = URL(string: f) {
                AsyncImage(url: u) { phase in
                    if let img = phase.image {
                        img.resizable().scaledToFit().padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(.white)
                    }
                }
            }
        }
    }
}

struct TVShelf: View {
    var title: String
    var stations: [Station]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.weight(.semibold)).padding(.leading, 8)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 40) {
                    ForEach(stations) { TVStationCard(station: $0) }
                }
                .padding(.vertical, 30).padding(.horizontal, 8)
            }
            .scrollClipDisabled()
        }
    }
}

// MARK: Near you

struct TVNearby: View {
    @Environment(StationsModel.self) private var model
    @Environment(Store.self) private var store
    @State private var choosing = false

    private var playable: [Station] {
        model.filtered(band: .all, query: "", settings: store.settings).filter { $0.stream != nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading) {
                            Text(model.placeName).font(.largeTitle.weight(.bold))
                            Text(summary).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { choosing = true } label: { Label("Change Area", systemImage: "mappin.and.ellipse") }
                        Button { model.refresh(settings: store.settings) } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    }
                    if model.stations.isEmpty && !model.loading {
                        ContentUnavailableView {
                            Label("Pick an area", systemImage: "map")
                        } description: {
                            Text("Apple TV doesn't always know where it is. Choose a city to see the AM and FM stations that broadcast there.")
                        } actions: {
                            Button("Choose a City") { choosing = true }
                        }
                    }
                    if model.loading { ProgressView("Looking up stations…") }
                    let strong = playable.filter { $0.signalBars >= 3 }
                    if !strong.isEmpty { TVShelf(title: "Strongest signals", stations: Array(strong.prefix(20))) }
                    let fm = playable.filter { $0.band.isFMFamily }.sorted { $0.frequency < $1.frequency }
                    if !fm.isEmpty { TVShelf(title: "FM dial", stations: fm) }
                    let am = playable.filter { $0.band == .am }.sorted { $0.frequency < $1.frequency }
                    if !am.isEmpty { TVShelf(title: "AM dial", stations: am) }
                    let hd = playable.filter { !$0.hdStreams.isEmpty }
                    if !hd.isEmpty { TVShelf(title: "With HD channels", stations: hd) }
                    if !model.onlineNearby.isEmpty { TVShelf(title: "Online stations from the area", stations: Array(model.onlineNearby.prefix(30))) }
                }
                .padding(.horizontal, 40)
            }
            .sheet(isPresented: $choosing) { TVAreaPicker() }
        }
    }

    private var summary: String {
        if model.matchingStreams { return "\(model.stations.count) stations · finding streams…" }
        return "\(model.stations.count) stations on the air · \(model.streamCount) you can play here"
    }
}

struct TVAreaPicker: View {
    @Environment(StationsModel.self) private var model
    @Environment(Store.self) private var store
    @Environment(LocationManager.self) private var location
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [MKMapItem] = []

    static let cities = ["New York, NY", "Los Angeles, CA", "Chicago, IL", "Houston, TX", "Nashville, TN", "Denver, CO",
                         "Seattle, WA", "Atlanta, GA", "Miami, FL", "Phoenix, AZ", "Boston, MA", "New Orleans, LA"]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { TVArea.saved = nil; location.startOneShot(); model.explore(nil, settings: store.settings); dismiss() } label: {
                        Label("Use this Apple TV's location", systemImage: "location.fill")
                    }
                }
                if !results.isEmpty {
                    Section("Results") {
                        ForEach(results, id: \.self) { item in
                            Button(item.name ?? "Place") { pick(item.name ?? "Place", item.location.coordinate) }
                        }
                    }
                }
                Section("Popular") {
                    ForEach(Self.cities, id: \.self) { c in
                        Button(c) { Task { await search(c, pickFirst: true) } }
                    }
                }
            }
            .navigationTitle("Choose an Area")
            .searchable(text: $query, prompt: "City or ZIP code")
            .onSubmit(of: .search) { Task { await search(query, pickFirst: false) } }
        }
    }

    private func search(_ q: String, pickFirst: Bool) async {
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        req.resultTypes = .address
        let items = (try? await MKLocalSearch(request: req).start().mapItems) ?? []
        if pickFirst, let first = items.first { pick(q, first.location.coordinate) } else { results = items }
    }

    private func pick(_ name: String, _ c: CLLocationCoordinate2D) {
        let place = SavedPlace(name: name, latitude: c.latitude, longitude: c.longitude)
        TVArea.saved = place
        model.explore(place, settings: store.settings)
        dismiss()
    }
}

// MARK: Genres

struct TVGenres: View {
    @Environment(StationsModel.self) private var model
    @State private var online: [String: [Station]] = [:]

    static let genres = ["News", "Country", "Rock", "Pop", "Jazz", "Classical", "Christian", "Oldies", "Hip Hop", "Electronic", "Christmas", "Sports"]

    private var local: [(String, [Station])] {
        let g = Dictionary(grouping: model.stations.filter { $0.stream != nil }) { $0.genreGuess ?? "" }
        return g.filter { !$0.key.isEmpty }.map { ($0.key, $0.value.sorted { $0.signalQuality > $1.signalQuality }) }.sorted { $0.1.count > $1.1.count }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(local, id: \.0) { genre, list in TVShelf(title: "\(genre) near \(model.placeName)", stations: list) }
                    ForEach(Self.genres, id: \.self) { g in
                        if let list = online[g], !list.isEmpty { TVShelf(title: "\(g) streams", stations: list) }
                    }
                }
                .padding(.horizontal, 40)
            }
            .task {
                let cc = Locale.current.region?.identifier ?? "US"
                for g in Self.genres where online[g] == nil {
                    let list = await StreamService.shared.topStations(country: cc, tag: g.lowercased(), limit: 20)
                    online[g] = list.map { Station.online(from: $0.stream, country: $0.countrycode ?? "", state: $0.state ?? "") }
                }
            }
        }
    }
}

// MARK: Favorites

struct TVFavorites: View {
    @Environment(Store.self) private var store

    var body: some View {
        NavigationStack {
            ScrollView {
                if store.favorites.isEmpty {
                    ContentUnavailableView("No favorites yet", systemImage: "star",
                                           description: Text("Press and hold a station to add it. Favorites from your iPhone, iPad and Mac appear here through iCloud."))
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 40)], spacing: 50) {
                    ForEach(store.favorites) { TVStationCard(station: $0) }
                }
                .padding(40)
                if !store.recents.isEmpty {
                    TVShelf(title: "Recently played", stations: Array(store.recents.prefix(20))).padding(.horizontal, 40)
                }
            }
        }
    }
}

// MARK: Search

struct TVSearch: View {
    @State private var text = ""
    @State private var results: [Station] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 40)], spacing: 50) {
                    ForEach(results) { TVStationCard(station: $0) }
                }
                .padding(40)
            }
            .searchable(text: $text, prompt: "Station name, call sign or genre")
            .task(id: text) {
                do { try await Task.sleep(nanoseconds: 500_000_000) } catch { return }
                let q = text.trimmingCharacters(in: .whitespaces)
                guard q.count >= 2 else { results = []; return }
                let local = StationsModel.shared.filtered(band: .all, query: q, settings: Store.shared.settings).filter { $0.stream != nil }
                let online = (try? await StreamService.shared.search(name: q, limit: 40)) ?? []
                results = local + online.map { Station.online(from: $0.stream, country: $0.countrycode ?? "", state: $0.state ?? "") }
            }
        }
    }
}

// MARK: Now playing

struct TVNowPlaying: View {
    @Environment(RadioPlayer.self) private var player
    @Environment(Store.self) private var store
    @State private var together = ListenTogether.shared

    var body: some View {
        ZStack {
            if let st = player.station {
                background(st)
                HStack(spacing: 80) {
                    art(st).frame(width: 560, height: 560).clipShape(.rect(cornerRadius: 40)).shadow(radius: 40)
                    VStack(alignment: .leading, spacing: 18) {
                        Text(st.band == .online ? "ONLINE" : "\(st.dialLabel)  ·  \(st.callSign)")
                            .font(.headline).foregroundStyle(.secondary)
                        Text(player.songInfo?.title ?? player.nowPlaying ?? player.title)
                            .font(.system(size: 64, weight: .bold)).lineLimit(3)
                            .contentTransition(.opacity)
                        if let a = player.songInfo?.artist, !a.isEmpty { Text(a).font(.title2) }
                        Text(player.title + (st.location.isEmpty ? "" : " · \(st.location)")).font(.title3).foregroundStyle(.secondary)
                        if case .failed(let msg) = player.state { Text(msg).foregroundStyle(.orange) }
                        HStack(spacing: 30) {
                            Button { RemoteActions.previousFavorite() } label: { Image(systemName: "backward.fill") }
                                .accessibilityLabel("Previous favorite")
                            Button { player.togglePlayPause() } label: {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").frame(width: 60)
                            }
                            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                            Button { RemoteActions.nextFavorite() } label: { Image(systemName: "forward.fill") }
                                .accessibilityLabel("Next favorite")
                            Button { store.toggleFavorite(st) } label: { Image(systemName: store.isFavorite(st) ? "star.fill" : "star") }
                                .accessibilityLabel(store.isFavorite(st) ? "Remove favorite" : "Add favorite")
                            Button { if together.active { together.leave() } else { Task { await together.share(st) } } } label: {
                                Image(systemName: together.active ? "shareplay.slash" : "shareplay")
                            }
                            .accessibilityLabel("Listen together with SharePlay")
                            Menu {
                                if player.sleepEnd != nil { Button("Cancel sleep timer", role: .destructive) { player.setSleep(minutes: nil) } }
                                ForEach([15, 30, 60, 90, 120], id: \.self) { m in Button("\(m) minutes") { player.setSleep(minutes: m) } }
                            } label: { Image(systemName: player.sleepEnd == nil ? "moon.zzz" : "moon.zzz.fill") }
                            .accessibilityLabel("Sleep timer")
                        }
                        .font(.title2)
                        .padding(.top, 20)
                        if let end = player.sleepEnd { Label { Text(end, style: .timer) } icon: { Image(systemName: "moon.zzz.fill") } }
                        if !st.hdStreams.isEmpty {
                            ScrollView(.horizontal) {
                                HStack {
                                    Button("Main") { player.play(st, stream: st.stream) }
                                    ForEach(st.hdStreams, id: \.url) { hd in Button(StreamService.hdLabel(hd)) { player.play(st, stream: hd) } }
                                }
                                .padding(.vertical, 20)
                            }
                            .scrollClipDisabled()
                        }
                    }
                    .frame(maxWidth: 900, alignment: .leading)
                }
                .padding(80)
            } else {
                ContentUnavailableView("Nothing playing", systemImage: "radio", description: Text("Pick a station from Near You, Genres or Favorites."))
            }
        }
        .animation(.easeInOut(duration: 0.8), value: player.songInfo)
    }

    @ViewBuilder private func art(_ st: Station) -> some View {
        if store.settings.albumArt, let img = player.songArtwork {
            Image(uiImage: img).resizable().scaledToFill()
        } else {
            TVStationArt(station: st, stream: player.stream)
        }
    }

    @ViewBuilder private func background(_ st: Station) -> some View {
        ZStack {
            LinearGradient(colors: [st.band.color.opacity(0.6), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
            if store.settings.albumArt, let img = player.songArtwork {
                Image(uiImage: img).resizable().scaledToFill().blur(radius: 60).opacity(0.6)
            }
            Color.black.opacity(0.3)
        }
        .ignoresSafeArea()
    }
}

// MARK: Settings

struct TVSettings: View {
    @Environment(Store.self) private var store
    @Environment(StationsModel.self) private var model

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section("Stations") {
                    Picker("Search radius", selection: $store.settings.radiusKm) {
                        ForEach([60.0, 120, 200, 300], id: \.self) { Text(store.settings.units.format(km: $0)).tag($0) }
                    }
                    Toggle("Low-power FM", isOn: $store.settings.includeLowPower)
                    Toggle("FM translators", isOn: $store.settings.includeTranslators)
                    Toggle("Online stations from the area", isOn: $store.settings.showOnlineNearby)
                    Button("Reload stations") { model.refresh(settings: store.settings) }
                }
                Section("Display") {
                    Picker("Units", selection: $store.settings.units) {
                        Text("Miles").tag(Units.miles)
                        Text("Kilometers").tag(Units.kilometers)
                    }
                    Toggle("Album art", isOn: $store.settings.albumArt)
                }
                Section("Family filter") {
                    Picker("Filter mode", selection: $store.settings.filterLevel) {
                        ForEach(FilterLevel.allCases) { Text($0.title).tag($0) }
                    }
                }
                Section("About") {
                    LabeledContent("Version", value: AppInfo.versionString)
                    LabeledContent("Support", value: "a-hackers-guide.github.io/apps/travelradio")
                    LabeledContent("Privacy policy", value: "a-hackers-guide.github.io/apps/travelradio/privacy.html")
                    Text("Station facts come from the FCC's public database. Streams come from the community directory at radio-browser.info. Favorites sync with your other devices through iCloud.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
