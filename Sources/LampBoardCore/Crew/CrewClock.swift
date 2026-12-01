import Foundation

/// A role's own clock as lampd keeps it and runs it (E-W21, T-R28): what the person set, and
/// what comes of it now. What a page shows of it is what rings.
public struct CrewClock: Codable, Equatable, Sendable {

    /// What the person sets: the knobs of Paperclip's timer policy, each with its effect.
    public struct Setting: Codable, Equatable, Sendable {
        /// Minutes between two looks; nil is no clock.
        public var every: Int?
        /// Skipped, with a receipt, when it has no work of its own to do or in progress.
        public var onlyWithWork: Bool
        /// Woken by what is not its clock too: work given to it, a comment, an answer.
        public var onDemand: Bool
        /// At most so many runs a UTC day, whatever woke them; 0 is none.
        public var dailyRuns: Int?
        /// At most so many cents spent a UTC day; 0 is none.
        public var dailyCents: Int?

        public init(every: Int? = nil, onlyWithWork: Bool = false, onDemand: Bool = true, dailyRuns: Int? = nil, dailyCents: Int? = nil) {
            self.every = every; self.onlyWithWork = onlyWithWork; self.onDemand = onDemand; self.dailyRuns = dailyRuns; self.dailyCents = dailyCents
        }

        public static let mostMinutes = 7 * 24 * 60
        public static let mostRuns = 10_000
        public static let mostCents = 1_000_000

        /// Why it cannot be kept, or nil.
        public var problem: String? {
            if let every, !(1...Self.mostMinutes).contains(every) { return "a clock rings every 1 minute to a week" }
            if let dailyRuns, !(0...Self.mostRuns).contains(dailyRuns) { return "runs a day are 0 to \(Self.mostRuns)" }
            if let dailyCents, !(0...Self.mostCents).contains(dailyCents) { return "cents a day are 0 to \(Self.mostCents)" }
            return nil
        }

        /// From the words an ask carries; nil when they are not a setting.
        public static func read(_ text: String) -> Setting? {
            guard let data = text.data(using: .utf8), let one = try? JSONDecoder().decode(Setting.self, from: data), one.problem == nil else { return nil }
            return one
        }

        public var text: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}" }
    }

    public var setting: Setting
    /// When it next rings, as things stand; nil for not by itself.
    public var next: Date?
    /// When it last rang.
    public var last: Date?
    /// Why it does not ring by itself, when it does not.
    public var quiet: String?
    /// Runs of the role since the UTC day began, and cents spent.
    public var runsToday: Int
    public var centsToday: Int
    /// Its cap of the day is reached: nothing starts it before then.
    public var cappedUntil: Date?

    public init(setting: Setting, next: Date? = nil, last: Date? = nil, quiet: String? = nil, runsToday: Int = 0, centsToday: Int = 0, cappedUntil: Date? = nil) {
        self.setting = setting; self.next = next; self.last = last; self.quiet = quiet; self.runsToday = runsToday; self.centsToday = centsToday; self.cappedUntil = cappedUntil
    }

    /// «every 15 min», «every hour».
    public static func every(_ minutes: Int) -> String {
        if minutes % 1440 == 0 { return minutes == 1440 ? "every day" : "every \(minutes / 1440) days" }
        if minutes % 60 == 0 { return minutes == 60 ? "every hour" : "every \(minutes / 60) hours" }
        return minutes == 1 ? "every minute" : "every \(minutes) min"
    }
}

extension TimerPolicy {
    /// The policy a setting makes; nil when it says nothing a default does not: no clock, woken
    /// by anything, no cap. Caps with no clock are kept: they hold whatever wakes it.
    public init?(_ setting: CrewClock.Setting) {
        guard setting != CrewClock.Setting() else { return nil }
        self.init(enabled: setting.every != nil, every: (setting.every ?? 0) * 60, onDemand: setting.onDemand, onlyWithWork: setting.onlyWithWork,
                  dailyRuns: setting.dailyRuns, dailyMicroUsd: setting.dailyCents.map { $0 * 10_000 })
    }

    /// What the person set, as a page shows it.
    public var setting: CrewClock.Setting {
        CrewClock.Setting(every: enabled && every > 0 ? max(1, every / 60) : nil, onlyWithWork: onlyWithWork, onDemand: onDemand,
                          dailyRuns: dailyRuns, dailyCents: dailyMicroUsd.map { $0 / 10_000 })
    }
}
