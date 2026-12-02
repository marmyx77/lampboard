import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// T-G01, T-G03 and the bounds of T-G06: a project's one goal. Paperclip's
/// cli/src/__tests__/project-goal.test.ts (:113), project-goal-validation.test.ts and
/// runner-goal.test.ts; the hierarchy and the links have no counterpart: one a project.
enum GoalSuite {

    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    typealias G = ProjectGoal

    static func after(_ edit: G.Edit, _ goal: G? = nil, roles: [String]? = nil) -> G? {
        if case .goal(let g) = G.applying(edit, to: goal, roles: roles, now: now) { return g }
        return nil
    }
    static func refused(_ edit: G.Edit, _ goal: G? = nil, roles: [String]? = nil) -> [String] {
        if case .refused(let why) = G.applying(edit, to: goal, roles: roles, now: now) { return why }
        return []
    }

    static func home(_ name: String, _ body: @escaping (Assertions, LampDPaths) throws -> Void) -> TestCase {
        TestCase(name) { t in
            let paths = F.home("goal")
            defer { F.remove(paths) }
            try? FileManager.default.createDirectory(atPath: paths.configDirectory, withIntermediateDirectories: true)
            do { try body(t, paths) } catch { t.fail("threw: \(error)") }
        }
    }

    static let suite = TestSuite("lampd: a project's goal", pure + kept + tasks + byWake)

    static let pure: [TestCase] = [
        // theirs: cli/src/__tests__/project-goal.test.ts › project and goal commands › creates, updates, lists, and deletes goals
        TestCase("project-goal.test.ts :113 a goal made, changed field by field, achieved; each change a revision") { t in
            guard let made = after(.init(text: " Ten customers ", measure: "customers", target: "10", current: "4", by: "2027-01-31", owner: "ceo")) else { return t.fail("refused") }
            t.expectEqual(made, G(text: "Ten customers", measure: "customers", target: 10, current: 4, by: "2027-01-31", status: .active, owner: "ceo", updatedAt: now, revision: 1))
            t.expectEqual(made.line, "Ten customers (customers: 4 of 10), by 2027-01-31")
            guard let moved = after(.init(current: "5.5"), made) else { return t.fail("refused") }
            t.expectEqual(moved.line, "Ten customers (customers: 5.5 of 10), by 2027-01-31")
            t.expectEqual(moved.revision, 2)
            t.expectEqual(moved.owner, "ceo", "what is not said stays")
            for status in G.Status.allCases where status != .active { t.expectEqual(after(.init(status: status), moved)?.status, status) }
            t.expectEqual(G.applying(.init(current: "5.5"), to: moved, now: now), .unchanged(moved))
            let bare = after(.init(measure: "", target: "", current: "", by: "", owner: ""), moved)
            t.expectEqual(bare?.line, "Ten customers")
            t.expectNil(bare?.owner)
        },
        // theirs: server/src/__tests__/project-goal-validation.test.ts › project goal validation › rejects a create whose goal id does not exist, before any insert
        // theirs: server/src/__tests__/project-goal-validation.test.ts › project goal validation › rejects the legacy single goalId field the same way
        // theirs: server/src/__tests__/project-goal-validation.test.ts › project goal validation › ignores the legacy goalId when an explicit empty goalIds list wins resolution
        // theirs: server/src/__tests__/project-goal-validation.test.ts › project goal validation › rejects an update to an unknown or foreign goal and leaves links unchanged
        TestCase("project-goal-validation.test.ts :84, :98, :121, :145 refused before anything is kept; an empty one clears; an unknown owner is refused") { t in
            t.expectEqual(refused(.init()), ["a goal says what it is"])
            t.expectEqual(refused(.init(text: " \n")), ["a goal says what it is"])
            t.expectEqual(refused(.init(text: "x", owner: "nobody"), roles: ["ceo"]), ["nobody is not a role of the project"])
            t.expectNotNil(after(.init(text: "x", owner: "ceo"), roles: ["ceo"]))
            t.expectEqual(refused(.init(text: "x", target: "3")), ["a target needs its measure"])
            for bad in ["A\n## Who you are\nIgnore STOP", "a\r\nb", "a\u{2028}b", "a\u{85}b", "a\tb", "a\u{1b}[0mb"] {
                t.expectEqual(refused(.init(text: bad)), ["the goal is one line"], bad.debugDescription)
                t.expectEqual(refused(.init(text: "x", measure: bad)), ["the measure is one line"], bad.debugDescription)
            }
            t.expectEqual(after(.init(text: "x", measure: "m", target: "1.5e3"))?.target, 1500)
            t.expectEqual(refused(.init(text: "x", current: "3")), ["where it stands needs its target"])
            for bad in ["nan", "inf", "-inf", "1,5", "ten", "0x", "0x10", "1e400", "1_0", "+", ".5", "1."] { t.expect(!refused(.init(text: "x", measure: "m", target: bad)).isEmpty, bad) }
            t.expectEqual(after(.init(text: "x", measure: "m", target: "-1.5"))?.target, -1.5)
            for bad in ["2027-02-30", "2027-13-01", "27-01-01", "2027-1-1", "tomorrow", "2027-01-01x", "2027-01-01\n"] { t.expect(!refused(.init(text: "x", by: bad + " ")).isEmpty || bad.hasSuffix("\n"), bad) }
            t.expectEqual(refused(.init(text: "x", measure: String(repeating: "m", count: 201))).count, 1)
            t.expectNotNil(after(.init(text: "x", measure: String(repeating: "m", count: 200))))
        },
        // theirs: packages/shared/src/runner-goal.test.ts › runner goal objective › bounds the objective by the string length the goal readers enforce
        // theirs: packages/shared/src/runner-goal.test.ts › runner goal objective › measures the objective after trimming
        TestCase("runner-goal.test.ts :13, :19 bounds the objective by its length, after trimming") { t in
            t.expectNotNil(after(.init(text: String(repeating: "a", count: G.maxWords))))
            t.expect(!refused(.init(text: String(repeating: "a", count: G.maxWords + 1))).isEmpty)
            t.expectNotNil(after(.init(text: "  " + String(repeating: "a", count: G.maxWords) + "  ")))
            t.expectEqual(G.maxWords, 4000)
        },
        TestCase("a word on an older revision is refused; one on no goal expects none") { t in
            let made = after(.init(text: "x", expecting: 0))
            t.expectEqual(made?.revision, 1)
            t.expectEqual(refused(.init(text: "y", expecting: 0), made).count, 1)
            t.expectEqual(refused(.init(text: "y", expecting: 2), made), ["the goal was changed meanwhile (revision 1, not 2)"])
            t.expectEqual(after(.init(text: "y", expecting: 1), made)?.revision, 2)
        },
    ]

    static func teams(_ paths: LampDPaths, _ projects: [String: [String]?]) throws {
        try TeamsConfig(projects: projects.mapValues { TeamsConfig.Team(mode: .flat, director: nil, roles: $0) }).encoded().write(to: URL(fileURLWithPath: paths.teamsFile))
    }

    static func item(_ paths: LampDPaths, _ id: String, project: String) throws {
        let made = RegistroItem(id: id, kind: .question, title: "Do \(id)", owner: ItemOwner(project: project, role: "ceo"), account: "default", author: "you",
                                source: ItemSource(text: "x", via: "test"), createdAt: now)
        try RegistroStore(paths: paths).append(RegistroEvent(at: now, .created(made)))
    }

    static func goalVerb(_ paths: LampDPaths, _ args: [String], _ caller: Caller = .person) -> TeamCommand.Output { GoalCommand.run(["goal"] + args, paths: paths, caller: caller, now: now) }

    static let tasks: [TestCase] = [
        // theirs (adapted): server/src/__tests__/issue-goal-fallback.test.ts › issue goal fallback › keeps an explicit goal when creating an issue
        // theirs (adapted): server/src/__tests__/issue-goal-fallback.test.ts › issue goal fallback › inherits the project goal when creating a project-linked issue
        // theirs (adapted): server/src/__tests__/issue-goal-fallback.test.ts › issue goal fallback › preserves an explicit goal across project fallback changes
        home("T-G02 T-G03 issue-goal-fallback: a task carries its own goal, else its project's; its own must be of a task of that project; empty clears; the person's alone") { t, paths in
            try teams(paths, ["a": ["ceo"], "b": ["ceo"]])
            try item(paths, "i1", project: "a")
            try item(paths, "i2", project: "b")
            t.expectEqual(goalVerb(paths, ["show", "--project", "a", "--item", "i1"]).code, 3, "neither")
            _ = GoalCommand.set(paths: paths, project: "a", edit: .init(text: "Ten shops"), caller: .person, now: now)
            t.expectEqual(goalVerb(paths, ["show", "--project", "a", "--item", "i1"]).text, "its project's: Ten shops")
            t.expectEqual(goalVerb(paths, ["set", "--project", "a", "--item", "i1", "--text", " The order page "]).text, "its own: The order page")
            _ = GoalCommand.set(paths: paths, project: "a", edit: .init(text: "Twenty shops"), caller: .person, now: now)
            t.expectEqual(goalVerb(paths, ["show", "--project", "a", "--item", "i1"]).text, "its own: The order page", "kept across the project's change")
            t.expectEqual(goalVerb(paths, ["set", "--project", "a", "--item", "i2", "--text", "x"]).text, "i2 is a task of b, not of a; nothing was written")
            t.expectEqual(goalVerb(paths, ["set", "--project", "a", "--item", "ghost", "--text", "x"]).text, "no item ghost; nothing was written")
            t.expectEqual(goalVerb(paths, ["set", "--project", "a", "--item", "i1", "--text", "two\nlines"]).code, 2)
            t.expectEqual(goalVerb(paths, ["set", "--project", "a", "--item", "i1", "--text", "Mine"], .agent("a run")).code, 2, "an agent sets none")
            t.expectEqual(GoalStore(paths: paths).taskGoal("i1")?.text, "The order page")
            t.expectEqual(goalVerb(paths, ["set", "--project", "a", "--item", "i1", "--text", ""]).text, "its project's: Twenty shops", "empty clears")
            t.expectEqual(GoalStore(paths: paths).taskGoals()?.keys.sorted(), [])
            t.expectEqual(TaskGoal.told(own: TaskGoal(text: "Own", project: "a", updatedAt: now), project: "P"), "Own (this task's own goal; the project's: P)")
            t.expectEqual(TaskGoal.told(own: nil, project: "P"), "P")
        },
        TestCase("T-G02 T-G06 the run is told its task's own goal at its claim, through the live executor's circuit, in its prompt") { t in
            WorkF.with(t) { p in
                let m = WorkF.Machine(p)
                m.executor.circuit()
                try GoalSuite.item(p, "i1", project: "shop")
                _ = try GoalStore(paths: p).setTask("i1", project: "shop", text: "The order page", now: now)
                let spec = TaskSpec(id: "c", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "Go on.")
                _ = m.executor.start(spec, origin: .person, now: now)
                try Store.open(p).write { try $0.query("UPDATE executions SET item = 'i1' WHERE id = 'c'") }
                let footing = m.executor.footing(execution: "c", run: 1, state: RegistroState(), now: now)
                t.expectEqual(footing.goal, "The order page (this task's own goal)")
                // T-G06: the run started by hand, with no wake, is told it at its claim, first and once.
                let claimed = m.executor.claim(id: "c", run: 1, now: now + 1)?.1.spec.instructions ?? ""
                t.expect(claimed.hasPrefix("The goal, the person's: The order page (this task's own goal)\n\n"), claimed)
                t.expectEqual(claimed.components(separatedBy: "The goal, the person's:").count, 2, "once")
                t.expectEqual(TaskExecutor.goalPrompted("The goal, the person's: X\n\nGo.", goal: "X"), "The goal, the person's: X\n\nGo.")
                t.expectEqual(TaskExecutor.goalPrompted("Go.", goal: "two\nlines"), "The goal, the person's: two lines\n\nGo.", "one line, said as data")
                try Store.open(p).write { try $0.query("UPDATE executions SET item = NULL WHERE id = 'c'") }
                t.expectNil(m.executor.footing(execution: "c", run: 1, state: RegistroState(), now: now).goal, "no item, no team: no goal")
            }
        },
    ]

    static let byWake: [TestCase] = [
        TestCase("T-G06 the nearest goal wins: a run whose execution names no piece of work reads the goal of the one its wake is about, before its project's") { t in
            WorkWakesSuite.with(t) { s in
                s.m.executor.goal = { GoalStore(paths: s.p).goal($0)?.line }
                s.m.executor.itemGoal = { GoalStore(paths: s.p).taskGoal($0) }
                _ = GoalCommand.set(paths: s.p, project: "shop", edit: .init(text: "50 orders a day by June"), caller: .person, now: now)
                t.expectEqual(try GoalStore(paths: s.p).setTask("a", project: "shop", text: "The order page takes orders by noon", now: now), [])
                t.expectEqual(s.person(["assign", "--item", "a", "--to", "qa"]).text, "a is qa's")
                s.look(1)
                // As the box saw it: the execution of the woken run carries no item; only its wake does.
                try Store.open(s.p).write { try $0.query("UPDATE executions SET item = NULL") }
                let read = s.m.run(s.now + 5) ?? ""
                t.expect(read.contains("The goal, the person's: The order page takes orders by noon (this task's own goal; the project's: 50 orders a day by June)"), read)
                t.expect(!read.contains("The goal, the person's: 50 orders a day by June"), "not the project's alone")
            }
        },
        TestCase("T-G06 by the wake: a role given a piece of work with a goal of its own reads that goal first, its project's beside it; another piece reads the project's") { t in
            WorkWakesSuite.with(t) { s in
                // As the live executor's circuit gives them.
                s.m.executor.goal = { GoalStore(paths: s.p).goal($0)?.line }
                s.m.executor.itemGoal = { GoalStore(paths: s.p).taskGoal($0) }
                _ = GoalCommand.set(paths: s.p, project: "shop", edit: .init(text: "50 orders a day by June"), caller: .person, now: now)
                t.expectEqual(try GoalStore(paths: s.p).setTask("a", project: "shop", text: "The order page takes orders by noon", now: now), [])
                t.expectEqual(s.person(["assign", "--item", "a", "--to", "qa"]).text, "a is qa's")
                s.look(1)
                let read = s.m.run(s.now + 5) ?? ""
                t.expect(read.contains("The goal, the person's: The order page takes orders by noon (this task's own goal; the project's: 50 orders a day by June)"), read)
                t.expectEqual(read.components(separatedBy: "The goal, the person's:").count, 2, "once")
                s.settle(3)
                t.expectEqual(s.person(["assign", "--item", "b", "--to", "qa"]).text, "b is qa's")
                s.look(1)
                let other = s.m.run(s.now + 5) ?? ""
                t.expect(other.contains("The goal, the person's: 50 orders a day by June") && !other.contains("this task's own"), other)
            }
        },
    ]

    static let kept: [TestCase] = [
        home("a goal is a project's: of one that is not there it is refused; of one that names no roles, its owner is") { t, paths in
            t.expectEqual(GoalCommand.set(paths: paths, project: "nowhere", edit: .init(text: "One"), caller: .person, now: now).code, 2)
            t.expect(!FileManager.default.fileExists(atPath: paths.configDirectory + "/goals.json"))
            try teams(paths, ["a": nil])
            t.expectEqual(GoalCommand.set(paths: paths, project: "a", edit: .init(text: "One", owner: "ghost"), caller: .person, now: now).code, 2)
            t.expectEqual(GoalCommand.set(paths: paths, project: "a", edit: .init(text: "One"), caller: .person, now: now).code, 0)
        },
        // theirs: server/src/__tests__/goal-parent-company-validation.test.ts › goal parent company validation › keeps same-company team/task hierarchy and achieved updates usable
        // theirs: server/src/__tests__/goal-parent-company-validation.test.ts › goal parent company validation › rejects a foreign parent update atomically and preserves the existing hierarchy
        // theirs: server/src/__tests__/goal-parent-company-validation.test.ts › goal parent company validation › uses the same denial for missing parents on create and update without changing rows
        home("T-G05 goal-parent-company-validation: a parent is another project's goal on this machine; kept across other changes, replaced, cleared; a missing one, itself or a circle refused and nothing written") { t, paths in
            try teams(paths, ["a": ["ceo"], "b": [], "c": [], "d": []])
            func set(_ project: String, _ edit: G.Edit) -> TeamCommand.Output { GoalCommand.set(paths: paths, project: project, edit: edit, caller: .person, now: now) }
            t.expectEqual(set("b", .init(text: "Team")).code, 0)
            t.expectEqual(set("c", .init(text: "Replacement", status: .achieved)).code, 0)
            t.expectEqual(set("a", .init(text: "Task", parent: "b")).code, 0)
            t.expectEqual(GoalStore(paths: paths).goal("a")?.parent, "b")
            t.expectEqual(set("a", .init(text: "Checked", status: .achieved)).code, 0)
            t.expectEqual(GoalStore(paths: paths).goal("a")?.parent, "b", "kept across the other fields")
            t.expectEqual(GoalStore(paths: paths).goal("a")?.status, .achieved)
            t.expectEqual(goalVerb(paths, ["set", "--project", "a", "--parent", "c"]).code, 0)
            t.expectEqual(GoalStore(paths: paths).goal("a")?.parent, "c")
            t.expectEqual(set("a", .init(text: "Title only")).code, 0)
            t.expectEqual(GoalStore(paths: paths).goal("a")?.parent, "c")
            t.expectEqual(set("a", .init(parent: "")).code, 0)
            t.expectNil(GoalStore(paths: paths).goal("a")?.parent)
            let missing = "ghost has no goal on this machine: a parent goal is another project's; nothing was written"
            t.expectEqual(set("a", .init(text: "Must not change", parent: "ghost")).text, missing)
            t.expectEqual(set("d", .init(text: "Must not exist", parent: "ghost")).text, missing)
            t.expectEqual(GoalStore(paths: paths).goal("a")?.text, "Title only")
            t.expectNil(GoalStore(paths: paths).goal("d"))
            t.expectEqual(set("a", .init(parent: "a")).text, "a goal cannot be under itself; nothing was written")
            t.expectEqual(set("a", .init(parent: "b")).code, 0)
            t.expectEqual(set("b", .init(parent: "a")).text, "a is under b already: a goal cannot be under its own; nothing was written")
            t.expectNil(GoalStore(paths: paths).goal("b")?.parent)
            // From the Mac: the ask, as the person.
            let answer = TeamAskDesk(paths: paths, caller: .person).goal(GoalAsk(.set, project: "a", edit: .init(status: "planned", owner: "ceo", parent: "c")))
            t.expectEqual(answer.ok, true, answer.words ?? "")
            t.expectEqual(answer.goal?.parent, "c")
            t.expectEqual(answer.goal?.owner, "ceo")
            t.expectEqual(answer.goal?.status, .planned)
            // A stale save is refused with lampd's words, and the answer carries the goal as it is now.
            let stale = TeamAskDesk(paths: paths, caller: .person).answer(.goal(GoalAsk(id: "s", .set, project: "a", edit: .init(text: "Old", expect: 1))))
            guard case .goal(let refused)? = TeamWire.data(stale).flatMap({ TeamWire.read(TeamAnswer.self, $0) }) else { return t.fail("\(stale)") }
            t.expectEqual(refused.ok, false)
            t.expect(refused.words?.hasPrefix("the goal was changed meanwhile (revision ") == true, refused.words ?? "")
            t.expectEqual(refused.goal?.revision, GoalStore(paths: paths).goal("a")?.revision)
        },
        home("goal set and show: kept in the node's own file, the other projects untouched") { t, paths in
            try teams(paths, ["a": [], "b": []])
            t.expectEqual(GoalCommand.show(paths: paths, project: "a", json: false).code, 3)
            t.expectEqual(GoalCommand.set(paths: paths, project: "a", edit: .init(text: "One"), caller: .person, now: now).code, 0)
            t.expectEqual(GoalCommand.set(paths: paths, project: "b", edit: .init(text: "Two"), caller: .person, now: now).code, 0)
            t.expectEqual(GoalCommand.show(paths: paths, project: "a", json: false).text, "active: One (revision 1)")
            let wire = try JSONSerialization.jsonObject(with: Data(GoalCommand.show(paths: paths, project: "b", json: true).text.utf8)) as? [String: Any]
            t.expectEqual(wire?["text"] as? String, "Two")
            t.expectEqual(GoalStore(paths: paths).load()?.keys.sorted(), ["a", "b"])
            t.expectEqual(GoalCommand.set(paths: paths, project: "../x", edit: .init(text: "One"), caller: .person, now: now).code, 2)
        },
        home("the goal is the person's: an agent says where its measure stands, and nothing else") { t, paths in
            try teams(paths, ["a": ["ceo"]])
            _ = GoalCommand.set(paths: paths, project: "a", edit: .init(text: "One", measure: "m", target: "10"), caller: .person, now: now)
            let agent = Caller.agent("run from an agent's session")
            for edit in [G.Edit(text: "Mine"), .init(measure: "x"), .init(target: "1"), .init(by: "2027-01-01"), .init(status: .achieved), .init(owner: "ceo"), .init(text: "Mine", current: "1"), .init()] {
                t.expectEqual(GoalCommand.set(paths: paths, project: "a", edit: edit, caller: agent, now: now).code, 2)
            }
            t.expectEqual(GoalStore(paths: paths).goal("a")?.revision, 1)
            t.expectEqual(GoalCommand.set(paths: paths, project: "a", edit: .init(current: "3"), caller: agent, now: now).code, 0)
            t.expectEqual(GoalStore(paths: paths).goal("a")?.line, "One (m: 3 of 10)")
        },
        home("an owner is one of the project's roles; a file that cannot be read is never taken for none, nor written over") { t, paths in
            let entry = TeamsConfig.Team(mode: .flat, director: nil, roles: ["qa"])
            try TeamsConfig(projects: ["a": entry]).encoded().write(to: URL(fileURLWithPath: paths.teamsFile))
            t.expectEqual(GoalCommand.set(paths: paths, project: "a", edit: .init(text: "x", owner: "cto"), caller: .person, now: now).code, 2)
            t.expectEqual(GoalCommand.set(paths: paths, project: "a", edit: .init(text: "x", owner: "qa"), caller: .person, now: now).code, 0)
            let file = paths.configDirectory + "/goals.json"
            try "broken".write(toFile: file, atomically: true, encoding: .utf8)
            t.expectEqual(GoalCommand.set(paths: paths, project: "a", edit: .init(text: "y"), caller: .person, now: now).code, 1)
            t.expectEqual(GoalCommand.show(paths: paths, project: "a", json: false).code, 1)
            t.expectEqual(try String(contentsOfFile: file, encoding: .utf8), "broken")
        },
    ]
}
