// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/recovery/assigned-work-invariant.ts `continuationAllowance` and its
// constants; server/src/services/recovery/task-automatic-attempts.ts
// `transientRetryWithinTaskCap`; server/src/services/recovery/assigned-work-sweep.ts its
// repairs a minute. MIT, Copyright (c) 2025 Paperclip AI. Changed: every automatic start
// is counted, whatever asks, where theirs leaves a retry uncounted until the sweep has
// continued the task once. See Ported/PAPERCLIP.md.
import Foundation

/// How many times a piece of work starts by itself (E-T9, E-R6), and the machine (E-R8).
public enum RetryAllowance {

    public static let cap = 6
    public static let window: TimeInterval = 3600
    public static let baseSpacing: TimeInterval = 2 * 60
    public static let maxSpacing: TimeInterval = 15 * 60
    /// Automatic starts of the whole machine.
    public static let perMinute = 10

    public enum Answer: Equatable, Sendable {
        case allowed
        /// - Parameter capped: the hour is full; otherwise only too soon after the last.
        case refused(until: Date, capped: Bool)
    }

    private static func inWindow(_ dates: [Date], _ now: Date) -> [Date] {
        dates.filter { $0 > now.addingTimeInterval(-window) }.sorted(by: >)
    }

    /// The hour's cap alone: what a retry with a delay of its own asks.
    public static func underCap(_ recent: [Date], now: Date) -> Answer {
        let hour = inWindow(recent, now)
        guard hour.count >= cap else { return .allowed }
        return .refused(until: hour[cap - 1].addingTimeInterval(window), capped: true)
    }

    /// The cap and, below it, 2, 4, 8 and then 15 minutes after the last.
    // theirs: server/src/services/recovery/assigned-work-invariant.ts#continuationAllowance at dadbc495
    public static func continuation(_ recent: [Date], now: Date, spacedBy: [Date]? = nil) -> Answer {
        if case .refused(let until, let capped) = underCap(recent, now: now) { return .refused(until: until, capped: capped) }
        let spacing = inWindow(spacedBy ?? recent, now)
        guard let last = spacing.first else { return .allowed }
        let next = last.addingTimeInterval(min(maxSpacing, baseSpacing * pow(2, Double(spacing.count - 1))))
        return next > now ? .refused(until: next, capped: false) : .allowed
    }

    /// The machine's: ten in a rolling minute.
    public static func machine(_ recent: [Date], now: Date) -> Answer {
        let minute = recent.filter { $0 > now.addingTimeInterval(-60) }.sorted(by: >)
        guard minute.count >= perMinute else { return .allowed }
        return .refused(until: minute[perMinute - 1].addingTimeInterval(60), capped: true)
    }
}
