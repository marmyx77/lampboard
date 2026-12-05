import Foundation
import LampBoardCore
import TestKit

/// What a project's first chat says of its role's run (J2): «reading» only while a run is
/// queued or going; a failed run says why, in the person's words, and offers «Try again».
enum InterviewRunSuite {

    static func run(_ status: String?, _ state: RunState?, _ code: String? = nil, held: Bool = false) -> InterviewRun {
        InterviewRun.of(status: status, run: state?.rawValue, code: code, held: held)
    }

    static let suite = TestSuite("First chat's run", [

        TestCase("J2: every state the first task can be in says reading only when a run is queued or going") { t in
            let reading: Set<RunState> = [.queued, .launching, .launched, .launchUnsure, .running, .settling]
            for state in RunState.allCases {
                let said = run("ready", state)
                t.expectEqual(said.phase == .reading, reading.contains(state), "\(state.rawValue): \(said.phase.rawValue)")
            }
            // A task that is not going reads nothing, whatever its last run said.
            for status in ["deferred", "suspended", "done", "failed", "unknown", "dropped"] {
                for state in RunState.allCases {
                    t.expect(run(status, state).phase != .reading, "\(status) after \(state.rawValue)")
                }
            }
            t.expect(run("ready", nil).phase != .reading, "no run at all is no reading")
            t.expect(run(nil, nil).phase != .reading, "no task at all is no reading")
        },

        TestCase("J2: the named states, each said as what it is") { t in
            t.expectEqual(run("ready", .queued), InterviewRun(phase: .reading))
            t.expectEqual(run("ready", .running), InterviewRun(phase: .reading))
            t.expectEqual(run("suspended", .failed, "quota", held: true), InterviewRun(phase: .held))
            t.expectEqual(run("deferred", .succeeded, held: true), InterviewRun(phase: .held))
            t.expectEqual(run("failed", .failed, "launch_failed"), InterviewRun(phase: .failed, failure: .launch))
            t.expectEqual(run("failed", .failed, "never_started"), InterviewRun(phase: .failed, failure: .launch))
            t.expectEqual(run("failed", .failed, "could_not_start"), InterviewRun(phase: .failed, failure: .launch))
            t.expectEqual(run("failed", .failed, "login_required"), InterviewRun(phase: .failed, failure: .login))
            t.expectEqual(run("failed", .failed, "account_action"), InterviewRun(phase: .failed, failure: .login))
            t.expectEqual(run("failed", .failed, "model_quota"), InterviewRun(phase: .failed, failure: .quota))
            t.expectEqual(run("failed", .timedOut), InterviewRun(phase: .failed, failure: .timedOut))
            t.expectEqual(run("failed", .failed, "inactivity"), InterviewRun(phase: .failed, failure: .timedOut))
            t.expectEqual(run("failed", .cancelled), InterviewRun(phase: .failed, failure: .stopped), "stopped")
            t.expectEqual(run("ready", .stopping), InterviewRun(phase: .failed, failure: .stopped))
            t.expectEqual(run("failed", .failed, "harness_crash"), InterviewRun(phase: .failed, failure: .crashed), "a crash")
            t.expectEqual(run("failed", .failed), InterviewRun(phase: .failed, failure: .crashed))
            t.expectEqual(run("unknown", .unknown), InterviewRun(phase: .failed, failure: .cutShort))
            t.expectEqual(run("failed", .interrupted), InterviewRun(phase: .failed, failure: .cutShort))
            t.expectEqual(run("dropped", .cancelled), InterviewRun(phase: .failed, failure: .dropped))
            t.expectEqual(run("ready", nil), InterviewRun(phase: .failed, failure: .notStarted))
            t.expectEqual(run(nil, nil), InterviewRun(phase: .failed, failure: .notStarted))
            // A retry that waits for its time: its last try failed, and the person may start it now.
            t.expectEqual(run("ready", .scheduled, "busy"), InterviewRun(phase: .failed, failure: .crashed))
            t.expectEqual(run("done", .succeeded), InterviewRun(phase: .ended))
            // A hold is said first.
            t.expectEqual(run("failed", .failed, "launch_failed", held: true), InterviewRun(phase: .held))
        },

        TestCase("J2: a failure is said in the person's words, no id, with «Try again» and the account where it fits") { t in
            for failure in InterviewRun.Failure.allCases {
                guard let said = InterviewRun(phase: .failed, failure: failure).words(role: "chief") else { t.fail("\(failure) says nothing"); continue }
                let all = said.title + " " + said.text
                t.expect(!all.contains("reading"), "\(failure): \(all)")
                t.expect(!all.contains("_") && !all.contains("first-") && !all.contains("#"), "no ids, no codes: \(all)")
                t.expectEqual(said.tryAgain, failure != .dropped, "\(failure)")
                t.expectEqual(said.pickAccount, failure == .login || failure == .quota, "\(failure)")
            }
            t.expectEqual(InterviewRun(phase: .failed, failure: .launch).words(role: "chief")?.title, "chief could not start")
            t.expectEqual(InterviewRun(phase: .failed, failure: .login).words(role: "chief")?.title, "chief's login needs renewing")
            t.expectEqual(InterviewRun(phase: .failed, failure: .stopped).words(role: "chief")?.title, "chief was stopped")
            t.expectEqual(InterviewRun(phase: .failed, failure: .timedOut).words(role: "chief")?.title, "chief ran out of time")
            t.expectNil(InterviewRun(phase: .reading).words(role: "chief"), "reading says reading")
            t.expectNil(InterviewRun(phase: .held).words(role: "chief"), "a hold says its own words")
            t.expectEqual(InterviewRun(phase: .ended).words(role: "chief")?.tryAgain, false)
        },

        TestCase("J2: a task waiting on the person's answer is held, never reading, even with no reason said") { t in
            t.expectEqual(InterviewHold.of(status: "deferred", reason: nil, stopped: false, paused: false, account: nil, resumesAt: nil)?.kind, .other)
        },

        TestCase("J2: the wire carries it; a lampd that does not say it reads as before") { t in
            var wire = InterviewWire(task: "first-shop-1", project: "shop", role: "chief", way: .ask, words: nil, stage: .open, questions: [], answers: [:], skipped: false,
                                     version: nil, title: nil, text: nil, rows: [], chosen: [])
            wire.run = InterviewRun(phase: .failed, failure: .launch)
            let data = try? JSONEncoder().encode(wire)
            t.expectEqual(data.flatMap { try? JSONDecoder().decode(InterviewWire.self, from: $0) }?.run, wire.run)
            t.expectEqual(InterviewAction.Verb(rawValue: "retry"), .retry)
            t.expectNil(InterviewAsk(ask: "a", action: InterviewAction(verb: .retry, task: "first-shop-1")).problem)
        },
    ])
}

/// The person's lines, kept by their conversation (J2, B).
enum InterviewLinesSuite {
    static let suite = TestSuite("First chat's lines", [
        TestCase("J2: what the person said in one project's first chat never shows in the next project's") { t in
            var lines = InterviewLines()
            let t0 = Date(timeIntervalSince1970: 1_800_000_000)
            lines.add("A bakery's order page", at: t0, project: "bakery", task: "first-bakery-1")
            t.expectEqual(lines.of(project: "bakery", task: "first-bakery-1").map(\.text), ["A bakery's order page"])
            t.expectEqual(lines.of(project: "shop", task: "first-shop-1").map(\.text), [], "another project's chat starts empty")
            t.expectEqual(lines.of(project: "bakery", task: "first-bakery-2").map(\.text), [], "and a second first task of the same project too")
            lines.add("Shoes", at: t0.addingTimeInterval(5), project: "shop", task: "first-shop-1")
            t.expectEqual(lines.of(project: "shop", task: "first-shop-1").map(\.text), ["Shoes"])
            t.expectEqual(lines.of(project: "bakery", task: "first-bakery-1").count, 1, "and back again, its own are still there")
        },
        TestCase("after Send the person's answers are theirs in the chat: each question with the option chosen, as lampd writes them on the task") { t in
            // Real use, 4 December 2026: after «Send» the answers were nowhere in the chat.
            var w = InterviewWire(task: "first-shop-1", project: "shop", role: "chief", way: .ask, words: nil, stage: .questions,
                                  questions: [.init(id: "q1", text: "Who sells today?", options: ["The shops, by phone", "Nobody yet"]),
                                              .init(id: "q2", text: "What must never happen?", options: ["A wrong allergen", "A late delivery", "Both"])],
                                  answers: [:], skipped: false, version: nil, title: nil, text: nil, rows: [], chosen: [])
            t.expectNil(w.answered, "nothing before Send")
            (w.answers, w.stage) = (["q1": 0, "q2": 2], .open)
            t.expectEqual(w.answered, "Who sells today? The shops, by phone\nWhat must never happen? Both")
            (w.answers, w.skipped) = ([:], true)
            t.expectEqual(w.answered, InterviewWire.skippedWords)
        },
    ])
}

/// The card a first chat shows (J2): «Creating» or «reading» only while its run really goes.
enum InterviewCardSuite {
    static func wire(_ stage: InterviewWire.Stage, _ run: InterviewRun?, hold: InterviewHold? = nil) -> InterviewWire {
        var w = InterviewWire(task: "first-shop-1", project: "shop", role: "chief", way: .ask, words: nil, stage: stage, questions: [], answers: [:], skipped: false,
                              version: 1, title: nil, text: nil, rows: [], chosen: [], hold: hold)
        w.run = run
        return w
    }

    static let suite = TestSuite("First chat's card", [
        TestCase("the work said yes to, done: «Done» with what it made, never «Creating … not here yet» for ever") { t in
            // Real use, 4 December 2026: the proposal was written and the card still said «Creating what you approved».
            var p = FirstTaskProposal(n: 1, kind: .checkbox, title: "Proposal", text: "x", options: [.init(id: "r1", label: "Proposal")], by: "chief", at: Date(timeIntervalSince1970: 0))
            p.decision = .init(.accepted, by: .person, selected: ["r1"])
            t.expectEqual(InterviewWire.stage(closed: false, asked: false, answered: false, latest: p), .making)
            t.expectEqual(InterviewWire.stage(closed: false, asked: false, answered: false, latest: p, done: true), .made, "its first task done is enough")
            var w = wire(.made, nil)
            w.made = [.init(title: "docs/proposta.md", file: "docs/proposta.md")]
            w.folder = "/home/you/shop"
            t.expectEqual(w.madeCard.title, "Done")
            t.expect(!w.madeCard.hint.contains("not here yet"), w.madeCard.hint)
            t.expectEqual(w.madeFiles.map(\.path), ["/home/you/shop/docs/proposta.md"], "each file it made, to open")
            t.expectEqual(wire(.making, nil).madeCard.title, "Creating what you approved")
            t.expect(!wire(.making, nil).madeCard.hint.contains("not here yet"), "it says where what it makes will be")
            // Item 111 (3.0.101): handed over for review, the card still said «Creating what you approved».
            var review = wire(.making, nil)
            review.inReview = true
            t.expectEqual(review.madeCard.title, "Ready for your review")
            review.inReview = false
            t.expectEqual(review.madeCard.title, "Creating what you approved", "not in review: still being made")
        },
        TestCase("J2: whatever lampd's reason, the held card says it in the person's words: no task ids, no lampd commands; the roles' switch is offered as a button") { t in
            let reasons = ["queued first-bakery-1a2b3c4d#2 waits: this team's roles do not start by themselves (lampd team roles on)",
                           "first-bakery-1a2b3c4d#2 waits: this team's roles do not start by themselves: lampd team roles on --project bakery",
                           "STOP is on: first-bakery-1a2b3c4d#2 waits; lampd resume to go on",
                           "first-bakery-1a2b3c4d#3 waits: lampd is stopping",
                           "first-bakery-1a2b3c4d#2 waits for first-bakery-1a2b3c4d#1 to end",
                           "first-bakery-1a2b3c4d#2 waits: the runs of this machine are going (2 of 2)",
                           "lampd's service has not started it yet: is lampd running on this machine?"]
            for reason in reasons {
                let held = InterviewRun.of(status: "ready", run: "queued", code: nil, held: true)
                t.expectEqual(held.phase, .held)
                guard case .held(let hold) = wire(.open, held, hold: InterviewHold(kind: .other, reason: reason)).card else { return t.fail("not held: \(reason)") }
                let said = hold.words(role: "chief", now: Date(timeIntervalSince1970: 1_800_000_000))
                for not in ["first-bakery", "#2", "#3", "lampd team", "lampd resume", "--project", "(lampd", "queued "] {
                    t.expect(!said.title.contains(not) && !said.text.contains(not), "\(reason) → «\(said.title)» «\(said.text)» has \(not)")
                }
                if reason.contains("roles do not start by themselves") {
                    t.expectEqual(said.step?.rawValue, "openTeam", reason)
                    t.expectEqual(said.button, "Open the team", reason)
                }
            }
            for kind in [InterviewHold.Kind.stopped, .budget] {
                let said = InterviewHold(kind: kind, reason: "first-bakery-1a2b3c4d#2 waits: lampd stop off").words(role: "chief", now: Date())
                t.expect(!said.text.contains("first-bakery") && !said.text.contains("lampd stop"), "\(kind): \(said.text)")
            }
        },
        TestCase("J2: a run that fails while what was approved is being made shows the failure and «Try again», not «Creating»") { t in
            let failed = InterviewRun(phase: .failed, failure: .crashed)
            guard case .failed(let said) = wire(.making, failed).card else { return t.fail("\(wire(.making, failed).card)") }
            t.expect(said.tryAgain)
            t.expectEqual(wire(.making, InterviewRun(phase: .failed, failure: .login)).card, .failed(InterviewRun(phase: .failed, failure: .login).words(role: "chief")!))
            t.expectEqual(wire(.making, InterviewRun(phase: .reading)).card, .creating, "going: creating")
            t.expectEqual(wire(.making, nil).card, .creating, "a lampd that does not say: as before")
            t.expectEqual(wire(.making, InterviewRun(phase: .ended)).card, .creating, "its run ended well: what it made is said in the project")
            let stop = InterviewHold(kind: .stopped, reason: "STOP is on")
            t.expectEqual(wire(.making, failed, hold: stop).card, .held(stop), "a hold first")
        },
        TestCase("J2: the open chat: held, failed, then reading only while a run goes") { t in
            t.expectEqual(wire(.open, InterviewRun(phase: .reading)).card, .reading)
            guard case .failed = wire(.open, InterviewRun(phase: .failed, failure: .launch)).card else { return t.fail("not failed") }
            t.expectEqual(wire(.made, InterviewRun(phase: .failed, failure: .launch)).card, .made, "made is made")
        },
    ])
}
