import Foundation

/// When a long-running session (the director, a role) is replaced by a fresh one
/// that starts from the handoff note (§9). Three reasons, and only between turns:
/// the context has grown past ~150k, the cache has gone cold (~55 minutes idle —
/// Paperclip #4281: cold resumes fall from 20.5% to 2.8% cached), or the
/// instructions the session read at its start have changed. The rule is
/// LampBoard's: Paperclip does not rotate Claude sessions.
public enum SessionRotation {

    public enum Reason: String, Sendable, Equatable {
        case context, cold, instructions
    }

    public static let contextLimit = 150_000
    public static let coldAfter: TimeInterval = 55 * 60

    /// - Parameters:
    ///   - instructionsAtStart: a fingerprint of CLAUDE.md and AGENTS.md when
    ///     the session started; `instructionsNow` the same today. Either nil:
    ///     not known, not a reason.
    /// - Returns: why to rotate, or nil to keep the session.
    public static func decide(_ tokens: TranscriptTokens, now: Date,
                              instructionsAtStart: String? = nil, instructionsNow: String? = nil) -> Reason? {
        // Never in the middle of a turn: a tool waiting, an answer half written.
        guard tokens.betweenTurns else { return nil }
        if tokens.lastContext > contextLimit { return .context }
        if let at = tokens.lastAt, now.timeIntervalSince(at) > coldAfter { return .cold }
        if let start = instructionsAtStart, let current = instructionsNow, start != current { return .instructions }
        return nil
    }
}
