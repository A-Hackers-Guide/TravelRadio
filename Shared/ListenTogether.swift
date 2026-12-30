#if canImport(GroupActivities) && !os(watchOS)
import Foundation
import GroupActivities
import Combine
import Observation

/// SharePlay: listen to the same station with friends on a FaceTime call or in Messages.
/// Everyone streams the station themselves; when anyone changes station, everyone follows.
struct ListenTogetherActivity: GroupActivity {
    static let activityIdentifier = "com.ahackersguide.travelradio.listen-together"
    var station: Station

    var metadata: GroupActivityMetadata {
        var m = GroupActivityMetadata()
        m.title = "Listen to \(station.displayName)"
        m.subtitle = station.band == .online ? "Online radio" : "\(station.dialLabel) · \(station.location)"
        m.type = .listenTogether
        m.supportsContinuationOnTV = true
        return m
    }
}

@MainActor
@Observable
final class ListenTogether {
    static let shared = ListenTogether()

    private(set) var session: GroupSession<ListenTogetherActivity>?
    private(set) var participants = 0
    private(set) var eligible = false
    private var tasks: Set<Task<Void, Never>> = []
    private var applyingRemote = false
    private let observer = GroupStateObserver()

    var active: Bool { session != nil }

    func start() {
        eligible = observer.isEligibleForGroupSession
        tasks.insert(Task {
            for await session in ListenTogetherActivity.sessions() { self.join(session) }
        })
        tasks.insert(Task {
            for await _ in observer.$isEligibleForGroupSession.values { self.eligible = self.observer.isEligibleForGroupSession }
        })
        // When you change station during a session, everyone follows.
        PlaybackEvents.onStationStarted { st, _ in
            guard let s = ListenTogether.shared.session, !ListenTogether.shared.applyingRemote,
                  s.activity.station.id != st.id else { return }
            s.activity = ListenTogetherActivity(station: st)
        }
    }

    /// Offer the current station to the people on your call (or open the share sheet).
    func share(_ st: Station) async {
        _ = try? await ListenTogetherActivity(station: st).activate()
    }

    func leave() {
        session?.leave()
        session = nil
        participants = 0
    }

    private func join(_ s: GroupSession<ListenTogetherActivity>) {
        session = s
        let stateTask = Task {
            for await state in s.$state.values {
                if case .invalidated = state { if self.session === s { self.session = nil; self.participants = 0 } }
            }
        }
        let activityTask = Task {
            for await activity in s.$activity.values { self.follow(activity.station) }
        }
        let peopleTask = Task {
            for await p in s.$activeParticipants.values { self.participants = p.count }
        }
        tasks.formUnion([stateTask, activityTask, peopleTask])
        s.join()
    }

    private func follow(_ st: Station) {
        guard RadioPlayer.shared.station?.id != st.id else { return }
        applyingRemote = true
        RadioPlayer.shared.play(st)
        applyingRemote = false
    }
}
#endif
