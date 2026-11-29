import Foundation

/// A stream's bytes as the lines of it, a line at most `limit` bytes of which the
/// rest is counted: what is held never grows with what is read. Bytes are held
/// as they came; nothing here is shown or written before it is cleaned, and it
/// is cleaned a whole line at a time, so that no credential is cut by how the
/// process happened to flush (E-E20).
public struct RunLogLines {

    public struct Line: Equatable, Sendable {
        public var bytes: [UInt8]
        /// Bytes of the line past the limit, not kept.
        public var omitted: Int
        /// The process has not ended it.
        public var open: Bool
    }

    private let limit: Int
    private var pending: [UInt8] = []
    private var omitted = 0
    private var shown = 0

    /// A line the process is still writing is put in the log as far as it goes,
    /// up to this: a line that grows for ever is not written again and again.
    static let openLimit = 64 * 1024

    public init(limit: Int = RunLogRecord.maxLine) { self.limit = max(1, limit) }

    /// Bytes of a line that has not ended.
    public var held: Int { pending.count + omitted }

    public mutating func feed(_ chunk: ArraySlice<UInt8>, _ take: (Line) -> Void) {
        var at = chunk.startIndex
        while at < chunk.endIndex {
            guard let newline = Self.newline(in: chunk[at...]) else {
                keep(chunk[at...])
                return
            }
            keep(chunk[at..<newline])
            take(Line(bytes: pending.last == 0x0D && omitted == 0 ? Array(pending.dropLast()) : pending, omitted: omitted, open: false))
            clear()
            at = newline + 1
        }
    }

    /// The line the process has not ended, when it has grown since it was last
    /// asked for.
    public mutating func unfinished() -> Line? {
        guard omitted == 0, pending.count > shown, pending.count <= Self.openLimit else { return nil }
        shown = pending.count
        return Line(bytes: pending, omitted: 0, open: true)
    }

    /// The last line, when no newline ended it: the stream is over.
    public mutating func finish() -> Line? {
        guard !pending.isEmpty || omitted > 0 else { return nil }
        defer { clear() }
        return Line(bytes: pending, omitted: omitted, open: false)
    }

    private mutating func clear() {
        pending.removeAll(keepingCapacity: pending.count < 1 << 16)
        omitted = 0
        shown = 0
    }

    private mutating func keep(_ part: ArraySlice<UInt8>) {
        let room = max(0, limit - pending.count)
        if part.count <= room { pending.append(contentsOf: part) } else {
            pending.append(contentsOf: part.prefix(room))
            omitted += part.count - room
        }
    }

    private static func newline(in bytes: ArraySlice<UInt8>) -> Int? {
        bytes.withUnsafeBufferPointer { buffer -> Int? in
            guard let base = buffer.baseAddress, let found = memchr(base, 0x0A, buffer.count) else { return nil }
            return bytes.startIndex + (UnsafeRawPointer(found) - UnsafeRawPointer(base))
        }
    }
}

/// What a line becomes before it is written: credentials out of it, whatever the
/// process's flushes and lines did to them. One per stream.
public struct RunLogCleaner {

    public static let hidden = "***REDACTED***"

    /// E-E20's: a whole line in, the line with nothing secret in it out.
    private let clean: (String) -> String
    /// Secret values the run was given, longest first.
    private let known: [String]
    /// Inside a private key that began on an earlier line.
    private var inKey = false
    private var keyLines = 0
    /// The longest key there is: past it, its end is not coming.
    static let maxKeyLines = 400

    public init(known: [String] = [], clean: @escaping (String) -> String) {
        self.known = known.filter { !$0.isEmpty }.sorted { $0.utf8.count > $1.utf8.count }
        self.clean = clean
    }

    /// Values as they may be printed: whole, and each line of one that has several.
    public static func forms(_ known: [String]) -> [String] {
        var out = Set<String>()
        for value in known where !value.isEmpty {
            out.insert(value)
            let lines = value.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            if lines.count > 1 { out.formUnion(lines.filter { $0.utf8.count >= 8 && !$0.hasPrefix("-----") }) }
        }
        return out.sorted { ($0.utf8.count, $0) > ($1.utf8.count, $1) }
    }

    public mutating func text(_ line: RunLogLines.Line) -> String {
        var text = String(decoding: line.bytes, as: UTF8.self)
        if line.open {
            // It may end halfway through a credential. The state is not moved:
            // the line comes again, whole.
            var copy = self
            return Self.steady(clean(copy.keyless(text)), known: known)
        }
        text = clean(Self.imageless(keyless(text)))
        // The line's end is not here, and may have been a credential's.
        return line.omitted > 0 ? String(decoding: text.utf8.dropLast(Self.unsure), as: UTF8.self) : text
    }

    /// A picture in a record is its size: what it shows is nobody's to keep here.
    static func imageless(_ text: String) -> String {
        guard text.contains(#""base64""#) else { return text }
        var out = ""
        var rest = text[...]
        while let found = rest.range(of: #""data":""#) {
            let data = rest[found.upperBound...]
            let end = data.utf8.firstIndex { !isBase64($0) } ?? data.endIndex
            out += rest[..<found.upperBound]
            let count = data.utf8.distance(from: data.startIndex, to: end)
            out += count >= 1024 ? "[omitted base64 image data: \(count) chars]" : String(data[..<end])
            rest = data[end...]
        }
        return out + rest
    }

    /// Bytes not shown before a place where a line was cut.
    static let unsure = 4096

    /// A private key on lines of its own: no line of it looks like one.
    private mutating func keyless(_ text: String) -> String {
        guard inKey || text.contains("PRIVATE KEY") else { return text }
        let record = text.hasPrefix("{")
        var out = ""
        var rest = text[...]
        while true {
            if inKey {
                guard let end = rest.range(of: #"-----END [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----"#, options: .regularExpression) else {
                    keyLines += 1
                    guard keyLines <= Self.maxKeyLines, Self.isKeyLine(rest) else {
                        // It never ended: what is here is not of it.
                        inKey = false
                        return out + rest
                    }
                    return out + Self.hidden
                }
                inKey = false
                out += Self.hidden
                rest = rest[end.upperBound...]
                continue
            }
            guard let begin = rest.range(of: #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----"#, options: .regularExpression) else { return out + rest }
            out += rest[..<begin.lowerBound] + Self.hidden
            let after = rest[begin.upperBound...]
            if let end = after.range(of: #"-----END [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----"#, options: .regularExpression) {
                rest = after[end.upperBound...]
                continue
            }
            if !record, Self.isKeyLine(after) {
                inKey = true
                keyLines = 0
                return out
            }
            // Within a record, and cut short there: to the end of its text.
            guard let quote = Self.unescapedQuote(in: after) else { return out }
            rest = after[quote...]
        }
    }

    private static func unescapedQuote(in text: Substring) -> String.Index? {
        var escaped = false
        for index in text.indices {
            if escaped { escaped = false } else if text[index] == "\\" { escaped = true } else if text[index] == "\"" { return index }
        }
        return nil
    }

    /// What may be a line of a key, whatever was put before it (`cat -n`, a
    /// service's name, a time): never a sentence, never a record.
    static func isKeyLine(_ line: Substring) -> Bool {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("{") { return false }
        if ["Proc-Type:", "DEK-Info:", "Version:", "Comment:"].contains(where: { line.contains($0) }) { return true }
        let words = line.split(whereSeparator: \.isWhitespace)
        return words.count < 5 || words.contains { $0.utf8.count >= 40 && $0.utf8.allSatisfy(isBase64) }
    }

    private static func isBase64(_ c: UInt8) -> Bool {
        (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x2B || c == 0x2F || c == 0x3D
    }

    /// As much of an unended line as cannot be the beginning of a credential:
    /// not its last word, and nothing a known secret begins with.
    static func steady(_ text: String, known: [String]) -> String {
        var bytes = Array(text.utf8)
        while let last = bytes.last, last != 0x20, last != 0x09 { bytes.removeLast() }
        for secret in known.map({ Array($0.utf8) }) {
            var size = min(secret.count - 1, bytes.count)
            while size > 0 {
                if bytes.suffix(size).elementsEqual(secret.prefix(size)) {
                    bytes.removeLast(size)
                    break
                }
                size -= 1
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
