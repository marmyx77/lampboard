// The rules of a message to a live run follow Paperclip
// (github.com/paperclipai/paperclip), server/src/services/issue-queued-comments
// steering and packages/adapter-utils/src/acpx-engine's turn, at dadbc495. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: Claude Code's own stream-json input and
// not an ACP session. See Ported/PAPERCLIP.md.
import Foundation

/// A message of the person's to a run that is going (E-E33): a line of Claude Code's
/// `--input-format stream-json`, with an id of its own, which Claude Code says again
/// (`--replay-user-messages`) when it takes it. That echo alone is delivery.
///
/// Read in the binary of 2.1.332, not run: the flags and what they ask for, the
/// `isReplay` record with its `uuid`, the `interrupt` request that leaves what is
/// queued in line.
public struct RunMail: Codable, Equatable, Sendable {
    public var id: String
    public var text: String
    public var at: Date
    /// The turn it is in is interrupted for it: «Send now».
    public var now: Bool
    /// No words: the turn the run is in ends, and the run goes on with what waits (E-E33).
    public var cancel: Bool?

    public static let maxBytes = 64 * 1024
    public static let arguments = ["--input-format", "stream-json", "--replay-user-messages"]

    public init(id: String = UUID().uuidString.lowercased(), text: String, at: Date, now: Bool = false, cancel: Bool? = nil) {
        self.id = id
        self.text = text
        self.at = at
        self.now = now
        self.cancel = cancel
    }

    /// The turn a run is in, cancelled.
    public static func cancelTurn(at: Date) -> RunMail { RunMail(text: "", at: at, cancel: true) }

    /// What is written to the run's input for it: its line, its interrupt, or both.
    public var written: Data {
        if cancel == true { return Self.interrupt(id: id) }
        return now ? line + Self.interrupt(id: id) : line
    }

    /// Why it cannot be said, or nil.
    public var problem: String? {
        if cancel == true { return text.isEmpty ? nil : "a turn is cancelled with no words" }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "a message has words" }
        if text.utf8.count > Self.maxBytes { return "a message is at most \(Self.maxBytes) bytes" }
        return nil
    }

    /// One line of the input: a user's message. The first is the task's own words.
    public static func line(_ text: String, id: String) -> Data {
        let record: [String: Any] = ["type": "user", "message": ["role": "user", "content": text], "parent_tool_use_id": NSNull(), "uuid": id]
        return ((try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()) + Data([0x0A])
    }

    public var line: Data { Self.line(text, id: id) }

    /// Ends the turn it is in and no more: what is queued stays in line.
    public static func interrupt(id: String) -> Data {
        let record: [String: Any] = ["type": "control_request", "request_id": id, "request": ["subtype": "interrupt"]]
        return ((try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])) ?? Data()) + Data([0x0A])
    }

    /// The id a line of the output says was taken, when it says one: a message said again,
    /// or an interrupt answered.
    public static func taken(_ line: String) -> String? {
        guard line.contains("\"isReplay\"") || line.contains("\"control_response\""),
              let record = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return nil }
        if record["type"] as? String == "control_response" {
            return ((record["response"] as? [String: Any])?["request_id"] as? String)?.lowercased()
        }
        guard record["type"] as? String == "user", record["isReplay"] as? Bool == true, let id = record["uuid"] as? String else { return nil }
        return id.lowercased()
    }
}

/// A tool that was asked for and had not answered when the run was stopped.
// theirs: packages/adapter-utils/src/acpx-engine/execute.ts#summarizeAcpStopActivity at dadbc495
public struct PendingTool: Codable, Equatable, Sendable {
    public var name: String
    public var seconds: Int
    public init(name: String, seconds: Int) {
        self.name = name
        self.seconds = seconds
    }
}
