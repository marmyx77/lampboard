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
        return of(why: why, cgroup: cgroup, ancestors: pids(above: ProcessInfo.processInfo.processIdentifier), paths: paths)
    }

    /// The run's own exec, written in the claim's transaction, before anything is spawned:
    /// whatever its agent asks, its exec is above it already (E-Q15). Nothing waits for a
    /// write that comes after.
    static let execKind = "work.exec"

    static func exec(_ tx: StoreTransaction, _ run: Engine.Run) throws {
        let me = RunIdentity.of(ProcessInfo.processInfo.processIdentifier)
        guard let column = me.column else { return }
        try tx.note(run: run.id, kind: execKind, sourceEvent: execKind, by: "exec", payload: .object(["pid": .number(Double(me.pid)), "processStart": .string(column)]))
    }

    /// The identities a run is known by: its exec's, then what its recorder wrote of its agent.
    static func identities(_ tx: StoreTransaction, _ run: Engine.Run) throws -> [RunIdentity] {
        var out: [RunIdentity] = []
        for event in try tx.all(Engine.RunEvent.self, where: "run = ? AND kind = ?", [.text(run.id), .text(execKind)]) {
            guard case .object(let f)? = event.payload, case .number(let pid)? = f["pid"], case .string(let column)? = f["processStart"] else { continue }
            var row = run
            row.pid = Int(pid)
            row.pgid = nil
            row.processStart = column
            if let one = RunIdentity(row) { out.append(one) }
        }
        if let recorded = RunIdentity(run) { out.append(recorded) }
        return out
    }

    static func of(why: String, cgroup: String, ancestors: [Int32], paths: LampDPaths, seen: RunIdentity.Seen = .now) -> WorkCaller {
        guard Store.exists(paths), let store = try? Store.open(paths), let live = try? store.read({ tx in
            try tx.all(Engine.Run.self, where: "state = 'running' AND project IS NOT NULL AND role IS NOT NULL").map { ($0, try identities(tx, $0)) }
        }) else { return .agent(why) }
        let found = live.first { _, known in
            known.contains { ancestors.contains($0.pid) && $0.verdict(seen) == .alive }
        }?.0 ?? WakeAsker.unit(in: cgroup).flatMap { unit in live.first { $0.0.execution == unit }?.0 }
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
