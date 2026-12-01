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
                     environment: ["HOME": c.home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin"])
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

        // theirs: server/src/__tests__/issue-queued-comments-routes.test.ts › issue queued comments routes › interrupts an active legacy run and delivers the exact approval once
        TestCase("E-X5: «stop, do Y», sent now: what runs is stopped as a message's and not as a Stop, its process is gone, and the next run starts with it; what the first had read is not lost") { t in
            with(t) { c in
                E.agent(c, ["sleep 60", "touch \(c.home)/survived"])
                E.runNow(c, "Do X.")
                E.round(c)
                guard E.going(c) else { return t.fail("not running") }
                E.runNow(c, "Never mind that one.")
                E.runNow(c, "Stop, do Y.")
                E.round(c)
                t.expectEqual(E.runs(c).count, 1, "they wait behind it")
                let list = c.lampd(["work", "messages", "--project", project, "--role", "ceo", "--json"])
                struct One: Decodable { let id: String, version: Int, text: String, state: String }
                let waiting = (try? JSONDecoder().decode([One].self, from: Data(list.out.utf8))) ?? []
                t.expectEqual(waiting.map(\.text), ["Never mind that one.", "Stop, do Y."], list.out + list.err)
                guard waiting.count == 2 else { return }
                t.expectEqual(c.lampd(["work", "discard", "--id", waiting[0].id, "--version", "\(waiting[0].version)"]).code, 0)
                E.agent(c, [CostCircuit.ended(1)])
                let now = c.lampd(["work", "now", "--id", waiting[1].id])
                t.expectEqual(now.code, 0, now.out + now.err)
                t.expect(c.until { !BudgetCircuitSuite.alive(c) }, "its process is gone")
                let first = E.runs(c)[0]
                t.expectEqual([first.state.rawValue, first.stopSource ?? "-", first.cause ?? "-"], ["cancelled", "queued_message", "asked"])
                t.expect(c.until(60) { E.round(c); return E.over(c, 2) && E.wakes(c).allSatisfy { $0.hasSuffix("delivered") || $0.contains(" cancelled") } }, "\(E.wakes(c))")
                let told = E.told(c).components(separatedBy: "You are ")
                t.expect(told.last?.contains("Stop, do Y.") == true && told.last?.contains("Do X.") == true && told.last?.contains("Never mind") == false, told.last ?? "")
                t.expectEqual(E.runs(c).count, 2, "what was interrupted is told with it, not again by itself")
                t.expect(!FileManager.default.fileExists(atPath: c.home + "/survived"))
                t.expectEqual(E.wakes(c).filter { $0 == "person_message delivered" }.count, 2, "\(E.wakes(c))")
                E.round(c, 2)
                let runs = E.runs(c).count
                E.round(c, 2)
                t.expectEqual(E.runs(c).count, runs, "and no more")
            }
        },

        // theirs: server/src/services/heartbeat/run-control.test.ts › heartbeat run control › deduplicates agent batches and cancels only unclaimed pending wakes
        // theirs: server/src/__tests__/heartbeat-paused-assignee-new-task.test.ts › new task for a manually paused assignee › keeps the task waiting while the pause lasts and starts it once on resume
        TestCase("E-W22: a role paused with one running and two waiting: the one is stopped, the two are kept and nothing starts; told to go on, each is read once") { t in
            with(t) { c in
                E.agent(c, ["sleep 60"])
                E.runNow(c, "One.")
                E.round(c)
                guard E.going(c) else { return t.fail("not running") }
                E.runNow(c, "Two.")
                E.runNow(c, "Three.")
                E.round(c)
                c.lampd(["role", "pause", "--project", project, "--role", "ceo"])
                t.expect(c.until { !BudgetCircuitSuite.alive(c) } && E.over(c), "stopped")
                E.round(c, 3)
                t.expectEqual(E.wakes(c), Array(repeating: "person_message held(paused)", count: 3))
                t.expectEqual(BudgetCircuitSuite.units(c), 1)
                E.agent(c, [CostCircuit.ended(1)])
                func standing() -> RoleState? { (try? Store.open(c.paths).read { try $0.get(Engine.Role.self, "\(project)/ceo")?.state }) ?? nil }
                t.expect(c.until(60) { E.round(c); return standing() == .paused }, "paused")
                c.lampd(["role", "pause", "--project", project, "--role", "ceo"])
                c.lampd(["role", "resume", "--project", project, "--role", "ceo"])
                t.expect(c.until(120) { E.round(c); return E.wakes(c).allSatisfy { $0.hasSuffix("delivered") } }, "\(E.wakes(c))")
                E.round(c, 3)
                for word in ["Two.", "Three."] { t.expectEqual(E.told(c).components(separatedBy: word).count, 2, word) }
                t.expectEqual(E.runs(c).filter { $0.state == .succeeded }.count, 3, "each of the person's own has a run, once")
            }
        },

        TestCase("a team that wakes itself, or another, by what an agent can write: twenty rounds and not one run more, whichever way it asks") { t in
            with(t) { c in
                item(c, "a")
                _ = c.lampd(["work", "assign", "--item", "a", "--to", "ceo", "--backlog"])
                let l = c.binary
                // As the verifier's own: each run asks for the next, with the trigger a person's wake had, and by every other road.
                agent(c, ["\(l) team wake --project \(project) --trigger message", "env -i HOME=\(c.home) LAMPBOARD_HOME=\(c.home) PATH=/usr/bin:/bin \(l) team wake --project \(project) --trigger message",
                          "\(l) team wake --project \(project) --role qa --trigger message", "\(l) work assign --item a --to qa", "\(l) work assign --item a --to ceo",
                          "\(l) work timer --project \(project) --role ceo --every 1", "\(l) work session --project \(project) --role ceo --fresh",
                          "\(l) item give --item a --to \(project)/qa", "\(l) work depends --item a --on a", "\(l) work block --item a"])
                E.runNow(c, "Start.")
                let until = Date().addingTimeInterval(45)
                var rounds = 0
                while Date() < until || rounds < 20 { E.round(c); rounds += 1; if rounds >= 60 { break }; usleep(300_000) }
                t.expect(rounds >= 20)
                let said = heard(c)
                t.expectEqual(E.runs(c).filter { $0.startedAt != nil }.count, 1, "\(rounds) rounds: \(E.runs(c).map { "\($0.role ?? "-") \($0.state)" }) \(wakes(c)) \(said)")
                t.expect(!wakes(c).contains { $0.hasPrefix("qa ") && ($0.hasSuffix("delivered") || $0.hasSuffix("claimed") || $0.hasSuffix("queued")) }, "\(wakes(c))")
                t.expect(!E.runs(c).contains { $0.role == "qa" })
                t.expectEqual(try Store.open(c.paths).read { try $0.query("SELECT 1 FROM roleTimers").count + $0.query("SELECT 1 FROM sessionAsks").count }, 0, "nothing of the person's was set")
            }
        },
    ])
}
