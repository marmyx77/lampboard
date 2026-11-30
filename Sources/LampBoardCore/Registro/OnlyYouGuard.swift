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
        /// The brake itself: an agent lifting STOP, saying the person is back,
        /// answering for them, or rewriting what the guard reads.
        case brake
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
        // At the start of any line or after any separator, a launcher, or a
        // quote that opens a shell's script; by its path too (review, finding 11).
        (.root, "runs as root",
         #"(^|[\n;&|(`'"]\s*|\$\(\s*|\b(then|do|else|xargs|time|command|exec|nohup|env(\s+\w+=\S+)*)\s+|\bssh\s+(-\S+\s+)*\S+\s+)(/usr/bin/|/bin/)?sudo(\s|$)"#),
        (.brake, "changes LampBoard's brake",
         #"\blampd\s+(resume|away|guard\s+--off)\b|\blampd\s+(item|voce)\s+(answer|close|seen|give|snooze|did|undo|run|split|tick|wake|reopen|change|retry|join|settle|spoke|respond|skip|dismiss)\b|\blampd\s+(item|voce)\s+(say|attach)\b[^;&|\n]*--device\b|\blampd\s+(task\s+resume|team\s+wake\b[^;&|\n]*--trigger[\s=]+message)\b|\blampd\s+language\s+\w|\blampd\s+team\s+(apply|inputs\b[^;&|\n]*--set|install)\b|\blampd\s+routine\s+(new|schedule|reschedule|on|resume(-all)?|restore|run|clock\s+on|hook|rehook|rotate|test|send-test|live|duplicate|bring-back|accept|decline|timer\b[^;&|\n]*--set)\b|\blampd\s+grant\s+(set|revoke)\b|\blampd\s+places\s+(add|remove|on|off)\b|\blampd\s+answers\s+cap\b|\blampd\s+folder\s+(set|remove)\b|\blampd\s+task\s+say\b|\blampd\s+interview\s+(open|dismiss|start|answer|skip|say|choose|change|no|later)\b|\blampd\s+skill\s+(add|update|reset|remove|rename|fork|edit|new|assign|scan\b[^;&|\n]*--import)\b|guard\.json|/lampd/(stop|away)\b"#),
        // A submission, not a word in a file: the tools that submit, or a POST.
        (.storeReview, "submits to App Store review or external TestFlight",
         #"(?i)\b(fastlane|deliver)\b[^;&|\n]*submit[_-]?for[_-]?review|\bdeliver\b[^;&|\n]*--submit|-X\s*POST\b[^;&|\n]*(reviewSubmissions|appStoreVersionSubmissions|betaAppReviewSubmissions)|(reviewSubmissions|appStoreVersionSubmissions|betaAppReviewSubmissions)[^;&|\n]*-X\s*POST\b"#),
        (.messageOut, "sends a message outside", #"(?i)\b(sendmail|msmtp|mutt)\b|\bmail\s+-s\b|\bswaks\b"#),
        (.payment, "makes a payment", #"(?i)\bstripe\b[^;&|]*\b(charges|payment_intents|payouts|transfers)\s+create\b"#),
        (.secrets, "changes a key or a secret",
         #"\bgh\s+secret\s+(set|delete|remove)\b|\bvercel\s+env\s+(add|rm|remove)\b|\bsecurity\s+(add|delete)-(generic|internet)-password\b"#),
    ]

    static let toolRules: [(Category, String, String)] = [
        // A message to people: the verb with what it sends, or a messaging
        // service's own send. LampBoard's tools to its own sessions are not
        // messages out (`mcp__lampboard__send_to_session`).
        (.messageOut, "sends a message outside",
         #"(?i)^mcp__(?!lampboard)[^_]\w*__((send|post|publish|reply|forward)_(email|mail|message|messages|post|tweet|dm|draft|reply|comment)|tweet|create_draft_and_send|send|post)$|^mcp__\w*(gmail|slack|telegram|whatsapp|linkedin|twitter|x_com)\w*__\w*(send|post|reply)\w*$"#),
        (.payment, "makes a payment", #"(?i)^mcp__.*__(create_)?(payment|charge|checkout|purchase|payout|transfer)(s|_intent)?(_|$)"#),
    ]

    /// The line with no quotes and no backslashes: what stands between them is the same word.
    static func unquoted(_ command: String) -> String {
        String(String.UnicodeScalarView(command.unicodeScalars.filter { !"'\"\\".unicodeScalars.contains($0) }))
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    /// The verdict on one tool call.
    /// - Parameters:
    ///   - tool: `tool_name` as the hook receives it.
    ///   - command: `tool_input.command` for Bash, nil for other tools.
    /// - Parameter path: the file a Write or an Edit names, when it does.
    public static func check(tool: String, command: String?, path: String? = nil, _ s: Situation) -> Verdict {
        if s.stopped {
            return .deny(category: .stop, reason: "STOP is on: LampBoard holds every new step until the person resumes.")
        }
        func allowed(_ c: Category) -> Bool { s.settings.off.contains(c) == false }
        if let command, tool == "Bash" {
            // As the shell reads it too: `lampd 'skill' add` is `lampd skill add`.
            let bare = unquoted(command)
            for (category, label, pattern) in commandRules where allowed(category) {
                if matches(pattern, command) || (category == .brake && matches(pattern, bare)) { return deny(category, label) }
            }
            if s.away, allowed(.destructiveAway), let impact = PermissionImpact.of(tool: "Bash", line: command),
               PermissionImpact.warns(impact) {
                return deny(.destructiveAway, "\(impact) while the person is away (D116)")
            }
        }
        for (category, label, pattern) in toolRules where allowed(category) && matches(pattern, tool) {
            return deny(category, label)
        }
        if let path, ["Write", "Edit", "MultiEdit", "NotebookEdit"].contains(tool),
           matches(#"(^|/)guard\.json$|/lampd/(stop|away)$"#, path) {
            return deny(.brake, "changes LampBoard's brake")
        }
        return .allow
    }

    static func deny(_ category: Category, _ label: String) -> Verdict {
        .deny(category: category, reason: "Only the person can do this (\(label)). Ask them in the question block your instructions give, at the end of your reply, with your proposal and a deadline; do not try another way.")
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
    public static func parseHookInput(_ data: Data) -> (tool: String, command: String?, cwd: String?, path: String?)? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tool = object["tool_name"] as? String else { return nil }
        let input = object["tool_input"] as? [String: Any]
        let path = (input?["file_path"] as? String) ?? (input?["notebook_path"] as? String)
        return (tool, input?["command"] as? String, object["cwd"] as? String, path)
    }

    /// The hook's command as a project installs it: `lampd guard`, with any
    /// failure of its own read as «let it go» — an exit of 2 would block every
    /// call (review, finding 12).
    public static let hookCommand = #"sh -c '"$HOME/.local/bin/lampd" guard 2>/dev/null; exit 0'"#
}
