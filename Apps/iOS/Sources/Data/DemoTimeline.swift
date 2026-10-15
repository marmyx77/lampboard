import Foundation

/// What the person did to the demo: read an answer, asked for it again, answered a permission.
struct DemoMarks: Sendable, Equatable {
    /// Session id → the demo second it was read at.
    var seen: [String: TimeInterval] = [:]
    /// Session id → the demo second it was marked unread at.
    var unread: [String: TimeInterval] = [:]
    /// Session id → the demo second its permission was answered, and whether it was allowed.
    var answered: [String: (at: TimeInterval, allowed: Bool)] = [:]

    static func == (lhs: DemoMarks, rhs: DemoMarks) -> Bool {
        lhs.seen == rhs.seen && lhs.unread == rhs.unread
            && lhs.answered.mapValues { "\($0.at)/\($0.allowed)" } == rhs.answered.mapValues { "\($0.at)/\($0.allowed)" }
    }
}

/// The invented machines of the demo. Names the pairing would give them; never a real host.
enum DemoMachine: String, CaseIterable, Sendable {
    case mac = "demo-mac"
    case build = "demo-build"
    case lab = "demo-lab"

    var displayName: String {
        switch self {
        case .mac: return "Desk Mac"
        case .build: return "build.example.com"
        case .lab: return "lab.example.net"
        }
    }

    var kind: SourceKind { self == .mac ? .mac : .node }

    /// The Mac keeps «Terminal and actions» off, as every Mac does until turned on (Q17);
    /// the lab machine cannot be reached.
    var terminal: TerminalAvailability {
        switch self {
        case .mac: return .offOnThisMac
        case .build: return .available
        case .lab: return .unavailable
        }
    }
}

/// The demo as a pure function of time: the beats of the Mac's `DemoScript.standard`
/// (docs answers at 6 s, api asks at 11 s, search pauses at 9 s, mobile stops at 20 s),
/// with the rows a phone needs besides: a project of two conversations, rings with
/// four model letters, a warm cache, two unread answers, a file conflict, a hidden
/// row, a row at rest for 13 hours and a machine that does not answer.
enum DemoTimeline {

    /// The projects, invented. The demo check refuses anything else.
    static let inventedProjects: Set<String> = [
        "docs-site", "api", "events", "mobile-client", "checkout-api", "billing-worker",
        "search-index", "legacy-import", "status-page",
    ]

    /// Where the invented folders live on their invented machines.
    static func path(_ folder: String) -> String { "~/work/" + folder }

    static func key(_ machine: DemoMachine, _ folder: String) -> String { machine.rawValue + ":" + path(folder) }

    /// The order the demo's column starts in.
    static let initialOrder: [String] = [
        key(.mac, "docs-site"), key(.build, "api"), key(.mac, "events"), key(.mac, "search-index"),
        key(.build, "mobile-client"), key(.build, "billing-worker"), key(.lab, "checkout-api"),
        key(.mac, "legacy-import"),
    ]

    /// Hidden from the start, to show that a hidden row still lights up.
    static let initiallyHidden: Set<String> = [key(.build, "status-page")]

    /// When the lab machine last answered, relative to the demo's start.
    static let labSilentFor: TimeInterval = 150

    static let docsAnswer = "The docs build is ready: 42 pages, no broken links."
    static let timezoneAnswer = "Fixed the off-by-one-hour bug: events are stored in UTC and shown in the viewer's zone. Two tests added."
    static let publishAnswer = "Published api 2.4.0. The retry policy is live: three attempts, backing off from 200 ms."
    static let declinedAnswer = "Stopped before npm publish. Tell me what to do instead."
    static let statusAnswer = "The status page copy is shorter now: one sentence per incident state."

    static func sessions(elapsed: TimeInterval, start: Date, marks: DemoMarks = DemoMarks()) -> [LightSession] {
        let t = elapsed
        func at(_ second: TimeInterval) -> Date { start.addingTimeInterval(second) }
        var sessions: [LightSession] = []

        // docs-site, on the Mac: works from 1 s, answers at 6 s.
        var docs = base("demo-docs-0001", .mac, "docs-site", "Docs site build", start)
        docs.context = ContextGauge(tokens: 68_000, model: "claude-sonnet-5-5", window: 200_000, confidence: .exact)
        if t >= 6 {
            docs.status = .ready; docs.statusSince = at(6); docs.updatedAt = at(6)
            docs.lastMessage = docsAnswer
            docs.cacheMinutes = max(0, 59 - Int((t - 6) / 60))
        } else if t >= 1 {
            docs.status = .working; docs.statusSince = at(1); docs.updatedAt = at(1)
            docs.runningTool = RunningTool(tool: "Bash", detail: "npm run build", since: at(1))
        }
        sessions.append(docs)

        // api, on the build node: works from 8 s, asks at 11 s; the terminal answers it.
        var api = base("demo-api-00002", .build, "api", "Retry policy", start)
        api.context = ContextGauge(tokens: 640_000, model: "claude-opus-5-5", window: 1_000_000, confidence: .exact)
        api.surface = "terminal"
        if let answer = marks.answered[api.id], t >= answer.at {
            if !answer.allowed {
                api.status = .ready; api.statusSince = at(answer.at); api.updatedAt = at(answer.at)
                api.lastMessage = declinedAnswer
            } else if t < answer.at + 4 {
                api.status = .working; api.statusSince = at(answer.at); api.updatedAt = at(answer.at)
                api.runningTool = RunningTool(tool: "Bash", detail: "npm publish", since: at(answer.at))
            } else {
                api.status = .ready; api.statusSince = at(answer.at + 4); api.updatedAt = at(answer.at + 4)
                api.lastMessage = publishAnswer
            }
        } else if t >= 11 {
            api.status = .awaiting; api.statusSince = at(11); api.updatedAt = at(11)
            api.pendingAsk = "Bash: npm publish"
            api.cacheMinutes = max(0, 4 - Int((t - 11) / 60))
        } else if t >= 8 {
            api.status = .working; api.statusSince = at(8); api.updatedAt = at(8)
            api.runningTool = RunningTool(tool: "Edit", detail: "src/retry.ts", since: at(8))
        }
        sessions.append(api)

        // events, on the Mac: two conversations, one working with subagents, one answered twice.
        var calendar = base("demo-events-03", .mac, "events", "Event calendar", start)
        calendar.context = ContextGauge(tokens: 410_000, model: "claude-opus-5-5", window: 1_000_000, confidence: .exact)
        if t >= 1 {
            calendar.status = .working; calendar.statusSince = at(1); calendar.updatedAt = at(1)
            calendar.runningTool = RunningTool(tool: "Bash", detail: "npm test", since: at(1))
            calendar.activeSubagents = 2
        }
        sessions.append(calendar)

        var timezone = base("demo-evtz-0010", .mac, "events", "Timezone fix", start.addingTimeInterval(-60))
        timezone.context = ContextGauge(tokens: 120_000, model: "claude-sonnet-5-5", window: 200_000, confidence: .floor)
        if t >= 4 {
            timezone.status = .ready; timezone.statusSince = at(4); timezone.updatedAt = at(4)
            timezone.lastMessage = timezoneAnswer
            timezone.unreadAnswers = 2
        } else {
            timezone.status = .working; timezone.statusSince = start.addingTimeInterval(-60)
            timezone.runningTool = RunningTool(tool: "Edit", detail: "src/zones.ts", since: start.addingTimeInterval(-60))
        }
        sessions.append(timezone)

        // search-index, on the Mac: works from 2 s, pauses on a shell at 9 s.
        var search = base("demo-search-05", .mac, "search-index", "Reindex the catalogue", start)
        search.context = ContextGauge(tokens: 142_000, model: "claude-sonnet-5-5", window: 200_000, confidence: .floor)
        search.fileConflict = "src/catalogue.ts is also being edited in events"
        if t >= 9 {
            search.status = .waiting; search.statusSince = at(9); search.updatedAt = at(9)
            search.waitingOn = ["shell"]
        } else if t >= 2 {
            search.status = .working; search.statusSince = at(2); search.updatedAt = at(2)
            search.runningTool = RunningTool(tool: "Bash", detail: "python reindex.py", since: at(2))
        }
        sessions.append(search)

        // mobile-client, on the build node: works from 14 s, stops on a rate limit at 20 s.
        var mobile = base("demo-mobile-04", .build, "mobile-client", "Booking screen", start)
        mobile.context = ContextGauge(tokens: 44_000, model: "claude-haiku-4-5", window: 200_000, confidence: .exact)
        if t >= 20 {
            mobile.status = .failed; mobile.statusSince = at(20); mobile.updatedAt = at(20)
            mobile.failureReason = .rateLimit
        } else if t >= 14 {
            mobile.status = .working; mobile.statusSince = at(14); mobile.updatedAt = at(14)
            mobile.runningTool = RunningTool(tool: "Edit", detail: "BookingView.swift", since: at(14))
        }
        sessions.append(mobile)

        // billing-worker, a Codex session at rest for 40 minutes.
        var billing = base("demo-billing-6", .build, "billing-worker", "Invoice retries", start.addingTimeInterval(-40 * 60))
        billing.agent = .codex
        billing.context = ContextGauge(tokens: 96_000, model: "gpt-5.6-sol", window: 200_000, confidence: .declared)
        sessions.append(billing)

        // legacy-import, at rest for 13 hours: folded into «Resting».
        let legacy = base("demo-legacy-7", .mac, "legacy-import", "Legacy import", start.addingTimeInterval(-13 * 3_600))
        sessions.append(legacy)

        // checkout-api, on the machine that stopped answering: its last state, with its age.
        var checkout = base("demo-checkout8", .lab, "checkout-api", "Checkout totals",
                            start.addingTimeInterval(-labSilentFor - 240))
        checkout.status = .working
        checkout.context = ContextGauge(tokens: 300_000, model: "claude-opus-5-5", window: 1_000_000, confidence: .exact)
        checkout.runningTool = RunningTool(tool: "Bash", detail: "go test ./...", since: checkout.statusSince)
        checkout.updatedAt = start.addingTimeInterval(-labSilentFor)
        sessions.append(checkout)

        // status-page, hidden, with an answer: the hidden row lights up.
        var status = base("demo-status-9", .build, "status-page", "Status page copy", start.addingTimeInterval(-5 * 60))
        status.status = .ready
        status.lastMessage = statusAnswer
        status.context = ContextGauge(tokens: 30_000, model: "claude-haiku-4-5", window: 200_000, confidence: .exact)
        sessions.append(status)

        return sessions.map { apply(marks, to: $0, elapsed: t, start: start) }
    }

    /// A read answer rests; one marked unread is green again, until it is read once more.
    private static func apply(_ marks: DemoMarks, to session: LightSession, elapsed: TimeInterval, start: Date) -> LightSession {
        var session = session
        let since = session.statusSince.timeIntervalSince(start)
        let seenAt = marks.seen[session.id]
        let unreadAt = marks.unread[session.id]
        if let unreadAt, unreadAt <= elapsed, unreadAt > (seenAt ?? -.infinity) {
            // Marked unread after it was read: the answer is waiting again.
            if session.status == .idle, session.lastMessage != nil {
                session.status = .ready
                session.unreadAnswers = max(1, session.unreadAnswers)
            }
            return session
        }
        if let seenAt, session.status.clearsOnFocus, since <= seenAt {
            session.status = .idle
            session.pendingAsk = nil
            session.unreadAnswers = 0
        }
        return session
    }

    private static func base(_ id: String, _ machine: DemoMachine, _ folder: String, _ title: String, _ since: Date) -> LightSession {
        LightSession(id: id, sourceId: machine.rawValue, project: path(folder), title: title, status: .idle,
                     statusSince: since, updatedAt: since, permissionMode: "default")
    }

    /// The account the usage strip shows, and how much of its session limit is used.
    static let account = "design@example.com"
    static let allowanceUsed = 62
    static let allowanceResetMinutes = 95
}
