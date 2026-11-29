// Ported from Paperclip (github.com/paperclipai/paperclip),
// ui/src/lib/inboxOrderPin.ts and ui/src/hooks/useInboxSortAttention.ts at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: keys instead of rows,
// no children of a row (the Inbox has none), the timers as a pure clock. See
// Ported/PAPERCLIP.md.
import Foundation

/// The order of a list held while the person has their hand on it (A-U09): a row
/// that goes leaves its place, one that comes back within the grace takes it
/// again, a new one is put in without moving the others.
// theirs: ui/src/lib/inboxOrderPin.ts#InboxOrderPin at dadbc495
public struct OrderPin: Equatable, Sendable {

    public struct Key: Equatable, Sendable {
        public var key: String
        public var missingSince: Date?
    }

    public struct Section: Equatable, Sendable {
        public var key: String
        public var missingSince: Date?
        public var rows: [Key]
    }

    /// What a payload says now: sections in its order, each its rows'.
    public struct Fresh: Equatable, Sendable {
        public var key: String
        public var rows: [String]
        public init(key: String, rows: [String]) {
            self.key = key
            self.rows = rows
        }
    }

    /// How long a row that went keeps its place: the six seconds to undo, and the
    /// payload after them (Paperclip's is five, for its own undo).
    public static let grace: TimeInterval = 8

    public var sections: [Section]

    // theirs: ui/src/lib/inboxOrderPin.ts#captureInboxOrderPin at dadbc495
    public static func capture(_ sections: [Fresh]) -> OrderPin {
        OrderPin(sections: sections.map { Section(key: $0.key, missingSince: nil, rows: $0.rows.map { Key(key: $0, missingSince: nil) }) })
    }

    /// - Returns: what to show, and the pin to keep.
    // theirs: ui/src/lib/inboxOrderPin.ts#reconcileInboxOrderPin at dadbc495
    public func reconcile(_ fresh: [Fresh], now: Date) -> (shown: [Fresh], pin: OrderPin) {
        let byKey = Dictionary(fresh.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let mine = Dictionary(sections.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let order = Self.keys(sections.map { Key(key: $0.key, missingSince: $0.missingSince) }, fresh.map(\.key), now: now)
        var shown: [Fresh] = [], next: [Section] = []
        for entry in order.entries {
            guard let section = byKey[entry.key] else {
                if var gone = mine[entry.key] {
                    gone.missingSince = entry.missingSince
                    next.append(gone)
                }
                continue
            }
            let rows: (entries: [Key], kept: Set<String>)
            if order.kept.contains(entry.key), let pinned = mine[entry.key] { rows = Self.keys(pinned.rows, section.rows, now: now) }
            else { rows = (section.rows.map { Key(key: $0, missingSince: nil) }, []) }
            next.append(Section(key: entry.key, missingSince: nil, rows: rows.entries))
            shown.append(Fresh(key: entry.key, rows: rows.entries.filter { $0.missingSince == nil }.map(\.key)))
        }
        return (shown, OrderPin(sections: next))
    }

    // theirs: ui/src/lib/inboxOrderPin.ts#reconcileKeys at dadbc495
    private static func keys(_ pinned: [Key], _ fresh: [String], now: Date) -> (entries: [Key], kept: Set<String>) {
        let there = Set(fresh)
        var entries = pinned.compactMap { entry -> Key? in
            let since = entry.missingSince ?? now
            guard now.timeIntervalSince(since) < grace else { return nil }
            return Key(key: entry.key, missingSince: there.contains(entry.key) ? nil : since)
        }
        let kept = Set(entries.map(\.key))
        var visible = Set(entries.filter { $0.missingSince == nil }.map(\.key))
        for (index, key) in fresh.enumerated() where !kept.contains(key) {
            entries.insert(Key(key: key, missingSince: nil), at: place(entries, visible, index))
            visible.insert(key)
        }
        return (entries, kept)
    }

    // theirs: ui/src/lib/inboxOrderPin.ts#insertionIndexForVisiblePosition at dadbc495
    private static func place(_ entries: [Key], _ visible: Set<String>, _ wanted: Int) -> Int {
        var seen = 0
        for (index, entry) in entries.enumerated() {
            if seen == wanted { return index }
            if visible.contains(entry.key) { seen += 1 }
        }
        return entries.count
    }
}

/// When a list may take its new order: when nobody looks, when somebody asked,
/// when it is another list.
// theirs: ui/src/hooks/useInboxSortAttention.ts#useInboxSortAttention at dadbc495
public struct OrderAttention: Equatable, Sendable {

    public enum Commit: String, Sendable { case mount, idle, visibility, view, refresh }

    public static let idle: TimeInterval = 150
    public static let hidden: TimeInterval = 30

    private var view: String
    private var visible = true
    private var hiddenAt: Date?
    private var idleAt: Date?

    /// Shown for the first time: it takes the order there is.
    public init(view: String, visible: Bool = true, now: Date) {
        self.view = view
        self.visible = visible
        if visible { idleAt = now + Self.idle } else { hiddenAt = now }
    }

    /// A pointer, a key, a scroll, a row opened or put away.
    public mutating func touched(now: Date) { idleAt = visible ? now + Self.idle : nil }

    public mutating func refreshed(now: Date) -> Commit {
        touched(now: now)
        return .refresh
    }

    /// Another tab, filter or grouping: nil for the same.
    public mutating func show(_ view: String, now: Date) -> Commit? {
        guard view != self.view else { return nil }
        self.view = view
        touched(now: now)
        return .view
    }

    /// The window hidden, or seen again.
    public mutating func visibility(_ visible: Bool, now: Date) -> Commit? {
        guard visible else {
            self.visible = false
            hiddenAt = now
            idleAt = nil
            return nil
        }
        let since = hiddenAt
        self.visible = true
        hiddenAt = nil
        touched(now: now)
        guard let since, now.timeIntervalSince(since) >= Self.hidden else { return nil }
        return .visibility
    }

    /// Asked at any moment: each interval left untouched takes the order again.
    public mutating func tick(now: Date) -> Commit? {
        guard visible, let due = idleAt, now >= due else { return nil }
        idleAt = now + Self.idle
        return .idle
    }
}
