// The session's life follows Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/acpx-engine/execute.ts and turn-sequence.ts at dadbc495: the
// handshake bounded apart from the turn, a turn cancelled by `session/cancel`, a message
// steered into the running turn, a permission never approved for nobody. MIT, Copyright (c)
// 2025 Paperclip AI. Changed: one run, one bridge; what it says is printed as the command
// line prints it, so every reader of a run reads it unchanged. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// `lampd task acp` (E-E33): Claude Code run over ACP, seen from outside as the command
/// line is. Its arguments after `--` are the very words the CLI engine would be run with;
/// what comes in on standard input is the CLI's stream-json, and what goes out is too:
/// Claude Code's raw messages as they are, the protocol's own lines beside them.
///
/// - a message while a turn runs waits for its end (`session/prompt` after it);
/// - a message with an interrupt is steered into the turn that runs (`_session/steering`);
/// - an interrupt alone cancels the turn that runs (`session/cancel`);
/// - every ask for permission is refused, as nobody is there to say yes;
/// - a mode the session says that is not the one asked ends the run.
public enum AcpRun {
    /// The bound of each step of the handshake, apart from any turn (theirs: 60 s).
    static let handshake: TimeInterval = 60
    /// The bound of a steer's answer (theirs: 10 s).
    static let steerWait: TimeInterval = 10
    /// How long the bridge is let go once its input is closed.
    static let closing: TimeInterval = 10

    public struct Words: Equatable {
        public var bridge: String
        public var node: String?
        public var claude: String
        public var rest: [String]
    }

    /// This program, which a run on the engine starts again as `lampd task acp`: by its file,
    /// never `/proc/self/exe`, which inside bubblewrap is bubblewrap.
    public static var here: String? {
        #if os(Linux)
        return try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")
        #else
        return Bundle.main.executablePath
        #endif
    }

    /// `--bridge b [--node n] --claude c -- <the CLI's words>`.
    public static func words(_ arguments: [String]) -> Words? {
        guard let split = arguments.firstIndex(of: "--") else { return nil }
        var bridge: String?, node: String?, claude: String?, i = 0
        let own = Array(arguments[..<split])
        while i + 1 < own.count {
            switch own[i] {
            case "--bridge": bridge = own[i + 1]
            case "--node": node = own[i + 1]
            case "--claude": claude = own[i + 1]
            default: return nil
            }
            i += 2
        }
        guard i == own.count, let bridge, let claude else { return nil }
        return Words(bridge: bridge, node: node, claude: claude, rest: Array(arguments[(split + 1)...]))
    }

    /// The command line of a run on ACP: the same words, behind lampd's.
    public static func arguments(bridge: String, node: String?, claude: String, cli: [String]) -> [String] {
        ["task", "acp", "--bridge", bridge] + (node.map { ["--node", $0] } ?? []) + ["--claude", claude, "--"] + cli
    }

    public static func main(_ arguments: [String], environment: [String: String]) -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        let out = AcpOutput()
        guard let words = words(arguments) else {
            out.line(AcpRecord.startupFailure("lampd task acp --bridge <path> [--node <path>] --claude <path> -- <claude's words>"))
            return 2
        }
        let plan: AcpPlan
        do { plan = try AcpPlan.read(words.rest) } catch {
            out.line(AcpRecord.startupFailure("\(error)"))
            return 2
        }
        var servers: [String: Any]?
        if let file = plan.mcpConfig {
            guard let data = FileManager.default.contents(atPath: file), let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                out.line(AcpRecord.startupFailure("the MCP file \(file) could not be read"))
                return 2
            }
            servers = root["mcpServers"] as? [String: Any] ?? [:]
        }
        var child = environment
        // The person's own Claude Code, the one the CLI engine runs: its version, its gate, its hooks.
        child["CLAUDE_CODE_EXECUTABLE"] = words.claude
        child["CLAUDE_AGENT_ACP_PROTOCOL"] = "v1"
        // The folder the run was started in, by its name for the session; the bridge starts where
        // this process is, never by that name again.
        let folder: String
        switch workingFolder() {
        case .success(let named): folder = named
        case .failure(let unnamed):
            out.line(AcpRecord.startupFailure(unnamed.description))
            return 2
        }
        let tool = words.node ?? words.bridge
        let spawned: RunSpawn
        do {
            spawned = try RunSpawn.start(tool, words.node == nil ? [] : [words.bridge], directory: nil, environment: child, ownGroup: false)
        } catch let failure as RunSpawn.Failure {
            out.line(AcpRecord.startupFailure(unstarted(tool, code: failure.code, in: folder)))
            return 2
        } catch {
            out.line(AcpRecord.startupFailure("\(tool) could not be started in \(folder): \(error)"))
            return 2
        }
        let driver = AcpDriver(channel: AcpChannel(input: spawned.input), plan: plan, servers: servers, out: out, folder: folder)
        let code = driver.run(spawned)
        return code
    }
}

extension AcpRun {
    /// Why the folder a run is in cannot be given to the bridge by name: said with the name its
    /// process has for it, so that what is missing is the folder and never a program.
    public struct Unnamed: Error, Equatable, CustomStringConvertible {
        public var description: String
    }

    /// The folder this process is in, by name: what getcwd says, or, when it cannot say, where
    /// `/proc` says this process is. A run masked by bubblewrap starts in its folder by its
    /// descriptor (`--chdir /proc/self/fd/3`): the folder is then outside the new root's tree,
    /// glibc's getcwd refuses its «(unreachable)/…», and Foundation says "".
    public static func workingFolder() -> Result<String, Unnamed> {
        folder(said: FileManager.default.currentDirectoryPath,
               link: try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/cwd"), isHere: isHere)
    }

    /// - Parameters:
    ///   - said: what getcwd says ("" when it cannot).
    ///   - link: where `/proc/self/cwd` leads, nil without one.
    ///   - isHere: whether a path is the very folder this process is in.
    static func folder(said: String, link: String?, isHere: (String) -> Bool) -> Result<String, Unnamed> {
        if said.hasPrefix("/"), isHere(said) { return .success(said) }
        guard let link, link.hasPrefix("/") else {
            return .failure(Unnamed(description: "the folder this run was started in cannot be named: its process is in a folder that has no path"))
        }
        let deleted = " (deleted)"
        if link.hasSuffix(deleted), !isHere(link) {
            return .failure(Unnamed(description: "the folder this run was started in, \(link.dropLast(deleted.count)), is no longer there"))
        }
        guard isHere(link) else {
            return .failure(Unnamed(description: "the folder this run was started in cannot be named: \(link) is not the folder its process is in"))
        }
        return .success(link)
    }

    /// The same file as the folder this process is in.
    static func isHere(_ path: String) -> Bool {
        var named = stat(), here = stat()
        return stat(path, &named) == 0 && stat(".", &here) == 0 && named.st_dev == here.st_dev && named.st_ino == here.st_ino
    }

    /// Why the bridge did not start, with what is there and what is not.
    static func unstarted(_ tool: String, code: Int32, in folder: String) -> String {
        let why = "\(tool) could not be started in \(folder): \(String(cString: strerror(code)))"
        guard code == ENOENT else { return why }
        guard FileManager.default.fileExists(atPath: tool) else { return why + " (\(tool) is not there)" }
        return why + " (\(tool) is there: what is missing is what it needs to start, such as the interpreter its first line names)"
    }
}

/// Lines to standard output, whole, one writer at a time.
final class AcpOutput: @unchecked Sendable {
    private let lock = NSLock()

    func line(_ object: [String: Any]) {
        guard let data = AcpChannel.encode(object) else { return }
        lock.lock()
        defer { lock.unlock() }
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = posixWrite(1, raw.baseAddress! + offset, raw.count - offset)
                if count < 0, errno == EINTR || errno == EAGAIN { continue }
                if count <= 0 { return }
                offset += count
            }
        }
    }
}
