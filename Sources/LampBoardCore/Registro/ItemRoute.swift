import Foundation

/// Where the person's words about an item go: the conversation they reach, or
/// why there is none. Worked out on the machine that keeps the item, at the
/// moment it is asked, by one function that the page, the courier, a gift and an
/// undo all use: what the page promises is where the words go.
public struct ItemRoute: Codable, Sendable, Hashable {

    /// Kept as a word on the wire, so that a client meets one it does not know
    /// without refusing the row.
    public enum State: String, Sendable {
        /// The conversation runs here: it has the words within seconds.
        case live
        /// It is known and not running: it gets them when it starts.
        case rest
        /// The executor starts it by itself and hands it the words.
        case wake
        /// Nobody to write to.
        case none
    }

    public var state: String
    public var session: String?
    /// Who, as the person reads it: the role, the conversation's name, the project.
    public var name: String
    public var folder: String?
    /// For `none`: why, in a clause.
    public var why: String?
    /// A run of it is going now, though its conversation is not one the words reach at once
    /// (Mac round, 02/12): never said «not running» then.
    public var running: Bool?
    /// For `none`: the project's folder is no longer on its machine (a project taken away):
    /// nothing can be started there, and the item says so rather than offer «Start one».
    public var gone: Bool?
    /// For `rest` and `wake`: Claude Code will ask whether to trust `folder` before it starts there
    /// (a repository nobody trusted yet, whatever is trusted above it): a start must be in sight to
    /// be answered (Mac round, 04/12).
    public var asksTrust: Bool?
    /// The tmux session on the item's machine where a start of it sits on that question now.
    public var heldIn: String?

    public init(_ state: State, name: String, session: String? = nil, folder: String? = nil, why: String? = nil) {
        self.state = state.rawValue
        self.name = name
        self.session = session
        self.folder = folder
        self.why = why
    }

    public var kind: State { State(rawValue: state) ?? .none }

    /// Whether a «Starting …» said when the person pressed to start it has had its day (98): the
    /// conversation runs, or a run of it does; nothing left to answer in its terminal.
    public static func startIsOver(_ route: ItemRoute?) -> Bool {
        guard let route else { return false }
        return route.kind == .live || route.running == true
    }

    /// The sentence under the field, before anything is sent.
    public var sentence: String {
        switch kind {
        case .live: return "Goes into \(name), running now."
        case .rest where running == true, .wake where running == true: return "\(name) is running a task now: it gets this when it next starts."
        case .rest: return "\(name) is not running: it gets this when it starts."
        case .wake: return "\(name) gets this when it is next started."
        case .none: return "Nobody to write to yet: \(why ?? "no conversation is known")."
        }
    }
}

/// How far the person's answer (or undo) got, as the page and the history say it.
public struct ItemDelivery: Codable, Sendable, Hashable {

    public enum State: String, Sendable {
        case waiting, delivered
        /// It did not arrive, past the time it should have.
        case stuck
    }

    public var state: String
    /// When the person answered, when it arrived, and to whom.
    public var since: Date
    public var at: Date?
    public var to: String?
    /// Why it has not arrived, as a sentence.
    public var why: String?

    public init(_ state: State, since: Date, at: Date? = nil, to: String? = nil, why: String? = nil) {
        self.state = state.rawValue
        self.since = since
        self.at = at
        self.to = to
        self.why = why
    }

    public var kind: State? { State(rawValue: state) }

    /// How long an answer with nowhere to go, or that a running conversation
    /// does not take, waits before the person is told.
    public static let patience: TimeInterval = 10 * 60
    /// How long one waits for a conversation that is not running.
    public static let restPatience: TimeInterval = 60 * 60
    /// How long one waits for the executor to start its conversation.
    public static let wakePatience: TimeInterval = 6 * 3600

    /// The trip of an answered (or undone) item, or nil for any other.
    public static func of(_ entry: RegistroState.Entry, route: ItemRoute?, now: Date) -> ItemDelivery? {
        guard let closed = entry.closed, closed.reason == .answered || closed.reason == .undone else { return nil }
        return waiting(entry.delivery, since: closed.at, route: route, now: now)
    }

    /// The same for any of the person's words: an answer, a message, a gift.
    static func waiting(_ trip: RegistroState.AnswerDelivery, since: Date, route: ItemRoute?, now: Date) -> ItemDelivery {
        let name = route?.name
        if trip.delivered { return ItemDelivery(.delivered, since: since, at: trip.at, to: name) }
        let waited = now.timeIntervalSince(max(since, trip.from ?? since))
        func said(_ patience: TimeInterval, _ why: String) -> ItemDelivery {
            // Past the window nothing carries it, and the person was told within it.
            let stuck = waited > patience && waited <= RegistroState.answerWindow && !trip.dropped
            return ItemDelivery(stuck ? .stuck : .waiting, since: since, to: name, why: why)
        }
        if trip.unknown { return said(patience, trip.note ?? "Delivery not confirmed: check the conversation.") }
        if trip.failures >= RegistroState.AnswerDelivery.maxFailures { return said(patience, trip.note ?? "It was refused \(trip.failures) times.") }
        guard let route else { return ItemDelivery(.waiting, since: since, why: trip.note) }
        switch route.kind {
        case .none: return said(patience, "Nobody to send it to: \(route.why ?? "no conversation is known").")
        case .live: return said(patience, trip.note ?? "\(route.name) is running and has not taken it yet.")
        case .rest: return said(restPatience, trip.note ?? (route.running == true ? "\(route.name) is running a task now. It goes when it next starts." : "\(route.name) is not running. It goes when it starts."))
        case .wake: return said(wakePatience, trip.note ?? "\(route.name) gets it when it is next started.")
        }
    }
}

/// Who did something to an item, read from the word its event carries: only the
/// person's own devices are ever called «you».
public enum ItemActor: Sendable, Equatable {
    /// A device of the person's, by its name.
    case person(String)
    case agent(String)
    /// `lampd` in a terminal, which says nothing of who typed it.
    case commandLine
    case rule

    /// How an agent's name is written by `lampd item close`.
    public static let agentPrefix = "agent:"

    public var isAgent: Bool {
        if case .agent = self { return true }
        return false
    }

    public init(_ by: String) {
        switch by {
        // «you» was what `lampd item close` wrote when nobody said who.
        case "you", "lampd item": self = .commandLine
        case "lampd", "its check", "": self = .rule
        default:
            self = by.hasPrefix(Self.agentPrefix) ? .agent(String(by.dropFirst(Self.agentPrefix.count))) : .person(by)
        }
    }

    /// «by you», «by marketing», «from the command line», or nothing for a rule.
    public var by: String? {
        switch self {
        case .person: return "by you"
        case .agent(let name): return "by \(name)"
        case .commandLine: return "from the command line"
        case .rule: return nil
        }
    }
}
