import ActivityKit
import Foundation
import LampBoardCore
import WidgetKit

/// Keeps the one Live Activity (§2.9): started when notifications work and the
/// person wants it, its push token handed to the registrar (which gets it a
/// capability and tells every machine), refreshed by the app while it is in
/// front, and by each machine's pushes when it is not.
@MainActor
final class LiveActivityKeeper {

    static let shared = LiveActivityKeeper()

    private var activity: Activity<LampActivityAttributes>?
    private var tokenTask: Task<Void, Never>?
    private var stateTask: Task<Void, Never>?

    /// How long the activity stays fresh without news: a machine's push names
    /// its own, this is the app's.
    static let staleAfter: TimeInterval = 15 * 60

    var isRunning: Bool { activity?.activityState == .active }

    func settingsChanged(on: Bool) {
        if on { start() } else { end() }
    }

    /// Starts the activity if there is none and the person wants one. Called at
    /// launch and every time the app comes to the front: iOS ends a Live
    /// Activity after hours, or the person swipes it away, and only the app in
    /// front may start the next one.
    func start() {
        // Never from a unit test's host app: a test leaves no activity behind.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        if let current = activity, !Self.isAlive(current.activityState) {
            // An ended activity's token is refused by APNs (`ExpiredToken`, seen
            // 18/10): no machine is told it again, and a new activity follows.
            forget()
            Task {
                await PushRegistrar.shared.liveActivityToken(nil)
                self.start()
            }
            return
        }
        guard PushRegistrar.shared.settings.liveActivity, PushRegistrar.shared.stage == .ready,
              ActivityAuthorizationInfo().areActivitiesEnabled else {
            // Live Activities turned off in iOS Settings: the token of the one
            // there was must not stay with the machines either.
            if PushRegistrar.shared.registration?.liveActivityToken != nil, activity == nil {
                Task { await PushRegistrar.shared.liveActivityToken(nil) }
            }
            return
        }
        if activity == nil { activity = Activity<LampActivityAttributes>.activities.first { Self.isAlive($0.activityState) } }
        if activity == nil {
            let state = LampActivityAttributes.ContentState(envelope: "", local: local())
            activity = try? Activity.request(attributes: LampActivityAttributes(),
                                             content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(Self.staleAfter)),
                                             pushType: .token)
        }
        watch()
    }

    /// Whether an activity still takes updates: a stale one does, an ended or
    /// dismissed one never again.
    nonisolated static func isAlive(_ state: ActivityState) -> Bool {
        switch state {
        case .ended, .dismissed: return false
        default: return true
        }
    }

    func end() {
        let ending = activity
        forget()
        Task {
            await ending?.end(nil, dismissalPolicy: .immediate)
            await PushRegistrar.shared.liveActivityToken(nil)
        }
    }

    private func forget() {
        activity = nil
        tokenTask?.cancel()
        tokenTask = nil
        stateTask?.cancel()
        stateTask = nil
    }

    private func watch() {
        guard tokenTask == nil, let activity else { return }
        tokenTask = Task {
            for await data in activity.pushTokenUpdates {
                let hex = data.map { String(format: "%02x", $0) }.joined()
                await PushRegistrar.shared.liveActivityToken(hex)
            }
        }
        stateTask = Task { [weak self] in
            for await state in activity.activityStateUpdates where !Self.isAlive(state) {
                guard let self, self.activity?.id == activity.id else { return }
                // Its token goes now; the next one comes when the app is in front.
                self.forget()
                await PushRegistrar.shared.liveActivityToken(nil)
                self.start()
                return
            }
        }
    }

    /// The counts changed in the vault (a background push) or in the app's own
    /// rows: the activity and the widgets show them now.
    func countsChanged() {
        WidgetCenter.shared.reloadAllTimelines()
        guard let activity else { return }
        let state = LampActivityAttributes.ContentState(envelope: "", local: local())
        Task {
            await activity.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(Self.staleAfter)))
        }
    }

    /// The app in front holds every machine's rows live: their counts, recorded
    /// for the widgets too.
    func record(rows: [String: [String]], names: [String: String], at now: Date) {
        let vault = PushVault.shared()
        guard let pairs = vault.pairs()?.pairs else { return }
        var changed = false
        for (sourceId, statuses) in rows {
            guard let pair = pairs[sourceId] else { continue }
            let counts = PushCounts(statuses: statuses)
            if vault.seen().counts[sourceId]?.counts != counts { changed = true }
            vault.record(counts, from: pair, at: now)
        }
        if changed { countsChanged() }
    }

    private func local() -> LampActivityAttributes.LocalCounts {
        let lights = LightCounts.current(vault: .shared(), now: Date())
        return .init(waiting: lights.counts.waiting, failed: lights.counts.failed, ready: lights.counts.ready,
                     working: lights.counts.working, at: lights.at ?? Date())
    }
}
