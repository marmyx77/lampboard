import Foundation
import LampBoardCore

/// What a run never sees of lampd (E-E5, E-X5, verifier two): its secrets, and the doors of the
/// user's manager through which a run could start a process that sees them. Every run that is not
/// confined already is started in bubblewrap with the whole machine as it is but those, and its
/// own processes alone (another's root is not reached by /proc). Where that cannot be, its run is
/// given no grant and cannot be spoken to: fail closed.
///
/// What stays open, a fence and no wall (D232): what the run writes that the person's own programs
/// run later (a shell's rc, a unit of the user's, a crontab), and a session of the person's that is
/// not a run.
public struct RunMask: Sendable {
    public var bwrap: @Sendable () -> String?
    public init(bwrap: @escaping @Sendable () -> String?) { self.bwrap = bwrap }
    public static let live = RunMask(bwrap: { GrantedProcess.locate() })

    /// The folders hidden, that are there.
    static func hidden(_ paths: LampDPaths, environment: [String: String]) -> [String] {
        var out = [paths.stateDirectory + "/secrets"]
        if let runtime = environment["XDG_RUNTIME_DIR"], runtime.hasPrefix("/") { out += [runtime + "/systemd", runtime + "/bus"] }
        return out
    }

    /// The words before a tool: the machine as it is, its own processes, and a folder of nothing
    /// over each that is hidden.
    static func arguments(hiding: [String], tool: String) -> [String] {
        var out = ["--dev-bind", "/", "/", "--unshare-pid", "--proc", "/proc"]
        for path in hiding { out += ["--tmpfs", path] }
        return out + ["--", tool]
    }
}

/// A run's process with lampd's secrets out of its sight.
struct MaskedProcess: TaskProcess {
    let inner: TaskProcess
    let bwrap: String
    let hiding: [String]

    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        // Confined already: its root is a folder of nothing.
        guard invocation.tool != bwrap else { return try inner.run(invocation, deadline: deadline, line: line) }
        // What is hidden must be there to be covered; a socket that is not there is nothing to hide.
        let fm = FileManager.default
        let present = hiding.filter { fm.fileExists(atPath: $0) }
        var masked = invocation
        masked.tool = bwrap
        masked.arguments = RunMask.arguments(hiding: present, tool: invocation.tool) + invocation.arguments
        return try inner.run(masked, deadline: deadline, line: line)
    }
}
