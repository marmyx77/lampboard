import Foundation
import LampBoardCore

/// «Stop» on a run going now (D334): the person's Stop of the run's task, sent
/// on the Mac's link as `MacToNode.stop`, and what the machine says became of
/// it (`NodeToMac.stopped`). Nothing is drawn as stopped before the machine says so.
extension HubRecurring {
    static let stopReason = "Stopped from Recurring work"

    /// The task whose run goes now; none, and there is nothing to stop yet.
    func liveTask(_ ref: RecurringRef) -> String? { routine(ref)?.live?.item }

    func stop(_ ref: RecurringRef) {
        guard let task = liveTask(ref), !stopping.contains(ref), let m = machine(ref.host), RecurringPage.why(m, .stop, now: now) == nil else { return }
        refused = nil
        let key = Self.stopKey(ref.host, task)
        stopping.insert(ref)
        stopWaits[key] = ref
        guard send(MacToNode(stop: MacRunStop(task: task, reason: Self.stopReason), at: Date()), ref.host) else {
            return stopHeard(ref.host, MacRunStopped(task: task, outcome: "refused", words: "\(ref.host) does not answer now. Nothing was stopped."))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.answerWithin) { [weak self] in
            guard let self, self.stopWaits[key] != nil else { return }
            self.stopHeard(ref.host, MacRunStopped(task: task, outcome: "refused",
                                                   words: "\(ref.host) did not say whether it stopped. Look at the page before trying again."))
        }
    }

    func stopHeard(_ host: String, _ answer: MacRunStopped) {
        guard let ref = stopWaits.removeValue(forKey: Self.stopKey(host, answer.task)) else { return }
        stopping.remove(ref)
        switch answer.outcome {
        case "stopped", "never": say("Stopped")
        case "stopping": say(Self.sentence(answer.words, host))
        default: refused = Refused(ref: ref, note: .init(tone: .bad, icon: .know, title: "Not stopped", text: Self.sentence(answer.words, host)))
        }
    }

    private static func stopKey(_ host: String, _ task: String) -> String { host + "\t" + task }
}
