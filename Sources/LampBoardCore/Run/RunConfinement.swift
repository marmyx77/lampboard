// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/local-process-sandbox.ts at dadbc495, its filesystem
// scope. MIT, Copyright (c) 2025 Paperclip AI. Changed: no namespace of processes
// and no session of its own (a run is stopped with its grace by its group and its
// mark), the network left as it is, no remote mapping. See Ported/PAPERCLIP.md.
import Foundation

/// A run that sees its folders and little else (E-E31): the command line of
/// `bwrap`, with a root made for it.
public struct RunConfinement: Equatable, Sendable {

    public struct Path: Equatable, Sendable {
        public var path: String
        public var writable: Bool
        public init(_ path: String, writable: Bool) {
            self.path = path
            self.writable = writable
        }
    }

    public enum Problem: Error, Equatable, CustomStringConvertible {
        case notHere(String), notInside(String, String), notAbsolute(String)
        public var description: String {
            switch self {
            case .notHere(let why): return why
            case .notInside(let folder, let of): return "\(folder) is not inside \(of)"
            case .notAbsolute(let path): return "«\(path)» is not an absolute path"
            }
        }
    }

    // theirs: packages/adapter-utils/src/local-process-sandbox.ts#SYSTEM_READ_PATHS at dadbc495
    static let system = ["/bin", "/sbin", "/usr", "/lib", "/lib64", "/opt", "/etc/ca-certificates", "/etc/ssl", "/etc/pki", "/etc/resolv.conf", "/run/systemd/resolve", "/etc/hosts",
                         "/etc/nsswitch.conf", "/etc/passwd", "/etc/group", "/etc/localtime", "/etc/timezone", "/etc/gitconfig", "/etc/alternatives"]

    /// The folder it works in, writable.
    public var folder: String
    public var paths: [Path]

    public init(folder: String, paths: [Path] = []) {
        self.folder = folder
        self.paths = paths
    }

    /// - Parameters:
    ///   - exists: what is there; what is not is not mounted.
    ///   - link: where a link leads, absolute, or nil for what is none.
    // theirs: packages/adapter-utils/src/local-process-sandbox.ts#buildLocalProcessSandboxSpawnTarget at dadbc495
    public func arguments(tool: String, directory: String, exists: (String) -> Bool, link: (String) -> String?) throws -> [String] {
        func clean(_ path: String) throws -> String {
            guard path.hasPrefix("/") else { throw Problem.notAbsolute(path) }
            // By its words alone: standardizing a path follows its links, and a link swapped in between is the race (verifier three).
            // «..» by its words too: no link is followed where every step is opened as no link.
            var parts: [Substring] = []
            for part in path.split(separator: "/") where !part.isEmpty && part != "." {
                if part == ".." { _ = parts.popLast() } else { parts.append(part) }
            }
            return "/" + parts.joined(separator: "/")
        }
        let folder = try clean(self.folder), directory = try clean(directory)
        guard directory == folder || directory.hasPrefix(folder + "/") else { throw Problem.notInside(directory, folder) }
        // Not files alone: its own processes, its own IPC and name, its own session, and
        // it dies with whoever started it (E-E31: from inside, lampd and its exec cannot be signalled).
        var out = ["--die-with-parent", "--new-session", "--unshare-pid", "--unshare-ipc", "--unshare-uts"]
        out += ["--tmpfs", "/", "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp"]
        // A system whose /bin is a link to /usr/bin has it as one.
        for name in ["/bin", "/sbin", "/lib", "/lib64"] where exists(name) && link(name) != nil { out += ["--symlink", "usr" + name, name] }
        var made: Set<String> = ["/", "/proc", "/dev", "/tmp"], mounted: [String: Bool] = [:]
        func mount(_ path: String, _ writable: Bool) throws {
            let path = try clean(path)
            guard mounted[path] == nil, exists(path) else { return }
            var parent = (path as NSString).deletingLastPathComponent, above: [String] = []
            while parent != "/" {
                above.append(parent)
                parent = (parent as NSString).deletingLastPathComponent
            }
            for one in above.reversed() where !made.contains(one) && !mounted.keys.contains(where: { one == $0 || one.hasPrefix($0 + "/") }) {
                out += ["--dir", one]
                made.insert(one)
            }
            out += [writable ? "--bind" : "--ro-bind", path, path]
            mounted[path] = writable
        }
        for path in Self.system where link(path) == nil || !["/bin", "/sbin", "/lib", "/lib64"].contains(path) { try mount(path, false) }
        // What is inside another comes after it, or it would be covered.
        let all = (paths + [Path(folder, writable: true)]).sorted { ($0.path.count, $0.path) < ($1.path.count, $1.path) }
        for path in [(tool as NSString).deletingLastPathComponent] + [link(tool)].compactMap({ $0 }).map({ ($0 as NSString).deletingLastPathComponent }) { try mount(path, false) }
        for path in all { try mount(path.path, path.writable) }
        return out + ["--chdir", directory, "--", tool]
    }
}
