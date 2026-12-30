import WidgetKit
import SwiftUI

struct ComplicationEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot
}

struct ComplicationProvider: TimelineProvider {
    func placeholder(in context: Context) -> ComplicationEntry { ComplicationEntry(date: .now, snapshot: .placeholder) }
    func getSnapshot(in context: Context, completion: @escaping (ComplicationEntry) -> Void) {
        let s = WidgetSnapshot.load()
        completion(ComplicationEntry(date: .now, snapshot: context.isPreview && s.nowPlaying == nil ? .placeholder : s))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ComplicationEntry>) -> Void) {
        completion(Timeline(entries: [ComplicationEntry(date: .now, snapshot: WidgetSnapshot.load())], policy: .never))
    }
}

struct NowPlayingComplication: View {
    var entry: ComplicationEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let s = entry.snapshot
        let np = s.nowPlaying ?? s.favorites.first
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: s.isPlaying ? "waveform" : "radio").font(.system(size: 12, weight: .semibold))
                        Text(np?.frequency ?? "FM").font(.system(size: 13, weight: .heavy)).minimumScaleFactor(0.5)
                    }
                }
            case .accessoryCorner:
                Image(systemName: "radio").font(.title3)
                    .widgetLabel { Text(np.map { "\($0.dial)" } ?? "Radio") }
            case .accessoryInline:
                Text(np.map { "\($0.dial) \($0.call)" } ?? "TravelRadio")
            default:
                VStack(alignment: .leading, spacing: 1) {
                    Label(np.map { "\($0.dial) \($0.call)" } ?? "TravelRadio", systemImage: s.isPlaying ? "waveform" : "radio")
                        .font(.headline).lineLimit(1).widgetAccentable()
                    Text(s.song ?? (s.isPlaying ? "On the air" : (np == nil ? "Tap to find stations" : "Tap to play")))
                        .font(.caption).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .widgetURL(np.map { URL(string: "travelradio://play?id=\($0.id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")") } ?? URL(string: "travelradio://play"))
        .containerBackground(for: .widget) { Color.clear }
    }
}

struct NowPlayingComplicationWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WatchNowPlaying", provider: ComplicationProvider()) { NowPlayingComplication(entry: $0) }
            .configurationDisplayName("TravelRadio")
            .description("What's on, and one tap to play your last station.")
            .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryCorner, .accessoryInline])
    }
}

struct FavoriteComplication: View {
    var entry: ComplicationEntry
    var body: some View {
        let favs = entry.snapshot.favorites.prefix(3)
        HStack(spacing: 4) {
            ForEach(Array(favs)) { m in
                VStack(spacing: 0) {
                    Text(m.frequency).font(.system(size: 13, weight: .heavy)).minimumScaleFactor(0.5)
                    Text(m.call).font(.system(size: 8)).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
            if favs.isEmpty { Text("No favorites yet").font(.caption) }
        }
        .widgetURL(URL(string: "travelradio://play"))
        .containerBackground(for: .widget) { Color.clear }
    }
}

struct FavoritesComplicationWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WatchFavorites", provider: ComplicationProvider()) { FavoriteComplication(entry: $0) }
            .configurationDisplayName("Favorite Stations")
            .description("Your first three favorites at a glance.")
            .supportedFamilies([.accessoryRectangular])
    }
}

@main
struct TravelRadioComplications: WidgetBundle {
    var body: some Widget {
        NowPlayingComplicationWidget()
        FavoritesComplicationWidget()
    }
}
