import Foundation
import LampBoardCore
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Which session the next run takes up, and why it begins a fresh one (E-S1, S2, S3, S6, S7,
/// S11): read from the store in the transaction that asks, said in the run's events.
struct SessionChoice: Equatable {
    var session: String?
    /// The conversation it leaves, told to the fresh one once.
    var left: String?
    /// Why it is fresh; nil when it goes on, or there was none.
    var why: String?
}

extension TaskExecutor {

    /// Where a run is placed, said by a check in the place of lane D's rows.
    nonisolated(unsafe) package static var folderOf: ((StoreTransaction, Engine.Run) throws -> String?)?

    /// What a run is begun with, part by part, read from the folder and the spec.
    static func parts(_ spec: TaskSpec, role: String?) -> [SessionFingerprint.Part: String] {
        func file(_ path: String) -> Engine.JSON {
            guard let data = FileManager.default.contents(atPath: spec.folder + "/" + path), data.count <= 1 << 20 else { return .null }
            return (try? JSONDecoder().decode(Engine.JSON.self, from: data)) ?? .string(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        }
        func permissions(_ value: Engine.JSON) -> Engine.JSON {
            guard case .object(let fields) = value else { return .null }
            return fields["permissions"] ?? .null
        }
        let instructions = role.flatMap { RoleFiles.fingerprint(folder: spec.folder, role: $0) } ?? RegistroCollect.instructionsFingerprint(spec.folder)
        return SessionFingerprint.of([
            .adapter: .object(["kind": .string(spec.adapter.rawValue), "command": spec.command.map { .string($0) } ?? .null, "account": spec.configDir.map { .string($0) } ?? .null]),
            .model: spec.model.map { .string($0) } ?? .null,
            .effort: spec.effort.map { .string($0) } ?? .null,
            .permissions: .array([permissions(file(".claude/settings.json")), permissions(file(".claude/settings.local.json"))]),
            .instructions: instructions.map { .string($0) } ?? .null,
            .skills: .array(skills(spec.folder)),
            .connections: file(".mcp.json"),
        ])
    }

    /// The folder's own skills, by name and content: a moment of theirs is no change.
    private static func skills(_ folder: String) -> [Engine.JSON] {
        let root = folder + "/.claude/skills"
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted().prefix(200)
        return names.compactMap { name in
            guard let data = FileManager.default.contents(atPath: "\(root)/\(name)/SKILL.md"), data.count <= 1 << 18 else { return nil }
            return .object(["name": .string(name), "content": .string(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())])
        }
    }

    /// - Parameter parts: what the next run begins with; nil to ask nothing of it.
    static func choose(_ tx: StoreTransaction, _ record: TaskRecord, parts: [SessionFingerprint.Part: String]?) throws -> SessionChoice {
        let scope = Self.scope(record)
        let asked = try tx.sessionAsk(scope)
        // The person's word first: that run's conversation, or none.
        if let run = asked?.run, let resumed = try tx.resuming(run, scope: scope, adapter: record.spec.adapter.rawValue) { return SessionChoice(session: resumed) }
        guard let session = try tx.session(of: record) else { return SessionChoice(left: try tx.leftSession(of: record)) }
        let reasons = try tx.wakeReasons(of: record)
        // A look at the clock that comes with news is the news.
        let told = reasons.filter { $0 != WakeReason.timer.rawValue }
        let resets = (told.isEmpty ? reasons : told).compactMap { SessionRules.reset(reason: $0, scoped: record.item != nil) }
        if let why = SessionRules.reset(reason: nil, scoped: false, forced: asked?.fresh == true) ?? resets.last { return SessionChoice(why: why) }
        if let before = try tx.runConfig(of: session) {
            if let why = SessionRules.moved(saved: before.folder, now: try tx.runFolder(record)) { return SessionChoice(left: session, why: why) }
            if let parts, let why = SessionFingerprint.words(SessionFingerprint.changed(saved: before.parts, now: parts)) { return SessionChoice(left: session, why: why) }
        } else if SessionFingerprint.modelChanged(saved: try tx.modelOf(session), configured: record.spec.model) {
            return SessionChoice(left: session, why: SessionFingerprint.Part.model.words)
        }
        let policy = SessionRules.policy(adapter: record.spec.adapter.rawValue, try tx.sessionPolicy(project: record.team?.project, role: record.team?.role))
        if let why = SessionRules.rotate(try tx.use(of: session), policy) { return SessionChoice(left: session, why: why) }
        return SessionChoice(session: session)
    }

    /// What the run begins with, kept; and why its session is fresh, in its own events.
    static func began(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord, parts: [SessionFingerprint.Part: String]) throws {
        let choice = try choose(tx, record, parts: parts)
        let wire = Engine.JSON.object(Dictionary(uniqueKeysWithValues: parts.map { ($0.key.rawValue, .string($0.value)) }))
        try tx.query("INSERT INTO runConfigs (run, adapter, folder, parts) VALUES (?, ?, ?, ?) ON CONFLICT (run) DO NOTHING",
                     [.text(run.id), .text(record.spec.adapter.rawValue), .text(try tx.runFolder(record, run: run)), .text(SessionFingerprint.text(wire))])
        if let why = choice.why {
            var payload: [String: Engine.JSON] = ["why": .string(why)]
            if let left = choice.left { payload["left"] = .string(left) }
            try tx.note(run: run.id, kind: "work.session", sourceEvent: "session", by: "exec", payload: .object(payload))
        }
        try tx.query("DELETE FROM sessionAsks WHERE scope = ?", [.text(scope(record))])
    }
}

extension StoreTransaction {

    /// The folder a run of it works in: where lane D placed it (a worktree, another
    /// folder), else the one its spec names. A session is of the folder it was begun in.
    func runFolder(_ record: TaskRecord, run: Engine.Run? = nil) throws -> String {
        guard let run = try run ?? openRuns(of: record.id).last else { return record.spec.folder }
        if let placed = try TaskExecutor.folderOf?(self, run) { return placed }
        guard try !query("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'folderRuns'").isEmpty else { return record.spec.folder }
        return try query("SELECT json_extract(given, '$.path') AS path FROM folderRuns WHERE run = ?", [.text(run.id)]).first?["path"]?.text ?? record.spec.folder
    }

    struct SessionAsk { var fresh: Bool; var run: String? }

    /// What the person asked of a scope's next run.
    func sessionAsk(_ scope: String) throws -> SessionAsk? {
        try query("SELECT run FROM sessionAsks WHERE scope = ?", [.text(scope)]).first.map { SessionAsk(fresh: $0["run"]?.text == nil, run: $0["run"]?.text) }
    }

    /// The session of a run chosen by the person, when it is of this scope and this agent.
    func resuming(_ id: String, scope: String, adapter: String) throws -> String? {
        guard let run = try get(Engine.Run.self, id), let execution = try get(Engine.Execution.self, run.execution), execution.spec.adapter.rawValue == adapter,
              TaskExecutor.scope(execution) == scope else { return nil }
        let kept = try get(Engine.Session.self, scope)
        let params = kept?.params.flatMap { value -> NextSession.Params? in if case .object(let fields) = value { return fields }; return nil }
        return NextSession.resuming(run: id, before: run.sessionBefore, after: run.session, kept: kept.map { (params, $0.session, $0.run) })?.displayId
    }

    /// What the next run of an execution is woken for.
    /// A retry is woken by its own reason, never one that starts afresh: it carries its first
    /// run's wakes whole, and their reason is that run's (E-T10).
    // theirs: server/src/services/heartbeat/retries.ts (wakeReason transient_failure_retry, the context not kept) at dadbc495
    func wakeReasons(of record: TaskRecord) throws -> [String] {
        guard let run = try openRuns(of: record.id).last, run.lane == nil || run.predecessor == nil else { return [] }
        return try all(Engine.Wake.self, where: "run = ? AND state IN ('queued', 'claimed')", [.text(run.id)], order: "requestedAt, rowid").map(\.reason)
    }

    /// The folder and the parts of the last run that left a session.
    func runConfig(of session: String) throws -> (folder: String, parts: [SessionFingerprint.Part: String])? {
        guard let row = try query("SELECT c.folder AS folder, c.parts AS parts FROM runConfigs c JOIN runs r ON r.id = c.run WHERE r.session = ? ORDER BY r.createdAt DESC, r.n DESC LIMIT 1", [.text(session)]).first,
              let folder = row["folder"]?.text, let text = row["parts"]?.text,
              let values = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else { return nil }
        var parts: [SessionFingerprint.Part: String] = [:]
        for (key, value) in values { if let part = SessionFingerprint.Part(rawValue: key) { parts[part] = value } }
        return (folder, parts)
    }

    /// The model the last run of a session ran with, as it said.
    func modelOf(_ session: String) throws -> String? {
        try query("SELECT id FROM runs WHERE session = ? ORDER BY createdAt DESC, n DESC LIMIT 1", [.text(session)]).first?["id"]?.text.flatMap { try evidence($0)?.model }
    }

    /// The ids a conversation went by, back from this one: an agent that hands back a new id
    /// each time it is taken up is still the same conversation (E-S7). One that keeps its id
    /// (Claude Code without --fork-session) has one, and is counted as theirs counts it.
    static let sessionChain = "WITH RECURSIVE chain(s) AS (SELECT ? UNION SELECT r.sessionBefore FROM runs r JOIN chain c ON r.session = c.s WHERE r.sessionBefore IS NOT NULL) "

    func use(of session: String) throws -> SessionRules.Use? {
        guard let row = try query(Self.sessionChain + "SELECT count(*) AS n, min(createdAt) AS first, max(createdAt) AS last FROM runs WHERE session IN (SELECT s FROM chain)", [.text(session)]).first,
              let n = row["n"]?.int, n > 0,
              let first = row["first"]?.text.flatMap(EngineRowCodec.date), let last = row["last"]?.text.flatMap(EngineRowCodec.date) else { return nil }
        let run = try all(Engine.Run.self, where: "session = ?", [.text(session)], order: "createdAt DESC, n DESC LIMIT 1").first
        // Our counters keep the cache apart, whoever wrote them.
        let input = run?.tokens.map { SessionRules.input($0.input, cached: $0.cacheRead + $0.cacheWrite, includesCached: false) }
        return .init(runs: n, input: input.flatMap { $0 > 0 ? $0 : nil }, first: first, last: last)
    }

    func sessionPolicy(project: String?, role: String?) throws -> SessionRules.Override {
        guard let project, let role, let text = try query("SELECT policy FROM sessionPolicies WHERE role = ?", [.text("\(project)/\(role)")]).first?["policy"]?.text else { return .init() }
        return (try? JSONDecoder().decode(SessionRules.Override.self, from: Data(text.utf8))) ?? .init()
    }

    /// Why a run's session is fresh, and what it left.
    func sessionWhy(_ run: String) throws -> (why: String, left: String?)? {
        guard let event = try all(Engine.RunEvent.self, where: "run = ? AND kind = 'work.session'", [.text(run)]).first, case .object(let fields)? = event.payload,
              case .string(let why)? = fields["why"] else { return nil }
        if case .string(let left)? = fields["left"] { return (why, left) }
        return (why, nil)
    }
}
