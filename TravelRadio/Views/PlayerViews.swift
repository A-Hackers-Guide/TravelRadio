import SwiftUI
import AVKit

struct AirPlayButton: UIViewRepresentable {
    var tint: UIColor = .label
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = false
        v.tintColor = tint
        v.activeTintColor = .systemBlue
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) { v.tintColor = tint }
}

struct MiniPlayer: View {
    @Environment(RadioPlayer.self) private var player
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Binding var showPlayer: Bool

    var body: some View {
        if let st = player.station {
            HStack(spacing: 10) {
                Button { showPlayer = true } label: {
                HStack(spacing: 10) {
                StationArt(station: st, stream: player.stream, size: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text(player.nowPlaying ?? player.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if placement != .inline {
                        Text(player.nowPlaying == nil ? player.subtitle : "\(player.title) · \(st.dialLabel)")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .contentTransition(.opacity)
                .animation(.easeInOut, value: player.nowPlaying)
                Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button { player.togglePlayPause() } label: {
                    if player.state == .loading { ProgressView() }
                    else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").contentTransition(.symbolEffect(.replace)) }
                }
                .buttonStyle(.plain)
                .frame(width: 28)
                if placement != .inline {
                    Button { player.next() } label: { Image(systemName: "forward.fill") }
                        .buttonStyle(.plain)
                        .frame(width: 28)
                }
            }
            .padding(.horizontal, 14)
        } else {
            HStack {
                Image(systemName: "radio").foregroundStyle(.secondary)
                Text("Pick a station to start listening").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 14)
        }
    }
}

struct NowPlayingView: View {
    @Environment(RadioPlayer.self) private var player
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var showDetail = false

    var body: some View {
        NavigationStack {
            if let st = player.station {
                ZStack {
                    background(st)
                    ScrollView {
                        VStack(spacing: 22) {
                            art(st)
                            titles(st)
                            transport
                            extras(st)
                            if !st.hdStreams.isEmpty || player.stream != st.stream { channelSwitcher(st) }
                            history
                        }
                        .padding()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { Image(systemName: "chevron.down") }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showDetail = true } label: { Image(systemName: "info.circle") }
                    }
                }
                .sheet(isPresented: $showDetail) {
                    NavigationStack { StationDetailView(station: st) }
                }
            } else {
                ContentUnavailableView("Nothing playing", systemImage: "radio", description: Text("Pick a station from Nearby or the Dial."))
            }
        }
    }

    @ViewBuilder private func background(_ st: Station) -> some View {
        ZStack {
            AuroraBackground(color: st.band.color)
            if store.settings.showVideos, let v = player.songInfo?.videoPreviewURL, let u = URL(string: v) {
                VideoBackground(url: u, muted: !store.settings.videoSound)
                    .ignoresSafeArea()
                    .transition(.opacity)
            } else if store.settings.albumArt, let img = player.songArtwork {
                KenBurnsImage(image: img)
                    .blur(radius: 18)
                    .transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.35), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
        .animation(.easeInOut(duration: 1.2), value: player.songInfo)
    }

    @ViewBuilder private func art(_ st: Station) -> some View {
        Group {
            if store.settings.albumArt, let img = player.songArtwork {
                Image(uiImage: img).resizable().scaledToFill().frame(width: 260, height: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .transition(.scale.combined(with: .opacity))
            } else {
                StationArt(station: st, stream: player.stream, size: 260)
            }
        }
        .animation(.spring, value: player.songArtwork)
            .scaleEffect(player.state == .playing ? 1 : 0.86)
            .shadow(color: .black.opacity(0.4), radius: player.state == .playing ? 30 : 10, y: 16)
            .animation(.spring(response: 0.5, dampingFraction: 0.65), value: player.state)
            .padding(.top, 10)
            .overlay(alignment: .bottom) {
                if player.state == .playing { LiveVisualizer().frame(height: 26).offset(y: 22) }
            }
    }

    private func titles(_ st: Station) -> some View {
        VStack(spacing: 6) {
            if let info = player.songInfo {
                Text(info.title).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                    .transition(.push(from: .bottom)).id(info.id)
                if !info.artist.isEmpty {
                    Text(info.artist).font(.title3).foregroundStyle(.white.opacity(0.85))
                }
                Text([info.album, info.releaseYear, info.genre].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
            } else if let np = player.nowPlaying {
                Text(np).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                    .transition(.push(from: .bottom))
                    .id(np)
            }
            Text(player.title).font(player.nowPlaying == nil ? .title2.weight(.bold) : .headline)
                .foregroundStyle(player.nowPlaying == nil ? .primary : .secondary)
            Text(player.subtitle).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Circle().fill(player.state == .playing ? .red : .gray).frame(width: 8, height: 8)
                    .symbolEffect(.pulse)
                Text(stateText).font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
        }
        .animation(.spring, value: player.nowPlaying)
        .foregroundStyle(.white)
    }

    private var stateText: String {
        switch player.state {
        case .playing: "LIVE"
        case .loading: "TUNING…"
        case .paused: "PAUSED"
        case .idle: "STOPPED"
        case .failed(let m): m
        }
    }

    private var transport: some View {
        GlassEffectContainer(spacing: 24) {
            HStack(spacing: 24) {
                Button { player.previous() } label: { Image(systemName: "backward.fill").font(.title).frame(width: 64, height: 64) }
                    .buttonStyle(.glass).buttonBorderShape(.circle)
                Button { player.togglePlayPause() } label: {
                    Group {
                        if player.state == .loading { ProgressView().controlSize(.large) }
                        else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").contentTransition(.symbolEffect(.replace)) }
                    }
                    .font(.system(size: 40)).frame(width: 92, height: 92)
                }
                .buttonStyle(.glassProminent).buttonBorderShape(.circle)
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.title).frame(width: 64, height: 64) }
                    .buttonStyle(.glass).buttonBorderShape(.circle)
            }
        }
        .sensoryFeedback(.impact, trigger: player.station?.id)
    }

    private func extras(_ st: Station) -> some View {
        HStack(spacing: 14) {
            Button { store.toggleFavorite(st) } label: {
                Image(systemName: store.isFavorite(st) ? "star.fill" : "star")
                    .symbolEffect(.bounce, value: store.isFavorite(st))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle)

            Menu {
                if player.sleepEnd != nil { Button("Cancel sleep timer", role: .destructive) { player.setSleep(minutes: nil) } }
                ForEach([5, 15, 30, 45, 60, 90, 120], id: \.self) { m in
                    Button("\(m) minutes") { player.setSleep(minutes: m) }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: player.sleepEnd == nil ? "moon.zzz" : "moon.zzz.fill")
                    if let end = player.sleepEnd { Text(end, style: .timer).monospacedDigit().font(.caption) }
                }
                .frame(minWidth: 44, minHeight: 44)
                .padding(.horizontal, player.sleepEnd == nil ? 0 : 8)
            }
            .buttonStyle(.glass)

            AirPlayButton(tint: .white)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)

            ShareLink(item: player.nowPlaying.map { "🎶 \($0) on \(st.callSign) \(st.dialLabel) — via TravelRadio" } ?? shareText(st)) {
                Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle)

            if let song = currentSong {
                AddToPlaylistMenu(song: song) {
                    Image(systemName: "text.badge.plus").frame(width: 44, height: 44)
                }
                .buttonStyle(.glass).buttonBorderShape(.circle)
                OpenInMenu(song: song)
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
        }
        .foregroundStyle(.white)
    }

    private var currentSong: SongInfo? {
        if let i = player.songInfo { return i }
        guard let np = player.nowPlaying, SongInfoService.looksLikeSong(np) else { return nil }
        let parts = SongInfoService.split(np)
        return SongInfo(raw: np, title: parts.title, artist: parts.artist)
    }

    private func channelSwitcher(_ st: Station) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                if let main = st.stream {
                    chip(main.name.isEmpty ? "Main" : "Main", active: player.stream?.url == main.url) { player.play(st, stream: main) }
                }
                ForEach(st.hdStreams, id: \.url) { hd in
                    chip("HD\(StreamService.hdNumber(hd.name) ?? 2) · \(hd.name)", active: player.stream?.url == hd.url) { player.play(st, stream: hd) }
                }
                if let s = player.stream, s.url != st.stream?.url, !st.hdStreams.contains(s) {
                    chip(s.name, active: true) {}
                }
            }
        }
        .scrollClipDisabled()
    }

    private func chip(_ text: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.caption.weight(.semibold)).lineLimit(1).padding(.horizontal, 12).padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .glassEffect(active ? .regular.tint(.blue.opacity(0.5)).interactive() : .regular.interactive(), in: .capsule)
    }

    @ViewBuilder private var history: some View {
        let recent = player.songHistory.prefix(8)
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recently heard").font(.headline)
                ForEach(recent) { s in
                    HStack {
                        Image(systemName: "music.note").foregroundStyle(.secondary)
                        VStack(alignment: .leading) {
                            Text(s.title).font(.subheadline).lineLimit(1)
                            Text("\(s.station) · \(s.date, style: .time)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
        }
    }
}

/// Decorative bouncing bars (radio streams don't expose a waveform without heavy tapping).
struct LiveVisualizer: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<18, id: \.self) { i in
                    let v = 0.25 + 0.75 * abs(sin(t * (2.1 + Double(i % 5) * 0.7) + Double(i) * 1.3))
                    Capsule().fill(.white.opacity(0.85)).frame(width: 4, height: 26 * v)
                }
            }
        }
    }
}
