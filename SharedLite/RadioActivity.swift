#if canImport(ActivityKit) && os(iOS) && !targetEnvironment(macCatalyst)
import ActivityKit
import Foundation

/// Live Activity for the Lock Screen and Dynamic Island: the station and song that are on now.
struct RadioActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var song: String?
        var isPlaying: Bool
        var sleepEnd: Date?
    }

    var stationID: String
    var call: String
    var name: String
    var dial: String
    var colorName: String
}
#endif
