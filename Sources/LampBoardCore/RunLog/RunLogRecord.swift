// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/run-log-store.ts at dadbc495, the record of `append`. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: a record is one whole line of the
// process and never more than 8 MiB; what is not in it is counted in it; the
// attempt is the file's. See Ported/PAPERCLIP.md.
import Foundation

/// Which of a run's streams; `sys` is `lampd`'s own word in the log.
public enum RunStream: String, Codable, Sendable, CaseIterable {
    case out, err, sys
}

/// One line of a run's log (E-E19): one JSON object, its newline the proof that
/// all of it was written.
public struct RunLogRecord: Equatable, Sendable {

    /// A record as written, its newline included, is never longer.
    public static let maxBytes = 8 * 1024 * 1024
    /// Of a process's line, before anything is done to it.
    public static let maxLine = maxBytes - 64 * 1024

    /// From 1, one more each, in the order they were read.
    public var seq: Int
    public var at: Date
    public var stream: RunStream
    public var text: String
    /// What the process had written of a line it has not ended. The next record
    /// of the stream has the line again, whole.
    public var open: Bool
    /// Bytes of the line that are not here.
    public var omitted: Int
    /// `sys`: lines that could not be written before this one.
    public var lost: Int
    /// `sys`: the writer closed the log; nothing is after it.
    public var end: Bool

    public init(seq: Int, at: Date, stream: RunStream, text: String, open: Bool = false, omitted: Int = 0, lost: Int = 0,
                end: Bool = false) {
        self.seq = seq
        self.at = at
        self.stream = stream
        self.text = text
        self.open = open
        self.omitted = omitted
        self.lost = lost
        self.end = end
    }

    // MARK: writing

    /// The record's bytes, the newline last. A text that would pass the limit is
    /// cut, at a whole character, and what is cut is added to `omitted`.
    public func encoded(limit: Int = RunLogRecord.maxBytes) -> [UInt8] {
        let whole = Self.escaped(text, budget: .max)
        let tail = fields(omitted: omitted)
        let head = Array(#"{"seq":\#(seq),"ts":"\#(RunLogStamp.text(at))","stream":"\#(stream.rawValue)","chunk":""#.utf8)
        if head.count + whole.bytes.count + tail.count <= limit { return head + whole.bytes + tail }
        // The longest tail there can be: the count of all of it.
        let room = max(0, limit - head.count - fields(omitted: omitted + text.utf8.count).count)
        let cut = Self.escaped(text, budget: room)
        return head + cut.bytes + fields(omitted: omitted + text.utf8.count - cut.taken)
    }

    private func fields(omitted: Int) -> [UInt8] {
        var out = "\""
        if open { out += #","open":true"# }
        if omitted > 0 { out += #","omitted":\#(omitted)"# }
        if lost > 0 { out += #","lost":\#(lost)"# }
        if end { out += #","end":true"# }
        return Array((out + "}\n").utf8)
    }

    /// A JSON string's inside, by hand: a run's every line passes here.
    /// - Returns: the bytes, and how many of the text's own they hold.
    static func escaped(_ text: String, budget: Int) -> (bytes: [UInt8], taken: Int) {
        var out: [UInt8] = []
        var taken = 0
        let utf8 = Array(text.utf8)
        out.reserveCapacity(min(budget, utf8.count + 16))
        var i = 0
        while i < utf8.count {
            let byte = utf8[i]
            let width = byte < 0x80 ? 1 : byte < 0xE0 ? 2 : byte < 0xF0 ? 3 : 4
            let piece: [UInt8]
            switch byte {
            case 0x22: piece = [0x5C, 0x22]
            case 0x5C: piece = [0x5C, 0x5C]
            case 0x0A: piece = [0x5C, 0x6E]
            case 0x0D: piece = [0x5C, 0x72]
            case 0x09: piece = [0x5C, 0x74]
            case 0..<0x20: piece = Array("\\u00".utf8) + [hex[Int(byte >> 4)], hex[Int(byte & 15)]]
            default:
                if budget - out.count < width { return (out, taken) }
                if width == 1 { out.append(byte) } else { out.append(contentsOf: utf8[i..<min(i + width, utf8.count)]) }
                i += width
                taken += width
                continue
            }
            if budget - out.count < piece.count { return (out, taken) }
            out.append(contentsOf: piece)
            i += 1
            taken += 1
        }
        return (out, taken)
    }

    private static let hex = Array("0123456789abcdef".utf8)

    // MARK: reading

    /// The record in a line with its newline taken away; nil when it is not one.
    public static func read(_ line: ArraySlice<UInt8>) -> RunLogRecord? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
              let seq = (object["seq"] as? NSNumber)?.intValue, seq > 0,
              let at = (object["ts"] as? String).flatMap(RunLogStamp.date),
              let stream = (object["stream"] as? String).flatMap(RunStream.init(rawValue:)),
              let text = object["chunk"] as? String else { return nil }
        return RunLogRecord(seq: seq, at: at, stream: stream, text: text, open: object["open"] as? Bool ?? false,
                            omitted: max(0, (object["omitted"] as? NSNumber)?.intValue ?? 0),
                            lost: max(0, (object["lost"] as? NSNumber)?.intValue ?? 0), end: object["end"] as? Bool ?? false)
    }
}

/// A moment in a log: UTC, milliseconds, always 24 characters.
public enum RunLogStamp {

    public static func text(_ date: Date) -> String {
        let ms = Int64((date.timeIntervalSince1970 * 1000).rounded())
        let seconds = ms >= 0 ? ms / 1000 : (ms - 999) / 1000
        let rest = ms - seconds * 1000
        let days = seconds >= 0 ? seconds / 86_400 : (seconds - 86_399) / 86_400
        let time = seconds - days * 86_400
        // Days to a civil date (Howard Hinnant's, proleptic Gregorian).
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let month = mp < 10 ? mp + 3 : mp - 9
        let year = yoe + era * 400 + (month <= 2 ? 1 : 0)
        func p(_ n: Int64, _ width: Int = 2) -> String {
            let s = String(n)
            return s.count >= width ? s : String(repeating: "0", count: width - s.count) + s
        }
        return "\(p(year, 4))-\(p(month))-\(p(doy - (153 * mp + 2) / 5 + 1))T\(p(time / 3600)):\(p(time / 60 % 60)):\(p(time % 60)).\(p(rest, 3))Z"
    }

    public static func date(_ text: String) -> Date? {
        let u = Array(text.utf8)
        guard u.count == 24, u[4] == 0x2D, u[7] == 0x2D, u[10] == 0x54, u[13] == 0x3A, u[16] == 0x3A, u[19] == 0x2E, u[23] == 0x5A else { return nil }
        func n(_ from: Int, _ count: Int) -> Int64? {
            var v: Int64 = 0
            for c in u[from..<(from + count)] {
                guard c >= 0x30, c <= 0x39 else { return nil }
                v = v * 10 + Int64(c - 0x30)
            }
            return v
        }
        guard let y = n(0, 4), let mo = n(5, 2), let d = n(8, 2), let h = n(11, 2), let mi = n(14, 2), let s = n(17, 2), let ms = n(20, 3),
              (1...12).contains(mo), (1...31).contains(d), h < 24, mi < 60, s < 61 else { return nil }
        let yy = mo <= 2 ? y - 1 : y
        let era = yy / 400
        let yoe = yy - era * 400
        let doy = (153 * (mo > 2 ? mo - 3 : mo + 9) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468
        return Date(timeIntervalSince1970: Double(days * 86_400 + h * 3600 + mi * 60 + s) + Double(ms) / 1000)
    }
}
