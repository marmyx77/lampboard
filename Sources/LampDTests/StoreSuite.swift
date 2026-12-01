import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// The engine's store (D210) on real files: opened, refused, migrated, imported,
/// its rows and its compare-and-set. What needs a second process is in
/// `StoreCrashSuite`.
enum StoreSuite {

    static let t0 = StoreChild.t0

    /// Two steps no release has, above every lane's range, for a migration to be caught in the middle of.
    static let later = [
        StoreMigration(990, "a later one", "CREATE TABLE later (id TEXT PRIMARY KEY NOT NULL) STRICT; CREATE INDEX laterById ON later(id); INSERT INTO later VALUES ('one');"),
        StoreMigration(991, "the one after", "ALTER TABLE later ADD COLUMN more TEXT;"),
    ]

    /// The steps this lampd has, every lane's: no case counts them.
    static let steps = StoreMigrations.all.map(\.number)
    /// A step no lane has, below `later`'s: the highest free one.
    static let free = (1..<990).last { !steps.contains($0) }!

    static func home() -> LampDPaths {
        let path = NSTemporaryDirectory() + "store-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path + "/state", withIntermediateDirectories: true)
        return StoreChild.paths(path)
    }

    static func with(_ t: Assertions, _ body: (LampDPaths) throws -> Void) {
        let p = home()
        defer { try? FileManager.default.removeItem(atPath: p.home) }
        do { try body(p) } catch { t.fail("threw: \(error)") }
    }

    static func error(_ body: () throws -> Void) -> StoreError? {
        do { try body(); return nil } catch let error as StoreError { return error } catch { return .invalid("another error: \(error)") }
    }

    static func lines(_ p: LampDPaths, _ file: StoreFile) -> [String] {
        (try? String(contentsOfFile: file.path(p), encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
    }

    static func run(_ id: String, _ state: RunState) -> Engine.Run {
        Engine.Run(execution: id, n: 1, project: "shop", role: "ceo", state: state, unit: "u", account: "a", at: t0)
    }

    static func seed(_ store: Store, _ ids: [String], _ state: RunState = .running) throws {
        try store.write { tx in
            for id in ids {
                try tx.insert(Engine.Execution(id: id, origin: "auto", status: "ready", spec: StoreChild.spec(id), createdAt: t0, updatedAt: t0))
                try tx.insert(run(id, state))
            }
        }
    }

    /// Every row type once, every field with something in it.
    static func everything() -> [any EngineRow] {
        let json = Engine.JSON.object(["b": .array([.number(1), .null, .bool(true)]), "a": .string("x")])
        let at = Date(timeIntervalSince1970: 1_800_000_000.123)
        var execution = Engine.Execution(id: "e", item: "i", project: "shop", role: "ceo", origin: "auto", status: "ready", reason: "r",
                                         waitingOn: ["q"], spec: StoreChild.spec("e"), rotatedFrom: "s", instructionsAtStart: "f", createdAt: at, updatedAt: at)
        execution.version = 3
        var first = Engine.Run(execution: "e", n: 1, project: "shop", role: "ceo", state: .running, lane: .maxTurns, attempt: 2, notBefore: at, unit: "u", account: "a", at: at)
        first.invocation = "inv"; first.pid = 12; first.pgid = 13; first.processStart = "99"; first.bootId = "b"; first.workStarted = false
        first.stopRequestedAt = at; first.stopBy = "person"; first.stopSource = "phone"; first.stopReason = "why"
        first.errorCode = "c"; first.errorFamily = "f"; first.cause = "k"; first.liveness = "l"; first.outcome = .cantTell
        first.failure = TaskFailure(category: .quotaExhausted, detail: "d", resetsAt: at)
        first.sessionBefore = "s0"; first.session = "s1"; first.sessionDecision = "keep"; first.tokens = TaskTokens(input: 1, cacheWrite: 2, cacheRead: 3, output: 4, calls: 5)
        first.costUsd = 0.25; first.items = ["i1", "i2"]; first.detail = "d"
        first.queuedAt = at; first.launchedAt = at; first.startedAt = at; first.lastOutputAt = at; first.endedAt = at
        var second = first
        second.id = "e#2"; second.n = 2; second.predecessor = "e#1"
        var wake = Engine.Wake(id: "w", project: "shop", role: "ceo", source: .onDemand, reason: "r", item: "i", payload: json, actorKind: "person", actor: "you", idempotencyKey: "k", at: at)
        wake.holdReason = "stop"; wake.holdUntil = at; wake.run = "e#1"; wake.into = "w"; wake.error = "e"; wake.claimedAt = at; wake.endedAt = at
        var work = Engine.Work(item: "i", project: "shop", role: "ceo", at: at)
        work.run = "e#1"; work.lockedAt = at
        var role = Engine.Role(project: "shop", role: "ceo", state: .paused, at: at)
        role.holds = [.manual, .budget]; role.pauseReason = .manual; role.error = "e"; role.pausedAt = at
        var operation = Engine.RoleOperation(id: "o", resumeState: .verifying)
        operation.hostComplete = true; operation.completedSteps = ["a"]; operation.attempts = 1; operation.leaseOwner = "me"; operation.leaseUntil = at
        operation.retryAt = at; operation.retryRequired = true; operation.verificationFailures = 2; operation.waitingForSignal = true
        operation.recheckRequested = false; operation.pauseCause = [.budget]
        role.operation = operation
        var delivery = Engine.AnswerDelivery(id: "d", item: "i", kind: .answer, subject: "1", correlation: "c", payloadSha256: "h", at: at)
        delivery.mode = .wakeFallback; delivery.leaseOwner = "me"; delivery.leaseUntil = at; delivery.lastAttemptAt = at; delivery.targetSession = "s"
        delivery.targetRun = "e#1"; delivery.sourceRun = "e#1"; delivery.wake = "w"; delivery.errorCode = "x"; delivery.acknowledgedAt = at
        var request = Engine.Request(item: "i", project: "shop", kind: .suggestTasks, payload: json, resolver: "person", sourceRun: "e#1", idempotencyKey: "k", at: at)
        request.result = json; request.addressee = "ceo"; request.sourceComment = "c"; request.resolvedBy = "you"; request.resolvedAt = at
        var product = Engine.Product(id: "p", item: "i", project: "shop", type: .pullRequest, provider: "github", externalId: "12", title: "t", url: "https://example.com", run: "e#1", at: at)
        product.summary = "s"; product.isPrimary = true; product.metadata = json
        var cost = Engine.CostEvent(id: "c0", idempotencyKey: "k0", receiptHash: "h", account: "a", provider: "p", biller: "b", billing: .meteredApi,
                                    state: .unpriced, model: "m", tokens: TaskTokens(input: 1, cacheWrite: 2, cacheRead: 3, output: 4), microUsd: nil,
                                    source: "run", occurredAt: at, createdAt: at)
        let before = cost
        cost.id = "c"; cost.idempotencyKey = "k"; cost.supersedes = "c0"; cost.state = .reported; cost.microUsd = 0
        cost.run = "e#1"; cost.execution = "e"; cost.item = "i"; cost.project = "shop"; cost.role = "ceo"; cost.goal = "g"; cost.providerRequest = "q"
        var routine = Engine.Routine(id: "r", project: "shop", title: "t", role: "ceo", createdBy: "you", at: at)
        routine.description = "d"; routine.goal = "g"; routine.parent = "p"; routine.variables = json; routine.lastTriggeredAt = at; routine.lastEnqueuedAt = at
        var trigger = Engine.RoutineTrigger(id: "t", routine: "r", kind: .schedule, cron: "0 9 * * *", timezone: "Europe/Rome", nextAt: at, at: at)
        trigger.label = "l"; trigger.lastFiredAt = at; trigger.lastResult = "ok"
        var fired = Engine.RoutineRun(id: "rr", routine: "r", trigger: "t", dueAt: at, idempotencyKey: "k", at: at)
        fired.payload = json; fired.item = "i"; fired.into = "rr"; fired.error = "e"; fired.endedAt = at
        return [execution, first, second,
                Engine.RunEvent(run: "e#1", seq: 1, at: at, kind: "run.state", sourceEvent: "s", by: "me", payload: json),
                Engine.RunLog(run: "e#1", path: "task-logs/e-1.ndjson", bytes: 1, records: 1, sha256: "h", startedAt: at, finalizedAt: at),
                Engine.Session(scope: "shop/ceo", adapter: "claude", session: "s", params: json, run: "e#1", error: "e", updatedAt: at),
                wake, work, role, delivery, request, product, before, cost, routine, trigger, fired]
    }

    static func roundTrip<R: EngineRow>(_ t: Assertions, _ row: R, _ store: Store) throws {
        try store.write { try $0.save(row) }
        let values = try EngineRowCodec.values(row)
        let back = try store.read { try $0.get(R.self, key: R.key.map { values[$0] ?? .null }) }
        t.expect(back == row, "\(R.table): \(String(describing: back)) is not \(row)")
        let columns = Set(try store.read { try $0.columns(R.table) })
        t.expectEqual(columns, Set(Mirror(reflecting: row).children.compactMap(\.label)), "\(R.table): a column for each property, and no other")
        t.expect(Set(R.columns.keys).isSubset(of: columns) && Set(R.key).isSubset(of: columns), "\(R.table): its kinds name its columns")
    }

    static let suite = TestSuite("lampd: the engine's store", [

        TestCase("made with the account's own permissions, WAL, every commit synced, foreign keys on; opened again the same") { t in
            with(t) { p in
                let store = try Store.open(p)
                func pragma(_ name: String) throws -> String { "\(try store.read { try $0.query("PRAGMA \(name)") }.first?.values.first ?? .null)" }
                t.expectEqual(try pragma("journal_mode"), "text(\"wal\")", "journal")
                t.expectEqual(try pragma("synchronous"), "int(2)", "FULL: the WAL is synced before a commit is told")
                t.expectEqual(try pragma("foreign_keys"), "int(1)", "foreign keys")
                for name in ["engine.db", "engine.db-wal", "engine.db-shm"] {
                    let mode = (try FileManager.default.attributesOfItem(atPath: p.stateDirectory + "/" + name))[.posixPermissions] as? Int
                    t.expectEqual(mode, 0o600, name)
                }
                t.expectEqual(try store.appliedSteps(), StoreMigrations.all.map(\.number), "every step")
                try store.check()
                try seed(store, ["a"])
                t.expect(try Store.open(p).read { try $0.get(Engine.Run.self, "a#1") } != nil, "opened again, the row is there")
                t.expect(!FileManager.default.fileExists(atPath: Store.backups(p)), "a new store is copied nowhere")
            }
        },

        TestCase("the Swift types and the tables agree: every row goes in and comes out the same, a column for each property") { t in
            with(t) { p in
                let store = try Store.open(p)
                let rows = everything()
                for row in rows { try roundTrip(t, row, store) }
                t.expectEqual(Set(rows.map { type(of: $0).table }).count, 15, "fifteen tables of the contract")
            }
        },

        TestCase("dates: milliseconds, always the same width, read with and without a fraction") { t in
            for ms in [0, 1, 999, 1_800_000_000_123, 951_782_400_000, 4_102_444_799_999] as [Int64] {
                let date = Date(timeIntervalSince1970: Double(ms) / 1000)
                let text = EngineRowCodec.stamp(date)
                t.expectEqual(text.count, 24, text)
                t.expectEqual(EngineRowCodec.date(text).map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) }, ms, text)
            }
            t.expectEqual(EngineRowCodec.stamp(Date(timeIntervalSince1970: 951_782_400)), "2000-02-29T00:00:00.000Z", "a leap day")
            t.expectEqual(EngineRowCodec.date("2027-01-15T08:00:00Z"), ISO8601DateFormatter().date(from: "2027-01-15T08:00:00Z"), "no fraction")
            t.expectEqual(EngineRowCodec.stamp(ISO8601DateFormatter().date(from: "2027-01-15T08:00:00Z") ?? t0), "2027-01-15T08:00:00.000Z", "as Foundation reads it")
            t.expect(EngineRowCodec.date("yesterday") == nil && EngineRowCodec.date("") == nil, "not dates")
        },

        TestCase("a store written by a newer lampd, an edited step, another's file and a broken one are not opened, and nothing is written") { t in
            with(t) { p in
                try seed(try Store.open(p, migrations: StoreMigrations.all + later), ["a"])
                let newer = error { _ = try Store.open(p) }
                t.expect(newer == .newer(unknown: [990, 991], path: Store.file(p)), "\(String(describing: newer))")
                t.expect(EngineHealth.refusal(p)?.contains("newer lampd") == true, "the engine says why")
                // And what uses it: no task is started, no wake let go; what is shown comes from the files.
                let ledger = TaskLedger(paths: p)
                t.expect(error { try ledger.write(tasks: [StoreChild.task("x")]) } != nil, "a change is refused")
                t.expect(ledger.snapshot().tasks["x"] == nil, "and not kept")
                t.expect(!EngineHealth.doctor(p).filter { $0.verdict == .red }.isEmpty, "doctor is red")
                let started = EngineHealth.start(p, executor: true)
                t.expect(started.problem?.contains("newer lampd") == true, "the service's start says it, and goes on")
                // Any lane's step, its words changed by one space.
                let edited = StoreMigrations.all.map { $0.number == steps.last ? StoreMigration($0.number, $0.name, $0.sql + " ") : $0 }
                t.expect(error { _ = try Store.open(p, migrations: edited + later) }.map { "\($0)".contains("other words") } == true, "an edited step")
            }
            with(t) { p in
                let other = try SQLiteConnection(path: Store.file(p), create: true)
                try other.script("CREATE TABLE notes (x TEXT)")
                t.expect(error { _ = try Store.open(p) } == .foreign(Store.file(p)), "another's file")
                t.expectEqual(try other.run("PRAGMA journal_mode").first?.values.first, .text("delete"), "left as it was")
            }
            with(t) { p in
                do { try seed(try Store.open(p), (0..<400).map { "a\($0)" }) }
                var bytes = try Data(contentsOf: URL(fileURLWithPath: Store.file(p)))
                t.expect(bytes.count > 400_000, "its pages are in the file: \(bytes.count)")
                // Rows only, the last written: opening the store does not come near them.
                for i in stride(from: bytes.count - 20 * 4096, to: bytes.count, by: 4096) { bytes.replaceSubrange((i + 100)..<(i + 700), with: Data(repeating: 0xA5, count: 600)) }
                try bytes.write(to: URL(fileURLWithPath: Store.file(p)))
                let started = EngineHealth.start(p, executor: true)
                t.expect(started.problem?.contains("damaged") == true, "a broken file: \(started)")
                t.expect(EngineHealth.refusal(p) == nil, "which opening alone does not see: it is read whole at the start")
                t.expectEqual(try Data(contentsOf: URL(fileURLWithPath: Store.file(p))), bytes, "nothing is repaired by itself")
            }
            with(t) { p in
                let q = home()
                defer { try? FileManager.default.removeItem(atPath: q.home) }
                try seed(try Store.open(q), ["a"])
                try FileManager.default.createSymbolicLink(atPath: Store.file(p), withDestinationPath: Store.file(q))
                t.expect(error { _ = try Store.open(p) } == .foreign(Store.file(p)), "a link to another's")
                try FileManager.default.removeItem(atPath: Store.file(p))
                let behind = p.home + "/behind"
                try FileManager.default.createSymbolicLink(atPath: behind, withDestinationPath: q.home)
                t.expect(try Store.open(StoreChild.paths(behind)).read { try $0.get(Engine.Run.self, "a#1") } != nil, "a home behind a link is the home")
            }
            with(t) { p in
                try Data("this is not a database, and it is longer than a header is, so that it is read".utf8).write(to: URL(fileURLWithPath: Store.file(p)))
                if case .damaged? = error({ _ = try Store.open(p) }) {} else { t.fail("not a database") }
            }
        },

        TestCase("a step is applied after a copy of the store, once, and a step refused leaves the store as it was") { t in
            with(t) { p in
                try seed(try Store.open(p), ["a"])
                let store = try Store.open(p, migrations: StoreMigrations.all + later)
                t.expectEqual(try store.appliedSteps(), steps + [990, 991], "both")
                let copies = try FileManager.default.contentsOfDirectory(atPath: Store.backups(p))
                t.expect(copies.count == 1 && copies[0].hasSuffix("-before-990.db"), "\(copies)")
                let copy = try SQLiteConnection(path: Store.backups(p) + "/" + copies[0], create: false)
                t.expectEqual(try copy.run("SELECT number FROM migrations").compactMap { $0["number"]?.int }.sorted(), steps, "as it was")
                t.expectEqual(try copy.run("SELECT id FROM runs").compactMap { $0["id"]?.text }, ["a#1"], "with its rows")
                _ = try Store.open(p, migrations: StoreMigrations.all + later)
                t.expectEqual(try FileManager.default.contentsOfDirectory(atPath: Store.backups(p)).filter { $0.hasSuffix(".db") }.count, 1, "opened again, nothing is applied")
                // A step of another lane's, with a lower number, coming after: applied, gaps and all.
                let late = StoreMigration(free, "late", "CREATE TABLE late (id TEXT PRIMARY KEY NOT NULL) STRICT;")
                t.expectEqual(try Store.open(p, migrations: StoreMigrations.all + [late] + later).appliedSteps(), (steps + [free, 990, 991]).sorted(), "a lower number, later")
                let wrong = StoreMigration(995, "wrong", "CREATE TABLE half (id TEXT); INSERT INTO nowhere VALUES (1);")
                t.expect(error { _ = try Store.open(p, migrations: StoreMigrations.all + [late] + later + [wrong]) } != nil, "refused")
                let after = try Store.open(p, migrations: StoreMigrations.all + [late] + later)
                t.expect(try after.read { try $0.query("SELECT 1 FROM sqlite_schema WHERE name = 'half'") }.isEmpty, "none of it stays")
                try after.check()
            }
        },

        TestCase("what doctor looks at it changes nothing: a step still to apply is said, and left") { t in
            with(t) { p in
                try seed(try Store.open(p, migrations: []), [])
                t.expectEqual(EngineHealth.doctor(p).map(\.verdict), [.yellow], "waits for its steps")
                t.expect(try SQLiteConnection(path: Store.file(p), create: false).run("SELECT 1 FROM sqlite_schema").isEmpty, "none applied")
                _ = try Store.open(p)
                t.expectEqual(EngineHealth.doctor(p).map(\.verdict), [.green], "applied, whole")
            }
            with(t) { p in
                t.expectEqual(EngineHealth.doctor(p).map(\.verdict), [.green], "none yet")
                t.expect(EngineHealth.start(p, executor: false).said == nil && !Store.exists(p), "and none made with the executor off")
            }
        },

        TestCase("a write is one or nothing; a reference to nothing, a key used twice, an event changed are refused by the file itself") { t in
            with(t) { p in
                let store = try Store.open(p)
                try seed(store, ["a"])
                t.expect(error { try store.write { tx in
                    try tx.insert(Engine.Execution(id: "b", origin: "auto", status: "ready", spec: StoreChild.spec("b"), createdAt: t0, updatedAt: t0))
                    try tx.insert(run("nobody", .running))
                } } != nil, "a run of no execution")
                t.expect(try store.read { try $0.get(Engine.Execution.self, "b") } == nil, "undone with it")
                try store.write { _ = try $0.note(run: "a#1", kind: .usage, sourceEvent: "s1", by: "t") }
                for sql in ["UPDATE runEvents SET by = 'x'", "DELETE FROM runEvents"] {
                    t.expect(error { try store.write { try $0.query(sql) } } != nil, sql)
                }
                t.expectEqual(try store.write { try $0.note(run: "a#1", kind: .usage, sourceEvent: "s1", by: "t") }, false, "the same event from its source, once")
                t.expectEqual(try store.write { try $0.note(run: "a#1", kind: .log, by: "t") }, true, "another")
                t.expectEqual(try store.read { try $0.all(Engine.RunEvent.self, order: "seq") }.map(\.seq), [1, 2], "no gap")
            }
        },

        TestCase("the first with a key wins: the same again is no harm, another thing under it is told and not written") { t in
            with(t) { p in
                let store = try Store.open(p)
                func cost(_ id: String, _ hash: String) -> Engine.CostEvent {
                    Engine.CostEvent(id: id, idempotencyKey: "run:a#1:m", receiptHash: hash, account: "a", provider: "p", biller: "b", billing: .unknown,
                                     state: .reported, model: "m", tokens: .init(input: 1), microUsd: 5, source: "run", occurredAt: t0, createdAt: t0)
                }
                func put(_ c: Engine.CostEvent) throws -> InsertOutcome<Engine.CostEvent> {
                    try store.write { try $0.insertOnce(c, unique: ["idempotencyKey"], same: ["receiptHash"]) }
                }
                t.expect(try put(cost("c1", "h1")) == .inserted, "first")
                if case .same(let known) = try put(cost("c2", "h1")) { t.expectEqual(known.id, "c1", "the first") } else { t.fail("the same again") }
                if case .conflict = try put(cost("c3", "h2")) {} else { t.fail("another under the key") }
                t.expectEqual(try store.read { try $0.all(Engine.CostEvent.self) }.map(\.id), ["c1"], "one")
                for sql in ["UPDATE costEvents SET microUsd = 1", "DELETE FROM costEvents", "INSERT OR REPLACE INTO costEvents SELECT * FROM costEvents"] {
                    t.expect(error { try store.write { try $0.query(sql) } } != nil, sql)
                }
                // A wake's key is free again once the wake was skipped, and only then.
                func wake(_ id: String) -> Engine.Wake {
                    Engine.Wake(id: id, project: "shop", role: "ceo", source: .automation, reason: "r", actorKind: "lampd", actor: "t", idempotencyKey: "k", at: t0)
                }
                try store.write { try $0.insert(wake("w1")) }
                t.expect(error { try store.write { try $0.insert(wake("w2")) } } != nil, "two open wakes, one key")
                _ = try store.write { try $0.move(Engine.Wake.self, "w1", seen: .requested, event: .skip, by: "t") }
                try store.write { try $0.insert(wake("w3")) }
            }
        },

        TestCase("compare-and-set: a state seen too long ago loses, its loss is kept, and what the contract refuses is refused") { t in
            with(t) { p in
                let store = try Store.open(p)
                try seed(store, ["a"])
                let won = try store.write { try $0.move(Engine.Run.self, "a#1", seen: .running, event: .stop, by: "stop") { $0.stopBy = "person" } }
                t.expect(won.won?.state == .stopping && won.won?.version == 2 && won.won?.stopBy == "person", "\(won)")
                if case .lost(let found) = try store.write({ try $0.move(Engine.Run.self, "a#1", seen: .running, event: .exited, by: "exec") }) {
                    t.expectEqual(found?.state, .stopping, "told what it is")
                } else { t.fail("the second lost") }
                if case .refused(_, let why) = try store.write({ try $0.move(Engine.Run.self, "a#1", seen: .stopping, event: .claim, by: "exec") }) {
                    t.expect(why.contains("does not take claim"), why)
                } else { t.fail("refused by the contract") }
                if case .same = try store.write({ try $0.move(Engine.Run.self, "a#1", seen: .stopping, event: .stop, by: "stop") }) {} else { t.fail("a second Stop") }
                if case .lost(let found) = try store.write({ try $0.move(Engine.Run.self, "gone", seen: .running, event: .stop, by: "stop") }) { t.expect(found == nil, "no row") } else { t.fail("no row") }
                if case .lost = try store.write({ try $0.move(Engine.Run.self, "a#1", seen: .stopping, version: 1, event: .exited, by: "exec") }) {} else { t.fail("an older version of the same state") }
                let losses = try store.read { try $0.query("SELECT rowKey, expected, found, wanted, by FROM casLosses ORDER BY id") }
                t.expectEqual(losses.map { "\($0["rowKey"]?.text ?? "") \($0["expected"]?.text ?? "") \($0["found"]?.text ?? "-") \($0["wanted"]?.text ?? "") \($0["by"]?.text ?? "")" },
                              ["a#1 running stopping@2 exited exec", "gone running - stop stop", "a#1 stopping@1 stopping@2 exited exec"], "the losses")
                let events = try store.read { try $0.all(Engine.RunEvent.self, where: "run = ?", [.text("a#1")], order: "seq") }
                t.expectEqual(events.map(\.kind), ["run.state", "run.cas_lost", "run.cas_lost"], "in the run's own events")
                // A role's command and a column of a lane's own, the same way.
                try store.write { tx in
                    try tx.insert(Engine.Role(project: "shop", role: "ceo", state: .resuming, at: t0))
                    try tx.insert(Engine.Work(item: "i", project: "shop", at: t0))
                }
                let role = try store.write { try $0.move(role: "shop/ceo", seen: .resuming, command: .complete, resumeState: .verifying, by: "worker") }
                t.expectEqual(role.won?.state, .verifying, "the role")
                t.expect(try store.write { try $0.claim(Engine.Work.self, "i", column: "run", seen: .null, set: ["run": .text("a#1")], by: "dispatcher") }, "the item taken")
                t.expect(try !store.write { try $0.claim(Engine.Work.self, "i", column: "run", seen: .null, set: ["run": .text("a#1")], by: "another") }, "and not taken twice")
                t.expectEqual(try store.read { try $0.query("SELECT count(*) AS n FROM casLosses") }.first?["n"]?.int, 4, "that loss too")
            }
        },

        TestCase("the end of a run is one transaction: all of it, or none; the one that lost writes its loss and nothing else") { t in
            with(t) { p in
                let store = try Store.open(p)
                try seed(store, ["a"], .settling)
                try store.write { tx in
                    var w1 = Engine.Wake(id: "w1", project: "shop", role: "ceo", source: .automation, reason: "r", actorKind: "lampd", actor: "t", at: t0)
                    w1.state = .claimed; w1.run = "a#1"
                    var w2 = w1
                    w2.id = "w2"
                    try tx.insert(w1); try tx.insert(w2)
                    var work = Engine.Work(item: "i", project: "shop", role: "ceo", state: .inProgress, at: t0)
                    work.run = "a#1"
                    try tx.insert(work)
                    var d = Engine.AnswerDelivery(id: "d", item: "i", kind: .answer, subject: "1", correlation: "c", payloadSha256: "h", at: t0)
                    d.state = .fallbackQueued
                    try tx.insert(d)
                }
                func cost(_ hash: String) -> Engine.CostEvent {
                    Engine.CostEvent(id: "c", idempotencyKey: "k", receiptHash: hash, account: "a", provider: "p", biller: "b", billing: .subscriptionIncluded,
                                     state: .reported, model: "m", tokens: .init(output: 9), microUsd: 0, source: "run", occurredAt: t0, createdAt: t0)
                }
                var end = RunEnd(run: "a#1", event: .fail, by: "exec")
                end.delivered = ["w1"]; end.returned = ["w2"]; end.answers = [("d", .fallbackQueued, .wakeReturned)]; end.costs = [cost("h1")]
                end.products = [Engine.Product(id: "p", item: "i", project: "shop", type: .commit, provider: "git", externalId: "abc", title: "t", run: "a#1", at: t0)]
                end.releases = ("i", .block)
                var next = Engine.Run(execution: "a", n: 2, project: "shop", role: "ceo", state: .scheduled, lane: .transient, predecessor: "a#1", unit: "u", account: "a", at: t0)
                next.notBefore = t0.addingTimeInterval(30)
                end.successor = next
                end.session = Engine.Session(scope: "shop/ceo", adapter: "claude", session: "s", run: "a#1", updatedAt: t0)
                end.registro = [RegistroEvent(at: t0, .freeMessage(session: "told"))]
                // One part that cannot be written: none is.
                var wrong = end
                wrong.costs = [cost("h1"), cost("h2")]
                t.expect(error { _ = try store.end(wrong) } != nil, "a part refused")
                try store.read { tx in
                    t.expectEqual(try tx.get(Engine.Run.self, "a#1")?.state, .settling, "the run is where it was")
                    t.expect(try tx.get(Engine.Run.self, "a#2") == nil && tx.all(Engine.CostEvent.self).isEmpty && tx.all(Engine.Session.self).isEmpty, "nothing of it")
                    t.expectEqual(try tx.all(Engine.Wake.self, order: "id").map(\.state), [.claimed, .claimed], "the wakes")
                }
                t.expectEqual(try store.waiting(), 0, "nothing posted")
                let out = try store.end(end) { $0.errorCode = "upstream_busy"; $0.sessionDecision = "keep" }
                t.expect(out.won?.state == .failed && out.won?.errorCode == "upstream_busy" && out.won?.endedAt != nil, "\(out)")
                try store.read { tx in
                    let wakes = try tx.all(Engine.Wake.self, order: "id")
                    t.expectEqual(wakes.map(\.state), [.delivered, .queued], "read by the run, and given back to the next")
                    t.expectEqual(wakes.map(\.run), ["a#1", "a#2"], "on the successor")
                    t.expectEqual(try tx.get(Engine.AnswerDelivery.self, "d")?.state, .pending, "the answer waits again")
                    let work = try tx.get(Engine.Work.self, "i")
                    t.expect(work?.state == .blocked && work?.run == nil, "the item is let go")
                    t.expect(try tx.get(Engine.Run.self, "a#2")?.lane == .transient && tx.get(Engine.Product.self, "p") != nil && tx.all(Engine.CostEvent.self).count == 1
                             && tx.get(Engine.Session.self, "shop/ceo")?.session == "s", "the rest")
                }
                t.expectEqual(lines(p, .registro).count, 1, "the Registro is told")
                t.expect(lines(p, .taskRuns).contains { $0.contains(#""phase":"finished""#) } && !lines(p, .taskRuns).contains { $0.contains(#""run":2"#) },
                         "the older file too, without the run that has not been launched")
                // The other end, later: it lost.
                var late = RunEnd(run: "a#1", event: .succeed, by: "sweep")
                late.registro = [RegistroEvent(at: t0, .freeMessage(session: "twice"))]
                if case .lost(let found) = try store.end(late) { t.expectEqual(found?.state, .failed, "told") } else { t.fail("the second end lost") }
                t.expectEqual(lines(p, .registro).count, 1, "and said nothing")
                t.expectEqual(try store.waiting(), 0, "and left nothing to be said")
                t.expectEqual(try store.read { try $0.query("SELECT wanted, by FROM casLosses") }.compactMap { $0["by"]?.text }, ["sweep"], "its loss is kept")
            }
        },
    ])
}
