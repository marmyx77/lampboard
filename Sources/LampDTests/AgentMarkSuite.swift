import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// lampd's own mark of an agent's task, asked at every launch (D370, E-C1): where nothing else
/// refuses the folder, the mark is what keeps the run out.
enum AgentMarkSuite {
    static let suite = TestSuite("lampd: an agent's task, by lampd's own mark", [
        // ~/.ssh is refused to every run by the protected places (3f6badf3), so it no longer shows lampd's
        // own mark at work: a project let go between two launches is a place nothing else refuses.
        TestCase("an agent's task whose project was let go is refused at its next launch, by lampd's own mark of it") { t in
            let p = ExecutorSuite.home(), t0 = ExecutorSuite.t0
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            try? FileManager.default.createDirectory(atPath: p.home + "/work/sub", withIntermediateDirectories: true)
            _ = try? ProjectsStore(paths: p).attach(p.home + "/work")
            let program = TaskRunnerSuite.script(in: p.home, "program-later", "cat > /dev/null\npwd -P >> '\(p.home)/ran'\necho '\(ExecutorSuite.answer("later", outcome: "fail", failure: #"{"category":"other","detail":"no"}"#))'")
            ExecutorSuite.shop(p, adapter: program)
            let ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
            let later = TaskSpec(id: "later", adapter: .command, folder: p.home + "/work/sub", instructions: "x", command: program)
            t.expectEqual(ex.start(later, origin: .auto, team: TaskRecord.TeamRef(project: "shop", role: "ceo"), startedBy: "shop/ceo", now: t0),
                          .launched(run: 1, unit: "lampboard-task-later"))
            _ = ex.exec(id: "later", run: 1, process: LiveTaskProcess(), claude: nil, home: p.home)
            _ = try? ProjectsStore(paths: p).detach(p.home + "/work")
            _ = ex.resume(id: "later", now: t0 + 100, byPerson: false)
            _ = ex.exec(id: "later", run: 2, process: LiveTaskProcess(), claude: nil, home: p.home)
            let ran = FakeCodex.read(p.home, "ran").split(separator: "\n").map(String.init)
            t.expectEqual(ran.count, 1, "an agent's task never runs outside its projects: the first run only, while its project was there: \(ran)")
            let why = ExecutorSuite.task(p, "later")?.reason ?? "no reason"
            t.expect(why.contains("is no registered project's folder"), why)
        },
    ])
}
