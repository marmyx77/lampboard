import Foundation

/// The brake (§8): before a tool runs, Claude Code asks the hook; this says
/// no to the steps only the person can take, and to everything while STOP is
/// on. It holds in bypass mode too — prose directives do not stop an agent
/// there, a `PreToolUse` deny does (P10).
///
/// A fixed set of spellings, not a guarantee, like `PermissionImpact`: what it
/// does not know is let through, and the Registro's net catches the rest.
public enum OnlyYouGuard {

    public enum Verdict: Sendable, Equatable {
        case allow
        case deny(category: Category, reason: String)
    }

    public enum Category: String, Sendable, CaseIterable, Codable {
        case stop
        case root
        case storeReview = "store_review"
        case messageOut = "message_out"
        case payment
        case secrets
        case crossAccount = "cross_account"
        case destructiveAway = "destructive_away"
    }

    public struct Settings: Sendable, Codable, Equatable {
        /// Categories a project's directives switch off (a release script
        /// that must push, a project whose agents manage its own keys).
        public var off: Set<Category>
        public init(off: Set<Category> = []) { self.off = off }
    }

    public struct Situation: Sendable {
        public var stopped: Bool
        public var away: Bool
        public var settings: Settings
        public init(stopped: Bool, away: Bool, settings: Settings = Settings()) {
            self.stopped = stopped
            self.away = away
            self.settings = settings
        }
    }

    static let commandRules: [(Category, String, String)] = [
        (.root, "runs as root", #"(^|[;&|(]\s*|\b(then|xargs|time|env(\s+\w+=\S+)*)\s+)sudo\s"#),
        (.storeReview, "submits to App Store review or external TestFlight",
         #"(?i)submit_for_review|submit-for-review|reviewSubmissions|appStoreVersionSubmissions|betaAppReviewSubmissions|deliver\b[^;&|]*--submit"#),
        (.messageOut, "sends a message outside", #"(?i)\b(sendmail|msmtp|mutt)\b|\bmail\s+-s\b|\bswaks\b"#),
        (.payment, "makes a payment", #"(?i)\bstripe\b[^;&|]*\b(charges|payment_intents|payouts|transfers)\s+create\b"#),
        (.secrets, "changes a key or a secret",
         #"\bgh\s+secret\s+(set|delete|remove)\b|\bvercel\s+env\s+(add|rm|remove)\b|\bsecurity\s+(add|delete)-(generic|internet)-password\b"#),
    ]

    static let toolRules: [(Category, String, String)] = [
        (.messageOut, "sends a message outside",
         #"(?i)^mcp__.*__(send|post|publish|reply|forward|tweet|create_draft_and_send)(_|$)|^mcp__.*(gmail|slack|telegram|whatsapp|linkedin|twitter|x_com).*__(send|post|reply)"#),
        (.payment, "makes a payment", #"(?i)^mcp__.*__(create_)?(payment|charge|checkout|purchase|payout|transfer)(s|_intent)?(_|$)"#),
    ]

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    /// The verdict on one tool call.
    /// - Parameters:
    ///   - tool: `tool_name` as the hook receives it.
    ///   - command: `tool_input.command` for Bash, nil for other tools.
    public static func check(tool: String, command: String?, _ s: Situation) -> Verdict {
        if s.stopped {
            return .deny(category: .stop, reason: "STOP is on: LampBoard holds every new step until the person resumes.")
        }
        func allowed(_ c: Category) -> Bool { s.settings.off.contains(c) == false }
        if let command, tool == "Bash" {
            for (category, label, pattern) in commandRules where allowed(category) && matches(pattern, command) {
                return deny(category, label)
            }
            if s.away, allowed(.destructiveAway), let impact = PermissionImpact.of(tool: "Bash", line: command),
               PermissionImpact.warns(impact) {
                return deny(.destructiveAway, "\(impact) while the person is away (D116)")
            }
        }
        for (category, label, pattern) in toolRules where allowed(category) && matches(pattern, tool) {
            return deny(category, label)
        }
        return .allow
    }

    static func deny(_ category: Category, _ label: String) -> Verdict {
        .deny(category: category, reason: "Only the person can do this (\(label)). Ask with ask_marco, with your proposal; do not try another way.")
    }

    /// What the hook prints: Claude Code's `PreToolUse` answer, or nothing to
    /// let the call go on.
    public static func hookOutput(_ verdict: Verdict) -> String? {
        guard case .deny(_, let reason) = verdict else { return nil }
        let object: [String: Any] = ["hookSpecificOutput": [
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": reason,
        ]]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Reads the hook's input: `tool_name`, for Bash `tool_input.command`, and
    /// the session's working directory (`cwd`).
    public static func parseHookInput(_ data: Data) -> (tool: String, command: String?, cwd: String?)? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tool = object["tool_name"] as? String else { return nil }
        let command = (object["tool_input"] as? [String: Any])?["command"] as? String
        return (tool, command, object["cwd"] as? String)
    }
}
