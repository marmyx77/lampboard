import Foundation
import LampBoardCore

/// The conversations of the teams, counted from their transcripts a piece at a
/// time: what is new since the last time, never the whole again. A message is
/// its id, wherever it is read: a transcript copied, resumed, compacted or
/// written again counts nothing twice and takes nothing back.
///
/// What a run of `lampd` spent is in its own receipt, so a headless message is
/// only kept aside (`costMessages`) for a run that left none.
public struct TranscriptCosts {
    public let paths: LampDPaths
    /// Claude Code's folder of the default account.
    let claude: String

    public init(paths: LampDPaths) {
        self.paths = paths
        claude = paths.claudeDirectory
    }

    /// One transcript and whose it is.
    struct Source: Equatable {
        var path: String
        var session: String
        var account: String
        var project: String
        var role: String?
        /// Sessions `lampd` itself ran: their headless messages are a run's.
        var runs: Bool
    }

    struct Message: Equatable {
        var id: String
        var session: String
        var at: Date
        var model: String
        var tokens: TaskTokens
        /// What the record says of how it was made; nil when it says nothing.
        var headless: Bool?
    }

    /// Bytes read at once, and written in one transaction.
    static let piece = 1 << 20
    /// A headless conversation of nobody's is counted when no run can still say it is its own.
    public static let unclaimedAfter: TimeInterval = 2 * 3600

    /// - Parameter within: seconds: past them it stops between two pieces, and goes
    ///   on from there the next time.
    /// - Returns: how many events were written.
    @discardableResult
    public func scan(teams: TeamsConfig, now: Date, within: TimeInterval = .infinity) throws -> Int {
        guard !teams.projects.isEmpty else { return 0 }
        let end = Date().addingTimeInterval(within.isFinite ? within : 365 * 24 * 3600)
        let store = try Store.open(paths)
        let runs = try store.read { try Self.runSessions($0) }
        var wrote = 0
        for source in sources(teams: teams, runs: runs) {
            // However short its time, it goes on by a piece: it never only looks.
            if wrote > 0, Date() >= end { break }
            wrote += try read(source, store: store, until: end)
        }
        return wrote + (try countUnclaimed(store: store, teams: teams, now: now))
    }

    /// Sessions of runs: whose role, and which account.
    static func runSessions(_ tx: StoreTransaction) throws -> [String: (project: String?, role: String?, account: String)] {
        var out: [String: (project: String?, role: String?, account: String)] = [:]
        for row in try tx.query("SELECT session, project, role, account FROM runs WHERE session IS NOT NULL ORDER BY createdAt") {
            guard let session = row["session"]?.text, let account = row["account"]?.text else { continue }
            out[session] = (row["project"]?.text, row["role"]?.text, account)
        }
        return out
    }

    /// Claude Code's name for a folder's transcripts.
    static func folderName(_ path: String) -> String { String(path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }) }

    func sources(teams: TeamsConfig, runs: [String: (project: String?, role: String?, account: String)]) -> [Source] {
        let fm = FileManager.default
        var out: [Source] = []
        var seen: Set<String> = []
        for (project, team) in teams.projects.sorted(by: { $0.key < $1.key }) {
            let root = (team.configDir ?? claude) + "/projects"
            let account = CostAccounts.claude(team.configDir)
            let name = team.folder.map(Self.folderName)
            for folder in ((try? fm.contentsOfDirectory(atPath: root)) ?? []).sorted() {
                let own = name.map { folder == $0 || folder.hasPrefix($0 + "-") } ?? false
                let here = root + "/" + folder
                for file in ((try? fm.contentsOfDirectory(atPath: here)) ?? []).sorted() where file.hasSuffix(".jsonl") {
                    let session = String(file.dropLast(6))
                    let ran = runs[session]
                    let director = team.directorSession == session
                    guard own || director || ran?.project == project, seen.insert(session).inserted else { continue }
                    if own, !director, ran == nil, !Self.worksIn(here + "/" + file, folder: team.folder) { seen.remove(session); continue }
                    let role = ran?.role ?? (director ? team.director : nil)
                    for path in [here + "/" + file] + Self.subagents(here + "/" + session) {
                        out.append(Source(path: path, session: session, account: ran?.account ?? account, project: project, role: role, runs: ran != nil))
                    }
                }
            }
        }
        return out
    }

    /// Every transcript under a conversation's folder: its sub-agents, and theirs.
    static func subagents(_ folder: String) -> [String] {
        guard let all = FileManager.default.enumerator(atPath: folder + "/subagents") else { return [] }
        return all.compactMap { $0 as? String }.filter { $0.hasSuffix(".jsonl") }.sorted().map { folder + "/subagents/" + $0 }
    }

    /// `/a/b-c` and `/a/b/c` have one name: the record's own folder tells them apart.
    static func worksIn(_ path: String, folder: String?) -> Bool {
        guard let folder, let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 256 << 10)) ?? Data()
        for line in head.split(separator: 0x0A) {
            guard let record = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any], let cwd = record["cwd"] as? String else { continue }
            let root = (folder as NSString).standardizingPath, at = (cwd as NSString).standardizingPath
            return at == root || at.hasPrefix(root + "/")
        }
        return false
    }

    // MARK: one transcript

    func read(_ source: Source, store: Store, until end: Date = .distantFuture) throws -> Int {
        guard let handle = FileHandle(forReadingAtPath: source.path), let size = try? handle.seekToEnd() else { return 0 }
        defer { try? handle.close() }
        var upTo = try start(source.path, size: size, handle: handle, store: store)
        guard upTo < size else { return 0 }
        var wrote = 0
        try handle.seek(toOffset: upTo)
        var rest = Data()
        while true {
            let piece = (try? handle.read(upToCount: Self.piece)) ?? nil ?? Data()
            rest.append(piece)
            // A line half written is read when it is whole.
            guard let last = rest.lastIndex(of: 0x0A) else { if piece.isEmpty { break } else { continue } }
            let whole = rest[rest.startIndex...last]
            rest = Data(rest[rest.index(after: last)...])
            let messages = Self.messages(whole, session: source.session)
            let next = upTo + UInt64(whole.count)
            let marks = (Self.mark(handle, 0, min(next, 512)), Self.mark(handle, next > 512 ? next - 512 : 0, next))
            // The mark moves with what it counted: killed here, it is read again and nothing is double.
            wrote += try store.write { tx in
                let n = try write(messages, source: source, tx: tx)
                if n > 0 { try BudgetBook(tx, windows: BudgetWindows.cached(paths)).evaluate(over: BudgetWork(project: source.project, role: source.role, account: source.account)) }
                try tx.query("""
                INSERT INTO costTranscripts (path, upTo, head, tail, at) VALUES (?, ?, ?, ?, ?)
                ON CONFLICT (path) DO UPDATE SET upTo = excluded.upTo, head = excluded.head, tail = excluded.tail, at = excluded.at
                """, [.text(source.path), .int(Int64(next)), .text(marks.0), .text(marks.1), .text(EngineRowCodec.stamp(tx.at))])
                return n
            }
            upTo = next
            try handle.seek(toOffset: upTo + UInt64(rest.count))
            if piece.isEmpty || Date() >= end { break }
        }
        return wrote
    }

    /// Where to go on from: the beginning, when the file is not the one that was read.
    private func start(_ path: String, size: UInt64, handle: FileHandle, store: Store) throws -> UInt64 {
        guard let row = try store.read({ try $0.query("SELECT upTo, head, tail FROM costTranscripts WHERE path = ?", [.text(path)]).first }),
              let upTo = row["upTo"]?.int.map(UInt64.init), upTo <= size else { return 0 }
        let same = row["head"]?.text == Self.mark(handle, 0, min(upTo, 512)) && row["tail"]?.text == Self.mark(handle, upTo > 512 ? upTo - 512 : 0, upTo)
        return same ? upTo : 0
    }

    private static func mark(_ handle: FileHandle, _ from: UInt64, _ to: UInt64) -> String {
        try? handle.seek(toOffset: from)
        let bytes = (try? handle.read(upToCount: Int(to - from))) ?? nil ?? Data()
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes { h = (h ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(h, radix: 16) + ":\(bytes.count)"
    }

    private static let usageMark = Data(#""usage""#.utf8)

    /// A message once, at the largest usage any of its records reports.
    static func messages(_ piece: Data, session: String) -> [Message] {
        var found: [String: Message] = [:]
        var order: [String] = []
        for line in piece.split(separator: 0x0A) where line.range(of: usageMark) != nil {
            guard let next = message(Data(line), session: session) else { continue }
            if let known = found[next.id] { found[next.id] = larger(known, next) } else { found[next.id] = next; order.append(next.id) }
        }
        return order.compactMap { found[$0] }
    }

    static func message(_ line: Data, session: String) -> Message? {
        guard let record = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], record["type"] as? String == "assistant",
              record["isApiErrorMessage"] as? Bool != true, let message = record["message"] as? [String: Any],
              let model = message["model"] as? String, model != "<synthetic>", let usage = message["usage"] as? [String: Any],
              let at = (record["timestamp"] as? String).flatMap(date) else { return nil }
        func n(_ key: String) -> Int { max(0, (usage[key] as? NSNumber)?.intValue ?? 0) }
        // Claude Code's own id of the message; a record with none is its own.
        let id = (message["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (record["uuid"] as? String).map { "record:\($0)" }
        guard let id else { return nil }
        let entry = record["entrypoint"] as? String
        return Message(id: id, session: session, at: at, model: model.isEmpty ? CostReceipt.unknown : model,
                       tokens: TaskTokens(input: n("input_tokens"), cacheWrite: n("cache_creation_input_tokens"), cacheRead: n("cache_read_input_tokens"),
                                          output: n("output_tokens"), calls: 1),
                       headless: entry.map { AppConfig.nonInteractiveEntrypoints.contains($0) })
    }

    static func larger(_ a: Message, _ b: Message) -> Message {
        var out = a
        out.tokens.input = max(a.tokens.input, b.tokens.input)
        out.tokens.cacheWrite = max(a.tokens.cacheWrite, b.tokens.cacheWrite)
        out.tokens.cacheRead = max(a.tokens.cacheRead, b.tokens.cacheRead)
        out.tokens.output = max(a.tokens.output, b.tokens.output)
        return out
    }

    static func date(_ text: String) -> Date? {
        if let exact = EngineRowCodec.date(text) { return exact }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let found = iso.date(from: text) { return found }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: text)
    }

    // MARK: writing

    private func write(_ messages: [Message], source: Source, tx: StoreTransaction) throws -> Int {
        var wrote = 0
        for message in messages {
            if try isARuns(message, source: source, tx: tx) { try aside(message, source: source, tx: tx); continue }
            let scope = CostLedger.Scope(project: source.project, role: source.role, account: source.account, kind: .conversation,
                                         session: source.session, source: "transcript")
            if try Self.count(message, scope: scope, tx: tx) { wrote += 1 }
        }
        return wrote
    }

    /// Whether it may be a run's, whose receipt has it already. A record that does
    /// not say how it was made is a run's when one of its session was going then,
    /// or when one of the project goes now and may yet say the session is its own.
    private func isARuns(_ message: Message, source: Source, tx: StoreTransaction) throws -> Bool {
        if let said = message.headless { return said }
        let at = EngineRowCodec.stamp(message.at), live = RunState.live.map { "'\($0.rawValue)'" }.joined(separator: ", ")
        return try !tx.query("""
        SELECT 1 FROM runs WHERE (session = ? AND coalesce(startedAt, launchedAt, createdAt) <= ? AND (endedAt IS NULL OR endedAt >= ?))
            OR (project IS ? AND session IS NULL AND state IN (\(live)) AND coalesce(startedAt, launchedAt, createdAt) <= ?) LIMIT 1
        """, [.text(message.session), .text(EngineRowCodec.stamp(message.at.addingTimeInterval(2))), .text(EngineRowCodec.stamp(message.at.addingTimeInterval(-2))),
              .text(source.project), .text(at)]).isEmpty
    }

    /// Writes a message's event, or the one that takes its place when it grew.
    static func count(_ message: Message, scope: CostLedger.Scope, tx: StoreTransaction) throws -> Bool {
        let ledger = CostLedger(tx: tx)
        let chain = "message:\(message.id)"
        var message = message
        let tip = try ledger.tip(chain)
        if let tip {
            let before = Message(id: message.id, session: message.session, at: tip.event.occurredAt, model: tip.event.model,
                                 tokens: TaskTokens(input: tip.event.input, cacheWrite: tip.event.cacheWrite, cacheRead: tip.event.cacheRead,
                                                    output: tip.event.output, calls: 1), headless: false)
            let grown = larger(before, message)
            if grown.tokens == before.tokens { return false }
            message = grown
        }
        let billing = try CostAccounts.billing(tx, account: scope.account) ?? .unknown
        let receipt = RunCosts.valued(CostReceipt(complete: true, provider: "anthropic", biller: billing == .unknown ? CostReceipt.unknown : "anthropic",
                                                  billing: billing, model: message.model, tokens: message.tokens))
        // It keeps whose it was when it was first read.
        var whose = scope
        if let tip { whose.project = tip.event.project; whose.role = tip.event.role; whose.account = tip.event.account }
        guard let share = receipt.shares.first else { return false }
        let event = CostLedger.event(share, of: receipt, scope: whose, key: try tip == nil ? chain : ledger.revised(chain), supersedes: tip, occurredAt: tip?.event.occurredAt ?? message.at, at: tx.at)
        return try ledger.insert(event, chain: chain, receipt: receipt, scope: whose) == .inserted
    }

    private func aside(_ message: Message, source: Source, tx: StoreTransaction) throws {
        let t = message.tokens
        // The same message in two sessions: the run's is whose it is, the other a copy.
        let known = try tx.query("SELECT session, counted FROM costMessages WHERE id = ?", [.text(message.id)]).first
        let runs = try source.runs || !tx.query("SELECT 1 FROM runs WHERE session = ? LIMIT 1", [.text(message.session)]).isEmpty
        let moves = runs && known != nil && known?["session"]?.text != message.session
            ? try tx.query("SELECT 1 FROM runs WHERE session = ? LIMIT 1", [.text(known?["session"]?.text ?? "")]).isEmpty : false
        try tx.query("""
        INSERT INTO costMessages (id, session, account, project, at, model, input, cacheWrite, cacheRead, output, counted) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)
        ON CONFLICT (id) DO UPDATE SET
            counted = CASE WHEN excluded.input > input OR excluded.cacheWrite > cacheWrite OR excluded.cacheRead > cacheRead OR excluded.output > output
                THEN 0 ELSE counted END, input = max(input, excluded.input), cacheWrite = max(cacheWrite, excluded.cacheWrite),
            cacheRead = max(cacheRead, excluded.cacheRead), output = max(output, excluded.output)
        """, [.text(message.id), .text(message.session), .text(source.account), .text(source.project), .text(EngineRowCodec.stamp(message.at)), .text(message.model),
              .int(Int64(t.input)), .int(Int64(t.cacheWrite)), .int(Int64(t.cacheRead)), .int(Int64(t.output))])
        guard moves else { return }
        try tx.query("UPDATE costMessages SET session = ? WHERE id = ?", [.text(message.session), .text(message.id)])
        if known?["counted"]?.int == 1 { try Self.uncount(message.id, tx: tx) }
    }

    /// A message counted as nobody's that turned out to be a run's: in no total any more.
    private static func uncount(_ id: String, tx: StoreTransaction) throws {
        let ledger = CostLedger(tx: tx), chain = "message:\(id)"
        guard let tip = try ledger.tip(chain), tip.event.input + tip.event.cacheWrite + tip.event.cacheRead + tip.event.output > 0 else { return }
        let e = tip.event
        let none = CostReceipt(complete: true, provider: e.provider, biller: e.biller, billing: e.billing, model: e.model, tokens: TaskTokens(), microUsd: 0)
        let scope = CostLedger.Scope(project: e.project, role: e.role, account: e.account, kind: .headless, source: e.source)
        try ledger.insert(CostLedger.event(none.shares[0], of: none, scope: scope, key: ledger.revised(chain), supersedes: tip, occurredAt: e.occurredAt, at: tx.at),
                          chain: chain, receipt: none, scope: scope)
    }

    /// The sessions that became a run's since their messages were counted as nobody's.
    private static func giveBack(_ tx: StoreTransaction) throws {
        for row in try tx.query("SELECT id FROM costMessages WHERE counted = 1 AND EXISTS (SELECT 1 FROM runs WHERE runs.session = costMessages.session)") {
            guard let id = row["id"]?.text else { continue }
            try uncount(id, tx: tx)
            try tx.query("UPDATE costMessages SET counted = 0 WHERE id = ?", [.text(id)])
        }
    }

    private static func kept(_ tx: StoreTransaction, where condition: String, _ values: [SQLValue]) throws -> [(Message, account: String, project: String?)] {
        try tx.query("SELECT * FROM costMessages WHERE \(condition) ORDER BY at, id", values).compactMap { row in
            guard let id = row["id"]?.text, let session = row["session"]?.text, let at = row["at"]?.text.flatMap(EngineRowCodec.date),
                  let model = row["model"]?.text, let account = row["account"]?.text else { return nil }
            let tokens = TaskTokens(input: row["input"]?.int ?? 0, cacheWrite: row["cacheWrite"]?.int ?? 0, cacheRead: row["cacheRead"]?.int ?? 0,
                                    output: row["output"]?.int ?? 0, calls: 1)
            return (Message(id: id, session: session, at: at, model: model, tokens: tokens, headless: true), account, row["project"]?.text)
        }
    }

    /// The messages of a session that a run made: of two runs of one session, the
    /// later one that had started. The clock may have gone back: what is before
    /// every one of them is the first's.
    static func messages(of run: Engine.Run, session: String, tx: StoreTransaction) throws -> [Message] {
        let runs = try tx.all(Engine.Run.self, where: "session = ?", [.text(session)], order: "createdAt, n").map { ($0.id, $0.startedAt ?? $0.launchedAt ?? $0.createdAt) }
        guard let first = runs.first else { return [] }
        return try kept(tx, where: "session = ?", [.text(session)]).map(\.0).filter { message in
            (runs.last { $0.1 <= message.at.addingTimeInterval(2) } ?? first).0 == run.id
        }
    }

    /// Headless conversations no run explains, once none can any more.
    private func countUnclaimed(store: Store, teams: TeamsConfig, now: Date) throws -> Int {
        let limit = EngineRowCodec.stamp(now.addingTimeInterval(-Self.unclaimedAfter))
        return try store.write { tx in
            try Self.giveBack(tx)
            let live = RunState.live.map { "'\($0.rawValue)'" }.joined(separator: ", ")
            let due = try Self.kept(tx, where: """
            counted = 0 AND at <= ? AND NOT EXISTS (SELECT 1 FROM runs WHERE runs.session = costMessages.session)
            AND NOT EXISTS (SELECT 1 FROM costHellos h WHERE h.session = costMessages.session AND h.state = 'settled')
            AND NOT EXISTS (SELECT 1 FROM runs WHERE runs.project IS costMessages.project AND (runs.state IN (\(live)) OR (runs.state = 'unknown' AND runs.session IS NULL AND runs.updatedAt >= ?)))
            """, [.text(limit), .text(EngineRowCodec.stamp(now.addingTimeInterval(-24 * 3600)))])
            for (message, account, project) in due {
                let scope = CostLedger.Scope(project: project, account: account, kind: .headless, session: message.session, source: "transcript")
                _ = try Self.count(message, scope: scope, tx: tx)
                try tx.query("UPDATE costMessages SET counted = 1 WHERE id = ?", [.text(message.id)])
            }
            return due.count
        }
    }
}
