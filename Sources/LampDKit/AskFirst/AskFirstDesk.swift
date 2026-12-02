// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: server/src/services/tool-access.ts
// (action requests), tool-action-review.ts, tool-approval-execution.ts, tool-review-expiry.ts and
// tool-review-recovery.ts. MIT, Copyright (c) 2025 Paperclip AI. Changed: lampd runs the stored call
// itself, never through a shell, in the run's own folder; the card is one of lampd's, sealed.
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// Ask-first actions (A-I30), off unless the person turns them on (`askFirst` in the configuration).
/// A run asks, with its token, for one call; the person approves that very call on its card; lampd
/// runs it once and gives the outcome back to the run's role, in one wake for all of one run's.
public struct AskFirstDesk {

    public let paths: LampDPaths
    public var now: () -> Date = Date.init
    public var environment: [String: String] = ProcessInfo.processInfo.environment
    /// What runs a call; the tests put their own.
    public var runner: (AskFirst.Call) -> (ok: Bool, text: String) = AskFirstDesk.run

    public init(paths: LampDPaths) { self.paths = paths }

    public struct Refused: Error, CustomStringConvertible, Equatable {
        public let description: String
        init(_ why: String) { description = why }
    }

    public struct Row: Equatable, Sendable {
        public var id, task, run, project: String
        public var role: String?
        public var call: AskFirst.Call
        public var digest, signature, item: String
        public var state: AskFirst.State
        public var version: Int
        public var createdAt, expiresAt: Date
        public var decidedBy: String?
        public var result: String?
        public var deliveredAt: Date?
    }

    static let seal = "ask-first-v1"
    public static let off = "ask-first actions are off on this machine: the person turns them on (askFirst: true in lampd's config.json)"

    var store: Store { get throws { try Store.open(paths) } }

    // MARK: asked

    public enum Asked: Equatable { case pending(Row), ran(Row) }

    // theirs: server/src/services/tool-access.ts (gate a write tool with an action request) at dadbc495
    /// A run's call: refused when off, without a token of a run that goes on, of a task that is closed,
    /// or when it cannot be signed; the same call of the same task while one waits is that one.
    public func ask(_ call: AskFirst.Call, token: String?) throws -> Asked {
        guard LampDConfig.load(paths.configFile).config.askFirst else { throw Refused(Self.off) }
        if let why = call.problem { throw Refused(why) }
        guard let token, case .success(let record) = RunTokens(paths: paths).verify(token, now: now()) else {
            throw Refused("only a run asks, with its own token (\(RunToken.variable)); nothing was asked")
        }
        let at = now(), store = try store
        if let why = try store.read({ try Self.closed($0, task: record.execution) }) { throw Refused(why) }
        _ = try folder(call.cwd, task: record.execution, project: record.project)
        let id = "act-" + UUID().uuidString.lowercased().prefix(12)
        // Kept unsigned here: a run never sees lampd's key (RunMask). lampd seals it at its next look (`seal`).
        var row = Row(id: String(id), task: record.execution, run: record.run, project: record.project, role: record.role, call: call, digest: call.digest,
                      signature: "", item: "action-\(id)", state: .pending, version: 1, createdAt: at, expiresAt: at.addingTimeInterval(AskFirst.life))
        let remembered = try store.read { tx in try record.role.map { try Self.remembered(tx, project: record.project, role: $0, tool: call.tool) } ?? false }
        if remembered { row.state = .approved; row.decidedBy = "remembered" }
        let kept: Row = try store.write { tx in
            // theirs: an identical call of the same task reuses its pending request.
            if !remembered, let had = try Self.rows(tx, "task = ? AND digest = ? AND state = 'pending'", [.text(row.task), .text(row.digest)]).first { return had }
            try Self.insert(tx, row)
            return row
        }
        return remembered ? .ran(kept) : .pending(kept)
    }

    // theirs: «does not leave unsigned action requests pending when signing is unavailable» at dadbc495
    /// What runs asked since the last look, sealed by lampd with its own key and put on a card of its own;
    /// one the person said yes to for good is run now. One that cannot be signed fails, never waits unsigned.
    @discardableResult
    public func seal() throws -> [Row] {
        guard Store.exists(paths) else { return [] }
        let waiting = try store.read { try Self.rows($0, "signature = '' AND state IN ('pending', 'approved')", []) }
        var out: [Row] = []
        for var row in waiting {
            let spec = Self.spec(id: row.id, task: row.task, project: row.project, role: row.role, call: row.call)
            guard let signature = try? DecisionSigning(paths: paths, environment: environment).sign(spec) else {
                try store.write { tx in
                    _ = try Self.move(tx, row.id, from: row.state, to: .failed, set: ["result": .text("it could not be signed: lampd's key is not there; it was not asked"),
                                                                                    "endedAt": .text(EngineRowCodec.stamp(now()))])
                }
                try deliver(run: row.run)
                continue
            }
            let set = try store.write { try !$0.query("UPDATE askFirstActions SET signature = ? WHERE id = ? AND signature = '' RETURNING id", [.text(signature), .text(row.id)]).isEmpty }
            guard set else { continue }
            row.signature = signature
            if row.state == .approved { out.append(try execute(row.id, by: "remembered")) } else { try card(row); out.append(row) }
        }
        return out
    }

    /// What is signed: the call and whose it is, never what lampd adds later.
    static func spec(id: String, task: String, project: String, role: String?, call: AskFirst.Call) -> Engine.JSON {
        .object(["seal": .string(seal), "id": .string(id), "task": .string(task), "project": .string(project),
                 "role": role.map(Engine.JSON.string) ?? .null, "call": .string(call.canonical)])
    }

    /// The card of lampd's own: the call, redacted, and the one step that approves it.
    func card(_ row: Row) throws {
        let who = [row.project, row.role].compactMap { $0 }.joined(separator: "/")
        var item = RegistroItem(id: row.item, kind: .onlyYou, title: "Run \(row.call.tool)? · asked by \(who)", detail: AskFirst.detail(row.call, who: who, expires: row.expiresAt),
                                owner: ItemOwner(project: row.project, role: row.role), account: "-", author: "lampd",
                                source: ItemSource(text: "ask-first \(row.id)", via: ItemSource.executor), createdAt: row.createdAt,
                                identityKey: "ask-first:\(row.id)")
        item.step = "lampd action approve --id \(row.id)"
        try RegistroStore(paths: paths).append([RegistroEvent(at: row.createdAt, .created(CardProof(paths: paths, environment: environment).seal(item)))])
    }

    // MARK: the person's word

    // theirs: server/src/services/tool-action-review.ts#approveActionRequest at dadbc495
    /// The person's yes: only to one still waiting, of a task still open, whose card is still there,
    /// whose stored call still holds its seal. «Remember» is saved in the same write, or nothing is.
    public func approve(_ id: String, remember: Bool = false, by: String = "you") throws -> Row {
        let at = now(), signing = DecisionSigning(paths: paths, environment: environment)
        let state = RegistroStore(paths: paths).state()
        try store.write { tx in
            guard let row = try Self.rows(tx, "id = ?", [.text(id)]).first else { throw Refused("no action \(id)") }
            guard row.state == .pending else { throw Refused("\(id) is \(row.state.rawValue) already: a yes is given once") }
            guard !row.signature.isEmpty else { throw Refused("\(id) is not sealed yet: lampd seals it at its next look") }
            guard row.expiresAt > at else { throw Refused("\(id) waited more than an hour: it is not run") }
            if let why = try Self.closed(tx, task: row.task) { throw Refused(why) }
            guard state[row.item]?.isOpen == true else { throw Refused("\(id)'s card is closed: a newer one, or none, takes its place") }
            // theirs: a missing signing key fails closed; a stored call changed by hand is refused.
            let holds = (try? signing.verify(Self.spec(id: row.id, task: row.task, project: row.project, role: row.role, call: row.call), row.signature)) ?? false
            guard holds else { throw Refused("\(id)'s stored call does not hold its seal: it is not run") }
            guard try Self.move(tx, row.id, from: .pending, to: .approved, set: ["decidedBy": .text(by), "decidedAt": .text(EngineRowCodec.stamp(at))]) else { throw Refused("\(id) moved meanwhile") }
            if remember {
                guard let role = row.role else { throw Refused("a run with no role has nothing to remember: nothing was approved") }
                try tx.query("INSERT OR REPLACE INTO askFirstRemembered (project, role, tool, by, at) VALUES (?, ?, ?, ?, ?)",
                             [.text(row.project), .text(role), .text(row.call.tool), .text(by), .text(EngineRowCodec.stamp(at))])
            }
        }
        return try execute(id, by: by)
    }

    /// The person's no: it does not run, and the role hears it.
    public func decline(_ id: String, by: String = "you") throws -> Row {
        let at = now()
        let row: Row = try store.write { tx in
            guard let row = try Self.rows(tx, "id = ?", [.text(id)]).first else { throw Refused("no action \(id)") }
            guard row.state == .pending else { throw Refused("\(id) is \(row.state.rawValue) already") }
            guard try Self.move(tx, row.id, from: .pending, to: .declined, set: ["decidedBy": .text(by), "decidedAt": .text(EngineRowCodec.stamp(at)), "endedAt": .text(EngineRowCodec.stamp(at))]) else {
                throw Refused("\(id) moved meanwhile")
            }
            return row
        }
        try? RegistroStore(paths: paths).append([RegistroEvent(at: at, .closed(item: row.item, reason: .notNow, by: by))])
        try deliver(run: row.run)
        return try self.row(id) ?? row
    }

    // MARK: run once

    // theirs: server/src/services/tool-approval-execution.ts#executeApprovedAction at dadbc495
    /// The approved call, claimed before it runs: whoever claims it second gets the first one's result.
    func execute(_ id: String, by: String) throws -> Row {
        let at = now(), store = try store
        let claimed: Row? = try store.write { tx in
            guard let row = try Self.rows(tx, "id = ?", [.text(id)]).first, row.state == .approved else { return nil }
            if let why = try Self.closed(tx, task: row.task) {
                _ = try Self.move(tx, row.id, from: .approved, to: .failed, set: ["result": .text(why), "endedAt": .text(EngineRowCodec.stamp(at))])
                return nil
            }
            return try Self.move(tx, row.id, from: .approved, to: .executing, set: ["startedAt": .text(EngineRowCodec.stamp(at))]) ? row : nil
        }
        guard let row = claimed else {
            // Another claimed it, or it never could be: what it came to.
            guard let had = try self.row(id) else { throw Refused("no action \(id)") }
            if had.state == .failed { try finish(had) }
            return had
        }
        // Its folder asked again as the disk has it now: a link put in its place since is seen.
        var call = row.call
        do { call.cwd = try folder(row.call.cwd, task: row.task, project: row.project) } catch {
            try store.write { tx in
                _ = try Self.move(tx, row.id, from: .executing, to: .failed, set: ["result": .text("\(error): it was not run"), "endedAt": .text(EngineRowCodec.stamp(now()))])
            }
            let failed = try self.row(id) ?? row
            try finish(failed, by: by)
            return failed
        }
        let (ok, text) = runner(call)
        let kept = String(SecretRedaction.diagnostic(text).suffix(AskFirst.resultKept))
        try store.write { tx in
            _ = try Self.move(tx, row.id, from: .executing, to: ok ? .executed : .failed,
                              set: ["result": .text(kept), "endedAt": .text(EngineRowCodec.stamp(now()))])
        }
        let done = try self.row(id) ?? row
        try finish(done, by: by)
        return done
    }

    /// The card says what came of it, and the run's role is told.
    func finish(_ row: Row, by: String = "lampd") throws {
        let at = now(), registro = RegistroStore(paths: paths)
        if registro.state()[row.item]?.isOpen == true {
            let words = AskFirst.outcome(row.state, tool: row.call.tool, result: row.result)
            var events = [RegistroEvent(at: at, .ran(item: row.item, by: by, ok: row.state == .executed, detail: words))]
            if row.state != .executed { events.append(RegistroEvent(at: at, .closed(item: row.item, reason: .done, by: "lampd"))) }
            try registro.append(events)
        }
        try deliver(run: row.run)
    }

    /// Where a call may run (A-I30): a real folder inside its run's project, or its task's own folder,
    /// resolved as the disk has it now; never /proc, a device, a descriptor, a link out, a file, or a
    /// place of lampd's or the person's that no run works in. Theirs runs no local program: stricter here.
    func folder(_ cwd: String, task: String, project: String) throws -> String {
        func kernel(_ path: String) -> Bool { Self.kernel.contains { path == $0 || path.hasPrefix($0 + "/") } }
        if kernel((cwd as NSString).standardizingPath) { throw Refused("\(cwd) is not a folder an action runs in: /proc, /dev and /sys are the kernel's") }
        guard let real = SpecGate.real(cwd), !kernel(real) else { throw Refused("\(cwd) is not a folder here") }
        let spec = try store.read { try $0.record(task)?.spec.folder }
        let roots = ([spec] + [TeamsConfig.load(paths.teamsFile).projects[project]?.folder]).compactMap { $0 }.compactMap(SpecGate.real)
        guard roots.contains(where: { real == $0 || real.hasPrefix($0 == "/" ? "/" : $0 + "/") }) else {
            throw Refused("\(cwd) is not a folder of \(project): an action runs inside its run's project")
        }
        if let why = SpecGate.protectedRefusal(opened: real, paths: paths) { throw Refused("\(cwd) is not a folder an action runs in: \(why)") }
        return real
    }

    static let kernel = ["/proc", "/dev", "/sys"]

    /// A call, run as its words say, in its folder, with no shell between.
    public static func run(_ call: AskFirst.Call) -> (ok: Bool, text: String) {
        let program = call.argv[0].hasPrefix("/") ? call.argv[0] : "/usr/bin/env"
        let words = call.argv[0].hasPrefix("/") ? Array(call.argv.dropFirst()) : call.argv
        do {
            let out = try Command.run(program, words, deadline: AskFirst.deadline, directory: URL(fileURLWithPath: call.cwd, isDirectory: true))
            return (out.status == 0, "exit \(out.status)" + (out.output.isEmpty ? "" : "\n" + out.output))
        } catch { return (false, "\(error)") }
    }
}
