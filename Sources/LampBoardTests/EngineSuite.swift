import Foundation
import LampBoardCore
import TestKit

/// The engine's states (docs/11), pair by pair. Each line is a state and what it
/// takes, written from the contract and not from the code: `event>state` moves,
/// `event=` changes nothing, every other event is refused.
enum EngineSuite {

    /// A state's line: `event>state`, or `event=`.
    static func check<S: EngineState>(_ t: Assertions, _ type: S.Type, _ lines: [String: String]) {
        t.expectEqual(Set(lines.keys), Set(S.allCases.map(\.rawValue)), "every \(S.noun) state has its line")
        for state in S.allCases {
            var wants: [String: EngineMove<S>] = [:]
            for word in (lines[state.rawValue] ?? "").split(separator: " ") {
                if word.hasSuffix("=") {
                    wants[String(word.dropLast())] = .same
                } else {
                    let parts = word.split(separator: ">").map(String.init)
                    guard parts.count == 2, let to = S(rawValue: parts[1]) else { t.fail("not a line: \(word)"); continue }
                    wants[parts[0]] = .to(to)
                }
            }
            for name in wants.keys where S.Event(rawValue: name) == nil { t.fail("no event \(name)") }
            for event in S.Event.allCases {
                let got = state.after(event)
                let want = wants[event.rawValue] ?? .refused("a \(state.rawValue) \(S.noun) does not take \(event.rawValue)")
                t.expect(got == want, "\(state.rawValue) + \(event.rawValue): \(got), wanted \(want)")
            }
            t.expectEqual(state.isTerminal, !wants.values.contains { $0.state != nil }, "\(state.rawValue) terminal")
        }
    }

    static let suite = TestSuite("The engine's states", [

        TestCase("a run: every state and every event") { t in
            let starting = "claim>running stop>stopping interrupt>interrupted proven_dead>failed unsure>unknown"
            check(t, RunState.self, [
                "queued": "dispatch>launching stop>cancelled cancel>cancelled",
                "scheduled": "due>queued stop>cancelled cancel>cancelled",
                "launching": "accepted>launched unanswered>launch_unsure launch_refused>failed " + starting,
                "launched": "accepted= " + starting,
                "launch_unsure": starting,
                "running": "stop>stopping exited>settling interrupt>interrupted proven_dead>failed unsure>unknown",
                "stopping": "stop= exited>settling proven_dead>cancelled unsure>unknown",
                "settling": "exited= succeed>succeeded fail>failed time_out>timed_out cancel>cancelled interrupt>interrupted proven_dead>failed unsure>unknown",
                "succeeded": "", "failed": "", "timed_out": "", "interrupted": "", "cancelled": "cancel=",
                "unknown": "succeed>succeeded fail>failed time_out>timed_out cancel>cancelled interrupt>interrupted requeue>queued unsure=",
            ])
            t.expectEqual(RunState.allCases.filter(\.isLive).map(\.rawValue).sorted(),
                          ["launch_unsure", "launched", "launching", "running", "settling", "stopping"], "a process may be alive")
            t.expectEqual(RunState.allCases.filter(\.isTerminal), RunState.allCases.filter(\.isEnded), "the ends are the ends")
            t.expectEqual(RunState.movable(by: .claim).map(\.rawValue), ["launch_unsure", "launched", "launching"], "what a claim names")
        },

        TestCase("a wake: every state and every event") { t in
            check(t, WakeState.self, [
                "requested": "skip>skipped hold>held coalesce>coalesced queue>queued cancel>cancelled",
                "held": "hold= skip>skipped coalesce>coalesced queue>queued cancel>cancelled",
                "queued": "queue= hold>held claim>claimed cancel>cancelled",
                "claimed": "claim= deliver>delivered give_back>returned",
                "returned": "give_back= hold>held coalesce>coalesced queue>queued cancel>cancelled",
                "delivered": "deliver=", "skipped": "skip=", "coalesced": "coalesce=", "cancelled": "cancel=",
            ])
            t.expectEqual(WakeState.open, WakeState.allCases.filter { !$0.isTerminal }, "open is not ended")
        },

        TestCase("a piece of work: every state and every event") { t in
            check(t, WorkState.self, [
                "backlog": "plan>todo checkout>in_progress cancel>cancelled",
                "todo": "plan= checkout>in_progress release= block>blocked finish>done cancel>cancelled",
                "in_progress": "checkout= release>todo review>in_review block>blocked finish>done cancel>cancelled",
                "in_review": "checkout>in_progress release>todo review= block>blocked finish>done cancel>cancelled",
                "blocked": "checkout>in_progress block= finish>done cancel>cancelled",
                "done": "finish= reopen>todo", "cancelled": "cancel= reopen>todo",
            ])
        },

        TestCase("an answer's trip: every state and every event") { t in
            check(t, DeliveryState.self, [
                "pending": "claim>delivering release= wake_returned= fail>failed",
                "delivering": "deliver>delivered fall_back>fallback_queued release>pending expire_lease>pending fail>failed",
                "fallback_queued": "deliver>delivered fall_back= wake_returned>pending fail>failed",
                "delivered": "deliver=", "failed": "fail= retry>pending",
            ])
        },

        TestCase("a request: every state and every event, and what each kind takes") { t in
            check(t, RequestState.self, [
                "pending": "accept>accepted reject>rejected answer>answered cancel>cancelled expire>expired fail>failed",
                "accepted": "accept=", "rejected": "reject=", "answered": "answer=", "cancelled": "cancel=", "expired": "expire=", "failed": "fail=",
            ])
            let takes: [String: String] = [
                "ask_user_questions": "answer", "request_confirmation": "accept reject", "request_checkbox_confirmation": "accept reject",
                "request_item_verdicts": "answer reject", "suggest_tasks": "accept reject", "decision": "answer",
            ]
            t.expectEqual(Set(takes.keys), Set(Engine.RequestKind.allCases.map(\.rawValue)), "the five kinds, and a choice with effects")
            for kind in Engine.RequestKind.allCases {
                let mine = Set((takes[kind.rawValue] ?? "").split(separator: " ").map(String.init)).union(["cancel", "expire", "fail"])
                for state in RequestState.allCases {
                    for event in RequestState.Event.allCases {
                        let got = kind.after(state, event)
                        if mine.contains(event.rawValue) {
                            t.expect(got == state.after(event), "\(kind.rawValue) \(state.rawValue) + \(event.rawValue)")
                        } else {
                            t.expect(got == .refused("a \(kind.rawValue) does not take \(event.rawValue)"), "\(kind.rawValue) refuses \(event.rawValue)")
                        }
                    }
                }
                t.expectEqual(kind.defaultContinuation.rawValue, kind == .requestConfirmation ? "none" : "wake_assignee", kind.rawValue)
            }
        },

        TestCase("a product: every state and every event") { t in
            let open = "merge>merged close>closed fail>failed archive>archived"
            check(t, ProductState.self, [
                "draft": "activate>active ask_review>ready_for_review " + open,
                "active": "activate= ask_review>ready_for_review " + open,
                "ready_for_review": "ask_review= approve>approved ask_changes>changes_requested " + open,
                "approved": "approve= ask_changes>changes_requested " + open,
                "changes_requested": "ask_review>ready_for_review approve>approved ask_changes= " + open,
                "merged": "merge= archive>archived", "closed": "close= reopen>active archive>archived",
                "failed": "fail= reopen>active archive>archived", "archived": "archive=",
            ])
            t.expectEqual(ProductState.allCases.map(\.review), ["none", "none", "needs_review", "approved", "changes_requested", "none", "none", "none", "none"], "the review is read from the state")
        },

        TestCase("a cost, a routine and its runs: every state and every event") { t in
            check(t, CostState.self, ["unpriced": "estimate>estimated report>reported", "estimated": "estimate= report>reported", "reported": ""])
            check(t, RoutineState.self, [
                "active": "pause>paused resume= archive>archived", "paused": "pause= resume>active archive>archived", "archived": "archive= restore>paused",
            ])
            check(t, RoutineRunState.self, [
                "received": "coalesce>coalesced skip>skipped create>item_created complete>completed fail>failed",
                "item_created": "create= complete>completed fail>failed",
                "coalesced": "coalesce=", "skipped": "skip=", "completed": "complete=", "failed": "fail=",
            ])
        },

        TestCase("a role: every state and every command, as Paperclip's policy.ts has them") { t in
            let wants: [String: String] = [
                "pending_approval": "approve>preparing reject>rejected terminate>terminating",
                "preparing": "pause>pausing terminate>terminating complete>verifying retry=",
                "verifying": "pause>pausing terminate>terminating complete>ready retry=",
                "ready": "pause>pausing resume= terminate>terminating",
                "pausing": "pause= terminate>terminating complete>paused retry=",
                "paused": "pause= resume>resuming terminate>terminating",
                "resuming": "pause>pausing resume= terminate>terminating complete>ready retry=",
                "terminating": "terminate= complete>cleaning_up retry=",
                "cleaning_up": "terminate= complete>terminated retry=",
                "terminated": "terminate=", "rejected": "reject= terminate=",
            ]
            t.expectEqual(Set(wants.keys), Set(RoleState.allCases.map(\.rawValue)), "every state has its line")
            for state in RoleState.allCases {
                for command in RoleState.Command.allCases {
                    let word = (wants[state.rawValue] ?? "").split(separator: " ").first { $0.hasPrefix(command.rawValue + ">") || $0 == command.rawValue + "=" }
                    let want: EngineMove<RoleState> = word.map { w in
                        w.hasSuffix("=") ? .same : RoleState(rawValue: String(w.split(separator: ">")[1])).map { .to($0) } ?? .refused("?")
                    } ?? .refused("a \(state.rawValue) role does not take \(command.rawValue)")
                    t.expect(state.after(command) == want, "\(state.rawValue) + \(command.rawValue): \(state.after(command)), wanted \(want)")
                }
                t.expectEqual(state.isWorkPending, ["preparing", "verifying", "pausing", "resuming", "terminating", "cleaning_up"].contains(state.rawValue), state.rawValue)
                t.expectEqual(state.mayBePurged, ["terminated", "rejected"].contains(state.rawValue), state.rawValue)
            }
            for to in [RoleState.preparing, .verifying, .ready] {
                t.expect(RoleState.resuming.after(.complete, resumeState: to) == .to(to), "resuming completes where it was told: \(to)")
            }
            // compatibilityStatus.
            t.expectEqual(RoleState.ready.shown(execution: "running"), "running", "a ready role is what it does")
            t.expectEqual(RoleState.ready.shown(execution: "odd"), "idle", "or idle")
            t.expectEqual(RoleState.allCases.filter { $0 != .ready }.map { $0.shown() },
                          ["pending_approval", "paused", "paused", "paused", "paused", "paused", "terminated", "terminated", "terminated", "terminated"], "shown")
        },

        // modules/agent-lifecycle/__tests__/lifecycle.test.ts:1164 «does not bypass
        // authorization, verification, or cleanup», 1:1.
        TestCase("a role: authorization, verification and cleanup are not bypassed (Paperclip lifecycle.test.ts:1164)") { t in
            if case .refused = RoleState.pendingApproval.after(.resume) {} else { t.fail("pending_approval + resume") }
            t.expect(RoleState.preparing.after(.complete) == .to(.verifying), "preparing + complete")
            t.expect(RoleState.terminating.after(.complete) == .to(.cleaningUp), "terminating + complete")
            t.expect(RoleState.cleaningUp.after(.complete) == .to(.terminated), "cleaning_up + complete")
            if case .refused = RoleState.terminated.after(.resume) {} else { t.fail("terminated + resume") }
            t.expect(RoleState.terminating.after(.terminate) == .same, "terminating + terminate")
        },

        TestCase("the person's resume takes away every hold but the budget's and the stops'") { t in
            t.expectEqual(Engine.RoleHold.allCases.filter(\.outlivesResume).map(\.rawValue), ["budget", "stop", "project_stop"], "they outlive it")
        },
    ])
}
