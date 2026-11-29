// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/run-log-store.ts at dadbc495, `readLocalRange` and the
// record alignment of `read`. MIT, Copyright (c) 2025 Paperclip AI. Changed: a
// page is whole records and what they say, never bytes; it goes both ways; what
// is missing, damaged or unfinished is said. See Ported/PAPERCLIP.md.
import Foundation

/// A page of a log's file, for whoever reads it while another writes it: whole
/// records only, at most so much of the file at a time, and a place to go on
/// from that is the same for every reader.
public struct RunLogPager {

    /// Of the file, for one page: a search through 200 MB is many small answers.
    public static let scanLimit = 4 * 1024 * 1024
    /// Of the entries' texts, for one page: a slow line carries it.
    public static let textLimit = 256 * 1024
    static let block = 256 * 1024
    /// Past this a line is no record, whatever it holds.
    static let longest = RunLogRecord.maxBytes + 1024

    private let size: Int
    private let read: (Int, Int) throws -> [UInt8]
    private let scanLimit: Int

    /// - Parameters:
    ///   - size: of the file, asked once: what is written after is the next page's.
    ///   - read: the bytes at an offset, at most so many; fewer only at the end.
    public init(size: Int, scanLimit: Int = RunLogPager.scanLimit, read: @escaping (Int, Int) throws -> [UInt8]) {
        self.size = size
        self.scanLimit = scanLimit
        self.read = read
    }

    public struct Part: Equatable, Sendable {
        public var entries: [RunLogEntry] = []
        public var unfinished: [RunLogEntry] = []
        public var start = 0
        public var next = 0
        public var earlier: Bool { start > 0 }
        public var more = false
        public var gaps: [RunLogPage.Gap] = []
        public var damaged: [RunLogPage.Damage] = []
        /// Bytes after the last whole record.
        public var rest = 0
        public var lastAt: Date?
        /// Its writer closed it.
        public var closed = false
    }

    struct Line {
        var start: Int
        /// Past its newline.
        var end: Int
        /// Nil when it is too long to be a record.
        var record: RunLogRecord?
    }

    public func page(_ query: RunLogQuery) throws -> Part {
        let end = try lastEnd()
        var part: Part
        if let from = query.from { part = try forward(from: try boundary(min(from, end)), end: end, query) } else {
            part = try backward(from: try query.before.map { try boundary(min($0, end)) } ?? end, query)
            part.more = part.next < end
        }
        part.rest = size - end
        if part.next >= end { part.unfinished = try unfinished(end) }
        if let last = try last(end) {
            part.lastAt = last.at
            part.closed = last.end && part.rest == 0
        }
        return part
    }

    // MARK: forward

    private func forward(from start: Int, end: Int, _ query: RunLogQuery) throws -> Part {
        var part = Part()
        part.start = start
        part.next = start
        var sum = Sum(query)
        var order = Order(previous: start == 0 ? 0 : try seq(endingAt: start))
        var lines = Forward(at: start, end: end, read: read)
        while let line = try lines.next() {
            let found = line.record.map(sum.entries) ?? []
            if !sum.has(room: found, scanned: line.end - start, limit: scanLimit) {
                part.more = true
                break
            }
            order.take(line, into: &part)
            sum.add(found)
            part.next = line.end
        }
        part.entries = sum.out
        return part
    }

    // MARK: backward

    private func backward(from end: Int, _ query: RunLogQuery) throws -> Part {
        var part = Part()
        part.start = end
        part.next = end
        var sum = Sum(query)
        var taken: [Line] = []
        var chosen: [[RunLogEntry]] = []
        var lines = Backward(end: end, read: read)
        while let line = try lines.next() {
            let found = line.record.map(sum.entries) ?? []
            if !sum.has(room: found, scanned: end - line.start, limit: scanLimit) { break }
            sum.add(found)
            chosen.append(found)
            taken.append(line)
            part.start = line.start
        }
        var order = Order(previous: part.start == 0 ? 0 : try seq(endingAt: part.start))
        for line in taken.reversed() { order.take(line, into: &part) }
        part.entries = chosen.reversed().flatMap { $0.map { $0.clipped() } }
        return part
    }

    // MARK: what a page holds

    private struct Sum {
        let query: RunLogQuery
        let limit: Int
        var out: [RunLogEntry] = []
        var bytes = 0
        var any = false

        init(_ query: RunLogQuery) {
            self.query = query
            limit = query.limit ?? RunLogQuery.defaultLimit
        }

        func entries(_ record: RunLogRecord) -> [RunLogEntry] {
            guard !record.open else { return [] }
            return RunLogEntry.entries(record).filter { entry in
                guard (query.show ?? .all).takes(entry.kind) else { return false }
                guard let find = query.find, !find.isEmpty else { return true }
                return entry.text.range(of: find, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    || entry.tool?.range(of: find, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }

        /// The first record always has: a page that held nothing would be asked for again for ever.
        func has(room found: [RunLogEntry], scanned: Int, limit scan: Int) -> Bool {
            if !any { return true }
            if scanned > scan { return false }
            if found.isEmpty { return true }
            return out.count + found.count <= limit && bytes + Self.size(found) <= RunLogPager.textLimit
        }

        mutating func add(_ found: [RunLogEntry]) {
            any = true
            out += found.map { $0.clipped() }
            bytes += Self.size(found)
        }

        static func size(_ found: [RunLogEntry]) -> Int { found.reduce(0) { $0 + min($1.text.utf8.count, RunLogEntry.textLimit * 4) } }
    }

    /// Numbers in order, or said.
    private struct Order {
        /// Nil when it is not known.
        var previous: Int?
        var at: Date?
        var unread = 0

        init(previous: Int?) { self.previous = previous }

        mutating func take(_ line: Line, into part: inout Part) {
            guard let record = line.record else {
                part.damaged.append(.init(after: previous ?? 0, at: at, bytes: line.end - line.start))
                unread += 1
                return
            }
            if let previous, record.seq <= previous || record.seq - previous - 1 > unread {
                part.gaps.append(.init(after: previous, before: record.seq))
            }
            previous = record.seq
            at = record.at
            unread = 0
        }
    }

    // MARK: places

    /// Past the last whole record.
    private func lastEnd() throws -> Int { try start(before: size) }

    /// The beginning of the record a place is in.
    private func boundary(_ place: Int) throws -> Int {
        guard place > 0, try read(place - 1, 1) != [0x0A] else { return place }
        return try start(before: place)
    }

    /// Past the newline before a place, the place's own left out: a few bytes
    /// looked at first, since most records are short.
    private func start(before place: Int) throws -> Int {
        var at = place
        var step = 4096
        while at > 0 {
            let from = max(0, at - step)
            let bytes = try read(from, at - from)
            if let newline = bytes.lastIndex(of: 0x0A) { return from + newline + 1 }
            at = from
            step = min(step * 4, Self.block)
        }
        return 0
    }

    private func line(endingAt end: Int) throws -> Line {
        let from = try start(before: end - 1)
        guard end - from <= Self.longest else { return Line(start: from, end: end, record: nil) }
        return Line(start: from, end: end, record: RunLogRecord.read(try read(from, end - from - 1)[...]))
    }

    private func seq(endingAt end: Int) throws -> Int? { try line(endingAt: end).record?.seq }

    private func last(_ end: Int) throws -> RunLogRecord? {
        var at = end
        // A damaged end is not the end of time: the last that can be read.
        for _ in 0..<16 where at > 0 {
            let line = try self.line(endingAt: at)
            if let record = line.record { return record }
            at = line.start
        }
        return nil
    }

    /// The streams' last words when they are no line yet.
    private func unfinished(_ end: Int) throws -> [RunLogEntry] {
        var seen = Set<RunStream>()
        var out: [RunLogEntry] = []
        var lines = Backward(end: end, read: read)
        while seen.count < 2, let line = try lines.next(), end - line.start < Self.block {
            if let record = line.record, record.stream != .sys, seen.insert(record.stream).inserted, record.open {
                out += RunLogEntry.entries(record).map { $0.clipped() }
            }
        }
        return out.sorted { $0.seq < $1.seq }
    }
}

/// A log's lines one after another, none held longer than it is.
private struct Forward {
    private var at: Int
    private let end: Int
    private let read: (Int, Int) throws -> [UInt8]
    private var buffer: [UInt8] = []
    /// Where the line begins in the buffer.
    private var head = 0

    init(at: Int, end: Int, read: @escaping (Int, Int) throws -> [UInt8]) {
        self.at = at
        self.end = end
        self.read = read
    }

    /// `at` is where the buffer's unread part begins in the file.
    mutating func next() throws -> RunLogPager.Line? {
        var look = head
        while true {
            if let newline = buffer[look...].firstIndex(of: 0x0A) {
                let length = newline + 1 - head
                let record = length <= RunLogPager.longest ? RunLogRecord.read(buffer[head..<newline]) : nil
                defer {
                    head = newline + 1
                    at += length
                }
                return RunLogPager.Line(start: at, end: at + length, record: record)
            }
            let held = buffer.count - head
            guard at + held < end else { return nil }
            if held > RunLogPager.longest { return try skip() }
            buffer.removeFirst(head)
            head = 0
            look = buffer.count
            let bytes = try read(at + held, min(RunLogPager.block, end - at - held))
            if bytes.isEmpty { return nil }
            buffer += bytes
        }
    }

    /// A line no record can be: its end is looked for and it is not held.
    private mutating func skip() throws -> RunLogPager.Line? {
        let start = at
        var place = at + buffer.count - head
        buffer = []
        head = 0
        while place < end {
            let bytes = try read(place, min(RunLogPager.block, end - place))
            if bytes.isEmpty { return nil }
            if let newline = bytes.firstIndex(of: 0x0A) {
                at = place + newline + 1
                return RunLogPager.Line(start: start, end: at, record: nil)
            }
            place += bytes.count
        }
        return nil
    }
}

/// A log's lines from its end to its beginning.
private struct Backward {
    /// Where the line that comes next ends, and the buffer with it.
    private var end: Int
    private let read: (Int, Int) throws -> [UInt8]
    private var buffer: [UInt8] = []
    private var step = 4096

    init(end: Int, read: @escaping (Int, Int) throws -> [UInt8]) {
        self.end = end
        self.read = read
    }

    mutating func next() throws -> RunLogPager.Line? {
        guard end > 0 else { return nil }
        while true {
            if let newline = buffer.dropLast().lastIndex(of: 0x0A) {
                let record = RunLogRecord.read(buffer[(newline + 1)..<(buffer.count - 1)])
                return take(buffer.count - newline - 1, record)
            }
            let from = end - buffer.count
            if from == 0 { return take(buffer.count, RunLogRecord.read(buffer.dropLast())) }
            if buffer.count > RunLogPager.longest { return try skip(from) }
            let count = min(step, from)
            buffer = try read(from - count, count) + buffer
            step = min(step * 4, RunLogPager.block)
        }
    }

    private mutating func take(_ length: Int, _ record: RunLogRecord?) -> RunLogPager.Line {
        defer {
            buffer.removeLast(length)
            end -= length
        }
        return RunLogPager.Line(start: end - length, end: end, record: length <= RunLogPager.longest ? record : nil)
    }

    /// A line no record can be: its beginning is looked for and it is not held.
    private mutating func skip(_ from: Int) throws -> RunLogPager.Line? {
        var place = from
        var start = 0
        while place > 0 {
            let count = min(RunLogPager.block, place)
            let bytes = try read(place - count, count)
            if let newline = bytes.lastIndex(of: 0x0A) {
                start = place - count + newline + 1
                break
            }
            place -= count
        }
        defer {
            buffer = []
            end = start
        }
        return RunLogPager.Line(start: start, end: end, record: nil)
    }
}
