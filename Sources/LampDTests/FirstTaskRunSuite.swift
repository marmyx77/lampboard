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

    static let suite = TestSuite("lampd: a first task's run", [
        TestCase("T-O04: the run of a first task is given the first-task skill its brief names, as a skill of its bundle; another task's run is not") { t in
            let p = Talk.home()
            guard let (_, task, spec) = Talk.started(t, p), let spec else { return }
            t.expect(spec.instructions.contains("Use the `first-task` skill (/first-task)"), "the brief names it")
            var live = RunHealSuite.executor(p)
            live.circuit()
            let record = TaskRecord(id: task, spec: spec, origin: .person, team: .init(project: "shop", role: "ceo"), status: .ready, at: I.t0)
            let given = live.skills(record)
            t.expectEqual(given.map(\.name), [FirstTaskSkill.name], "wired through the executor's circuit")
            t.expectEqual(given.first.flatMap { FileManager.default.contents(atPath: $0.folder + "/SKILL.md") }, Data(FirstTaskSkill.markdown.utf8))
            let bundle = RunBundle.prepare(instructions: spec.instructions, skills: given, in: p.stateDirectory + "/run-bundles")
            t.expectEqual(bundle.skills, [FirstTaskSkill.name])
            t.expect(FileManager.default.fileExists(atPath: (bundle.folder ?? "") + "/.claude/skills/first-task/SKILL.md"), "where Claude Code finds a skill under --add-dir")
            let other = TaskRecord(id: "ordinary", spec: TaskSpec(id: "ordinary", adapter: .claude, folder: spec.folder, instructions: "x"), origin: .person,
                                   team: .init(project: "shop", role: "ceo"), status: .ready, at: I.t0)
            t.expectEqual(live.skills(other).map(\.name), [], "an ordinary task of the same role")
            // The skill's commands are lampd's own: what it tells the chief to type exists.
            for verb in ["lampd interview ask --task", "lampd interview plan --task", "lampd interview propose", "lampd interview resolve", "lampd work depends --item <task> --on <child>"] {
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
