// Ported from Paperclip (github.com/paperclipai/paperclip), server/src/services/workspace-runtime.ts
// at dadbc495 (`resolveWorkspaceRuntimeReadinessTimeoutSec`, `looksLikeWorkspaceDevServerCommand`,
// `renderWorkspaceTemplate`'s data, the service entries of `listConfiguredRuntimeServiceEntries`),
// server/src/services/runtime-service-env.ts (`sanitizeRuntimeServiceBaseEnv`) and
// packages/adapter-utils/src/server-utils.ts (`renderTemplate`). MIT, Copyright (c) 2025 Paperclip AI.
// Changed: one file a project declares, read whole and refused whole; a port is always loopback; the
// setup is the person's to let (D411). E-K7. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// What a project declares it needs around a run (E-K7): the commands that make its folder ready
/// and those that undo it, and the services a run reaches, each on a port of its own.
public struct WorkspaceSetup: Codable, Equatable, Sendable {

    public struct Readiness: Codable, Equatable, Sendable {
        /// `http`: a GET answered 2xx or 3xx; `tcp`: a connection taken; `none`: started is ready.
        public var type: String
        public var path: String?
        public var urlTemplate: String?
        public var timeoutSec: Int?
        public var intervalMs: Int?
    }

    public struct Service: Codable, Equatable, Sendable {
        public var name: String
        public var command: String
        /// Nil for a port lampd gives (`auto`); a number the project asks for.
        public var port: Int?
        public var readiness: Readiness
        public var env: [String: String]
    }

    public var provision: [String]
    public var teardown: [String]
    public var services: [Service]
    /// Seconds one command may take.
    public var commandTimeoutSec: Int
    /// Each role has a home of lampd's own with a working copy of its files (E-K6).
    public var agentHome: Bool = false

    /// Where a project declares it, in its folder.
    public static let file = ".lampboard/workspace.json"
    public static let maxCommands = 16, maxServices = 8, maxCommandChars = 4000, defaultCommandTimeout = 600

    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public let description: String
        init(_ description: String) { self.description = description }
    }

    // MARK: reading

    /// The file's words, whole or refused: a part that cannot be read is never left out quietly.
    public static func parse(_ data: Data) throws -> WorkspaceSetup {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Refusal("the setup is not a JSON object") }
        let known: Set<String> = ["provision", "teardown", "services", "commandTimeoutSec", "agentHome"]
        if let odd = root.keys.sorted().first(where: { !known.contains($0) }) { throw Refusal("the setup does not know «\(odd)»") }
        func commands(_ key: String) throws -> [String] {
            guard let raw = root[key] else { return [] }
            let list = (raw as? String).map { [$0] } ?? (raw as? [Any])
            guard let list, let out = list as? [String] else { throw Refusal("\(key) is a command or a list of commands") }
            let trimmed = out.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if trimmed.count > maxCommands { throw Refusal("\(key) has more than \(maxCommands) commands") }
            if let bad = trimmed.first(where: { $0.isEmpty || $0.count > maxCommandChars || $0.contains("\u{0}") }) {
                throw Refusal("\(key) has a command that is empty or longer than \(maxCommandChars) characters: «\(bad.prefix(40))»")
            }
            return trimmed
        }
        let timeout = root["commandTimeoutSec"].map { $0 as? Int } ?? defaultCommandTimeout
        guard let timeout, (1...3600).contains(timeout) else { throw Refusal("commandTimeoutSec is seconds between 1 and 3600") }
        let raw = root["services"] ?? []
        guard let list = raw as? [Any] else { throw Refusal("services is a list") }
        if list.count > maxServices { throw Refusal("more than \(maxServices) services") }
        let services = try list.map { try service($0) }
        if let dup = Dictionary(grouping: services, by: \.name).first(where: { $0.value.count > 1 })?.key { throw Refusal("two services are named «\(dup)»") }
        let fixed = services.compactMap(\.port)
        if Set(fixed).count != fixed.count { throw Refusal("two services ask for the same port") }
        let home = root["agentHome"] ?? false
        guard let home = home as? Bool else { throw Refusal("agentHome is true or false") }
        let setup = WorkspaceSetup(provision: try commands("provision"), teardown: try commands("teardown"), services: services, commandTimeoutSec: timeout, agentHome: home)
        if setup.isEmpty { throw Refusal("the setup has no command, no service and no home") }
        return setup
    }

    // theirs: server/src/services/workspace-runtime.ts#listConfiguredRuntimeServiceEntries at dadbc495
    private static func service(_ raw: Any) throws -> Service {
        guard let o = raw as? [String: Any] else { throw Refusal("a service is an object") }
        let known: Set<String> = ["name", "command", "port", "readiness", "env"]
        if let odd = o.keys.sorted().first(where: { !known.contains($0) }) { throw Refusal("a service does not know «\(odd)»") }
        guard let name = o["name"] as? String, isName(name) else { throw Refusal("a service has a name of small letters, digits and dashes") }
        guard let command = (o["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty,
              command.count <= maxCommandChars, !command.contains("\u{0}") else { throw Refusal("\(name) has no command, or one too long") }
        var port: Int?
        let rawPort = o["port"]
        if rawPort == nil || (rawPort as? String) == "auto" || ((rawPort as? [String: Any])?["type"] as? String) == "auto" {
            port = nil
        } else if let n = rawPort as? Int, !(rawPort is Bool) {
            guard (1024...65535).contains(n) else { throw Refusal("\(name)'s port is between 1024 and 65535") }
            port = n
        } else { throw Refusal("\(name)'s port is auto or a number") }
        var readiness = Readiness(type: "none")
        if let r = o["readiness"] {
            guard let r = r as? [String: Any], let type = r["type"] as? String, ["http", "tcp", "none"].contains(type) else { throw Refusal("\(name)'s readiness is http, tcp or none") }
            let known: Set<String> = ["type", "path", "urlTemplate", "timeoutSec", "intervalMs"]
            if let odd = r.keys.sorted().first(where: { !known.contains($0) }) { throw Refusal("\(name)'s readiness does not know «\(odd)»") }
            readiness = Readiness(type: type, path: r["path"] as? String, urlTemplate: r["urlTemplate"] as? String,
                                  timeoutSec: r["timeoutSec"] as? Int, intervalMs: r["intervalMs"] as? Int)
            if let path = readiness.path, !path.hasPrefix("/") || path.count > 500 { throw Refusal("\(name)'s readiness path begins with /") }
            if let t = readiness.timeoutSec, !(0...600).contains(t) { throw Refusal("\(name)'s readiness waits at most 600 seconds") }
        }
        let rawEnv = o["env"] ?? [String: String]()
        guard let env = rawEnv as? [String: String] else { throw Refusal("\(name)'s env is names and words") }
        if let bad = env.keys.first(where: { $0.range(of: #"^[A-Za-z_][A-Za-z0-9_]{0,63}$"#, options: .regularExpression) == nil || isOwnName($0) }) {
            throw Refusal("\(name)'s env cannot set «\(bad)»")
        }
        return Service(name: name, command: command, port: port, readiness: readiness, env: env)
    }

    static func isName(_ s: String) -> Bool {
        s.count <= 40 && s.range(of: #"^[a-z0-9]+(?:-[a-z0-9]+)*$"#, options: .regularExpression) != nil
    }

    /// A name lampd says of itself: never the project's to set.
    static func isOwnName(_ name: String) -> Bool {
        let up = name.uppercased()
        return up.hasPrefix("LAMPBOARD_") || up.hasPrefix("LAMPD_") || RunVariables.isOwn(up)
    }

    public var isEmpty: Bool { provision.isEmpty && teardown.isEmpty && services.isEmpty && !agentHome }

    /// What the person let, as one word: the setup's canonical JSON, hashed.
    public var digest: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(self)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The digest of a file's bytes as the project has them now; nil when there is none.
    public static func fileDigest(folder: String) -> (digest: String, setup: WorkspaceSetup?, problem: String?)? {
        guard let data = FileManager.default.contents(atPath: (folder as NSString).appendingPathComponent(file)) else { return nil }
        do {
            let setup = try parse(data)
            return (setup.digest, setup, nil)
        } catch {
            return (SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), nil, "\(error)")
        }
    }

    // MARK: running it

    // theirs: server/src/services/workspace-runtime.ts#looksLikeWorkspaceDevServerCommand at dadbc495
    static func looksLikeDevServer(_ command: String) -> Bool {
        command.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .range(of: #"(?:^|\s)(?:pnpm|npm|yarn|bun)\s+(?:run\s+)?dev(?:\s|$)"#, options: .regularExpression) != nil
    }

    // theirs: server/src/services/workspace-runtime.ts#resolveWorkspaceRuntimeReadinessTimeoutSec at dadbc495
    /// How long a service is waited for: what it says, else 90 seconds for a dev server and 30 for the rest.
    static func readinessTimeout(_ service: Service) -> Int {
        if let explicit = service.readiness.timeoutSec, explicit > 0 { return max(1, explicit) }
        return looksLikeDevServer(service.command) ? 90 : 30
    }

    /// What a template may say: `{{port}}`, `{{workspace.cwd}}`, `{{project}}`, `{{role}}`, `{{run}}`, `{{agent.name}}`.
    public struct Values: Equatable, Sendable {
        public var folder: String, project: String, role: String, run: String, port: Int?
        public init(folder: String, project: String, role: String, run: String, port: Int? = nil) {
            (self.folder, self.project, self.role, self.run, self.port) = (folder, project, role, run, port)
        }
        var table: [String: String] {
            ["port": port.map(String.init) ?? "", "workspace.cwd": folder, "project": project, "role": role, "run": run, "agent.name": role]
        }
    }

    // theirs: packages/adapter-utils/src/server-utils.ts#renderTemplate at dadbc495
    /// A path nobody knows says nothing.
    static func render(_ template: String, _ values: Values) -> String {
        guard let re = try? NSRegularExpression(pattern: #"\{\{\s*([a-zA-Z0-9_.-]+)\s*\}\}"#) else { return template }
        let table = values.table, ns = template as NSString
        var out = "", last = 0
        for m in re.matches(in: template, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += table[ns.substring(with: m.range(at: 1))] ?? ""
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    // theirs: server/src/services/runtime-service-env.ts#sanitizeRuntimeServiceBaseEnv at dadbc495
    /// What a command and a service get of lampd's environment: never who lampd or its run is, nor
    /// the names of its secrets and of the ones the project's tools take credentials from.
    static func sanitized(_ base: [String: String]) -> [String: String] {
        var env = base.filter { !isOwnName($0.key) && !$0.key.hasPrefix("CLAUDE_CODE_") && $0.key != "CLAUDECODE" }
        for key in ["DATABASE_URL", "BETTER_AUTH_URL", "BETTER_AUTH_BASE_URL", "npm_config_tailscale_auth", "npm_config_authenticated_private",
                    "ANTHROPIC_API_KEY", "CLAUDE_CONFIG_DIR", "NOTIFY_SOCKET", "LISTEN_FDS", "LISTEN_PID", "LISTEN_FDNAMES"] { env[key] = nil }
        return env
    }
}
