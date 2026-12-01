// What makes the ACP engine unavailable follows Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/acp.ts at dadbc495, `claudeAcpUnavailableReason`
// and `resolveClaudeAcpCommand`: the bridge's command found or not, local confinement left to
// the CLI engine. MIT, Copyright (c) 2025 Paperclip AI. Changed: the bridge is pinned and its
// version asked; no remote target. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// Where the ACP engine's parts are on this machine (E-N8): `lampd` itself, which speaks for the
/// run, the bridge, and the `node` that runs it.
public struct AcpLaunch: Equatable, Sendable {
    public var lampd: String
    public var bridge: String
    public var node: String?

    /// The cause of a run the ACP engine could not start: nothing was done.
    public static let cause = "engine_unavailable"

    public init(lampd: String, bridge: String, node: String?) {
        self.lampd = lampd
        self.bridge = bridge
        self.node = node
    }

    // theirs: packages/adapters/claude-local/src/server/acp.ts#claudeAcpUnavailableReason at dadbc495
    /// The parts, or why the engine cannot be had here, in the person's words.
    /// - Parameter version: what a bridge says its version is.
    public static func find(lampd: String?, environment: [String: String],
                            version: (AcpLaunch) -> String? = AcpLaunch.version) -> Result<AcpLaunch, AcpUnavailable> {
        guard let lampd, !lampd.isEmpty else { return .failure(.init("lampd does not know where it is itself.")) }
        guard let bridge = own(environment: environment).flatMap({ TaskRunner.isProgram($0) ? $0 : nil })
                ?? TaskRunner.locate(AcpBridge.program, environment: environment) else {
            return .failure(.init("\(AcpBridge.program) is not on this machine."))
        }
        var node: String?
        if isNodeScript(bridge) {
            guard let found = TaskRunner.locate("node", environment: environment) else {
                return .failure(.init("\(AcpBridge.program) is a node program, and node is not on this machine."))
            }
            node = found
        }
        let launch = AcpLaunch(lampd: lampd, bridge: bridge, node: node)
        if let problem = AcpBridge.problem(version: version(launch)) { return .failure(.init(problem)) }
        return .success(launch)
    }

    /// Where `Scripts/lampd-install.sh` puts it, lampd's own (`Scripts/acp-bridge-install.sh`):
    /// looked at first, then the `PATH`.
    public static func own(environment: [String: String]) -> String? {
        environment["HOME"].map { $0 + "/.local/lib/lampd/acp/node_modules/.bin/" + AcpBridge.program }
    }

    /// Its first line names node.
    static func isNodeScript(_ path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        let head = String(decoding: handle.readData(ofLength: 128), as: UTF8.self)
        return head.hasPrefix("#!") && (head.split(separator: "\n").first ?? "").contains("node")
    }

    /// What the bridge says of its version, asked each time: it may have been changed since.
    public static func version(_ launch: AcpLaunch) -> String? {
        let (tool, words) = launch.node.map { ($0, [launch.bridge, "--version"]) } ?? (launch.bridge, ["--version"])
        guard let said = try? Command.run(tool, words, deadline: TaskRunner.versionDeadline), said.succeeded else { return nil }
        return said.output.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").last.map(String.init)
    }

    /// A run's command line on this engine: lampd's words, then the CLI's.
    public func wrap(_ invocation: TaskInvocation, claude: String) -> TaskInvocation {
        var out = invocation
        out.tool = lampd
        out.arguments = AcpRun.arguments(bridge: bridge, node: node, claude: claude, cli: invocation.arguments)
        return out
    }

    /// What a confined run on this engine reads besides the command line's: lampd's own
    /// program, the bridge's whole package (its `node_modules`), and node; each where its link
    /// is and where it leads, read only.
    public static func confinedPaths(_ invocation: TaskInvocation) -> [RunConfinement.Path] {
        guard let words = AcpRun.words(Array(invocation.arguments.drop { $0 != "--bridge" }.prefix { $0 != "--" }) + ["--"]) else { return [] }
        func both(_ path: String) -> [String] {
            let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            return Array(Set([(path as NSString).deletingLastPathComponent, (real as NSString).deletingLastPathComponent]))
        }
        /// The package a script is in, with what it needs beside it: its `node_modules`.
        func package(_ path: String) -> [String] {
            var at = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            while at != "/" {
                if (at as NSString).lastPathComponent == "node_modules" { return [at] }
                at = (at as NSString).deletingLastPathComponent
            }
            return both(path)
        }
        let folders = both(invocation.tool) + package(words.bridge) + both(words.bridge) + (words.node.map(both) ?? [])
        return Array(Set(folders)).sorted().map { RunConfinement.Path($0, writable: false) }
    }

    /// Whether a command line is a run's on this engine.
    public static func isAcp(_ invocation: TaskInvocation) -> Bool {
        invocation.arguments.starts(with: ["task", "acp"]) && invocation.arguments.contains("stream-json")
    }
}

/// Why the ACP engine is not here: said with what to do, and never answered with the CLI.
public struct AcpUnavailable: Error, Equatable, Sendable, CustomStringConvertible {
    public var why: String
    public init(_ why: String) { self.why = why }
    public var description: String { ClaudeEngine.unavailable(why) }
}
