import Foundation

/// A picture put in an item's conversation: what it is, never where it is.
public struct ItemFile: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var type: String
    public var bytes: Int
    public init(id: String, name: String, type: String, bytes: Int) {
        self.id = id
        self.name = name
        self.type = type
        self.bytes = bytes
    }

    public static let maxBytes = 4 * 1024 * 1024
    public static let maxPerMessage = 4
    /// How long a picture outlives its item.
    public static let kept: TimeInterval = 90 * 24 * 3600

    /// What the first bytes say it is; nil, not a picture that is taken. A name
    /// is never believed.
    public static func kind(_ head: Data) -> (type: String, ext: String)? {
        let b = [UInt8](head.prefix(16))
        if b.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return ("image/png", "png") }
        if b.starts(with: [0xFF, 0xD8, 0xFF]) { return ("image/jpeg", "jpg") }
        if b.starts(with: Array("GIF87a".utf8)) || b.starts(with: Array("GIF89a".utf8)) { return ("image/gif", "gif") }
        guard b.count >= 12 else { return nil }
        if b.starts(with: Array("RIFF".utf8)), Array(b[8..<12]) == Array("WEBP".utf8) { return ("image/webp", "webp") }
        if Array(b[4..<8]) == Array("ftyp".utf8), ["heic", "heix", "mif1"].contains(String(decoding: b[8..<12], as: UTF8.self)) { return ("image/heic", "heic") }
        return nil
    }

    /// How many first bytes `file(_:complete:)` reads to tell a file.
    public static let headBytes = 4096

    /// What a file kept with an item is, by its first bytes: a picture, or a document a role attaches
    /// for review — a PDF, a ZIP (Office documents are ZIPs), UTF-8 text (05/12, item 83: `item attach`
    /// took only pictures, so a chat's review could show no document). A name is never believed;
    /// `complete` says whether `head` is the whole file, so that text cut in a character still reads.
    public static func file(_ head: Data, complete: Bool) -> (type: String, ext: String)? {
        if let picture = kind(head) { return picture }
        let b = [UInt8](head.prefix(headBytes))
        if b.starts(with: Array("%PDF-".utf8)) { return ("application/pdf", "pdf") }
        if b.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return ("application/zip", "zip") }
        return isText(b, complete: complete) ? ("text/plain", "txt") : nil
    }

    /// UTF-8 with no control character but tab, line feed, carriage return and form feed; not empty.
    static func isText(_ b: [UInt8], complete: Bool) -> Bool {
        guard !b.isEmpty, !b.contains(where: { $0 < 0x20 && ![0x09, 0x0A, 0x0C, 0x0D].contains($0) || $0 == 0x7F }) else { return false }
        if String(validating: b, as: UTF8.self) != nil { return true }
        // A head that ends inside a character: the last three bytes may be its start.
        guard !complete else { return false }
        return (1...3).contains { cut in b.count > cut && String(validating: b.dropLast(cut), as: UTF8.self) != nil }
    }

    /// A file's id: what it holds, and its extension. Nothing else names a file.
    public static func isId(_ text: String) -> Bool {
        text.range(of: #"^[0-9a-f]{32}\.(png|jpg|gif|webp|heic|pdf|zip|txt)$"#, options: .regularExpression) != nil
    }
}

/// One message in an item's conversation.
public struct ItemMessage: Codable, Sendable, Hashable {
    public var id: String
    /// `you`, `agent`, or `rule`.
    public var by: String
    /// The agent's name, or the rule's.
    public var name: String?
    public var text: String
    public var at: Date
    public var device: String?
    public var files: [ItemFile]?
    /// Nothing for words; `answer` for an answer; `takeback` for an answer taken
    /// back; `asked`, an agent's, for what the item asked before; `stale` for an
    /// answer to what it asked before, kept and not sent; `files` for an answer's pictures; `give` for the
    /// words that went with a gift; `spoke` for a line of theirs in the
    /// conversation, whose words are there and not here.
    public var what: String?
    /// An agent's closing words, read from its conversation: they close nothing.
    public var read: Bool?
    /// The version it asked, or answered (D200).
    public var version: Int?

    public init(id: String, by: String, name: String? = nil, text: String, at: Date, device: String? = nil,
                files: [ItemFile]? = nil, what: String? = nil, read: Bool? = nil, version: Int? = nil) {
        self.id = id
        self.by = by
        self.name = name
        self.text = text
        self.at = at
        self.device = device
        self.files = files
        self.what = what
        self.read = read
        self.version = version
    }

    public static let maxText = 4000
    /// What the words that go with a gift are (`what`).
    public static let gift = "give"
    /// What its agent is told when the person withdraws it, and when they open it again.
    public static let withdrawn = "withdraw", askedBack = "askedback"
    /// What came of it, told to its agent by rule.
    public static let outcome = "outcome"
    /// What a `spoke` says.
    public static let spokeText = "you wrote in the conversation"
    /// How much of a turn's closing words is kept.
    public static let maxRead = 600
}

/// Where the person's last words are. Each stage with what proves it; a stage
/// without proof is not there.
public struct ItemTrip: Codable, Sendable, Hashable {
    public enum Stage: String, Sendable { case sent, delivered, picked, done, stuck }

    public var stage: String
    /// The moment of each stage reached, by its name.
    public var at: [String: Date]
    public var to: String?
    public var why: String?
    /// The message of the thread it is about, when it is one.
    public var message: String?
    /// `noWord`: taken up and never answered back.
    public var state: String?

    public static let noWord = "noWord"
    /// After being picked up, how long before the agent is reminded; and after
    /// that, how long before it is «no word back».
    public static let nudgeAfter: TimeInterval = 2 * 3600
    public static let noWordAfter: TimeInterval = 24 * 3600

    public var kind: Stage? { Stage(rawValue: stage) }

    /// The trip of the last words, or nil when the person said nothing.
    public static func of(_ entry: RegistroState.Entry, route: ItemRoute?, now: Date) -> ItemTrip? {
        guard let way = entry.way, let since = entry.wordAt else { return nil }
        var at: [String: Date] = ["sent": since]
        if let arrived = way.at { at["delivered"] = arrived }
        if let picked = way.picked { at["picked"] = picked }
        var trip = ItemTrip(stage: Stage.sent.rawValue, at: at, to: route?.name ?? entry.givenTo.map(GiveTarget.name),
                            message: entry.lastWord?.message.id)
        let words: Set<CloseReason> = [.answered, .given, .undone]
        if let done = entry.settledAt ?? entry.closed.flatMap({ words.contains($0.reason) ? nil : $0.at }) {
            trip.stage = Stage.done.rawValue
            trip.at["done"] = done
        } else if way.delivered {
            trip.stage = (way.picked == nil ? Stage.delivered : Stage.picked).rawValue
            if let nudged = way.nudged { trip.at["nudged"] = nudged }
            // Where nothing can say it was picked up, the silence is the delivery's.
            let heard = way.nudged ?? (way.picked ?? way.at)?.addingTimeInterval(nudgeAfter)
            if entry.isWithAgent, let silent = heard?.addingTimeInterval(noWordAfter), now >= silent {
                trip.state = noWord
                trip.at["noWord"] = silent
            }
        } else if !way.dropped, now.timeIntervalSince(max(since, way.from ?? since)) > RegistroState.answerWindow {
            trip.stage = Stage.stuck.rawValue
            trip.why = "It did not arrive in two weeks: nothing carries it any more."
        } else {
            let delivery = ItemDelivery.waiting(way, since: since, route: route, now: now)
            trip.why = delivery.why
            if delivery.kind == .stuck { trip.stage = Stage.stuck.rawValue }
        }
        return trip
    }
}

/// The wait before the person's words leave: six seconds, where the press
/// happened. Kept in the app and nowhere else, so that an app that dies in them
/// has sent nothing.
public struct HeldWords: Sendable, Equatable {
    public static let wait: TimeInterval = 6

    public let action: RegistroAction
    public let pressed: Date
    public init(_ action: RegistroAction, pressed: Date) {
        self.action = action
        self.pressed = pressed
    }

    public func left(_ now: Date) -> Int { max(0, Int((Self.wait - now.timeIntervalSince(pressed)).rounded(.up))) }
    /// What leaves now: nothing before its time.
    public func due(_ now: Date) -> RegistroAction? { now.timeIntervalSince(pressed) >= Self.wait ? action : nil }
}
