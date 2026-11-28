#if canImport(CryptoKit)
import CryptoKit
#else
// Linux: the same API, from swift-crypto (Package.swift).
import Crypto
#endif
import Foundation

/// What a proposal would do, frozen when the question is asked (B1): a list of
/// concrete parts, each a command or a typed step, with the preconditions that
/// must still hold and a hash over all of it. At the deadline only this runs,
/// never a sentence turned into actions afterwards.
public struct FrozenAct: Codable, Sendable, Hashable {
    public var parts: [ActPart]
    public var preconditions: [ActPrecondition]

    public init(parts: [ActPart], preconditions: [ActPrecondition] = []) {
        self.parts = parts
        self.preconditions = preconditions
    }

    /// The class of the whole: that of its worst part.
    public var actClass: ActClass {
        parts.map(\.actClass).max() ?? .unknown
    }

    /// Hex SHA-256 over the parts and preconditions, in order. What the
    /// person approved ahead ("Tonight") is bound to this.
    public var hash: String {
        var text = ""
        for part in parts {
            text += "part\u{1F}\(part.type.rawValue)\u{1F}\(part.summary)\u{1F}\(part.command ?? "")\u{1F}\(part.cwd ?? "")\u{1E}"
        }
        for pre in preconditions { text += "pre\u{1F}\(pre.id)\u{1F}\(pre.summary)\u{1F}\(pre.check ?? "")\u{1E}" }
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The parts that would run on their own, the rest split off (the mock's
    /// «Split»): a bundle with one destructive part keeps the reversible ones
    /// on the deadline and leaves the other as its own question.
    public func split() -> (reversible: FrozenAct?, rest: FrozenAct?) {
        let keep = parts.filter { $0.actClass == .reversible }
        let other = parts.filter { $0.actClass != .reversible }
        return (keep.isEmpty ? nil : FrozenAct(parts: keep, preconditions: preconditions),
                other.isEmpty ? nil : FrozenAct(parts: other, preconditions: preconditions))
    }
}

/// One step of an act. The agent says what kind of step it is; the class is
/// the rule's, and a command that destroys is destructive whatever the agent
/// called it.
public struct ActPart: Codable, Sendable, Hashable {
    public var type: ActType
    /// What it does, readable: shown above the hash (Paperclip #16540).
    public var summary: String
    /// The command, when the step is one.
    public var command: String?
    /// Where the command runs: an absolute folder.
    public var cwd: String?

    public init(type: ActType, summary: String, command: String? = nil, cwd: String? = nil) {
        self.type = type
        self.summary = summary
        self.command = command
        self.cwd = cwd
    }

    public var actClass: ActClass { ActRules.classify(self) }
}

/// The kinds of step the rule knows. Anything else is `other`, and unknown is
/// irreversible (r5.1).
public enum ActType: String, Codable, Sendable, CaseIterable {
    /// Change a setting whose previous value is kept.
    case setting
    /// Pause or resume a timer or a job.
    case timer
    /// Run again a job that failed.
    case retry
    /// Take away someone's access (giving it back is only the person's).
    case revokeAccess = "revoke_access"
    /// A local commit, a branch of one's own.
    case localCommit = "local_commit"
    /// A shell command.
    case shell
    /// A push to a branch others read.
    case pushShared = "push_shared"
    /// Remove a worktree, a file, data.
    case delete
    /// A message, an email, a post to people outside.
    case message
    case payment
    case deploy
    /// Give someone access.
    case grantAccess = "grant_access"
    /// Copy or move data between accounts or organisations.
    case crossAccount = "cross_account"
    /// Submit to the App Store or external TestFlight.
    case storeSubmit = "store_submit"
    case other
}

/// How bad a step is if it was wrong, worst last. Only `reversible` may run at
/// a deadline.
public enum ActClass: Int, Codable, Sendable, Comparable, CaseIterable {
    case reversible = 0
    case unknown = 1
    case destructive = 2
    case outward = 3
    case crossAccount = 4

    public static func < (lhs: ActClass, rhs: ActClass) -> Bool { lhs.rawValue < rhs.rawValue }

    public var label: String {
        switch self {
        case .reversible: return "reversible"
        case .unknown: return "unknown, treated as irreversible"
        case .destructive: return "destructive"
        case .outward: return "goes outside"
        case .crossAccount: return "between accounts, only you"
        }
    }

    /// Only the person can do it: never a deadline, never first.
    public var onlyYou: Bool { self == .outward || self == .crossAccount }
}

/// A condition that must still be true when the act runs, checked again then.
public struct ActPrecondition: Codable, Sendable, Hashable {
    public var id: String
    public var summary: String
    /// A command that exits 0 while the condition holds. Without one the
    /// condition cannot be checked, and the act does not run (§3.2).
    public var check: String?

    public init(id: String, summary: String, check: String? = nil) {
        self.id = id
        self.summary = summary
        self.check = check
    }
}

/// The rule: a table on the type of step, then the command's own words.
public enum ActRules {

    static let byType: [ActType: ActClass] = [
        .setting: .reversible, .timer: .reversible, .retry: .reversible,
        .revokeAccess: .reversible, .localCommit: .reversible,
        .shell: .unknown, .other: .unknown,
        .delete: .destructive,
        .pushShared: .outward, .message: .outward, .payment: .outward, .deploy: .outward,
        .grantAccess: .outward, .storeSubmit: .outward,
        .crossAccount: .crossAccount,
    ]

    public static func classify(_ part: ActPart) -> ActClass {
        var result = byType[part.type] ?? .unknown
        if let command = part.command {
            if PermissionImpact.of(tool: "Bash", line: command).map(PermissionImpact.warns) == true {
                result = max(result, .destructive)
            }
            if pushesShared(command) { result = max(result, .outward) }
            // A command on a step the table calls reversible must be one the
            // rule can read as such; any other is a shell command, unknown.
            if result == .reversible && !readsReversible(command) { result = .unknown }
        }
        return result
    }

    /// `git push` to anything: a branch others read is outward. A push the
    /// destructive list already caught (force, delete) stays destructive or
    /// worse.
    static func pushesShared(_ command: String) -> Bool {
        command.range(of: #"\bgit\s+(-C\s+\S+\s+)?push\b"#, options: .regularExpression) != nil
    }

    /// The few commands a reversible step may carry: systemctl stop/start of a
    /// user timer, a git commit on the current branch, a re-run of a unit.
    static func readsReversible(_ command: String) -> Bool {
        let patterns = [
            // Never LampBoard's own service: a step that stops lampd would stop
            // the record of having run it (second review, finding 2).
            #"^systemctl\s+--user\s+(stop|start|restart|disable|enable)\s+(?!lampd)[\w@.\-]+(\.timer|\.service)?$"#,
            // A plain path after -C and plain words after commit: nothing a shell
            // would expand (second review, finding 1).
            #"^git\s+(-C\s+[\w/.\-]+\s+)?commit(\s[^;&|`$\n\r<>(){}\\'"]*)?$"#,
        ]
        let trimmed = command.trimmingCharacters(in: .whitespaces)
        return patterns.contains { trimmed.range(of: $0, options: .regularExpression) != nil }
    }
}
