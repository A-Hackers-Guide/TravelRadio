import SwiftUI
import AVKit

#if os(visionOS)
/// Vision Pro routes audio from Control Center, so there's no in-app picker.
struct AirPlayButton: View {
    var tint: UIColor = .label
    var body: some View { Image(systemName: "airplayaudio").foregroundStyle(Color(tint)).accessibilityHidden(true) }
}
#else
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
#endif

struct MiniPlayer: View {
    @Environment(RadioPlayer.self) private var player
    #if os(visionOS)
    private var isInline: Bool { false }
    #else
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    private var isInline: Bool { placement == .inline }
    #endif
    #if !APPSTORE
    @Environment(GeneratedStationPlayer.self) private var gen
    #endif
    @Environment(Scanner.self) private var scanner
    @Binding var showPlayer: Bool

    private var generatorActive: Bool {
        #if !APPSTORE
        gen.profile != nil && gen.current != nil
        #else
        false
        #endif
    }

    @ViewBuilder private var generatorBar: some View {
        #if !APPSTORE
        if let p = gen.profile, let item = gen.current {
            HStack(spacing: 10) {
                Image(systemName: item.kind == .imaging ? "megaphone.fill" : "wand.and.sparkles")
                    .font(.title3).foregroundStyle(.purple).frame(width: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if !isInline {
                        Text("\(p.name) · generated").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Button { gen.toggle() } label: { Image(systemName: gen.isPlaying ? "pause.fill" : "play.fill") }
                    .buttonStyle(.plain).frame(width: 28)
                Button { gen.skip() } label: { Image(systemName: "forward.fill") }
                    .buttonStyle(.plain).frame(width: 28)
            }
            .padding(.horizontal, 14)
        }
        #endif
    }

    var body: some View {
        if scanner.active, let st = scanner.current {
            HStack(spacing: 10) {
                Text("SCAN")
                    .font(.caption2.weight(.heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.red, in: .capsule)
                    .symbolEffect(.pulse)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(st.dialLabel) · \(st.displayName)").font(.subheadline.weight(.semibold)).lineLimit(1)
                        .contentTransition(.numericText())
                    if let a = scanner.dwellStart, let b = scanner.dwellEnd {
                        ProgressView(timerInterval: a...b, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                            .progressViewStyle(.linear).tint(.red)
                    } else if !isInline {
                        Text("Tuning \(scanner.position + 1) of \(scanner.total)…").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .animation(.snappy, value: st.id)
                Spacer(minLength: 0)
                Button { scanner.hold(); Store.shared.noteRecent(st) } label: { Text("Stop here").font(.subheadline.weight(.semibold)) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop scanning here")
                Button { scanner.skip() } label: { Image(systemName: "forward.end.fill") }
                    .buttonStyle(.plain).frame(width: 28)
                    .accessibilityLabel("Next station")
            }
            .padding(.horizontal, 14)
        } else if generatorActive {
            generatorBar
        } else if let st = player.station {
            HStack(spacing: 10) {
                Button { showPlayer = true } label: {
                HStack(spacing: 10) {
                StationArt(station: st, stream: player.stream, size: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text(player.nowPlaying ?? player.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if !isInline {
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
                if !isInline {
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
    @State private var savingRecording = false
    #if !APPSTORE
    @Environment(ClipRecorder.self) private var recorder
    #endif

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
                    #if !APPSTORE
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            if recorder.isRecording { savingRecording = true }
                            else if let s = player.stream { Task { await recorder.start(station: st, stream: s) } }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: recorder.isRecording ? "stop.circle.fill" : "record.circle")
                                    .foregroundStyle(.red)
                                    .symbolEffect(.pulse, isActive: recorder.isRecording)
                                if let start = recorder.startedAt { Text(start, style: .timer).font(.caption).monospacedDigit() }
                            }
                        }
                        .accessibilityLabel(recorder.isRecording ? "Stop recording" : "Record")
                    }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    #endif
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showDetail = true } label: { Image(systemName: "info.circle") }
                    }
                }
                #if !APPSTORE
                .sheet(isPresented: $savingRecording) { SaveRecordingSheet() }
                #endif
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
            if MediaPolicy.musicVideos, store.settings.showVideos, let v = player.songInfo?.videoPreviewURL, let u = URL(string: v) {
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
        LiveVisualizer().frame(height: 26)
            .opacity(player.state == .playing ? 1 : 0)
            .animation(.easeInOut, value: player.state)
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
            #if !APPSTORE
            if let e = recorder.lastError {
                Text(e).font(.caption).foregroundStyle(.orange)
            }
            #endif
            if player.mutedForFilter {
                Label("Muted by your filter until the next song", systemImage: "speaker.slash.fill")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .liquidGlass(.regular.tint(.red.opacity(0.4)), in: .capsule)
            }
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
        GlassGroup(spacing: 24) {
            HStack(spacing: 24) {
                Button { player.previous() } label: { Image(systemName: "backward.fill").font(.title).frame(width: 64, height: 64) }
                    .buttonStyle(.liquidGlass).buttonBorderShape(.circle)
                Button { player.togglePlayPause() } label: {
                    Group {
                        if player.state == .loading { ProgressView().controlSize(.large) }
                        else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").contentTransition(.symbolEffect(.replace)) }
                    }
                    .font(.system(size: 40)).frame(width: 92, height: 92)
                }
                .buttonStyle(.liquidGlassProminent).buttonBorderShape(.circle)
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.title).frame(width: 64, height: 64) }
                    .buttonStyle(.liquidGlass).buttonBorderShape(.circle)
            }
        }
        .sensoryFeedback(.impact, trigger: player.station?.id)
    }

    private func extras(_ st: Station) -> some View {
        HStack(spacing: 8) {
            Button { store.toggleFavorite(st) } label: {
                Image(systemName: store.isFavorite(st) ? "star.fill" : "star")
                    .symbolEffect(.bounce, value: store.isFavorite(st))
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(.liquidGlass).buttonBorderShape(.circle)
            .accessibilityLabel(store.isFavorite(st) ? "Remove from favorites" : "Add to favorites")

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
                .frame(minWidth: 38, minHeight: 38)
                .padding(.horizontal, player.sleepEnd == nil ? 0 : 8)
            }
            .buttonStyle(.liquidGlass)
            .accessibilityLabel(player.sleepEnd == nil ? "Sleep timer" : "Sleep timer on")

            AirPlayButton(tint: .white)
                .frame(width: 38, height: 38)
                .liquidGlass(.regular.interactive(), in: .circle)

            ListenTogetherButton(station: st)

            ShareLink(item: player.nowPlaying.map { "🎶 \($0) on \(st.callSign) \(st.dialLabel) — via TravelRadio" } ?? shareText(st)) {
                Image(systemName: "square.and.arrow.up").frame(width: 38, height: 38)
            }
            .buttonStyle(.liquidGlass).buttonBorderShape(.circle)
            .accessibilityLabel("Share")

            if let song = currentSong {
                AddToPlaylistMenu(song: song) {
                    Image(systemName: "text.badge.plus").frame(width: 38, height: 38)
                }
                .buttonStyle(.liquidGlass).buttonBorderShape(.circle)
                OpenInMenu(song: song)
                    .frame(width: 38, height: 38)
                    .liquidGlass(.regular.interactive(), in: .circle)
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
                    chip(StreamService.hdLabel(hd), active: player.stream?.url == hd.url) { player.play(st, stream: hd) }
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
        .liquidGlass(active ? .regular.tint(.blue.opacity(0.5)).interactive() : .regular.interactive(), in: .capsule)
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
            .liquidGlass(.regular, in: .rect(cornerRadius: 22))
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
