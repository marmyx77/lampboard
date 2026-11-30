// The rules are Paperclip's (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/command-redaction.ts at dadbc495: ported from
// `COMMAND_CLI_SECRET_OPTION_RE`, `COMMAND_ENV_SECRET_ASSIGNMENT_RE`,
// `JSON_SECRET_FIELD_RE` and `JSON_ESCAPED_SECRET_FIELD_RE`. MIT, Copyright (c)
// 2025 Paperclip AI. Changed: one walk over the bytes, linear whatever the text.
// See Ported/PAPERCLIP.md.
import Foundation

extension String {
    /// The values of secret names replaced: of options and assignments, or of
    /// JSON's fields, escaped or not.
    func scanned(json: Bool) -> String {
        var scan = SecretScan(Array(utf8))
        return String(decoding: json ? scan.fields() : scan.assignments(), as: UTF8.self)
    }
}

struct SecretScan {
    private let bytes: [UInt8]
    private var out: [UInt8] = []
    private var copied = 0
    private static let mark = Array(SecretRedaction.redacted.utf8)

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
        out.reserveCapacity(bytes.count)
    }

    private func at(_ i: Int) -> UInt8? { i >= 0 && i < bytes.count ? bytes[i] : nil }
    private static func space(_ b: UInt8) -> Bool { b == 0x20 || (b >= 0x09 && b <= 0x0D) }

    /// How many bytes of white space begin at `i`: JavaScript's `\s`, the whole of
    /// Unicode's White_Space in UTF-8 (a no-break space too), and the byte-order mark.
    private func spaceLength(_ i: Int) -> Int {
        guard let b = at(i) else { return 0 }
        if Self.space(b) { return 1 }
        guard let c = at(i + 1) else { return 0 }
        if b == 0xC2, c == 0xA0 { return 2 }
        guard let d = at(i + 2) else { return 0 }
        switch (b, c, d) {
        case (0xE1, 0x9A, 0x80), (0xE3, 0x80, 0x80), (0xEF, 0xBB, 0xBF), (0xE2, 0x81, 0x9F): return 3
        case (0xE2, 0x80, let e) where e <= 0x8A || e == 0xA8 || e == 0xA9 || e == 0xAF: return 3
        default: return 0
        }
    }
    private static func quote(_ b: UInt8) -> Bool { b == 0x22 || b == 0x27 }
    /// A byte of a bare value: no space, quote or backtick.
    private static func bare(_ b: UInt8) -> Bool { !space(b) && !quote(b) && b != 0x60 }

    private func skipSpace(_ i: Int) -> Int {
        var i = i
        while case let n = spaceLength(i), n > 0 { i += n }
        return i
    }

    private func bareEnd(_ i: Int) -> Int {
        var i = i
        while let b = at(i), Self.bare(b), spaceLength(i) == 0 { i += 1 }
        return i
    }

    /// Every run of a name's bytes, in order, after what was replaced.
    private mutating func walk(_ body: (inout SecretScan, _ start: Int, _ end: Int) -> Int?) -> [UInt8] {
        var i = 0
        while i < bytes.count {
            guard SecretRedaction.isNameByte(bytes[i]) else {
                i += 1
                continue
            }
            var end = i
            while end < bytes.count, SecretRedaction.isNameByte(bytes[end]) { end += 1 }
            i = body(&self, i, end) ?? end
        }
        out += bytes[copied...]
        return out
    }

    private mutating func replace(_ range: Range<Int>) -> Int {
        out += bytes[copied..<range.lowerBound]
        out += Self.mark
        copied = range.upperBound
        return range.upperBound
    }

    // MARK: options and assignments

    // theirs: packages/adapter-utils/src/command-redaction.ts#COMMAND_ENV_SECRET_ASSIGNMENT_RE at dadbc495
    // theirs: packages/adapter-utils/src/command-redaction.ts#COMMAND_CLI_SECRET_OPTION_RE at dadbc495
    mutating func assignments() -> [UInt8] {
        walk { scan, start, end in
            guard SecretRedaction.isSecretName(scan.bytes[start..<end].suffix(160)) else { return nil }
            if scan.isOption(start, end), let value = scan.optionValue(end) { return scan.replace(value) }
            if let value = scan.assigned(end) { return scan.replace(value) }
            return nil
        }
    }

    /// A run with an option in it: it starts with a dash, or has two in a row.
    private func isOption(_ start: Int, _ end: Int) -> Bool {
        if bytes[start] == 0x2D { return true }
        var i = start
        while i + 1 < end {
            if bytes[i] == 0x2D, bytes[i + 1] == 0x2D { return true }
            i += 1
        }
        return false
    }

    private func optionValue(_ end: Int) -> Range<Int>? {
        var i: Int
        if at(end) == 0x3D { i = end + 1 } else {
            i = skipSpace(end)
            guard i > end else { return nil }
        }
        guard let first = at(i) else { return nil }
        if Self.quote(first) {
            let close = bareEnd(i + 1)
            return close > i + 1 && at(close) == first ? i + 1..<close : nil
        }
        let close = bareEnd(i)
        return close > i ? i..<close : nil
    }

    private func assigned(_ end: Int) -> Range<Int>? {
        var i = skipSpace(end)
        guard at(i) == 0x3D else { return nil }
        // Ours: `=>` is an arrow, and its value is what follows it (theirs takes out the `>`).
        if at(i + 1) == 0x3E { i += 1 }
        i = skipSpace(i + 1)
        guard let first = at(i) else { return nil }
        // \" … \", across lines.
        if first == 0x5C, let q = at(i + 1), Self.quote(q) {
            var j = i + 2
            while j + 1 < bytes.count {
                if bytes[j] == 0x5C, bytes[j + 1] == q { return i + 2..<j }
                j += 1
            }
        }
        if Self.quote(first) {
            var j = i + 1
            while let b = at(j), !Self.quote(b), b != 0x60, b != 0x0D, b != 0x0A { j += 1 }
            return at(j) == first ? i + 1..<j : nil
        }
        let close = bareEnd(i)
        return close > i ? i..<close : nil
    }

    // MARK: JSON's fields

    // theirs: packages/adapter-utils/src/command-redaction.ts#JSON_SECRET_FIELD_RE at dadbc495
    // theirs: packages/adapter-utils/src/command-redaction.ts#JSON_ESCAPED_SECRET_FIELD_RE at dadbc495
    mutating func fields() -> [UInt8] {
        walk { scan, start, end in
            guard scan.at(start - 1) == 0x22, SecretRedaction.isSecretName(scan.bytes[start..<end].suffix(160)) else { return nil }
            let escaped = scan.at(start - 2) == 0x5C
            var i = end
            if escaped {
                guard scan.at(i) == 0x5C else { return nil }
                i += 1
            }
            guard scan.at(i) == 0x22 else { return nil }
            i = scan.skipSpace(i + 1)
            guard scan.at(i) == 0x3A else { return nil }
            i = scan.skipSpace(i + 1)
            if escaped {
                guard scan.at(i) == 0x5C else { return nil }
                i += 1
            }
            guard scan.at(i) == 0x22 else { return nil }
            guard let close = escaped ? scan.escapedEnd(i + 1) : scan.stringEnd(i + 1) else { return nil }
            return scan.replace(i + 1..<close)
        }
    }

    /// A name, quoted or not, a colon, and a value in any quote: not JSON alone.
    // theirs: server/src/redaction.ts#JSON_SECRET_FIELD_TEXT_RE at dadbc495
    // theirs: server/src/redaction.ts#ESCAPED_JSON_SECRET_FIELD_TEXT_RE at dadbc495
    mutating func looseFields() -> [UInt8] {
        walk { scan, start, end in
            guard SecretRedaction.isFieldName(scan.bytes[start..<end].suffix(160)) else { return nil }
            var i = end
            if let b = scan.at(i), Self.quote(b) { i += 1 } else if scan.at(i) == 0x5C, scan.at(i + 1) == 0x22 { i += 2 }
            i = scan.skipSpace(i)
            guard scan.at(i) == 0x3A else { return nil }
            i = scan.skipSpace(i + 1)
            if let b = scan.at(i), Self.quote(b) {
                var j = i + 1
                while let c = scan.at(j), !Self.quote(c), c != 0x60, c != 0x0D, c != 0x0A { j += 1 }
                return j > i + 1 && scan.at(j).map(Self.quote) == true ? scan.replace(i + 1..<j) : nil
            }
            guard scan.at(i) == 0x5C, scan.at(i + 1) == 0x22 else { return nil }
            var j = i + 2
            while let c = scan.at(j), c != 0x5C, c != 0x0D, c != 0x0A { j += 1 }
            return j > i + 2 && scan.at(j) == 0x5C && scan.at(j + 1) == 0x22 ? scan.replace(i + 2..<j) : nil
        }
    }

    // MARK: past theirs

    /// A value under a secret's name, in shapes neither side took out: a quoted name with
    /// `=`, `=>` or `:`, any white space around, a quote escaped any number of times, and
    /// a quote that never closes. LampBoard's own, not Paperclip's: after a colon a bare
    /// value is taken only when it looks like no word (it has a digit or a sign of a key).
    mutating func namedValues() -> [UInt8] {
        walk { scan, start, end in
            let name = scan.bytes[start..<end].suffix(160)
            guard SecretRedaction.isSecretName(name) || SecretRedaction.isFieldName(name) else { return nil }
            var i = end
            // The name's own closing quote, escaped or not.
            var slashes = 0
            while scan.at(i + slashes) == 0x5C { slashes += 1 }
            if let q = scan.at(i + slashes), Self.quote(q) { i += slashes + 1 }
            i = scan.skipSpace(i)
            let colon: Bool
            switch (scan.at(i), scan.at(i + 1), scan.at(i + 2)) {
            case (0x3D?, _, _): i += scan.at(i + 1) == 0x3E ? 2 : 1; colon = false
            case (0x3A?, let next, _) where next != 0x3A: i += 1; colon = true
            // Full-width: `＝` and `：`.
            case (0xEF?, 0xBC?, 0x9D?): i += 3; colon = false
            case (0xEF?, 0xBC?, 0x9A?): i += 3; colon = true
            default: return nil
            }
            i = scan.skipSpace(i)
            var k = 0
            while scan.at(i + k) == 0x5C { k += 1 }
            let value: Range<Int>
            if let q = scan.at(i + k), Self.quote(q) {
                let open = i + k + 1
                var j = open
                // To the same quote, escaped as it was opened, or to the end of the line.
                while let c = scan.at(j), c != 0x0A, c != 0x0D {
                    if c == q, (0..<k).allSatisfy({ scan.at(j - 1 - $0) == 0x5C }), k == 0 || scan.at(j - 1 - k) != 0x5C { break }
                    j += 1
                }
                var stop = j
                if scan.at(j) == q { stop = j - k } else { stop = scan.bareEnd(open) }
                guard stop > open else { return nil }
                value = open..<stop
            } else {
                guard k == 0 else { return nil }
                let close = scan.bareEnd(i)
                guard close > i else { return nil }
                value = i..<close
                if colon {
                    let word = scan.bytes[value]
                    guard word.count >= 8, word.contains(where: { (0x30...0x39).contains($0) || [0x2D, 0x5F, 0x2E, 0x2F, 0x2B, 0x3D].contains($0) }) else { return nil }
                }
            }
            let text = String(decoding: scan.bytes[value], as: UTF8.self)
            if text.hasPrefix(SecretRedaction.redacted) { return value.upperBound }
            if SecretRedaction.isOrdinary(String(decoding: name, as: UTF8.self), text) { return value.upperBound }
            return scan.replace(value)
        }
    }

    /// The closing quote of a JSON string.
    private func stringEnd(_ from: Int) -> Int? {
        var i = from
        while let b = at(i) {
            if b == 0x5C { i += 2 } else if b == 0x22 { return i } else { i += 1 }
        }
        return nil
    }

    /// The closing `\"` of a string inside a JSON string: two backslashes there
    /// are one of its own, and what follows them is not its end.
    private func escapedEnd(_ from: Int) -> Int? {
        var i = from
        while let b = at(i) {
            if b == 0x22 { return nil }
            guard b == 0x5C else {
                i += 1
                continue
            }
            if at(i + 1) == 0x22 { return i }
            guard at(i + 1) == 0x5C else { return nil }
            // `\\\\` is a backslash, `\\\"` a quote, `\\x` an escape.
            if at(i + 2) == 0x5C, let next = at(i + 3), next == 0x5C || next == 0x22 { i += 4 } else { i += 3 }
        }
        return nil
    }
}
