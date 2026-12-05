import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The wake lane (D404): a team's roles start by themselves on the person's word for that
/// team, each by what is its own, and a role's clock rings within its caps. Retries stay off
/// in every case here, as they are in the alpha.
enum WakeLaneSuite {

    typealias Team = WorkWakesSuite.Team
    static let shop = RoleSwitch.name(project: "shop")

    /// The team of the work suites with every word off, retries included.
    static func with(_ t: Assertions, _ items: [String] = ["a", "b", "c"], _ body: (Team) throws -> Void) {
        WorkWakesSuite.with(t, items, roles: false, automatic: false, body)
    }

    static func on(_ s: Team) { _ = TeamCommand.roles(paths: s.p, project: "shop", word: RoleSwitch.on, by: "person", now: s.now) }
    static func clock(_ s: Team, _ role: String, _ setting: CrewClock.Setting) {
        _ = try? WorkCommand.setClock(s.p, .init(project: "shop", role: role), TimerPolicy(setting), by: "person", now: s.now)
    }
    static func rings(_ s: Team, _ role: String) -> [String] {
        s.m.wakes().filter { $0.role == role && $0.reason == WakeReason.timer.rawValue }.map { "\($0.state.rawValue)\($0.error.map { " " + $0 } ?? "")" }
    }
    static func ran(_ s: Team, _ role: String) -> Int { s.m.runs().filter { $0.role == role && $0.startedAt != nil }.count }

    static let switchSuite = TestSuite("lampd: a team's roles, on the person's word", [

        TestCase("D404: off, a role's work waits; the person's word for this team, and no other, starts it; off again, it waits") { t in
            with(t) { s in
                ExecutorSuite.config(s.p, #"{"name":"Probe","probeInterval":7,"teams":["other"]}"#)
                t.expect(PersonOnly.gate(["team", "roles", "--project", "shop", "on"], caller: { .agent("a run") }) != nil, "an agent turns it on")
                t.expectEqual(PersonOnly.gate(["team", "roles", "--project", "shop"], caller: { .agent("a run") }), nil, "reading it is anybody's")
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.settle(3)
                t.expectEqual(ran(s, "qa"), 0)
                t.expectEqual(s.wakes("qa"), ["qa issue_assigned:a held(roles_off)"])
                s.put(RoleSwitch.name(project: "other"))
                s.settle(2)
                t.expectEqual(ran(s, "qa"), 0, "another team's word is not this one's")
                let said = TeamCommand.roles(paths: s.p, project: "shop", word: RoleSwitch.on, by: "person", now: s.now)
                t.expectEqual(said.code, 0)
                t.expect(said.text.contains("every role starts by itself"), said.text)
                let config = LampDConfig.load(s.p.configFile).config
                t.expect(config.registro && config.executor && config.teams == ["other", "shop"] && config.name == "Probe" && config.probeInterval == 7, "\(config)")
                s.settle(3)
                t.expectEqual(s.wakes("qa"), ["qa issue_assigned:a delivered"])
                t.expectEqual(ran(s, "qa"), 1)
                t.expectEqual(TeamCommand.roles(paths: s.p, project: "shop", word: RoleSwitch.off, by: "person", now: s.now).code, 0)
                _ = s.person(["assign", "--item", "b", "--to", "qa"])
                s.settle(3)
                t.expectEqual(ran(s, "qa"), 1)
                t.expect(s.wakes("qa").contains("qa issue_assigned:b held(roles_off)"), "\(s.wakes("qa"))")
                t.expectEqual(TeamCommand.roles(paths: s.p, project: "shop", word: "maybe", by: "person", now: s.now).code, 2)
            }
        },

        // theirs: server/src/services/heartbeat/queue.ts#enqueueWakeup (a delegated issue wakes its assignee) at dadbc495
        TestCase("D404: what follows from the team's work goes on its word, retries off: a director's delegation, a dependency ended, all parts ended") { t in
            with(t) { s in
                on(s)
                _ = s.person(["assign", "--item", "a", "--to", "ceo", "--backlog"])
                t.expectEqual(s.by("ceo", ["assign", "--item", "a", "--to", "qa"]).code, 0)
                s.settle(4)
                t.expectEqual(s.wakes("qa"), ["qa issue_assigned:a delivered"])
                t.expect(!RetrySwitch.isOn(word: try Store.open(s.p).read { try $0.setting(RetrySwitch.name) }), "retries stay off")
                // b waits for c; c ends: b's role is woken by it.
                _ = s.person(["assign", "--item", "b", "--to", "cto"])
                _ = s.person(["depends", "--item", "b", "--on", "c"])
                s.settle(3)
                let before = ran(s, "cto")
                s.close("c")
                s.settle(4)
                t.expect(s.m.wakes().contains { $0.role == "cto" && $0.reason == WakeReason.blockersResolved.rawValue && $0.state == .delivered }, "\(s.m.said())")
                t.expect(ran(s, "cto") > before)
            }
        },

        TestCase("T-C12: an item given to a role on the Mac or the phone wakes it once, its work in hand, retries off") { t in
            with(t) { s in
                on(s)
                try RegistroStore(paths: s.p).append([RegistroEvent(at: s.now, .given(item: "a", to: "shop/qa"))])
                let read = s.settle(3).joined(separator: "\n")
                t.expectEqual(s.wakes("qa"), ["qa issue_assigned:a delivered"])
                t.expect(read.contains("Your piece of work is a."), read)
                s.settle(3)
                t.expectEqual(ran(s, "qa"), 1, "once for the gift")
            }
        },

        // Theirs wakes the requester when the board decides (approval_approved); ours, the proposer of a role.
        TestCase("T-H09: who proposed a role is woken once by the person's answer, on the team's word, retries off") { t in
            with(t, []) { s in
                on(s)
                let proposal = RoleProposal(role: "growth", name: "Growth", why: "w", instructions: "Grow.", tokens: 1000, reportsTo: "ceo", title: nil, skills: [])
                try RegistroStore(paths: s.p).append([RegistroEvent(at: s.now, .created(proposal.item(id: "rp1", project: "shop", by: "qa", account: "default", now: s.now)))])
                WorkF.answer(s.p, "rp1", RoleProposal.notNow, at: s.now + 10)
                s.settle(4)
                let told = s.m.wakes().filter { $0.role == "qa" && $0.reason == WakeReason.decisionResolved.rawValue }
                t.expectEqual(told.map(\.state), [.delivered])
                t.expectEqual(ran(s, "qa"), 1, "one run reads it")
            }
        },

        TestCase("G1: a role woken while its team's roles do not start is kept held, never skipped, and starts on the word") { t in
            with(t) { s in
                let asked = TeamCommand.wake(paths: s.p, project: "shop", role: "qa", trigger: .message, by: .person, now: s.now)
                t.expectEqual(asked.code, 3)
                t.expect(asked.text.hasPrefix("hold roles_off: kept"), asked.text)
                s.settle(3)
                t.expectEqual(s.m.wakes().filter { $0.role == "qa" }.map { "\($0.state.rawValue) \($0.holdReason ?? "-")" }, ["held roles_off"])
                t.expectEqual(ran(s, "qa"), 0)
                on(s)
                s.settle(3)
                t.expectEqual(s.m.wakes().filter { $0.role == "qa" }.map(\.state), [.delivered])
                t.expectEqual(ran(s, "qa"), 1)
            }
        },

        TestCase("G12: open work nobody will pick up says why: its team's roles do not start, and the command that starts them") { t in
            with(t) { s in
                // A step given to qa, whose wake is kept roles_off: it is no path of its own.
                TeamSuite.write(s.p, ["new", "--kind", "only_you", "--project", "shop", "--role", "qa", "--title", "Sign the form", "--id", "o1"], at: s.now)
                try RegistroStore(paths: s.p).append([RegistroEvent(at: s.now + 1, .given(item: "o1", to: "shop/qa"))])
                s.settle(2)
                // A wake kept roles_off is no path of its own: it starts nothing until the person says so.
                var kept = WakeDesk.make(.init(project: "shop", role: "qa"), .assigned, source: .assignment, item: "o1", by: .person, "you", at: s.now)
                kept.state = .held
                kept.holdReason = WakeAdmission.Hold.rolesOff.rawValue
                t.expect(!RecoveryDesk.goes(kept, run: nil, roleOpen: false, now: s.now), "held roles_off is no path")
                kept.holdReason = WakeAdmission.Hold.gathering.rawValue
                t.expect(RecoveryDesk.goes(kept, run: nil, roleOpen: false, now: s.now), "held gathering goes")
                var said: [String] = []
                for step in [600.0, 1800, 3600] {
                    let events = s.m.waker.round(now: s.now + step, enabled: ["shop"], teams: TeamsConfig.load(s.p.teamsFile), stopped: false).events
                    for event in events { if case .created(let item) = event.change, item.title.hasPrefix("Open work") { said.append(item.detail ?? "") } }
                }
                t.expect(said.contains { $0.contains("Sign the form") && $0.contains("«Roles start by themselves»") }, "\(said)")
            }
        },

        TestCase("RoleWake.assignee, the routines' door: the work's role is woken once on the team's word, kept while it does not start") { t in
            with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa", "--backlog"])
                try Store.open(s.p).write { try $0.query("UPDATE work SET state = 'todo' WHERE item = 'a'") }
                t.expect(try RoleWake.assignee(paths: s.p, item: "a", by: "routine", now: s.now))
                t.expect(try !RoleWake.assignee(paths: s.p, item: "a", by: "routine", now: s.now), "once")
                t.expect(try !RoleWake.assignee(paths: s.p, item: "nobody's", by: "routine", now: s.now))
                s.settle(2)
                t.expectEqual(ran(s, "qa"), 0, "kept while the team's roles do not start")
                on(s)
                s.settle(3)
                t.expectEqual(ran(s, "qa"), 1)
            }
        },

        // The rehearsal's second proof: a decided, a question with no deadline, one with one, given by `work assign`.
        TestCase("G12: work given while roles are off, of any kind, is said nobody's after the settling time, with the command") { t in
            with(t, ["d1", "q1", "q2"]) { s in
                TeamSuite.write(s.p, ["new", "--kind", "decided", "--project", "shop", "--role", "ceo", "--title", "Ship the box", "--id", "d1"], at: s.now)
                for id in ["d1", "q1", "q2"] { _ = s.person(["assign", "--item", id, "--to", id == "d1" ? "cto" : "qa"]) }
                s.settle(2, step: 30)
                func cards(_ at: Date) -> [String] {
                    s.m.waker.round(now: at, enabled: ["shop"], teams: TeamsConfig.load(s.p.teamsFile), stopped: false).events.compactMap { event in
                        if case .created(let item) = event.change, item.title.hasPrefix("Open work") { return item.detail }
                        return nil
                    }
                }
                t.expectEqual(cards(s.now), [], "not before the settling time")
                let said = cards(s.now + AssignedWork.settlingMost + 60).joined(separator: "\n")
                t.expect(said.contains("(cto): given to cto, and nothing will start it") && said.contains("«Roles start by themselves»"), said)
                t.expect(said.contains("(qa)"), said)
            }
        },

        TestCase("T-L30: Run now for any role of a team whose roles start; kept, with the switch named, while they do not") { t in
            with(t) { s in
                let desk = CrewDesk(paths: s.p, environment: ["HOME": s.p.home], caller: .person, now: { s.now })
                let kept = desk.answer(CrewAsk(.wake, project: "shop", role: "qa"))
                t.expect(kept.ok && (kept.words ?? "").contains("«Roles start by themselves»") && !(kept.words ?? "").contains("lampd "), kept.words ?? "")
                s.settle(2)
                t.expectEqual(ran(s, "qa"), 0)
                t.expect(desk.answer(CrewAsk(.role, project: "shop", role: "qa")).role?.line.contains { $0.why == "Waits: this team's roles do not start by themselves" } == true, "said on its page")
                let roles = desk.answer(CrewAsk(.roles, project: "shop", on: true))
                t.expect(roles.ok, roles.words ?? "")
                t.expectEqual(desk.answer(CrewAsk(.team, project: "shop")).team.map { [$0.rolesRun, $0.engineOn] }, [true, true])
                s.settle(3)
                t.expectEqual(ran(s, "qa"), 1, "the kept one goes")
                t.expect(desk.answer(CrewAsk(.wake, project: "shop", role: "qa")).ok)
                s.settle(3)
                t.expectEqual(ran(s, "qa"), 2)
                let agent = CrewDesk(paths: s.p, environment: ["HOME": s.p.home], caller: .agent("a run"), now: { s.now }).answer(CrewAsk(.roles, project: "shop", on: false))
                t.expect(!agent.ok, "an agent turns it off")
            }
        },
    ])

    static let comments = TestSuite("lampd: a comment wakes the role that has the work", [

        // Theirs wakes an issue's assignee for a comment (issue_commented), its words in the run.
        TestCase("E-W2 issue_commented: the person's words on a piece of work wake its role once, the run reads them, and they are carried") { t in
            with(t) { s in
                on(s)
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.settle(3)
                let before = ran(s, "qa")
                let words = ItemMessage(id: "m-1", by: "you", text: "Use the blue one.", at: s.now, device: "phone")
                try RegistroStore(paths: s.p).append([RegistroEvent(at: s.now, .said(item: "a", message: words, back: nil))])
                // An agent's words on it are not the person's.
                let theirs = ItemMessage(id: "m-2", by: "agent", name: "cto", text: "I would not.", at: s.now)
                try RegistroStore(paths: s.p).append([RegistroEvent(at: s.now, .said(item: "a", message: theirs, back: nil))])
                let read = s.settle(3).joined(separator: "\n")
                t.expect(read.contains("Use the blue one.") && !read.contains("I would not."), read)
                t.expectEqual(s.m.wakes().filter { $0.reason == WakeReason.commented.rawValue }.map { "\($0.role) \($0.state.rawValue)" }, ["qa delivered"])
                t.expectEqual(ran(s, "qa"), before + 1)
                t.expect(s.m.registro()["a"]?.thread.first { $0.message.id == "m-1" }?.way.delivered == true, "carried")
                s.settle(3)
                t.expectEqual(ran(s, "qa"), before + 1, "once")
            }
        },

        // The journey's first task (J4): «Sending to lead», «Write to lead…», and the words went to barista, whose work it was.
        // Theirs: a comment wakes the issue's assignee, whoever wrote the issue.
        // theirs: server/src/services/issue-assignment-wakeup.ts#queueIssueAssignmentWakeup at dadbc495
        TestCase("J4: the person's words on work a role has go to that role, and the page names that role, not the one that wrote it") { t in
            with(t) { s in
                on(s)
                // qa wrote it; the director gave it to cto.
                t.expectEqual(s.by("ceo", ["assign", "--item", "a", "--to", "cto"]).code, 0)
                s.settle(3)
                let state = RegistroStore(paths: s.p).state()
                guard let entry = state["a"] else { return t.fail("no item") }
                t.expectEqual(entry.item.owner.role, "qa")
                t.expectEqual(ItemReach(paths: s.p, state: state).route(entry).name, "cto", "the page's «Sending to …» and «Write to …»")
                let words = ItemMessage(id: "m-1", by: "you", text: "Make it bigger.", at: s.now, device: "mac")
                try RegistroStore(paths: s.p).append([RegistroEvent(at: s.now, .said(item: "a", message: words, back: nil))])
                s.settle(3)
                t.expectEqual(s.m.wakes().filter { $0.item == "a" && $0.reason == WakeReason.commented.rawValue }.map(\.role), ["cto"], "and there they go")
            }
        },

        // The journey's first task (J4): the page says «lead gets this when it is next started», and nothing woke it.
        // Theirs: the onboarding chat is an issue of its own, and a comment on it wakes its assignee (issue_commented).
        // theirs: server/src/services/issue-assignment-wakeup.ts at dadbc495
        TestCase("J4: the person's words in the chat with the chief wake the chief once, with no work and no word for the team; its run reads them and they are carried; an agent's wake nobody") { t in
            with(t, []) { s in
                guard let chat = try? ChatDesk(paths: s.p, now: { s.now }).open("shop").1 else { return t.fail("no chat") }
                s.settle(2)
                let before = ran(s, "ceo")
                let words = ItemMessage(id: "m-1", by: "you", text: "Please get the price list ready.", at: s.now, device: "mac")
                let theirs = ItemMessage(id: "m-2", by: "agent", name: "cto", text: "I would wait.", at: s.now)
                try RegistroStore(paths: s.p).append([RegistroEvent(at: s.now, .said(item: chat, message: words, back: nil)),
                                                      RegistroEvent(at: s.now, .said(item: chat, message: theirs, back: nil))])
                let read = s.settle(3).joined(separator: "\n")
                t.expect(read.contains("Please get the price list ready.") && !read.contains("I would wait."), read)
                t.expectEqual(s.m.wakes().filter { $0.item == chat && $0.reason == WakeReason.commented.rawValue }.map { "\($0.role) \($0.state.rawValue)" }, ["ceo delivered"])
                t.expectEqual(ran(s, "ceo"), before + 1)
                t.expect(s.m.registro()[chat]?.thread.first { $0.message.id == "m-1" }?.way.delivered == true, "carried")
                s.settle(3)
                t.expectEqual(ran(s, "ceo"), before + 1, "once")
            }
        },

        TestCase("J4: the chat's words wake the chief within its brakes: its project stopped, they wait and nothing runs; going again, they are read") { t in
            with(t, []) { s in
                guard let chat = try? ChatDesk(paths: s.p, now: { s.now }).open("shop").1 else { return t.fail("no chat") }
                s.settle(2)
                try RegistroSwitches(paths: s.p).setStopped(project: "shop", true)
                let before = ran(s, "ceo")
                let words = ItemMessage(id: "m-1", by: "you", text: "Hold on to this.", at: s.now, device: "mac")
                try RegistroStore(paths: s.p).append([RegistroEvent(at: s.now, .said(item: chat, message: words, back: nil))])
                s.settle(3)
                t.expectEqual(ran(s, "ceo"), before, "stopped: nothing runs")
                t.expectEqual(s.m.wakes().filter { $0.item == chat && $0.reason == WakeReason.commented.rawValue }.map { "\($0.role) \($0.state.rawValue)" }, ["ceo held"])
                try RegistroSwitches(paths: s.p).setStopped(project: "shop", false)
                let read = s.settle(3).joined(separator: "\n")
                t.expect(read.contains("Hold on to this."), "\(s.m.wakes().filter { $0.item == chat }.map { "\($0.state) \($0.holdReason ?? "")" }) \(s.m.said())")
                t.expectEqual(ran(s, "ceo"), before + 1)
            }
        },
    ])

    static let race = TestSuite("lampd: a comment while its run starts", [

        // The rehearsal's second proof: a comment a second after the assignment, while the run starts.
        TestCase("a comment written while the run of its work is queued, launched or reading is read by that run or by the next, never lost") { t in
            for stage in ["same second", "queued", "launched", "running"] {
                with(t) { s in
                    on(s)
                    // Given within a second: the Registro keeps the message's moment to the second.
                    s.now += 0.6
                    _ = s.person(["assign", "--item", "a", "--to", "qa"])
                    if stage == "same second" {
                        let words = ItemMessage(id: "m-same", by: "you", text: "PROBE-RACE same second", at: s.now, device: "phone")
                        try? RegistroStore(paths: s.p).append([RegistroEvent(at: s.now, .said(item: "a", message: words, back: nil))])
                    }
                    s.look(1)
                    let words = ItemMessage(id: "m-\(stage)", by: "you", text: "PROBE-RACE \(stage)", at: s.now, device: "phone")
                    var read: [String] = []
                    func say() { try? RegistroStore(paths: s.p).append([RegistroEvent(at: s.now, .said(item: "a", message: words, back: nil))]); s.now += 1; s.m.look(s.now) }
                    switch stage {
                    case "same second": read += s.runAll()
                    case "queued": say(); read += s.runAll()
                    case "launched": s.m.look(s.now + 1); say(); read += s.runAll()
                    default: read += s.runAll(during: { say() })
                    }
                    read += s.settle(4)
                    let said = read.contains { $0.contains("PROBE-RACE \(stage)") }
                    t.expect(said, "\(stage): the words reached no run: \(s.m.said())")
                    t.expectEqual(s.m.wakes().filter { $0.reason == WakeReason.commented.rawValue }.map(\.state), [.delivered], stage)
                }
            }
        },
    ])

    static let clocks = TestSuite("lampd: a role's clock, retries off", [

        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › allows legacy generic timer wakes by default when no skip policy is set
        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › allows explicit proactive generic timer wakes without assigned issue work
        TestCase("E-W21: with no work of its own and no skip policy, its clock runs it, each interval once; its standing checks ride with it") { t in
            with(t) { s in
                on(s)
                let made = s.now
                clock(s, "cto", .init(every: 15))
                let read = s.settle(10, step: 300)
                let timer = try Store.open(s.p).read { tx in try tx.roleTimer(.init(project: "shop", role: "cto")).map { t in "last \(t.last ?? "-") made \(t.createdAt.timeIntervalSince(made)) due \(String(describing: try tx.due(t, now: s.now)?.timeIntervalSince(made))) end \(String(describing: try tx.lastEnd(t.scope)?.timeIntervalSince(made)))" } }
                let at = s.m.wakes().filter { $0.role == "cto" }.map { "\($0.reason)@\($0.requestedAt.timeIntervalSince(made)) \($0.state.rawValue)" }
                t.expect((2...3).contains(ran(s, "cto")), "\(ran(s, "cto")) runs: \(at) \(timer ?? "-") now \(s.now.timeIntervalSince(made))")
                t.expect(rings(s, "cto").allSatisfy { $0 == "delivered" } && !rings(s, "cto").isEmpty, "\(rings(s, "cto"))")
                t.expect(read.contains { $0.contains("You are cto of shop") && $0.contains("heartbeat_timer") }, "\(read)")
            }
        },

        // theirs (adapted): server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › leaves ineligible timers disarmed without writing skipped wakes or moving their baseline
        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › skips generic timer wakes with no actionable assigned work before adapter execution
        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › allows generic timer wakes when the agent has assigned todo work
        TestCase("E-W21: only with work, and none: one receipt, no model asked, then disarmed with its baseline left; given work, it runs") { t in
            with(t) { s in
                on(s)
                clock(s, "cto", .init(every: 15, onlyWithWork: true))
                s.settle(12, step: 300)
                t.expectEqual(rings(s, "cto"), ["skipped no_work"])
                t.expectEqual(ran(s, "cto"), 0)
                let baseline = try Store.open(s.p).read { try $0.roleTimer(.init(project: "shop", role: "cto"))?.last }
                s.settle(4, step: 300)
                t.expectEqual(rings(s, "cto"), ["skipped no_work"], "disarmed")
                t.expectEqual(try Store.open(s.p).read { try $0.roleTimer(.init(project: "shop", role: "cto"))?.last }, baseline)
                t.expectEqual(try Store.open(s.p).read { try WakeDesk.nextTimer($0, after: s.now, paths: s.p) }, nil)
                _ = s.person(["assign", "--item", "b", "--to", "cto", "--backlog"])
                try Store.open(s.p).write { try $0.query("UPDATE work SET state = 'todo' WHERE item = 'b'") }
                s.settle(2, step: 300)
                t.expect(rings(s, "cto").contains("delivered"), "\(rings(s, "cto"))")
                t.expect(ran(s, "cto") >= 1)
            }
        },

        // theirs (adapted): server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › skips wakes before queueing when per-agent daily run cap is reached
        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › treats zero daily run cap as a hard stop
        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › counts started cancelled runs toward the per-agent daily run cap
        TestCase("E-W4 daily cap: one run a UTC day holds the next wake, whatever woke it, until midnight; zero is never") { t in
            with(t) { s in
                on(s)
                s.now = TimerPolicy.day(s.now).end + 60
                clock(s, "qa", .init(dailyRuns: 1))
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.settle(2)
                t.expectEqual(ran(s, "qa"), 1)
                _ = s.person(["assign", "--item", "b", "--to", "qa"])
                s.settle(4)
                t.expectEqual(ran(s, "qa"), 1)
                let held = s.m.wakes().first { $0.role == "qa" && $0.item == "b" }
                t.expectEqual(held.map { "\($0.state.rawValue) \($0.holdReason ?? "-")" }, "held daily_cap")
                t.expectEqual(held?.holdUntil, TimerPolicy.day(s.now).end)
                let page = CrewRead(paths: s.p, now: s.now).page("shop", "qa")
                t.expect(page?.line.contains { $0.why == "Waits: enough runs for today" } == true, "\(page?.line ?? [])")
                s.now = TimerPolicy.day(s.now).end + 1
                s.settle(2, step: 60)
                t.expectEqual(ran(s, "qa"), 2, "after midnight UTC")
                clock(s, "qa", .init(dailyRuns: 0))
                _ = s.person(["assign", "--item", "c", "--to", "qa"])
                for _ in 0..<4 { s.settle(1, step: 7200) }
                t.expectEqual(ran(s, "qa"), 2, "zero is never")
            }
        },

        // theirs: server/src/services/heartbeat/queue.ts#enqueueWakeup heartbeat.wakeOnDemand.disabled at dadbc495
        TestCase("E-W4 on demand off: work given is a skip with its receipt; its clock still rings, about that work") { t in
            with(t) { s in
                on(s)
                clock(s, "qa", .init(every: 15, onDemand: false))
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.look(1)
                t.expectEqual(s.m.wakes().first { $0.role == "qa" && $0.reason == WakeReason.assigned.rawValue }.map { "\($0.state.rawValue) \($0.error ?? "-")" }, "skipped wake_on_demand_disabled")
                s.settle(5, step: 300)
                t.expect(rings(s, "qa").contains("delivered"), "\(rings(s, "qa"))")
                t.expect(s.m.wakes().contains { $0.role == "qa" && $0.reason == WakeReason.timer.rawValue && $0.item == "a" }, "about its work")
            }
        },

        TestCase("D404: a director's clock rings with the word off; another role's is left where it is, and is nobody's deadline; on, it is the engine's") { t in
            with(t) { s in
                let made = s.now
                clock(s, "ceo", .init(every: 15))
                clock(s, "qa", .init(every: 15))
                t.expect(try Store.open(s.p).read { try EngineClock.next($0, after: s.now, paths: s.p) } != nil, "the director's is a deadline")
                s.settle(5, step: 300)
                t.expect(!rings(s, "ceo").isEmpty, "the director's rang")
                t.expectEqual(rings(s, "qa"), [])
                t.expectEqual(try Store.open(s.p).read { try $0.roleTimer(.init(project: "shop", role: "qa"))?.last }, .some(nil))
                clock(s, "ceo", .init())
                t.expectEqual(try Store.open(s.p).read { try WakeDesk.nextTimer($0, after: s.now, paths: s.p) }, nil)
                on(s)
                t.expectEqual(try Store.open(s.p).read { try WakeDesk.nextTimer($0, after: made, paths: s.p) }, Optional(made + 900), "armed, retries off: due since")
            }
        },

        TestCase("T-R28: the clock is the person's and lampd's, never the folder's; one that only checks has none; the page shows what rings") { t in
            with(t) { s in
                on(s)
                let desk = CrewDesk(paths: s.p, environment: ["HOME": s.p.home], caller: .person, now: { s.now })
                let set = CrewClock.Setting(every: 20, onlyWithWork: false, onDemand: true, dailyRuns: 5, dailyCents: 100)
                let said = desk.answer(CrewAsk(.clock, project: "shop", role: "qa", text: set.text))
                t.expect(said.ok, said.words ?? "")
                let page = desk.answer(CrewAsk(.role, project: "shop", role: "qa")).role
                t.expectEqual(page?.clock?.setting, set)
                t.expect(page?.clock?.next != nil && page?.clock?.quiet == nil && page?.startsBy == nil, "\(String(describing: page?.clock))")
                t.expect(!CrewDesk(paths: s.p, environment: ["HOME": s.p.home], caller: .agent("a run"), now: { s.now })
                    .answer(CrewAsk(.clock, project: "shop", role: "qa", text: CrewClock.Setting(every: 1).text)).ok, "a role gives itself a clock")
                t.expect(CrewAsk(.clock, project: "shop", role: "qa", text: #"{"every":0,"onlyWithWork":false,"onDemand":true}"#).problem != nil)
                t.expectEqual(s.by("qa", ["timer", "--project", "shop", "--role", "qa", "--every", "1"]).code, 2)
                _ = TeamCommand.roles(paths: s.p, project: "shop", word: RoleSwitch.off, by: "person", now: s.now)
                let off = desk.answer(CrewAsk(.role, project: "shop", role: "qa")).role
                t.expect(off?.startsBy != nil && off?.clock?.next == nil && off?.clock?.quiet != nil, "\(String(describing: off?.clock))")
            }
        },
    ])

    static let caps = TestSuite("lampd: a run held by its cap says so", [

        TestCase("G7: a run whose share does not fit in what is left of its cap gets the held card, Raise or Keep it waiting; it stays while it does not fit") { t in
            with(t) { s in
                let work = BudgetWork(project: "shop", role: "qa", account: "default")
                try Store.open(s.p, now: { s.now }).write { tx in
                    try RoleCaps.set("shop", "qa", 1000, by: "person", in: tx)
                    let block = try BudgetBook(tx).admit(work, run: "r-1", budget: 4000)
                    t.expect(block?.incident != nil, "a card: \(String(describing: block))")
                }
                _ = try Store.open(s.p).flush([.registro])
                let card = s.m.registro().all.first { $0.isOpen && $0.item.kind == .onlyYou && $0.item.waiting == .budget }
                t.expect(card?.item.title.hasPrefix("held by its cap") == true, card?.item.title ?? "no card")
                t.expectEqual(card?.item.options.map(\.label).last, "Keep it waiting")
                t.expect(card?.item.options.first?.label.hasPrefix("Raise it to") == true, "\(card?.item.options ?? [])")
                try Store.open(s.p, now: { s.now + 60 }).write { tx in try BudgetBook(tx).evaluate(over: work) }
                _ = try Store.open(s.p).flush([.registro])
                t.expect(s.m.registro()[card?.item.id ?? ""]?.isOpen == true, "it stays while the run does not fit")
                try Store.open(s.p, now: { s.now + 120 }).write { tx in t.expect(try BudgetBook(tx).admit(work, run: "r-2", budget: 4000) != nil, "still refused") }
                _ = try Store.open(s.p).flush([.registro])
                t.expectEqual(s.m.registro().all.filter { $0.isOpen && $0.item.waiting == .budget }.count, 1, "one card, not one a look")
            }
        },
    ])

    static let all = [switchSuite, comments, race, clocks, caps]
}
