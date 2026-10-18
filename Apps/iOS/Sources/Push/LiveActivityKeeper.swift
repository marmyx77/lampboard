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

    /// How long the activity stays fresh without news: a machine's push names
    /// its own, this is the app's.
    static let staleAfter: TimeInterval = 15 * 60

    var isRunning: Bool { activity?.activityState == .active }

    func settingsChanged(on: Bool) {
        if on { start() } else { end() }
    }

    /// Starts the activity if there is none and the person wants one.
    func start() {
        // Never from a unit test's host app: a test leaves no activity behind.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard PushRegistrar.shared.settings.liveActivity, PushRegistrar.shared.stage == .ready,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        if activity == nil { activity = Activity<LampActivityAttributes>.activities.first }
        if activity == nil {
            let state = LampActivityAttributes.ContentState(envelope: "", local: local())
            activity = try? Activity.request(attributes: LampActivityAttributes(),
                                             content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(Self.staleAfter)),
                                             pushType: .token)
        }
        watchToken()
    }

    func end() {
        let ending = activity
        activity = nil
        tokenTask?.cancel()
        tokenTask = nil
        Task {
            await ending?.end(nil, dismissalPolicy: .immediate)
            await PushRegistrar.shared.liveActivityToken(nil)
        }
    }

    private func watchToken() {
        guard tokenTask == nil, let activity else { return }
        tokenTask = Task {
            for await data in activity.pushTokenUpdates {
                let hex = data.map { String(format: "%02x", $0) }.joined()
                await PushRegistrar.shared.liveActivityToken(hex)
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
