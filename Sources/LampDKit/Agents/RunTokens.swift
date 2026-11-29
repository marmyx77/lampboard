import Foundation
import LampBoardCore

/// The runs' tokens (E-P5, D267): made by the unit as its run starts, told to the run
/// alone, looked up by digest when a command of a run's says who writes.
public struct RunTokens {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    /// Whose store it is: another `lampd`'s runs have tokens of their own.
    var instance: String { (Store.file(paths) as NSString).standardizingPath }

    /// A token for a run that starts; the ones it had before are no more.
    public func issue(_ run: RunName, project: String, role: String?, now: Date) throws -> String {
        let (token, record) = RunToken.issue(run: run.text, execution: run.execution, project: project, role: role, instance: instance, now: now)
        try Store.open(paths).write { tx in
            try tx.query("DELETE FROM runTokens WHERE run = ?", [.text(run.text)])
            try tx.query("INSERT INTO runTokens (digest, run, execution, project, role, instance, issuedAt, expiresAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                         [.text(record.digest), .text(record.run), .text(record.execution), .text(record.project), record.role.map(SQLValue.text) ?? .null,
                          .text(record.instance), .text(EngineRowCodec.stamp(record.issuedAt)), .text(EngineRowCodec.stamp(record.expiresAt))])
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

/// Who writes, when a run does: proved by its token, and what the command says of it
/// held against that.
public enum RunWriter {

    /// The verbs that only read.
    static let reads: Set<String> = ["digest", "list", "show", "file", "done", "prior"]

    /// Why this command may not be carried out, or the arguments to carry out: with
    /// the role its token proves, when it named none.
    /// - Parameters:
    ///   - unit: the task whose unit this process is in, when it is in one.
    ///   - entry: an item, by its id.
    public static func check(_ arguments: [String], environment: [String: String], unit: String?, tokens: RunTokens, now: Date,
                             entry: (String) -> RegistroState.Entry?) -> Result<[String], LampDError> {
        guard let (verb, rest) = LampDArguments.find(arguments), verb.path.first == "item", let what = verb.path.dropFirst().first, !reads.contains(what) else {
            return .success(arguments)
        }
        guard let token = environment[RunToken.variable], !token.isEmpty else {
            guard let unit, tokens.wasGiven(task: unit) else { return .success(arguments) }
            return .failure(.io("what a run writes carries its token (\(RunToken.variable)), and this does not"))
        }
        switch tokens.verify(token, now: now) {
        case .failure(let refusal): return .failure(.io("the token of this run is not good: \(refusal.rawValue)"))
        case .success(let record):
            if let unit, unit != record.execution { return .failure(.io("the token is of another run")) }
            let o = Options(rest)
            let signed = o.value("author") ?? o.value("by")
            if let why = RunToken.mismatch(record, project: o.value("project"), role: o.value("role"), author: signed) { return .failure(.io(why)) }
            if let id = o.value("item"), let entry = entry(id), !isItsOwn(entry, record) {
                return .failure(.io("this run is \(record.project)'s: \(id) is an item of another project"))
            }
            guard what == "new", o.value("role") == nil, let role = record.role else { return .success(arguments) }
            return .success(arguments + ["--role", role])
        }
    }

    /// Its project's, or given or passed to its role.
    private static func isItsOwn(_ entry: RegistroState.Entry, _ record: RunToken.Record) -> Bool {
        if entry.item.owner.project == record.project { return true }
        guard let role = record.role else { return false }
        return [entry.givenTo, entry.ownerGoneTo].contains("\(record.project)/\(role)")
    }

    /// This process's arguments, as they are to be carried out.
    public static func current(_ arguments: [String], environment: [String: String], paths: LampDPaths, refuse: (String) -> Never) -> [String] {
        let cgroup = (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? ""
        switch check(arguments, environment: environment, unit: unit(cgroup: cgroup), tokens: RunTokens(paths: paths), now: Date(),
                     entry: { RegistroStore(paths: paths).state()[$0] }) {
        case .success(let carried): return carried
        case .failure(let error): refuse("\(error)")
        }
    }

    /// The task whose unit a process is in.
    public static func unit(cgroup: String) -> String? {
        for part in cgroup.split(whereSeparator: { $0 == "/" || $0.isNewline }) where part.hasPrefix(TaskExecutor.unitPrefix) && part.hasSuffix(".service") {
            return String(part.dropFirst(TaskExecutor.unitPrefix.count).dropLast(".service".count))
        }
        return nil
    }
}
