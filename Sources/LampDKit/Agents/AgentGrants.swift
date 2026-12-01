#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import LampBoardCore

/// What the person lets run, kept in the engine's store (D262): never in a file of a project,
/// nor in the configuration an agent writes. A role's agent, and a folder's agent, are allowed
/// as they are at that moment; one that changes after is not run until the person says so again.
///
/// A fence, as D232's: a program of the same account can write the store's file too.
public struct AgentGrants {

    static let seeded = "seed"
    /// Said where a grant is given (D262): what is let is a file, or a folder's files, as they are.
    static let notCovered = "What it reads when it runs from outside what was let (a file it sources by its path, a program it calls) is not covered: it runs as it is then."
    static let fileLimit = 64 << 20
    static let treeLimit = 500

    public let paths: LampDPaths

    public init(paths: LampDPaths) { self.paths = paths }

    static func subject(agent type: String) -> String { "agent:\(type)" }
    static func subject(project: String, role: String) -> String { "role:\(project)/\(role)" }

    // MARK: kept

    func kept(_ subject: String) -> (fingerprint: String, words: String)? {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return nil }
        let row = ((try? store.read { try $0.query("SELECT fingerprint, words FROM agentGrants WHERE subject = ?", [.text(subject)]).first }) ?? nil)
        guard let fingerprint = row?["fingerprint"]?.text, let words = row?["words"]?.text else { return nil }
        return (fingerprint, words)
    }

    func keep(_ subject: String, fingerprint: String, words: String, by: String, now: Date) throws {
        try Store.open(paths).write { tx in
            try tx.query("INSERT INTO agentGrants (subject, fingerprint, words, grantedBy, grantedAt) VALUES (?, ?, ?, ?, ?) ON CONFLICT(subject) DO UPDATE SET "
                         + "fingerprint = excluded.fingerprint, words = excluded.words, grantedBy = excluded.grantedBy, grantedAt = excluded.grantedAt",
                         [.text(subject), .text(fingerprint), .text(words), .text(by), .text(EngineRowCodec.stamp(now))])
        }
    }

    func drop(_ subject: String) throws -> Bool {
        guard kept(subject) != nil else { return false }
        try Store.open(paths).write { tx in try tx.query("DELETE FROM agentGrants WHERE subject = ?", [.text(subject)]) }
        return true
    }

    /// Once on a machine: the directors `teams.json` already had an adapter for, as they are at
    /// the first round after grants came. What is written there afterwards is asked of the person.
    public func seed(now: Date) {
        guard kept(Self.seeded) == nil else { return }
        for (project, team) in TeamsConfig.load(paths.teamsFile).projects {
            guard let director = team.director, let adapter = team.adapter, adapter != .claude, let grant = grant(team, adapter: adapter) else { continue }
            try? keep(Self.subject(project: project, role: director), fingerprint: grant.fingerprint, words: grant.words, by: "as it was", now: now)
        }
        try? keep(Self.seeded, fingerprint: "1", words: "what was already here", by: "lampd", now: now)
    }

    // MARK: what would run

    func grant(_ team: TeamsConfig.Team, adapter: TaskAdapter) -> AgentGrant? {
        let ownCommand = adapter == .command || adapter == .process
        return grant(adapter: adapter, command: ownCommand ? team.command : Self.program(adapter, team.settings), settings: team.settings,
                     configDir: adapter == .claude ? nil : team.configDir)
    }

    func grant(_ spec: TaskSpec) -> AgentGrant? {
        grant(adapter: spec.adapter, command: spec.command ?? Self.program(spec.adapter, spec.settings), settings: spec.settings,
              configDir: spec.adapter == .claude ? nil : spec.configDir)
    }

    /// A built-in agent's own program, when the settings name one: what is let is that file as it is.
    static func program(_ adapter: TaskAdapter, _ settings: [String: Engine.JSON]?) -> String? {
        guard adapter == .nous, case .string(let path)? = settings?["program"] else { return nil }
        return path
    }

    /// Nil when its executable cannot be read.
    private func grant(adapter: TaskAdapter, command: String?, settings: [String: Engine.JSON]?, configDir: String?) -> AgentGrant? {
        var digest: String?
        if let command {
            // A link is what it leads to, read there: led elsewhere, it is another.
            guard let found = Self.digest(file: URL(fileURLWithPath: command).resolvingSymlinksInPath().path) else { return nil }
            digest = found
        } else if AgentRegistry.builtIn.first(where: { $0.type == adapter }) == nil {
            guard case .success(let found) = Self.digest(folder: AgentFolders.path(paths) + "/" + adapter.rawValue) else { return nil }
            digest = found
        }
        return AgentGrant(adapter: adapter, command: command, digest: digest, settings: (settings ?? [:]).filter { $0.value != .null }, configDir: configDir)
    }

    /// Why a role's run is not started, or nil.
    public func refusal(_ spec: TaskSpec, project: String, role: String) -> String? {
        guard let grant = grant(spec) else { return "\(role)'s agent cannot be read: \(spec.command ?? spec.adapter.rawValue)" }
        return grant.refusal(kept: kept(Self.subject(project: project, role: role)), who: role)
            .map { $0 + ": lampd agents allow --project \(project) --role \(role)" }
    }

    /// The spec as it is started (D262): a role's program read once where its link leads, its
    /// file the one granted when it is read, and that path, not the link, is what runs. What
    /// moves the file between this and the start is not seen: a fence, said in D262.
    public func pinned(_ spec: TaskSpec, project: String, role: String) -> Pinned {
        guard let command = spec.command, spec.adapter == .command || spec.adapter == .process else {
            return refusal(spec, project: project, role: role).map { .refused($0) } ?? .run(spec)
        }
        let resolved = URL(fileURLWithPath: command).resolvingSymlinksInPath().path
        let again = ": lampd agents allow --project \(project) --role \(role)"
        guard let before = Self.identity(resolved), let digest = Self.digest(file: resolved), Self.identity(resolved) == before else {
            return .refused("\(role)'s agent cannot be read, or changed while it was read: \(command)")
        }
        let grant = AgentGrant(adapter: spec.adapter, command: command, digest: digest, settings: (spec.settings ?? [:]).filter { $0.value != .null },
                               configDir: spec.configDir)
        if let why = grant.refusal(kept: kept(Self.subject(project: project, role: role)), who: role) { return .refused(why + again) }
        var out = spec
        out.command = resolved
        return .run(out)
    }

    public enum Pinned {
        case run(TaskSpec)
        case refused(String)
    }

    /// A file as the disk knows it: which, how large, when it was written.
    static func identity(_ path: String) -> String? {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        #if os(Linux)
        let written = info.st_mtim
        #else
        let written = info.st_mtimespec
        #endif
        return "\(info.st_dev):\(info.st_ino):\(info.st_size):\(written.tv_sec).\(written.tv_nsec)"
    }

    /// Why a folder's agent is not one of this machine's yet, or nil.
    func refusal(folder: String, type: String) -> String? {
        switch Self.digest(folder: folder) {
        case .failure(let why): return "\(folder): \(why)"
        case .success(let digest):
            guard let kept = kept(Self.subject(agent: type)) else { return "\(type) is not allowed yet: lampd agents allow --agent \(type)" }
            return kept.fingerprint == digest ? nil : "\(type) changed since you allowed it: lampd agents allow --agent \(type)"
        }
    }

    // MARK: digests

    /// A regular file's, never a link's.
    static func digest(file path: String) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path), attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.intValue, size <= fileLimit, let data = FileManager.default.contents(atPath: path) else { return nil }
        return hex(data)
    }

    /// Every file of a folder, by its path, its mode and what is in it. A link, a pipe, too many
    /// or too large is no folder of an agent's.
    static func digest(folder: String) -> Result<String, LampDError> {
        guard let walker = FileManager.default.enumerator(atPath: folder) else { return .failure(.io("there is no such folder")) }
        var lines: [String] = []
        for case let path as String in walker {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: folder + "/" + path) else { return .failure(.io("\(path) cannot be read")) }
            switch attributes[.type] as? FileAttributeType {
            case .typeDirectory?: continue
            case .typeRegular?:
                guard let digest = digest(file: folder + "/" + path) else { return .failure(.io("\(path) is too large, or cannot be read")) }
                let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
                lines.append("\(path)\u{0}\(String(mode, radix: 8))\u{0}\(digest)")
            default: return .failure(.io("\(path) is a link, or no file"))
            }
            if lines.count > treeLimit { return .failure(.io("it has more than \(treeLimit) files")) }
        }
        return .success(hex(Data(lines.sorted().joined(separator: "\n").utf8)))
    }

    private static func hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

extension AgentsCommand {

    /// `lampd agents allow` and `disallow`: the person's, for a role as it would be run now, or
    /// for a folder's agent as its files are now.
    public static func grant(allow: Bool, agent: String?, project: String?, role: String?, paths: LampDPaths, caller: Caller, now: Date) -> TeamCommand.Output {
        if case .agent(let how) = caller { return .init(text: "what runs a role is the person's to allow (\(how))", code: 2) }
        let grants = AgentGrants(paths: paths)
        do {
            switch (agent, project, role) {
            case (let type?, nil, nil):
                guard TaskAdapter.isName(type) else { return .init(text: "«\(type)» is no agent's name", code: 2) }
                let subject = AgentGrants.subject(agent: type)
                guard allow else { return .init(text: try grants.drop(subject) ? "\(type) is not allowed any more" : "\(type) was not allowed", code: 0) }
                guard case .success(let descriptor) = AgentFolders.read(AgentFolders.path(paths) + "/" + type) else {
                    return .init(text: "there is no agent in \(AgentFolders.path(paths))/\(type) that can be read: lampd agents --runs", code: 2)
                }
                switch AgentGrants.digest(folder: AgentFolders.path(paths) + "/" + type) {
                case .failure(let why): return .init(text: "\(type): \(why)", code: 2)
                case .success(let digest):
                    try grants.keep(subject, fingerprint: digest, words: descriptor.command ?? type, by: "person", now: now)
                    return .init(text: "\(type) is allowed as it is now (\(digest.prefix(12))): \(descriptor.command ?? "")\n" + AgentGrants.notCovered, code: 0)
                }
            case (nil, let project?, let role?):
                let subject = AgentGrants.subject(project: project, role: role)
                guard allow else { return .init(text: try grants.drop(subject) ? "\(project)/\(role) is run by Claude Code alone" : "nothing was allowed to \(project)/\(role)", code: 0) }
                // Every role of the team may be let (D404): its roles start by themselves on the person's word.
                guard let team = TeamsConfig.load(paths.teamsFile).projects[project], team.director == role || team.roles?.contains(role) == true else {
                    return .init(text: "\(role) is not a role of \(project) in teams.json", code: 2)
                }
                switch TeamSpec.agent(team, role: role, registry: AgentFolders.load(paths).registry) {
                case .failure(let error): return .init(text: error.message, code: 2)
                case .success(let descriptor):
                    guard let grant = grants.grant(team, adapter: descriptor.type) else { return .init(text: "its executable cannot be read: \(team.command ?? descriptor.type.rawValue)", code: 2) }
                    try grants.keep(subject, fingerprint: grant.fingerprint, words: grant.words, by: "person", now: now)
                    TeamWaker.allowed(paths: paths, project: project, role: role, now: now)
                    return .init(text: "\(project)/\(role) may be run by \(grant.words)\n" + AgentGrants.notCovered, code: 0)
                }
            default: return .init(text: "agents \(allow ? "allow" : "disallow") --project p --role r | --agent <type>", code: 2)
            }
        } catch { return .init(text: "\(error)", code: 1) }
    }
}
