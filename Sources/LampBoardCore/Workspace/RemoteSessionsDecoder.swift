import Foundation

/// Turns what a remote machine reports into `LiveSession` values.
///
/// The node runs the two checks that only make sense where the processes are —
/// `kill(pid, 0)` and the transcript's modification time — and emits one JSON
/// array. This is the boundary where that crosses into the domain, so it
/// validates the way `HookPayloadDecoder` does: nothing required is ever inferred
/// or defaulted.
///
/// **One bad record does not lose the others.** The output comes from a machine
/// whose Claude Code version we do not control; a single unparsable entry is not
/// a reason to blank the column for the whole host.
public enum RemoteSessionsDecoder {

    /// Everything one probe of a node said: its live sessions, and the editor
    /// windows open there.
    ///
    /// The windows are what put a remote row in the right folder. A hook's `cwd`
    /// follows every `cd` the session makes, so a session that started in
    /// `simlab` and stepped into `simlab/experiment` reported the
    /// second — and with nothing to resolve it against, the row took that name
    /// and the click looked for a window nobody had open (D51).
    public struct Report: Equatable, Sendable {
        public let sessions: [LiveSession]
        public let windows: [IDEWindow]
        /// The sessions of another agent LampBoard started there, one per
        /// tmux session (r5.3 §21).
        public let agents: [AgentPane]

        public init(sessions: [LiveSession], windows: [IDEWindow], agents: [AgentPane] = []) {
            self.sessions = sessions
            self.windows = windows
            self.agents = agents
        }
    }

    /// - Parameters:
    ///   - data: the node's answer — an object with `sessions` and `windows`, or
    ///     the bare array an older probe printed.
    ///   - host: the name it answers to over ssh, carried into each session's
    ///     workspace so a row can say where it is.
    public static func decode(_ data: Data, host: String) throws -> [LiveSession] {
        try report(from: data, host: host, at: Date()).sessions
    }

    /// The whole answer. `at` is the Mac's clock, used only for the age rule on a
    /// lock that carries no usable pid — the same rule the local reader applies.
    public static func report(from data: Data, host: String, at now: Date) throws -> Report {
        guard data.count <= AppConfig.maxRequestBodyBytes else {
            throw HookPayloadError.bodyTooLarge(data.count)
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: data, options: []) else {
            return Report(sessions: [], windows: [])
        }
        if let records = parsed as? [[String: Any]] {
            return Report(sessions: records.compactMap { session(from: $0, host: host) }, windows: [])
        }
        guard let object = parsed as? [String: Any] else { return Report(sessions: [], windows: []) }
        let records = (object["sessions"] as? [[String: Any]]) ?? []
        let locks = (object["windows"] as? [[String: Any]]) ?? []
        return Report(
            sessions: records.compactMap { session(from: $0, host: host) },
            windows: windows(from: locks, at: now),
            agents: agents(from: (object["agents"] as? [[String: Any]]) ?? [], at: now)
        )
    }

    /// The node's editor windows, kept by the rule `IDEWindowReader` applies to
    /// this Mac's: a live editor process, or failing a usable pid, a young lock.
    /// The node judged liveness, because the pid means nothing here.
    private static func windows(from locks: [[String: Any]], at now: Date) -> [IDEWindow] {
        var alive: Set<Int> = []
        let candidates = locks.compactMap { lock -> IDEWindow? in
            guard let folders = (lock["workspaceFolders"] as? [Any])?
                    .compactMap({ $0 as? String }).filter({ $0.hasPrefix("/") }),
                  !folders.isEmpty
            else { return nil }
            let pid = (lock["pid"] as? NSNumber)?.intValue ?? 0
            if pid > 0, lock["alive"] as? Bool == true { alive.insert(pid) }
            let epoch = (lock["mtimeEpoch"] as? NSNumber)?.doubleValue ?? 0
            return IDEWindow(
                workspaceFolders: folders,
                ideName: (lock["ideName"] as? String) ?? "",
                pid: pid,
                lockModifiedAt: Date(timeIntervalSince1970: epoch)
            )
        }
        return candidates.filter { $0.isUsable(at: now, alivePids: alive) }
    }

    /// One pane per agent session, its first: what a start made, never more.
    private static func agents(from records: [[String: Any]], at now: Date) -> [AgentPane] {
        var found: [String: AgentPane] = [:]
        var order: [String] = []
        for pane in records.compactMap({ AgentPane.decoded($0, at: now) }) {
            if let known = found[pane.sessionId] {
                guard (pane.place.window, pane.place.pane) < (known.place.window, known.place.pane) else { continue }
            } else {
                order.append(pane.sessionId)
            }
            found[pane.sessionId] = pane
        }
        return order.compactMap { found[$0] }
    }

    /// `nil` for a record we cannot use, which is skipped rather than thrown.
    private static func session(from record: [String: Any], host: String) -> LiveSession? {
        guard let sessionId = string(record, "sessionId"),
              let cwd = string(record, "cwd"),
              cwd.hasPrefix("/")
        else {
            // A relative path would mean guessing which root it hangs off, on a
            // filesystem that is not ours to guess about.
            return nil
        }

        let pid = (record["pid"] as? NSNumber)?.intValue ?? 0
        guard pid > 0 else { return nil }

        // The node's clock, not this machine's: the whole point of asking it.
        // When the conversation last spoke, read from its tail by the rule this
        // Mac applies to its own transcripts (`TranscriptActivity`); the files'
        // dates only when nothing in the tail carries a time, as here.
        let epoch = (record["activityEpoch"] as? NSNumber)?.doubleValue ?? 0
        let spoken = (record["contextTail"] as? String)
            .flatMap { TranscriptActivity.lastTimestamp(inTailChunk: $0, isWholeFile: true) }

        // The same scanner the Mac runs on its own transcripts, over the
        // miniature the probe sent. One rule, one implementation, one set of
        // tests — the alternative was a copy of it in Python on a machine we do
        // not update, which is how two implementations of one rule start
        // disagreeing without anybody noticing.
        let context = (record["contextTail"] as? String)
            .flatMap { $0.isEmpty ? nil : ContextScanner.read(tail: $0) }

        return LiveSession(
            pid: pid,
            sessionId: sessionId,
            cwd: cwd,
            entrypoint: string(record, "entrypoint"),
            name: string(record, "name"),
            kind: string(record, "kind"),
            modifiedAt: spoken ?? Date(timeIntervalSince1970: epoch),
            host: host,
            // Clock ticks on Linux, a start time on a Mac: one of the two words
            // Claude Code writes, kept as it came for the Move to check again there.
            procStart: string(record, "procStart") ?? (record["procStart"] as? NSNumber).map { "\($0.intValue)" },
            context: context,
            tmux: tmux(record["tmux"]),
            hasTranscript: !((record["contextTail"] as? String) ?? "").isEmpty,
            // Claude Code's word as it wrote it — `busy`, `shell`, `idle`,
            // `waiting` — and the tail's turn: `busy` stays while background
            // agents run after the turn ended, and the tail tells the two apart.
            // Together: needs you, working, paused or resting
            // (`LiveSession.statusFromFile`).
            fileStatus: LiveSession.FileStatus(word: string(record, "status")),
            turnIsOpen: (record["contextTail"] as? String).flatMap {
                TranscriptActivity.turnIsOpen(inTailChunk: $0, isWholeFile: true)
            },
            idleSince: LiveSessionParser.idleSince(status: record["status"], updatedAt: record["statusUpdatedAt"]),
            // Where the person moved it, as its machine keeps it (D184); a
            // relative path is no folder and is dropped like a relative `cwd`.
            // Else, run from a folder in the Trash, the folder it was thrown from
            // (items 93-94): its project's, not one named after the copy.
            movedTo: string(record, "movedTo") ?? string(record, "trashedFrom"),
            trashedFrom: string(record, "trashedFrom")
        )
    }

    /// Where the probe found the session in tmux (D132): a name tmux could read
    /// back as one, and two numbers; anything else is no place.
    private static func tmux(_ value: Any?) -> TmuxPlace? {
        guard let object = value as? [String: Any], let session = object["session"] as? String,
              let window = (object["window"] as? NSNumber)?.intValue, let pane = (object["pane"] as? NSNumber)?.intValue
        else { return nil }
        return TmuxPlace(session: session, window: window, pane: pane, launch: object["launch"] as? String)
    }

    private static func string(_ record: [String: Any], _ key: String) -> String? {
        (record[key] as? String)?.trimmed.nilIfEmpty
    }
}
