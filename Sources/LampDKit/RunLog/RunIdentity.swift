// The proof follows Paperclip (github.com/paperclipai/paperclip),
// server/src/services/controller-process-identity.ts at dadbc495. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: the boot and the PID namespace kept apart, so
// that another boot is proof and another namespace is none; the start in the
// kernel's own ticks. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// A process, named so that another with its number is not taken for it
/// (E-E18): its number, when it started in the kernel's words, and the space in
/// which numbers are compared at all.
public struct RunIdentity: Equatable, Sendable {
    public var pid: Int32
    public var start: String?
    /// `<boot>/<PID namespace>`.
    public var space: String?

    public init(pid: Int32, start: String?, space: String?) {
        self.pid = pid
        self.start = start
        self.space = space
    }

    // MARK: a run's columns

    /// The process on a run's row; nil when it was never recorded.
    public init?(_ run: Engine.Run) {
        guard let pid = run.pid ?? run.pgid, pid > 0, let number = Int32(exactly: pid) else { return nil }
        let words = (run.processStart ?? "").split(separator: " ").map(String.init)
        self.init(pid: number, start: words.first, space: words.count == 3 ? Self.space(boot: words[2], namespace: words[1]) : nil)
    }

    /// `runs.processStart`: when it started, the PID namespace its number is of,
    /// and the boot both are of.
    public var column: String? {
        guard let start, let space = space.flatMap(Self.parts) else { return nil }
        return "\(start) \(space.namespace) \(space.boot)"
    }

    public enum Verdict: String, Equatable, Sendable { case alive, dead, unsure }

    /// What is seen of a process now, injected for the checks.
    public struct Seen: Sendable {
        public var space: String?
        public var exists: @Sendable (Int32) -> Bool
        public var start: @Sendable (Int32) -> String?

        public init(space: String?, exists: @escaping @Sendable (Int32) -> Bool, start: @escaping @Sendable (Int32) -> String?) {
            self.space = space
            self.exists = exists
            self.start = start
        }

        public static var now: Seen { Seen(space: RunIdentity.spaceNow(), exists: { RunIdentity.exists($0) }, start: { RunIdentity.startNow($0) }) }
    }

    /// Dead only with proof: another boot, a number nobody has, or a number
    /// somebody else has. A space that cannot be read or is not this one proves nothing.
    public func verdict(_ seen: Seen = .now) -> Verdict {
        guard let here = seen.space.flatMap(Self.parts), let there = space.flatMap(Self.parts) else { return .unsure }
        if here.boot != there.boot { return .dead }
        guard here.namespace == there.namespace else { return .unsure }
        guard pid > 0, seen.exists(pid) else { return pid > 0 ? .dead : .unsure }
        guard let start, let found = seen.start(pid) else { return .unsure }
        return found == start ? .alive : .dead
    }

    static func parts(_ space: String) -> (boot: String, namespace: String)? {
        let parts = space.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return (parts[0], parts[1])
    }

    public static func of(_ pid: Int32) -> RunIdentity { RunIdentity(pid: pid, start: startNow(pid), space: spaceNow()) }

    /// Somebody has the number; one that is another account's is there too.
    public static func exists(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    /// The kernel's boot id and this process's PID namespace; nil where they cannot be read.
    public static func spaceNow() -> String? {
        #if os(Linux)
        space(boot: RunProcessTable.read("/proc/sys/kernel/random/boot_id"),
              namespace: try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/ns/pid"))
        #else
        // The boot's own UUID: a rounded clock is nobody's identity.
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &size, nil, 0) == 0 else { return nil }
        return space(boot: String(cString: bytes), namespace: "mac")
        #endif
    }

    static func space(boot: String?, namespace: String?) -> String? {
        guard let boot = boot?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), UUID(uuidString: boot) != nil,
              let namespace = namespace?.trimmingCharacters(in: .whitespacesAndNewlines), !namespace.isEmpty else { return nil }
        return "\(boot)/\(namespace)"
    }

    /// When it started: ticks since the boot on Linux, seconds elsewhere.
    public static func startNow(_ pid: Int32) -> String? {
        #if os(Linux)
        return RunProcessTable.read("/proc/\(pid)/stat").flatMap(start(stat:))
        #else
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return "\(info.kp_proc.p_starttime.tv_sec).\(info.kp_proc.p_starttime.tv_usec)"
        #endif
    }

    /// The 22nd field; the command's name may hold spaces and parentheses.
    static func start(stat: String) -> String? {
        guard let close = stat.lastIndex(of: ")") else { return nil }
        let fields = stat[stat.index(after: close)...].split(separator: " ")
        guard fields.count > 19, UInt64(fields[19]) != nil else { return nil }
        return String(fields[19])
    }
}
