// Ported from Paperclip (github.com/paperclipai/paperclip), ui/src/lib/inboxArchiveCache.ts
// (beginLocalInboxArchive, confirmLocalInboxArchive, clearLocalInboxArchive) at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: one value with its clock passed in, in
// place of timers and a query cache; what is put away waits five seconds here before it
// leaves, so that Undo sends nothing. See Ported/PAPERCLIP.md.
import Foundation

/// What the person put away, or took back from everyone, and its machine has not said yet
/// (A-U15): gone at once, with Undo in its place; a refused one comes back alone.
public struct InboxHides: Codable, Sendable, Equatable {

    public enum Act: String, Codable, Sendable { case archive, withdraw, restore }

    public struct Hide: Codable, Sendable, Equatable {
        public var act: Act
        public var at: Date
        /// Why, for a withdrawal.
        public var text: String?
        /// Nil in its five seconds; when it left.
        public var sent: Date?
        /// Its machine shows it done: it stays hidden a little longer, so that an older
        /// payload does not bring it back.
        public var heard: Date?
    }

    /// The seconds of Undo, and how long a done one stays hidden.
    public static let hold: TimeInterval = 5
    public static let grace: TimeInterval = 5

    public private(set) var all: [String: Hide] = [:]
    /// Why one came back, until it is looked at elsewhere.
    public private(set) var refused: [String: String] = [:]

    public init() {}

    public var isEmpty: Bool { all.isEmpty && refused.isEmpty }

    /// Gone from its place.
    public func hides(_ id: String) -> Bool { all[id].map { $0.act != .restore } ?? false }
    public func restores(_ id: String) -> Bool { all[id]?.act == .restore }

    /// What its place says, while it can be undone.
    public func tomb(_ id: String) -> String? {
        guard let hide = all[id], hide.sent == nil, hide.act != .restore else { return nil }
        return hide.act == .archive ? "Archived" : "Withdrawn"
    }

    public mutating func put(_ id: String, _ act: Act, text: String? = nil, now: Date) {
        refused[id] = nil
        // A later press is another: what comes of the earlier one does not free it.
        all[id] = Hide(act: act, at: now, text: text, sent: act == .restore ? now : nil, heard: nil)
    }

    /// Taken back in its seconds: nothing left.
    /// - Returns: whether there was anything to take back.
    @discardableResult
    public mutating func undo(_ id: String) -> Bool {
        guard let hide = all[id], hide.sent == nil else { return false }
        all[id] = nil
        return true
    }

    /// What leaves now.
    public func due(_ now: Date) -> [(id: String, hide: Hide)] {
        all.filter { $0.value.sent == nil && now.timeIntervalSince($0.value.at) >= Self.hold }.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 }
    }

    public mutating func left(_ id: String, now: Date) { all[id]?.sent = now }

    /// Refused, or no link to send it by: that one is back, and says why.
    public mutating func fail(_ id: String, _ why: String) {
        guard all[id] != nil else { return }
        all[id] = nil
        refused[id] = why
    }

    /// What a payload shows. Still open, as it was: in flight, and it never expires for
    /// that; not there, or away: done, and forgotten after its grace.
    public mutating func heard(_ rows: [RegistroInboxJSON.RowPayload], now: Date) {
        let there = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, hide) in all where hide.sent != nil {
            switch hide.act {
            case .restore: if there[id] != nil, hide.heard == nil { all[id]?.heard = now }
            case .archive, .withdraw:
                guard let row = there[id], row.view != .done else {
                    if hide.heard == nil { all[id]?.heard = now }
                    continue
                }
                // Back by itself after it was put away: it changed. A machine's dates travel in
                // whole seconds: one in the second it left is after it.
                if let back = row.facts?.cameBackAt, let sent = hide.sent, back >= sent.addingTimeInterval(-sent.timeIntervalSince1970.truncatingRemainder(dividingBy: 1)) {
                    all[id] = nil
                }
            }
        }
        tick(now)
    }

    /// When the next one lets go, for a timer.
    public var nextRelease: Date? { all.values.compactMap { $0.heard?.addingTimeInterval(Self.grace) }.min() }

    public mutating func tick(_ now: Date) {
        let kept = all.filter { $0.value.heard.map { now.timeIntervalSince($0) < Self.grace } ?? true }
        // Written only when something went: a list redraws on it.
        if kept.count != all.count { all = kept }
    }

    public mutating func forgetRefusal(_ id: String) { refused[id] = nil }
}
