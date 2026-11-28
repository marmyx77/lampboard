import Foundation

/// The executor's caps (§10, Q7): how much one task may spend, and how much the
/// automatic runs may spend together, before the task is suspended with one
/// item that says so. Never silently: a cap that holds a task back writes it.
///
/// The person thinks in shares of a window («5% of the five-hour window»); the
/// provider counts dollars and tokens, which do not depend on the plan. Q7
/// measured the bridge on 28/11/2026: five `claude -p` runs took the five-hour
/// window from 0% to 21% for 11.83 $ and 3.30 M tokens (the four counters,
/// `modelUsage`), and the week from 39% to 41%. So one point of the five-hour
/// window is ~0.56 $ or ~157k tokens, one point of the week ~5.9 $ or ~1.65 M
/// tokens. The figures are configurable: another plan moves the percentages,
/// not the dollars.
///
/// - Per task: 5% of the five-hour window, in dollars and tokens: ~2.82 $,
///   ~787k tokens. Past either, the task is suspended.
/// - Cumulative, automatic runs only: for an account with a five-hour window,
///   40% of it over the last five hours (Q7's proposal: half the window stays
///   for the person's own work); for an account without one, 20% of the week
///   over the last seven days. An account whose windows could not be read gets
///   both.
/// - Live: a window read at 80% or more parks the task until its reset (§9).
///
/// Pure: windows and spending in, a verdict out.
public enum ExecutorCaps {

    /// Q7's bridge from a window's points to dollars and tokens.
    public struct Mapping: Equatable, Sendable {
        public var usdPerSessionPercent: Double = 11.835 / 21
        public var tokensPerSessionPercent: Double = 3_304_262 / 21
        public var usdPerWeekPercent: Double = 11.835 / 2
        public var tokensPerWeekPercent: Double = 3_304_262 / 2
        public init() {}
    }

    public struct Settings: Equatable, Sendable {
        /// One task's cap, as a share of the five-hour window.
        public var taskSessionPercent: Double = 5
        /// The automatic runs together, for an account with a five-hour window.
        public var autoSessionPercent: Double = 40
        /// The automatic runs together, for an account without one, as a share of the week.
        public var autoWeekPercent: Double = 20
        /// A window read at this much or more parks every task on the account.
        public var parkAtPercent: Int = 80
        public var mapping = Mapping()
        public init() {}

        /// The settings in the configuration's `caps` object; the keys it
        /// knows, each checked, and the names of those refused.
        public static func read(_ object: [String: Any]) -> (Settings, [String]) {
            var s = Settings()
            var refused: [String] = []
            func number(_ key: String, _ range: ClosedRange<Double>, _ set: (Double) -> Void) {
                guard let value = object[key] else { return }
                guard let n = (value as? NSNumber)?.doubleValue, n.isFinite, range.contains(n) else {
                    refused.append("caps.\(key)")
                    return
                }
                set(n)
            }
            number("taskSessionPercent", 0.1...100) { s.taskSessionPercent = $0 }
            number("autoSessionPercent", 0.1...100) { s.autoSessionPercent = $0 }
            number("autoWeekPercent", 0.1...100) { s.autoWeekPercent = $0 }
            number("parkAtPercent", 1...100) { s.parkAtPercent = Int($0) }
            number("usdPerSessionPercent", 0.0001...1000) { s.mapping.usdPerSessionPercent = $0 }
            number("tokensPerSessionPercent", 1...1e10) { s.mapping.tokensPerSessionPercent = $0 }
            number("usdPerWeekPercent", 0.0001...10000) { s.mapping.usdPerWeekPercent = $0 }
            number("tokensPerWeekPercent", 1...1e11) { s.mapping.tokensPerWeekPercent = $0 }
            return (s, refused)
        }
    }

    /// A cap in what the provider counts.
    public struct Budget: Equatable, Sendable {
        public var usd: Double
        public var tokens: Int
        public init(usd: Double, tokens: Int) {
            self.usd = usd
            self.tokens = tokens
        }
    }

    /// One window as read: how full, and when it empties.
    public struct Window: Equatable, Sendable {
        public var percent: Int
        public var resetsAt: Date?
        public init(percent: Int, resetsAt: Date?) {
            self.percent = percent
            self.resetsAt = resetsAt
        }
    }

    /// The account's windows.
    public enum Windows: Equatable, Sendable {
        /// Read from the provider: the five-hour window, when the plan has one, and the week.
        case read(session: Window?, week: Window?)
        /// Not read: both cumulative caps apply.
        case unknown
        /// Not an account with windows (a command adapter's provider): the
        /// caps are a spending cap, the week's.
        case none

        public static func from(_ limits: AccountLimits) -> Windows {
            var session: Window?
            var week: Window?
            for limit in limits.limits {
                switch limit.span {
                case .session: session = Window(percent: limit.percent, resetsAt: limit.resetsAt)
                case .week: week = Window(percent: limit.percent, resetsAt: limit.resetsAt)
                case .weekForModel: break
                }
            }
            return .read(session: session, week: week)
        }
    }

    /// What one automatic run spent, and when it started.
    public struct Spend: Equatable, Sendable {
        public var at: Date
        public var usd: Double
        public var tokens: Int
        public init(at: Date, usd: Double, tokens: Int) {
            self.at = at
            self.usd = usd
            self.tokens = tokens
        }
    }

    /// Why a task does not start.
    public struct Park: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// The account: one item per account.
            case quotaExhausted
            /// The task itself.
            case blocked
        }
        public var kind: Kind
        public var reason: String
        public var resumesAt: Date?
        public init(kind: Kind, reason: String, resumesAt: Date?) {
            self.kind = kind
            self.reason = reason
            self.resumesAt = resumesAt
        }
    }

    public enum Admission: Equatable, Sendable {
        /// Start it, with this many tokens at most.
        case go(tokenBudget: Int)
        case park(Park)
    }

    public static let session: TimeInterval = 5 * 3600
    public static let week: TimeInterval = 7 * 24 * 3600

    public static func taskBudget(_ s: Settings) -> Budget {
        Budget(usd: s.taskSessionPercent * s.mapping.usdPerSessionPercent,
               tokens: Int((s.taskSessionPercent * s.mapping.tokensPerSessionPercent).rounded()))
    }

    /// The cumulative caps that hold for these windows: over what span, how much, said how.
    public static func cumulative(_ s: Settings, _ windows: Windows) -> [(span: TimeInterval, budget: Budget, label: String)] {
        let five = (span: session, budget: Budget(usd: s.autoSessionPercent * s.mapping.usdPerSessionPercent,
                                                   tokens: Int((s.autoSessionPercent * s.mapping.tokensPerSessionPercent).rounded())),
                    label: "\(percent(s.autoSessionPercent)) of the five-hour window")
        let seven = (span: week, budget: Budget(usd: s.autoWeekPercent * s.mapping.usdPerWeekPercent,
                                                 tokens: Int((s.autoWeekPercent * s.mapping.tokensPerWeekPercent).rounded())),
                     label: "\(percent(s.autoWeekPercent)) of the week")
        switch windows {
        case .read(let sessionWindow, _): return sessionWindow != nil ? [five] : [seven]
        case .none: return [seven]
        case .unknown: return [five, seven]
        }
    }

    /// Whether a task may start now, and with how many tokens.
    /// - Parameters:
    ///   - automatic: started by a rule (a wake, a timer), not by the person.
    ///   - spent: the account's automatic runs, any age.
    public static func admit(_ s: Settings, windows: Windows, spent: [Spend], automatic: Bool, now: Date) -> Admission {
        if case .read(let sessionWindow, let weekWindow) = windows {
            for (name, window) in [("five-hour window", sessionWindow), ("week", weekWindow)] {
                guard let window, window.percent >= s.parkAtPercent else { continue }
                return .park(Park(kind: .quotaExhausted, reason: "the account's \(name) is at \(window.percent)%",
                                  resumesAt: window.resetsAt))
            }
        }
        var tokens = taskBudget(s).tokens
        guard automatic else { return .go(tokenBudget: tokens) }
        for cap in cumulative(s, windows) {
            let inSpan = spent.filter { now.timeIntervalSince($0.at) < cap.span }
            let usd = inSpan.reduce(0) { $0 + $1.usd }
            let used = inSpan.reduce(0) { $0 + $1.tokens }
            if usd >= cap.budget.usd || used >= cap.budget.tokens {
                // Back when enough of the oldest spending has left the span.
                var freed = 0.0, freedTokens = 0
                var back: Date?
                for spend in inSpan.sorted(by: { $0.at < $1.at }) {
                    freed += spend.usd
                    freedTokens += spend.tokens
                    if usd - freed < cap.budget.usd && used - freedTokens < cap.budget.tokens {
                        back = spend.at.addingTimeInterval(cap.span)
                        break
                    }
                }
                return .park(Park(kind: .quotaExhausted,
                                  reason: "automatic runs spent \(dollars(usd)) and \(used) tokens, past their cap of \(cap.label) (\(dollars(cap.budget.usd)), \(cap.budget.tokens) tokens)",
                                  resumesAt: back))
            }
            tokens = min(tokens, cap.budget.tokens - used)
        }
        return .go(tokenBudget: max(1, tokens))
    }

    /// Why a finished run is past its own cap, or nil.
    public static func over(_ s: Settings, usd: Double, tokens: Int) -> String? {
        let cap = taskBudget(s)
        guard usd > cap.usd || tokens > cap.tokens else { return nil }
        return "the run spent \(dollars(usd)) and \(tokens) tokens, past one task's cap of \(percent(s.taskSessionPercent)) of the five-hour window (\(dollars(cap.usd)), \(cap.tokens) tokens)"
    }

    static func dollars(_ usd: Double) -> String { String(format: "%.2f $", usd) }
    static func percent(_ p: Double) -> String { p == p.rounded() ? "\(Int(p))%" : String(format: "%.1f%%", p) }
}
