import WidgetKit
import SwiftUI
import AppIntents

// MARK: Shared look

extension WidgetSnapshot.Mini {
    var color: Color {
        switch colorName {
        case "teal": .teal
        case "pink": .pink
        case "purple": .purple
        case "indigo": .indigo
        default: .orange
        }
    }
}

struct SnapshotEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: .now, snapshot: .placeholder) }
    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        let s = WidgetSnapshot.load()
        completion(SnapshotEntry(date: .now, snapshot: context.isPreview && s.favorites.isEmpty ? .placeholder : s))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        // The app reloads timelines whenever playback changes; this is just a fallback.
        completion(Timeline(entries: [SnapshotEntry(date: .now, snapshot: WidgetSnapshot.load())], policy: .after(.now.addingTimeInterval(3600))))
    }
}

struct DialChip: View {
    var mini: WidgetSnapshot.Mini
    var compact = false
    var body: some View {
        VStack(spacing: 1) {
            Text(mini.frequency).font(compact ? .caption.weight(.heavy) : .headline.weight(.heavy)).monospacedDigit()
                .minimumScaleFactor(0.6).lineLimit(1)
            Text(mini.band == "NET" ? "WEB" : mini.band).font(.system(size: 8, weight: .bold)).opacity(0.8)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(mini.color.gradient, in: .rect(cornerRadius: compact ? 10 : 14))
    }
}

// MARK: Favorites widget (Home Screen)

struct FavoritesWidgetView: View {
    var entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var count: Int {
        switch family {
        case .systemSmall: 4
        case .systemMedium: 4
        default: 8
        }
    }

    var body: some View {
        let favs = Array(entry.snapshot.favorites.prefix(count))
        VStack(alignment: .leading, spacing: 8) {
            if family != .systemSmall { header }
            if favs.isEmpty {
                Text("Star stations in TravelRadio to see them here.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let cols = family == .systemSmall ? 2 : 4
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: cols), spacing: 6) {
                    ForEach(favs) { m in
                        Button(intent: PlayStationByIDIntent(stationID: m.id)) {
                            VStack(spacing: 3) {
                                DialChip(mini: m, compact: family == .systemSmall)
                                    .frame(height: family == .systemSmall ? 52 : 44)
                                    .overlay(alignment: .topTrailing) {
                                        if entry.snapshot.nowPlaying?.id == m.id && entry.snapshot.isPlaying {
                                            Image(systemName: "waveform").font(.system(size: 9, weight: .bold)).foregroundStyle(.white).padding(4)
                                        }
                                    }
                                if family != .systemSmall {
                                    Text(m.call).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Play \(m.name), \(m.dial)")
                    }
                }
            }
        }
        .containerBackground(for: .widget) { Color(.systemBackground) }
    }

    private var header: some View {
        HStack {
            Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(.orange)
            if let np = entry.snapshot.nowPlaying {
                Text(entry.snapshot.isPlaying ? "\(np.call) · \(entry.snapshot.song ?? np.dial)" : "Favorites")
                    .font(.caption.weight(.semibold)).lineLimit(1)
            } else {
                Text("Favorites").font(.caption.weight(.semibold))
            }
            Spacer()
            Button(intent: TogglePlaybackIntent()) {
                Image(systemName: entry.snapshot.isPlaying ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(entry.snapshot.isPlaying ? "Pause" : "Play")
        }
    }
}

struct FavoritesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Favorites", provider: SnapshotProvider()) { FavoritesWidgetView(entry: $0) }
            .configurationDisplayName("Favorite Stations")
            .description("One tap plays a favorite station.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: Now Playing widget (Home + Lock Screen)

struct NowPlayingWidgetView: View {
    var entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let s = entry.snapshot
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: s.isPlaying ? "waveform" : "radio").font(.caption)
                    Text(s.nowPlaying?.frequency ?? "—").font(.system(size: 12, weight: .bold)).minimumScaleFactor(0.6)
                }
            }
            .widgetURL(URL(string: "travelradio://toggle"))
            .containerBackground(for: .widget) { Color.clear }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(s.nowPlaying.map { "\($0.dial) \($0.call)" } ?? "TravelRadio", systemImage: s.isPlaying ? "waveform" : "radio")
                    .font(.headline).lineLimit(1)
                Text(s.song ?? (s.isPlaying ? "On the air" : "Tap to play")).font(.caption).lineLimit(2)
            }
            .widgetURL(URL(string: "travelradio://play"))
            .containerBackground(for: .widget) { Color.clear }
        case .accessoryInline:
            Text(s.nowPlaying.map { "📻 \($0.dial) \($0.call)" } ?? "📻 TravelRadio")
                .containerBackground(for: .widget) { Color.clear }
        default:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if let np = s.nowPlaying { DialChip(mini: np).frame(width: 54, height: 54) }
                    else { Image(systemName: "radio").font(.largeTitle).foregroundStyle(.orange) }
                    Spacer()
                    Button(intent: TogglePlaybackIntent()) {
                        Image(systemName: s.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 34))
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(s.isPlaying ? "Pause" : "Play")
                }
                Spacer(minLength: 0)
                Text(s.nowPlaying?.name ?? "TravelRadio").font(.headline).lineLimit(1)
                Text(s.song ?? s.nowPlaying?.dial ?? "Nothing playing").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if family != .systemSmall {
                    Button(intent: NextFavoriteIntent()) { Label("Next favorite", systemImage: "forward.fill").font(.caption) }
                        .buttonStyle(.plain)
                }
            }
            .containerBackground(for: .widget) {
                LinearGradient(colors: [(s.nowPlaying?.color ?? .orange).opacity(0.35), Color(.systemBackground)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }
}

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NowPlaying", provider: SnapshotProvider()) { NowPlayingWidgetView(entry: $0) }
            .configurationDisplayName("Now Playing")
            .description("The station and song on the air, with play and pause.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: Control Center / Lock Screen / Action button control

struct RadioControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.ahackersguide.travelradio.toggle") {
            ControlWidgetButton(action: TogglePlaybackIntent()) {
                let s = WidgetSnapshot.load()
                Label(s.isPlaying ? "Pause Radio" : "Play Radio", systemImage: s.isPlaying ? "pause.fill" : "radio")
            }
        }
        .displayName("Play or Pause Radio")
        .description("Starts your last station, or pauses it.")
    }
}

@main
struct TravelRadioWidgets: WidgetBundle {
    var body: some Widget {
        FavoritesWidget()
        NowPlayingWidget()
        RadioControl()
        RadioLiveActivity()
    }
}
