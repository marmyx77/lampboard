import Foundation

/// A session of another agent than Claude Code, as tmux keeps it (r5.3 §21).
///
/// Such an agent writes no transcript LampBoard reads and sends no hook, so its
/// row cannot come from where Claude Code's come from. What exists is the tmux
/// session LampBoard started it in, tagged with the agent and the id LampBoard
/// chose (`NewSession.agentTags`): while that session is there the row is open;
/// when it ends — the agent quit, the person ended it — the row goes. Its lamp
/// is at rest, the honest colour for "running, state unknown", unless a reader
/// of that agent's own state says more (opencode: `OpencodeState`). Nothing
/// here ever paints working, waiting or ready from the pane alone.
public struct AgentPane: Equatable, Sendable {
    /// The agent's id, as `SessionAgent.id` writes it.
    public let agent: String
    /// The id LampBoard chose at the start: the row's.
    public let sessionId: String
    /// The folder it was started in.
    public let folder: String
    /// Where it sits, with its launch tag.
    public let place: TmuxPlace
    /// When its tmux session was made.
    public let created: Date?
    /// What its own state says, where LampBoard can read it.
    public let reading: AgentReading?

    private init(checked agent: String, sessionId: String, folder: String, place: TmuxPlace, created: Date?,
                 reading: AgentReading?) {
        self.agent = agent
        self.sessionId = sessionId
        self.folder = folder
        self.place = place
        self.created = created
        self.reading = reading
    }

    /// The tmux options a start tags it with.
    public static let agentOption = "@lampboard-agent"
    public static let sessionOption = "@lampboard-session"

    /// The format for `tmux list-panes -a -F`: the tags, where the pane is,
    /// when its session was made, and its folder last, where a tab in it
    /// cannot shift the other fields.
    public static let format = "#{\(agentOption)}\t#{\(sessionOption)}\t#{@lampboard}\t#{session_created}\t#{window_index}\t#{pane_index}\t#{session_name}\t#{session_path}"

    /// The panes of another agent in `list-panes` output: one per session, its
    /// first pane; lines without both tags, or with anything that is not
    /// what a start writes, are skipped.
    public static func panes(_ output: String) -> [AgentPane] {
        var found: [String: AgentPane] = [:]
        var order: [String] = []
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: "\t", maxSplits: 7, omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 8, let window = Int(fields[4]), let pane = Int(fields[5]),
                  let place = TmuxPlace(session: fields[6], window: window, pane: pane, launch: fields[2]),
                  let made = AgentPane(agent: fields[0], sessionId: fields[1], folder: fields[7], place: place,
                                       created: Double(fields[3]).map(Date.init(timeIntervalSince1970:)))
            else { continue }
            if let known = found[made.sessionId] {
                guard (window, pane) < (known.place.window, known.place.pane) else { continue }
            } else {
                order.append(made.sessionId)
            }
            found[made.sessionId] = made
        }
        return order.compactMap { found[$0] }
    }

    /// `nil` unless every field is one a start writes: a known agent's id or a
    /// command's, a conversation id of LampBoard's, an absolute folder. Claude
    /// Code is never one: its row is its own files'.
    public init?(agent: String, sessionId: String, folder: String, place: TmuxPlace, created: Date?) {
        let id = sessionId.lowercased()
        guard SessionAgent.isId(agent), agent != SessionAgent.claudeCode.id,
              id.count == 36, ModReport.isSessionId(id), folder.hasPrefix("/"),
              !folder.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        self.init(checked: agent, sessionId: id, folder: folder, place: place, created: created, reading: nil)
    }

    /// The same pane, with what its agent's state says.
    public func with(reading: AgentReading?) -> AgentPane {
        AgentPane(checked: agent, sessionId: sessionId, folder: folder, place: place, created: created, reading: reading)
    }

    /// The agent's name, for the row.
    public var agentName: String { SessionAgent.name(ofId: agent) ?? agent }

    /// Its row, on `host` (`nil`: this Mac). At rest unless its reading says
    /// otherwise; dated by the reading, else by when it was started.
    public func row(host: String?, now: Date) -> SessionState {
        let at = reading?.at ?? created ?? now
        return SessionState(
            id: sessionId, status: reading?.status ?? .idle, workspace: Workspace(path: folder, host: host),
            updatedAt: at, statusSince: at, harness: .agent, entrypoint: agent, origin: .terminal
        )
    }

    /// A record of the remote probe's `agents` (`RemoteProbeScript`), with
    /// the opencode messages it read beside it.
    static func decoded(_ record: [String: Any], at now: Date) -> AgentPane? {
        guard let agent = record["agent"] as? String, let session = record["sessionId"] as? String,
              let folder = record["folder"] as? String, let tmux = record["tmux"] as? [String: Any],
              let name = tmux["session"] as? String, let window = (tmux["window"] as? NSNumber)?.intValue,
              let paneIndex = (tmux["pane"] as? NSNumber)?.intValue,
              let place = TmuxPlace(session: name, window: window, pane: paneIndex, launch: tmux["launch"] as? String),
              let pane = AgentPane(agent: agent, sessionId: session, folder: folder, place: place,
                                   created: (record["created"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) })
        else { return nil }
        guard agent == SessionAgent.opencode.id, let messages = record["opencode"] as? [[String: Any]] else { return pane }
        return pane.with(reading: OpencodeState.reading(OpencodeState.messages(messages), now: now))
    }
}

/// What an agent's own state says of its session: a status, and since when.
public struct AgentReading: Equatable, Sendable {
    public let status: SessionStatus
    public let at: Date

    public init(status: SessionStatus, at: Date) {
        self.status = status
        self.at = at
    }
}

/// opencode's state of a session, read from its own storage (r5.3 §21).
///
/// opencode 1.x keeps every session in one SQLite file, `opencode.db`, in its
/// data folder (`$XDG_DATA_HOME/opencode`, `~/.local/share/opencode` without
/// it, on Linux and on a Mac alike). A session is a row of `session_v2`, with
/// the folder it runs in; its messages are rows of `session_message` in order
/// (`seq`), each a type and a JSON body. Measured on opencode 1.19.6: a turn is
/// `user`, then `assistant` messages — each with `time.completed` once it is
/// streamed, `finish` `tool-calls` while the loop goes on and `stop` at the
/// end, tool parts with `state.status` — and the run closes with an `idle`
/// message whose `outcome` is `succeeded`, `interrupted` or `failed`.
///
/// Older versions kept JSON files under `storage/session/`; those are not read,
/// and such a session's row says open or closed like any other agent's.
public enum OpencodeState {

    /// One message, in the fields the reading needs.
    public struct Message: Equatable, Sendable {
        public let type: String
        public let created: Date?
        public let completed: Date?
        public let finish: String?
        public let error: Bool
        public let outcome: String?
        /// Its tool parts' `state.status`.
        public let tools: [String]

        public init(type: String, created: Date? = nil, completed: Date? = nil, finish: String? = nil,
                    error: Bool = false, outcome: String? = nil, tools: [String] = []) {
            self.type = type
            self.created = created
            self.completed = completed
            self.finish = finish
            self.error = error
            self.outcome = outcome
            self.tools = tools
        }

        /// From a message's type and body: opencode's own, or the small one the
        /// remote probe sends (`tools` instead of `content`, `error` a flag).
        public init?(type: String, body: [String: Any]) {
            guard !type.isEmpty else { return nil }
            let time = body["time"] as? [String: Any]
            func date(_ key: String) -> Date? {
                (time?[key] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
            }
            let tools: [String]
            if let small = body["tools"] as? [String] {
                tools = small
            } else {
                tools = ((body["content"] as? [[String: Any]]) ?? []).filter { $0["type"] as? String == "tool" }
                    .compactMap { ($0["state"] as? [String: Any])?["status"] as? String }
            }
            let error = (body["error"] as? Bool) ?? (body["error"].map { !($0 is NSNull) } ?? false)
            self.init(type: type, created: date("created"), completed: date("completed"),
                      finish: body["finish"] as? String, error: error, outcome: body["outcome"] as? String, tools: tools)
        }

        /// The small body the remote probe sends, as `init(type:body:)` reads it.
        public static func small(_ body: [String: Any]) -> [String: Any] {
            Message(type: "x", body: body).map { message in
                var small: [String: Any] = ["tools": message.tools, "error": message.error]
                var time: [String: Any] = [:]
                if let created = message.created { time["created"] = Int(created.timeIntervalSince1970 * 1000) }
                if let completed = message.completed { time["completed"] = Int(completed.timeIntervalSince1970 * 1000) }
                small["time"] = time
                if let finish = message.finish { small["finish"] = finish }
                if let outcome = message.outcome { small["outcome"] = outcome }
                return small
            } ?? [:]
        }
    }

    /// How long a prompt with no answer begun reads as working: opencode writes
    /// the assistant's message as soon as it starts to stream, so a prompt left
    /// alone longer than this is one nothing is answering.
    public static let promptAnswersWithin: TimeInterval = 120

    /// The session's state from its last messages, the newest first.
    ///
    /// - working: an assistant message still streaming, a tool pending or
    ///   running, a step that ended asking for tools (the loop goes on), or a
    ///   prompt just sent;
    /// - ready: the run closed with `succeeded`, or an answer finished without
    ///   one yet — there is something to read;
    /// - failed: the run closed with `failed`, or an answer ended in an error;
    /// - idle: nothing in it yet, a run interrupted, or anything else.
    public static func reading(_ messages: [Message], now: Date) -> AgentReading? {
        guard let last = messages.first(where: { ["user", "assistant", "idle", "synthetic"].contains($0.type) }) else {
            return nil
        }
        let at = last.completed ?? last.created ?? now
        switch last.type {
        case "idle":
            switch last.outcome {
            case "succeeded"?: return AgentReading(status: .ready, at: at)
            case "failed"?: return AgentReading(status: .failed, at: at)
            default: return AgentReading(status: .idle, at: at)
            }
        case "assistant":
            if last.completed == nil || last.tools.contains(where: { $0 == "running" || $0 == "pending" })
                || last.finish == "tool-calls" {
                return AgentReading(status: .working, at: last.created ?? at)
            }
            return AgentReading(status: last.error ? .failed : .ready, at: at)
        default:
            // A prompt (`user`, or opencode's own `synthetic`): working while
            // an answer can still be coming.
            guard let created = last.created, now.timeIntervalSince(created) < promptAnswersWithin else {
                return AgentReading(status: .idle, at: at)
            }
            return AgentReading(status: .working, at: created)
        }
    }

    /// Messages from a list of `{"type", "data"}` records, `data` a body or
    /// a JSON string of one; the unreadable are skipped.
    public static func messages(_ records: [[String: Any]]) -> [Message] {
        records.compactMap { record in
            guard let type = record["type"] as? String else { return nil }
            var body = record["data"] as? [String: Any]
            if body == nil, let text = record["data"] as? String {
                body = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
            }
            return body.flatMap { Message(type: type, body: $0) }
        }
    }

    /// opencode's database on a machine whose home is `home`.
    public static func database(home: String, dataHome: String?) -> String {
        let base = dataHome.flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + "/.local/share"
        return base + "/opencode/opencode.db"
    }

    /// The last messages of the session opencode runs in the first parameter
    /// (a folder), begun no earlier than the second (milliseconds since 1970):
    /// the newest top-level session there, not archived. The newest first.
    public static let query = """
        SELECT type, data FROM session_message WHERE session_id = (
          SELECT id FROM session_v2 WHERE directory = ? AND time_created >= ?
            AND time_archived IS NULL AND parent_id IS NULL
          ORDER BY time_updated DESC LIMIT 1)
        ORDER BY seq DESC LIMIT 12
        """

    /// The earliest an opencode session may begin to be the pane's: a little
    /// before the tmux session was made, for two clocks a second apart.
    public static func since(_ created: Date?) -> Int64 {
        Int64(((created?.timeIntervalSince1970 ?? 0) - 5) * 1000)
    }
}
