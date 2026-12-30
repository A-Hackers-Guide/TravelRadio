import SwiftUI

/// Genre discovery: what's on around you by format, picks based on what you listen to,
/// and a "surprise me" button.
struct DiscoverView: View {
    @Environment(StationsModel.self) private var model
    @Environment(RadioPlayer.self) private var player
    @State private var picks: [Station] = []
    @State private var pickGenre: String?
    @State private var trending: [Station] = []

    private var byGenre: [(String, [Station])] {
        let g = Dictionary(grouping: model.stations.filter { $0.signalBars > 0 }) { $0.genreGuess ?? "Other" }
        return g.map { ($0.key, $0.value.sorted { $0.signalQuality > $1.signalQuality }) }
            .sorted { ($0.0 == "Other" ? 1 : 0, -$0.1.count) < ($1.0 == "Other" ? 1 : 0, -$1.1.count) }
    }

    var body: some View {
        List {
            Section {
                Button { surprise() } label: {
                    Label("Surprise me", systemImage: "dice.fill").font(.headline)
                }
                .accessibilityHint("Plays a random station you can receive here")
            } footer: { Text("Plays a random nearby station that streams, in a format you don't usually hear.") }
            if !picks.isEmpty, let g = pickGenre {
                Section("Because you listen to \(g)") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) { ForEach(picks) { st in DiscoverCard(station: st) } }
                            .padding(.vertical, 6)
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                }
            }
            if !byGenre.isEmpty {
                Section("On the air around \(model.placeName)") {
                    ForEach(byGenre, id: \.0) { genre, list in
                        NavigationLink {
                            List(list) { st in NavigationLink(value: st) { StationRow(station: st) } }
                                .navigationTitle(genre)
                        } label: {
                            HStack {
                                Text(genre)
                                Spacer()
                                Text("\(list.count)").foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                }
            }
            if !trending.isEmpty {
                Section("Popular streams right now") {
                    ForEach(trending.prefix(15)) { st in NavigationLink(value: st) { StationRow(station: st, showDistance: false) } }
                }
            }
        }
        .navigationTitle("Discover")
        .task { await load() }
    }

    private func load() async {
        let top = ListeningStats.shared.topGenres(year: Calendar.current.component(.year, from: Date())).first?.0
        let tag = Self.tag(for: top)
        pickGenre = top
        let cc = Locale.current.region?.identifier ?? "US"
        if let tag {
            let list = await StreamService.shared.topStations(country: cc, tag: tag, limit: 20)
            picks = list.map { Station.online(from: $0.stream, country: $0.countrycode ?? "", state: $0.state ?? "") }
        }
        let t = await StreamService.shared.topStations(country: cc, limit: 30)
        trending = t.map { Station.online(from: $0.stream, country: $0.countrycode ?? "", state: $0.state ?? "") }
    }

    /// Radio Browser tag for one of our genre names.
    static func tag(for genre: String?) -> String? {
        guard let g = genre?.lowercased() else { return nil }
        if g.contains("news") { return "news" }
        if g.contains("hip") { return "hip hop" }
        if g.contains("pop") { return "pop" }
        if g.contains("adult") { return "adult contemporary" }
        if g.contains("public") { return "public radio" }
        return g.components(separatedBy: " ").first
    }

    private func surprise() {
        let usual = Set(ListeningStats.shared.topGenres(year: Calendar.current.component(.year, from: Date())).prefix(2).map(\.0))
        let pool = model.stations.filter { $0.stream != nil && $0.signalBars > 0 }
        let fresh = pool.filter { !usual.contains($0.genreGuess ?? "") }
        if let st = (fresh.isEmpty ? pool : fresh).randomElement() { player.play(st) }
    }
}

struct DiscoverCard: View {
    var station: Station
    @Environment(RadioPlayer.self) private var player

    var body: some View {
        Button { player.play(station) } label: {
            VStack(alignment: .leading, spacing: 6) {
                StationArt(station: station, size: 96)
                Text(station.displayName).font(.caption.weight(.semibold)).lineLimit(2).frame(width: 96, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(station.displayName)")
    }
}
