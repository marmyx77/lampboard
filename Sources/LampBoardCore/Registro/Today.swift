import Foundation

/// The Today page (D4, §20 of the plan): what to read today, what the agents
/// decided or delivered since yesterday, and where the person left off. It
/// never rings and never asks: whatever needs the person is in the Inbox, and
/// the page only says how much waits there. Never a green line: what is not
/// there is not drawn, and a page that cannot tell does not say «nothing».
///
/// Computed at a moment from three things the apps already hold — the day's
/// readings, the Inbox, the sessions — never stored. The same on the Mac, the
/// phone and `lampd today`.
public struct Today: Sendable, Equatable {

    /// A line of a section: the words, a quiet word on the right, what a touch
    /// shows, and where it leads.
    public struct Line: Sendable, Equatable, Hashable {
        public var text: String
        public var meta: String?
        public var more: String?
        public var link: String?
        public init(text: String, meta: String? = nil, more: String? = nil, link: String? = nil) {
            self.text = text
            self.meta = meta
            self.more = more
            self.link = link
        }
    }

    /// A session as the page needs it: a name, its lamp, its last words.
    public struct Session: Sendable, Equatable, Hashable {
        public var id: String
        public var name: String
        public var status: String
        public var lastWords: String?
        public var at: Date
        public init(id: String, name: String, status: String, lastWords: String?, at: Date) {
            self.id = id
            self.name = name
            self.status = status
            self.lastWords = lastWords
            self.at = at
        }

        public init(_ snapshot: SessionSnapshot) {
            self.init(id: snapshot.id, name: snapshot.label, status: snapshot.status,
                      lastWords: snapshot.lastMessage, at: snapshot.updatedAt)
        }
    }

    /// «Where you left off»: one session, its lamp and its last words.
    public struct LeftOff: Sendable, Equatable, Hashable {
        public var id: String
        public var name: String
        public var status: String
        public var words: String
        public var time: String
    }

    public struct Input: Sendable {
        public var now: Date
        public var timeZone: TimeZone
        public var readings: [TodayReading]
        /// Every machine's Inbox, merged; `nil` when none sends one.
        public var inbox: RegistroInboxJSON.Payload?
        public var sessions: [Session]
        public init(now: Date, timeZone: TimeZone, readings: [TodayReading], inbox: RegistroInboxJSON.Payload?,
                    sessions: [Session]) {
            self.now = now
            self.timeZone = timeZone
            self.readings = readings
            self.inbox = inbox
            self.sessions = sessions
        }
    }

    /// «Saturday 28 November».
    public var date: String
    /// «Good morning. Three things to read, nothing to do here.»
    public var headline: String
    /// The weather in one line, when a reading brings it.
    public var weather: Line?
    /// «To read»: one line per piece; the digest's paragraphs, each its own.
    public var toRead: [Line]
    /// «from your digest», or «from your readings» when not all of it is.
    public var toReadSource: String
    public var digestLink: String?
    /// «Listen · 14 min», with the episode's link: only once it has one.
    public var listen: Line?
    /// What the agents decided, delivered, made ready to try since yesterday.
    public var sinceYesterday: [Line]
    public var leftOff: [LeftOff]
    /// The quiet number beside «Today» in the column: what there is to read.
    /// Grey, never a badge: it is not something to do.
    public var count: Int
    /// The line under «Today» in the column.
    public var columnLine: String

    public static let footer = "Today never rings and never asks: anything that needs you is in the Inbox. Readings go away at midnight."
    /// How far back «since yesterday» and «where you left off» look.
    public static let window: TimeInterval = 24 * 3600
    public static let maxToRead = 12
    public static let maxSince = 5
    public static let maxLeftOff = 3

    public init(_ input: Input) {
        let readings = input.readings
        let digests = readings.filter { $0.kind == "digest" }
        let pieces = readings.filter { !Self.special.contains($0.kind) }
        toRead = Array(pieces.flatMap(Self.lines).prefix(Self.maxToRead))
        toReadSource = !pieces.isEmpty && pieces.allSatisfy({ $0.kind == "digest" }) ? "from your digest" : "from your readings"
        digestLink = digests.compactMap(\.link).first
        weather = readings.first { $0.kind == "weather" }.flatMap { reading in
            let text = Self.oneLine(reading.text.isEmpty ? reading.title : reading.text, limit: 120)
            return text.isEmpty ? nil : Line(text: text, link: reading.link)
        }
        let episode = readings.first { $0.kind == "episode" && $0.link != nil }
        let minutes = episode.flatMap { Self.minutes($0.text) ?? Self.minutes($0.title) }
        listen = episode.map { Line(text: "Listen" + (minutes.map { " · \($0) min" } ?? ""), link: $0.link) }

        sinceYesterday = Self.since(input.inbox, now: input.now)
        leftOff = Self.leftOff(input.sessions, now: input.now, timeZone: input.timeZone)
        date = Self.dateLine(input.now, timeZone: input.timeZone)
        count = toRead.count
        headline = Self.headline(reading: toRead.count, inbox: input.inbox, now: input.now, timeZone: input.timeZone)

        var parts: [String] = []
        if !toRead.isEmpty { parts.append(toReadSource == "from your digest" ? "Digest" : Self.counted(toRead.count, "to read")) }
        if listen != nil { parts.append(minutes.map { "a \($0)-min episode" } ?? "an episode") }
        if weather != nil { parts.append("weather") }
        columnLine = parts.isEmpty ? "Nothing to read today" : parts.joined(separator: " · ")
    }

    /// Kinds with a place of their own; every other kind is a thing to read.
    static let special: Set<String> = ["weather", "episode"]

    // MARK: - The parts

    static func headline(reading: Int, inbox: RegistroInboxJSON.Payload?, now: Date, timeZone: TimeZone) -> String {
        let greeting = greeting(now, timeZone: timeZone)
        // Only what the Inbox knows: a page that cannot tell says so, and one
        // with nothing waiting says nothing of it.
        let waiting: String?
        if let inbox, inbox.cantCheck {
            waiting = "the Inbox can't check"
        } else if let inbox, inbox.needsYou + inbox.broken > 0 {
            waiting = "the Inbox has \(inbox.headline)"
        } else {
            waiting = nil
        }
        switch (reading, waiting) {
        case (0, nil): return "\(greeting)."
        case (0, let waiting?): return "\(greeting). \(capitalized(waiting))."
        case (let n, nil): return "\(greeting). \(things(n)) to read, nothing to do here."
        case (let n, let waiting?): return "\(greeting). \(things(n)) to read; \(waiting)."
        }
    }

    static func greeting(_ now: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        switch calendar.component(.hour, from: now) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }

    /// «Three things», «One thing», «14 things».
    static func things(_ n: Int) -> String {
        let words = ["", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven", "Twelve"]
        return n < words.count ? "\(words[n]) thing\(n == 1 ? "" : "s")" : "\(n) things"
    }

    static func counted(_ n: Int, _ what: String) -> String { "\(n) \(what)" }

    static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    static func dateLine(_ now: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEEE d MMMM"
        return formatter.string(from: now)
    }

    static func clock(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// A reading's lines: a digest's paragraphs, each its first sentence with
    /// the rest a touch away; any other piece, its title with its text.
    static func lines(_ reading: TodayReading) -> [Line] {
        guard reading.kind == "digest" else {
            let more = oneLine(reading.text, limit: maxMore)
            return [Line(text: oneLine(reading.title, limit: maxLine), meta: capitalized(reading.kind),
                         more: more.isEmpty ? nil : more, link: reading.link)]
        }
        // Paragraphs; a digest in one block is a line per line.
        func blocks(_ separator: String) -> [String] {
            reading.text.components(separatedBy: separator).map { oneLine($0, limit: .max) }.filter { !$0.isEmpty }
        }
        var paragraphs = blocks("\n\n")
        if paragraphs.count == 1 { paragraphs = blocks("\n") }
        let found = paragraphs.map { paragraph -> Line in
            let (first, rest) = firstSentence(paragraph)
            return Line(text: first, meta: "Digest", more: rest.isEmpty ? nil : String(rest.prefix(maxMore)), link: reading.link)
        }
        return found.isEmpty ? [Line(text: oneLine(reading.title, limit: maxLine), meta: "Digest", link: reading.link)] : found
    }

    static let maxLine = 160
    static let maxMore = 600

    /// The first sentence, without its full stop, and what follows it. A
    /// sentence longer than a line is cut at a word, and the rest follows.
    static func firstSentence(_ paragraph: String) -> (String, String) {
        var end: String.Index?
        var index = paragraph.startIndex
        while index < paragraph.endIndex {
            let next = paragraph.index(after: index)
            if ".!?".contains(paragraph[index]), next < paragraph.endIndex, paragraph[next] == " ",
               paragraph.distance(from: paragraph.startIndex, to: index) >= 12 {
                end = index
                break
            }
            index = next
        }
        // The full stop goes, as in a headline; a question keeps its mark.
        var first = end.map { String(paragraph[..<$0]) + (paragraph[$0] == "." ? "" : String(paragraph[$0])) } ?? paragraph
        var rest = end.map { String(paragraph[paragraph.index($0, offsetBy: 2)...]) } ?? ""
        if end == nil, first.hasSuffix(".") { first.removeLast() }
        if first.count > maxLine {
            let cut = first.prefix(maxLine).lastIndex(of: " ") ?? first.index(first.startIndex, offsetBy: maxLine)
            rest = String(first[cut...]).trimmingCharacters(in: .whitespaces) + (rest.isEmpty ? "" : ". " + rest)
            first = String(first[..<cut]) + "…"
        }
        return (first, rest)
    }

    /// Whitespace made single spaces, cut at `limit` with an ellipsis.
    static func oneLine(_ text: String, limit: Int) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        guard words.count > limit else { return words }
        return String(words.prefix(limit - 1)) + "…"
    }

    /// «14 min» in an episode's words: the first number before «min».
    static func minutes(_ text: String) -> Int? {
        let scalars = Array(text)
        var i = 0
        while i < scalars.count {
            guard scalars[i].isASCII, scalars[i].isNumber else { i += 1; continue }
            var j = i
            while j < scalars.count, scalars[j].isASCII, scalars[j].isNumber { j += 1 }
            var k = j
            while k < scalars.count, scalars[k] == " " || scalars[k] == "-" { k += 1 }
            if String(scalars[k..<min(k + 3, scalars.count)]).lowercased() == "min",
               let value = Int(String(scalars[i..<j])), (1...600).contains(value) {
                return value
            }
            i = j
        }
        return nil
    }

    /// The Inbox's FYI since yesterday, newest first: what the agents decided,
    /// delivered, or made ready to try. Never what waits: that is the Inbox's.
    static func since(_ inbox: RegistroInboxJSON.Payload?, now: Date) -> [Line] {
        guard let inbox else { return [] }
        let kinds: Set<String> = [ItemKind.decided.rawValue, ItemKind.delivered.rawValue, ItemKind.readyToTry.rawValue]
        let rows = inbox.rows.filter { row in
            row.section == RegistroInbox.Section.fyi.rawValue && kinds.contains(row.kind ?? "")
                && row.time <= now && now.timeIntervalSince(row.time) <= window
        }
        return rows.sorted { $0.time > $1.time }.prefix(maxSince).map { row in
            let verb: String
            switch row.kind {
            case ItemKind.decided.rawValue?: verb = "decided"
            case ItemKind.readyToTry.rawValue?: verb = "ready to try"
            default: verb = row.verified == true ? "delivered" : "delivered, not verified"
            }
            return Line(text: oneLine(row.title, limit: maxLine), meta: "\(row.project) · \(verb)",
                        more: row.detail.map { oneLine($0, limit: maxMore) })
        }
    }

    /// The sessions of the last day that said something and are not working
    /// now, the latest first: where the person left off.
    static func leftOff(_ sessions: [Session], now: Date, timeZone: TimeZone) -> [LeftOff] {
        sessions.filter { session in
            session.status != SessionStatus.working.rawValue && session.at <= now
                && now.timeIntervalSince(session.at) <= window
                && !(session.lastWords.map { oneLine($0, limit: 1) } ?? "").isEmpty
        }
        .sorted { $0.at != $1.at ? $0.at > $1.at : $0.id < $1.id }
        .prefix(maxLeftOff)
        .map { session in
            LeftOff(id: session.id, name: session.name, status: session.status,
                    words: "Left at: \"\(oneLine(session.lastWords ?? "", limit: 120))\"",
                    time: clock(session.at, timeZone: timeZone))
        }
    }
}
