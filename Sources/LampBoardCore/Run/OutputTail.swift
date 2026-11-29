// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/server-utils.ts at dadbc495, `appendWithByteCap`.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: bytes kept in place, trimmed
// when they double. See Ported/PAPERCLIP.md.
import Foundation

/// The last bytes of a stream, never more than its cap when read, and never cut
/// inside a character.
public struct OutputTail {
    private var bytes: [UInt8] = []
    private let cap: Int
    public private(set) var total = 0

    public init(cap: Int) { self.cap = max(1, cap) }

    // theirs: packages/adapter-utils/src/server-utils.ts#appendWithByteCap at dadbc495
    public mutating func append(_ more: ArraySlice<UInt8>) {
        total += more.count
        bytes.append(contentsOf: more)
        if bytes.count > cap * 2 { bytes.removeFirst(bytes.count - cap) }
    }

    public var truncated: Bool { total > cap }

    public var text: String {
        var tail = bytes[max(0, bytes.count - cap)...]
        // Only a cut front can fall inside a character: a continuation byte there is left out.
        if total > cap { while let first = tail.first, first & 0xC0 == 0x80 { tail = tail.dropFirst() } }
        return String(decoding: tail, as: UTF8.self)
    }
}

/// Bytes into lines at `\n`, a line over the limit dropped whole: what is read
/// of a stream is bounded by its longest line and not by its length.
public struct LineSplitter {
    private var pending: [UInt8] = []
    private var skipping = false
    private let limit: Int
    public private(set) var dropped = 0

    public init(limit: Int) { self.limit = max(1, limit) }

    public mutating func feed(_ chunk: ArraySlice<UInt8>, _ line: (String) -> Void) {
        var at = chunk.startIndex
        while let newline = Self.newline(in: chunk[at...]) {
            take(chunk[at..<newline])
            if skipping { skipping = false } else { line(String(decoding: pending, as: UTF8.self)) }
            pending.removeAll(keepingCapacity: pending.count < 1 << 16)
            at = newline + 1
        }
        take(chunk[at...])
    }

    private static func newline(in bytes: ArraySlice<UInt8>) -> Int? {
        bytes.withUnsafeBufferPointer { buffer -> Int? in
            guard let base = buffer.baseAddress, let found = memchr(base, 0x0A, buffer.count) else { return nil }
            return bytes.startIndex + (UnsafeRawPointer(found) - UnsafeRawPointer(base))
        }
    }

    /// What is pending, when it may be a whole record: it begins and ends as one.
    public var record: String? {
        guard !skipping, pending.first == 0x7B, pending.last == 0x7D else { return nil }
        return String(decoding: pending, as: UTF8.self)
    }

    /// The last line, when no newline ended it.
    public mutating func finish(_ line: (String) -> Void) {
        if !skipping, !pending.isEmpty { line(String(decoding: pending, as: UTF8.self)) }
        pending = []
        skipping = false
    }

    private mutating func take(_ part: ArraySlice<UInt8>) {
        if skipping { return }
        pending.append(contentsOf: part)
        if pending.count > limit {
            pending = []
            skipping = true
            dropped += 1
        }
    }
}
