// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/server/codex-home.ts (`ensureSymlink`, the copied and the
// linked files of a managed home, its `skills/`), codex-auth-copyback.ts (`copyBackCodexAuth`)
// and codex-auth-merge-decision.cjs (`decide`) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: one home per role in lampd's own state, beside the person's; the copy back is done
// by lampd when the run ends, under one lock of its own. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A role's own CODEX_HOME (E-C7): its sessions and its skills apart from every other role's,
/// its sign-in the person's own. `auth.json` is a link to the person's, so a refresh made by one
/// run is the next run's; when Codex writes a file of its own over the link, the newer one, of
/// the same account, is put back in the person's home when the run ends, and the link again.
public struct CodexHomes {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    // theirs: packages/adapters/codex-local/src/server/codex-home.ts (COPIED_SHARED_FILES, SYMLINKED_SHARED_FILES) at dadbc495
    static let copied = ["config.json", "config.toml", "instructions.md"]
    static let linked = "auth.json"

    var root: String { paths.stateDirectory + "/codex-homes" }

    /// A role's home: one folder each, named so that no two roles share one.
    public func home(project: String, role: String) -> String {
        func clean(_ s: String) -> String { String(s.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") ? $0 : "-" }) }
        return root + "/" + clean(project) + "/" + clean(role)
    }

    /// The person's own home, where the role's account is.
    public static func shared(configDir: String?, environment: [String: String?], home: String) -> String {
        if let configDir, !configDir.isEmpty { return configDir }
        if case let value?? = environment["CODEX_HOME"], !value.isEmpty { return value }
        return home + "/.codex"
    }

    /// The role's home made ready: its sign-in linked, the person's settings copied once, its
    /// skills the ones it is given now and no other.
    // theirs: packages/adapters/codex-local/src/server/codex-home.ts#ensureSymlink at dadbc495
    public func prepare(project: String, role: String, shared: String, skills: [(name: String, folder: String)]) throws -> String {
        let fm = FileManager.default
        let at = home(project: project, role: role)
        try fm.createDirectory(atPath: at, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileLock.with(at + "/.lampd.lock") {
            // A file Codex left over the link is put back first: nothing newer is lost.
            _ = settleLocked(at, shared: shared)
            let link = at + "/" + Self.linked, source = shared + "/" + Self.linked
            if (try? fm.destinationOfSymbolicLink(atPath: link)) != source {
                if (try? fm.attributesOfItem(atPath: link)[.type] as? FileAttributeType) == .typeDirectory { throw LampDError.invalid("\(link) is a folder: look at it") }
                try? fm.removeItem(atPath: link)
                try fm.createSymbolicLink(atPath: link, withDestinationPath: source)
            }
            for name in Self.copied where !fm.fileExists(atPath: at + "/" + name) && fm.fileExists(atPath: shared + "/" + name) {
                try fm.copyItem(atPath: shared + "/" + name, toPath: at + "/" + name)
            }
            let folder = at + "/skills"
            if fm.fileExists(atPath: folder) { try fm.removeItem(atPath: folder) }
            try fm.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for skill in skills { try fm.copyItem(atPath: skill.folder, toPath: folder + "/" + skill.name) }
        }
        return at
    }

    /// What became of a sign-in Codex wrote in a role's home.
    public enum Settled: Equatable, Sendable {
        /// The link stands: nothing to do.
        case linked
        /// Newer, of the same account: now the person's, and linked again.
        case copied
        /// Not newer, or another account's, or not one: the person's is kept, and linked again.
        case kept
    }

    /// When the run has ended: the sign-in it left, put back where it belongs.
    @discardableResult
    public func settle(project: String, role: String, shared: String) -> Settled {
        let at = home(project: project, role: role)
        return (try? FileLock.with(at + "/.lampd.lock") { settleLocked(at, shared: shared) }) ?? .kept
    }

    // theirs: packages/adapters/codex-local/src/server/codex-auth-copyback.ts#copyBackCodexAuth at dadbc495
    private func settleLocked(_ at: String, shared: String) -> Settled {
        let fm = FileManager.default
        let left = at + "/" + Self.linked, source = shared + "/" + Self.linked
        guard (try? fm.attributesOfItem(atPath: left)[.type] as? FileAttributeType) == .typeRegular, let bytes = fm.contents(atPath: left) else { return .linked }
        var out = Settled.kept
        if CodexAuth.decide(source: bytes, destination: fm.contents(atPath: source), now: Date()) == .useSource {
            // Staged beside it, 0600, then put in its place whole.
            let staged = shared + "/.auth.json.lampd-\(getpid())-\(UInt32.random(in: 0...UInt32.max)).tmp"
            if fm.createFile(atPath: staged, contents: bytes, attributes: [.posixPermissions: 0o600]), rename(staged, source) == 0 { out = .copied } else { try? fm.removeItem(atPath: staged) }
        }
        try? fm.removeItem(atPath: left)
        try? fm.createSymbolicLink(atPath: left, withDestinationPath: source)
        return out
    }
}

/// Whether a Codex sign-in may take another's place: a subscription's, of the same account,
/// strictly newer, and not from too far in the future. An API key is never replaced.
public enum CodexAuth {
    public enum Decision: Equatable, Sendable { case useSource, keepDestination, implausible }

    struct Read: Equatable {
        enum Kind { case unusable, apiKey, subscription }
        var kind: Kind
        var account: String?
        var lastRefresh: Date?
    }

    // theirs: packages/adapters/codex-local/src/server/codex-auth-merge-decision.cjs#parseAuth at dadbc495
    static func read(_ data: Data?) -> Read {
        guard let data, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return Read(kind: .unusable) }
        if let key = root["OPENAI_API_KEY"] as? String, !key.trimmingCharacters(in: .whitespaces).isEmpty { return Read(kind: .apiKey) }
        guard let tokens = root["tokens"] as? [String: Any] else { return Read(kind: .unusable) }
        let account = (tokens["account_id"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let material = ["id_token", "access_token", "refresh_token"].contains { !((tokens[$0] as? String)?.trimmingCharacters(in: .whitespaces) ?? "").isEmpty }
        guard !account.isEmpty, material else { return Read(kind: .unusable) }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let raw = root["last_refresh"] as? String
        let when = raw.flatMap { formatter.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        return Read(kind: .subscription, account: account, lastRefresh: when)
    }

    static let skew: TimeInterval = 5 * 60

    // theirs: packages/adapters/codex-local/src/server/codex-auth-merge-decision.cjs#decide at dadbc495
    public static func decide(source: Data?, destination: Data?, now: Date) -> Decision {
        let s = read(source), d = read(destination)
        if d.kind == .unusable || s.kind == .unusable || s.kind != d.kind || d.kind == .apiKey || s.account != d.account { return .keepDestination }
        if let at = s.lastRefresh, at.timeIntervalSince(now) > skew { return .implausible }
        if let a = s.lastRefresh, let b = d.lastRefresh, a > b { return .useSource }
        return .keepDestination
    }
}

/// Codex run in its role's own home (E-C7): the home made ready before, its sign-in settled after.
struct CodexHomedProcess: TaskProcess {
    let inner: TaskProcess
    let homes: CodexHomes
    let project: String
    let role: String
    /// The person's home folder, whose `.codex` is the account when nothing else says.
    let home: String
    let skills: [(name: String, folder: String)]

    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        let shared = CodexHomes.shared(configDir: nil, environment: invocation.environment, home: home)
        let at = try homes.prepare(project: project, role: role, shared: shared, skills: skills)
        var told = invocation
        told.environment["CODEX_HOME"] = at
        defer { homes.settle(project: project, role: role, shared: shared) }
        return try inner.run(told, deadline: deadline, line: line)
    }
}
