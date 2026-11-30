import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Every road that starts an agent passes the caps over it, or is refused (D258).
enum TaskRoadsSuite {
    static let suite = TestSuite("lampd: the roads that start an agent", [
        TestCase("task start: the person's has no team of its own; an agent whose role is not known starts nothing") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            let person = TaskRoads.start(paths: p, environment: [:], scope: nil)
            t.expect(person.team == nil && person.refusal == nil, "\(person)")
            let agent = TaskRoads.start(paths: p, environment: ["CLAUDECODE": "1"], scope: nil)
            t.expect(agent.team == nil && agent.refusal?.contains("role is not known") == true, "\(agent)")
        },
        TestCase("task run: never an agent's; the person's refused under a cap of its account, or of the project whose folder it runs in") { t in
            BudgetBookSuite.with(t) { b in
                let folder = b.p.home + "/work/shop"
                try? FileManager.default.createDirectory(atPath: folder + "/sub", withIntermediateDirectories: true)
                try TeamsConfig(projects: ["shop": .init(mode: .flat, director: nil, folder: folder)]).encoded().write(to: URL(fileURLWithPath: b.p.teamsFile))
                let spec = TaskSpec(id: "x", adapter: .claude, folder: folder + "/sub", instructions: "x")
                t.expectNotNil(TaskRoads.runRefusal(spec, paths: b.p, environment: ["CLAUDECODE": "1"]))
                t.expectNil(TaskRoads.runRefusal(spec, paths: b.p, environment: [:]), "no cap: it runs")
                try b.cap(.project("shop"), 100)
                t.expect(TaskRoads.runRefusal(spec, paths: b.p, environment: [:])?.contains("a cap counts") == true, "the project's cap is its")
                t.expectNil(TaskRoads.runRefusal(TaskSpec(id: "y", adapter: .claude, folder: b.p.home + "/elsewhere", instructions: "x"), paths: b.p, environment: [:]), "another folder is not the project's")
            }
        },
    ])
}
