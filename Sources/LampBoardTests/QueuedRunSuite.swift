import Foundation
@testable import LampBoardCore
import TestKit

/// A run still wanted when its turn comes (E-Q8): Paperclip's cases of
/// `decideQueuedRunStaleness`, server/src/modules/run-dispatch/domain/policy.test.ts
/// at dadbc495. The scheduled retry's own gate, in the same file, is E-T5.
enum QueuedRunSuite {

    static func facts(_ change: (inout QueuedRun.Facts) -> Void = { _ in }) -> QueuedRun.Facts {
        var f = QueuedRun.Facts(run: "run-1", role: "coder")
        f.state = .inProgress
        f.owner = "coder"
        f.lock = "run-1"
        change(&f)
        return f
    }

    static func stale(_ change: (inout QueuedRun.Facts) -> Void = { _ in }) -> QueuedRun.Stale? { QueuedRun.stale(facts(change)) }

    static let ended: [WorkState] = [.done, .cancelled]

    static let suite = TestSuite("Queued run", [

        TestCase(":298 — wanted when nothing changed") { t in t.expectNil(stale()) },

        TestCase(":270 — an answer goes on with work its own agent blocked for it") { t in
            func answer(_ change: (inout QueuedRun.Facts) -> Void = { _ in }) -> QueuedRun.Stale? {
                stale { $0.afterResolution = true; $0.state = .blocked; $0.answersOwnBlock = true; change(&$0) }
            }
            t.expectNil(answer())
            t.expectEqual(answer { $0.answersOwnBlock = false }, .notInProgress)
            t.expectEqual(answer { $0.owner = "other" }, .ownerChanged)
            for state in [WorkState.backlog, .done, .cancelled, .todo] { t.expectEqual(answer { $0.state = state }, .notInProgress, state.rawValue) }
        },

        TestCase(":283 — a verified answer is bound to a blocked item and its owner") { t in
            func answer(_ change: (inout QueuedRun.Facts) -> Void = { _ in }) -> QueuedRun.Stale? {
                stale { $0.afterResolution = true; $0.state = .blocked; $0.answersDependency = true; change(&$0) }
            }
            t.expectNil(answer())
            t.expectEqual(answer { $0.answersDependency = false }, .notInProgress)
            t.expectEqual(answer { $0.owner = "other" }, .ownerChanged)
            for state in [WorkState.backlog, .todo, .done, .cancelled] { t.expectEqual(answer { $0.state = state }, .notInProgress, state.rawValue) }
            t.expectEqual(answer { $0.pendingResponse = true }, .waitingForResponse)
        },

        TestCase(":304 — each code from what makes it") { t in
            t.expectEqual(stale { $0.found = false }, .notFound)
            t.expectEqual(stale { $0.owner = "other" }, .ownerChanged)
            t.expectEqual(stale { $0.owner = nil }, .ownerChanged, "nobody's is not its own")
            t.expectEqual(stale { $0.afterResolution = true; $0.owner = "other" }, .ownerChanged)
            t.expectEqual(stale { $0.afterResolution = true; $0.state = .todo }, .notInProgress)
            t.expectEqual(stale { $0.afterResolution = true; $0.answersUnstarted = true; $0.state = .backlog }, .notInProgress)
            t.expectEqual(stale { $0.again = .maxTurns; $0.state = .todo }, .notInProgress)
            for state in ended { t.expectEqual(stale { $0.state = state }, .terminal, state.rawValue) }
            t.expectEqual(stale { $0.again = .maxTurns; $0.lock = "run-2" }, .lockChanged)
            t.expectEqual(stale { $0.again = .maxTurns; $0.lock = nil }, .lockChanged, "a lock let go is not its own")
            t.expectEqual(stale { $0.state = .inReview; $0.reviewer = .init(inReview: true, exists: true, isRole: true, role: "other") }, .reviewerChanged)
            t.expectEqual(stale { $0.state = .inReview; $0.reviewer = .init(inReview: true, exists: true, isRole: false, role: "coder") }, .reviewerChanged, "a person reviews")
            t.expectEqual(stale { $0.parkApplies = true; $0.parks = true }, .waitingOnReview)
            t.expectEqual(stale { $0.assignedWake = true; $0.state = .backlog }, .inBacklog)
            t.expectNil(stale { $0.state = .backlog }, "backlog alone is not stale")
            t.expectEqual(stale { $0.pendingResponse = true }, .waitingForResponse)
            t.expectEqual(stale { $0.reconciliation = true }, .reconciliation)
        },

        TestCase(":408, :412, :419 — an account that works again: its owner's review goes on, nothing else does") { t in
            for resolved in [true, false] {
                func go(_ change: (inout QueuedRun.Facts) -> Void = { _ in }) -> QueuedRun.Stale? {
                    stale { $0.afterConnection = true; $0.afterResolution = resolved; $0.state = .inReview; $0.reviewer = .init(inReview: true); change(&$0) }
                }
                t.expectNil(go(), ":408")
                for state in [WorkState.done, .cancelled, .todo, .backlog, .blocked] { t.expectEqual(go { $0.state = state }, .notInProgress, ":412 \(state.rawValue)") }
                t.expectEqual(go { $0.owner = "other"; $0.interactionWake = true; $0.message = true }, .ownerChanged, ":419")
            }
        },

        TestCase(":429, :439, :448 — a resolution claims its review; an answer begins work; a summary that parks nothing") { t in
            t.expectNil(stale { $0.afterResolution = true; $0.state = .inReview; $0.reviewer = .init(inReview: true) })
            t.expectNil(stale { $0.afterResolution = true; $0.answersUnstarted = true; $0.state = .todo })
            t.expectNil(stale { $0.parkApplies = true; $0.parks = false })
            t.expectNil(stale { $0.parkApplies = false; $0.parks = true })
        },

        TestCase(":457, :476 — a person's message passes over owner, end and reviewer; a resume passes over the end") { t in
            t.expectNil(stale { $0.interactionWake = true; $0.message = true; $0.state = .inReview
                $0.reviewer = .init(inReview: true, exists: true, isRole: true, role: "other") })
            t.expectNil(stale { $0.message = true; $0.state = .done })
            t.expectNil(stale { $0.interactionWake = true; $0.owner = "other" })
            t.expectEqual(stale { $0.message = true; $0.owner = "other" }, .ownerChanged, "the message alone does not change whose it is")
            t.expectNil(stale { $0.resume = true; $0.state = .done })
            t.expectEqual(stale { $0.resume = true; $0.state = .inReview; $0.reviewer = .init(inReview: true, exists: true, isRole: true, role: "other") }, .reviewerChanged)
        },

        TestCase(":491, :495 — the report of work whose parts are done, and what it does not excuse") { t in
            func report(_ change: (inout QueuedRun.Facts) -> Void = { _ in }) -> QueuedRun.Stale? { stale { $0.state = .done; $0.childrenReport = true; change(&$0) } }
            t.expectNil(report())
            t.expectEqual(report { $0.childrenReport = false }, .terminal)
            t.expectEqual(report { $0.state = .cancelled }, .terminal)
            t.expectEqual(report { $0.owner = "other" }, .ownerChanged)
            t.expectEqual(report { $0.again = .maxTurns }, .notInProgress)
        },

        TestCase(":507, :516 — a recorded wait, and a recovery that was let in, pass over the owner") { t in
            t.expectNil(stale { $0.owner = "other"; $0.recordedWait = true })
            t.expectNil(stale { $0.owner = "other"; $0.recovery = true })
            t.expectNil(stale { $0.owner = "other"; $0.state = .inReview; $0.reviewer = .init(inReview: true, exists: true, isRole: true, role: "coder") }, ":71, its reviewer")
        },

        TestCase(":529, :536, :546, :551 — a safe replacement: nothing blocks it, and nobody else has the lock") { t in
            func again(_ change: (inout QueuedRun.Facts) -> Void = { _ in }) -> QueuedRun.Stale? { stale { $0.again = .safeReplacement; change(&$0) } }
            t.expectNil(again())
            t.expectEqual(again { $0.dependenciesBlocked = true }, .dependenciesBlocked)
            t.expectEqual(again { $0.state = .blocked }, .blocked)
            t.expectNil(again { $0.state = .blocked; $0.dependenciesBlocked = true; $0.continuesNoWork = true })
            t.expectEqual(again { $0.lock = "run-2" }, .lockChanged)
            t.expectEqual(again { $0.lock = nil; $0.checkout = "run-2" }, .lockChanged)
            for owner in [nil, "run-1"] { t.expectNil(again { $0.lock = owner; $0.checkout = owner }, owner ?? "nobody") }
            t.expectNil(stale { $0.dependenciesBlocked = true }, "asked of a replacement only")
            t.expectNil(stale { $0.checkout = "run-2" })
        },

        TestCase(":560 — a wait for an account keeps the lock's guard, and lets in only who was recorded") { t in
            for lock in [nil, "another-run"] {
                t.expectEqual(stale { $0.again = .accountWait; $0.lock = lock }, .lockChanged)
                t.expectNil(stale { $0.again = .accountWait; $0.lock = lock; $0.owner = "other"; $0.recordedWait = true })
                t.expectEqual(stale { $0.again = .maxTurns; $0.lock = lock; $0.owner = "other"; $0.recordedWait = true }, .lockChanged)
            }
        },

        TestCase("The order: what is asked first is what is said") { t in
            t.expectEqual(stale { $0.found = false; $0.owner = "other"; $0.state = .done }, .notFound)
            t.expectEqual(stale { $0.pendingResponse = true; $0.owner = "other"; $0.parkApplies = true; $0.parks = true }, .waitingForResponse)
            t.expectEqual(stale { $0.owner = "other"; $0.parkApplies = true; $0.parks = true }, .waitingOnReview)
            t.expectEqual(stale { $0.owner = "other"; $0.state = .done }, .ownerChanged)
            t.expectEqual(stale { $0.again = .safeReplacement; $0.dependenciesBlocked = true; $0.state = .blocked; $0.lock = "x" }, .dependenciesBlocked)
            t.expectEqual(stale { $0.again = .safeReplacement; $0.state = .blocked; $0.lock = "x" }, .blocked)
            t.expectEqual(stale { $0.again = .safeReplacement; $0.state = .done; $0.lock = "x" }, .lockChanged)
            t.expectEqual(stale { $0.again = .maxTurns; $0.state = .done; $0.lock = "x" }, .terminal)
            t.expectEqual(stale { $0.again = .maxTurns; $0.state = .todo; $0.lock = "x" }, .notInProgress)
            t.expectEqual(QueuedRun.Stale.allCases.count, 12)
        },
    ])
}
