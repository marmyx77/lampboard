import Foundation
import LampBoardCore
import TestKit

/// What the team pages say (approved mock 4), read off the mock's own words.
enum CrewWordsSuite {

    static let t0 = Date(timeIntervalSince1970: 1_796_030_820)  // a Sunday, 09:27 UTC
    static let clock = CrewWords.Clock(zone: TimeZone(identifier: "UTC")!)

    static func role(_ state: RoleState = .ready, _ holds: [RoleHold] = []) -> CrewRole { CrewRole(slug: "qa", state: state, holds: holds) }

    static func run(_ title: String = "Checkout retry, tests", state: RunState = .running, minutes: Double = 8) -> CrewRun {
        CrewRun(run: "t#2", task: "t", title: title, state: state, startedAt: t0 - minutes * 60, attempt: 2, tries: 2, wokenBy: "director, by task", wokenAt: t0 - 8 * 60,
                live: RunLive(run: "t#2", phase: .running, message: "Running", words: "npm test: 42 passed, 1 skipped", updatedAt: t0))
    }

    static func cap(_ spent: Int?, of amount: Int, state: String = "ok", window: CostWindow = .week) -> CrewCap {
        CrewCap(policy: BudgetPolicy(id: "p", scope: .role("shop", "qa"), metric: .tokens, window: window, zone: "UTC", amount: amount), spent: spent, state: state)
    }

    static func quiet(_ minutes: Int) -> RunSilence.Summary {
        .init(level: minutes >= 15 ? .critical : .suspicious, seconds: minutes * 60)
    }

    static func text(_ r: CrewRole) -> String { CrewWords.state(r, agent: "Claude Code", machine: "lab", clock: clock).text }

    static let suite = TestSuite("Team pages: what a role says", [
        TestCase("«Clear error» says what lampd did: nothing started, or its task held at its start started again, or why it did not") { t in
            t.expectEqual(CrewWords.cleared("shop/ceo: its error «x» is cleared. It is idle; nothing was started."), "Idle again. Nothing was started.")
            t.expectEqual(CrewWords.cleared(nil), "Idle again. Nothing was started.")
            t.expectEqual(CrewWords.cleared("shop/ceo: its error «x» is cleared. It is idle; \(CrewWords.heldStarted)."), "Idle again. Its task held at its start is started again.")
            t.expectEqual(CrewWords.cleared("shop/ceo: its error «x» is cleared. It is idle; \(CrewWords.heldNotStarted): s1 is dropped."),
                          "Idle again. Its task held at its start did not start again: s1 is dropped.")
        },

        // J5: a held role's page said «Every wake of it became a run.»
        TestCase("J5: with no wake skipped, a held role says why nothing ran, and a free one that every wake ran") { t in
            t.expectEqual(CrewWords.noSkips(role()), "Every wake of it became a run.")
            let held = CrewWords.noSkips(role(.paused, [.budget]))
            t.expect(held.contains("Weekly cap reached") || held.contains("Cap reached"), held)
            t.expect(!held.contains("became a run"), held)
            t.expect(CrewWords.noSkips(role(.paused, [.manual])).contains("Paused by you"), "the person's pause")
        },
        TestCase("a control lampd has no verb for says why, in one sentence, and promises nothing (rule 3)") { t in
            for words in CrewOff.all {
                t.expect(words.hasSuffix(".") && !words.contains("soon") && !words.contains("TODO"), words)
                t.expect(words.contains("lampd") || words.contains("gives this one"), words)
            }
            t.expectEqual(CrewOff.giveTask("director"), "Give it a task goes to the roles lampd runs: director gives this one its work.")
            t.expectEqual(CrewOff.giveTask(nil), "Give it a task goes to the roles lampd runs.")
        },

        TestCase("each state has its lamp and its words (T-L01, T-L28)") { t in
            let wants: [(CrewRole, CrewWords.Lamp, String)] = [
                (role(.pendingApproval), .ghost, "waiting for your yes"), (role(.preparing), .waiting, "getting ready"), (role(.verifying), .waiting, "waits for its test"),
                (role(.resuming), .waiting, "starting again…"), (role(.terminating), .off, "leaving · waiting for its last run to end"),
                (role(.cleaningUp), .off, "leaving · waiting for its last run to end"), (role(.terminated), .off, "left the team"),
                (role(.ready), .idle, "resting"), (role(.ready, [.manual]), .paused, "Paused by you"), (role(.paused, [.manual]), .paused, "Paused by you"),
            ]
            for (r, lamp, words) in wants {
                let state = CrewWords.state(r)
                t.expectEqual(state.lamp, lamp, r.state.rawValue)
                t.expectEqual(state.text, words, r.state.rawValue)
            }
            var busy = role(.verifying)
            busy.busy = true
            t.expectEqual(text(busy), "being tested")
            var working = role()
            working.run = run()
            t.expectEqual(CrewWords.state(working).lamp, .working)
            t.expectEqual(text(working), "working · Checkout retry, tests")
            working.run?.stopAskedAt = t0
            t.expectEqual(text(working), "stopping…")
            t.expectEqual(CrewWords.state(role(), needs: "7 product photos").text, "needs you · 7 product photos")
            t.expectEqual(CrewWords.state(role(), needs: "7 product photos").lamp, .awaiting)
            // T-L20: a ready role whose last run failed is in error, with the engine's fixed words.
            var failed = role()
            failed.error = "its last run failed (unclassified)"
            t.expectEqual(CrewWords.state(failed).lamp, .stopped)
            t.expectEqual(CrewWords.state(failed).text, "error · its last run failed (unclassified)")
            t.expectEqual(CrewWords.state(failed).tone, .failed)
            failed.run = run()
            t.expectEqual(CrewWords.state(failed).lamp, .working, "a new run takes it out of error, as there")
        },

        TestCase("a state the engine adds is seen here, not by a person") { t in
            for state in RoleState.allCases { t.expect(!text(role(state)).isEmpty, state.rawValue) }
            for reason in WakeReason.allCases { t.expect(!CrewCauses.reason(reason).contains("_"), reason.rawValue) }
            for hold in WakeAdmission.Hold.allCases { t.expect(CrewCauses.hold(hold, role: "qa").count > 5, hold.rawValue) }
            for skip in WakeAdmission.Skip.allCases { t.expect(CrewCauses.skip(skip).count > 5, skip.rawValue) }
            for hold in RoleHold.allCases { t.expect(!CrewWords.hold(hold).isEmpty, hold.rawValue) }
        },

        TestCase("holds are a list, the person's first, the cap's with its window (T-L02, T-B13)") { t in
            var r = role(.paused, [.budget, .manual])
            r.cap = cap(600_000, of: 600_000, state: "reached")
            t.expectEqual(CrewWords.holds(r).map(\.text), ["Paused by you", "Weekly cap reached"])
            t.expectEqual(text(r), "Paused by you + Weekly cap reached")
            r.cap = cap(600_000, of: 600_000, state: "reached", window: .month)
            t.expectEqual(text(r), "Paused by you + Monthly cap reached")
            t.expectEqual(text(role(.paused, [.projectStop, .stop])), "STOP is on + Project paused")
        },

        TestCase("a failed test says which of the causes, from the engine's fixed words and from nothing else (T-L05)") { t in
            let wants: [(RoleFailure, CrewFailure.Cause, Int)] = [
                (.signIn, .login, 2), (.modelUnavailable, .model, 3), (.commandUnavailable, .command, 1), (.folderInvalid, .folder, 0), (.timedOut, .slow, 4),
                (.unexpectedOutput, .words, 4), (.environmentUnavailable, .env, 4), (.testFailed, .failed, 4),
            ]
            t.expectEqual(wants.count, RoleFailure.allCases.count)
            for (failure, cause, step) in wants {
                let words = RoleFailure.message(.init(stage: .host, phase: .verifying), failure)
                let read = CrewFailure(error: words, agent: "Claude Code", machine: "lab")
                t.expectEqual(read.cause, cause, failure.rawValue)
                t.expectEqual(read.step, step, failure.rawValue)
                t.expectEqual(CrewFailure(failure, agent: "Claude Code", machine: "lab"), read)
            }
            t.expectEqual(CrewFailure(error: "anything else", agent: "", machine: "lab").cause, .failed)
            var r = role(.verifying)
            r.error = RoleFailure.message(.init(stage: .host, phase: .verifying), RoleFailure.signIn)
            t.expectEqual(text(r), "test failed · Claude Code on lab is not logged in")
            t.expectEqual(CrewWords.state(r).lamp, .stopped)
        },

        TestCase("a quiet run: amber, then red, and not before it is worth it (E-M1)") { t in
            var r = role()
            r.run = run()
            r.run?.quiet = quiet(12)
            t.expectEqual(text(r), "quiet for 12 min · Checkout retry, tests")
            t.expectEqual(CrewWords.state(r).lamp, .working)
            r.run?.quiet = quiet(16)
            t.expectEqual(CrewWords.state(r).lamp, .stopped)
            r.run?.quiet = .init(level: .ok, seconds: 60)
            t.expectEqual(text(r), "working · Checkout retry, tests")
        },

        TestCase("the cap's line: what was spent of what, hot near it, over at it; never a zero for what nobody knows") { t in
            var r = role()
            t.expectNil(CrewWords.cost(r)?.text)
            r.cap = cap(nil, of: 400_000, state: "unknown")
            t.expectEqual(CrewWords.cost(r)?.text, "cap 400k tokens a week")
            r.cap = cap(1_200_000, of: 1_500_000, state: "warning")
            t.expectEqual(CrewWords.cost(r)?.text, "1.2 M tokens this week of 1.5 M")
            t.expectEqual(CrewWords.cost(r)?.heat, .hot)
            r.cap = cap(600_000, of: 600_000, state: "reached")
            t.expectEqual(CrewWords.cost(r)?.heat, .over)
        },

        TestCase("a boss paused, a chain broken (T-C06, T-C01)") { t in
            var r = role()
            r.pausedBosses = ["coder", "director"]
            t.expectEqual(CrewWords.bossPaused(r), "coder, its boss, is paused: what it needs comes to you")
            r.holds = [.manual]
            t.expectNil(CrewWords.bossPaused(r), "it is held itself")
            r.chain = "qa answers to x"
            t.expectEqual(CrewWords.lost(r), "Has no boss: choose one before it can be given work")
        },

        TestCase("the run's card: who woke it, how long, its last words; quiet, stopping, not ended (E-X1, E-X2, E-W1)") { t in
            var card = CrewPage.card(run(), now: t0, machine: "lab", reachable: true, clock: clock)
            t.expectEqual(card.title, "Checkout retry, tests")
            t.expectEqual(card.hint, "8 min, second try")
            t.expectEqual(card.live, "npm test: 42 passed, 1 skipped")
            t.expectEqual(card.lines, ["Woken by director at 09:19, by task. Working on it alone: nobody else can take it."])
            t.expect(card.canStop)
            var quietRun = run()
            quietRun.quiet = quiet(16)
            card = CrewPage.card(quietRun, now: t0, machine: "lab", reachable: true, clock: clock)
            t.expectEqual(card.look, .bad)
            t.expect(card.isQuiet)
            t.expectEqual(card.lines, ["Nothing written for 16 min. It may be stuck."])
            var stopping = run()
            stopping.stopAskedAt = t0
            stopping.stopBy = "mac"
            card = CrewPage.card(stopping, now: t0 + 2, machine: "lab", reachable: true, askedTwice: true, clock: clock)
            t.expectEqual(card.title, "Stopping…")
            t.expectEqual(card.lines, ["Asked at 09:27 by you. It is called stopped only when the process has really ended. You asked twice: it is the same stop."])
            card = CrewPage.card(stopping, now: t0 + 31, machine: "lab", reachable: true, clock: clock)
            t.expectEqual(card.title, "It did not end")
            t.expectEqual(card.look, .bad)
            card = CrewPage.card(run(), now: t0, machine: "lab", reachable: false, clock: clock)
            t.expectEqual(card.canStop, false)
            t.expectEqual(card.lines.last, "lab does not answer: you cannot stop it from here. If you must, do it on lab.")
        },

        TestCase("how a run ended, whoever ended it (E-F10)") { t in
            func end(_ state: RunState, stopBy: String? = nil, cause: String? = nil) -> String {
                var r = run(state: state)
                r.endedAt = r.startedAt.map { $0 + 22 * 60 }
                r.stopBy = stopBy
                r.cause = cause
                return CrewPage.end(r).words
            }
            t.expectEqual(end(.succeeded), "finished, 22 min")
            t.expectEqual(end(.cancelled, stopBy: "mac"), "stopped by you")
            t.expectEqual(end(.cancelled, stopBy: CrewStop.pause), "stopped by your pause")
            t.expectEqual(end(.cancelled, stopBy: CrewStop.cap), "cap reached")
            t.expectEqual(end(.failed, cause: "inactivity"), "did not answer for 30 min")
            t.expectEqual(end(.interrupted), "the machine restarted")
            t.expectEqual(end(.unknown), "not known how it ended")
            for cause in RunErrorClass.allCases { t.expect(!end(.failed, cause: cause.rawValue).contains("_"), cause.rawValue) }
        },

        TestCase("what is said before a role is taken out (T-L18)") { t in
            var page = CrewRolePage(project: "shop", at: t0, role: role())
            page.reports = ["photos"]
            page.heir = "director"
            page.openItems = 2
            page.role.run = run()
            let lines = CrewPage.leaving(page, name: "writer")
            t.expectEqual(lines.map(\.line), ["Stops 1 run now", "photos reports to it", "Its open items go to director"])
            t.expectEqual(lines.map(\.small), ["Checkout retry, tests", "They will report to director", "2 now. Its history and costs are kept"])
        },

        TestCase("an ask says what is wrong with it, and one it cannot read whole is not read") { t in
            t.expectNil(CrewAsk(.team, project: "shop").problem)
            t.expectNotNil(CrewAsk(.pause, project: "shop").problem, "whose")
            t.expectNotNil(CrewAsk(.pause, project: "../shop", role: "qa").problem)
            t.expectNotNil(CrewAsk(.pause, project: "shop", role: "a/b").problem)
            t.expectNotNil(CrewAsk(.stop, project: "shop", role: "qa").problem)
            t.expectNotNil(CrewAsk(.file, project: "shop", role: "qa", path: "../x").problem)
            t.expectNotNil(CrewAsk(.give, project: "shop", role: "qa", text: "  ").problem)
            t.expectNotNil(CrewAsk(.quiet, project: "shop", role: "qa", run: "t#1", minutes: 0).problem)
            let line = MacNodeLink.encode(MacToNode(crew: CrewAsk(id: "1", .pause, project: "shop", role: "qa"), at: t0)) ?? ""
            t.expectEqual(MacNodeLink.decode(MacToNode.self, line)?.crew?.verb, .pause)
            t.expectNil(MacNodeLink.decode(MacToNode.self, line.replacingOccurrences(of: #""verb""#, with: #""until":"x","verb""#)))
        },

        TestCase("only what changed is written (T-L21)") { t in
            let change = CrewChange(files: ["a": "2", "b": "1", "new": "n"], was: ["a": "1", "b": "1"])
            t.expectEqual(change.changed, ["a": "2", "new": "n"])
        },

        TestCase("the chart: a role where it answers, its life over its conversation's, the proposed and the unfinished among them (T-C14, T-L28)") { t in
            func member(_ slug: String, _ boss: String?, _ state: TeamLive.State = .resting) -> TeamLive.Role {
                TeamLive.Role(slug: slug, name: slug, reportsTo: boss, agent: "claude", how: "wakes by task", state: state)
            }
            let live = TeamLive(project: "shop", folder: "/p/shop", name: "Shop", mode: .org, director: "director", account: "work",
                                roles: [member("director", nil), member("coder", "director"), member("qa", "coder")],
                                proposals: [.init(item: "i1", role: "growth", name: "growth", why: "w", tokens: 250_000, instructions: "x", by: "director")], at: t0)
            var paused = CrewRole(slug: "coder", state: .paused, holds: [.manual])
            paused.run = nil
            var qa = CrewRole(slug: "qa")
            qa.pausedBosses = ["coder"]
            qa.run = run()
            var gone = CrewRole(slug: "legacy", state: .terminating)
            gone.run = nil
            let over = CrewRole(slug: "old", state: .terminated)
            let crew = CrewTeam(project: "shop", at: t0, roles: [CrewRole(slug: "director"), paused, qa, gone, over])
            let nodes = CrewChart.nodes(live, crew: crew, awake: ["director": .init(lamp: .awaiting, text: "asks"), "coder": .init(lamp: .working, text: "working")],
                                        drafts: [.init(id: "d1", name: "", agent: "Claude Code", saved: "yesterday")], clock: clock)
            t.expectEqual(nodes.map(\.slug), ["director", "coder", "qa", "legacy", "growth", "d1"], "one that has left is not drawn")
            t.expectEqual(CrewChart.left(live, crew).map(\.slug), ["old"], "kept, and shown when asked for")
            t.expectEqual(nodes.map(\.level), [0, 1, 2, 1, 1, 1])
            t.expectEqual(nodes[0].text, "asks")
            t.expectEqual(nodes[0].badge, "manager · Claude Code")
            t.expectEqual(nodes[1].text, "Paused by you", "its life is over what its conversation shows")
            t.expectEqual(nodes[2].boss, "coder, its boss, is paused: what it needs comes to you")
            t.expectEqual(nodes[2].frame, .working)
            t.expectEqual(nodes[4].frame, .ghost)
            t.expectEqual(nodes[4].cost, "cap 250k tokens a week, if you say yes")
            t.expectEqual(nodes[5].name, "new role")
            t.expectEqual(CrewChart.filtered(nodes, .running).map(\.slug), ["qa"])
            t.expectEqual(CrewChart.filtered(nodes, .held).map(\.slug), ["coder"])
            t.expectEqual(CrewChart.filtered(nodes, .bad).map(\.slug), [])
            t.expectEqual(CrewChart.filtered(nodes, .all, find: "GROW").map(\.slug), ["growth"])
            // An older lampd: the team as it says it, and nothing of a life nobody told.
            // «wakes when given a task» is no more said: no engine reads a role's wake (D220).
            t.expectEqual(CrewChart.nodes(live).map(\.text).first, "resting")
        },

        TestCase("the role page's head names the role's own agent, as its Settings do (Mac round, 02/12)") { t in
            var files = TeamCatalog.template("core-exec-team")!.files
            files[".lampboard.yaml"] = files[".lampboard.yaml"]!.replacingOccurrences(of: "  qa:\n", with: "  qa:\n    agent: \(NousNames.word)\n")
            let check = TeamFormat.check(files: files)
            t.expectEqual(check.team?.role("qa")?.settings.agent, .nous, "\(check.problems)")
            let live = TeamLive.make(folder: "/srv/shop", check: check, state: RegistroState(), ledgers: [:], now: t0)
            let qa = live.roles.first { $0.slug == "qa" }
            t.expectEqual(qa?.agentLabel, NousNames.label)
            // Carried to the Mac and read back there: the same label.
            let back = (try? JSONEncoder().encode(live)).flatMap { try? JSONDecoder().decode(TeamLive.self, from: $0) }
            t.expectEqual(back?.roles.first { $0.slug == "qa" }?.agentLabel, NousNames.label)
            // The team's files changed since the chart was sent: the head says what the files say, as Settings does.
            t.expectEqual(CrewWords.agentLabel("claude", file: .nous), NousNames.label)
            t.expectEqual(CrewWords.agentLabel(NousNames.word, file: nil), NousNames.label)
            t.expectEqual(CrewWords.agentLabel("claude", file: nil), "Claude Code")
        },
        TestCase("T-L20 the chart reads a role in error as its page does, whatever its conversation shows") { t in
            let live = TeamLive(project: "cafe", folder: "/p/cafe", name: "Cafe", mode: .flat, director: nil, account: "work",
                                roles: [TeamLive.Role(slug: "qa", name: "qa", reportsTo: nil, agent: "claude", how: "wakes by task", state: .resting)], at: t0)
            let erring = CrewRole(slug: "qa", error: "its last run failed (unclassified)")
            let page = CrewWords.state(erring)
            let node = CrewChart.nodes(live, crew: CrewTeam(project: "cafe", at: t0, roles: [erring]), awake: ["qa": .init(lamp: .idle, text: "resting")], clock: clock).first
            t.expectEqual(node?.text, page.text)
            t.expectEqual(node?.text, "error · its last run failed (unclassified)")
            t.expectEqual(node?.isBad, true)
            // Its page offers «Clear error» for it, as Paperclip's clear-error; one with no error, or one that left, does not.
            t.expect(CrewWords.clears(erring))
            t.expect(!CrewWords.clears(CrewRole(slug: "qa")))
            t.expect(!CrewWords.clears(CrewRole(slug: "qa", state: .terminated, error: "x")))
            var going = erring
            going.run = CrewRun(run: "t#1", task: "t", title: "t", state: .running)
            t.expect(!CrewWords.clears(going), "a run of it going takes it out by itself")
        },

        TestCase("the log's lines, its foot and its tries") { t in
            let entry = RunLogEntry(seq: 3, part: 0, at: t0, kind: .tool, text: "npm test", tool: "Bash")
            let line = CrewLog.line(entry, clock: clock)
            t.expectEqual(line.text, "Bash npm test")
            t.expectEqual(line.look, .tool)
            t.expectEqual(line.time, "09:27:00")
            for kind in RunLogEntry.Kind.allCases { _ = CrewLog.line(RunLogEntry(seq: 1, part: 0, at: t0, kind: kind, text: "x"), clock: clock) }
            let page = RunLogPage(run: "t#1", attempt: 1, state: .live, asOf: t0, keptDays: 30)
            t.expectEqual(CrewLog.foot(page, reachable: true, clock: clock), "Live, kept for 30 days.")
            t.expectEqual(CrewLog.foot(page, reachable: false, clock: clock), "As of 09:27.")
            t.expectEqual(CrewLog.tryLabel(2), "Second try")
            t.expectEqual(CrewLog.tryLabel(12), "Try 12")
        },

        TestCase("a moment, as a person says it") { t in
            t.expectEqual(clock.day(t0, now: t0), "today 09:27")
            t.expectEqual(clock.next(t0 + 3600, now: t0), "today 10:27")
            t.expectEqual(clock.next(t0 + 86_400, now: t0).hasSuffix("day 09:27"), true)
            t.expectEqual(clock.day(t0 - 86_400, now: t0), "Yesterday 09:27")
            t.expectEqual(clock.day(t0 - 2 * 86_400, now: t0).hasSuffix(" 09:27"), true)
            t.expectEqual(clock.day(t0 - 30 * 86_400, now: t0).contains("day "), false)
        },
    ])
}
