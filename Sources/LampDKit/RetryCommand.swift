import Foundation
import LampBoardCore

/// `lampd task retry` and `lampd task cap` (lane A).
public struct RetryCommand {
    let paths: LampDPaths
    let environment: [String: String]
    var caller: Caller
    /// The cgroup this process is in: which run an agent asks from.
    var cgroup: String

    public init(paths: LampDPaths, environment: [String: String]) {
        self.paths = paths
        self.environment = environment
        caller = Caller.current(environment: environment)
        cgroup = (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? ""
    }

    /// The same, asked by somebody else: for a check.
    static func said(_ command: RetryCommand, _ caller: Caller) -> RetryCommand {
        var command = command
        command.caller = caller
        return command
    }

    public func run(_ verb: String, _ arguments: [String], executor: () -> TaskExecutor) -> Int32 {
        let (text, code) = verb == "cap" ? cap(arguments) : retry(arguments, executor: executor)
        if code == 0 { print(text) } else { FileHandle.standardError.write(Data("lampd: \(text)\n".utf8)) }
        return code
    }

    static func option(_ name: String, _ arguments: [String]) -> String? {
        arguments.firstIndex(of: "--\(name)").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
    }

    // MARK: retry

    func retry(_ arguments: [String], executor: () -> TaskExecutor) -> (String, Int32) {
        if let project = Self.option("allow", arguments) { return allow(project, role: Self.option("role", arguments)) }
        guard let id = Self.option("id", arguments) else { return ("task retry --id <task> [--run <n>] [--key <k>] | --allow <project> [--role <role>]", 64) }
        var request = TaskExecutor.RetryRequest(execution: id, key: Self.option("key", arguments))
        if let n = Self.option("run", arguments) {
            guard let n = Int(n) else { return ("--run is a number", 64) }
            request.observed = Engine.Run.id(id, n)
        }
        if case .agent = caller {
            request.isAgent = true
            request.from = Self.execution(cgroup)
        }
        let done = executor().retry(request, now: Date())
        return (done.line, done.exitCode)
    }

    /// The execution whose unit this is in.
    static func execution(_ cgroup: String) -> String? {
        for part in cgroup.split(whereSeparator: { $0 == "/" || $0.isNewline }).reversed() where part.hasPrefix(TaskExecutor.unitPrefix) {
            return String(part.dropFirst(TaskExecutor.unitPrefix.count).prefix(while: { $0 != "@" })).replacingOccurrences(of: ".service", with: "")
        }
        return nil
    }

    /// Who may try a project's runs again besides the person; nobody, with no role.
    private func allow(_ project: String, role: String?) -> (String, Int32) {
        if let why = PersonOnly.refusal(caller, to: "say who may try a run again") { return (why, 1) }
        do {
            try Store.open(paths).write { tx in
                try tx.query("DELETE FROM retryGrants WHERE project = ?", [.text(project)])
                if let role {
                    try tx.query("INSERT INTO retryGrants (project, role, by, at) VALUES (?, ?, 'person', ?)", [.text(project), .text(role), .text(EngineRowCodec.stamp(tx.at))])
                }
            }
        } catch { return ("\(error)", 1) }
        return (role.map { "\($0) may try \(project)'s runs again, \(RetryAsk.agentsPerDay) times a day each" } ?? "nobody but you tries \(project)'s runs again", 0)
    }

    // MARK: cap

    static let scopes = ["machine", "project:", "role:", "account:"]

    func cap(_ arguments: [String]) -> (String, Int32) {
        guard let scope = Self.option("scope", arguments) else { return ("task cap --scope machine | project:<p> | role:<p>/<r> | account:<a>  [--max <n> | none]", 64) }
        guard scope == "machine" || Self.scopes.dropFirst().contains(where: { scope.hasPrefix($0) && scope.count > $0.count }) else { return ("no scope \(scope)", 64) }
        do {
            guard let said = Self.option("max", arguments) else {
                let policy = try Store.open(paths).read { try RetryDesk.policy($0, scope) }
                switch policy {
                case .absent: return ("\(scope): never said" + (scope == "machine" ? ", \(Concurrency.machineDefault) at once" : ", no limit"), 0)
                case .configured(let n): return ("\(scope): " + (n.map { "\($0) at once" } ?? "no limit"), 0)
                }
            }
            if let why = PersonOnly.refusal(caller, to: "say how many runs go at once") { return (why, 1) }
            let maximum: Engine.JSON = said == "none" ? .null : Int(said).map { .number(Double($0)) } ?? .string(said)
            switch Concurrency.patch(.object(["maxConcurrentTasks": maximum])) {
            case .failure(let invalid): return (invalid.reason, 64)
            case .success(let patch):
                try Store.open(paths).write { tx in try RetryDesk.set(tx, scope, Concurrency.apply(patch, to: try RetryDesk.policy(tx, scope)), by: "person") }
                return ("\(scope): " + (said == "none" ? "no limit" : "\(said) at once"), 0)
            }
        } catch { return ("\(error)", 1) }
    }
}
