import Foundation

/// Why a project's first conversation is not moving: its role's run is held (J7). The chat
/// said «chief is reading» while lampd had suspended the task on a spent week; what holds it
/// is said in its place, with when it goes on and what the person can do.
public struct InterviewHold: Codable, Sendable, Equatable {

    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// The account's week, or its five-hour window, is spent.
        case quota
        /// A cap the person set: the role's, the project's, the account's.
        case budget
        /// The role is paused.
        case paused
        /// STOP is on, for everything or for the project.
        case stopped
        /// Held for a reason of its own, said as lampd says it.
        case other
    }

    /// What the person can do about it, one click from the words.
    /// `openTeam`: the team's page, where its roles' switch is, when that switch is what holds it.
    public enum Step: String, Codable, Sendable { case pickAccount, raiseCap, resume, liftStop, openTeam }

    public var kind: Kind
    /// lampd's own words for it.
    public var reason: String
    /// When it goes on by itself, when that is known.
    public var resumesAt: Date?
    /// The account its runs use.
    public var account: String?

    public init(kind: Kind, reason: String, resumesAt: Date? = nil, account: String? = nil) {
        (self.kind, self.reason, self.resumesAt, self.account) = (kind, reason, resumesAt, account)
    }

    /// The hold of a first task, from what lampd knows of it: the task's status and reason,
    /// STOP, the role paused. Nil when nothing holds it: its role is reading, or working.
    public static func of(status: String?, reason: String?, stopped: Bool, paused: Bool, account: String?, resumesAt: Date?) -> InterviewHold? {
        let why = reason ?? ""
        if stopped { return InterviewHold(kind: .stopped, reason: why.isEmpty ? "STOP is on" : why, account: account) }
        if paused { return InterviewHold(kind: .paused, reason: why.isEmpty ? "the role is paused" : why, account: account) }
        // Waiting on the person, said as such: never «reading» (J2).
        if status == "deferred", why.isEmpty { return InterviewHold(kind: .other, reason: "it waits for your answer", account: account) }
        guard status == "suspended" || status == "deferred" else { return nil }
        let lower = why.lowercased()
        if lower.contains("week is at") || lower.contains("five-hour window is at") || lower.contains("quota") {
            return InterviewHold(kind: .quota, reason: why, resumesAt: resumesAt, account: account)
        }
        if lower.contains("cap") || lower.contains("budget") { return InterviewHold(kind: .budget, reason: why, account: account) }
        if lower.contains("stop") { return InterviewHold(kind: .stopped, reason: why, account: account) }
        if lower.contains("paused") { return InterviewHold(kind: .paused, reason: why, account: account) }
        return InterviewHold(kind: .other, reason: why.isEmpty ? "lampd holds it" : why, account: account)
    }

    public struct Words: Equatable, Sendable {
        public var title: String
        public var text: String
        public var step: Step?
        public var button: String?
    }

    /// What the chat says in place of «reading».
    public func words(role: String, now: Date, zone: TimeZone = .current) -> Words {
        let back = resumesAt.map { " It resumes \(Self.when($0, now: now, zone: zone))," } ?? ""
        switch kind {
        case .quota:
            let what = reason.contains("five-hour") ? "five-hour window" : "week"
            let whose = account.map { $0 == "default" ? "Its account's" : "Its account \($0)'s" } ?? "Its account's"
            let text = resumesAt == nil
                ? "\(whose) \(what) is used up. Pick another account, and it goes on now."
                : "\(whose) \(what) is used up.\(back) or pick another account."
            return Words(title: "\(role) is waiting: no credit left", text: text, step: .pickAccount, button: "Pick another account")
        case .budget:
            return Words(title: "\(role) is held by a cap", text: "It reached a cap you set (\(Self.plain(reason))). Raise the cap, and it goes on.",
                         step: .raiseCap, button: "Open the caps")
        case .paused:
            return Words(title: "\(role) is paused", text: "Nothing runs it until you resume it.", step: .resume, button: "Resume it")
        case .stopped:
            return Words(title: "STOP is on", text: "Nothing runs in this project until STOP is lifted (\(Self.plain(reason))).", step: .liftStop, button: nil)
        case .other:
            if reason.contains(Self.rolesOff) {
                return Words(title: "\(role) is waiting for the team", text: "This team's roles do not start on their own, so \(role)'s next turn did not start. Let them start on their own on the team's page, or write again later.",
                             step: .openTeam, button: "Open the team")
            }
            return Words(title: "\(role) is held", text: "Its run is held: \(Self.plain(reason)).", step: nil, button: nil)
        }
    }

    /// lampd's words that the team's roles are switched off (RecoveryDesk.notRun).
    static let rolesOff = "roles do not start by themselves"

    /// lampd's reason in the person's words (J2): no task or run ids, no lampd commands.
    /// «queued first-x-1a2b#2 waits: …» is said as what it waits for; «(lampd team roles on)»,
    /// «: lampd resume to go on» and «--project p» are left out.
    public static func plain(_ reason: String) -> String {
        var out = reason
        func drop(_ pattern: String, with: String = "") {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return }
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: with)
        }
        drop(#"^(queued |run |task )?\S+ waits(:| for)?\s*"#)
        let verb = #"\blampd (team|resume|stop|start|task|item|work|grant|interview|routine|role|roles|projects|places|answers|doctor|status|usage|devices)\b"#
        drop(#"\s*\([^)]*"# + verb + #"[^)]*\)"#)
        drop(#"[;:,]?\s*"# + verb + #"( [a-z-]+)*( --\S+( [^\s-]\S*)?)*"#)
        drop(#"\S+#\d+"#, with: "its run")
        drop(#"\bfirst-[a-z0-9-]+"#, with: "this conversation")
        drop(#"\s{2,}"#, with: " ")
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: " ;:,."))
        return out.isEmpty ? "for a reason of lampd's" : out
    }

    /// «at 03:00» today or within a day, else «on Monday at 09:00».
    static func when(_ date: Date, now: Date, zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = date.timeIntervalSince(now) < 20 * 3600 ? "'at' HH:mm" : "'on' EEEE 'at' HH:mm"
        return f.string(from: date)
    }
}
