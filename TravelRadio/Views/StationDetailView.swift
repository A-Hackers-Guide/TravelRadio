import SwiftUI
import MapKit

struct StationDetailView: View {
    @Environment(Store.self) private var store
    @Environment(StationsModel.self) private var model
    @Environment(RadioPlayer.self) private var player
    @Environment(LocationManager.self) private var location
    @Environment(\.openURL) private var openURL
    @State var station: Station
    @State private var sisters: (brand: String, streams: [StreamInfo])?
    @State private var loadingSisters = false
    @State private var resolving = false

    var isCurrent: Bool { player.station?.id == station.id }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                hero
                playCard
                if !station.hdStreams.isEmpty { hdCard }
                if let sisters, !sisters.streams.isEmpty { sisterCard(sisters) }
                else if loadingSisters { ProgressView().padding() }
                if station.band != .online { receptionCard }
                if station.band != .online { factsCard }
                if let s = station.stream { streamCard(s) }
                linksCard
                if station.band != .online { sameFrequencyCard }
            }
            .padding(.horizontal)
            .padding(.bottom, 40)
        }
        .background(alignment: .top) {
            LinearGradient(colors: [station.band.color.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 420)
                .ignoresSafeArea()
        }
        .navigationTitle(station.band == .online ? station.displayName : station.callSign)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { store.toggleFavorite(station) } label: {
                    Image(systemName: store.isFavorite(station) ? "star.fill" : "star")
                }
                ShareLink(item: shareText(station)) { Image(systemName: "square.and.arrow.up") }
            }
        }
        .task {
            if station.stream == nil && !resolving {
                resolving = true
                station = await model.resolveStream(for: station)
                resolving = false
            }
            loadingSisters = true
            sisters = await StreamService.shared.sisterStreams(for: station)
            loadingSisters = false
        }
    }

    private var hero: some View {
        VStack(spacing: 10) {
            StationArt(station: station, size: 132)
                .shadow(color: station.band.color.opacity(0.5), radius: 24, y: 10)
            if station.band != .online {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(station.frequencyNumber)
                        .font(.system(size: 54, weight: .heavy, design: .rounded))
                    Text(station.frequencyUnit).font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                }
                .monospacedDigit()
                Text(station.friendlyName ?? station.callSign).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                HStack(spacing: 6) {
                    BandPill(band: station.band)
                    if let g = station.genreGuess { TagPill(text: g, color: station.band.color) }
                    Text(station.location).font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                Text(station.displayName).font(.title.weight(.bold)).multilineTextAlignment(.center)
                if !station.state.isEmpty || !station.country.isEmpty {
                    Text([station.state, station.country].filter { !$0.isEmpty }.joined(separator: ", "))
                        .foregroundStyle(.secondary)
                }
            }
            if !station.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(station.tags.prefix(10), id: \.self) { TagPill(text: $0.capitalized) } }
                }
                .scrollClipDisabled()
            }
        }
        .padding(.top, 12)
    }

    private var playCard: some View {
        GlassEffectContainer {
            HStack(spacing: 12) {
                Button {
                    if isCurrent && player.stream == station.stream { player.togglePlayPause() } else { player.play(station) }
                } label: {
                    Label(isCurrent && player.isPlaying && player.stream == station.stream ? "Pause" : "Listen Live",
                          systemImage: isCurrent && player.isPlaying && player.stream == station.stream ? "pause.fill" : "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .disabled(station.stream == nil)

                Button { store.toggleFavorite(station) } label: {
                    Image(systemName: store.isFavorite(station) ? "star.fill" : "star")
                        .font(.headline).padding(.vertical, 6)
                }
                .buttonStyle(.glass)
            }
        }
        .overlay(alignment: .bottom) {
            if station.stream == nil {
                Text(resolving ? "Searching for a stream…" : "No internet stream found. Tune \(station.dialLabel) on a car radio.")
                    .font(.caption).foregroundStyle(.secondary)
                    .offset(y: 26)
            }
        }
        .padding(.bottom, station.stream == nil ? 20 : 0)
    }

    private var hdCard: some View {
        GlassCard(title: "HD Radio subchannels", systemImage: "dot.radiowaves.left.and.right") {
            ForEach(station.hdStreams, id: \.url) { hd in
                streamButton(hd, label: "HD\(StreamService.hdNumber(hd.name) ?? 2)")
            }
            Text("HD subchannels only come in on an HD radio over the air. TravelRadio plays their streams.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }

    private func sisterCard(_ s: (brand: String, streams: [StreamInfo])) -> some View {
        GlassCard(title: "More from \(s.brand)", systemImage: "square.stack.3d.up") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(s.streams, id: \.url) { st in
                        let playing = player.stream?.url == st.url && player.isPlaying
                        Button { player.play(station, stream: st) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                StationArt(station: station, stream: st, size: 88)
                                    .overlay(alignment: .bottomTrailing) {
                                        Image(systemName: playing ? "waveform" : "play.circle.fill")
                                            .font(.title2).symbolRenderingMode(.hierarchical)
                                            .foregroundStyle(.white).padding(4)
                                            .symbolEffect(.variableColor.iterative, isActive: playing)
                                    }
                                Text(st.name).font(.caption.weight(.semibold)).lineLimit(2)
                                    .frame(width: 88, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private func streamButton(_ s: StreamInfo, label: String) -> some View {
        let playing = player.stream?.url == s.url && player.isPlaying
        return Button { playing ? player.pause() : player.play(station, stream: s) } label: {
            HStack {
                Text(label).font(.caption.weight(.heavy)).padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.blue.opacity(0.2), in: .capsule).foregroundStyle(.blue)
                Text(s.name).lineLimit(1)
                Spacer()
                Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill").font(.title2)
            }
        }
        .buttonStyle(.plain)
    }

    private var receptionCard: some View {
        GlassCard(title: "Over-the-air reception", systemImage: "antenna.radiowaves.left.and.right") {
            HStack(spacing: 18) {
                VStack {
                    DirectionArrow(bearing: station.bearing, heading: location.heading)
                        .font(.system(size: 34)).foregroundStyle(station.band.color)
                    Text(station.compassDirection).font(.caption.weight(.bold))
                }
                .frame(width: 64)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        SignalBars(bars: station.signalBars, tint: station.band.color)
                        Text(station.signalLabel).font(.headline)
                    }
                    Text("Tower is \(store.settings.units.format(km: station.distanceKm)) \(station.compassDirection) of you")
                        .font(.subheadline)
                    Text("Typical range ≈ \(store.settings.units.format(km: station.estimatedRangeKm))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Map(initialPosition: .automatic, interactionModes: []) {
                Annotation(station.callSign, coordinate: station.coordinate) {
                    Image(systemName: "antenna.radiowaves.left.and.right.circle.fill")
                        .font(.title).foregroundStyle(.white, station.band.color)
                }
                MapCircle(center: station.coordinate, radius: station.estimatedRangeKm * 1000)
                    .foregroundStyle(station.band.color.opacity(0.15))
                    .stroke(station.band.color.opacity(0.6), lineWidth: 1)
                if let o = model.origin {
                    Annotation("You", coordinate: o) {
                        Circle().fill(.blue).frame(width: 14, height: 14).overlay(Circle().stroke(.white, lineWidth: 3))
                    }
                }
            }
            .frame(height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }

    private var factsCard: some View {
        GlassCard(title: "Broadcast facts", systemImage: "list.bullet.rectangle") {
            FactRow(label: "Call sign", value: station.callSign)
            FactRow(label: "Frequency", value: "\(station.frequencyNumber) \(station.frequencyUnit)")
            if let ch = station.channel { FactRow(label: "FCC channel", value: ch) }
            FactRow(label: "Service", value: station.band.longName)
            FactRow(label: "Community of license", value: station.location)
            FactRow(label: station.band.isAM ? "Day power" : "Effective radiated power", value: station.powerText)
            if let n = station.nightPowerKW, station.band.isAM {
                FactRow(label: "Night power", value: n < 1 ? String(format: "%.0f W", n * 1000) : String(format: "%.1f kW", n))
            }
            if let h = station.haatMeters {
                FactRow(label: "Antenna height (HAAT)", value: String(format: "%.0f m / %.0f ft", h, h * 3.281))
            }
            if let c = station.stationClass { FactRow(label: "Class", value: c) }
            if let h = station.hoursText { FactRow(label: "Hours", value: h) }
            FactRow(label: "Antenna", value: station.directional ? "Directional" : "Non-directional")
            FactRow(label: "Status", value: station.statusText)
            FactRow(label: "Licensee", value: station.licensee.capitalized)
            if let f = station.facilityID { FactRow(label: "FCC facility ID", value: f) }
            FactRow(label: "Tower", value: String(format: "%.4f, %.4f", station.latitude, station.longitude))
        }
    }

    private func streamCard(_ s: StreamInfo) -> some View {
        GlassCard(title: "Stream", systemImage: "waveform") {
            FactRow(label: "Name", value: s.name)
            if let c = s.codec, !c.isEmpty { FactRow(label: "Codec", value: c) }
            if let b = s.bitrate { FactRow(label: "Bitrate", value: "\(b) kbps") }
            if let l = s.language { FactRow(label: "Language", value: l.capitalized) }
            if s.hls { FactRow(label: "Format", value: "HLS") }
            if let v = s.votes, v > 0 { FactRow(label: "Community votes", value: "\(v)") }
        }
    }

    private var linksCard: some View {
        GlassCard(title: "Links", systemImage: "link") {
            if let h = station.stream?.homepage, let u = URL(string: h) {
                Link(destination: u) { Label("Station website", systemImage: "safari") }
            }
            if let u = station.fccProfileURL {
                Link(destination: u) { Label("FCC public inspection file", systemImage: "doc.text.magnifyingglass") }
            }
            if let u = station.fccQueryURL {
                Link(destination: u) { Label("FCC technical record", systemImage: "building.columns") }
            }
            if station.band != .online {
                Button {
                    let item = MKMapItem(location: CLLocation(latitude: station.latitude, longitude: station.longitude), address: nil)
                    item.name = "\(station.callSign) transmitter"
                    item.openInMaps()
                } label: { Label("Directions to the tower", systemImage: "map") }
                if let u = URL(string: "https://en.wikipedia.org/wiki/\(station.callSign.replacingOccurrences(of: " ", with: "_"))") {
                    Link(destination: u) { Label("Wikipedia", systemImage: "book") }
                }
            }
            if let s = station.stream?.url, let u = URL(string: s) {
                ShareLink(item: u) { Label("Share stream URL", systemImage: "link.badge.plus") }
            }
        }
    }

    @ViewBuilder private var sameFrequencyCard: some View {
        let others = model.stations.filter { $0.id != station.id && abs($0.frequency - station.frequency) < 0.01 && $0.band.isAM == station.band.isAM }
        if !others.isEmpty {
            GlassCard(title: "Also on \(station.dialLabel)", systemImage: "arrow.left.and.right") {
                ForEach(others.prefix(6)) { o in
                    NavigationLink(value: o) {
                        HStack {
                            Text(o.callSign).font(.subheadline.weight(.semibold))
                            Text(o.location).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(store.settings.units.format(km: o.distanceKm)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("As you drive, these stations may take over the frequency.").font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }
}
