#if canImport(ActivityKit) && os(iOS) && !targetEnvironment(macCatalyst)
import ActivityKit
import Foundation

/// Keeps a Live Activity on the Lock Screen and in the Dynamic Island while the radio plays.
@MainActor
enum LiveActivityController {
    private static var activity: Activity<RadioActivityAttributes>?
    private static var lastState: RadioActivityAttributes.ContentState?

    static func start() {
        activity = Activity<RadioActivityAttributes>.activities.first
        PlaybackEvents.onChange { LiveActivityController.update() }
    }

    static func update() {
        let p = RadioPlayer.shared
        guard Store.shared.settings.liveActivity, ActivityAuthorizationInfo().areActivitiesEnabled,
              let st = p.station, p.state != .idle else {
            end(); return
        }
        let state = RadioActivityAttributes.ContentState(song: p.nowPlaying, isPlaying: p.isPlaying, sleepEnd: p.sleepEnd)
        if let a = activity, a.attributes.stationID == st.id {
            guard state != lastState else { return }
            lastState = state
            Task { await a.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(3600))) }
            return
        }
        end()
        let mini = WidgetBridge.mini(st)
        let attrs = RadioActivityAttributes(stationID: st.id, call: st.callSign, name: mini.name, dial: st.dialLabel, colorName: mini.colorName)
        activity = try? Activity.request(attributes: attrs, content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(3600)))
        lastState = state
    }

    static func end() {
        guard let a = activity else { return }
        activity = nil
        lastState = nil
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }
}
#endif
