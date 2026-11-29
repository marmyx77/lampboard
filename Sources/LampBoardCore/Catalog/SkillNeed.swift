// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/teams-catalog/src/catalog-builder.ts, `resolveSkillRequirement`,
// `resolveDeclaredSkillRequirement`, `readEnvInputs`, `isPinnedExternalRef`, and
// server/src/services/teams-catalog.ts, `collectCatalogTeamSkillPreparations`, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: pinned is a commit of its own, not forty letters somewhere in an address.
// See Ported/PAPERCLIP.md.
import Foundation

/// A skill a team asks for, and whether there is one.
public struct SkillNeed: Codable, Sendable, Equatable {
    public enum Source: String, Codable, Sendable, CaseIterable {
        case catalog, local, skillsSh = "skills_sh", github, url, localPath = "local_path", agentPackage = "agent_package"
    }

    public var type: Source
    public var ref: String
    public var roles: [String]
    public var resolved: Bool
    public var catalogKey: String?
    public var catalogID: String?
    /// The commit an outside source is pinned to.
    public var commit: String?

    public init(type: Source, ref: String, roles: [String] = [], resolved: Bool, catalogKey: String? = nil, catalogID: String? = nil,
                commit: String? = nil) {
        self.type = type
        self.ref = ref
        self.roles = roles
        self.resolved = resolved
        self.catalogKey = catalogKey
        self.catalogID = catalogID
        self.commit = commit
    }

    var identity: String { "\(type.rawValue):\(catalogID ?? ref)" }

    /// A commit, whole: a branch moves under who trusted it.
    public static func isCommit(_ s: String?) -> Bool {
        s?.range(of: #"^[0-9a-fA-F]{40}\z"#, options: .regularExpression) != nil
    }

    /// A commit, or the hash of what is there.
    public static func isPin(_ s: String?) -> Bool {
        isCommit(s) || s?.range(of: #"^sha256:[0-9a-fA-F]{64}\z"#, options: .regularExpression) != nil
    }

    /// An address with a commit as a part of its own, or a hash.
    static func isPinned(_ ref: String) -> Bool {
        isPin(ref) || ref.split(whereSeparator: { "/@#?=&".contains($0) }).contains { isPin(String($0)) }
    }

    // MARK: preparing

    public enum Preparation: Sendable, Equatable { case install, inPackage, importFrom, blocked(String) }

    public struct Policy: Sendable {
        public var external: Bool
        public var unpinnedOptional: Bool
        public init(external: Bool = false, unpinnedOptional: Bool = false) {
            self.external = external
            self.unpinnedOptional = unpinnedOptional
        }
    }

    /// What an install does about each skill; nothing outside without a yes, and
    /// nothing unpinned into a bundled team at all.
    public static func prepare(_ needs: [SkillNeed], kind: CatalogKind, policy: Policy = Policy())
        -> (steps: [(need: SkillNeed, step: Preparation)], warnings: [String], problems: [String]) {
        var warnings: [String] = []
        var problems: [String] = []
        let steps = needs.map { need -> (need: SkillNeed, step: Preparation) in
            let step = need.step(kind, policy, &warnings)
            if case .blocked(let why) = step { problems.append(why) }
            return (need, step)
        }
        return (steps, warnings, problems)
    }

    private func step(_ kind: CatalogKind, _ policy: Policy, _ warnings: inout [String]) -> Preparation {
        guard resolved else { return .blocked("Skill requirement \"\(ref)\" is unresolved in catalog manifest.") }
        switch type {
        case .catalog: return .install
        case .local: return .inPackage
        case .localPath: return .blocked("Local path skill source \"\(ref)\" is not allowed for a catalog team install.")
        case .agentPackage: return .blocked("Agent package skill source \"\(ref)\" is declared but no safe resolver is available yet.")
        case .github, .skillsSh, .url: break
        }
        guard policy.external else { return .blocked("External skill source \"\(ref)\" requires explicit source policy approval.") }
        if type != .url, !Self.isPin(commit) {
            let unpinned = "\(kind == .bundled ? "Bundled" : "Optional") catalog team external skill source \"\(ref)\" is not pinned to a commit."
            guard kind == .optional, policy.unpinnedOptional else { return .blocked(unpinned) }
            warnings.append(unpinned)
        }
        return .importFrom
    }
}

/// A value a team needs from the person: its name and kind, never the value.
public struct EnvInput: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case secret, plain }
    public var key: String
    public var role: String?
    public var project: String?
    public var kind: Kind
    public var required: Bool
    public var defaultValue: String?

    public init(key: String, role: String?, project: String?, kind: Kind, required: Bool, defaultValue: String?) {
        self.key = key
        self.role = role
        self.project = project
        self.kind = kind
        self.required = required
        self.defaultValue = defaultValue
    }

    /// `inputs.env` of a header. A default is kept for a plain value only: a
    /// secret's would be the secret, in a file an agent can read.
    static func read(_ fields: [String: Frontmatter.Value], role: String?, project: String?, file: String, _ problems: inout [String]) -> [EnvInput] {
        guard let env = fields["inputs"]?.map?["env"]?.map else { return [] }
        return env.keys.sorted().compactMap { key in
            guard key.range(of: #"^[A-Za-z_][A-Za-z0-9_]*\z"#, options: .regularExpression) != nil else {
                problems.append("\(file) input \"\(key)\" is not an environment variable's name.")
                return nil
            }
            guard let table = env[key]?.map else { return nil }
            // A name that says what it holds is a secret, whatever the file says.
            let kind: Kind = table["kind"]?.text == "plain" && !SecretName.matches(key) ? .plain : .secret
            if kind == .secret, let given = table["default"], !given.isNull {
                problems.append("\(file) input \"\(key)\" is a secret: it has no default in a file.")
            }
            return EnvInput(key: key, role: role, project: project, kind: kind, required: table["requirement"]?.text == "required",
                            defaultValue: kind == .plain ? table["default"]?.words : nil)
        }
    }
}

/// Whether an environment variable's name says it holds a secret, with a
/// separator in it or without (`MYAPIKEY`, `AUTHTOKEN`).
public enum SecretName {
    public static func matches(_ key: String) -> Bool {
        let lower = key.lowercased(), flat = lower.filter { $0 != "_" && $0 != "-" }
        if lower == "key" || lower.hasSuffix("_key") || lower.hasSuffix("-key") { return true }
        return ["apikey", "auth", "accesstoken", "authtoken", "token", "secret", "password", "passwd", "credential", "privatekey", "bearer", "jwt",
                "cookie", "connectionstring"].contains { flat.contains($0) }
    }
}
