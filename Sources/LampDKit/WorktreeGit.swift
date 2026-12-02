import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// git, asked of one folder. Reading takes no lock; nothing the repository's own
/// configuration names is run: an agent writes there, and this is not its process.
struct WorktreeGit {

    struct Said {
        var status: Int32
        var out: String
        var ok: Bool { status == 0 }
        var line: String { out.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    let folder: String
    /// Nil asks where git is.
    var tool: String?
    static let readDeadline: TimeInterval = 30
    static let makeDeadline: TimeInterval = 600

    init(_ folder: String, tool: String? = nil) {
        self.folder = folder
        self.tool = tool ?? Self.locate()
    }

    static func locate(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        (["/usr/bin", "/bin", "/usr/local/bin", "/opt/homebrew/bin"] + (environment["PATH"] ?? "").split(separator: ":").map(String.init))
            .map { $0 + "/git" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Over the inherited ones: no question, no lock, no other repository named by the caller's own.
    static func environment() -> [String: String?] {
        var out: [String: String?] = ["GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0", "LC_ALL": "C", "GIT_ASKPASS": "/bin/false", "SSH_ASKPASS": "/bin/false"]
        for name in ProcessInfo.processInfo.environment.keys where name.hasPrefix("GIT_") && out[name] == nil { out[name] = .some(nil) }
        return out
    }

    /// Nothing of the repository's own runs: no hook, no file watcher, no filter it names.
    func quieted() -> [String] {
        var out = ["-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-c", "protocol.ext.allow=never", "-c", "gc.auto=0", "-c", "maintenance.auto=false"]
        for name in localNames(#"^filter\..*\.(smudge|clean|process|required)$"#) {
            out += ["-c", name + (name.hasSuffix(".required") ? "=false" : "=")]
        }
        return out
    }

    /// The names the repository's own configuration sets, of those that match.
    func localNames(_ pattern: String) -> [String] {
        guard let said = try? run(["config", "--local", "--includes", "--name-only", "-z", "--get-regexp", pattern], quiet: false), said.ok else { return [] }
        return said.out.split(separator: "\0").map(String.init)
    }

    /// What of its configuration would run a program when a remote is asked.
    func remotePrograms() -> [String] {
        localNames(#"^(core\.(sshcommand|gitproxy|askpass|alternaterefscommand)|credential\.(.*\.)?helper|remote\..*\.(uploadpack|receivepack|vcs|proxy)|url\..*\.(insteadof|pushinsteadof)|http\..*)$"#)
    }

    func run(_ arguments: [String], deadline: TimeInterval = WorktreeGit.readDeadline, quiet: Bool = true, errors: Bool = false) throws -> Said {
        guard let tool else { throw FolderRefusal(.unknown, "there is no git on this machine") }
        do {
            let said = try Command.run(tool, ["-C", folder] + (quiet ? quieted() : ["-c", "core.fsmonitor=false"]) + arguments, deadline: deadline,
                                       capturingStandardError: errors, environment: Self.environment())
            return Said(status: said.status, out: said.output)
        } catch let failure as Command.Failure {
            throw FolderRefusal(.unknown, failure.explanation)
        }
    }

    /// One line git says, or nil when it says no.
    func line(_ arguments: [String]) throws -> String? {
        let said = try run(arguments)
        guard said.ok else { return nil }
        // A name may begin or end with a space: only git's own newline goes.
        let text = said.out.hasSuffix("\n") ? String(said.out.dropLast()) : said.out
        return text.isEmpty ? nil : text
    }

    // MARK: what it finds

    var top: String? { get throws { try line(["rev-parse", "--path-format=absolute", "--show-toplevel"]).map(Self.real) } }
    /// The repository's own directory, one for all its worktrees.
    var repository: String? { get throws { try line(["rev-parse", "--path-format=absolute", "--git-common-dir"]).map(Self.real) } }
    var gitDirectory: String? { get throws { try line(["rev-parse", "--path-format=absolute", "--absolute-git-dir"]).map(Self.real) } }
    var isBare: Bool { get throws { try line(["rev-parse", "--is-bare-repository"]) == "true" } }
    var head: String? { get throws { try line(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"]) } }
    /// The branch it is on; nil when on none.
    var branch: String? {
        get throws {
            guard let ref = try line(["symbolic-ref", "--quiet", "HEAD"]) else { return nil }
            return ref.hasPrefix("refs/heads/") ? String(ref.dropFirst(11)) : ref
        }
    }
    func commit(_ ref: String) throws -> String? { try line(["rev-parse", "--verify", "--quiet", "--end-of-options", ref + "^{commit}"]) }
    func branchTip(_ branch: String) throws -> String? { try line(["rev-parse", "--verify", "--quiet", "refs/heads/\(branch)^{commit}"]) }

    struct Entry: Equatable { var path: String; var branch: String?; var lock: String? }

    /// The repository's worktrees, the main one first.
    func worktrees() throws -> [Entry] {
        let said = try run(["worktree", "list", "--porcelain", "-z"])
        guard said.ok else { throw FolderRefusal(.unknown, "git could not list the worktrees of \(folder)") }
        var out: [Entry] = []
        for word in said.out.split(separator: "\0", omittingEmptySubsequences: true) {
            if word.hasPrefix("worktree ") { out.append(Entry(path: Self.real(String(word.dropFirst(9))))) }
            guard !out.isEmpty else { continue }
            if word.hasPrefix("branch refs/heads/") { out[out.count - 1].branch = String(word.dropFirst(18)) }
            if word == "locked" { out[out.count - 1].lock = "" }
            if word.hasPrefix("locked ") { out[out.count - 1].lock = String(word.dropFirst(7)) }
        }
        return out
    }

    /// What is half done in a checkout, by what git leaves there.
    static func operation(in gitDirectory: String) -> String? {
        let marks = [("rebase-merge", "rebase"), ("rebase-apply", "rebase"), ("MERGE_HEAD", "merge"), ("CHERRY_PICK_HEAD", "cherry-pick"),
                     ("REVERT_HEAD", "revert"), ("BISECT_LOG", "bisect"), ("index.lock", "git command")]
        return marks.first { FileManager.default.fileExists(atPath: gitDirectory + "/" + $0.0) }?.1
    }

    struct Changes: Equatable {
        var paths: [String] = []
        var print: String?
        /// Each path as it is now: its status and what its file is (size, time, mode); one the same at a
        /// run's start and end was not changed by it (red 12).
        var marks: [String: String] = [:]
    }

    /// What is changed and not committed, with the files nobody told git of.
    func changes(ignored: Bool = false) throws -> Changes {
        let said = try run(["status", "--porcelain=v1", "-z", "--untracked-files=all", "--ignore-submodules=none", "--no-renames"] + (ignored ? ["--ignored=matching"] : []))
        guard said.ok else { throw FolderRefusal(.unknown, "git could not say what is changed in \(folder)") }
        let top = (try self.top) ?? folder
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func feed(_ text: String) { for b in text.utf8 { hash = (hash ^ UInt64(b)) &* 0x100_0000_01b3 } }
        var paths: [String] = [], marks: [String: String] = [:]
        for entry in said.out.split(separator: "\0") where entry.utf8.count > 3 {
            let path = String(entry.dropFirst(3))
            paths.append(path)
            feed(String(entry))
            var mark = String(entry.prefix(2))
            var info = stat()
            if lstat(top + "/" + path, &info) == 0 {
                #if canImport(Darwin)
                let file = "\(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec) \(info.st_mode)"
                #else
                let file = "\(info.st_size) \(info.st_mtim.tv_sec).\(info.st_mtim.tv_nsec) \(info.st_mode)"
                #endif
                feed(file)
                mark += " " + file
            }
            marks[path] = mark
        }
        return Changes(paths: paths, print: paths.isEmpty ? nil : String(hash, radix: 16), marks: marks)
    }

    /// A remote something could be pushed to.
    // theirs: server/src/services/heartbeat/workspaces.ts#hasGitPushRemote at dadbc495
    var hasPushRemote: Bool {
        get throws {
            let names = try run(["remote"])
            for name in names.out.split(separator: "\n") where names.ok {
                if let url = try line(["remote", "get-url", "--push", "--", String(name)]), !url.isEmpty { return true }
            }
            return false
        }
    }

    // MARK: paths

    /// Where a path is, every link followed; as it was given when it is not there.
    static func real(_ path: String) -> String { resolved(path) ?? path }
    static func resolved(_ path: String) -> String? {
        guard let found = realpath(path, nil) else { return nil }
        defer { free(found) }
        return String(cString: found)
    }

    static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }
    static func isLink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }
    /// Something is there, a broken link too.
    static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }
    /// When a file's inode last changed, in seconds: set by the kernel, and set to now by anybody's `touch`.
    static func changed(_ path: String) -> Double? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        #if canImport(Darwin)
        return Double(info.st_ctimespec.tv_sec)
        #else
        return Double(info.st_ctim.tv_sec)
        #endif
    }

    static func device(_ path: String) -> Int? {
        var info = stat()
        return stat(path, &info) == 0 ? Int(info.st_dev) : nil
    }

    /// Where a run in `folder` works: the nearest folder above it that git begins at,
    /// or itself. No process: asked in a transaction too.
    static func spot(_ folder: String) -> FolderSpot {
        let real = Self.real(folder)
        var at = real
        while at != "/" && !at.isEmpty {
            if exists(at + "/.git") { return FolderSpot(at, checkout: true) }
            at = (at as NSString).deletingLastPathComponent
        }
        return FolderSpot(real, checkout: false)
    }

    /// The processes with something open in a folder, or working in it; nil when nobody can say.
    static func processes(in folder: String, but mine: Set<Int32> = []) -> [Int32]? {
        guard let all = try? FileManager.default.contentsOfDirectory(atPath: "/proc"), all.contains("self") else { return nil }
        let real = Self.real(folder)
        func inside(_ link: String) -> Bool {
            guard let to = try? FileManager.default.destinationOfSymbolicLink(atPath: link) else { return false }
            let path = to.hasSuffix(" (deleted)") ? String(to.dropLast(10)) : to
            return FolderPath.inside(path, real)
        }
        let me = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")
        /// git, asked by lampd itself, here or in another process: a look is nobody inside.
        func looking(_ pid: Int32) -> Bool {
            guard let stat = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8), let open = stat.firstIndex(of: "("), let close = stat.lastIndex(of: ")"),
                  stat[stat.index(after: open)..<close] == "git", let parent = stat[stat.index(after: close)...].split(separator: " ").dropFirst().first, let me else { return false }
            return (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(parent)/exe")) == me
        }
        return all.compactMap { Int32($0) }.filter { pid in
            guard !mine.contains(pid), !looking(pid) else { return false }
            let at = "/proc/\(pid)"
            if inside(at + "/cwd") || inside(at + "/exe") { return true }
            return ((try? FileManager.default.contentsOfDirectory(atPath: at + "/fd")) ?? []).contains { inside(at + "/fd/" + $0) }
        }.sorted()
    }
}
