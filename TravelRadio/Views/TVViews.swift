import MapKit
import SwiftUI

/// Over-the-air TV near you: full-power digital, Class A, low power, translators and analog.
struct TVListView: View {
    @State private var tv = TVModel.shared
    @Environment(LocationManager.self) private var location
    @State private var filter: Filter = .all
    @State private var inRangeOnly = true

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", digital = "Digital", lowPower = "Low power", analog = "Analog"
        var id: String { rawValue }
    }

    private var origin: CLLocationCoordinate2D? { location.location?.coordinate ?? StationsModel.shared.origin }

    private var shown: [TVStation] {
        tv.stations.filter { st in
            if inRangeOnly && st.signalBars == 0 { return false }
            switch filter {
            case .all: return true
            case .digital: return st.kind == .fullPower || st.kind == .classA
            case .lowPower: return st.kind == .lowPower || st.kind == .translator
            case .analog: return st.kind == .analog
            }
        }
    }

    var body: some View {
        List {
            if !tv.stations.isEmpty {
                Section { AntennaSummary(stations: tv.stations.filter { $0.signalBars > 0 }) }
            }
            Section {
                Picker("Type", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Only stations in range", isOn: $inRangeOnly)
            }
            Section("\(shown.count) channel\(shown.count == 1 ? "" : "s")") {
                ForEach(shown) { st in
                    NavigationLink { TVDetailView(station: st) } label: { TVRow(station: st) }
                }
            }
        }
        .overlay {
            if tv.loading && tv.stations.isEmpty { ProgressView("Asking the FCC…") }
            else if let e = tv.error, tv.stations.isEmpty { ContentUnavailableView("No TV list", systemImage: "antenna.radiowaves.left.and.right.slash", description: Text(e)) }
            else if !tv.loading && shown.isEmpty && !tv.stations.isEmpty { ContentUnavailableView("Nothing here", systemImage: "tv", description: Text("Try All, or turn off Only stations in range.")) }
        }
        .navigationTitle("Over-the-air TV")
        .refreshable { if let c = origin { await tv.load(near: c, force: true) } }
        .task { if let c = origin { await tv.load(near: c) } }
    }
}

private struct AntennaSummary: View {
    var stations: [TVStation]

    private var needsVHFLow: Bool { stations.contains { $0.antennaBand == "VHF-Low" && $0.signalBars >= 2 } }
    private var needsVHFHigh: Bool { stations.contains { $0.antennaBand == "VHF-High" && $0.signalBars >= 2 } }
    /// Where most strong signals come from.
    private var mainDirection: Double? {
        let strong = stations.filter { $0.signalBars >= 2 && ($0.kind == .fullPower || $0.kind == .classA) }
        guard !strong.isEmpty else { return nil }
        let x = strong.map { cos($0.bearing * .pi / 180) }.reduce(0, +)
        let y = strong.map { sin($0.bearing * .pi / 180) }.reduce(0, +)
        return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Antenna tips", systemImage: "antenna.radiowaves.left.and.right").font(.headline)
            Text(needsVHFLow || needsVHFHigh
                 ? "Use an antenna that picks up UHF and VHF\(needsVHFLow ? " (including VHF-Low, channels 2–6)" : ""). Some stations here broadcast on VHF."
                 : "A UHF antenna is enough: every station in range broadcasts on UHF.")
                .font(.subheadline)
            if let d = mainDirection {
                HStack {
                    Image(systemName: "location.north.fill").rotationEffect(.degrees(d))
                    Text("Most strong stations are \(TVDetailView.compass(d)) of you (\(Int(d))°).")
                }
                .font(.subheadline)
            }
            Text("Channel numbers are what your TV shows after a channel scan.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct TVRow: View {
    var station: TVStation

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 0) {
                Text(station.tuneLabel).font(.title2.weight(.heavy)).minimumScaleFactor(0.5).lineLimit(1)
                Text(station.kind.short).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
            }
            .foregroundStyle(.white)
            .frame(width: 62, height: 62)
            .background(color.gradient, in: .rect(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 3) {
                Text(station.callSign).font(.headline)
                Text("\(station.city), \(station.state)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Text("RF \(station.rfChannel) · \(station.antennaBand)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "location.north.fill").font(.caption2).rotationEffect(.degrees(station.bearing))
                    Text(Store.shared.settings.units.format(km: station.distanceKm)).font(.caption)
                }
                .foregroundStyle(.secondary)
                Image(systemName: "cellularbars", variableValue: Double(station.signalBars) / 4).foregroundStyle(color)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Channel \(station.tuneLabel), \(station.callSign), \(station.kind.rawValue), \(station.city), \(station.signalWords)")
    }

    private var color: Color {
        switch station.kind {
        case .fullPower: .blue
        case .classA: .indigo
        case .lowPower: .teal
        case .translator: .cyan
        case .analog: .orange
        }
    }
}

struct TVDetailView: View {
    var station: TVStation
    @Environment(\.openURL) private var openURL

    static func compass(_ d: Double) -> String {
        ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"][Int(((d + 22.5).truncatingRemainder(dividingBy: 360)) / 45)]
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 6) {
                    Text(station.tuneLabel).font(.system(size: 72, weight: .heavy, design: .rounded))
                    Text(station.callSign).font(.title2.weight(.bold))
                    Text("\(station.kind.rawValue) · \(station.city), \(station.state)").foregroundStyle(.secondary)
                    Label(station.signalWords, systemImage: "cellularbars").font(.subheadline.weight(.semibold))
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section("Point your antenna") {
                HStack(spacing: 16) {
                    Image(systemName: "location.north.circle.fill").font(.system(size: 44))
                        .rotationEffect(.degrees(station.bearing)).foregroundStyle(.tint)
                    VStack(alignment: .leading) {
                        Text("\(Int(station.bearing))° \(Self.compass(station.bearing))").font(.title3.weight(.semibold))
                        Text("\(Store.shared.settings.units.format(km: station.distanceKm)) away").foregroundStyle(.secondary)
                    }
                }
                Map(initialPosition: .region(MKCoordinateRegion(center: station.coordinate, latitudinalMeters: 30_000, longitudinalMeters: 30_000))) {
                    Marker(station.callSign, systemImage: "tv", coordinate: station.coordinate)
                }
                .frame(height: 180)
                .listRowInsets(EdgeInsets())
            }
            Section("Details") {
                LabeledContent("Channel on your TV", value: station.virtualChannel.map { "\($0)" } ?? "Shown after a scan")
                LabeledContent("Real (RF) channel", value: "\(station.rfChannel)")
                LabeledContent("Frequency", value: station.frequencyMHz)
                LabeledContent("Antenna band", value: station.antennaBand)
                LabeledContent("Type", value: "\(station.kind.rawValue) (\(station.service))")
                if let p = station.erpKW { LabeledContent("Power", value: p >= 1 ? "\(Int(p)) kW" : String(format: "%.2f kW", p)) }
                if let h = station.haatM { LabeledContent("Tower height", value: "\(Int(h)) m above average terrain") }
                LabeledContent("Reach (estimate)", value: Store.shared.settings.units.format(km: station.estimatedRangeKm))
                LabeledContent("Owner", value: station.licensee)
                LabeledContent("FCC facility ID", value: station.facilityID)
            }
            Section {
                Button { search("\(station.callSign) live stream") } label: { Label("Find a live stream", systemImage: "play.tv") }
                Button { search("\(station.callSign) TV schedule tonight") } label: { Label("What's on tonight", systemImage: "list.bullet.rectangle") }
                Button {
                    if let u = URL(string: "https://enterpriseefiling.fcc.gov/dataentry/public/tv/publicFacilityDetails.html?facilityId=\(station.facilityID)") { openURL(u) }
                } label: { Label("FCC public file", systemImage: "building.columns") }
            }
        }
        .navigationTitle(station.callSign)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func search(_ q: String) {
        if let e = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed), let u = URL(string: "https://duckduckgo.com/?q=\(e)") { openURL(u) }
    }
}
