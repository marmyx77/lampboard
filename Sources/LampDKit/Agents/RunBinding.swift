import Foundation
import LampBoardCore

/// Which run a command of `lampd` is in, and whether its token is its own (D267). What a run
/// may call, and whose, is `RunScope`'s (D239): here is which run it is when the cgroup does
/// not say, and that a token is taken in the run it was made for and in no other.
///
/// A fence, as D232's: a program of the same account can write the same files, ask systemd to
/// start it elsewhere, or put a file of its own over `/proc` in a namespace it made.
public struct RunBinding {

    /// What is seen of this process, from `/proc`.
    struct Seen: Sendable {
        var environment: [String: String]
        /// The task whose unit it is in.
        var unit: String?
        /// The processes above it, and itself, nearest first.
        var above: [RunIdentity]
        /// It is in a user's namespace of somebody's own making: what is above it, and the
        /// cgroup it is in, may not be what it reads.
        var isApart: Bool
    }

    let paths: LampDPaths

    public init(paths: LampDPaths) { self.paths = paths }

    /// The scope: the unit's, else the run's whose process is above, else none can be told
    /// apart, else what the executor told (`told`), else what the token says.
    func scope(_ told: RunScope?, _ seen: Seen, now: Date) -> RunScope? {
        if seen.unit != nil { return told }
        let tokens = RunTokens(paths: paths)
        if let run = tokens.run(above: seen.above) { return RunScope.of(task: run.execution, paths: paths) ?? RunScope(project: "") }
        if seen.isApart { return RunScope(project: "") }
        if let told { return told }
        guard let token = seen.environment[RunToken.variable], !token.isEmpty else { return nil }
        guard case .success(let record) = tokens.verify(token, now: now) else { return nil }
        return RunScope(project: record.project, role: record.role, run: record.run)
    }

    /// Which run asks, proved (verify7, forge.py): the live run whose own process, the unit's
    /// `task exec` that made its token, is this process or above it. A cgroup's name is never enough:
    /// one named after another run, or after a run that ended, proves nothing, and neither does a
    /// unit's name that is not the proved run's, nor a token that is another run's. Nil: no run's.
    func proved(_ seen: Seen, now: Date) -> RunScope? {
        let tokens = RunTokens(paths: paths)
        // What it reads of its parents is in a namespace of its own, or a /proc that is not the kernel's: they prove nothing.
        guard !seen.isApart, let run = tokens.run(above: seen.above) else { return provedByToken(seen, tokens, now: now) }
        guard run.state.isLive else { return nil }
        if let unit = seen.unit, unit != run.execution { return nil }
        if let token = seen.environment[RunToken.variable], !token.isEmpty {
            guard case .success(let record) = tokens.verify(token, now: now), record.run == run.id else { return nil }
        }
        guard let scope = RunScope.of(task: run.execution, paths: paths) else { return nil }
        return RunScope(project: scope.project, role: scope.role, run: run.id)
    }

    /// Where the processes above are cut, the run's own token proves it (G2): a run in bubblewrap
    /// sees its pid namespace's first process, never the unit's `task exec`. The token is told to
    /// the run alone and is good only while its run goes on; it is taken only in the unit it was
    /// made for, as `WorkCaller` takes the unit's execution. A token in another unit, or in none, is not.
    private func provedByToken(_ seen: Seen, _ tokens: RunTokens, now: Date) -> RunScope? {
        guard let unit = seen.unit, let token = seen.environment[RunToken.variable], !token.isEmpty,
              case .success(let record) = tokens.verify(token, now: now), record.execution == unit,
              let scope = RunScope.of(task: record.execution, paths: paths) else { return nil }
        return RunScope(project: scope.project, role: scope.role, run: record.run)
    }

    /// The verbs of an item that only read.
    static let reads: Set<String> = ["digest", "list", "show", "file", "done", "prior", "stats", "revision"]

    static func writes(_ arguments: [String]) -> Bool {
        guard let (verb, _) = LampDArguments.find(arguments), verb.path.first == "item", let what = verb.path.dropFirst().first else { return false }
        // Tidying (D420): the policy and the scan only read.
        if what == "tidy" { return !["policy", "candidates"].contains(verb.path.last ?? "") }
        return !reads.contains(what) && !(what == "product" && verb.path.last == "list")
    }

    /// Why what this command writes is not taken, or nil: in a run that was given a token it
    /// carries it; a token is its own run's, and its run is this one.
    func refusal(_ arguments: [String], scope: RunScope?, _ seen: Seen, now: Date) -> String? {
        guard Self.writes(arguments) else { return nil }
        let tokens = RunTokens(paths: paths)
        let run = seen.unit == nil ? tokens.run(above: seen.above) : nil
        guard let token = seen.environment[RunToken.variable], !token.isEmpty else {
            guard let task = seen.unit ?? run?.execution, tokens.wasGiven(task: task) else { return nil }
            return "what a run writes carries its token (\(RunToken.variable)), and this does not"
        }
        switch tokens.verify(token, now: now) {
        case .failure(let refusal): return "the token of this run is not good: \(refusal.rawValue)"
        case .success(let record):
            guard seen.unit.map({ $0 == record.execution }) ?? (run?.id == record.run) else { return "the token is of another run, or is used outside its own" }
            guard scope?.project == record.project, scope?.role == record.role else { return "the token is of another run" }
            return nil
        }
    }

    // MARK: this process

    static func seen(environment: [String: String]) -> Seen {
        let cgroup = ProcFile.text("/proc/self/cgroup") ?? ""
        let own = ProcessInfo.processInfo.processIdentifier
        return Seen(environment: environment, unit: RunScope.unit(in: cgroup), above: ([own] + parents(of: own)).map(RunIdentity.of),
                    isApart: isApart(map: ProcFile.text("/proc/self/uid_map"), own: link("/proc/self/ns/user"), first: link("/proc/1/ns/user"))
                        || parents(of: own).first.map { $0 != getppid() } ?? (getppid() > 1))
    }

    private static func link(_ path: String) -> String? { try? FileManager.default.destinationOfSymbolicLink(atPath: path) }

    static func isApart(map: String?, own: String?, first: String?) -> Bool { Caller.isApart(map: map, own: own, first: first) }

    static func parents(of pid: Int32, read: (String) -> String? = ProcFile.text) -> [Int32] {
        var out: [Int32] = [], current = pid
        for _ in 0..<64 {
            guard let stat = read("/proc/\(current)/stat"), stat.split(separator: " ", maxSplits: 1).first.flatMap({ Int32($0) }) == current, let close = stat.lastIndex(of: ")"),
                  let parent = stat[stat.index(after: close)...].split(separator: " ").dropFirst().first.flatMap({ Int32($0) }), parent > 1 else { return out }
            out.append(parent)
            current = parent
        }
        return out
    }
}

extension RunScope {
    /// Which run, and so which role, this process is, proved by its parents and not by any name it
    /// can choose; nil when it cannot be proved (lane roles: RoleAssignDesk.actor's `.stranger`).
    public static func proved(environment: [String: String], paths: LampDPaths, now: Date = Date()) -> RunScope? {
        RunBinding(paths: paths).proved(RunBinding.seen(environment: environment), now: now)
    }

    /// This process's, by the unit, by the run above it and by what it was told; and why what
    /// it writes is not taken, when it is not.
    public static func current(_ arguments: [String], environment: [String: String], paths: LampDPaths, now: Date = Date()) -> (scope: RunScope?, refusal: String?) {
        // A run's own engine (E-E33), as `task exec` is the unit's: no verb a run calls, and it
        // reads and writes nothing of lampd's; what it starts is the run's, scoped as the run.
        if arguments.prefix(2) == ["task", "acp"] { return (nil, nil) }
        let binding = RunBinding(paths: paths), seen = RunBinding.seen(environment: environment)
        let scope = binding.scope(current(environment: environment, task: { of(task: $0, paths: paths) }), seen, now: now)
        return (scope, binding.refusal(arguments, scope: scope, seen, now: now))
    }
}
