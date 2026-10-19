import Foundation
import LampBoardCore

/// How one source stands, as the store last heard it.
struct SourceStatus: Sendable, Equatable {
    let sourceId: String
    let name: String
    /// When the state the phone holds was true on the source.
    let stateAt: Date?
    let reachable: Bool
    /// Since when it has not answered, when it does not.
    let unreachableSince: Date?
    /// A paired machine's condition; `nil` for the demo.
    var condition: MachineCondition? = nil
}

/// One line of the problem strip.
struct SourceIssue: Identifiable, Sendable, Equatable {
    enum Kind: String, Sendable, Equatable {
        case unreachable, stale
        /// The first connection is on its way.
        case connecting
        /// Lights read from the sessions' own files: what they cannot show, said.
        case limited
        /// `lampd` answers with its service stopped: it reads the files itself.
        case readingFiles
        /// The machine does not take this phone's key.
        case keyRefused
        /// The machine presented another host key: nothing was sent.
        case hostKeyChanged
        /// The relay refused, is out of reach, or asked this machine to wait:
        /// its notifications are not arriving (§2.8: «mai silenzio»).
        case notifications
        /// «While you were away», as the machine counted it (§5.8).
        case away
        /// iOS refused Local Network to LampBoard: Bonjour finds no Mac at home
        /// (§2.5). Tapped, it opens Settings.
        case localNetwork
    }
    let sourceId: String
    let kind: Kind
    let text: String
    /// Why a machine is read with the action key, for `.limited`.
    var fallback: ReadFallback? = nil
    var id: String { sourceId + ":" + kind.rawValue }

    /// A notice that says something about trust in the rows, not that they are
    /// old: the rows stay at full strength under it.
    var dims: Bool {
        switch kind {
        case .connecting, .limited, .readingFiles, .notifications, .away, .localNetwork: return false
        default: return true
        }
    }
}

/// How often a machine without `v1` is read over ssh while the app is in front.
///
/// Ten seconds, not the Mac's twenty (`AppConfig.remotePollInterval`): on a phone
/// the column is looked at, not glanced at beside other work, and a row that
/// changes twenty seconds late reads as a column that does not update. A look
/// costs little: measured from the test Mac to the always-on machine over a held
/// connection, 0.08-0.09 s for 25.7 KB with sixteen live sessions. Back in front
/// and on pull-to-refresh it looks at once (`LightsStore`).
enum ProbeTiming {
    static let interval: TimeInterval = 10
}

/// The problem strip (L.F10): a source that cannot be reached, or a state too old
/// to trust. A silent machine keeps its rows, grey with their age, never an empty list (D21).
enum SourceHealth {

    /// The strip's line for a denied Local Network, when it matters: a Mac is
    /// paired, or nothing is (the welcome looks for one).
    static func localNetworkIssue(denied: Bool, macPaired: Bool, nothingPaired: Bool) -> SourceIssue? {
        guard denied, macPaired || nothingPaired else { return nil }
        return SourceIssue(sourceId: "bonjour", kind: .localNetwork,
                           text: "Local Network is off for LampBoard · it cannot find your Mac at home. Tap to open Settings.")
    }

    /// A ping every 15 s; one lost ping lights nothing, two do (E13: 2 × interval + 5 s).
    static let pingInterval: TimeInterval = 15
    static var staleAfter: TimeInterval { 2 * pingInterval + 5 }

    static func issues(_ sources: [SourceStatus], now: Date, calendar: Calendar = .current) -> [SourceIssue] {
        sources.compactMap { source in
            switch source.condition {
            case .hostKeyChanged?:
                return SourceIssue(sourceId: source.sourceId, kind: .hostKeyChanged,
                                   text: "\(source.name) presented another host key · nothing was sent")
            case .keyRefused?:
                return SourceIssue(sourceId: source.sourceId, kind: .keyRefused,
                                   text: "\(source.name) refused this phone's key")
            case .connecting?:
                return SourceIssue(sourceId: source.sourceId, kind: .connecting,
                                   text: "Connecting to \(source.name)…")
            case .unreachable(let why)?:
                let since = source.unreachableSince ?? now
                var text = "\(source.name) unreachable for \(ShortSpan.label(since: since, now: now))"
                if let at = source.stateAt { text += " · rows from \(clock(at, calendar: calendar))" }
                text += " · " + why
                return SourceIssue(sourceId: source.sourceId, kind: .unreachable, text: text)
            case .limited(let why)?:
                if let at = source.stateAt, now.timeIntervalSince(at) > staleAfter + ProbeTiming.interval {
                    return SourceIssue(sourceId: source.sourceId, kind: .stale,
                                       text: "\(source.name): state is \(ShortSpan.label(since: at, now: now)) old")
                }
                let age = source.stateAt.map { " · read \(ShortSpan.label(since: $0, now: now)) ago" } ?? ""
                return SourceIssue(sourceId: source.sourceId, kind: .limited,
                                   text: "\(source.name): state from session files\(age)\(Self.fallbackWords(why))",
                                   fallback: why)
            case .readingFiles?:
                if let at = source.stateAt, now.timeIntervalSince(at) > staleAfter {
                    return SourceIssue(sourceId: source.sourceId, kind: .stale,
                                       text: "\(source.name): state is \(ShortSpan.label(since: at, now: now)) old")
                }
                return SourceIssue(sourceId: source.sourceId, kind: .readingFiles,
                                   text: "\(source.name): reading files · its LampBoard service is stopped")
            case .live?, nil:
                break
            }
            if !source.reachable {
                let since = source.unreachableSince ?? source.stateAt ?? now
                var text = "\(source.name) unreachable for \(ShortSpan.label(since: since, now: now))"
                if let at = source.stateAt { text += " · rows from \(clock(at, calendar: calendar))" }
                return SourceIssue(sourceId: source.sourceId, kind: .unreachable, text: text)
            }
            if let at = source.stateAt, now.timeIntervalSince(at) > staleAfter {
                return SourceIssue(sourceId: source.sourceId, kind: .stale,
                                   text: "\(source.name): state is \(ShortSpan.label(since: at, now: now)) old")
            }
            return nil
        }
    }

    /// A machine's notifications, from the relay's last answer in its `hello`:
    /// nothing when they work, or when this phone has them off.
    ///
    /// - Parameter lastVerified: when the last push from this machine that the
    ///   phone opened and verified was sent. One later than the relay's bad
    ///   answer says the relay works again: `hello` is read once per connection,
    ///   and a single timeout must not keep the strip alarmed until the next one
    ///   (18/10: one 15 s timeout at 21:13, every push after it arriving).
    static func pushIssue(sourceId: String, name: String, relay: V1RelayHealth?, enabled: Bool,
                          lastVerified: Date? = nil, now: Date, calendar: Calendar = .current) -> SourceIssue? {
        guard enabled, let relay, relay.outcome != "ok" else { return nil }
        if relay.holdUntil == nil, let lastVerified, lastVerified > relay.at { return nil }
        let text: String
        if let until = relay.holdUntil, until > now {
            text = "Notifications from \(name) paused by the relay until \(clock(until, calendar: calendar)) · it asked to wait \(ShortSpan.label(seconds: until.timeIntervalSince(now)))"
        } else if relay.outcome == "quota" {
            return nil
        } else if relay.outcome == "unreachable" {
            text = "Notifications from \(name) are not arriving · the relay cannot be reached since \(clock(relay.at, calendar: calendar))"
        } else {
            text = "Notifications from \(name) are not arriving · the relay refused\(relay.reason.map { " (\($0))" } ?? "")"
        }
        return SourceIssue(sourceId: sourceId, kind: .notifications, text: text)
    }

    /// The part of the strip's line that says why the read key did not serve the lights.
    static func fallbackWords(_ why: ReadFallback?) -> String {
        switch why {
        case .readKeyRefused?: return " · read key not authorised there"
        case .noService(tailscaleSSH: true)?: return " · port 22 on the tailnet is Tailscale SSH"
        case .noService(tailscaleSSH: false)?: return " · no LampBoard service answered"
        case nil: return ""
        }
    }

    /// Sources whose rows are drawn grey: what they show may no longer be true.
    static func dimmed(_ sources: [SourceStatus], now: Date) -> Set<String> {
        Set(issues(sources, now: now).filter(\.dims).map(\.sourceId))
    }

    private static func clock(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
