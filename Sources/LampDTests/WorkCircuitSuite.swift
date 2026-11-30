import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Work with the real `lampd`, a systemd of scripts and an agent that is a process and
/// speaks to `lampd` from inside its run.
enum WorkCircuitSuite {

    typealias E = EngineCircuitSuite
    static let project = E.project

    static func with(_ t: Assertions, _ body: (CostCircuit) throws -> Void) {
        E.with(t) { c in
            try TeamsConfig(projects: [project: .init(mode: .org, director: "ceo", folder: c.home + "/work/" + project, roles: ["ceo", "cto", "qa"])]).encoded()
                .write(to: URL(fileURLWithPath: c.paths.teamsFile))
            try body(c)
        }
    }

    static func item(_ c: CostCircuit, _ id: String, title: String = "Ship it") {
        TeamSuite.write(c.paths, ["new", "--kind", "question", "--project", project, "--title", title, "--id", id], at: Date().addingTimeInterval(-600))
    }

    /// An agent whose `lampd work …` lines are kept, each with its exit.
    static func agent(_ c: CostCircuit, _ lines: [String], ends: Bool = true) {
        let body = lines.map { "said=$(\($0) 2>&1); code=$?; echo \"$said [$code]\" | tr '\\n' ' ' >> \"\(c.home)/heard-$LAMPD_WHO\"; echo >> \"\(c.home)/heard-$LAMPD_WHO\"" }
        E.agent(c, ["LAMPD_WHO=$(basename \"$PWD\")-$$"] + body + (ends ? [CostCircuit.ended(1)] : []))
    }

    static func heard(_ c: CostCircuit) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: c.home)) ?? []).filter { $0.hasPrefix("heard-") }.sorted()
            .flatMap { ((try? String(contentsOfFile: c.home + "/" + $0, encoding: .utf8)) ?? "").split(separator: "\n").map { String($0).trimmed } }
    }

    static func executor(_ c: CostCircuit) -> TaskExecutor {
        TaskExecutor(paths: c.paths, launcher: SystemdRunLauncher(tool: c.home + "/bin/systemd-run"), selfPath: c.binary, windows: { _ in .none },
                     environment: ["HOME": c.home, "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin"])
    }

    @discardableResult
    static func start(_ c: CostCircuit, _ id: String, role: String) -> TaskExecutor.Outcome {
        executor(c).start(TaskSpec(id: id, adapter: .claude, folder: c.home + "/work/" + project, instructions: "x"), origin: .person, team: .init(project: project, role: role), now: Date())
    }

    static func wakes(_ c: CostCircuit) -> [String] {
        ((try? Store.open(c.paths).read { try $0.all(Engine.Wake.self, order: "requestedAt, rowid") }) ?? [])
            .map { "\($0.role) \($0.reason)\($0.item.map { ":" + $0 } ?? "") \($0.state.rawValue)" + ($0.holdReason.map { "(\($0))" } ?? "") }
    }

    static func work(_ c: CostCircuit, _ item: String) -> String {
        ((try? Store.open(c.paths).read { try $0.get(Engine.Work.self, item) }) ?? nil).map { "\($0.state.rawValue) \($0.role ?? "-") \($0.run ?? "-")" } ?? "none"
    }

    static let suite = TestSuite("lampd: work, with the real lampd and an agent that speaks to it", [

        TestCase("two roles take the same item at the same moment, each from inside its run: one wins, the other is told who, and its hold goes with its run") { t in
            with(t) { c in
                item(c, "a")
                t.expectEqual(c.lampd(["work", "depends", "--item", "a"]).code, 0, "a row, nobody's")
                try Store.open(c.paths).write { _ = try $0.move(Engine.Work.self, "a", seen: .backlog, event: .plan, by: "check") }
                agent(c, ["\(c.binary) work take --item a", "while [ ! -f \(c.home)/both ]; do [ $(cat \(c.home)/heard-* | grep -c ' is in') -ge 2 ] && touch \(c.home)/both; sleep 0.05; done", "\(c.binary) work show --item a"])
                guard case .launched = start(c, "one", role: "cto"), case .launched = start(c, "two", role: "qa") else { return t.fail("not launched") }
                t.expect(E.over(c, 1) && E.over(c, 2), "\(E.runs(c).map(\.state))")
                let said = heard(c)
                t.expectEqual(said.filter { $0.hasPrefix("a is in your hands") && $0.hasSuffix("[0]") }.count, 1, "\(said)")
                let told = said.first { $0.hasPrefix("item_checkout_conflict") } ?? "nobody was told: \(said)"
                let winner = said.contains { $0.contains("\(project)/cto  in the hands of one#1") } ? ("cto", "one#1") : ("qa", "two#1")
                t.expect(told.contains("\(winner.0), in its run \(winner.1)") && told.hasSuffix("[3]"), told)
                t.expectEqual(work(c, "a"), "in_progress \(winner.0) -")
            }
        },

        TestCase("who takes is the run it is in: told nothing by its environment, and a program that is in no run takes nothing") { t in
            with(t) { c in
                item(c, "a")
                _ = c.lampd(["work", "depends", "--item", "a"])
                t.expectEqual(c.lampd(["work", "take", "--item", "a"]).code, 2, "the person")
                t.expectEqual(c.lampd(["work", "take", "--item", "a"], environment: ["CLAUDECODE": "1", "LAMPBOARD_RUN_MARK": "one#1"]).code, 2, "an agent of no run")
                agent(c, ["env -i HOME=\(c.home) LAMPBOARD_HOME=\(c.home) \(c.binary) work take --item a", "\(c.binary) work assign --item a --to qa"])
                guard case .launched = start(c, "one", role: "cto") else { return t.fail("not launched") }
                t.expect(E.over(c), "over")
                t.expectEqual(heard(c), ["a is in your hands [0]", "cto is not the director of core-exec-team [2]"])
            }
        },
    ])
}
