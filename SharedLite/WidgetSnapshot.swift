import Foundation

/// The small slice of app state that widgets, complications and Live Activities draw from.
/// The app writes it to the shared App Group whenever playback or favorites change.
struct WidgetSnapshot: Codable, Hashable {
    struct Mini: Codable, Hashable, Identifiable {
        var id: String
        var call: String
        var name: String
        var dial: String
        var band: String
        var frequency: String
        var colorName: String
    }

    var favorites: [Mini] = []
    var nowPlaying: Mini?
    var song: String?
    var isPlaying = false
    var sleepEnd: Date?
    var updated = Date()

    static let appGroup = "group.com.ahackersguide.travelradio"
    private static let key = "widgetSnapshot.v1"

    static var defaults: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }

    static func load() -> WidgetSnapshot {
        guard let d = defaults.data(forKey: key), let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: d) else { return WidgetSnapshot() }
        return s
    }

    func save() {
        if let d = try? JSONEncoder().encode(self) { Self.defaults.set(d, forKey: Self.key) }
    }

    static var placeholder: WidgetSnapshot {
        let a = Mini(id: "1", call: "KTRV", name: "Travel Radio", dial: "101.1 FM", band: "FM", frequency: "101.1", colorName: "orange")
        let b = Mini(id: "2", call: "WROD", name: "Road Jazz", dial: "88.3 FM", band: "FM", frequency: "88.3", colorName: "orange")
        let c = Mini(id: "3", call: "KMAP", name: "News Talk", dial: "820 AM", band: "AM", frequency: "820", colorName: "teal")
        let d = Mini(id: "4", call: "KHWY", name: "Highway Country", dial: "97.5 FM", band: "FM", frequency: "97.5", colorName: "orange")
        return WidgetSnapshot(favorites: [a, b, c, d], nowPlaying: a, song: "Open Road - The Mile Markers", isPlaying: true)
    }
}
