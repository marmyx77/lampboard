// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/routines.ts, `firePublicTrigger` and `recordSuppressedAutomaticRun`, at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: an answer in place of an HTTP error; a call with the switch off is written as skipped.
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

extension RoutineDesk {

    /// What a call from outside is answered.
    public struct Answer: Equatable, Sendable {
        public var status: Int
        public var body: String
        public var run: Engine.RoutineRun?

        static func no(_ status: Int, _ why: String) -> Answer { Answer(status: status, body: "{\"error\":\(RoutineDesk.json(why))}", run: nil) }
        static func said(_ status: String) -> Answer { Answer(status: 200, body: "{\"routineStarted\":false,\"status\":\(RoutineDesk.json(status))}", run: nil) }
        static func of(_ run: Engine.RoutineRun) -> Answer {
            Answer(status: 200, body: "{\"routineStarted\":\(run.state == .received),\"run\":\(RoutineDesk.json(run.id)),\"status\":\(RoutineDesk.json(run.state.rawValue))}", run: run)
        }
    }

    public enum KeyScope: String, Sendable { case trigger, routine }

    /// A call on an address: judged, written down, and a run received of it. It
    /// starts nothing: what carries runs out is asked for apart.
    /// - Parameters:
    ///   - causedBy: the engine's run that made the call, as a caller of this process knows it.
    ///   - sourceRunToken: the token of the run that made the call (`sourceRunHeader`): a run of the
    ///     routine's project that goes on is its cause; any other token is refused before work is made (T-R24).
    public func call(_ address: String, _ call: WebhookAuth.Call, scope: KeyScope = .trigger, causedBy: String? = nil, sourceRunToken: String? = nil) throws -> Answer {
        guard RoutineKeys.isAddress(address), let id = try store.read({ try $0.query("SELECT \"trigger\" AS t FROM routineTriggerDetails WHERE publicId = ?", [.text(address)]).first?["t"]?.text }),
              let t = try trigger(id), t.kind == .webhook, let routine = try routine(t.routine) else { return .no(404, "Routine trigger not found") }
        let d = try detail(trigger: id)
        guard d.archivedAt == nil else { return .no(404, "Routine trigger not found") }
        guard routine.state != .archived else { return .no(409, "Routine is archived") }
        guard t.enabled, d.testing || routine.state == .active, let mode = d.mode else { return .no(409, "Routine trigger is not active") }
        let at = now()
        let delivery: WebhookAuth.Delivery
        do {
            let key = mode == .none ? "" : RoutineKeys(paths: paths).read(id)
            guard let key else { throw WebhookAuth.Refusal.unauthorized }
            delivery = try WebhookAuth.accept(mode, secret: key, publicID: address, trigger: id, window: d.replayWindow ?? WebhookAuth.window, call, now: at)
            if delivery.refusesReplay, scope == .routine { throw WebhookAuth.Refusal.bad("Timestamped HMAC replay protection uses trigger-scoped receipts") }
            if let key = delivery.key, key.isEmpty || key.utf8.count > 512 { throw WebhookAuth.Refusal.bad("a key is one to five hundred letters") }
        } catch let refusal as WebhookAuth.Refusal {
            try store.write { try record($0, id, .rejected, at, why: refusal.description) }
            return .no(refusal.status, refusal.description)
        }
        if delivery.ignored { return .said("ignored") }
        let isTest = try d.testing || tested(id, delivery.key)
        if isTest { return try test(id, delivery, at) }
        // What the body says of who caused it is the sender's word, and not read (theirs: provenance is the token's alone).
        switch creationRun(sourceRunToken, routine: routine) {
        case .failure(let refusal):
            try store.write { try record($0, id, .rejected, at, why: "its run token: \(refusal.description)") }
            return .no(refusal.status, refusal.description)
        case .success(let run):
            return try receive(routine, t, delivery, scope, run ?? causedBy, at)
        }
    }

    /// The last call there was: in test the real one is carried along.
    private func record(_ tx: StoreTransaction, _ trigger: String, _ status: WebhookDelivery.Status, _ at: Date, why: String? = nil, payload: Engine.JSON? = nil) throws {
        var d = try Self.detail(tx, trigger: trigger)
        d.lastDelivery = WebhookDelivery.next(status, testing: d.testing, after: d.lastDelivery, at: at)
        try Self.put(tx, trigger: trigger, d)
        // A real call is its run; a refused one and a test have no other line.
        guard status == .rejected || d.testing else { return }
        let word: RoutineHistory.Word = status == .rejected ? .refused : .test
        _ = try tx.query("INSERT INTO routineCalls (\"trigger\", word, why, payload, at) VALUES (?, ?, ?, ?, ?)",
                         [.text(trigger), .text(word.rawValue), Self.text(why), Self.text(payload.map { String(Self.json($0).prefix(WebhookAuth.longest)) }), .text(EngineRowCodec.stamp(at))])
        _ = try tx.query("DELETE FROM routineCalls WHERE \"trigger\" = ? AND id NOT IN (SELECT id FROM routineCalls WHERE \"trigger\" = ? ORDER BY id DESC LIMIT 200)", [.text(trigger), .text(trigger)])
    }

    /// A call that made no run: refused, or a test.
    public struct Heard: Equatable, Sendable {
        public var word: RoutineHistory.Word
        public var why: String?
        public var payload: Engine.JSON?
        public var at: Date
    }

    /// The last of them, newest first.
    public func heard(_ trigger: String, limit: Int = 50) throws -> [Heard] {
        try store.read { tx in
            try tx.query("SELECT * FROM routineCalls WHERE \"trigger\" = ? ORDER BY id DESC LIMIT ?", [.text(trigger), .int(Int64(limit))]).compactMap { row in
                guard let word = row["word"]?.text.flatMap(RoutineHistory.Word.init), let at = Self.date(row["at"]) else { return nil }
                return Heard(word: word, why: row["why"]?.text, payload: row["payload"]?.text.flatMap { try? JSONDecoder().decode(Engine.JSON.self, from: Data($0.utf8)) }, at: at)
            }
        }
    }

    private static func hash(_ key: String) -> String { CatalogInventory.sha256(Data(key.utf8)) }

    /// A call that came while it was in test stays a test, whenever it comes again.
    private func tested(_ trigger: String, _ key: String?) throws -> Bool {
        guard let key else { return false }
        return try store.read { try !$0.query("SELECT 1 FROM routineTestReceipts WHERE \"trigger\" = ? AND keyHash = ?", [.text(trigger), .text(Self.hash(key))]).isEmpty }
    }

    private func test(_ trigger: String, _ delivery: WebhookAuth.Delivery, _ at: Date) throws -> Answer {
        try store.write { tx in
            guard try Self.detail(tx, trigger: trigger).testing else { return }
            if let key = delivery.key {
                _ = try tx.query("INSERT OR IGNORE INTO routineTestReceipts (\"trigger\", keyHash, createdAt) VALUES (?, ?, ?)", [.text(trigger), .text(Self.hash(key)), .text(EngineRowCodec.stamp(at))])
            }
            try record(tx, trigger, .received, at, payload: delivery.payload)
        }
        return .said("test_received")
    }

    private func receive(_ routine: Engine.Routine, _ t: Engine.RoutineTrigger, _ delivery: WebhookAuth.Delivery, _ scope: KeyScope, _ causedBy: String?, _ at: Date) throws -> Answer {
        var given: [String: RoutineValue] = [:]
        if case .object(let o)? = delivery.payload, case .object(let said)? = o["variables"] {
            for (name, v) in said {
                switch v {
                case .string(let s): given[name] = .text(s)
                case .number(let n): given[name] = .number(n)
                case .bool(let b): given[name] = .bool(b)
                default: continue
                }
            }
        }
        var run = Engine.RoutineRun(id: RoutineID.make("run"), routine: routine.id, trigger: t.id, at: at)
        let kept = delivery.key.map { (scope == .routine ? "webhook" : "webhook\n\(t.id)") + "\n" + Self.hash($0) }
        run.idempotencyKey = kept
        var fingerprint = "", why: String?
        do {
            var order = try RoutineOrder.make(routine, given: given, now: at)
            order.text = [order.text, delivery.appendix].compactMap { $0 }.joined(separator: "\n\n")
            order.payload = delivery.payload
            run.payload = order.json
            fingerprint = RoutineConcurrency.Work(project: routine.project, role: routine.role, order: order, revision: routine.revision, causedBy: causedBy).fingerprint
        } catch { why = "\(error)" }
        if try !switchState().isOn { (why, run.error) = (nil, "off") } else if RegistroSwitches(paths: paths).stopped(project: routine.project) { (why, run.error) = (nil, "stopped") }
        let made = run, suppressed = run.error, failed = why
        let detail = RunDetail(source: .webhook, fingerprint: fingerprint, revision: routine.revision, role: nil, by: "call", causedBy: causedBy)
        return try store.write { tx -> Answer in
            if let kept, let had = try tx.all(Engine.RoutineRun.self, where: "routine = ? AND idempotencyKey = ?", [.text(routine.id), .text(kept)]).first {
                return delivery.refusesReplay ? .no(409, "Webhook replay detected") : .of(had)
            }
            try tx.insert(made)
            try Self.put(tx, run: made.id, detail)
            try record(tx, t.id, .received, at)
            if suppressed != nil || failed != nil {
                _ = try tx.move(Engine.RoutineRun.self, made.id, seen: .received, event: suppressed != nil ? .skip : .fail, by: "call") { ($0.error, $0.endedAt) = (suppressed ?? failed, at) }
            }
            return .of(try tx.get(Engine.RoutineRun.self, made.id) ?? made)
        }
    }

    /// A call of the machine's own, with the key it keeps and signed as its way asks:
    /// only to one in test, and it starts nothing (R09).
    public func sendTest(_ id: String, _ body: String = "{\"test\":true}", asker: RoutineAsker) throws -> Answer {
        guard asker.isPerson else { throw Problem("only the person sends a test") }
        let d = try detail(trigger: id)
        guard d.testing, let address = d.publicId, let mode = d.mode else { throw Problem("only a call in test is sent one") }
        guard let key = mode == .none ? "" : RoutineKeys(paths: paths).read(id) else { throw Problem("its key is not there: make another") }
        var sent = WebhookAuth.Call(idempotencyKey: "test-" + RoutineKeys.random(8), body: Data(body.utf8))
        switch mode {
        case .none: break
        case .bearer: sent.authorization = "Bearer \(key)"
        case .app, .github: sent.hubSignature = "sha256=" + WebhookAuth.hmac(key, sent.body)
        case .hmac:
            let stamp = "\(Int(now().timeIntervalSince1970 * 1000))"
            (sent.timestamp, sent.signature) = (stamp, "sha256=" + WebhookAuth.hmac(key, Data("\(stamp).".utf8) + sent.body))
        case .fireflies:
            sent.body = Data("{\"event\":\"meeting.summarized\",\"meeting_id\":\"test-\(RoutineKeys.random(6))\",\"timestamp\":\(Int(now().timeIntervalSince1970 * 1000))}".utf8)
            sent.firefliesSignature = "sha256=" + WebhookAuth.hmac(key, sent.body)
        }
        return try call(address, sent)
    }

    // MARK: the switch

    public func switchState() throws -> RoutineSwitch { try store.read { try RoutineSwitch.read($0) } }

    /// On, every schedule starts from now: what passed while it was off is not missed.
    public func turn(_ on: Bool, by asker: RoutineAsker) throws {
        guard asker.isPerson else { throw Problem("only the person turns this on or off") }
        let at = now()
        try store.write { tx in
            let was = try RoutineSwitch.read(tx)
            try RoutineSwitch.set(tx, on, by: asker.name)
            guard on, !was.isOn else { return }
            for t in try tx.all(Engine.RoutineTrigger.self, where: "kind = 'schedule' AND nextAt IS NOT NULL AND nextAt <= ?", [.text(EngineRowCodec.stamp(at))]) {
                guard let cron = t.cron, let next = try? CronClock(Cron(cron), zone: t.timezone ?? "").next(after: at) else { continue }
                _ = try tx.claim(Engine.RoutineTrigger.self, t.id, column: "nextAt", seen: Self.stamp(t.nextAt), set: ["nextAt": Self.stamp(next)], by: "switch")
            }
        }
    }
}
