import Foundation
import LampBoardCore

/// Whether an agent took the person's words up, and what it said at the end of
/// that turn, read from its transcript. Evidence or nothing: our own message in
/// it (`origin.kind` `peer`, from `lampboard-registro`, naming the item), an
/// assistant record after it for «picked up», and a turn that ended (`end_turn`,
/// or the next message) for its closing words. A transcript that is not here, or
/// is another agent's, proves nothing and says nothing.
public struct ItemPickup: Sendable {

    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    /// How much of the end of a transcript is read.
    static let tail: UInt64 = 4 * 1024 * 1024

    public struct Seen: Equatable, Sendable {
        public init() {}
        public var picked: Date?
        /// The turn's closing words, with the record they come from.
        public var words: (id: String, text: String, at: Date)?
        public static func == (a: Seen, b: Seen) -> Bool { a.picked == b.picked && a.words?.id == b.words?.id && a.words?.text == b.words?.text }
    }

    /// What the lines of a transcript say of the words about `item` sent at `since`.
    public static func read(_ lines: [String], item: String, since: Date) -> Seen {
        var seen = Seen()
        var found = false
        var last: (id: String, text: String, at: Date)?
        for line in lines {
            guard let record = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  record["isSidechain"] as? Bool != true else { continue }
            let at = (record["timestamp"] as? String).flatMap(RowPreferences.date)
            if isOurs(record, item: item), let at, at >= since.addingTimeInterval(-5) {
                found = true
                seen = Seen()
                last = nil
                continue
            }
            guard found, seen.words == nil, let at else { continue }
            switch record["type"] as? String {
            case "assistant":
                seen.picked = seen.picked ?? at
                if let text = words(record) { last = (record["uuid"] as? String ?? "", text, at) }
                if (record["message"] as? [String: Any])?["stop_reason"] as? String == "end_turn" { seen.words = last }
            case "user":
                // The next message, the person's or a peer's: the turn is over.
                let kind = (record["origin"] as? [String: Any])?["kind"] as? String
                if kind == "human" || kind == "peer" { seen.words = last; if last == nil { found = seen.picked == nil } }
            default:
                break
            }
        }
        return seen
    }

    /// When a conversation took up these words of ours: our own message in its
        /// transcript, with them in it, since the moment they were sent.
    public static func received(_ lines: [String], _ words: String, since: Date) -> Date? {
        for line in lines where line.contains(AnswerCourier.sender) {
            guard let record = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let text = ours(record), text.contains(words),
                  let at = (record["timestamp"] as? String).flatMap(RowPreferences.date), at >= since.addingTimeInterval(-5) else { continue }
            return at
        }
        return nil
    }

    private static func isOurs(_ record: [String: Any], item: String) -> Bool {
        guard let text = ours(record) else { return false }
        // The id whole: «shop-1» is not «shop-12».
        return text.range(of: "(?<![A-Za-z0-9-])" + NSRegularExpression.escapedPattern(for: item) + "(?![A-Za-z0-9-])", options: .regularExpression) != nil
    }

    /// The words of a message of ours, when the record is one.
    private static func ours(_ record: [String: Any]) -> String? {
        let attachment = record["attachment"] as? [String: Any]
        guard let origin = (record["origin"] ?? attachment?["origin"]) as? [String: Any],
              origin["kind"] as? String == "peer", origin["from"] as? String == AnswerCourier.sender else { return nil }
        let content = (record["message"] as? [String: Any])?["content"]
        return content as? String ?? attachment?["prompt"] as? String
            ?? (content as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
    }

    private static func words(_ record: [String: Any]) -> String? {
        guard let blocks = (record["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return nil }
        let text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n").trimmed
        guard !text.isEmpty else { return nil }
        let plain = text.components(separatedBy: "\n").map(PlainText.line).filter { !$0.isEmpty }.joined(separator: "\n")
        return plain.count > ItemMessage.maxRead ? "…" + plain.suffix(ItemMessage.maxRead) : plain
    }

    private func lines(_ session: String) -> [String] { transcript(session) ?? [] }

    /// The end of a conversation's transcript, or nil when it is not here.
    func transcript(_ session: String) -> [String]? {
        guard V1Validation.isSessionId(session) else { return nil }
        let projects = paths.claudeDirectory + "/projects"
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(atPath: projects),
              let path = folders.map({ "\(projects)/\($0)/\(session).jsonl" }).first(where: fm.fileExists),
              let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > Self.tail ? size - Self.tail : 0)
        let text = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
        let all = text.split(separator: "\n").map(String.init)
        return size > Self.tail ? Array(all.dropFirst()) : all
    }

    /// Settled by its agent with no result: its turn's closing words are the line
    /// the done row shows, when that turn ends.
    static func settledBare(_ entry: RegistroState.Entry, now: Date) -> Bool {
        guard entry.settledBy != nil, entry.result == nil, let at = entry.settledAt else { return false }
        return now.timeIntervalSince(at) < 24 * 3600
    }

    /// One look at the words delivered and not settled; what it saw, appended.
    @discardableResult
    public func run(now: Date) -> [RegistroEvent] {
        let store = RegistroStore(paths: paths)
        let state = store.state()
        var out: [RegistroEvent] = []
        var read: [String: [String]] = [:]
        for entry in state.all where entry.isWithAgent || Self.settledBare(entry, now: now) {
            guard let way = entry.way, way.delivered, let session = way.session, let since = way.at,
                  now.timeIntervalSince(since) <= RegistroState.answerWindow else { continue }
            let closing = entry.thread.contains { $0.message.read == true && $0.message.at >= since }
            if way.picked != nil, closing { continue }
            if read[session] == nil { read[session] = lines(session) }
            let seen = Self.read(read[session] ?? [], item: entry.item.id, since: since)
            if way.picked == nil, let at = seen.picked { out.append(RegistroEvent(at: at, .picked(item: entry.item.id, session: session))) }
            if !closing, let words = seen.words, !words.id.isEmpty {
                let name = entry.item.owner.role ?? entry.item.owner.project
                out.append(RegistroEvent(at: words.at, .said(item: entry.item.id, message: ItemMessage(
                    id: "read-" + words.id, by: "agent", name: name, text: words.text, at: words.at, read: true), back: nil)))
            }
        }
        guard !out.isEmpty else { return [] }
        return (try? store.append(out)) != nil ? out : []
    }
}
