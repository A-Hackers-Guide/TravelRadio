import SwiftUI
import AVFoundation
import AVKit

/// Muted, looping, fill-the-screen music video preview (falls back to Ken Burns album art).
struct VideoBackground: UIViewRepresentable {
    var url: URL
    var muted = true

    final class PlayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var looper: AVPlayerLooper?
        var current: URL?
    }

    func makeUIView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.playerLayer.videoGravity = .resizeAspectFill
        v.backgroundColor = .black
        load(v)
        return v
    }

    func updateUIView(_ v: PlayerView, context: Context) {
        if v.current != url { load(v) }
        v.playerLayer.player?.isMuted = muted
    }

    private func load(_ v: PlayerView) {
        let item = AVPlayerItem(url: url)
        let q = AVQueuePlayer()
        q.isMuted = muted
        #if !os(visionOS)
        q.preventsDisplaySleepDuringVideoPlayback = false
        #endif
        q.audiovisualBackgroundPlaybackPolicy = .pauses
        v.looper = AVPlayerLooper(player: q, templateItem: item)
        v.playerLayer.player = q
        v.current = url
        q.play()
    }

    static func dismantleUIView(_ v: PlayerView, coordinator: ()) {
        v.playerLayer.player?.pause()
        v.looper = nil
        v.playerLayer.player = nil
    }
}

struct KenBurnsImage: View {
    var image: UIImage
    @State private var zoom = false
    var body: some View {
        GeometryReader { geo in
            Image(uiImage: image)
                .resizable().scaledToFill()
                .frame(width: geo.size.width, height: geo.size.height)
                .scaleEffect(zoom ? 1.25 : 1.05)
                .offset(x: zoom ? -20 : 20, y: zoom ? -30 : 10)
                .clipped()
                .onAppear { withAnimation(.easeInOut(duration: 18).repeatForever(autoreverses: true)) { zoom = true } }
        }
        .ignoresSafeArea()
    }
}

/// Plays 30-second song previews from Apple (pauses the radio while it plays).
@MainActor
@Observable
final class PreviewPlayer {
    static let shared = PreviewPlayer()
    private var player: AVPlayer?
    private(set) var playingID: String?
    private var resumeRadio = false
    private var endObserver: NSObjectProtocol?

    func toggle(_ song: SongInfo) {
        if playingID == song.id { stop(); return }
        guard let p = song.previewURL, let u = URL(string: p) else { return }
        if RadioPlayer.shared.isPlaying { resumeRadio = true; RadioPlayer.shared.pause() }
        player?.pause()
        let item = AVPlayerItem(url: u)
        player = AVPlayer(playerItem: item)
        playingID = song.id
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        player?.play()
    }

    func stop() {
        player?.pause()
        player = nil
        playingID = nil
        if resumeRadio { resumeRadio = false; RadioPlayer.shared.resume() }
    }
}

struct OpenInMenu: View {
    var song: SongInfo
    var body: some View {
        Menu {
            if let u = song.appleMusicSearchURL { Link(destination: u) { Label("Apple Music", systemImage: "music.note") } }
            if let u = song.spotifyURL { Link(destination: u) { Label("Spotify", systemImage: "dot.radiowaves.up.forward") } }
            if let u = song.youtubeMusicURL { Link(destination: u) { Label("YouTube Music", systemImage: "play.rectangle") } }
            if let u = song.youtubeVideoURL { Link(destination: u) { Label("Music video on YouTube", systemImage: "play.tv") } }
            if let u = song.amazonMusicURL { Link(destination: u) { Label("Amazon Music", systemImage: "cart") } }
            if let u = song.tidalURL { Link(destination: u) { Label("TIDAL", systemImage: "water.waves") } }
            if let u = song.deezerURL { Link(destination: u) { Label("Deezer", systemImage: "waveform") } }
            if let u = song.pandoraURL { Link(destination: u) { Label("Pandora", systemImage: "p.circle") } }
            Divider()
            if let u = song.geniusURL { Link(destination: u) { Label("Lyrics on Genius", systemImage: "text.quote") } }
            Button("Copy \"\(song.artist.isEmpty ? song.title : "\(song.artist) - \(song.title)")\"", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = song.artist.isEmpty ? song.title : "\(song.artist) - \(song.title)"
            }
        } label: {
            Image(systemName: "arrow.up.forward.app")
        }
    }
}

struct AddToPlaylistMenu<L: View>: View {
    var song: SongInfo
    @ViewBuilder var label: () -> L
    @Environment(PlaylistStore.self) private var lists

    var body: some View {
        Menu {
            Button("New Playlist…", systemImage: "plus") {
                let p = lists.create("My Road Trip Mix", emoji: "🚗")
                lists.add(song, to: p.id)
            }
            ForEach(lists.playlists) { p in
                Button("\(p.emoji) \(p.name)") { lists.add(song, to: p.id) }
            }
        } label: { label() }
    }
}

struct SongRow: View {
    var song: SongInfo
    var subtitle: String?
    @Environment(PreviewPlayer.self) private var preview

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                Image(systemName: "music.note").foregroundStyle(.secondary)
                if let a = song.artworkURL, let u = URL(string: a.replacingOccurrences(of: "1000x1000bb", with: "200x200bb")) {
                    AsyncImage(url: u) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text([song.artist, subtitle ?? song.album ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if song.previewURL != nil {
                Button { preview.toggle(song) } label: {
                    Image(systemName: preview.playingID == song.id ? "stop.circle.fill" : "play.circle")
                        .font(.title2).contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
            }
            OpenInMenu(song: song).buttonStyle(.plain)
        }
    }
}

struct PlaylistsSection: View {
    @Environment(PlaylistStore.self) private var lists
    @Environment(RadioPlayer.self) private var player
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        Section {
            ForEach(lists.playlists) { p in
                NavigationLink { PlaylistDetailView(id: p.id) } label: {
                    HStack {
                        Text(p.emoji).font(.title2).frame(width: 44, height: 44).background(.quaternary, in: .rect(cornerRadius: 10))
                        VStack(alignment: .leading) {
                            Text(p.name).font(.headline)
                            Text("\(p.songs.count) songs · \(p.stations.count) stations").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .onDelete { lists.playlists.remove(atOffsets: $0) }
            Button { naming = true } label: { Label("New playlist", systemImage: "plus") }
            if !player.songHistory.isEmpty {
                Button {
                    lists.makeFromHistory(player.songHistory, name: "Heard on the road · \(Date().formatted(date: .abbreviated, time: .omitted))")
                } label: { Label("Make a playlist from songs I've heard", systemImage: "wand.and.stars") }
            }
        } header: { Text("Playlists") }
        .alert("New playlist", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Create") { lists.create(newName); newName = "" }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct PlaylistDetailView: View {
    var id: Playlist.ID
    @Environment(PlaylistStore.self) private var lists
    @Environment(RadioPlayer.self) private var player
    @State private var renaming = false
    @State private var name = ""

    var body: some View {
        if let idx = lists.playlists.firstIndex(where: { $0.id == id }) {
            let p = lists.playlists[idx]
            List {
                Section {
                    VStack(spacing: 8) {
                        Text(p.emoji).font(.system(size: 64))
                        Text(p.name).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                        Text("\(p.songs.count) songs").foregroundStyle(.secondary)
                        HStack {
                            ShareLink(item: p.exportText) { Label("Share list", systemImage: "square.and.arrow.up") }
                                .buttonStyle(.liquidGlass)
                            Menu {
                                ShareLink("Plain text (for TuneMyMusic, SongShift, Soundiiz)", item: p.exportText)
                                ShareLink("CSV spreadsheet", item: p.csv)
                                Link("Open TuneMyMusic to import into Spotify / Apple Music", destination: URL(string: "https://www.tunemymusic.com/transfer")!)
                            } label: { Label("Export", systemImage: "arrow.up.doc") }
                                .buttonStyle(.liquidGlass)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                if !p.stations.isEmpty {
                    Section("Stations") {
                        ForEach(p.stations) { st in
                            NavigationLink(value: st) { StationRow(station: st, showDistance: false) }
                        }
                        .onDelete { lists.playlists[idx].stations.remove(atOffsets: $0) }
                    }
                }
                #if !APPSTORE
                if !p.recordingIDs.isEmpty {
                    Section("Recordings · plays offline") {
                        ForEach(p.recordingIDs, id: \.self) { rid in
                            if let r = RecordingStore.shared.recording(rid) { RecordingRow(recording: r) }
                        }
                        .onDelete { lists.playlists[idx].recordingIDs.remove(atOffsets: $0) }
                    }
                }
                #endif
                Section("Songs") {
                    if p.songs.isEmpty {
                        Text("Add songs from Now Playing or your listening history with the ＋ button.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(p.songs) { s in SongRow(song: s) }
                        .onDelete { lists.playlists[idx].songs.remove(atOffsets: $0) }
                        .onMove { lists.playlists[idx].songs.move(fromOffsets: $0, toOffset: $1) }
                }
                Section {
                    Text("Playlists are saved on this device and work offline. Use the ↗︎ button on a song to open it in Apple Music, Spotify, YouTube Music, Amazon Music, TIDAL, Deezer or Pandora, or export the whole list to transfer it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(p.name)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Station.self) { StationDetailView(station: $0) }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { name = p.name; renaming = true } label: { Image(systemName: "pencil") }
                    EditButton()
                }
            }
            .alert("Rename", isPresented: $renaming) {
                TextField("Name", text: $name)
                Button("Save") { lists.playlists[idx].name = name }
                Button("Cancel", role: .cancel) {}
            }
        } else {
            ContentUnavailableView("Playlist deleted", systemImage: "music.note.list")
        }
    }
}
