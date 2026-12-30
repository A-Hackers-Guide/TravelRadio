import ActivityKit
import WidgetKit
import SwiftUI
import AppIntents

struct RadioLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RadioActivityAttributes.self) { context in
            HStack(spacing: 12) {
                chip(context.attributes).frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.name).font(.headline).lineLimit(1)
                    Text(context.state.song ?? "\(context.attributes.dial) · \(context.attributes.call)")
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    if let end = context.state.sleepEnd {
                        Label { Text(end, style: .timer) } icon: { Image(systemName: "moon.zzz.fill") }
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(intent: TogglePlaybackIntent()) {
                    Image(systemName: context.state.isPlaying ? "pause.fill" : "play.fill").font(.title2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(context.state.isPlaying ? "Pause" : "Play")
                Button(intent: NextFavoriteIntent()) { Image(systemName: "forward.fill").font(.title3) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Next favorite")
            }
            .padding()
            .activityBackgroundTint(color(context.attributes).opacity(0.25))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { chip(context.attributes).frame(width: 46, height: 46) }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(context.attributes.name).font(.headline).lineLimit(1)
                        Text(context.state.song ?? context.attributes.dial).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Button(intent: TogglePlaybackIntent()) {
                        Image(systemName: context.state.isPlaying ? "pause.fill" : "play.fill").font(.title2)
                    }
                    .buttonStyle(.plain)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Button(intent: NextFavoriteIntent()) { Label("Next favorite", systemImage: "forward.fill") }
                            .buttonStyle(.plain).font(.caption)
                        Spacer()
                        if let end = context.state.sleepEnd {
                            Label { Text(end, style: .timer) } icon: { Image(systemName: "moon.zzz.fill") }.font(.caption)
                        }
                    }
                }
            } compactLeading: {
                Text(context.attributes.dial.components(separatedBy: " ").first ?? "").font(.caption.weight(.heavy))
                    .foregroundStyle(color(context.attributes))
            } compactTrailing: {
                Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill").foregroundStyle(color(context.attributes))
            } minimal: {
                Image(systemName: "radio").foregroundStyle(color(context.attributes))
            }
            .widgetURL(URL(string: "travelradio://play?id=\(context.attributes.stationID)"))
        }
    }

    private func color(_ a: RadioActivityAttributes) -> Color {
        WidgetSnapshot.Mini(id: a.stationID, call: a.call, name: a.name, dial: a.dial, band: "", frequency: "", colorName: a.colorName).color
    }

    private func chip(_ a: RadioActivityAttributes) -> some View {
        Text(a.dial.components(separatedBy: " ").first ?? "")
            .font(.headline.weight(.heavy)).monospacedDigit().minimumScaleFactor(0.5)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(color(a).gradient, in: .rect(cornerRadius: 12))
    }
}
