import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// A first task's run as lampd holds it (T-O04, T-O05, T-O14): it is given the skill its
/// brief names; it makes nothing, by any verb, before the person's yes; and a child it
/// makes never waits for it, before or after.
enum FirstTaskRunSuite {

    typealias I = InterviewVerbSuite
    typealias Talk = InterviewTalkSuite

    /// Every verb that makes work, a hire, a deliverable, recurring work or a skill.
    static let making: [[String]] = [
        ["task", "run"], ["task", "start"], ["team", "wake"], ["team", "apply"], ["team", "install"], ["routine", "new"], ["routine", "offer"],
        ["routine", "duplicate"], ["skill", "add"], ["skill", "new"], ["skill", "fork"], ["item", "new", "--kind", "delivered"], ["item", "new", "--project", "shop"],
        ["item", "give"], ["item", "split"], ["item", "run"], ["item", "deliver"], ["item", "product", "add"], ["item", "require"], ["work", "assign"],
        ["work", "part"], ["work", "depends", "--item", "c1", "--on", "x"], ["work", "take"], ["role", "draft", "new"], ["role", "duplicate"], ["role", "write"], ["role", "approve"],
    ]

    static func accepted(_ t: Assertions, _ d: InterviewDesk, _ task: String) {
        guard let p = Talk.propose(d, task, key: "k") else { return t.fail("not proposed") }
        do { _ = try d.choose(task, version: p.n, rows: ["t1"], asker: .person) } catch { t.fail("not chosen: \(error)") }
    }

    /// The real binary, and the run of a first task it can prove: the run's own process is this one.
    static func asRun(_ p: LampDPaths, _ task: String, role: String = "ceo", own: Bool) {
        if own {
            let ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
            if ex.ledger.snapshot().lastRun(task) == nil {
                _ = ex.start(ExecutorSuite.spec(p, id: task), origin: .person, team: .init(project: "shop", role: role), now: Date())
            }
            if var run = ex.ledger.snapshot().lastRun(task) { run.phase = .started; try? ex.ledger.write(runs: [run]) }
            // Going on, whatever this check's executor made of its start: its process is what proves it.
            _ = try? Store.open(p).write { try $0.query("UPDATE runs SET state = 'running' WHERE execution = ?", [.text(task)]) }
        }
        let me = RunIdentity.of(ProcessInfo.processInfo.processIdentifier)
        RunTokenCircuitSuite.identify(p, RunName(execution: task, n: 1), own ? me : RunIdentity(pid: 4_000_002, start: "1", space: me.space))
    }

    static func wakes(_ p: LampDPaths, _ task: String) -> [Engine.Wake] {
        (try? Store.open(p).read { try $0.all(Engine.Wake.self, where: "item = ?", [.text(task)], order: "requestedAt, rowid") }) ?? []
    }

    static let suite = TestSuite("lampd: a first task's run", [
        // theirs (adapted): tests/runner-e2e/product-journeys/onboarding-first-task.test.ts › Cloud canonical onboarding first task › answers the opening and approves one child, including plan mode %s
        TestCase("T-O14 the person's yes wakes the role whose first task it is, with the decision; a no too; their word on it wakes it as a comment; nothing of an agent's does") { t in
            let p = Talk.home()
            guard let (d, task, _) = Talk.started(t, p) else { return }
            t.expectEqual(wakes(p, task).count, 0, "nothing before anything is said")
            do { try d.say(task, "Smaller, please: one page.", asker: .person) } catch { return t.fail("not said: \(error)") }
            let comment = wakes(p, task)
            t.expectEqual(comment.map { "\($0.role) \($0.reason)" }, ["ceo issue_commented"], "their word on the first task wakes its role")
            guard let p1 = Talk.propose(d, task, key: "k") else { return t.fail("not proposed") }
            t.expectEqual(wakes(p, task).count, 1, "a proposal of the role's wakes nobody")
            do { _ = try d.choose(task, version: p1.n, rows: ["t1"], asker: .person) } catch { return t.fail("not chosen: \(error)") }
            let after = wakes(p, task)
            t.expectEqual(after.count, 2)
            let yes = after.last
            t.expectEqual(yes.map { "\($0.role) \($0.reason) \($0.source.rawValue)" }, "ceo interaction_resolved on_demand")
            guard case .object(let fields)? = yes?.payload, case .string(let text)? = fields["text"] else { return t.fail("no payload") }
            t.expect(text.contains("accepted proposal 1") && text.contains("Order page") && text.contains("lampd work assign"), text)
            t.expectEqual(fields["decision"], .string("accepted"))
            // The same yes again wakes nobody twice.
            _ = try? d.choose(task, version: p1.n, rows: ["t1"], asker: .person)
            t.expectEqual(wakes(p, task).count, 2, "once")
        },
        TestCase("the first task's run is its role's own agent: a role run by a command starts as one, never as claude") { t in
            let p = TeamSuite.home()
            TeamSuite.teams(p, #"{"shop": {"mode": "org", "folder": "\#(p.home)/shop", "director": "ceo", "roles": ["ceo"], "adapter": "command", "command": "/bin/true"}}"#)
            var spec: TaskSpec?
            do { _ = try InterviewDesk(paths: p, now: { I.t0 }).start(project: "shop", role: nil, way: .ask, words: nil, asker: .person, launch: { s, _ in spec = s; return "" }) } catch { return t.fail("not started: \(error)") }
            t.expectEqual(spec?.adapter, .command)
            t.expectEqual(spec?.command, "/bin/true")
        },
        TestCase("T-O04 T-O14 the real binary: the first task's own run proposes, the person says yes, the run makes its work, and its child never waits for it; another run, and the person, propose nothing") { t in
            guard let lampd = RealLampD(t) else { return }
            let p = LampDPaths.current(environment: ["LAMPBOARD_HOME": lampd.home, "HOME": lampd.home])
            try? FileManager.default.createDirectory(atPath: p.configDirectory, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(atPath: lampd.home + "/shop", withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: p.teamsFile, contents: Data(#"{"shop": {"mode": "org", "folder": "\#(lampd.home)/shop", "director": "ceo", "roles": ["ceo", "coder"]}}"#.utf8))
            // The person's steps by the desk: a check's process has no person's door (the box shows the binary's).
            let started = InterviewCommand.run(["interview", "start", "--project", "shop", "--way", "task", "--words", "-"], paths: p, input: { Data("An order page for three bakeries.".utf8) }, asker: .person)
            t.expectEqual(started.code, 0, started.text)
            guard let task = started.text.split(separator: ":").first.map(String.init), task.hasPrefix("first-shop-") else { return t.fail("no first task: \(started.text)") }
            // Nobody but the role proposes: not the person, not a process that is no run.
            asRun(p, task, own: false)
            t.expectEqual(lampd.run(["interview", "propose", "--task", task, "--kind", "confirmation", "--title", "Build it", "--text", "One order page."]).code, 1)
            t.expectEqual(InterviewCommand.run(["interview", "propose", "--task", task, "--kind", "confirmation", "--title", "Build it", "--text", "One order page."], paths: p, input: { Data() }, asker: .person).code, 1)
            // Another task's run of the same role proposes nothing on it.
            asRun(p, "ordinary-1", own: true)
            let other = lampd.run(["interview", "propose", "--task", task, "--kind", "confirmation", "--title", "Build it", "--text", "One order page."])
            t.expect(other.code != 0 && (other.out + other.err).contains("only the run of \(task) does this"), other.out + other.err)
            asRun(p, "ordinary-1", own: false)
            // Its own run: proposes; before the yes it makes nothing.
            asRun(p, task, own: true)
            let proposed = lampd.run(["interview", "propose", "--task", task, "--kind", "confirmation", "--title", "Build it", "--text", "One order page."])
            t.expectEqual(proposed.code, 0, proposed.err)
            t.expectEqual(proposed.out.trimmingCharacters(in: .whitespacesAndNewlines), "proposal 1, waiting for the person")
            // The person's yes is never the run's, not even by a message of theirs it brings; nor may it close before their word.
            let selfYes = lampd.run(["interview", "resolve", "--task", task, "--proposal", "1", "--accept", "--message", "m-1"])
            t.expect(selfYes.code != 0 && (selfYes.out + selfYes.err).contains("interview resolve is not a run's"), selfYes.out + selfYes.err)
            let early_close = lampd.run(["interview", "close", "--task", task])
            t.expect(early_close.code != 0 && (early_close.out + early_close.err).contains("it closes when the person said yes, or no"), early_close.out + early_close.err)
            let early = lampd.run(["item", "new", "--kind", "delivered", "--project", "shop", "--title", "Order page", "--id", "child-1"])
            t.expect(early.code != 0 && (early.out + early.err).contains(FirstTaskGate.acceptanceRequired), early.out + early.err)
            // The person says yes.
            asRun(p, task, own: false)
            let yes = InterviewCommand.run(["interview", "choose", "--task", task, "--version", "1"], paths: p, input: { Data() }, asker: .person)
            t.expectEqual(yes.code, 0, yes.text)
            // Its run makes the work, and the child never waits for the first task.
            asRun(p, task, own: true)
            let made = lampd.run(["item", "new", "--kind", "question", "--project", "shop", "--title", "Order page", "--id", "child-1"])
            t.expectEqual(made.code, 0, made.err)
            t.expectNotNil(RegistroStore(paths: p).state()["child-1"], "work was made")
            let backwards = lampd.run(["work", "depends", "--item", "child-1", "--on", task])
            t.expect(backwards.code != 0 && (backwards.out + backwards.err).contains("cannot be blocked by their onboarding task"), backwards.out + backwards.err)
            let forward = lampd.run(["work", "depends", "--item", task, "--on", "child-1"])
            t.expect(!(forward.out + forward.err).contains("onboarding task") && !(forward.out + forward.err).contains(FirstTaskGate.acceptanceRequired), "the first task waiting for its child is no first-task refusal: \(forward.out + forward.err)")
        },
        TestCase("T-O04: the run of a first task is given the first-task skill its brief names, as a skill of its bundle; another task's run is not") { t in
            let p = Talk.home()
            guard let (_, task, spec) = Talk.started(t, p), let spec else { return }
            t.expect(spec.instructions.contains("Use the `first-task` skill (/first-task)"), "the brief names it")
            var live = RunHealSuite.executor(p)
            live.circuit()
            let record = TaskRecord(id: task, spec: spec, origin: .person, team: .init(project: "shop", role: "ceo"), status: .ready, at: I.t0)
            let given = live.skills(record)
            t.expect(given.map(\.name).contains(FirstTaskSkill.name), "wired through the executor's circuit: \(given.map(\.name))")
            t.expectEqual(given.first { $0.name == FirstTaskSkill.name }.flatMap { FileManager.default.contents(atPath: $0.folder + "/SKILL.md") }, Data(FirstTaskSkill.markdown.utf8))
            let bundle = RunBundle.prepare(instructions: spec.instructions, skills: given, in: p.stateDirectory + "/run-bundles")
            t.expect(bundle.skills.contains(FirstTaskSkill.name), "\(bundle.skills)")
            t.expect(FileManager.default.fileExists(atPath: (bundle.folder ?? "") + "/.claude/skills/first-task/SKILL.md"), "where Claude Code finds a skill under --add-dir")
            let other = TaskRecord(id: "ordinary", spec: TaskSpec(id: "ordinary", adapter: .claude, folder: spec.folder, instructions: "x"), origin: .person,
                                   team: .init(project: "shop", role: "ceo"), status: .ready, at: I.t0)
            t.expect(!live.skills(other).map(\.name).contains(FirstTaskSkill.name), "an ordinary task of the same role")
            // The skill's commands are lampd's own: what it tells the chief to type exists.
            for verb in ["lampd interview ask --task", "lampd interview plan --task", "lampd interview propose", "lampd interview state --task", "lampd work depends --item <task> --on <child>"] {
                t.expect(FirstTaskSkill.markdown.contains(verb), verb)
            }
            t.expect(!FirstTaskSkill.markdown.contains("item new --kind question"), "the questions go in one card of the interview")
        },
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › rejects generic root creation including explicit standalone parent before acceptance
        // theirs: server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › rejects generic child creation including explicit standalone parent before acceptance
        // theirs (adapted): server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › keeps ordinary delegation available even when its description invokes the skill
        TestCase("T-O05 first-task-admission: every verb that makes work, a hire or a deliverable is refused to the run before the yes, and goes after it; asking the person is not making; another task is not held") { t in
            let p = Talk.home()
            guard let (d, task, _) = Talk.started(t, p) else { return }
            for words in making { t.expectEqual(InterviewDesk.refusal(words, task: task, paths: p), FirstTaskGate.acceptanceRequired, "\(words)") }
            t.expectNil(InterviewDesk.refusal(["item", "new", "--kind", "question", "--project", "shop"], task: task, paths: p), "a question to the person")
            for reading in [["item", "list"], ["item", "say"], ["work", "show"], ["interview", "plan"], ["role", "show"]] {
                t.expectNil(InterviewDesk.refusal(reading, task: task, paths: p), "\(reading)")
            }
            for words in making { t.expectNil(InterviewDesk.refusal(words, task: "ordinary", paths: p), "another task: \(words)") }
            accepted(t, d, task)
            for words in making where words.prefix(2) != ["work", "depends"] { t.expectNil(InterviewDesk.refusal(words, task: task, paths: p), "after the yes: \(words)") }
        },
        // theirs (adapted): server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › rejects adding the onboarding source blocker through a child PATCH
        // theirs (adapted): server/src/__tests__/onboarding-first-task-admission.test.ts › onboarding first-task execution admission › preserves ordinary parent blockers and explicit board edits (native)
        TestCase("T-O14 first-task-admission: after the yes, a child made to wait for its first task is refused, with the way round said; the first task waiting for the child goes; so after it is closed") { t in
            let p = Talk.home()
            guard let (d, task, _) = Talk.started(t, p) else { return }
            accepted(t, d, task)
            let backwards = InterviewDesk.refusal(["work", "depends", "--item", "child-1", "--on", "other, \(task)"], task: task, paths: p)
            t.expect(backwards?.contains("cannot be blocked by their onboarding task") == true, backwards ?? "nil")
            t.expectNil(InterviewDesk.refusal(["work", "depends", "--item", task, "--on", "child-1"], task: task, paths: p), "the parent waits for the child")
            t.expectNil(InterviewDesk.refusal(["work", "depends", "--item", "child-1", "--on", "other"], task: task, paths: p), "other blockers stay")
            t.expectNil(InterviewDesk.refusal(["work", "depends", "--item", "child-1", "--on", task], task: "ordinary", paths: p), "an ordinary run's parent-blocked child")
            do { try d.close(task, asker: .person) } catch { t.fail("not closed: \(error)") }
            t.expect(InterviewDesk.refusal(["work", "depends", "--item", "child-1", "--on", task], task: task, paths: p) != nil, "closed, it still never waits for it")
            t.expectNil(InterviewDesk.refusal(["task", "run"], task: task, paths: p), "closed: making is the role's again")
        },
    ])
}
