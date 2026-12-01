import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// What a run made is evidence of what it did (A-W15): a run that only put a product on its
/// item is not an empty one, and writing one is no silence. Cases of Paperclip's `run-liveness`
/// and of `task-watchdogs` (its newest work product as the task's activity).
enum ProductEvidenceSuite {

    typealias H = RunHealSuite
    typealias Q = RequestCircuitSuite
    typealias A = AgentAnswerSuite

    static let suite = TestSuite("lampd: what a run made is what it did", [

        // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › treats issue comments, documents, products, and actions as progress
        TestCase("a run that only said «Done.» and put a product on its item advanced; one that only said it left nothing done") { t in
            let p = H.home()
            let ex = H.executor(p)
            let silent = FakeClaude.say(FakeClaude.result("Done."))
            H.exec(p, ex, id: "none", silent)
            t.expectEqual(RunEndedSuite.row(ex, "none")?.evidence?.liveness?.state, .needsFollowup, "words, and nothing left done")
            let spec = TaskSpec(id: "made", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "Tidy the notes.")
            _ = ex.start(spec, origin: .person, now: Date())
            let wrote = (try? Store.open(p).write { tx -> Bool in
                guard try tx.get(Engine.Run.self, "made#1") != nil else { return false }
                try tx.insert(Engine.Product(id: "p1", item: "notes", project: "shop", type: .pullRequest, provider: "github", title: "Fix the header",
                                             url: "https://github.com/acme/shop/pull/12", run: "made#1", at: Date()))
                return true
            }) ?? false
            t.expect(wrote, "its run is there before it runs")
            _ = ex.exec(id: "made", run: 1, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, silent), home: p.home)
            let liveness = RunEndedSuite.row(ex, "made")?.evidence?.liveness
            t.expectEqual(liveness?.state, .advanced)
            t.expectEqual(liveness?.reason, "it left 1 product")
            t.expect(liveness?.lastUsefulAt != nil, "useful, with when")
        },
        // theirs: server/src/services/task-watchdogs.ts#latestWorkProductByIssueId at dadbc495 (a work product is activity; no unit case of its own)
        TestCase("a run's own product add is written as the run's, and the runs' board counts it as the run's last word") { t in
            guard let lampd = A.home(t) else { return }
            RequestTaskSuite.task(lampd, "e1")
            DecisionCircuitSuite.piece(lampd, "w")
            let paths = Q.desk(lampd).paths
            let before = RunBoard(paths: paths).payload(RunsQuery(run: "e1#1"), now: Date())
            guard case .success(let quiet) = before else { return t.fail("no board") }
            t.expectNil(quiet.runs.first?.quiet.lastOutputAt, "it has written nothing")
            let added = A.asRun(lampd, project: "shop", role: "engineer", run: "e1#1",
                                ["item", "product", "add", "--item", "w", "--type", "document", "--title", "Release notes", "--url", "https://example.com/notes"])
            t.expectEqual(added.code, 0, added.err)
            let row: Engine.Product? = (try? Q.store(lampd)?.read { try $0.get(Engine.Product.self, added.out.trimmed) }) ?? nil
            t.expectEqual(row?.run, "e1#1")
            // «Made» says whose run made it (A-W11's agent filter).
            DecisionCircuitSuite.sql(lampd, "UPDATE runs SET role = 'engineer' WHERE id = 'e1#1'")
            t.expectEqual(ReviewFacts.read(paths)["w"]?.products.first { $0.id == row?.id }?.by, "engineer")
            let person = lampd.run(["item", "product", "add", "--item", "w", "--type", "document", "--title", "Mine", "--url", "https://example.com/mine"])
            let mine: Engine.Product? = (try? Q.store(lampd)?.read { try $0.get(Engine.Product.self, person.out.trimmed) }) ?? nil
            t.expect(mine != nil && mine?.run == nil, "the person's is no run's")
            // A run the store does not know: what it adds is nobody's, and still added.
            let ghost = A.asRun(lampd, project: "shop", role: "engineer", run: "ghost#1",
                                ["item", "product", "add", "--item", "w", "--type", "document", "--title", "Ghost", "--url", "https://example.com/ghost"])
            t.expectEqual(ghost.code, 0, ghost.err)
            let unknown: Engine.Product? = (try? Q.store(lampd)?.read { try $0.get(Engine.Product.self, ghost.out.trimmed) }) ?? nil
            t.expect(unknown != nil && unknown?.run == nil, "written as nobody's")
            guard case .success(let after) = RunBoard(paths: paths).payload(RunsQuery(run: "e1#1"), now: Date()) else { return t.fail("no board") }
            let made = row?.updatedAt
            t.expect(made != nil, "made")
            t.expectEqual(after.runs.first?.quiet.lastOutputAt.map { Int($0.timeIntervalSince1970) }, made.map { Int($0.timeIntervalSince1970) })
        },
    ])
}
