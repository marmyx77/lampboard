import Foundation

/// A run's name on the wire: `<execution>#<n>`.
public struct RunName: Equatable, Hashable, Sendable {
    public let execution: String
    public let n: Int

    public init(execution: String, n: Int) {
        self.execution = execution
        self.n = n
    }

    /// Nil for anything that is not one: it becomes a file's name.
    public init?(_ text: String) {
        let parts = text.split(separator: "#", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1].count <= 9, parts[1].utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }), let n = Int(parts[1]), n > 0,
              Self.isExecution(parts[0]) else { return nil }
        self.init(execution: String(parts[0]), n: n)
    }

    /// As `TaskExecutor.validId` has it.
    static func isExecution(_ id: Substring) -> Bool {
        guard (1...80).contains(id.utf8.count), let first = id.utf8.first, alphanumeric(first) else { return false }
        return id.utf8.allSatisfy { alphanumeric($0) || $0 == 0x2E || $0 == 0x5F || $0 == 0x2D }
    }

    private static func alphanumeric(_ c: UInt8) -> Bool { (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) }

    public var text: String { "\(execution)#\(n)" }
}

/// A page of a run's log asked for: from a place on, before a place, or its end.
public struct RunLogQuery: Codable, Equatable, Sendable {

    public enum Show: String, Codable, Sendable, CaseIterable {
        case all, tools, errors

        public func takes(_ kind: RunLogEntry.Kind) -> Bool {
            switch self {
            case .all: return true
            case .tools: return kind == .tool
            case .errors: return kind == .error || kind == .stderr
            }
        }
    }

    /// `<execution>#<n>`.
    public var run: String
    /// A run taken up again has a log per attempt; nil is the last.
    public var attempt: Int?
    /// A page's `next`: what comes after it.
    public var from: Int?
    /// A page's `start`: what comes before it. Neither of the two is the end.
    public var before: Int?
    /// Entries, at most.
    public var limit: Int?
    public var show: Show?
    /// Words an entry has in it, in any case.
    public var find: String?

    public init(run: String, attempt: Int? = nil, from: Int? = nil, before: Int? = nil, limit: Int? = nil, show: Show? = nil, find: String? = nil) {
        self.run = run
        self.attempt = attempt
        self.from = from
        self.before = before
        self.limit = limit
        self.show = show
        self.find = find
    }

    public static let defaultLimit = 200
    public static let maxLimit = 500
    public static let maxFind = 200

    /// Why it cannot be answered as written, or nil.
    public var problem: String? {
        if RunName(run) == nil { return "not a run" }
        if let attempt, !(1...9999).contains(attempt) { return "not an attempt" }
        if from != nil, before != nil { return "from or before, not both" }
        if let place = from ?? before, place < 0 { return "not a place in a log" }
        if let limit, !(1...Self.maxLimit).contains(limit) { return "limit is 1 to \(Self.maxLimit)" }
        if let find, find.count > Self.maxFind { return "find is at most \(Self.maxFind) characters" }
        return nil
    }
}

/// How a log stands.
public enum RunLogState: String, Codable, Sendable, CaseIterable {
    /// Somebody writes it now.
    case live
    /// Its writer closed it.
    case complete
    /// Its writer went without closing it: it ends where it ended.
    case cut
    /// Nothing was ever written.
    case none
    /// Kept for its days, and gone.
    case gone
    /// A newer `lampd`'s word.
    case unknown

    public init(from decoder: Decoder) throws {
        self = RunLogState(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// One try: a run of the same work, and which attempt of the run.
public struct RunTry: Codable, Equatable, Sendable {
    public var run: String
    public var attempt: Int
    /// The run's state (`RunState`), in its words.
    public var state: String
    public var log: RunLogState
    public var startedAt: Date?
    public var endedAt: Date?

    public init(run: String, attempt: Int, state: String, log: RunLogState, startedAt: Date?, endedAt: Date?) {
        self.run = run
        self.attempt = attempt
        self.state = state
        self.log = log
        self.startedAt = startedAt
        self.endedAt = endedAt
    }
}

public struct RunLogPage: Codable, Equatable, Sendable {

    /// Numbers that are not in the log: after one, before the other.
    public struct Gap: Codable, Equatable, Sendable {
        public var after: Int
        public var before: Int
        public init(after: Int, before: Int) {
            self.after = after
            self.before = before
        }
    }

    /// What is in the file and cannot be read, after a record.
    public struct Damage: Codable, Equatable, Sendable {
        public var after: Int
        public var at: Date?
        public var bytes: Int
        public init(after: Int, at: Date?, bytes: Int) {
            self.after = after
            self.at = at
            self.bytes = bytes
        }
    }

    public var run: String
    public var attempt: Int
    public var state: RunLogState
    public var entries: [RunLogEntry]
    /// What the process is writing and has not ended, when the page reaches the
    /// log's end: each page's takes the place of the one before.
    public var unfinished: [RunLogEntry]
    /// Where this page begins and ends, in bytes; `next` is asked for again to
    /// go on, whether or not anything was in it.
    public var start: Int
    public var next: Int
    /// There is something before it; there was already something after it.
    public var earlier: Bool
    public var more: Bool
    public var gaps: [Gap]
    public var damaged: [Damage]
    /// Bytes at the end of a log that is not written any more: a record that was not finished.
    public var torn: Int
    /// The log's own last moment, and this machine's when it answered.
    public var lastAt: Date?
    public var asOf: Date
    public var keptDays: Int
    public var tries: [RunTry]

    public init(run: String, attempt: Int, state: RunLogState, entries: [RunLogEntry] = [], unfinished: [RunLogEntry] = [],
                start: Int = 0, next: Int = 0, earlier: Bool = false, more: Bool = false, gaps: [Gap] = [], damaged: [Damage] = [], torn: Int = 0, lastAt: Date? = nil, asOf: Date, keptDays: Int,
                tries: [RunTry] = []) {
        self.run = run
        self.attempt = attempt
        self.state = state
        self.entries = entries
        self.unfinished = unfinished
        self.start = start
        self.next = next
        self.earlier = earlier
        self.more = more
        self.gaps = gaps
        self.damaged = damaged
        self.torn = torn
        self.lastAt = lastAt
        self.asOf = asOf
        self.keptDays = keptDays
        self.tries = tries
    }
}
