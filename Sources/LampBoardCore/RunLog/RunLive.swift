// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/heartbeat-run-runtime-status.ts at dadbc495. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: a value a run writes of itself
// instead of a map of everybody's in one process; told by the log's entries; the
// waiting of the log itself is a phase. See Ported/PAPERCLIP.md.
import Foundation

/// What a run is doing now, in a few words, told by its log while it goes
/// (E-Q18). Nothing of it is kept when the run ends.
public struct RunLive: Codable, Equatable, Sendable {

    public enum Phase: String, Codable, Sendable, CaseIterable {
        /// Started, nothing said yet.
        case preparing
        case running
        /// Its log cannot be written: the run goes on as slowly as it can be.
        case waiting
        /// Its last word came.
        case ending
        /// A newer `lampd`'s word.
        case unknown

        public init(from decoder: Decoder) throws { self = Phase(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown }
    }

    /// Past this with nothing new, its words say nothing of now.
    public static let timeToLive: TimeInterval = 90
    public static let messageLimit = 180
    public static let toolLimit = 80
    public static let wordsLimit = 220

    public var run: String
    public var phase: Phase
    public var message: String
    /// The tool asked for last, with what it was asked.
    public var tool: String?
    /// The agent's last words.
    public var words: String?
    public var updatedAt: Date
    public var lastEventAt: Date?
    /// When the process last wrote anything, a whole line or not (E-M1).
    public var lastOutputAt: Date?
    /// The log's last record.
    public var seq: Int

    public init(run: String, phase: Phase = .preparing, message: String = "Starting", tool: String? = nil, words: String? = nil,
                updatedAt: Date, lastEventAt: Date? = nil, lastOutputAt: Date? = nil, seq: Int = 0) {
        self.run = run
        self.phase = phase
        self.message = Self.short(message, Self.messageLimit)
        self.tool = tool.map { Self.short($0, Self.toolLimit) }
        self.words = words.map { Self.short($0, Self.wordsLimit) }
        self.updatedAt = updatedAt
        self.lastEventAt = lastEventAt
        self.lastOutputAt = lastOutputAt
        self.seq = seq
    }

    /// One line, cut with what was cut said. The text is the log's: nothing
    /// secret is in it.
    static func short(_ text: String, _ limit: Int) -> String {
        let flat = RunLogEntry.flat(text)
        return flat.count <= limit ? flat : String(flat.prefix(limit - 3)) + "..."
    }

    // MARK: while it goes

    /// The process wrote something: it is alive now, whatever it said before.
    public func touched(at now: Date) -> RunLive {
        var out = self
        if phase == .preparing {
            out.phase = .running
            out.message = "Working"
        }
        out.updatedAt = max(updatedAt, now)
        out.lastEventAt = max(lastEventAt ?? now, now)
        out.lastOutputAt = max(lastOutputAt ?? now, now)
        return out
    }

    /// An entry of its log.
    public func told(_ entry: RunLogEntry) -> RunLive {
        var out = touched(at: entry.at)
        out.seq = max(seq, entry.seq)
        switch entry.kind {
        case .tool:
            out.phase = .running
            let name = entry.tool ?? "a tool"
            out.tool = Self.short(entry.text.isEmpty ? name : "\(name) \(entry.text)", Self.toolLimit)
            out.message = Self.short("Using \(name)", Self.messageLimit)
        case .output:
            out.phase = .running
            out.message = "Working"
        case .say:
            out.phase = .running
            out.words = Self.short(entry.text, Self.wordsLimit)
            out.message = "Working"
        case .thinking:
            out.phase = .running
            out.message = "Thinking"
        case .result:
            out.phase = .ending
            out.message = "Ending"
        case .error where phase == .ending: break
        case .given, .error, .stderr, .out, .start, .note: break
        }
        return out
    }

    /// `lampd`'s own word about it, which is no output of the process's.
    public func waits(_ why: String, at now: Date) -> RunLive {
        var out = self
        out.phase = .waiting
        out.message = Self.short(why, Self.messageLimit)
        out.updatedAt = max(updatedAt, now)
        return out
    }

    public func goesOn(at now: Date) -> RunLive {
        var out = self
        out.phase = lastOutputAt == nil ? .preparing : .running
        out.message = lastOutputAt == nil ? "Starting" : "Working"
        out.updatedAt = max(updatedAt, now)
        return out
    }

    public func isExpired(at now: Date, after ttl: TimeInterval = RunLive.timeToLive) -> Bool { now.timeIntervalSince(updatedAt) > ttl }
}
