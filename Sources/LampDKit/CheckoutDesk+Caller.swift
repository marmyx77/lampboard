import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Who works (E-Q15): the person, or one run, told by the processes above whoever asks and
/// by the unit it is in. Never a word, a variable or a file an agent can write; a run that
/// shed both is no run, and takes nothing.
public enum WorkCaller: Equatable, Sendable {
    case person
    case run(id: String, project: String, role: String)
    /// An agent that is no role's run: the reason it is taken for one.
    case agent(String)

    public static func current(environment: [String: String], paths: LampDPaths) -> WorkCaller {
        guard case .agent(let why) = Caller.current(environment: environment) else { return .person }
        let cgroup = (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? ""
        let above = pids(above: ProcessInfo.processInfo.processIdentifier)
        // A run's process is written down just after it starts: one that asks at once waits for it.
        for _ in 0..<100 {
            let found = of(why: why, cgroup: cgroup, ancestors: above, paths: paths)
            guard case .agent = found, someUnnamed(paths) else { return found }
            usleep(100_000)
        }
        return of(why: why, cgroup: cgroup, ancestors: above, paths: paths)
    }

    /// A run is going whose process is not written yet.
    private static func someUnnamed(_ paths: LampDPaths) -> Bool {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return false }
        return ((try? store.read { try $0.query("SELECT 1 FROM runs WHERE state = 'running' AND pid IS NULL AND unit <> ? LIMIT 1", [.text(TaskExecutor.externalUnit)]) }) ?? []).isEmpty == false
    }

    static func of(why: String, cgroup: String, ancestors: [Int32], paths: LampDPaths, seen: RunIdentity.Seen = .now) -> WorkCaller {
        guard Store.exists(paths), let store = try? Store.open(paths), let live = try? store.read({ tx in
            try tx.all(Engine.Run.self, where: "state = 'running' AND project IS NOT NULL AND role IS NOT NULL")
        }) else { return .agent(why) }
        let found = live.first { run in
            guard let identity = RunIdentity(run), ancestors.contains(identity.pid) else { return false }
            return identity.verdict(seen) == .alive
        } ?? WakeAsker.unit(in: cgroup).flatMap { unit in live.first { $0.execution == unit } }
        guard let run = found, let project = run.project, let role = run.role else { return .agent(why) }
        return .run(id: run.id, project: project, role: role)
    }

    /// The processes above one, nearest first; none where there is no `/proc`.
    static func pids(above pid: Int32, read: (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) }) -> [Int32] {
        var out: [Int32] = []
        var current = pid
        for _ in 0..<64 {
            guard let stat = read("/proc/\(current)/stat"), let close = stat.lastIndex(of: ")"),
                  let parent = stat[stat.index(after: close)...].split(separator: " ").dropFirst().first.flatMap({ Int32($0) }), parent > 1 else { return out }
            out.append(parent)
            current = parent
        }
        return out
    }

    /// As a row says it.
    var name: String {
        switch self {
        case .person: return "person"
        case .run(_, let project, let role): return "\(project)/\(role)"
        case .agent: return "an agent"
        }
    }
}
