import Foundation
import Observation
import SwiftUI
#if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
import AlarmKit
import AppIntents
#endif

/// Wake up to the radio: a real system alarm (rings even in Silent mode or when TravelRadio is closed)
/// with a "Play radio" button that turns on your chosen station.
@MainActor
@Observable
final class WakeAlarms {
    static let shared = WakeAlarms()

    struct WakeAlarm: Codable, Identifiable, Hashable {
        var id = UUID()
        var hour: Int
        var minute: Int
        var weekdays: [Int] = []   // 1 = Sunday … 7 = Saturday; empty = once
        var stationID: String
        var stationName: String
        var enabled = true

        var timeText: String {
            var c = DateComponents(); c.hour = hour; c.minute = minute
            return Calendar.current.date(from: c).map { $0.formatted(date: .omitted, time: .shortened) } ?? "\(hour):\(minute)"
        }
        var repeatText: String {
            if weekdays.isEmpty { return "Once" }
            if Set(weekdays) == Set(2...6) { return "Weekdays" }
            if Set(weekdays) == [1, 7] { return "Weekends" }
            if weekdays.count == 7 { return "Every day" }
            let syms = Calendar.current.shortWeekdaySymbols
            return weekdays.sorted().map { syms[$0 - 1] }.joined(separator: " ")
        }
    }

    private(set) var alarms: [WakeAlarm] = []
    var lastError: String?

    static var supported: Bool {
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
        return true
        #else
        return false
        #endif
    }

    private static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("alarms.json")
    }

    init() {
        if let d = try? Data(contentsOf: Self.url), let a = try? JSONDecoder().decode([WakeAlarm].self, from: d) { alarms = a }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(alarms).write(to: Self.url, options: .atomic)
    }

    func add(_ a: WakeAlarm) async {
        alarms.append(a)
        alarms.sort { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
        save()
        await schedule(a)
    }

    func setEnabled(_ a: WakeAlarm, _ on: Bool) async {
        guard let i = alarms.firstIndex(where: { $0.id == a.id }) else { return }
        alarms[i].enabled = on
        save()
        if on { await schedule(alarms[i]) } else { cancel(a.id) }
    }

    func delete(_ a: WakeAlarm) {
        cancel(a.id)
        alarms.removeAll { $0.id == a.id }
        save()
    }

    private func markOff(_ id: UUID) {
        if let i = alarms.firstIndex(where: { $0.id == id }) { alarms[i].enabled = false; save() }
    }

    private func cancel(_ id: UUID) {
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
        try? AlarmManager.shared.cancel(id: id)
        #endif
    }

    private func schedule(_ a: WakeAlarm) async {
        lastError = nil
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
        let manager = AlarmManager.shared
        do {
            var auth = manager.authorizationState
            if auth == .notDetermined { auth = try await manager.requestAuthorization() }
            guard auth == .authorized else {
                lastError = "Alarms are turned off for TravelRadio. Turn them on in Settings › TravelRadio."
                markOff(a.id)
                return
            }
            let time = Alarm.Schedule.Relative.Time(hour: a.hour, minute: a.minute)
            let repeats: Alarm.Schedule.Relative.Recurrence = a.weekdays.isEmpty ? .never
                : .weekly(a.weekdays.sorted().compactMap { Self.weekday($0) })
            let alert = AlarmPresentation.Alert(
                title: LocalizedStringResource(stringLiteral: "Wake up · \(a.stationName)"),
                stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"),
                secondaryButton: AlarmButton(text: "Play radio", textColor: .white, systemImageName: "radio"),
                secondaryButtonBehavior: .custom)
            let attributes = AlarmAttributes<WakeMetadata>(presentation: AlarmPresentation(alert: alert),
                                                           metadata: WakeMetadata(stationID: a.stationID),
                                                           tintColor: .orange)
            let config = AlarmManager.AlarmConfiguration<WakeMetadata>.alarm(
                schedule: .relative(.init(time: time, repeats: repeats)),
                attributes: attributes,
                secondaryIntent: WakeToRadioIntent(stationID: a.stationID))
            try? manager.cancel(id: a.id)
            _ = try await manager.schedule(id: a.id, configuration: config)
        } catch {
            lastError = "Couldn't set the alarm: \(error.localizedDescription)"
            markOff(a.id)
        }
        #else
        lastError = "Wake-up alarms need an iPhone or iPad."
        #endif
    }

    #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
    private static func weekday(_ n: Int) -> Locale.Weekday? {
        [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday][safe: n - 1]
    }
    #endif
}

#if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
struct WakeMetadata: AlarmMetadata {
    var stationID: String
}
#endif

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
