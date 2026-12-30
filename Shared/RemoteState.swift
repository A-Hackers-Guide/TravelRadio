import Foundation

/// What the iPhone tells the watch (and what the watch's remote screen shows), and the
/// commands the watch sends back. Plain Codable so it travels over WatchConnectivity.
struct RemoteState: Codable, Hashable {
    var station: Station?
    var song: String?
    var isPlaying = false
    var isLoading = false
    var sleepEnd: Date?
    var favorites: [Station] = []
    var nearby: [Station] = []
    var place = ""
    var sent = Date()

    static let contextKey = "state"
}

enum RemoteCommand: String, Codable {
    case toggle, next, previous, stop, play, nearest, sleep, volumeUp, volumeDown, requestState
}

struct RemoteMessage: Codable {
    var command: RemoteCommand
    var stationID: String?
    var station: Station?
    var minutes: Int?

    static let key = "cmd"

    var dictionary: [String: Any] {
        guard let d = try? JSONEncoder().encode(self) else { return [:] }
        return [Self.key: d]
    }

    init(_ c: RemoteCommand, stationID: String? = nil, station: Station? = nil, minutes: Int? = nil) {
        command = c; self.stationID = stationID; self.station = station; self.minutes = minutes
    }

    init?(_ dict: [String: Any]) {
        guard let d = dict[Self.key] as? Data, let m = try? JSONDecoder().decode(RemoteMessage.self, from: d) else { return nil }
        self = m
    }
}

extension Station {
    /// A lighter copy for sending to the watch: keeps the main stream and drops the rest.
    var slim: Station {
        var s = self
        s.hdStreams = Array(s.hdStreams.prefix(3))
        return s
    }
}
