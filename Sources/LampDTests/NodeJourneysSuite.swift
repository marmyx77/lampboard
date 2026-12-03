import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// What a new person meets on the machine that runs lampd (J2, J3, J6): the goal typed at
/// New project reaches lampd's goals, the accounts a team may run on are listed with their
/// week, and a lampd started over ssh knows the engine its service runs.
enum NodeJourneysSuite {

    typealias Bench = RoleKeeperSuite.Bench

    static let suite = TestSuite("lampd: a new person's first team", [
        // J2: the goal typed at New project went into CLAUDE.md alone; upstream keeps a company goal.
        TestCase("J2: a project's first team brings the goal its CLAUDE.md says into lampd's goals; a goal set already is left alone") { t in
            let b = Bench()
            defer { b.remove() }
            let folder = b.probe.root + "/shop"
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? Data("# shop\n\n- What it is: a shop\n- Goal: Ten shops open by March\n\n## Rules\n".utf8).write(to: URL(fileURLWithPath: folder + "/CLAUDE.md"))
            let draft = TeamDraft(TeamFolder.check(folder: b.folder).team!)
            let first = TeamCommand.apply(paths: b.paths, folder: folder, change: .init(files: draft.files(slug: "shop")), now: b.now)
            t.expectEqual(first.code, 0, first.text)
            t.expectEqual(GoalStore(paths: b.paths).goal("shop")?.text, "Ten shops open by March")
            t.expect(first.text.contains("goal: Ten shops open by March"), first.text)
            // Changed in CLAUDE.md, or by the person in lampd: the next apply keeps lampd's.
            try? Data("- Goal: Something else\n".utf8).write(to: URL(fileURLWithPath: folder + "/CLAUDE.md"))
            t.expectEqual(TeamCommand.apply(paths: b.paths, folder: folder, change: nil, now: b.now).code, 0)
            t.expectEqual(GoalStore(paths: b.paths).goal("shop")?.text, "Ten shops open by March")
            // A folder whose CLAUDE.md says none: nothing is made up.
            let bare = b.probe.root + "/bare"
            try? FileManager.default.createDirectory(atPath: bare, withIntermediateDirectories: true)
            try? Data("# bare\n".utf8).write(to: URL(fileURLWithPath: bare + "/CLAUDE.md"))
            t.expectEqual(TeamCommand.apply(paths: b.paths, folder: bare, change: .init(files: draft.files(slug: "bare")), now: b.now).code, 0)
            t.expectNil(GoalStore(paths: b.paths).goal("bare"))
        },
        // J3: the app could not choose an account; it reads the machine's own list.
        TestCase("J3: `lampd team account --json` lists the accounts registered here, the default first, with each one's week as last read") { t in
            let b = Bench()
            defer { b.remove() }
            let work = b.paths.home + "/.claude-work"
            try? FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
            t.expectEqual(TeamAccount.set(paths: b.paths, name: "work", folder: work, forget: false, caller: .person).code, 0)
            try? LampDPaths.makeDirectory(b.paths.stateDirectory)
            ExecutorWindows.save(.read(session: nil, week: .init(percent: 100, resetsAt: b.now.addingTimeInterval(3600))), at: b.now, to: ExecutorWindows.file(b.paths, account: CostAccounts.claude(work, home: b.paths.home)))
            let said = TeamDeskSuite.lampd(b, ["team", "account", "--json"])
            t.expectEqual(said.code, 0, said.err)
            guard let read = TeamAccounts.read(said.out) else { return t.fail("not read: \(said.out)") }
            t.expectEqual(read.names, ["default", "work"])
            t.expectEqual(read.accounts.last?.folder, work)
            t.expectEqual(read.accounts.last?.week?.percent, 100)
            t.expect(read.status("work", host: "node", zone: TimeZone(identifier: "UTC")!).text.contains("week is spent"), "spent, said")
        },
        // J6: the role page showed ACP «the default» where lampd's service runs the command line.
        TestCase("J6: the machine's engine, as the service runs with it, is the default of a lampd started without its unit's environment") { t in
            let b = Bench()
            defer { b.remove() }
            t.expectEqual(MachineEngine.resolve(environment: [:], paths: b.paths), ClaudeEngine.product, "nothing said: the product's")
            MachineEngine.record(environment: [ClaudeEngine.machineVariable: "cli"], paths: b.paths)
            t.expectEqual(MachineEngine.resolve(environment: [:], paths: b.paths), .cli, "a lampd over ssh says what the service runs")
            t.expectEqual(MachineEngine.resolve(environment: [ClaudeEngine.machineVariable: "acp"], paths: b.paths), .acp, "its own word first")
            MachineEngine.record(environment: [:], paths: b.paths)
            t.expectEqual(MachineEngine.resolve(environment: [:], paths: b.paths), ClaudeEngine.product, "the service without it: none kept")
            MachineEngine.record(environment: [ClaudeEngine.machineVariable: "nonsense"], paths: b.paths)
            t.expectEqual(MachineEngine.resolve(environment: [:], paths: b.paths), ClaudeEngine.product, "a word that is no engine is none")
        },
    ])
}
