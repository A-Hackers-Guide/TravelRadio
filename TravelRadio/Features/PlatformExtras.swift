import SwiftUI

/// SharePlay button: offer the station to the people on your FaceTime call.
struct ListenTogetherButton: View {
    var station: Station
    @State private var shared = ListenTogether.shared

    var body: some View {
        Button {
            if shared.active { shared.leave() } else { Task { await shared.share(station) } }
        } label: {
            Image(systemName: shared.active ? "shareplay.slash" : "shareplay")
                .frame(width: 38, height: 38)
                .overlay(alignment: .topTrailing) {
                    if shared.participants > 1 {
                        Text("\(shared.participants)").font(.caption2.weight(.bold))
                            .padding(3).background(.green, in: .circle).offset(x: 4, y: -4)
                    }
                }
        }
        .buttonStyle(.liquidGlass).buttonBorderShape(.circle)
        .accessibilityLabel(shared.active ? "Stop listening together" : "Listen together with SharePlay")
    }
}

#if os(visionOS)
/// Vision Pro: the mini player floats under the main window, with buttons to pop out
/// a Now Playing window and a station map window.
struct VisionPlayerOrnament: View {
    @Binding var showPlayer: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 14) {
            MiniPlayer(showPlayer: $showPlayer)
                .frame(width: 440, height: 56)
            Button { openWindow(id: VisionWindows.nowPlaying) } label: { Image(systemName: "rectangle.portrait.on.rectangle.portrait") }
                .help("Open Now Playing in its own window")
                .accessibilityLabel("Open Now Playing window")
            Button { openWindow(id: VisionWindows.stationMap) } label: { Image(systemName: "map") }
                .help("Open the station map in its own window")
                .accessibilityLabel("Open station map window")
        }
        .padding(12)
        .glassBackgroundEffect()
    }
}
#endif
