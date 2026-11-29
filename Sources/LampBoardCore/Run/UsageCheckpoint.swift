// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/usage-checkpoint.ts at dadbc495. MIT, Copyright (c)
// 2025 Paperclip AI. Changed: the totals already read once (`ClaudeStreamReader`)
// are saved, not their records; a pace, since a file is written and not a row.
// See Ported/PAPERCLIP.md.
import Foundation

/// What a run had spent when it was last looked at: what is left of it when its
/// process, and the one that runs it, are killed outright.
// theirs: packages/adapter-utils/src/usage-checkpoint.ts#createUsageCheckpointLog at dadbc495
public struct UsageCheckpoint: Codable, Sendable, Equatable {
    public var tokens: TaskTokens
    public var session: String?
    public var model: String?
    public var costUsd: Double?
    /// The result came: a partial count is never promoted to one.
    public var complete: Bool
    public var at: Date

    public init(tokens: TaskTokens, session: String?, model: String?, costUsd: Double?, complete: Bool, at: Date) {
        self.tokens = tokens
        self.session = session
        self.model = model
        self.costUsd = costUsd
        self.complete = complete
        self.at = at
    }
}

/// When a checkpoint is due: on a new total, not more often than its pace, and
/// always on the last.
public struct CheckpointPace {
    public let every: TimeInterval
    private var saved: (tokens: TaskTokens, complete: Bool, session: String?)?
    private var savedAt: Date?

    public init(every: TimeInterval = 2) { self.every = every }

    /// - Returns: the checkpoint to write, or nil when there is nothing new.
    public mutating func due(_ stream: ClaudeStreamReader, now: Date) -> UsageCheckpoint? {
        let complete = stream.complete && !stream.malformed
        let tokens = stream.complete ? stream.tokens : stream.running
        // Nothing said is not zero spent.
        guard stream.complete || tokens.calls > 0 || stream.session != nil else { return nil }
        if let saved, saved.tokens == tokens, saved.complete == complete, saved.session == stream.session { return nil }
        if !stream.complete, let savedAt, now.timeIntervalSince(savedAt) < every { return nil }
        saved = (tokens, complete, stream.session)
        // The session alone holds back nothing that is spent after it.
        if tokens.total > 0 { savedAt = now }
        return UsageCheckpoint(tokens: tokens, session: stream.session, model: stream.model, costUsd: stream.costUsd, complete: complete, at: now)
    }
}
