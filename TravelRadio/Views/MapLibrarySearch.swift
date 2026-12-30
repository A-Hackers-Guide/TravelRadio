import SwiftUI
import MapKit

struct StationMapView: View {
    @Environment(StationsModel.self) private var model
    @Environment(Store.self) private var store
    @State private var selection: Station?
    @State private var showCoverage = false
    @State private var band: BandFilter = .all
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)

    var shown: [Station] { model.filtered(band: band, query: "", settings: store.settings) }

    var body: some View {
        NavigationStack {
            Map(position: $camera, selection: Binding(get: { selection?.id }, set: { id in selection = shown.first { $0.id == id } })) {
                UserAnnotation()
                if let c = model.customPlace {
                    Marker(c.name, systemImage: "mappin", coordinate: c.coordinate).tint(.red)
                }
                ForEach(shown) { st in
                    Annotation(st.callSign, coordinate: st.coordinate) {
                        VStack(spacing: 1) {
                            Text(st.frequencyNumber)
                                .font(.caption2.weight(.heavy).monospacedDigit())
                                .padding(.horizontal, 5).padding(.vertical, 3)
                                .background(st.band.color.gradient, in: .capsule)
                                .foregroundStyle(.white)
                                .overlay(Capsule().stroke(.white.opacity(selection?.id == st.id ? 1 : 0.3), lineWidth: selection?.id == st.id ? 2 : 1))
                                .scaleEffect(selection?.id == st.id ? 1.3 : 1)
                                .animation(.spring, value: selection?.id)
                        }
                    }
                    .tag(st.id)
                    if showCoverage {
                        MapCircle(center: st.coordinate, radius: st.estimatedRangeKm * 1000)
                            .foregroundStyle(st.band.color.opacity(0.05))
                            .stroke(st.band.color.opacity(0.3), lineWidth: 0.5)
                    }
                }
            }
            .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
            .mapControls { MapUserLocationButton(); MapCompass(); MapScaleView() }
            .safeAreaInset(edge: .top) {
                HStack {
                    Picker("Band", selection: $band) {
                        ForEach(BandFilter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle(isOn: $showCoverage) { Image(systemName: "circle.dashed") }
                        .toggleStyle(.button).buttonStyle(.liquidGlass)
                }
                .padding(8)
                .liquidGlass(.regular, in: .capsule)
                .padding(.horizontal)
            }
            .safeAreaInset(edge: .bottom) {
                if let st = selection {
                    NavigationLink(value: st) { StationRow(station: st) }
                        .buttonStyle(.plain)
                        .padding(12)
                        .liquidGlass(.regular, in: .rect(cornerRadius: 22))
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring, value: selection?.id)
            .navigationDestination(for: Station.self) { StationDetailView(station: $0) }
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

struct LibraryView: View {
    @Environment(Store.self) private var store
    @Environment(RadioPlayer.self) private var player
    @State private var showWrapped = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { showWrapped = true } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "sparkles").font(.title)
                                .symbolEffect(.wiggle, options: .repeat(.periodic(delay: 3)))
                            VStack(alignment: .leading) {
                                Text("Your \(String(Calendar.current.component(.year, from: Date()))) Radio Wrapped").font(.headline)
                                Text("Top stations, songs, genres and places").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(
                        LinearGradient(colors: [.pink.opacity(0.35), .purple.opacity(0.35), .orange.opacity(0.3)], startPoint: .leading, endPoint: .trailing)
                    )
                }
                Section {
                    NavigationLink { RoutePlannerView() } label: {
                        Label("Road Trip planner", systemImage: "car.rear.road.lane.dashed")
                    }
                    NavigationLink { DiscoverView() } label: {
                        Label("Discover by genre", systemImage: "sparkle.magnifyingglass")
                    }
                    NavigationLink { HistoryView() } label: {
                        Label("Listening history", systemImage: "clock.arrow.circlepath")
                    }
                    NavigationLink { TVListView() } label: {
                        Label("Over-the-air TV", systemImage: "tv.and.mediabox")
                    }
                    if WakeAlarms.supported {
                        NavigationLink { WakeAlarmsView() } label: {
                            Label("Wake to Radio", systemImage: "alarm.waves.left.and.right")
                        }
                    }
                }
                PlaylistsSection()
                Section("Favorites") {
                    if store.favorites.isEmpty {
                        Text("Tap ☆ on any station to keep it here. Favorites travel with you, even far outside their broadcast area.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(store.favorites) { st in
                        NavigationLink(value: st) { StationRow(station: st, showDistance: false) }
                    }
                    .onMove { store.favorites.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { store.favorites.remove(atOffsets: $0) }
                }
                if !store.recents.isEmpty {
                    Section("Recently played") {
                        ForEach(store.recents.prefix(15)) { st in
                            NavigationLink(value: st) { StationRow(station: st, showDistance: false) }
                        }
                    }
                }
                if !player.songHistory.isEmpty {
                    Section {
                        ForEach(player.songHistory.prefix(80)) { s in
                            if let info = s.info {
                                SongRow(song: info, subtitle: "\(s.station) · \(s.date.formatted(date: .omitted, time: .shortened))")
                                    .contextMenu {
                                        AddToPlaylistMenu(song: info) { Label("Add to playlist", systemImage: "text.badge.plus") }
                                        ShareLink(item: "\(info.artist) - \(info.title)")
                                    }
                            } else {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(s.title).font(.subheadline).lineLimit(2)
                                    Text("\(s.station) · \(s.date.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let u = URL(string: "https://music.apple.com/search?term=\(s.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")") {
                                    Link(destination: u) { Image(systemName: "music.note.list") }
                                }
                            }
                            .contextMenu {
                                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = s.title }
                                ShareLink(item: s.title)
                            }
                            }
                        }
                    } header: {
                        HStack {
                            Text("Songs heard")
                            Spacer()
                            Button("Clear") { player.clearHistory() }.font(.caption)
                        }
                    }
                }
            }
            .navigationTitle("Library")
            .navigationDestination(for: Station.self) { StationDetailView(station: $0) }
            .toolbar { if !store.favorites.isEmpty { EditButton() } }
            .fullScreenCover(isPresented: $showWrapped) { WrappedView() }
            .onAppear { if player.station == nil || player.queue.isEmpty { player.queue = store.favorites } }
        }
    }
}

struct SearchView: View {
    @Environment(Store.self) private var store
    @State private var text = ""
    @State private var fccResults: [Station] = []
    @State private var onlineResults: [Station] = []
    @State private var searching = false
    @State private var genre: String?
    @State private var genreResults: [Station] = []

    static let genres: [(String, String, Color)] = [
        ("News", "newspaper", .blue), ("Talk", "mic", .indigo), ("Sports", "sportscourt", .green), ("Country", "guitars", .brown),
        ("Rock", "bolt", .red), ("Pop", "sparkles", .pink), ("Hip Hop", "headphones", .purple), ("Jazz", "music.quarternote.3", .orange),
        ("Classical", "pianokeys", .teal), ("Christian", "cross", .cyan), ("Christmas", "snowflake", .mint), ("Oldies", "record.circle", .yellow),
        ("80s", "star.circle", .pink), ("Spanish", "globe.americas", .red), ("Public Radio", "building.columns", .blue), ("Electronic", "waveform.path", .purple),
    ]

    var body: some View {
        NavigationStack {
            List {
                if text.isEmpty {
                    Section("Browse online genres") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                            ForEach(Self.genres, id: \.0) { g in
                                // A plain button: several NavigationLinks in one List row all fire on a tap.
                                Button {
                                    genre = g.0.lowercased()
                                } label: {
                                    HStack {
                                        Image(systemName: g.1)
                                        Text(g.0).font(.subheadline.weight(.semibold))
                                        Spacer()
                                    }
                                    .padding(14)
                                    .foregroundStyle(.white)
                                    .background(g.2.gradient, in: .rect(cornerRadius: 16))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    }
                }
                if searching { HStack { Spacer(); ProgressView(); Spacer() } }
                if !fccResults.isEmpty {
                    Section("Broadcast stations") {
                        ForEach(fccResults) { st in NavigationLink(value: st) { StationRow(station: st, showDistance: false) } }
                    }
                }
                if !onlineResults.isEmpty {
                    Section("Streams") {
                        ForEach(onlineResults) { st in NavigationLink(value: st) { StationRow(station: st, showDistance: false) } }
                    }
                }
                if !text.isEmpty && !searching && fccResults.isEmpty && onlineResults.isEmpty {
                    ContentUnavailableView.search(text: text)
                }
            }
            .navigationTitle("Search")
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Call sign (WBGO), name or genre")
            .onChange(of: text) { _, new in searching = new.trimmingCharacters(in: .whitespaces).count >= 2 }
            .task(id: text) {
                // Typing more cancels the wait; a cancelled search must not run (or finish) at all.
                do { try await Task.sleep(nanoseconds: 450_000_000) } catch { return }
                await search()
            }
            .navigationDestination(for: Station.self) { StationDetailView(station: $0) }
            .navigationDestination(item: $genre) { GenreList(tag: $0) }
        }
    }

    private func search() async {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { fccResults = []; onlineResults = []; searching = false; return }
        searching = true
        // Only the newest search may say it's done, or an older one ends early and shows "No Results".
        defer { if q == text.trimmingCharacters(in: .whitespaces) { searching = false } }
        let looksLikeCall = q.range(of: "^[KWCXkwcx][A-Za-z]{2,3}(-[A-Za-z]{2})?$", options: .regularExpression) != nil
        async let online = (try? await StreamService.shared.search(name: q, limit: 60)) ?? []
        var fcc: [Station] = []
        if looksLikeCall {
            fcc = (try? await FCCService().lookup(call: q)) ?? []
            if let here = StationsModel.shared.origin {
                for i in fcc.indices {
                    fcc[i].distanceKm = Geo.distanceKm(here, fcc[i].coordinate)
                    fcc[i].bearing = Geo.bearing(from: here, to: fcc[i].coordinate)
                }
            }
            for i in fcc.indices { fcc[i] = await StationsModel.shared.resolveStream(for: fcc[i]) }
        }
        let on = await online
        guard q == text.trimmingCharacters(in: .whitespaces) else { return }
        fccResults = fcc
        onlineResults = on.map { Station.online(from: $0.stream, lat: $0.geo_lat ?? 0, lon: $0.geo_long ?? 0, country: $0.countrycode ?? "", state: $0.state ?? "") }
    }
}

struct GenreList: View {
    var tag: String
    @State private var stations: [Station] = []
    @State private var localOnly = true
    @Environment(RadioPlayer.self) private var player

    var body: some View {
        List {
            Toggle("Only my country", isOn: $localOnly)
            ForEach(stations) { st in NavigationLink(value: st) { StationRow(station: st, showDistance: false) } }
        }
        .overlay { if stations.isEmpty { ProgressView() } }
        .navigationTitle(tag.capitalized)
        .task(id: localOnly) {
            let cc = localOnly ? (Locale.current.region?.identifier ?? "US") : nil
            let list = await StreamService.shared.topStations(country: cc, tag: tag, limit: 80)
            stations = list.map { Station.online(from: $0.stream, country: $0.countrycode ?? "", state: $0.state ?? "") }
            player.queue = stations
        }
    }
}
