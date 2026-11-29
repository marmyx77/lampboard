import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Whether a word that only the person may say is being said from inside an
/// agent: a budget, a price, an account (T-B15). Three signs, each enough: Claude
/// Code's own variable, the unit the executor runs an agent in, and Claude Code
/// among the processes this one comes from. An agent may take the variable away;
/// the other two are the machine's.
public enum PersonOnly {

    public struct Facts: Equatable, Sendable {
        public var environment: [String: String]
        /// `/proc/self/cgroup`.
        public var cgroup: String
        /// The names of the processes it comes from, the nearest first.
        public var ancestors: [String]
        public init(environment: [String: String], cgroup: String, ancestors: [String]) {
            self.environment = environment; self.cgroup = cgroup; self.ancestors = ancestors
        }
    }

    /// Why it is refused; nil for the person.
    public static func refusal(_ facts: Facts, to what: String) -> String? {
        let agent = facts.environment["CLAUDECODE"].map { !$0.isEmpty } ?? false
        let unit = facts.cgroup.split(separator: "/").contains { $0.hasPrefix(TaskExecutor.unitPrefix) }
        let inside = facts.ancestors.contains { $0 == "claude" }
        guard agent || unit || inside else { return nil }
        return "only the person may \(what), from their app or their own terminal: this was asked from inside an agent; nothing was done"
    }

    public static func facts(environment: [String: String] = ProcessInfo.processInfo.environment) -> Facts {
        Facts(environment: environment, cgroup: (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? "", ancestors: ancestors())
    }

    static func ancestors() -> [String] {
        var out: [String] = []
        var pid = getppid()
        while pid > 1, out.count < 64 {
            guard let stat = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8), let open = stat.firstIndex(of: "("),
                  let close = stat.lastIndex(of: ")") else { break }
            out.append(String(stat[stat.index(after: open)..<close]))
            let rest = stat[stat.index(after: close)...].split(separator: " ")
            guard rest.count > 1, let parent = Int32(rest[1]) else { break }
            pid = parent
        }
        return out
    }
}
