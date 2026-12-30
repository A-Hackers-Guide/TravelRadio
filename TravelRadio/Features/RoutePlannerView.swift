import SwiftUI
import MapKit

/// "Trips": plan the radio for a drive, then let it switch stations for you on the way.
struct RoutePlannerView: View {
    @Environment(Store.self) private var store
    @Environment(RadioPlayer.self) private var player
    @Environment(LocationManager.self) private var location
    @State private var planner = RoutePlanner.shared
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var searching = false

    var body: some View {
            List {
                if let t = planner.trip {
                    tripSection(t)
                } else {
                    introSection
                }
                searchSection
                optionsSection
            }
            .navigationTitle("Road Trip")
            .toolbar {
                if planner.trip != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Clear trip", systemImage: "xmark.circle") { planner.clear() }
                    }
                }
            }
            .overlay {
                if planner.planning {
                    VStack(spacing: 12) {
                        ProgressView(value: planner.progress) { Text("Finding stations along the way…").font(.headline) }
                            .frame(maxWidth: 260)
                        Text("Checking the FCC database every few miles of the route.").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(24)
                    .liquidGlass(.regular, in: .rect(cornerRadius: 24))
                }
            }
    }

    private var introSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("Plan the radio for your drive", systemImage: "car.rear.road.lane.dashed")
                    .font(.headline)
                Text("Pick where you're going. TravelRadio maps the route, finds the over-the-air stations you'll pass, and builds a lineup with as few dial changes as possible. In Drive mode it switches to the next station as each one fades.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
    }

    private var searchSection: some View {
        Section(planner.trip == nil ? "Where to?" : "Plan another trip") {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("City, address or place", text: $query)
                    .textContentType(.addressCityAndState)
                    .submitLabel(.search)
                    .onSubmit { Task { await search() } }
                if searching { ProgressView() }
            }
            ForEach(results, id: \.self) { item in
                Button {
                    results = []
                    Task { await planner.plan(to: item, from: StationsModel.shared.customPlace?.coordinate) }
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.name ?? "Place").font(.subheadline.weight(.semibold))
                        if let a = item.address?.shortAddress {
                            Text(a).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            if let e = planner.error { Text(e).font(.caption).foregroundStyle(.orange) }
        }
    }

    private var optionsSection: some View {
        @Bindable var planner = planner
        return Section {
            Picker("Favorite format", selection: $planner.genre) {
                Text("Any").tag("")
                ForEach(RoutePlanner.genres.dropFirst(), id: \.self) { Text($0).tag($0) }
            }
            Toggle("Prefer my favorites", isOn: $planner.preferFavorites)
            Toggle("Switch stations for me", isOn: $planner.autoHandoff)
        } header: { Text("Lineup") } footer: {
            Text("Reception is estimated from each station's class, power and antenna height. Stations without a known stream are radio-only: tune your car radio to them.")
        }
    }

    @ViewBuilder private func tripSection(_ t: RoutePlanner.Trip) -> some View {
        Section {
            TripMap(trip: t, currentLeg: planner.currentLeg)
                .frame(height: 240)
                .listRowInsets(EdgeInsets())
            HStack {
                VStack(alignment: .leading) {
                    Text(t.destination).font(.headline)
                    Text("\(store.settings.units.format(km: t.totalKm)) · \(Self.duration(t.totalMinutes)) · \(t.legs.count) stations")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    if planner.driving { planner.stopDriving() } else {
                        planner.startDriving()
                        if player.station == nil, let first = t.legs.first(where: { $0.station.stream != nil }) { player.play(first.station) }
                    }
                } label: {
                    Label(planner.driving ? "Stop" : "Drive", systemImage: planner.driving ? "stop.fill" : "steeringwheel")
                }
                .buttonStyle(.liquidGlassProminent)
            }
            if planner.driving, let up = planner.upcoming {
                Label("Next: \(up.leg.station.callSign) \(up.leg.station.dialLabel) in about \(Self.duration(up.minutes))",
                      systemImage: "arrow.forward.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
            }
        }
        Section("Your lineup") {
            ForEach(Array(t.legs.enumerated()), id: \.element.id) { i, leg in
                NavigationLink(value: leg.station) {
                    LegRow(leg: leg, index: i, active: planner.currentLeg == i, units: store.settings.units)
                }
                .swipeActions {
                    if leg.station.stream != nil {
                        Button("Play", systemImage: "play.fill") { player.play(leg.station) }.tint(.accentColor)
                    }
                }
            }
        }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        defer { searching = false }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        if let c = location.location?.coordinate {
            req.region = MKCoordinateRegion(center: c, latitudinalMeters: 2_000_000, longitudinalMeters: 2_000_000)
        }
        results = (try? await MKLocalSearch(request: req).start().mapItems.prefix(8).map { $0 }) ?? []
    }

    static func duration(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min"
    }
}

struct LegRow: View {
    var leg: RoutePlanner.Leg
    var index: Int
    var active: Bool
    var units: Units

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 2) {
                Text(RoutePlannerView.clock(leg.fromMinutes)).font(.caption.monospacedDigit().weight(.semibold))
                Rectangle().fill(leg.station.band.color.gradient).frame(width: 3, height: 22).clipShape(.capsule)
                Text(RoutePlannerView.clock(leg.toMinutes)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            .frame(width: 46)
            StationArt(station: leg.station, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("\(leg.station.dialLabel)").font(.headline.monospacedDigit())
                    Text(leg.station.callSign).font(.subheadline).foregroundStyle(.secondary)
                    if active { Image(systemName: "location.fill").font(.caption).foregroundStyle(.tint) }
                }
                Text([leg.station.genreGuess, leg.nearPlace].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text("\(units.format(km: leg.toKm - leg.fromKm)) · \(leg.station.stream == nil ? "radio only" : "also streams")")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            SignalBars(bars: leg.quality > 0.85 ? 4 : leg.quality > 0.6 ? 3 : leg.quality > 0.35 ? 2 : 1, tint: leg.station.band.color)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Leg \(index + 1): \(leg.station.dialLabel), \(leg.station.callSign), from \(RoutePlannerView.clock(leg.fromMinutes)) to \(RoutePlannerView.clock(leg.toMinutes)) into the drive")
    }
}

extension RoutePlannerView {
    /// "+1:25" style offset from departure.
    static func clock(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return String(format: "%d:%02d", m / 60, m % 60)
    }
}

struct TripMap: View {
    var trip: RoutePlanner.Trip
    var currentLeg: Int?

    var body: some View {
        Map {
            MapPolyline(coordinates: trip.path.map(\.coordinate))
                .stroke(.tint, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            ForEach(Array(trip.legs.enumerated()), id: \.element.id) { i, leg in
                Annotation(leg.station.dialLabel, coordinate: leg.station.coordinate) {
                    Text(leg.station.frequencyNumber)
                        .font(.caption2.weight(.heavy))
                        .padding(5)
                        .foregroundStyle(.white)
                        .background(leg.station.band.color.gradient, in: .capsule)
                        .overlay(Capsule().strokeBorder(.white, lineWidth: currentLeg == i ? 2 : 0))
                }
            }
            UserAnnotation()
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
    }
}
