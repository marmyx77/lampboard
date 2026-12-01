// Ported from Paperclip (github.com/paperclipai/paperclip), server/src/services/heartbeat/agent-directory-busy.ts
// at dadbc495: `prepareWithAgentDirectoryDeferral`, `agentDirectoryBusyRetryDelayMs`, the constants
// (thirty deferrals, 5 s and 10 s of jitter, a reattach's 30 s). MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a deferral is the queued run left in its line until its time, in lampd's store; nothing is
// charged for it. E-T17. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A role's home another run still holds (E-T17): an ordinary start is put off at once, 5 to 15
/// seconds, at most thirty times, uncharged; a run that attaches to its claim waits in its own process
/// for up to thirty seconds.
public enum AgentHomeBusy {

    public static let maxDeferrals = 30
    public static let retryMin: TimeInterval = 5
    public static let retryJitter: TimeInterval = 10
    public static let reattachWait: TimeInterval = 30
    /// The cause a run is ended with when its home stayed busy through every deferral.
    public static let code = "agent_directory_busy"

    /// The home was busy past what may be waited.
    public struct Deferral: Error, Equatable, CustomStringConvertible {
        public var description: String { "Another run of this agent is still using its files" }
    }

    /// Busy now: what `prepare` throws to be tried again.
    public struct Busy: Error, Equatable {}

    // theirs: server/src/services/heartbeat/agent-directory-busy.ts#prepareWithAgentDirectoryDeferral at dadbc495
    /// `prepare` tried until it is not busy: at once for an ordinary start (no wait), for up to `wait`
    /// seconds for a reattach, 100 ms doubled each time to 2 s.
    public static func prepare<T>(_ prepare: () throws -> T, wait: TimeInterval = 0, now: () -> Date = Date.init,
                                  sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) throws -> T {
        let deadline = now().addingTimeInterval(wait)
        var delay: TimeInterval = 0.1
        while true {
            do { return try prepare() } catch is Busy {
                if now().addingTimeInterval(delay) > deadline { throw Deferral() }
                sleep(delay)
                delay = min(delay * 2, 2)
            }
        }
    }

    // theirs: server/src/services/heartbeat/agent-directory-busy.ts#agentDirectoryBusyRetryDelayMs at dadbc495
    public static func delay(random: () -> Double = { Double.random(in: 0..<1) }) -> TimeInterval {
        retryMin + (min(max(random(), 0), 0.999) * retryJitter * 1000).rounded(.down) / 1000
    }

    /// What a queued run of a busy home is told.
    public enum Turn: Equatable {
        /// Put off until then: `count` deferrals so far.
        case wait(until: Date, count: Int, fresh: Bool)
        /// Thirty were not enough.
        case refuse(String)
    }

    /// Asked in the launch's transaction; nil when the home is free (and its deferrals are forgotten).
    static func turn(_ tx: StoreTransaction, run: String, busy: Bool, random: () -> Double = { Double.random(in: 0..<1) }) throws -> Turn? {
        let row = try tx.query("SELECT count, until FROM agentHomeDeferrals WHERE run = ?", [.text(run)]).first
        guard busy else {
            if row != nil { try tx.query("DELETE FROM agentHomeDeferrals WHERE run = ?", [.text(run)]) }
            return nil
        }
        let count = row?["count"]?.int ?? 0
        if let until = row?["until"]?.text.flatMap(EngineRowCodec.date), until > tx.at { return .wait(until: until, count: count, fresh: false) }
        guard count < maxDeferrals else { return .refuse("its role's home stayed busy through \(maxDeferrals) deferrals: another run of it still holds its files") }
        return .wait(until: tx.at.addingTimeInterval(delay(random: random)), count: count + 1, fresh: true)
    }

    /// Written after the launch's transaction was undone.
    static func keep(_ paths: LampDPaths, run: String, until: Date, count: Int, now: Date) {
        _ = try? Store.open(paths, now: { now }).write { tx in
            try tx.query("INSERT INTO agentHomeDeferrals (run, count, until) VALUES (?, ?, ?) ON CONFLICT(run) DO UPDATE SET count = excluded.count, until = excluded.until",
                         [.text(run), .int(Int64(count)), .text(EngineRowCodec.stamp(until))])
        }
    }
}
