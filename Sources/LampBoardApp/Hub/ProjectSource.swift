import Foundation
import LampBoardCore

/// Where the Hub reads a session's project (D156): the disk here, or the
/// panel's own ssh there, one shared connection per machine. Every call runs off
/// the main actor and answers nothing rather than something outside the folder.
struct ProjectSource: Sendable, Equatable {

    struct Entry: Equatable, Sendable, Identifiable {
        let name: String
        let isFolder: Bool
        var id: String { name }
    }

    let root: String
    let host: String?

    var isRemote: Bool { host != nil }

    // MARK: - Asking

    func list(_ relative: String?) async -> [Entry] {
        if let relative, ProjectAccess.relative(relative) == nil { return [] }
        if let host {
            guard let script = RemoteProject.list(root: root, relative: relative),
                  let out = await Self.ssh(host, script) else { return [] }
            return Self.sorted(RemoteProject.entries(out).map { Entry(name: $0.name, isFolder: $0.isFolder) })
        }
        guard let folder = resolved(relative) else { return [] }
        let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder),
                                                                  includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? []
        return Self.sorted(urls.map { url in
            Entry(name: url.lastPathComponent, isFolder: (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true)
        })
    }

    func read(_ relative: String) async -> Data? {
        guard ProjectAccess.relative(relative) != nil else { return nil }
        if let host {
            guard let script = RemoteProject.read(root: root, relative: relative) else { return nil }
            return await Self.ssh(host, script).map { Data($0.utf8) }
        }
        let url = URL(fileURLWithPath: root).appendingPathComponent(relative)
        guard let real = resolved(relative), (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
              let handle = FileHandle(forReadingAtPath: real) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: ProjectAccess.previewBytes)
    }

    func gitStatus() async -> [String: String] {
        let out: String?
        if let host { out = await Self.ssh(host, RemoteProject.gitStatus(root: root)) }
        else { out = await Self.run("/usr/bin/git", ["-C", root, "status", "--porcelain=v1"]) }
        return GitStatus.parse(out ?? "")
    }

    func search(_ query: String) async -> [SearchHits.Hit] {
        guard let script = RemoteProject.search(root: root, query: query) else { return [] }
        let out = host != nil ? await Self.ssh(host!, script) : await Self.run("/bin/sh", ["-c", script])
        return SearchHits.parse(out ?? "")
    }

    /// Copies files into the project's attachments (P11), each under a name of
    /// its own, by one script here and there; the names it took, in order.
    func attach(_ files: [URL]) async -> [String] {
        let listing = host != nil ? await Self.ssh(host!, RemoteProject.attachments(root: root))
                                  : await Self.run("/bin/sh", ["-c", RemoteProject.attachments(root: root)])
        var taken = Set((listing ?? "").split(separator: "\n").map(String.init))
        var names: [String] = []
        for file in files {
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe), data.count <= Self.mostAttached else { continue }
            let name = ProjectAttachments.attachmentName(file.lastPathComponent, taken: taken)
            guard let script = RemoteProject.attach(root: root, name: name) else { continue }
            let done = host != nil ? await Self.ssh(host!, script, input: data) : await Self.run("/bin/sh", ["-c", script], input: data)
            guard done != nil else { continue }
            taken.insert(name)
            names.append(name)
        }
        return names
    }

    /// The largest file attached: an image or a log, not a disk image.
    static let mostAttached = 20 * 1024 * 1024

    /// The real path of a folder or file in the project, or `nil` when it leads out.
    private func resolved(_ relative: String?) -> String? {
        let realRoot = URL(fileURLWithPath: root).resolvingSymlinksInPath().path
        let url = relative.map { URL(fileURLWithPath: root).appendingPathComponent($0) } ?? URL(fileURLWithPath: root)
        let real = url.resolvingSymlinksInPath().path
        return ProjectAccess.isInside(real, root: realRoot) ? real : nil
    }

    private static func sorted(_ entries: [Entry]) -> [Entry] {
        ProjectFiles.sorted(entries.map { ($0.name, $0.isFolder) })
            .map { Entry(name: $0.name, isFolder: $0.isFolder) }
    }

    // MARK: - Processes

    /// One level of another machine's folders, for a form's «Browse…»; `nil`
    /// when it cannot be read.
    static func browse(host: String, path: String?) async -> RemoteFolders.Listing? {
        guard let script = RemoteFolders.list(path),
              let answer = await ssh(host, NewSession.posix(script)) else { return nil }
        return RemoteFolders.parse(answer)
    }

    /// One connection per machine, shared and kept a minute: the tree, a file
    /// and git status are three questions, not three logins.
    static func ssh(_ host: String, _ script: String, input: Data? = nil) async -> String? {
        await sshData(host, script, input: input).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The same, as bytes: a transcript's chunk can end inside a character, and
    /// decoding it would move the index's offset (M7).
    static func sshData(_ host: String, _ script: String, input: Data? = nil) async -> Data? {
        guard RemoteHostList.isUsable(host), !host.hasPrefix("-") else { return nil }
        // The tests' machine: the whole script, in its home as that machine resolves it, or nothing.
        guard let script = await HubTestNode.prepared(script, to: host) else { return nil }
        return await rawSSH(host, script, input: input)
    }

    /// The script as it is, to the machine: `sshData`'s road, and the tests' resolution of its home.
    static func rawSSH(_ host: String, _ script: String, input: Data? = nil) async -> Data? {
        guard RemoteHostList.isUsable(host), !host.hasPrefix("-") else { return nil }
        // Short on purpose: a socket path is at most 104 bytes, and macOS's own
        // temporary folder plus the hash is longer (measured, 10 October 2026).
        let control = "/tmp/lb-\(getuid())-%C"
        let args = SSHHardening.options + ["-o", "ConnectTimeout=8", "-o", "ControlMaster=auto",
                                          "-o", "ControlPath=\(control)", "-o", "ControlPersist=60",
                                          "-T", "--", host, script]
        return await runData("/usr/bin/ssh", args, input: input)
    }

    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval = 15, input: Data? = nil) async -> String? {
        await runData(executable, arguments, timeout: timeout, input: input).map { String(decoding: $0, as: UTF8.self) }
    }

    static func runData(_ executable: String, _ arguments: [String], timeout: TimeInterval = 15, input: Data? = nil) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                let feed = input.map { _ in Pipe() }
                process.standardInput = feed ?? FileHandle.nullDevice
                guard (try? process.run()) != nil else { return continuation.resume(returning: nil) }
                if let feed, let input {
                    // Written apart from the reading below: a large file and a full
                    // output pipe would otherwise wait on each other.
                    // A tool that exits before reading it all must not take the
                    // app with it: no SIGPIPE, and the throwing write (as `Command`).
                    _ = fcntl(feed.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                    DispatchQueue.global(qos: .userInitiated).async {
                        try? feed.fileHandleForWriting.write(contentsOf: input)
                        try? feed.fileHandleForWriting.close()
                    }
                }
                let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                timer.cancel()
                continuation.resume(returning: process.terminationStatus == 0 ? data : nil)
            }
        }
    }
}

/// A machine of the tests' own (fake home only): its name in the sheets, and the home
/// its lampd works in there, so that a test reaches a lampd of its build in a home of
/// its own and never the machine's. Nothing else knows it: no tunnel, no probe.
enum HubTestNode {
    private static func said(_ name: String) -> String? {
        guard AppConfig.isUsingHomeOverride, let value = ProcessInfo.processInfo.environment[name], !value.isEmpty else { return nil }
        return value
    }

    static var host: String? { said("LAMPBOARD_TEST_NODE_HOST").flatMap { RemoteHostList.isUsable($0) ? $0 : nil } }
    /// Only a folder of /tmp, standardized: a test's home, never a person's.
    static var home: String? { said("LAMPBOARD_TEST_NODE_HOME").flatMap(NewSession.testHome) }

    /// Whether a host is the tests' own: only `ProjectSource.sshData` may reach it, in its home.
    static func isTestHost(_ host: String) -> Bool { host == self.host }

    /// A machine the Hub may send to: one whose lampd answers its tunnel, or the tests' own,
    /// which has no tunnel and is reached on its Mac link alone.
    static func reachable(_ host: String, healthy: Set<String>?) -> Bool { healthy?.contains(host) == true || isTestHost(host) }

    /// The tests' Mac link there: its lampd's `mac-link` in its home, with no tunnel
    /// and no forward; `systemd-run` and `systemctl` named as the home's own `bin/refused`,
    /// so that nothing it is asked starts a unit on that machine.
    static let linkScript = #"PATH=/nonexistent "$HOME/.local/bin/lampd" mac-link; exec tail -f /dev/null"#
    /// Before every script there: `systemd-run` and `systemctl` are the home's `bin/refused`,
    /// which writes what it was asked and starts nothing.
    static let fence = "export LAMPD_SYSTEMD_RUN=\"$HOME/bin/refused\" LAMPD_SYSTEMCTL=\"$HOME/bin/refused\"\n"

    private static let resolved = ResolvedHomes()

    /// Its home as that machine resolves it, asked once: nil when the home is no test's,
    /// or a link out of /tmp, or the machine said nothing.
    static func resolvedHome(for host: String) async -> String? {
        guard isTestHost(host), let home else { return nil }
        if let had = resolved.get(host) { return had }
        let real = await ProjectSource.rawSSH(host, NewSession.realpathScript(home)).map { String(decoding: $0, as: UTF8.self) }
        guard let checked = NewSession.resolvedTestHome(home, real: real) else { return nil }
        resolved.set(host, checked)
        return checked
    }

    /// What goes to a machine: to the tests' one, the whole script under `sh` in its home,
    /// so its login shell expands nothing in the person's; nil when that home will not do.
    static func prepared(_ script: String, to host: String) async -> String? {
        guard isTestHost(host) else { return script }
        guard let home = await resolvedHome(for: host) else { return nil }
        return NewSession.inHome(home, fence + script)
    }

    private final class ResolvedHomes: @unchecked Sendable {
        private let lock = NSLock()
        private var homes: [String: String] = [:]
        func get(_ host: String) -> String? { lock.lock(); defer { lock.unlock() }; return homes[host] }
        func set(_ host: String, _ home: String) { lock.lock(); homes[host] = home; lock.unlock() }
    }
}
