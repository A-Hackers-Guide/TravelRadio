import Foundation

/// Handoff: start a station on one Apple device and pick it up on another, plus the
/// travelradio:// links that widgets, complications and the watch use.
enum Handoff {
    static let listeningType = "com.ahackersguide.travelradio.listening"

    static func userInfo(for st: Station) -> [String: Any] {
        guard let d = try? JSONEncoder().encode(st) else { return [:] }
        return ["station": d]
    }

    static func station(from info: [AnyHashable: Any]?) -> Station? {
        guard let d = info?["station"] as? Data else { return nil }
        return try? JSONDecoder().decode(Station.self, from: d)
    }

    static func playURL(id: String) -> URL {
        var c = URLComponents(); c.scheme = "travelradio"; c.host = "play"
        c.queryItems = [URLQueryItem(name: "id", value: id)]
        return c.url!
    }
}

extension NSUserActivity {
    @MainActor
    static func listening(to st: Station) -> NSUserActivity {
        let a = NSUserActivity(activityType: Handoff.listeningType)
        a.title = "Listening to \(st.displayName)"
        a.userInfo = Handoff.userInfo(for: st)
        a.isEligibleForHandoff = true
        a.isEligibleForSearch = true
        a.keywords = Set([st.callSign, st.dialLabel, st.genreGuess].compactMap { $0 })
        return a
    }
}
