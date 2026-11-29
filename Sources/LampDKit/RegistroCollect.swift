#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import LampBoardCore

/// `lampd collect`: the net over this machine's transcripts (§6.2 of the
/// plan). Each conversation file is read from where the last run stopped; the
/// last thing the assistant said before the person spoke again — or before the
/// file ends with an answer — is one turn, and `TurnCapture` reads it.
///
/// Sub-agents' records are skipped (their questions are their parent's), and
/// a turn already read is not read again: the offsets and the last turn of
/// each file are kept in `collect.json`.
public struct RegistroCollect {

    public struct Memory: Codable, Equatable {
        /// Bytes already read, by file.
        public var offsets: [String: UInt64] = [:]
        /// The last turn already given to the capture, by file.
        public var lastTurn: [String: String] = [:]
        public init() {}
    }

    public let paths: LampDPaths
    public let account: String

    public init(paths: LampDPaths, account: String = "default") {
        self.paths = paths
        self.account = account
    }

    /// How long a file must have been quiet before its last answer counts as
    /// the end of a turn.
    public static let settle: TimeInterval = 90

    var memoryFile: String { paths.stateDirectory + "/collect.json" }
    var projectsDirectory: String { paths.claudeDirectory + "/projects" }

    /// Reads what is new, and returns the events to append; the memory is
    /// saved by the caller once they are written.
    /// - Parameter asked: what a session had asked properly when it said its last
    ///   words (`RegistroState.asked`): they are not caught a second time (finding 1).
    public func scan(now: Date, maxAge: TimeInterval = 6 * 3600, open: [String: [(key: String, title: String)]] = [:],
                     asked: (_ session: String, _ at: Date) -> RegistroState.Asked = { _, _ in .init() }, memory: Memory) -> (events: [RegistroEvent], memory: Memory) {
        var memory = memory
        var out: [RegistroEvent] = []
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(atPath: projectsDirectory) else { return ([], memory) }
        for folder in folders.sorted() {
            let dir = projectsDirectory + "/" + folder
            guard let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in files.sorted() where name.hasSuffix(".jsonl") {
                let path = dir + "/" + name
                guard let attributes = try? fm.attributesOfItem(atPath: path),
                      let modified = attributes[.modificationDate] as? Date,
                      now.timeIntervalSince(modified) <= maxAge,
                      // A file still being written may be in the middle of a
                      // turn: it is read once it has been quiet a little.
                      now.timeIntervalSince(modified) >= Self.settle,
                      let size = (attributes[.size] as? NSNumber)?.uint64Value else { continue }
                let from = memory.offsets[path] ?? 0
                guard size > from || memory.offsets[path] == nil else { continue }
                let (lines, readTo) = Self.lines(path, from: size < from ? 0 : from)
                memory.offsets[path] = readTo
                let session = String(name.dropLast(".jsonl".count))
                let firstSight = memory.offsets[path] == nil || from == 0
                var (turns, spoke) = Self.turns(lines, session: session, account: account, endsWithFile: true, home: paths.home)
                // A file seen for the first time: only its last turn, and only if
                // recent — never its whole history as new items (finding 5).
                if firstSight {
                    turns = turns.suffix(1).filter { now.timeIntervalSince($0.at) <= maxAge }
                    spoke = false
                }
                // A message came into this conversation since the last run: the
                // net's questions there were seen (finding 1). Not «the person»:
                // a prompt typed into a terminal by something else reads the same.
                if spoke { out.append(RegistroEvent(at: now, .freeMessage(session: session))) }
                for var turn in turns where turn.messageId != memory.lastTurn[path] {
                    let had = asked(session, turn.at)
                    turn.askedProperly = had.any
                    turn.asked = had.words
                    out += TurnCapture.events(from: turn, open: open[turn.project] ?? [])
                    memory.lastTurn[path] = turn.messageId
                }
            }
        }
        return (out, memory)
    }

    public func loadMemory() -> Memory {
        guard let data = FileManager.default.contents(atPath: memoryFile),
              let memory = try? JSONDecoder().decode(Memory.self, from: data) else { return Memory() }
        return memory
    }

    public func save(_ memory: Memory) throws {
        try LampDPaths.makeDirectory(paths.stateDirectory)
        try AtomicFile.write(try JSONEncoder().encode(memory), to: memoryFile)
    }

    /// `lampd handoff`: the note a fresh session starts from, made from this
    /// conversation's transcript — the person's and the assistant's words,
    /// sub-agents left out (§9 rotation; Paperclip's handoff, ported).
    public func handoff(session: String) -> String? {
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(atPath: projectsDirectory) else { return nil }
        guard let path = folders.map({ "\(projectsDirectory)/\($0)/\(session).jsonl" }).first(where: fm.fileExists),
              let data = fm.contents(atPath: path) else { return nil }
        // The folder the session started in: a session that later moves into a
        // worktree still belongs to its project.
        var project: String?
        var entries: [SessionHandoff.Entry] = []
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            guard let record = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  record["isSidechain"] as? Bool != true else { continue }
            if project == nil, let cwd = record["cwd"] as? String, !cwd.isEmpty { project = ProjectName.of(cwd) }
            let decoded = TranscriptDecoder.entries(from: record).filter { $0.kind == .human || $0.kind == .assistant }
            for entry in decoded {
                entries.append(SessionHandoff.Entry(kind: entry.kind == .human ? "person" : "assistant", id: entry.id, body: entry.text))
            }
            if decoded.isEmpty, let prompt = Self.headlessPrompt(record) {
                entries.append(SessionHandoff.Entry(kind: "person", id: record["uuid"] as? String ?? "", body: prompt))
            }
        }
        return SessionHandoff.render(project: project ?? "unknown", session: session, entries: entries + answers(session: session))
    }

    /// What the person answered to this conversation's own questions, the latest last.
    private func answers(session: String) -> [SessionHandoff.Entry] {
        let state = RegistroStore(paths: paths).state()
        return state.all.filter { $0.item.owner.chain.contains(session) && $0.closed?.reason == .answered }
            .sorted { ($0.closed?.at ?? .distantPast) < ($1.closed?.at ?? .distantPast) }.suffix(8).compactMap { entry in
                entry.answer.map { answer in
                    let said = entry.item.options.first { $0.id == answer }?.label ?? answer
                    return SessionHandoff.Entry(kind: "answer", id: entry.item.id, body: "\(entry.item.title) → \(said)")
                }
            }
    }

    /// The prompt of a headless run (`claude -p`, `entrypoint: sdk-cli`): a user
    /// record with no `origin`, no tool result, not meta, and plain text — what
    /// the waker wrote, the instruction a fresh session must not lose.
    static func headlessPrompt(_ record: [String: Any]) -> String? {
        guard record["type"] as? String == "user", record["origin"] == nil, record["isMeta"] as? Bool != true,
              let message = record["message"] as? [String: Any] else { return nil }
        var texts: [String] = []
        if let text = message["content"] as? String {
            texts = [text]
        } else if let parts = message["content"] as? [[String: Any]] {
            if parts.contains(where: { $0["type"] as? String == "tool_result" }) { return nil }
            texts = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
        }
        let text = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        // Claude Code's own wrappers (commands, reminders, caveats) are not a prompt.
        return text.isEmpty || text.hasPrefix("<") ? nil : text
    }

    /// A fingerprint of the instructions a session in `folder` reads at its start:
    /// its CLAUDE.md and AGENTS.md. Nil when it has neither.
    public static func instructionsFingerprint(_ folder: String) -> String? {
        let texts = ["CLAUDE.md", "AGENTS.md"].compactMap { FileManager.default.contents(atPath: "\(folder)/\($0)") }
        guard !texts.isEmpty else { return nil }
        return SHA256.hash(data: texts.reduce(Data(), +)).map { String(format: "%02x", $0) }.joined()
    }

    /// `lampd tokens`: what a conversation cost, from its transcript.
    public func tokens(session: String, since: Date?) -> TranscriptTokens? {
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(atPath: projectsDirectory),
              let path = folders.map({ "\(projectsDirectory)/\($0)/\(session).jsonl" }).first(where: fm.fileExists),
              let data = fm.contents(atPath: path) else { return nil }
        var tokens = TranscriptTokens.read(lines: String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init), since: since)
        // Sub-agents write beside the conversation, in `<session>/subagents/`:
        // their calls cost the same and count, without moving where the
        // conversation itself stands.
        let agents = String(path.dropLast(".jsonl".count)) + "/subagents"
        for file in ((try? fm.contentsOfDirectory(atPath: agents)) ?? []).sorted() where file.hasSuffix(".jsonl") {
            guard let text = fm.contents(atPath: "\(agents)/\(file)") else { continue }
            let side = TranscriptTokens.read(lines: String(decoding: text, as: UTF8.self).split(separator: "\n").map(String.init), since: since)
            tokens.input += side.input
            tokens.cacheWrite += side.cacheWrite
            tokens.cacheRead += side.cacheRead
            tokens.output += side.output
            tokens.calls += side.calls
            tokens.sidechainCalls += side.calls
        }
        return tokens
    }

    /// Whole lines from `offset`; a last line without its newline is left for
    /// the next run.
    static func lines(_ path: String, from offset: UInt64) -> (lines: [String], readTo: UInt64) {
        guard let handle = FileHandle(forReadingAtPath: path) else { return ([], offset) }
        defer { try? handle.close() }
        try? handle.seek(toOffset: offset)
        let data = handle.readDataToEndOfFile()
        guard let lastNewline = data.lastIndex(of: 0x0A) else { return ([], offset) }
        let whole = data[data.startIndex...lastNewline]
        let text = String(decoding: whole, as: UTF8.self)
        return (text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init),
                offset + UInt64(whole.count))
    }

    /// The turns in these lines: the assistant's last words before the person
    /// spoke again, and the last answer when the lines end on one.
    /// Also whether a message came in these lines after the last turn the
    /// previous run had already read (a reply that came in a later batch).
    /// A conversation run by another tool for itself, in its own hidden folder of
    /// the home (`~/.<tool>/…`): an observer that reads other conversations to
    /// summarise them, and copies their blocks as it goes. Its words are not an
    /// agent's of any project — measured on 28 November 2026, two "problems"
    /// captured from such an observer, both echoes of one real agent's block.
    public static func isToolsOwn(_ cwd: String, home: String) -> Bool {
        guard !home.isEmpty, cwd.hasPrefix(home + "/.") else { return false }
        return true
    }

    public static func turns(_ lines: [String], session: String, account: String,
                      endsWithFile: Bool, home: String = "") -> (turns: [TurnCapture.Turn], spoke: Bool) {
        var out: [TurnCapture.Turn] = []
        var spoke = false
        var candidate: TurnCapture.Turn?
        var project = "unknown"
        for line in lines {
            guard let data = line.data(using: .utf8),
                  let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if record["isSidechain"] as? Bool == true { continue }
            if let cwd = record["cwd"] as? String, !cwd.isEmpty {
                if Self.isToolsOwn(cwd, home: home) { return ([], false) }
                project = ProjectName.of(cwd)
            }
            for entry in TranscriptDecoder.entries(from: record) {
                switch entry.kind {
                case .assistant:
                    candidate = TurnCapture.Turn(session: session, project: project, account: account,
                                                 messageId: entry.id, text: entry.text, at: entry.timestamp,
                                                 providerId: (record["message"] as? [String: Any])?["id"] as? String)
                case .human:
                    if var turn = candidate {
                        turn.replied = true
                        out.append(turn)
                    } else if out.isEmpty {
                        spoke = true
                    }
                    candidate = nil
                case .activity:
                    // The assistant went on working: what it said before was
                    // not the end of its turn.
                    candidate = nil
                case .note:
                    break
                }
            }
        }
        if endsWithFile, let turn = candidate { out.append(turn) }
        return (out, spoke)
    }
}
