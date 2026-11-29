// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/execute.ts at dadbc495 (the UUID a
// session must be to be resumed) and
// server/src/services/heartbeat/run-state.ts (`truncateDisplayId`,
// `isCanonicalSessionIdForAdapter`). MIT, Copyright (c) 2025 Paperclip AI.
// Changed: two adapters, no session parameters but the id. See Ported/PAPERCLIP.md.
import Foundation

/// What a session id must be before anything is resumed on it.
public enum SessionId {

    static let uuid = try? NSRegularExpression(pattern: "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", options: [.caseInsensitive])
    /// How much of an id is shown. Never what is resumed.
    public static let displayLimit = 128

    public static func isUUID(_ id: String) -> Bool {
        uuid?.firstMatch(in: id, range: NSRange(id.startIndex..., in: id))?.range.length == id.utf16.count
    }

    /// One word of a command's own, that no option is mistaken for.
    static func isWord(_ id: String) -> Bool {
        let clean = id.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.whitespacesAndNewlines.contains($0) }
        return !id.isEmpty && id.count <= 512 && clean && !id.hasPrefix("-")
    }

    /// The id to resume, or nil: Claude Code's and Codex's are UUIDs, and a title
    /// would be searched for; a command's is any one word of its own. Of an agent
    /// of a folder's its descriptor says.
    // theirs: server/src/services/heartbeat/run-state.ts#isCanonicalSessionIdForAdapter at dadbc495
    public static func resumable(_ id: String?, adapter: TaskAdapter) -> String? {
        AgentRegistry.builtIn.first { $0.type == adapter }?.resumable(id)
    }

    /// The id as a person reads it, cut; nil for none.
    // theirs: server/src/services/heartbeat/run-state.ts#truncateDisplayId at dadbc495
    public static func display(_ id: String?) -> String? {
        guard let id, !id.isEmpty else { return nil }
        return id.count > displayLimit ? String(id.prefix(displayLimit)) : id
    }
}

/// Which session the next run goes on from (E26).
public enum SessionContinuity {
    public struct Run: Sendable, Equatable {
        public var session: String?
        public var code: RunErrorClass?
        public var dropped: String?
        /// The fingerprint of the text its system prompt was given.
        public var prompt: String?
        public init(session: String?, code: RunErrorClass? = nil, dropped: String? = nil, prompt: String? = nil) {
            self.session = session
            self.code = code
            self.dropped = dropped
            self.prompt = prompt
        }
    }

    public struct Next: Sendable, Equatable {
        /// The session to resume.
        public var resume: String?
        /// The session left behind, whose handoff the fresh one starts from.
        public var dropped: String?
        public init(resume: String? = nil, dropped: String? = nil) {
            self.resume = resume
            self.dropped = dropped
        }
    }

    /// - Parameters:
    ///   - runs: the newest first. A run that said nothing of a session changes
    ///     nothing; one that dropped it ends the line.
    ///   - prompt: the fingerprint of the text the next run's system prompt is
    ///     given: a session given another never hears it, and is left behind.
    public static func next(_ runs: [Run], prompt: String?) -> Next? {
        guard let next = next(runs) else { return nil }
        guard let session = next.resume, runs.first(where: { $0.session == session })?.prompt != prompt else { return next }
        return Next(dropped: session)
    }

    public static func next(_ runs: [Run]) -> Next? {
        for run in runs {
            if let code = run.code, code.dropsSession { return Next(dropped: run.dropped ?? run.session) }
            if let session = run.session { return Next(resume: session) }
        }
        return nil
    }
}
