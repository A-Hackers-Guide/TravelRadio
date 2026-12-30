import SwiftUI

struct SignalBars: View {
    var bars: Int
    var tint: Color = .primary
    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i < bars ? AnyShapeStyle(tint) : AnyShapeStyle(.quaternary))
                    .frame(width: 3, height: CGFloat(4 + i * 3))
            }
        }
        .accessibilityLabel("\(bars) of 4 bars")
    }
}

/// Station logo when we have one, otherwise a colored frequency tile.
struct StationArt: View {
    var station: Station
    var stream: StreamInfo? = nil
    var size: CGFloat = 52

    var body: some View {
        let s = stream ?? station.stream
        ZStack {
            FrequencyTile(station: station)
            if let f = s?.favicon, let url = URL(string: f) {
                AsyncImage(url: url) { phase in
                    if let img = phase.image {
                        img.resizable().scaledToFit().padding(size * 0.08)
                            .frame(width: size, height: size)
                            .background(.white)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }
}

struct FrequencyTile: View {
    var station: Station
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack {
                LinearGradient(colors: [station.band.color, station.band.color.opacity(0.55), .black.opacity(0.85)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 0) {
                    if station.band == .online {
                        Image(systemName: "globe").font(.system(size: w * 0.4, weight: .semibold))
                    } else {
                        Text(station.frequencyNumber)
                            .font(.system(size: w * (station.band.isAM ? 0.27 : 0.3), weight: .heavy, design: .rounded))
                            .minimumScaleFactor(0.5).lineLimit(1)
                        Text(station.band.isAM ? "AM" : "FM")
                            .font(.system(size: w * 0.16, weight: .bold, design: .rounded))
                            .opacity(0.8)
                    }
                }
                .foregroundStyle(.white)
                .padding(w * 0.06)
            }
        }
    }
}

struct BandPill: View {
    var band: Band
    var body: some View {
        Text(band.shortLabel)
            .font(.caption2.weight(.heavy))
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(band.color.opacity(0.2), in: .capsule)
            .foregroundStyle(band.color)
    }
}

struct TagPill: View {
    var text: String
    var color: Color = .secondary
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: .capsule)
            .foregroundStyle(color)
    }
}

struct DirectionArrow: View {
    var bearing: Double
    var heading: Double?
    var body: some View {
        Image(systemName: "location.north.fill")
            .rotationEffect(.degrees(bearing - (heading ?? 0)))
            .animation(.easeOut, value: heading)
    }
}

struct EqualizerIcon: View {
    var animating: Bool
    @State private var phase = false
    var body: some View {
        Image(systemName: "waveform")
            .symbolEffect(.variableColor.iterative, isActive: animating)
    }
}

struct StationRow: View {
    @Environment(Store.self) private var store
    @Environment(RadioPlayer.self) private var player
    @Environment(LocationManager.self) private var location
    var station: Station
    var showDistance = true

    var isCurrent: Bool { player.station?.id == station.id }

    private var accessibilityText: String {
        var parts: [String] = []
        if station.band == .online { parts.append(station.displayName) }
        else {
            parts.append("\(station.frequencyNumber) \(station.band == .am ? "AM" : "FM"), \(station.callSign)")
            if let f = station.friendlyName { parts.append(f) }
            parts.append(station.location)
            if showDistance { parts.append("\(store.settings.units.format(km: station.distanceKm)) \(station.compassDirection)") }
            parts.append("signal \(station.signalLabel)")
        }
        if !station.hdStreams.isEmpty { parts.append("has HD channels") }
        if store.isFavorite(station) { parts.append("favorite") }
        if isCurrent && player.state == .playing { parts.append("now playing") }
        if station.stream == nil && station.streamChecked { parts.append("no stream, radio only") }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 12) {
            StationArt(station: station, size: 50)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(station.band == .online ? station.displayName : station.callSign)
                        .font(.headline)
                        .lineLimit(1)
                    if station.band != .online { BandPill(band: station.band) }
                    if !station.hdStreams.isEmpty { TagPill(text: "HD", color: .blue) }
                    if store.isFavorite(station) {
                        Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                    }
                }
                if let friendly = station.friendlyName, station.band != .online {
                    Text(friendly).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 6) {
                    if station.band != .online {
                        Text(station.dialLabel).monospacedDigit()
                        Text("·")
                        Text(station.location.isEmpty ? station.country : station.location).lineLimit(1)
                    } else {
                        Text(station.tags.prefix(2).joined(separator: " · ").capitalized).lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                if showDistance, station.band != .online || station.distanceKm > 0 {
                    HStack(spacing: 3) {
                        DirectionArrow(bearing: station.bearing, heading: location.heading)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                        Text(store.settings.units.format(km: station.distanceKm))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                if station.band != .online { SignalBars(bars: station.signalBars, tint: station.band.color) }
            }
            Button {
                if isCurrent { player.togglePlayPause() } else { player.play(station) }
            } label: {
                Group {
                    if isCurrent && player.state == .loading {
                        ProgressView()
                    } else if isCurrent && player.state == .playing {
                        EqualizerIcon(animating: true)
                    } else {
                        Image(systemName: station.stream == nil ? "play.slash" : "play.fill")
                    }
                }
                .frame(width: 22, height: 22)
            }
            .buttonStyle(.liquidGlass)
            .buttonBorderShape(.circle)
            .disabled(station.stream == nil && station.streamChecked)
            .opacity(station.stream == nil && station.streamChecked ? 0.35 : 1)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAction(named: isCurrent && player.isPlaying ? "Pause" : "Play") {
            if isCurrent { player.togglePlayPause() } else { player.play(station) }
        }
        .accessibilityAction(named: store.isFavorite(station) ? "Remove favorite" : "Add favorite") { store.toggleFavorite(station) }
        .contextMenu {
            Button(store.isFavorite(station) ? "Remove Favorite" : "Add to Favorites",
                   systemImage: store.isFavorite(station) ? "star.slash" : "star") { store.toggleFavorite(station) }
            if station.stream != nil {
                Button("Play", systemImage: "play.fill") { player.play(station) }
            }
            ForEach(station.hdStreams, id: \.url) { hd in
                Button("Play \(StreamService.hdLabel(hd))", systemImage: "dot.radiowaves.left.and.right") { player.play(station, stream: hd) }
            }
            ShareLink(item: shareText(station))
        }
        .swipeActions(edge: .leading) {
            Button { store.toggleFavorite(station) } label: {
                Label("Favorite", systemImage: store.isFavorite(station) ? "star.slash.fill" : "star.fill")
            }.tint(.yellow)
        }
    }
}

func shareText(_ st: Station) -> String {
    var s = st.band == .online ? "\(st.displayName) (online radio)" : "\(st.callSign) \(st.dialLabel) — \(st.location)"
    if let n = st.friendlyName { s += "\n\(n)" }
    if let url = st.stream?.homepage { s += "\n\(url)" }
    s += "\nFound with TravelRadio"
    return s
}

struct GlassCard<Content: View>: View {
    var title: String?
    var systemImage: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Label(title, systemImage: systemImage ?? "circle")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlass(.regular, in: .rect(cornerRadius: 24))
    }
}

struct FactRow: View {
    var label: String
    var value: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.subheadline)
    }
}

/// Animated multi-band gradient backdrop used behind the glass.
struct AuroraBackground: View {
    var color: Color
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [Float(0.5 + 0.15 * sin(t / 3)), Float(0.5 + 0.12 * cos(t / 4))], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ], colors: [
                color.opacity(0.9), .purple.opacity(0.6), .blue.opacity(0.7),
                .indigo.opacity(0.7), color.opacity(0.6), .pink.opacity(0.5),
                .black, .indigo.opacity(0.8), .black,
            ])
        }
        .ignoresSafeArea()
    }
}
