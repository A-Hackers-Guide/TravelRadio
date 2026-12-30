import AppIntents
import Foundation

// Intents that widgets, controls and the Live Activity run. The app target performs them
// (audio intents run in the app's process); in the widget extension they only exist so
// the buttons can name them.

struct PlayStationByIDIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Play Favorite Station"
    static var isDiscoverable = false

    @Parameter(title: "Station ID") var stationID: String

    init() {}
    init(stationID: String) { self.stationID = stationID }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await MainActor.run { RemoteActions.play(id: stationID) }
        #endif
        return .result()
    }
}

struct TogglePlaybackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Play or Pause Radio"
    static var description = IntentDescription("Pauses TravelRadio, or resumes the last station.")

    init() {}

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await MainActor.run { RemoteActions.togglePlayPause() }
        #endif
        return .result()
    }
}

struct NextFavoriteIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Next Favorite Station"
    static var description = IntentDescription("Tunes to your next favorite station.")

    init() {}

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await MainActor.run { RemoteActions.nextFavorite() }
        #endif
        return .result()
    }
}
