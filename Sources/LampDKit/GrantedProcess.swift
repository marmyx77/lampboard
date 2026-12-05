import Foundation
import LampBoardCore

/// A run's process with what its role was granted: its permissions, its folders, its
/// MCP servers, its confinement (E-E5, E-E11, E-E31). Around any process.
struct GrantedProcess: TaskProcess {
    let inner: TaskProcess
    let grant: RunGrant
    let home: String
    /// Where a run's private files are: one of `lampd`'s own, never the project's.
    let privateFolder: String
    /// What a confined run needs of lampd to speak to it (E-E31, the rehearsal's R2): its binary
    /// and the link to it, read only; its state, where the Registro and the store are; its
    /// configuration, read only; and what of it is never seen, covered as `RunMask` covers it.
    var lampd: Lampd? = nil
    var bwrap: () -> String? = GrantedProcess.locate

    struct Lampd {
        var paths: [RunConfinement.Path]
        var hidden: RunMask.Hidden

        static func of(_ paths: LampDPaths, selfPath: String, home: String, environment: [String: String]) -> Lampd {
            var out: [RunConfinement.Path] = [.init(home + "/.local/bin", writable: false)]
            if selfPath.hasPrefix("/") {
                out.append(.init((selfPath as NSString).deletingLastPathComponent, writable: false))
                let real = URL(fileURLWithPath: selfPath).resolvingSymlinksInPath().path
                out.append(.init((real as NSString).deletingLastPathComponent, writable: false))
            }
            out += [.init(paths.stateDirectory, writable: true), .init(paths.configDirectory, writable: false)]
            return Lampd(paths: out, hidden: RunMask.hidden(paths, environment: environment))
        }
    }

    /// What a confined Gemini run reads and keeps (T-L10): its account folder, where it keeps its
    /// conversations and its sign-in, writable as Claude Code's is; what decides what it may do
    /// there (`settings.json`, `.env`, its policies) read only; its program's whole package and
    /// the `node` that runs it, read only.
    static func geminiPaths(tool: String, home: String, environment: [String: String]) -> [RunConfinement.Path] {
        let account = environment["GEMINI_CLI_HOME"].map { $0 + "/.gemini" } ?? home + "/.gemini"
        var out: [RunConfinement.Path] = [.init(account, writable: true)]
        out += ["settings.json", ".env", "policies", "trustedFolders.json", "extensions"].map { .init(account + "/" + $0, writable: false) }
        func package(_ path: String) -> String {
            var at = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            while at != "/" {
                if (at as NSString).lastPathComponent == "node_modules" { return at }
                at = (at as NSString).deletingLastPathComponent
            }
            return (URL(fileURLWithPath: path).resolvingSymlinksInPath().path as NSString).deletingLastPathComponent
        }
        out.append(.init(package(tool), writable: false))
        if let node = TaskRunner.locate("node", environment: environment) {
            out.append(.init((node as NSString).deletingLastPathComponent, writable: false))
            out.append(.init((URL(fileURLWithPath: node).resolvingSymlinksInPath().path as NSString).deletingLastPathComponent, writable: false))
        }
        out.append(.init(home + "/.gitconfig", writable: false))
        return out
    }

    static func locate() -> String? { locate(in: ["/usr/bin/bwrap", "/bin/bwrap", "/usr/local/bin/bwrap"]) }

    /// The first that can be read and run: one that cannot is none.
    static func locate(in candidates: [String]) -> String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) && FileManager.default.isReadableFile(atPath: $0) }
    }

    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        var granted = invocation, notes: [String] = []
        // Whose words a grant is said in: what made the run says (Gemini's stream is stream-json too).
        let isGemini = invocation.adapter == .gemini
        let isClaude = invocation.adapter == .claude
        var mcpFile: String?
        defer { if let mcpFile { try? FileManager.default.removeItem(atPath: mcpFile) } }
        if isClaude {
            granted.arguments = grant.applied(to: granted.arguments)
            if let names = grant.mcp {
                let config = (invocation.environment["CLAUDE_CONFIG_DIR"] ?? nil)
                let (file, missing) = try RunMCP.write(names, account: config, home: home, folder: privateFolder)
                mcpFile = file
                granted.arguments += (granted.arguments.contains("--strict-mcp-config") ? [] : ["--strict-mcp-config"]) + ["--mcp-config", file]
                notes += missing.map { "the MCP server «\($0)» is not one its account has: the run goes on without" }
            }
        }
        if isGemini { granted.arguments = GeminiInvocation.granted(granted.arguments, grant) }
        if invocation.adapter == .nous { granted.arguments = NousInvocation.granted(granted.arguments, grant) }
        // Confined by bubblewrap, whichever the agent; one that cannot be is not started (fail closed).
        if grant.confine == .folder { granted = try confined(granted, isClaude: isClaude, isGemini: isGemini, mcpFile: mcpFile) }
        var output = try inner.run(granted, deadline: deadline, line: line)
        output.notes = notes + output.notes
        return output
    }

    private func confined(_ invocation: TaskInvocation, isClaude: Bool, isGemini: Bool = false, mcpFile: String?) throws -> TaskInvocation {
        #if os(Linux)
        guard let bwrap = bwrap() else { throw RunConfinement.Problem.notHere("its role writes only in its folder, and bubblewrap is not on this machine: it is not started") }
        var paths = grant.folders.map { RunConfinement.Path($0, writable: true) }
        if isClaude {
            // Its account: it signs its requests and keeps its conversation there.
            if let config = invocation.environment["CLAUDE_CONFIG_DIR"] ?? nil { paths.append(.init(config, writable: true)) } else {
                paths += [.init(home + "/.claude", writable: true), .init(home + "/.claude.json", writable: true)]
            }
            paths += [.init(home + "/.local/share/claude", writable: false), .init(home + "/.local/bin", writable: false), .init(home + "/.gitconfig", writable: false)]
        }
        if isGemini { paths += Self.geminiPaths(tool: invocation.tool, home: home, environment: ProcessInfo.processInfo.environment) }
        if invocation.adapter == .nous { paths += Self.nousPaths(tool: invocation.tool, home: home, environment: invocation.environment) }
        if let mcpFile { paths.append(.init(mcpFile, writable: false)) }
        if let lampd { paths += lampd.paths }
        // On ACP (E-E33): lampd, which speaks for the run, the bridge's package and node, read
        // only; confined as the command line is, where theirs leaves ACP unconfined.
        if AcpLaunch.isAcp(invocation) { paths += AcpLaunch.confinedPaths(invocation) }
        if let scratch = invocation.environment[RunVariables.scratch] ?? nil { paths.append(.init(scratch, writable: true)) }
        // Its role's home, lampd's own folder for it (E-K6).
        if let home = invocation.environment[AgentHome.variable] ?? nil, home.hasPrefix("/") { paths.append(.init(home, writable: true)) }
        let fm = FileManager.default
        var out = invocation
        out.tool = bwrap
        out.arguments = try RunConfinement(folder: invocation.directory, paths: paths)
            .arguments(tool: invocation.tool, directory: invocation.directory, exists: { fm.fileExists(atPath: $0) }, link: {
                guard (try? fm.destinationOfSymbolicLink(atPath: $0)) != nil else { return nil }
                return URL(fileURLWithPath: $0).resolvingSymlinksInPath().path
            }) + invocation.arguments
        // Its folder bound from the descriptor opened once, never from its name again (verifier three).
        let folder = invocation.directory.count > 1 && invocation.directory.hasSuffix("/") ? String(invocation.directory.dropLast()) : invocation.directory
        if let at = (0..<max(0, out.arguments.count - 2)).first(where: { out.arguments[$0] == "--bind" && out.arguments[$0 + 1] == folder && out.arguments[$0 + 2] == folder }) {
            out.arguments[at + 1] = "/proc/self/fd/\(RunSpawn.folderDescriptor)"
        }
        // lampd's secrets stay out of sight inside its state, as outside a confinement.
        if let hidden = lampd?.hidden, let at = out.arguments.firstIndex(of: "--chdir") {
            func isFolder(_ path: String) -> Bool { var directory: ObjCBool = false; return fm.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue }
            let mounted = Set(paths.map(\.path))
            let inside = { (path: String) in mounted.contains { path == $0 || path.hasPrefix($0 + "/") } }
            var cover: [String] = []
            for folder in hidden.folders where isFolder(folder) && inside(folder) { cover += ["--tmpfs", folder] }
            for file in hidden.files where fm.fileExists(atPath: file) && !isFolder(file) && inside(file) { cover += ["--ro-bind", "/dev/null", file] }
            out.arguments.insert(contentsOf: cover, at: at)
        }
        return out
        #else
        throw RunConfinement.Problem.notHere("its role writes only in its folder, and that is kept only on Linux: it is not started")
        #endif
    }
}

/// The MCP servers of one run: a file of its own that nobody else reads.
enum RunMCP {
    /// - Returns: the file, and the names its account does not have.
    static func write(_ names: [String], account: String?, home: String, folder: String) throws -> (file: String, missing: [String]) {
        let known = servers(account: account, home: home)
        let chosen = known.filter { names.contains($0.key) }
        try LampDPaths.makeDirectory(folder)
        let file = "\(folder)/mcp-\(UUID().uuidString).json"
        let data = try JSONSerialization.data(withJSONObject: ["mcpServers": chosen], options: [.sortedKeys])
        guard FileManager.default.createFile(atPath: file, contents: data, attributes: [.posixPermissions: 0o600]) else { throw RunSpawn.Failure(code: 5) }
        return (file, names.filter { known[$0] == nil })
    }

    /// What the account has, for every project of it.
    static func servers(account: String?, home: String) -> [String: Any] {
        let file = account.map { $0 + "/.claude.json" } ?? home + "/.claude.json"
        guard let data = FileManager.default.contents(atPath: file), let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        return root["mcpServers"] as? [String: Any] ?? [:]
    }
}
