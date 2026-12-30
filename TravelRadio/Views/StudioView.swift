#if !APPSTORE
// Sideload build only: compiled out of the App Store build (see STORE.md).
import SwiftUI
import AVFoundation
import Charts

@MainActor
@Observable
final class RecordingPlayer {
    static let shared = RecordingPlayer()
    private var player: AVAudioPlayer?
    private(set) var playingID: UUID?

    func toggle(_ r: Recording) {
        if playingID == r.id { player?.stop(); playingID = nil; return }
        if RadioPlayer.shared.isPlaying { RadioPlayer.shared.pause() }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player = try? AVAudioPlayer(contentsOf: r.url)
        player?.play()
        playingID = player == nil ? nil : r.id
        let id = r.id
        let d = r.duration
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(1, d) * 1_000_000_000))
            if self?.playingID == id { self?.playingID = nil }
        }
    }
}

struct StudioView: View {
    @Environment(GeneratorEngine.self) private var engine
    @Environment(GeneratedStationPlayer.self) private var gen
    @Environment(RecordingStore.self) private var recordings
    @State private var creating = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Radio Generator", systemImage: "wand.and.sparkles").font(.title3.weight(.bold))
                        Text("Pair a playlist with a station. While you listen (or just keep the app open), TravelRadio studies the station: how many songs it plays between breaks, how long breaks run, and when it IDs itself. It keeps only short station IDs, jingles and DJ breaks, compresses them, throws the music away, and then plays your playlist the way that station would.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                if let p = gen.profile, let cur = gen.current {
                    Section("On air now") { NowRunningCard(profile: p, item: cur) }
                }
                Section {
                    ForEach(engine.profiles) { p in
                        NavigationLink { GeneratorDetailView(id: p.id) } label: { GeneratorRow(profile: p) }
                    }
                    .onDelete { idx in idx.map { engine.profiles[$0].id }.forEach(engine.delete) }
                    Button { creating = true } label: { Label("New generated station", systemImage: "plus.circle.fill") }
                } header: { Text("Your stations") }
                RecordingsSection()
            }
            .navigationTitle("Studio")
            .sheet(isPresented: $creating) { NewGeneratorView() }
        }
    }
}

struct GeneratorRow: View {
    var profile: RadioGeneratorProfile
    @Environment(GeneratorEngine.self) private var engine
    var body: some View {
        HStack(spacing: 12) {
            StationArt(station: profile.station, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(profile.name).font(.headline)
                Text("Learning from \(profile.station.callSign) · \(profile.clipIDs.count) clip\(profile.clipIDs.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                ProgressView(value: profile.clock.confidence).tint(.purple)
            }
            if engine.activeLearnerID == profile.id {
                Image(systemName: "ear.fill").foregroundStyle(.purple).symbolEffect(.pulse)
            }
        }
    }
}

struct NowRunningCard: View {
    var profile: RadioGeneratorProfile
    var item: RundownItem
    @Environment(GeneratedStationPlayer.self) private var gen
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: item.kind == .imaging ? "megaphone.fill" : "music.note")
                    .font(.title2).foregroundStyle(.purple)
                VStack(alignment: .leading) {
                    Text(item.title).font(.headline).lineLimit(1)
                    Text("\(item.subtitle) · \(profile.name)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack {
                Button { gen.toggle() } label: { Image(systemName: gen.isPlaying ? "pause.fill" : "play.fill").frame(width: 30) }
                    .buttonStyle(.liquidGlassProminent)
                Button { gen.skip() } label: { Image(systemName: "forward.fill").frame(width: 30) }.buttonStyle(.liquidGlass)
                Button(role: .destructive) { gen.stop() } label: { Image(systemName: "stop.fill").frame(width: 30) }.buttonStyle(.liquidGlass)
            }
            let upcoming = gen.rundown.dropFirst(gen.index + 1).prefix(4)
            if !upcoming.isEmpty {
                Text("Up next").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                ForEach(Array(upcoming)) { u in
                    Label(u.title, systemImage: u.kind == .imaging ? "megaphone" : "music.note").font(.caption).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct GeneratorDetailView: View {
    var id: UUID
    @Environment(GeneratorEngine.self) private var engine
    @Environment(GeneratedStationPlayer.self) private var gen
    @Environment(RecordingStore.self) private var recordings
    @Environment(RecordingPlayer.self) private var recPlayer
    @Environment(RadioPlayer.self) private var radio
    @State private var message: String?

    var body: some View {
        if let i = engine.profiles.firstIndex(where: { $0.id == id }) {
            let p = engine.profiles[i]
            List {
                Section {
                    VStack(spacing: 8) {
                        StationArt(station: p.station, size: 90)
                        Text(p.name).font(.title2.weight(.bold))
                        Text("Styled after \(p.station.callSign) \(p.station.dialLabel)").foregroundStyle(.secondary)
                        Text(p.lastStatus).font(.caption).foregroundStyle(.secondary)
                        if engine.activeLearnerID == p.id, let note = engine.learnerNote {
                            Label(note, systemImage: "ear").font(.caption.weight(.semibold)).foregroundStyle(.purple)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    GlassGroup {
                        HStack {
                            Button {
                                if !gen.run(p, offlineOnly: false) { message = "Add songs with previews or recordings to the playlist first." }
                            } label: { Label("Run station", systemImage: "play.fill").frame(maxWidth: .infinity) }
                                .buttonStyle(.liquidGlassProminent)
                            Button {
                                if !gen.run(p, offlineOnly: true) { message = "Offline mode needs recordings in the playlist." }
                            } label: { Label("Offline", systemImage: "airplane").frame(maxWidth: .infinity) }
                                .buttonStyle(.liquidGlass)
                        }
                    }
                    if let message { Text(message).font(.caption).foregroundStyle(.orange) }
                }
                .listRowBackground(Color.clear)

                Section("Learning") {
                    Toggle("Learn when I listen to \(p.station.callSign)", isOn: Binding(get: { p.learning }, set: { v in engine.profiles[i].learning = v; engine.evaluate() }))
                    Toggle("Also learn whenever the app is open", isOn: Binding(get: { p.learnWhileAppOpen }, set: { v in engine.profiles[i].learnWhileAppOpen = v; engine.evaluate() }))
                    Button("Listen to \(p.station.callSign) now") { radio.play(p.station, stream: p.stream) }
                }

                Section("Format clock") {
                    clockChart(p.clock)
                    Text(p.clock.summary).font(.subheadline)
                    FactRow(label: "Average song", value: "\(Int(p.clock.avgSongSeconds / 60))m \(Int(p.clock.avgSongSeconds) % 60)s")
                    FactRow(label: "Songs heard", value: "\(p.clock.observedSongs)")
                    FactRow(label: "Breaks heard", value: "\(p.clock.observedBreaks)")
                    FactRow(label: "Time studied", value: WrappedView.duration(p.clock.observedSeconds))
                    ProgressView("Confidence", value: p.clock.confidence).tint(.purple)
                }

                let clips = p.clipIDs.compactMap { recordings.recording($0) }
                if clips.isEmpty {
                    Section("The station's sound") {
                        Text("Station IDs, features (like a Verse of the Day), DJ breaks and news bits appear here as the station airs them. Songs and ads are never kept.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(SegmentCategory.allCases.filter { c in clips.contains { $0.cat == c } }) { c in
                    Section {
                        ForEach(clips.filter { $0.cat == c }.reversed()) { RecordingRow(recording: $0) }
                    } header: { Label(c.label + "s", systemImage: c.symbol) }
                }

                if !p.events.isEmpty {
                    Section("What it heard") {
                        ForEach(Array(p.events.suffix(25).reversed().enumerated()), id: \.offset) { _, e in
                            HStack {
                                Image(systemName: e.kind == .song ? "music.note" : "megaphone").foregroundStyle(e.kind == .song ? Color.orange : Color.purple)
                                Text(e.title).font(.caption).lineLimit(1)
                                Spacer()
                                Text("\(Int(e.duration))s").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    ShareLink("Share station instructions (JSON)", item: engine.exportInstructions(p))
                    Button("Delete this generated station", role: .destructive) { engine.delete(p.id) }
                }
            }
            .navigationTitle(p.name)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("Deleted", systemImage: "trash")
        }
    }

    private func clockChart(_ c: FormatClock) -> some View {
        let breakShare = c.avgBreakSeconds / (c.avgBreakSeconds + c.avgSongSeconds * max(1, c.songsPerBreak))
        let data = [("Music", 1 - breakShare, Color.orange), ("Talk & breaks", breakShare, Color.purple)]
        return Chart(data, id: \.0) { item in
            SectorMark(angle: .value("Share", item.1), innerRadius: .ratio(0.6), angularInset: 2)
                .foregroundStyle(item.2)
                .annotation(position: .overlay) { Text("\(Int(item.1 * 100))%").font(.caption2.bold()).foregroundStyle(.white) }
        }
        .chartLegend(position: .trailing)
        .frame(height: 150)
    }
}

struct NewGeneratorView: View {
    @Environment(GeneratorEngine.self) private var engine
    @Environment(PlaylistStore.self) private var lists
    @Environment(Store.self) private var store
    @Environment(StationsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var playlistID: UUID?
    @State private var stationID: String?
    @State private var learnOpen = false

    var stations: [Station] {
        var seen = Set<String>()
        return (store.favorites + store.recents + model.stations).filter { $0.stream != nil && seen.insert($0.id).inserted }
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (e.g. My Road Trip FM)", text: $name)
                Section("Playlist") {
                    if lists.playlists.isEmpty {
                        Button("Create a playlist") { playlistID = lists.create("My Mix").id }
                    }
                    Picker("Playlist", selection: $playlistID) {
                        Text("Choose…").tag(UUID?.none)
                        ForEach(lists.playlists) { Text("\($0.emoji) \($0.name)").tag(UUID?.some($0.id)) }
                    }
                }
                Section("Station to learn from") {
                    Picker("Station", selection: $stationID) {
                        Text("Choose…").tag(String?.none)
                        ForEach(stations.prefix(80)) { st in
                            Text("\(st.callSign) · \(st.friendlyName ?? st.dialLabel)").tag(String?.some(st.id))
                        }
                    }
                    Toggle("Learn whenever the app is open", isOn: $learnOpen)
                    Text("Learning while the app is open uses mobile data (about 30–60 MB an hour).").font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("New generated station")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        guard let pid = playlistID, let pl = lists.playlists.first(where: { $0.id == pid }),
                              let st = stations.first(where: { $0.id == stationID }) else { return }
                        if var p = engine.create(name: name, playlist: pl, station: st) {
                            p.learnWhileAppOpen = learnOpen
                            if let i = engine.profiles.firstIndex(where: { $0.id == p.id }) { engine.profiles[i] = p }
                            engine.evaluate()
                        }
                        dismiss()
                    }
                    .disabled(playlistID == nil || stationID == nil)
                }
            }
        }
    }
}

struct RecordingRow: View {
    var recording: Recording
    @Environment(RecordingPlayer.self) private var player
    var body: some View {
        HStack(spacing: 10) {
            Button { player.toggle(recording) } label: {
                Image(systemName: player.playingID == recording.id ? "stop.circle.fill" : "play.circle.fill").font(.title2)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(recording.name).font(.subheadline).lineLimit(1)
                HStack(spacing: 4) {
                    Image(systemName: recording.cat.symbol)
                    Text("\(recording.kindLabel) · \(Int(recording.duration))s · \(ByteCountFormatter.string(fromByteCount: Int64(recording.bytes), countStyle: .file))")
                    if let n = recording.heardCount, n > 1 { Text("· heard ×\(n)").foregroundStyle(.purple) }
                }
                .font(.caption).foregroundStyle(.secondary)
                if let t = recording.transcript, !t.isEmpty, recording.cat != .song {
                    Text("“\(ContentFilter.clean(t))”").font(.caption2).italic().foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
    }
}

struct RecordingsSection: View {
    @Environment(RecordingStore.self) private var store
    @Environment(PlaylistStore.self) private var lists
    @State private var renaming: Recording?
    @State private var newName = ""
    @State private var dedupeMessage: String?
    @State private var deduping = false

    private var groups: [(String, [Recording])] {
        let d = Dictionary(grouping: store.clips) { $0.group ?? $0.name }
        return d.map { ($0.key, $0.value.sorted { $0.date < $1.date }) }.sorted { ($0.1.first?.date ?? .distantPast) > ($1.1.first?.date ?? .distantPast) }
    }

    var body: some View {
        Section {
            if store.clips.isEmpty {
                Text("Tap ● Record on the Now Playing screen. The smart splitter cuts what you record into songs, features, station IDs and DJ breaks, names each piece, skips ads and repeats, and keeps them compressed on this device for offline listening.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(groups, id: \.0) { name, items in
                if items.count == 1, let r = items.first {
                    row(r)
                } else {
                    DisclosureGroup {
                        ForEach(items) { row($0) }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(name).font(.subheadline.weight(.semibold))
                            Text("\(items.count) pieces · " + Dictionary(grouping: items, by: \.cat).map { "\($0.value.count) \($0.key.label.lowercased())\($0.value.count == 1 ? "" : "s")" }.sorted().joined(separator: ", "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if store.recordings.count > 1 {
                Button {
                    deduping = true
                    Task {
                        let n = await store.removeDuplicates()
                        dedupeMessage = n == 0 ? "No duplicates found." : "Removed \(n) duplicate\(n == 1 ? "" : "s")."
                        deduping = false
                    }
                } label: {
                    HStack { Label("Remove duplicates", systemImage: "square.on.square.dashed"); if deduping { Spacer(); ProgressView() } }
                }
                if let dedupeMessage { Text(dedupeMessage).font(.caption).foregroundStyle(.secondary) }
            }
        } header: { Text("Recordings") } footer: {
            Text("Using \(ByteCountFormatter.string(fromByteCount: Int64(store.totalBytes), countStyle: .file)) on this device.")
        }
        .alert("Rename recording", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") {
                if let r = renaming, let i = store.recordings.firstIndex(where: { $0.id == r.id }) { store.recordings[i].name = newName }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private func row(_ r: Recording) -> some View {
        RecordingRow(recording: r)
            .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { store.delete([r.id]) } }
            .contextMenu {
                Button("Rename", systemImage: "pencil") { newName = r.name; renaming = r }
                Menu("Add to playlist", systemImage: "text.badge.plus") {
                    ForEach(lists.playlists) { p in Button("\(p.emoji) \(p.name)") { lists.add(recording: r.id, to: p.id) } }
                }
                ShareLink(item: r.url) { Label("Share audio", systemImage: "square.and.arrow.up") }
                Button("Delete", systemImage: "trash", role: .destructive) { store.delete([r.id]) }
            }
    }
}

struct SaveRecordingSheet: View {
    @Environment(ClipRecorder.self) private var recorder
    @Environment(PlaylistStore.self) private var lists
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var playlistID: UUID?
    @State private var keepSongs = true

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name this recording", text: $name)
                Toggle("Keep songs", isOn: $keepSongs)
                Picker("Add pieces to playlist", selection: $playlistID) {
                    Text("None").tag(UUID?.none)
                    ForEach(lists.playlists) { Text("\($0.emoji) \($0.name)").tag(UUID?.some($0.id)) }
                }
                Section("Smart splitter") {
                    if recorder.pieces.isEmpty {
                        Text("No song or segment titles came through yet. It will be saved as one piece.").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(Array(recorder.pieces.enumerated()), id: \.offset) { _, p in
                        Label(p.0, systemImage: p.1 ? "music.note" : "megaphone").font(.caption).lineLimit(1)
                    }
                    Text("Ads, repeats and cut-off songs are dropped automatically.").font(.caption2).foregroundStyle(.secondary)
                }
                if recorder.saving { HStack { ProgressView(); Text("Splitting & compressing…") } }
                if let e = recorder.lastError { Text(e).foregroundStyle(.red) }
            }
            .navigationTitle("Save recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Discard", role: .destructive) { recorder.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            let saved = await recorder.stop(name: name, keepSongs: keepSongs)
                            if let pid = playlistID { saved.forEach { lists.add(recording: $0.id, to: pid) } }
                            if !saved.isEmpty { dismiss() }
                        }
                    }
                    .disabled(recorder.saving)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

#endif
