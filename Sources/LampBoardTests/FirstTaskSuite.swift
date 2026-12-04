import Foundation
import LampBoardCore
import TestKit

/// What a first task may do before the person's yes (O03–O07, O14, O15).
enum FirstTaskSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
    typealias P = FirstTaskProposal

    static func proposal(_ n: Int = 1, _ kind: P.Kind = .confirmation, plan: String? = nil, at s: Double? = nil, _ decision: P.Decision? = nil, run: String? = "t", governed: Bool = false, options: [P.Option]? = nil, max: Int? = nil) -> P {
        var p = P(n: n, kind: kind, title: "x", text: "x", options: options ?? (kind == .checkbox ? [.init(id: "execute", label: "Do it")] : []), max: max, plan: plan, run: run, by: "shop/ceo", isGoverned: governed, at: at(s ?? Double(n)))
        p.decision = decision
        return p
    }
    static let yes = P.Decision(.accepted, by: .person), no = P.Decision(.rejected, by: .person), checked = P.Decision(.accepted, by: .person, selected: ["execute"])
    static func context(_ proposals: [P], plan: String? = nil, messages: [FirstTaskGate.Message] = [], runs: [String: String] = ["t": "t", "other": "other"]) -> FirstTaskGate.Context {
        FirstTaskGate.Context(task: "t", plan: plan, proposals: proposals, message: { id in messages.first { $0.id == id } }, taskOfRun: { runs[$0] })
    }
    static func allows(_ proposals: [P], plan: String? = nil, messages: [FirstTaskGate.Message] = []) -> Bool { FirstTaskGate.creation(context(proposals, plan: plan, messages: messages)) == nil }
    static func message(_ id: String = "m", task: String = "t", persons: Bool = true, _ text: String = "Yes, create that task.", at s: Double = 5) -> FirstTaskGate.Message { .init(id: id, task: task, isPersons: persons, text: text, at: at(s)) }
    static func said(_ id: String = "m", run: String = "t") -> P.Decision { P.Decision(.accepted, by: .agent(run: run, message: id)) }

    static let suite = TestSuite("First task", [
        TestCase("New project on This Mac: the doors that need a machine's lampd name the machine to pick, one click away") { t in
            // Real use, 4 December 2026: «Talk it through» and «Give it one task» were grey with no word of which machine.
            let hint = FirstTaskPlace.why(machine: "", hosts: ["node"])
            t.expectEqual(hint?.switchTo, "node")
            t.expect(hint?.text.contains("node") == true, hint?.text ?? "")
            t.expectNil(FirstTaskPlace.why(machine: "node", hosts: ["node"]), "on a machine it is open")
            let none = FirstTaskPlace.why(machine: "", hosts: [])
            t.expectNil(none?.switchTo)
            t.expect(none?.text.contains("Other machines") == true, none?.text ?? "")
        },

        TestCase("an interview's stage, from its last facts: one word, never written by anybody") { t in
            let at = Date(timeIntervalSince1970: 1_800_000_000)
            var p = FirstTaskProposal(n: 1, kind: .confirmation, title: "x", text: "y", options: [], max: nil, plan: nil, run: nil, by: "shop/ceo", at: at)
            t.expectEqual(InterviewWire.stage(closed: false, asked: false, answered: false, latest: nil), .open)
            t.expectEqual(InterviewWire.stage(closed: false, asked: true, answered: false, latest: nil), .questions)
            t.expectEqual(InterviewWire.stage(closed: false, asked: true, answered: true, latest: nil), .open)
            t.expectEqual(InterviewWire.stage(closed: true, asked: false, answered: false, latest: nil), .refused)
            t.expectEqual(InterviewWire.stage(closed: false, asked: true, answered: true, latest: p), .proposal)
            p.dismissedAt = at
            t.expectEqual(InterviewWire.stage(closed: false, asked: false, answered: false, latest: p), .aside)
            p.decision = .init(.rejected, by: .person)
            t.expectEqual(InterviewWire.stage(closed: false, asked: false, answered: false, latest: p), .refused)
            p.decision = .init(.accepted, by: .person)
            t.expectEqual(InterviewWire.stage(closed: false, asked: false, answered: false, latest: p), .making)
            t.expectEqual(InterviewWire.stage(closed: true, asked: false, answered: false, latest: p), .made)
            let a = InterviewAction(verb: .choose, task: "t", version: 2, rows: ["r1"])
            t.expectEqual((try? JSONEncoder().encode(a)).flatMap { try? JSONDecoder().decode(InterviewAction.self, from: $0) }, a)
            t.expectEqual(FirstTaskProposal.Option(id: "r", label: "Chief", kind: "role").kind, "role")
            t.expectNil((try? JSONDecoder().decode(FirstTaskProposal.Option.self, from: Data(#"{"id":"r","label":"x"}"#.utf8)))?.kind, "from before, it has none")
        },

        // MARK: server/src/services/onboarding-first-task-assets.test.ts: O03, O14

        // theirs: server/src/services/onboarding-first-task-assets.test.ts › buildOnboardingFirstTaskBrief › invokes the skill with $mode mode without inlining the policy
        // theirs: server/src/__tests__/issue-onboarding-first-task-routes.test.ts › issue create onboarding first-task routes › stores the server-selected skill invocation and ignores the client description
        // theirs: server/src/__tests__/issue-onboarding-first-task-routes.test.ts › issue create onboarding first-task routes › invokes the skill in plan mode when enableFirstTaskPlanProposal is on
        TestCase("first-task-assets :74 and issue-onboarding-first-task-routes :282 :303 the brief names the skill and its mode, and says none of the policy") { t in
            for mode in FirstTaskBrief.Mode.allCases {
                let brief = FirstTaskBrief.text(mode)
                for said in ["Use the `first-task` skill (/first-task)", "Read its SKILL.md", "subsequent wakes of this task", "Single-task proposal mode: `\(mode.rawValue)`."] { t.expect(brief.contains(said), said) }
                for not in ["{{", "Take the path the person picked.", "--kind confirmation", "--kind checkbox"] { t.expect(!brief.contains(not), not) }
            }
        },
        // theirs: server/src/services/onboarding-first-task-assets.test.ts › first-task proposal mode policy › maps both persisted brief modes to their proposal forms
        // theirs: server/src/services/onboarding-first-task-assets.test.ts › first-task proposal mode policy › hands accepted file-producing child work to its own execution before reporting results
        // theirs: server/src/services/onboarding-first-task-assets.test.ts › first-task proposal mode policy › ships native child handoff arguments that let the child run before its waiting parent
        // theirs: server/src/services/onboarding-first-task-assets.test.ts › first-task proposal mode policy › keeps plan-only authorization and document-only child execution distinct from file handoff
        TestCase("first-task-assets :91 :99 :118 :152 the skill: both modes have their form; a child does its own file, has its inputs whole and never waits for its parent; a plan is not its work") { t in
            let skill = FirstTaskSkill.markdown
            for said in ["`confirmation` means one `lampd interview propose --kind confirmation`", "`plan` means save a short plan", "propose it with `--kind checkbox`", "Explicit plan requests take a plan regardless of the single-task proposal mode",
                         "If the accepted child work requires a file deliverable", "self-contained child description", "requested filenames", "child's own execution", "even when the child is assigned to yourself", "Do not create that file from this run",
                         "End the turn so the child can execute", "Do not poll for its result", "verify the saved result", "actual links", "Copy required input payloads verbatim", "encoded bytes, nonces, constraints, and requested filenames",
                         "Do not leave references such as \"provided above\"", "Parent-child linkage is not a dependency", "The child never waits for this task", "For a plan-only request, retain the accepted plan on this task",
                         "Do not start its implementation or propose the team without authorization", "For an accepted single task, complete the work here.", "For document-only child work, you may execute it directly",
                         "save the finished output as a document on the child task", "reuse any task already created for it"] { t.expect(skill.contains(said), said) }
            t.expect(!skill.lowercased().contains("paperclip"), "our words")
            // It is a skill as any other: its header is one, and nothing in it is stopped.
            t.expectEqual(SkillAudit.run(["SKILL.md": Data(skill.utf8)]).findings.filter { $0.severity == .error }, [])
        },

        // MARK: server/src/__tests__/onboarding-first-task-admission.test.ts: O05

        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › rejects native child creation before persisted human proposal acceptance
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › admits persisted human proposal acceptance (checkbox=%s)
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › the shipped native %s recipe requires a human decision before it admits child work
        TestCase("first-task-admission :62 :431 :480 nothing is made before the person's yes, of either form; made after") { t in
            t.expectEqual(FirstTaskGate.creation(context([])), FirstTaskGate.acceptanceRequired)
            t.expect(!allows([proposal()]), "it waits")
            t.expect(allows([proposal(1, .confirmation, yes)]), "accepted")
            t.expect(!allows([proposal(1, .checkbox, plan: "h")], plan: "h"), "it waits")
            t.expect(allows([proposal(1, .checkbox, plan: "h", checked)], plan: "h"), "accepted")
        },
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › admits a persisted conversational acceptance with actual same-task human comment provenance
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › does not treat %s as persisted human proposal acceptance
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › preserves valid %s acceptance across clocks and a changed responding user
        TestCase("first-task-admission :487 :534 a yes in their own words, on this task, after it was asked, read by a run of it; nothing else is one") { t in
            t.expect(allows([proposal(1, .confirmation, said())], messages: [message()]), "their words")
            t.expect(!allows([proposal(1, .confirmation, said())]), "no such message")
            for (why, m) in [("an agent's", message(persons: false)), ("another task's", message(task: "other")), ("from before it was asked", message(at: 0.5)), ("a command", message("m", "/new")), ("a command, spaced", message("m", " /new\n"))] as [(String, FirstTaskGate.Message)] {
                t.expect(!allows([proposal(1, .confirmation, said())], messages: [m]), why)
            }
            t.expect(!allows([proposal(1, .confirmation, said(run: "other"))], messages: [message()]), "read by another task's run")
            t.expect(!allows([proposal(1, .confirmation, yes, run: "other")]), "made by another task's run")
            t.expect(!allows([proposal(1, .confirmation, yes, governed: true)]), "an action of its own kind")
            t.expect(allows([proposal(1, .confirmation, yes, run: nil)]), "made by no run")
            t.expect(allows([proposal(1, .confirmation, said())], messages: [message(at: 1)]), "at that very moment")
        },
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › an explicit Approve/Revise question remains input rather than proposal authority after the human answers
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › keeps a later %s execution proposal behind its human gate
        TestCase("first-task-admission :411 :602 a question answered is no yes; a later proposal waits for its own") { t in
            t.expect(!allows([], messages: [message()]), "an answer alone")
            let first = proposal(1, .checkbox, plan: "h", checked)
            t.expect(allows([first], plan: "h"), "accepted")
            t.expect(!allows([first, proposal(2)], plan: "h"), "a later one waits")
            t.expect(!allows([first, proposal(2, .confirmation, no)], plan: "h"), "a later one was refused")
        },

        // MARK: O06

        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › does not substitute untargeted acceptance for approval of a saved plan
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › does not execute a plan with %s approval
        TestCase("first-task-admission :576 :722 a saved plan needs a yes to its own words, as they are now") { t in
            t.expect(!allows([proposal(1, .confirmation, yes)], plan: "h"), "a yes to something else")
            t.expect(!allows([proposal(1, .checkbox, plan: "old", checked)], plan: "new"), "the words changed")
            t.expect(!allows([proposal(1, .checkbox, plan: "h", checked)]), "the plan is gone")
            t.expect(!allows([proposal(1, .checkbox, plan: "h", .init(.accepted, by: .person, selected: []))], plan: "h"), "nothing was chosen")
        },
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › retains approval of the current plan through a later accepted execution proposal
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › a later accepted proposal cannot replace %s plan approval
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › does not revive an older plan approval after a newer rejected plan proposal
        TestCase("first-task-admission :594 :613 :637 a later yes keeps the plan's; it stands in for none that was not given") { t in
            let later = proposal(9, .confirmation, yes)
            t.expect(allows([proposal(1, .checkbox, plan: "h", checked), later], plan: "h"), "kept")
            for (why, planned, plan) in [("it waits", proposal(1, .checkbox, plan: "h"), "h"), ("refused", proposal(1, .checkbox, plan: "h", no), "h"), ("by an agent alone", proposal(1, .checkbox, plan: "h", said()), "h"),
                                         ("what nobody offered", proposal(1, .checkbox, plan: "h", .init(.accepted, by: .person, selected: ["unapproved"])), "h"), ("revised since", proposal(1, .checkbox, plan: "h", checked), "h2"),
                                         ("another task's", proposal(1, .checkbox, plan: "h", checked, run: "other"), "h")] as [(String, P, String)] {
                t.expect(!allows([planned, later], plan: plan), why)
            }
            t.expect(!allows([proposal(1, .checkbox, plan: "h", checked), proposal(2, .checkbox, plan: "h", no), later], plan: "h"), "an older yes does not come back")
        },
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › decomposes a plan accepted through the onboarding checkbox card
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › includes a checkbox-approved plan in the native task context
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › retains only the selected plan scope after a later execution approval (anchored=%s)
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › does not publish or decompose an invalid checkbox selection $selectedOptionIds
        // theirs: server/src/__tests__/onboarding-approval-history.test.ts › onboarding approval producer/consumer contract › ${kind} plan → hiring → separate execution approval → %s, including later-run context
        TestCase("first-task-admission :652 :667 :675 :702 and onboarding-approval-history :87 what was chosen of the plan is all that is approved, and stays so; a choice of nothing, of something else or twice the same is none") { t in
            let two = [P.Option(id: "discovery", label: "Read-only discovery", detail: "Inspect."), P.Option(id: "implementation", label: "Change the application")]
            let chosen = proposal(1, .checkbox, plan: "h", .init(.accepted, by: .person, selected: ["discovery"]), options: two, max: 2)
            for c in [context([chosen], plan: "h"), context([chosen, proposal(2, .confirmation, yes)], plan: "h")] {
                t.expectEqual(FirstTaskGate.approvedPlan(c)?.plan, "h")
                t.expectEqual(FirstTaskGate.approvedPlan(c)?.options, [two[0]])
            }
            for selected in [[], ["unapproved"], ["discovery", "discovery"], ["discovery", "implementation"]] {
                let c = context([proposal(1, .checkbox, plan: "h", .init(.accepted, by: .person, selected: selected), options: two, max: 1)], plan: "h")
                t.expectNil(FirstTaskGate.approvedPlan(c)?.plan, "\(selected)")
                t.expectNotNil(FirstTaskGate.creation(c), "\(selected)")
            }
            t.expectNil(FirstTaskGate.approvedPlan(context([chosen], plan: "h2"))?.plan)
            // Where the count alone would let them by: nothing, with no least; twice the same, within the most (planted faults survived here).
            var none = P(n: 1, kind: .checkbox, title: "x", text: "x", options: two, min: 0, max: 2, plan: "h", run: "t", by: "shop/ceo", at: t0)
            none.decision = .init(.accepted, by: .person, selected: [])
            t.expectNil(FirstTaskGate.approvedPlan(context([none], plan: "h"))?.plan, "nothing chosen")
            let twice = proposal(1, .checkbox, plan: "h", .init(.accepted, by: .person, selected: ["discovery", "discovery"]), options: two, max: 2)
            t.expectNil(FirstTaskGate.approvedPlan(context([twice], plan: "h"))?.plan, "twice the same")
        },

        // MARK: O07

        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › rejecting the shipped native %s recipe saves an assignee continuation without authorizing child work
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › preserves acceptance of a previously dismissed proposal
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › a newer cross-kind %s proposal supersedes old acceptance
        TestCase("first-task-admission :452 :523 :564 refused it may be closed and nothing made; put away it can still be accepted; only the latest counts, whatever its form") { t in
            for kind in P.Kind.allCases {
                let c = context([proposal(1, kind, plan: kind == .checkbox ? "h" : nil, no)], plan: kind == .checkbox ? "h" : nil)
                t.expectEqual(FirstTaskGate.decision(c), .rejected)
                t.expect(FirstTaskGate.mayClose(c), "it may be closed")
                t.expectNotNil(FirstTaskGate.creation(c))
            }
            var put = proposal()
            put.dismissedAt = at(2)
            t.expect(!allows([put]), "put away")
            t.expect(!FirstTaskGate.mayClose(context([put])), "and not decided")
            put.decision = yes
            t.expect(allows([put]), "accepted after")
            for status in [nil, no] as [P.Decision?] { t.expect(!allows([proposal(1, .confirmation, yes), proposal(2, .checkbox, plan: "h", status)], plan: "h"), "a newer one of the other form") }
            t.expect(allows([proposal(2, .confirmation, yes), proposal(1)]), "the order is of when, not of the list")
        },

        // MARK: O14

        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › rejects a first-task child blocked by its onboarding parent and permits a corrected retry
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › preserves other first-task blockers and ordinary parent-blocked delegation
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › rejects a backwards first-task dependency through generic %s creation
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › keeps blocker edits and clears independent of a newer first-task proposal
        TestCase("first-task-admission :117 :148 :166 :372 a child does not wait for the first task; it waits for the others; taking it out needs no yes") { t in
            let c = context([proposal(1, .confirmation, yes)])
            t.expect(FirstTaskGate.creation(c, waitsFor: ["a", "t"])?.contains("cannot be blocked by their onboarding task") == true, "backwards")
            t.expectNil(FirstTaskGate.creation(c, waitsFor: ["a", "b"]))
            t.expectEqual(FirstTaskGate.creation(context([proposal()]), waitsFor: ["t"]), FirstTaskGate.acceptanceRequired, "the yes first")
            t.expectNil(FirstTaskGate.dependency(of: "t", waitsFor: []))
            t.expectNotNil(FirstTaskGate.dependency(of: "t", waitsFor: ["t"]))
        },

        // MARK: ui/src/lib/onboarding-agent-role.test.ts: O15

        // theirs: ui/src/lib/onboarding-agent-role.test.ts › nextAgentNameForRole › fills the name from the role when the field is empty
        // theirs: ui/src/lib/onboarding-agent-role.test.ts › nextAgentNameForRole › replaces the default name the wizard supplied
        // theirs: ui/src/lib/onboarding-agent-role.test.ts › nextAgentNameForRole › replaces a label left by a previous role
        // theirs: ui/src/lib/onboarding-agent-role.test.ts › nextAgentNameForRole › keeps a name the customer typed
        // theirs: ui/src/lib/onboarding-agent-role.test.ts › nextAgentNameForRole › keeps a typed name that only differs by surrounding space
        // theirs: ui/src/lib/onboarding-agent-role.test.ts › nextAgentNameForRole › treats a whitespace-only field as empty
        TestCase("onboarding-agent-role :6 :12 :18 :25 :31 :35 a name of the role's, unless the person wrote one") { t in
            t.expectEqual(FirstTaskBrief.name("", role: "cto"), "CTO")
            t.expectEqual(FirstTaskBrief.name("Chief of staff", role: "designer"), "Designer")
            t.expectEqual(FirstTaskBrief.name("CTO", role: "cmo"), "CMO")
            t.expectEqual(FirstTaskBrief.name("Ada", role: "engineer"), "Ada")
            t.expectEqual(FirstTaskBrief.name("  Ada  ", role: "engineer"), "  Ada  ")
            t.expectEqual(FirstTaskBrief.name("   ", role: "qa"), "QA")
            t.expectEqual(FirstTaskBrief.name("", role: "nobody knows"), "")
        },
        // J7 (the owner's run of 3 December): the chat said «chief is reading» while lampd held the task on a spent week.
        TestCase("J7: what holds a first task's run is said in place of «reading»: why, when it goes on, and what to do") { t in
            let utc = TimeZone(identifier: "UTC")!, now = Date(timeIntervalSince1970: 1_796_256_000)  // a Thursday, 00:00 UTC
            let back = now.addingTimeInterval(3 * 3600)
            let quota = InterviewHold.of(status: "suspended", reason: "the account's week is at 100%", stopped: false, paused: false, account: "default", resumesAt: back)
            t.expectEqual(quota?.kind, .quota)
            let said = quota?.words(role: "chief", now: now, zone: utc)
            t.expectEqual(said?.text, "Its account's week is used up. It resumes at 03:00, or pick another account.")
            t.expectEqual(said?.step, .pickAccount, "the account picker one click away")
            t.expectEqual(InterviewHold.of(status: "suspended", reason: "the account's five-hour window is at 100%", stopped: false, paused: false, account: "work", resumesAt: nil)?
                .words(role: "chief", now: now, zone: utc).text, "Its account work's five-hour window is used up. Pick another account, and it goes on now.")
            t.expect(quota?.words(role: "chief", now: now.addingTimeInterval(-86_400 * 2), zone: utc).text.contains("on Thursday at 03:00") == true, "a day away says its day")
            t.expectEqual(InterviewHold.of(status: "suspended", reason: "stopped at its cap: 300,000 tokens a week", stopped: false, paused: false, account: nil, resumesAt: nil)?.kind, .budget)
            t.expectEqual(InterviewHold.of(status: "ready", reason: nil, stopped: false, paused: true, account: nil, resumesAt: nil)?.words(role: "chief", now: now).step, .resume)
            t.expectEqual(InterviewHold.of(status: "ready", reason: nil, stopped: true, paused: true, account: nil, resumesAt: nil)?.kind, .stopped, "STOP first")
            t.expectNil(InterviewHold.of(status: "ready", reason: nil, stopped: false, paused: false, account: nil, resumesAt: nil), "reading: nothing holds it")
            t.expectNil(InterviewHold.of(status: "done", reason: "x", stopped: false, paused: false, account: nil, resumesAt: nil))
            t.expectEqual(InterviewHold.of(status: "suspended", reason: "something new", stopped: false, paused: false, account: nil, resumesAt: nil)?.kind, .other, "never silent")
            // On the wire, and absent on an older node's.
            var wire = InterviewWire(task: "first-x", project: "x", role: "chief", way: .ask, words: nil, stage: .open, questions: [], answers: [:], skipped: false,
                                     version: nil, title: nil, text: nil, rows: [], chosen: [], hold: quota)
            let back2 = (try? JSONEncoder().encode(wire)).flatMap { try? JSONDecoder().decode(InterviewWire.self, from: $0) }
            t.expectEqual(back2?.hold, quota)
            wire.hold = nil
            t.expectNil(InterviewAsk(ask: "a", action: InterviewAction(verb: .account, task: "first-x", words: "work")).problem)
            t.expectNotNil(InterviewAsk(ask: "a", action: InterviewAction(verb: .account, task: "first-x", words: "../x")).problem)
        },
        TestCase("J7: New project starts on an account that has credit, and says which is full") { t in
            let utc = TimeZone(identifier: "UTC")!
            let read = TeamAccounts(accounts: [.init(name: "default", week: .init(percent: 100, resetsAt: Date(timeIntervalSince1970: 1_796_634_000))),
                                               .init(name: "work", folder: "/srv/acct/.claude-work", week: .init(percent: 40))])
            t.expectEqual(read.preferred(over: "default"), "work")
            t.expectNil(read.preferred(over: "work"), "one with credit is kept")
            t.expectEqual(read.full(zone: utc), "Week used up: default (until Monday 09:00).")
            t.expectNil(TeamAccounts(accounts: [.init(name: "default", week: .init(percent: 100))]).preferred(over: "default"), "no other with credit: kept, and said")
            // An existing project's page lists each with its week, and puts the project on one through lampd.
            t.expectEqual(read.label("default", zone: utc), "default · full until Monday 09:00")
            t.expectEqual(read.label("work", zone: utc), "work · 40% of its week used")
            t.expectEqual(read.label("studio", zone: utc), "studio · not registered")
            let use = TeamAccounts.use(project: "shop", account: "work") ?? ""
            t.expect(use.contains("team account --project") && use.contains("shop") && use.contains("--use") && use.contains("work"), use)
            t.expectNil(TeamAccounts.use(project: "../x", account: "work"), "a name that is a path is no project")
            t.expectNil(TeamAccounts.use(project: "shop", account: "a b"))
        },
        TestCase("J7: a second try never nests the project in a folder of its own name") { t in
            let first = NewProject(name: "Shop", parent: "/srv/work", purpose: "a", origin: "b", audience: "c")
            t.expectEqual(first.folder, "/srv/work/shop")
            let again = NewProject(name: "Shop", parent: "/srv/work/shop/", purpose: "a", origin: "b", audience: "c")
            t.expectEqual(again.folder, "/srv/work/shop")
        },
    ])
}
