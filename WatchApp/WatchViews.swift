import SwiftUI

struct WatchRootView: View {
    @Environment(WatchBridge.self) private var bridge
    @State private var page = 0

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                WatchNowPlaying().tag(0)
                WatchFavorites().tag(1)
                WatchNearby().tag(2)
                if bridge.remote != nil { WatchRemote().tag(3) }
            }
            .tabViewStyle(.verticalPage)
            .navigationDestination(for: Station.self) { WatchStationDetail(station: $0) }
        }
    }
}

/// A small coloured dial tile, the watch's station art.
struct WatchDialTile: View {
    var station: Station
    var size: CGFloat = 44
    var body: some View {
        VStack(spacing: 0) {
            Text(station.frequencyNumber == "—" ? "NET" : station.frequencyNumber)
                .font(.system(size: size * 0.34, weight: .heavy)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
            Text(station.band.shortLabel).font(.system(size: size * 0.18, weight: .bold)).opacity(0.85)
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background(station.band.color.gradient, in: .rect(cornerRadius: size * 0.26))
        .accessibilityHidden(true)
    }
}

// MARK: Now playing (on the watch)

struct WatchNowPlaying: View {
    @Environment(RadioPlayer.self) private var player
    @Environment(Store.self) private var store
    @State private var crown: Double = 1

    var body: some View {
        VStack(spacing: 8) {
            if let st = player.station {
                WatchDialTile(station: st, size: 58)
                Text(st.band == .online ? st.displayName : "\(st.callSign)").font(.headline).lineLimit(1)
                Text(player.nowPlaying ?? (st.friendlyName ?? st.dialLabel))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
                if case .failed(let msg) = player.state {
                    Text(msg).font(.caption2).foregroundStyle(.orange).multilineTextAlignment(.center).lineLimit(3)
                }
            } else {
                Image(systemName: "radio").font(.system(size: 34)).foregroundStyle(.tint)
                Text("TravelRadio").font(.headline)
                Text("Scroll down for favorites and stations near you.").font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            HStack(spacing: 14) {
                Button { RemoteActions.previousFavorite() } label: { Image(systemName: "backward.fill") }
                    .accessibilityLabel("Previous favorite")
                Button { RemoteActions.togglePlayPause() } label: {
                    Group {
                        if player.state == .loading { ProgressView() }
                        else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill") }
                    }
                    .font(.title2).frame(width: 44, height: 44)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.circle)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Button { RemoteActions.nextFavorite() } label: { Image(systemName: "forward.fill") }
                    .accessibilityLabel("Next favorite")
            }
            .buttonStyle(.plain)
            if let end = player.sleepEnd {
                Label { Text(end, style: .timer).monospacedDigit() } icon: { Image(systemName: "moon.zzz.fill") }.font(.caption2)
            }
        }
        .focusable()
        .digitalCrownRotation($crown, from: 0, through: 1, by: 0.05, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
        .onChange(of: crown) { _, v in player.volume = Float(v) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { WatchOptions() } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel("More")
            }
        }
        .navigationTitle("Radio")
    }
}

struct WatchOptions: View {
    @Environment(RadioPlayer.self) private var player
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let st = player.station {
                Button(store.isFavorite(st) ? "Remove favorite" : "Add favorite", systemImage: store.isFavorite(st) ? "star.slash" : "star") {
                    store.toggleFavorite(st)
                }
            }
            Section("Sleep timer") {
                if player.sleepEnd != nil {
                    Button("Cancel sleep timer", role: .destructive) { player.setSleep(minutes: nil); dismiss() }
                }
                ForEach([15, 30, 60, 90], id: \.self) { m in
                    Button("\(m) minutes", systemImage: "moon.zzz") { player.setSleep(minutes: m); dismiss() }
                }
            }
        }
        .navigationTitle("Options")
    }
}

// MARK: Lists

struct WatchStationRow: View {
    var station: Station
    @Environment(RadioPlayer.self) private var player
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 8) {
            WatchDialTile(station: station, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(station.band == .online ? station.displayName : station.callSign).font(.headline).lineLimit(1)
                Text(station.band == .online ? (station.tags.first?.capitalized ?? "Online") : (station.friendlyName ?? station.location))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if player.station?.id == station.id && player.isPlaying {
                Image(systemName: "waveform").foregroundStyle(.tint).symbolEffect(.variableColor.iterative)
            } else if station.band != .online {
                Text(store.settings.units.format(km: station.distanceKm)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(station.dialLabel), \(station.displayName)\(station.band == .online ? "" : ", \(station.signalLabel) signal")")
    }
}

struct WatchFavorites: View {
    @Environment(Store.self) private var store
    @Environment(RadioPlayer.self) private var player

    var body: some View {
        List {
            if store.favorites.isEmpty {
                Text("Star stations on your iPhone, iPad or Mac. iCloud brings them here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(store.favorites) { st in
                Button { player.play(st) } label: { WatchStationRow(station: st) }
                    .disabled(st.stream == nil)
                    .swipeActions { NavigationLink(value: st) { Image(systemName: "info.circle") } }
            }
            if !store.recents.isEmpty {
                Section("Recent") {
                    ForEach(store.recents.prefix(8)) { st in
                        Button { player.play(st) } label: { WatchStationRow(station: st) }
                    }
                }
            }
        }
        .navigationTitle("Favorites")
    }
}

struct WatchNearby: View {
    @Environment(StationsModel.self) private var model
    @Environment(Store.self) private var store
    @Environment(RadioPlayer.self) private var player
    @Environment(LocationManager.self) private var location
    @Environment(WatchBridge.self) private var bridge

    private var stations: [Station] {
        let own = model.stations.filter { $0.stream != nil && $0.signalBars > 0 }
            .sorted { ($0.signalQuality, -$0.distanceKm) > ($1.signalQuality, -$1.distanceKm) }
        return own.isEmpty ? bridge.phoneNearby : Array(own.prefix(40))
    }

    var body: some View {
        List {
            Section {
                Button {
                    location.startOneShot()
                    model.refresh(settings: store.settings)
                } label: {
                    Label(model.loading || model.matchingStreams ? "Finding stations…" : "Find stations here", systemImage: "location.fill")
                }
                .disabled(model.loading)
            } footer: {
                Text(model.stations.isEmpty && !bridge.phoneNearby.isEmpty ? "From your iPhone near \(bridge.remote?.place ?? "you")." : model.placeName)
            }
            if let st = stations.first {
                Button { player.play(st) } label: { Label("Play strongest: \(st.callSign)", systemImage: "antenna.radiowaves.left.and.right") }
            }
            ForEach(stations) { st in
                Button { player.play(st) } label: { WatchStationRow(station: st) }
                    .swipeActions { NavigationLink(value: st) { Image(systemName: "info.circle") } }
            }
            if let e = model.error { Text(e).font(.caption2).foregroundStyle(.orange) }
        }
        .navigationTitle("Nearby")
        .task {
            if model.stations.isEmpty && bridge.phoneNearby.isEmpty { location.startOneShot() }
        }
    }
}

struct WatchStationDetail: View {
    var station: Station
    @Environment(Store.self) private var store
    @Environment(RadioPlayer.self) private var player

    var body: some View {
        List {
            HStack { WatchDialTile(station: station, size: 44); Text(station.displayName).font(.headline) }
            if station.band != .online {
                LabeledContent("Signal", value: station.signalLabel)
                LabeledContent("Distance", value: "\(store.settings.units.format(km: station.distanceKm)) \(station.compassDirection)")
                LabeledContent("City", value: station.location)
            }
            if let g = station.genreGuess { LabeledContent("Format", value: g) }
            Button { player.play(station) } label: { Label("Play", systemImage: "play.fill") }.disabled(station.stream == nil)
            Button { store.toggleFavorite(station) } label: {
                Label(store.isFavorite(station) ? "Remove favorite" : "Add favorite", systemImage: store.isFavorite(station) ? "star.slash" : "star")
            }
        }
        .navigationTitle(station.dialLabel)
    }
}

// MARK: iPhone remote

struct WatchRemote: View {
    @Environment(WatchBridge.self) private var bridge

    var body: some View {
        VStack(spacing: 8) {
            Label(bridge.reachable ? "iPhone" : "iPhone (not reachable)", systemImage: "iphone")
                .font(.caption).foregroundStyle(bridge.reachable ? Color.secondary : Color.orange)
            if let st = bridge.remote?.station {
                WatchDialTile(station: st, size: 46)
                Text(st.band == .online ? st.displayName : st.callSign).font(.headline).lineLimit(1)
                Text(bridge.remote?.song ?? st.dialLabel).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            } else {
                Text("Nothing playing on your iPhone").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Button { bridge.send(RemoteMessage(.previous)) } label: { Image(systemName: "backward.fill") }
                    .accessibilityLabel("Previous favorite on iPhone")
                Button { bridge.send(RemoteMessage(.toggle)) } label: {
                    Image(systemName: bridge.remote?.isPlaying == true ? "pause.fill" : "play.fill").font(.title3).frame(width: 40, height: 40)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.circle)
                .accessibilityLabel(bridge.remote?.isPlaying == true ? "Pause iPhone" : "Play on iPhone")
                Button { bridge.send(RemoteMessage(.next)) } label: { Image(systemName: "forward.fill") }
                    .accessibilityLabel("Next favorite on iPhone")
            }
            .buttonStyle(.plain)
            .disabled(!bridge.reachable)
            HStack {
                Button { bridge.send(RemoteMessage(.volumeDown)) } label: { Image(systemName: "speaker.minus.fill") }
                    .accessibilityLabel("iPhone volume down")
                Button { bridge.send(RemoteMessage(.nearest)) } label: { Image(systemName: "antenna.radiowaves.left.and.right") }
                    .accessibilityLabel("Play strongest station on iPhone")
                Button { bridge.send(RemoteMessage(.volumeUp)) } label: { Image(systemName: "speaker.plus.fill") }
                    .accessibilityLabel("iPhone volume up")
            }
            .font(.caption)
            .disabled(!bridge.reachable)
        }
        .navigationTitle("Remote")
    }
}
