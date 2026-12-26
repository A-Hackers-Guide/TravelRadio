import AppIntents
import Foundation

// MARK: Station entity for Siri, Shortcuts, Spotlight and alarms

struct StationEntity: AppEntity, Identifiable {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Radio Station"
    static var defaultQuery = StationQuery()

    var id: String
    var name: String
    var detail: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(detail)", image: .init(systemName: "radio"))
    }

    init(_ st: Station) {
        id = st.id
        name = st.displayName
        detail = st.band == .online ? "Online" : "\(st.dialLabel) · \(st.location)"
    }
}

@MainActor
enum StationDirectory {
    /// Everything the app knows that can be played: favorites first, then recents, then what's nearby.
    static func all() -> [Station] {
        var seen = Set<String>()
        let pool = Store.shared.favorites + Store.shared.recents + StationsModel.shared.stations + StationsModel.shared.onlineNearby
        return pool.filter { $0.stream != nil && seen.insert($0.id).inserted }
    }

    static func find(_ id: String) -> Station? { all().first { $0.id == id } }

    static func search(_ text: String) -> [Station] {
        let q = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all() }
        let digits = q.filter { $0.isNumber || $0 == "." }
        return all().filter { st in
            st.callSign.lowercased().contains(q) || st.displayName.lowercased().contains(q)
                || (!digits.isEmpty && st.frequencyNumber == digits)
                || st.tags.contains { $0.lowercased() == q }
        }
    }
}

struct StationQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [StationEntity] {
        identifiers.compactMap { StationDirectory.find($0).map(StationEntity.init) }
    }
    @MainActor func entities(matching string: String) async throws -> [StationEntity] {
        StationDirectory.search(string).prefix(30).map(StationEntity.init)
    }
    @MainActor func suggestedEntities() async throws -> [StationEntity] {
        StationDirectory.all().prefix(30).map(StationEntity.init)
    }
}

// MARK: Intents

struct PlayStationIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Play Station"
    static var description = IntentDescription("Tunes TravelRadio to a station.")

    @Parameter(title: "Station") var station: StationEntity

    init() {}
    init(station: StationEntity) { self.station = station }

    static var parameterSummary: some ParameterSummary { Summary("Play \(\.$station)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let st = StationDirectory.find(station.id) else {
            return .result(dialog: "I couldn't find \(station.name) any more. Open TravelRadio to refresh nearby stations.")
        }
        Scanner.shared.hold()
        RadioPlayer.shared.play(st)
        return .result(dialog: "Playing \(st.displayName).")
    }
}

struct PlayFavoriteIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Play My Radio"
    static var description = IntentDescription("Plays the last station you listened to, or your first favorite.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = Store.shared
        let last = store.lastPlayedID.flatMap { id in (store.recents + store.favorites).first { $0.id == id } }
        guard let st = last ?? store.favorites.first ?? StationDirectory.all().first else {
            return .result(dialog: "You don't have any stations yet. Open TravelRadio to find some nearby.")
        }
        RadioPlayer.shared.play(st)
        return .result(dialog: "Playing \(st.displayName).")
    }
}

struct ScanStationsIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Scan Stations"
    static var description = IntentDescription("Plays a few seconds of each nearby station, like a car radio's Scan button.")

    @Parameter(title: "Favorites only", default: false) var favoritesOnly: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let pool = favoritesOnly ? Store.shared.favorites : StationsModel.shared.stations
        let list = pool.filter { $0.stream != nil }.sorted { ($0.band.isAM ? 1 : 0, $0.frequency) < ($1.band.isAM ? 1 : 0, $1.frequency) }
        guard !list.isEmpty else { return .result(dialog: "There's nothing to scan yet. Open TravelRadio first.") }
        Scanner.shared.start(list, dwell: Store.shared.settings.scanSeconds)
        return .result(dialog: "Scanning \(list.count) stations.")
    }
}

struct StopRadioIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Stop Radio"

    @MainActor
    func perform() async throws -> some IntentResult {
        Scanner.shared.hold()
        RadioPlayer.shared.stop()
        GeneratedStationPlayer.shared.stop()
        return .result()
    }
}

struct WhatsPlayingIntent: AppIntent {
    static var title: LocalizedStringResource = "What's Playing on the Radio"

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let p = RadioPlayer.shared
        guard let st = p.station else { return .result(value: "", dialog: "TravelRadio isn't playing anything.") }
        let text = p.nowPlaying.map { "\($0) on \(st.displayName)" } ?? "\(st.displayName), \(st.dialLabel)"
        return .result(value: text, dialog: "\(text).")
    }
}

#if !targetEnvironment(macCatalyst)
/// Runs when you tap "Play radio" on a TravelRadio wake-up alarm.
struct WakeToRadioIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Wake to Radio"
    static var isDiscoverable = false

    @Parameter(title: "Station ID") var stationID: String

    init() {}
    init(stationID: String) { self.stationID = stationID }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let st = StationDirectory.find(stationID) ?? Store.shared.favorites.first {
            RadioPlayer.shared.play(st)
        }
        return .result()
    }
}
#endif

struct TravelRadioShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayStationIntent(), phrases: [
            "Play \(\.$station) on \(.applicationName)",
            "Tune \(.applicationName) to \(\.$station)",
        ], shortTitle: "Play Station", systemImageName: "radio")
        AppShortcut(intent: PlayFavoriteIntent(), phrases: [
            "Play \(.applicationName)",
            "Turn on \(.applicationName)",
        ], shortTitle: "Play My Radio", systemImageName: "play.circle")
        AppShortcut(intent: ScanStationsIntent(), phrases: [
            "Scan stations in \(.applicationName)",
            "Scan the radio with \(.applicationName)",
        ], shortTitle: "Scan", systemImageName: "dot.radiowaves.forward")
        AppShortcut(intent: WhatsPlayingIntent(), phrases: [
            "What's playing on \(.applicationName)",
        ], shortTitle: "What's Playing", systemImageName: "music.note")
        AppShortcut(intent: StopRadioIntent(), phrases: [
            "Stop \(.applicationName)",
        ], shortTitle: "Stop", systemImageName: "stop.circle")
    }
}
