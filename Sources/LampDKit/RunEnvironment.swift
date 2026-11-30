// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/server-utils.ts at dadbc495, the strip lists of
// `runChildProcess`. MIT, Copyright (c) 2025 Paperclip AI. Changed: the variables
// Claude Code 2.1.332 gives its own children added, the run's mark. See
// Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// What a run's process gets of the environment it is started from.
public enum RunEnvironment {

    /// Variables of the Claude Code session `lampd` was started in: they tell a
    /// `claude` it is inside another, or hand it that session's socket and token.
    static let nesting = ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SESSION", "CLAUDE_CODE_PARENT_SESSION",
                          "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_SESSION_ATTENDED",
                          "CLAUDE_CODE_MESSAGING_SOCKET", "CLAUDE_CODE_MESSAGING_TOKEN", "CLAUDE_CODE_BRIDGE_SESSION_ID",
                          "CLAUDE_CODE_CHILD_NOTES_DIR", "CLAUDE_CODE_EXECPATH", "CLAUDE_PID"]
    /// systemd's own channel to the unit's main process.
    static let serviceManager = ["NOTIFY_SOCKET", "LISTEN_FDS", "LISTEN_PID", "LISTEN_FDNAMES"]
    /// The run's mark: what it starts inherits it, whatever group it moves to.
    public static let mark = "LAMPBOARD_RUN_MARK"

    /// The inherited variables, the invocation's over them (`nil` takes one
    /// away), and the strip last: neither side can bring one back.
    public static func child(of inherited: [String: String], over: [String: String?], mark value: String) -> [String: String] {
        // Who another run was, or whoever started the service, is nobody here.
        var out = inherited.filter { !RunVariables.isOwn($0.key) }
        for (key, value) in over { out[key] = value }
        for key in nesting + serviceManager { out[key] = nil }
        out[mark] = value
        return out
    }
}
