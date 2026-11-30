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

    public struct Hidden: Equatable, Sendable {
        /// Covered by a folder of nothing.
        public var folders: [String]
        /// Covered by an empty file.
        public var files: [String]
    }

    /// What is hidden (verifier seven, real bubblewrap): lampd's secrets folder; the user's whole
    /// runtime folder, from the uid and not from what the run's environment says (its manager's
    /// doors, its bus, lampd's own socket: no run needs them); and every file of lampd's state
    /// whose name says it is a key or a secret, wherever another lane keeps it.
    static func hidden(_ paths: LampDPaths, environment: [String: String], uid: uid_t = getuid()) -> Hidden {
        var folders = [paths.stateDirectory + "/secrets", "/run/user/\(uid)"]
        for runtime in [environment["XDG_RUNTIME_DIR"], paths.runtimeDirectory].compactMap({ $0 }) where runtime.hasPrefix("/") && !folders.contains(runtime) {
            folders.append(runtime)
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: paths.stateDirectory)) ?? []
        let files = names.filter { name in ["key", "secret", "token", "proof"].contains { name.lowercased().contains($0) } }.sorted()
            .map { paths.stateDirectory + "/" + $0 }
            .filter { var directory: ObjCBool = false; return FileManager.default.fileExists(atPath: $0, isDirectory: &directory) && !directory.boolValue }
        return Hidden(folders: folders, files: files)
    }

    /// The words before a tool: the machine as it is, its own processes, a folder of nothing over
    /// each folder hidden and an empty file over each file.
    static func arguments(hiding: Hidden, tool: String) -> [String] {
        var out = ["--dev-bind", "/", "/", "--unshare-pid", "--proc", "/proc"]
        for path in hiding.folders { out += ["--tmpfs", path] }
        for path in hiding.files { out += ["--ro-bind", "/dev/null", path] }
        // Where it starts: the folder opened once, by its descriptor, never by its name again.
        return out + ["--chdir", "/proc/self/fd/\(RunSpawn.folderDescriptor)", "--", tool]
    }
}

/// A run's process with lampd's secrets out of its sight.
struct MaskedProcess: TaskProcess {
    let inner: TaskProcess
    let bwrap: String
    let hiding: RunMask.Hidden

    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        // Confined already: its root is a folder of nothing.
        guard invocation.tool != bwrap else { return try inner.run(invocation, deadline: deadline, line: line) }
        // What is hidden must be there to be covered; a socket that is not there is nothing to hide.
        let fm = FileManager.default
        func isFolder(_ path: String) -> Bool { var directory: ObjCBool = false; return fm.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue }
        // A folder inside another hidden one is hidden with it.
        let folders = hiding.folders.filter(isFolder)
        let outer = folders.filter { one in !folders.contains { $0 != one && one.hasPrefix($0 + "/") } }
        let present = RunMask.Hidden(folders: outer, files: hiding.files.filter { file in fm.fileExists(atPath: file) && !isFolder(file) && !outer.contains { file.hasPrefix($0 + "/") } })
        var masked = invocation
        masked.tool = bwrap
        masked.arguments = RunMask.arguments(hiding: present, tool: invocation.tool) + invocation.arguments
        return try inner.run(masked, deadline: deadline, line: line)
    }
}
