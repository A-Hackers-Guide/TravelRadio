import SwiftUI
import MapKit

struct NearbyView: View {
    @Environment(Store.self) private var store
    @Environment(StationsModel.self) private var model
    @Environment(RadioPlayer.self) private var player
    @Environment(LocationManager.self) private var location
    @State private var band: BandFilter = .all
    @State private var query = ""
    @State private var showPlaces = false
    @State private var showSettings = false
    @State private var showMap = false
    @Environment(Scanner.self) private var scanner

    var list: [Station] { model.filtered(band: band, query: query, settings: store.settings) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    header
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                Section {
                    Picker("Band", selection: $band) {
                        ForEach(BandFilter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                }
                if location.denied && model.customPlace == nil {
                    Section {
                        ContentUnavailableView {
                            Label("Location is off", systemImage: "location.slash")
                        } description: {
                            Text("Turn on location for TravelRadio in Settings, or pick a place to explore.")
                        } actions: {
                            Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                            Button("Explore a place") { showPlaces = true }
                        }
                    }
                }
                if let err = model.error, model.stations.isEmpty, model.origin != nil || model.customPlace != nil {
                    Section {
                        ContentUnavailableView {
                            Label("Couldn't load stations", systemImage: "wifi.exclamationmark")
                        } description: { Text(err) } actions: {
                            Button("Try Again") { model.refresh(settings: store.settings) }
                        }
                    }
                }
                if store.settings.showAhead, query.isEmpty, let course = location.course {
                    let ahead = model.ahead(course: course, speedMps: location.speedMps)
                    if !ahead.isEmpty {
                        Section {
                            ForEach(ahead) { a in
                                NavigationLink(value: a.station) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        StationRow(station: a.station)
                                        Label(a.minutes < 1.5 ? "Coming in now" : "In range in \(Int(a.minutes.rounded())) min · \(store.settings.units.format(km: a.kmUntil)) ahead",
                                              systemImage: "clock.arrow.circlepath")
                                            .font(.caption.weight(.semibold)).monospacedDigit()
                                            .foregroundStyle(.green)
                                    }
                                }
                            }
                        } header: {
                            Label("Coming up ahead · \(compass(course))", systemImage: "road.lanes")
                        } footer: {
                            Text("Stations you'll drive into range of at your current speed and heading.")
                        }
                    }
                }
                Section {
                    ForEach(list) { st in
                        NavigationLink(value: st) { StationRow(station: st) }
                    }
                } header: {
                    if !list.isEmpty {
                        Text("\(list.count) station\(list.count == 1 ? "" : "s")")
                    }
                }
                if band == .all && query.isEmpty && !model.onlineNearby.isEmpty && store.settings.showOnlineNearby {
                    Section("Online stations from around here") {
                        ForEach(model.onlineNearby.prefix(30)) { st in
                            NavigationLink(value: st) { StationRow(station: st) }
                        }
                    }
                }
                if !model.stations.isEmpty {
                    Section {
                        Text("Broadcast data: FCC CDBS. Streams: radio-browser.info community directory. Coverage is an estimate.")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Call sign, frequency, genre, city")
            .refreshable { model.refresh(settings: store.settings) }
            .navigationTitle("Nearby")
            .navigationDestination(for: Station.self) { StationDetailView(station: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Sort", selection: Binding(get: { store.settings.sort }, set: { store.settings.sort = $0 })) {
                            ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) }
                        }
                        Toggle("Only stations with streams", isOn: Binding(get: { store.settings.onlyWithStreams }, set: { store.settings.onlyWithStreams = $0 }))
                        Toggle("Hide out-of-range", isOn: Binding(get: { store.settings.hideOutOfRange }, set: { store.settings.hideOutOfRange = $0 }))
                    } label: { Image(systemName: "line.3.horizontal.decrease") }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button { startScan(list) } label: { Label("Scan this list", systemImage: "list.bullet") }
                        Button { startScan(model.stations.filter { $0.band.isFMFamily }) } label: { Label("Scan FM", systemImage: "dot.radiowaves.right") }
                        Button { startScan(model.stations.filter { $0.band == .am }) } label: { Label("Scan AM", systemImage: "dot.radiowaves.left.and.right") }
                        Button { startScan(store.favorites) } label: { Label("Scan favorites", systemImage: "star") }
                        Picker("Listen to each for", selection: Binding(get: { store.settings.scanSeconds }, set: { store.settings.scanSeconds = $0 })) {
                            ForEach([5.0, 8, 12, 20], id: \.self) { Text("\(Int($0)) seconds").tag($0) }
                        }
                        if scanner.active {
                            Button(role: .destructive) { scanner.hold() } label: { Label("Stop scanning", systemImage: "stop.fill") }
                        }
                    } label: {
                        Image(systemName: scanner.active ? "dot.radiowaves.forward" : "radio")
                            .symbolEffect(.variableColor.iterative, isActive: scanner.active)
                    }
                    .accessibilityLabel("Scan")
                    Button { showMap = true } label: { Image(systemName: "map") }
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
            }
            .sheet(isPresented: $showPlaces) { PlacePicker() }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .fullScreenCover(isPresented: $showMap) {
                StationMapView()
                    .overlay(alignment: .topTrailing) {
                        Button { showMap = false } label: { Image(systemName: "xmark").padding(8) }
                            .buttonStyle(.liquidGlass).buttonBorderShape(.circle)
                            .padding(.trailing, 16).padding(.top, 70)
                    }
            }
            .onChange(of: list.map(\.id)) { _, _ in player.queue = list.filter { $0.stream != nil } }
            .onAppear {
                player.queue = list.filter { $0.stream != nil }
                if model.stations.isEmpty, !model.loading { model.refresh(settings: store.settings) }
            }
        }
    }

    private func startScan(_ stations: [Station]) {
        let sorted = stations.sorted { ($0.band.isAM ? 1 : 0, $0.frequency) < ($1.band.isAM ? 1 : 0, $1.frequency) }
        scanner.start(sorted, dwell: store.settings.scanSeconds)
    }

    private func compass(_ deg: Double) -> String {
        let dirs = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
        return "heading " + dirs[Int((deg + 22.5).truncatingRemainder(dividingBy: 360) / 45)]
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { showPlaces = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: model.customPlace == nil ? "location.fill" : "mappin.and.ellipse")
                        Text(model.placeName).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption.weight(.bold))
                    }
                    .font(.title3.weight(.semibold))
                }
                .buttonStyle(.plain)
                Spacer()
                if model.loading || model.matchingStreams {
                    ProgressView()
                } else {
                    Button { model.refresh(settings: store.settings) } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.liquidGlass).buttonBorderShape(.circle)
                }
            }
            HStack(spacing: 10) {
                stat("\(model.stations.filter { $0.band.isFMFamily }.count)", "FM", .orange)
                stat("\(model.stations.filter { $0.band == .am }.count)", "AM", .teal)
                stat("\(model.hdCount)", "HD", .blue)
                stat("\(model.streamCount)", "Streams", .green)
            }
            HStack(spacing: 6) {
                if model.matchingStreams { Text("Finding streams…") }
                else if model.loading { Text("Asking the FCC…") }
                else if model.stations.isEmpty && model.origin == nil { Text("Waiting for your location…") }
                else if let d = model.lastFetch { Text("Updated \(d, style: .relative) ago") }
                if location.speedMps > 4 {
                    Text("· \(Int(location.speedMps * (store.settings.units == .miles ? 2.237 : 3.6))) \(store.settings.units == .miles ? "mph" : "km/h")")
                }
                if model.customPlace != nil {
                    Spacer()
                    Button("Back to my location") { model.explore(nil, settings: store.settings) }.font(.caption.weight(.semibold))
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .liquidGlass(.regular.tint(store.settings.accentColor.opacity(0.15)), in: .rect(cornerRadius: 26))
        .padding(.vertical, 4)
    }

    private func stat(_ n: String, _ label: String, _ c: Color) -> some View {
        VStack(spacing: 2) {
            Text(n).font(.title2.weight(.bold).monospacedDigit()).foregroundStyle(c).contentTransition(.numericText())
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .liquidGlass(.regular, in: .rect(cornerRadius: 14))
    }
}

/// Pick any city or address to see what's on the air there (plan a road trip!).
struct PlacePicker: View {
    @Environment(Store.self) private var store
    @Environment(StationsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var results: [MKMapItem] = []
    @State private var searching = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { model.explore(nil, settings: store.settings); dismiss() } label: {
                        Label("My current location", systemImage: "location.fill")
                    }
                }
                if !results.isEmpty {
                    Section("Results") {
                        ForEach(results, id: \.self) { item in
                            Button { choose(item) } label: {
                                VStack(alignment: .leading) {
                                    Text(item.name ?? "Place").foregroundStyle(.primary)
                                    if let a = item.address?.shortAddress { Text(a).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                }
                if !store.places.isEmpty {
                    Section("Saved places") {
                        ForEach(store.places) { p in
                            Button(p.name) { model.explore(p, settings: store.settings); dismiss() }
                        }
                        .onDelete { store.places.remove(atOffsets: $0) }
                    }
                }
                Section("Road-trip ideas") {
                    ForEach(Self.ideas, id: \.name) { p in
                        Button(p.name) { model.explore(p, settings: store.settings); dismiss() }
                    }
                }
            }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "City, address or landmark")
            .onSubmit(of: .search) { Task { await search() } }
            .task(id: text) {
                try? await Task.sleep(nanoseconds: 350_000_000)
                await search()
            }
            .navigationTitle("Explore a place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func search() async {
        guard text.count > 1 else { results = []; return }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = text
        req.resultTypes = [.address, .pointOfInterest]
        results = (try? await MKLocalSearch(request: req).start().mapItems) ?? []
    }

    private func choose(_ item: MKMapItem) {
        let c = item.location.coordinate
        let place = SavedPlace(name: item.name ?? "Place", latitude: c.latitude, longitude: c.longitude)
        if !store.places.contains(where: { $0.name == place.name }) { store.places.insert(place, at: 0) }
        model.explore(place, settings: store.settings)
        dismiss()
    }

    static let ideas: [SavedPlace] = [
        .init(name: "New York, NY", latitude: 40.7128, longitude: -74.0060),
        .init(name: "Nashville, TN", latitude: 36.1627, longitude: -86.7816),
        .init(name: "Los Angeles, CA", latitude: 34.0522, longitude: -118.2437),
        .init(name: "Chicago, IL", latitude: 41.8781, longitude: -87.6298),
        .init(name: "New Orleans, LA", latitude: 29.9511, longitude: -90.0715),
        .init(name: "Austin, TX", latitude: 30.2672, longitude: -97.7431),
        .init(name: "Seattle, WA", latitude: 47.6062, longitude: -122.3321),
        .init(name: "Grand Canyon, AZ", latitude: 36.0544, longitude: -112.1401),
        .init(name: "Yellowstone, WY", latitude: 44.4280, longitude: -110.5885),
        .init(name: "Miami, FL", latitude: 25.7617, longitude: -80.1918),
        .init(name: "Toronto, ON", latitude: 43.6532, longitude: -79.3832),
        .init(name: "London, UK", latitude: 51.5072, longitude: -0.1276),
    ]
}
