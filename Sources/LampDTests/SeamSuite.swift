import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// The seams between the lanes, wired where the machine's own executor is made
/// (`TaskExecutor.circuit`): each case goes red when its line there is taken out.
enum SeamSuite {

    static let suite = TestSuite("lampd: the lanes' seams, wired", [

        TestCase("A-I43: the machine's executor asks the plan's review when a run begins and when it ends") { t in
            let p = ExecutorSuite.home(), folder = ExecutorSuite.folder(p)
            var ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
            ex.circuit()
            try? "the plan".write(toFile: folder + "/PLAN.md", atomically: true, encoding: .utf8)
            let spec = TaskSpec(id: "t1", adapter: .claude, folder: folder, instructions: "x", planFile: "PLAN.md")
            _ = ex.start(spec, origin: .person, team: TaskRecord.TeamRef(project: "shop", role: "qa"), now: ExecutorSuite.t0)
            ex.exec(id: "t1", run: 1, process: TaskRunnerSuite.FakeProcess(lines: [ExecutorSuite.answer("t1")]), claude: ExecutorSuite.adapter(p), home: p.home,
                    now: { ExecutorSuite.t0 + 30 })
            let rows = (try? Store.open(p).read { try $0.query("SELECT path, \"before\" FROM planRuns WHERE execution = 't1'") }) ?? []
            t.expectEqual(rows.count, 1, "the run's plan, kept")
            t.expectEqual(rows.first?["path"]?.text, "PLAN.md")
            t.expectEqual(rows.first?["before"]?.text?.isEmpty, false, "its version when the run began")
        },
    ])
}
