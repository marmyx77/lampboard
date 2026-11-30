import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The runs' tokens (E-P5, D267): made by the unit as its run starts, told to the run
/// alone, looked up by digest when a command of a run's says who writes.
public struct RunTokens {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    /// Whose store it is: another `lampd`'s runs have tokens of their own.
    var instance: String { (Store.file(paths) as NSString).standardizingPath }

    /// A token for a run that starts; the ones it had before are no more.
    /// - Parameter process: the one that runs it, below which everything is the run.
    public func issue(_ run: RunName, project: String, role: String?, process: RunIdentity = .of(getpid()), now: Date) throws -> String {
        let (token, record) = RunToken.issue(run: run.text, execution: run.execution, project: project, role: role, instance: instance, now: now)
        try Store.open(paths).write { tx in
            try tx.query("DELETE FROM runTokens WHERE run = ?", [.text(run.text)])
            try tx.query("INSERT INTO runTokens (digest, run, execution, project, role, instance, issuedAt, expiresAt, process) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                         [.text(record.digest), .text(record.run), .text(record.execution), .text(record.project), record.role.map(SQLValue.text) ?? .null,
                          .text(record.instance), .text(EngineRowCodec.stamp(record.issuedAt)), .text(EngineRowCodec.stamp(record.expiresAt)),
                          process.column.map { .text("\(process.pid) \($0)") } ?? .null])
        }
        return token
    }

    /// Whose a token is, while its run goes on.
    public func verify(_ token: String, now: Date) -> Result<RunToken.Record, RunToken.Refusal> {
        guard let store = try? Store.open(paths) else { return .failure(.unknown) }
        return RunToken.verify(token, instance: instance, now: now, find: { digest in
            (try? store.read { try Self.record($0, "digest = ?", digest) }) ?? nil
        }, live: { id in
            ((try? store.read { try $0.get(Engine.Run.self, id) }) ?? nil)?.state.isLive == true
        })
    }

    /// Whether a live run of a task was given one: then what it writes carries it.
    public func wasGiven(task id: String) -> Bool {
        guard let store = try? Store.open(paths) else { return false }
        return ((try? store.read { tx in
            try tx.all(Engine.Run.self, where: "execution = ?", [.text(id)]).contains { run in
                guard run.state.isLive else { return false }
                return try Self.record(tx, "run = ?", run.id) != nil
            }
        }) ?? nil) ?? false
    }

    /// The run going on that is one of these processes, or was started by one of them.
    /// - Parameter above: the processes above this one, nearest first.
    func run(above: [RunIdentity]) -> Engine.Run? {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return nil }
        let live = ((try? store.read { tx -> [(run: Engine.Run, process: String?)] in
            let given = try tx.query("SELECT run, process FROM runTokens").reduce(into: [String: String]()) { $0[$1["run"]?.text ?? ""] = $1["process"]?.text }
            return try tx.all(Engine.Run.self).filter { $0.state.isLive }.map { ($0, given[$0.id]) }
        }) ?? nil) ?? []
        for identity in above {
            let named = identity.column.map { "\(identity.pid) \($0)" }
            if let found = live.first(where: { RunIdentity($0.run) == identity || (named != nil && $0.process == named) }) { return found.run }
        }
        return nil
    }

    private static func record(_ tx: StoreTransaction, _ condition: String, _ value: String) throws -> RunToken.Record? {
        guard let row = try tx.query("SELECT * FROM runTokens WHERE \(condition)", [.text(value)]).first,
              let digest = row["digest"]?.text, let run = row["run"]?.text, let execution = row["execution"]?.text, let project = row["project"]?.text,
              let instance = row["instance"]?.text, let issued = row["issuedAt"]?.text.flatMap(EngineRowCodec.date),
              let expires = row["expiresAt"]?.text.flatMap(EngineRowCodec.date) else { return nil }
        return RunToken.Record(run: run, execution: execution, project: project, role: row["role"]?.text, instance: instance, digest: digest,
                               issuedAt: issued, expiresAt: expires)
    }
}

/// A run's process told its token, and nobody else's: one the service was started
/// with, or one a setting names, is never the run's.
struct TokenedProcess: TaskProcess {
    let inner: TaskProcess
    let token: String?

    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        var told = invocation
        told.environment[RunToken.variable] = .some(token)
        return try inner.run(told, deadline: deadline, line: line)
    }
}
