import Foundation
import LampBoardCore

// The phone's column: the Mac's rules (the person's order, D23; one row per
// project; Resting after twelve hours; hidden rows counted) over rows that arrive
// already reduced. The Core's `ColumnLayout` lays out the Mac's reducer state
// (`SessionState` in a `Workspace`), which a phone never holds: here a row is a
// folder on one paired machine. What is shared is shared: the lamp's styles
// (`LampStyle`) and the states' order and words come from the Core.

/// One row of the column: a project on one machine, with its conversations inside.
struct LightRow: Identifiable, Sendable, Equatable {
    /// The project key: stable across redraws, so rows never rebuild under the finger.
    let id: String
    let sourceId: String
    let project: String
    /// Most urgent first.
    let sessions: [LightSession]
    /// The name the person gave the row.
    let alias: String?
    /// The conversations in the order the person put them, then by when they appeared.
    let members: [LightSession]

    init(id: String, sessions: [LightSession], alias: String? = nil, conversationOrder: [String] = []) {
        self.id = id
        self.sessions = sessions
        self.sourceId = sessions.first?.sourceId ?? ""
        self.project = sessions.first?.project ?? ""
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.alias = (trimmed?.isEmpty ?? true) ? nil : trimmed
        self.members = sessions.sorted { lhs, rhs in
            let left = conversationOrder.firstIndex(of: lhs.id) ?? Int.max
            let right = conversationOrder.firstIndex(of: rhs.id) ?? Int.max
            if left != right { return left < right }
            if lhs.statusSince != rhs.statusSince { return lhs.statusSince < rhs.statusSince }
            return lhs.id < rhs.id
        }
    }

    /// The session a tap opens: the most urgent one.
    var primary: LightSession { sessions[0] }
    var status: LightStatus { primary.status }
    var count: Int { sessions.count }

    /// The most urgent state the lamp is covering: "and something in here still needs you".
    /// Resting is never recalled.
    var recalledStatus: LightStatus? {
        let dominant = status
        return sessions.map(\.status)
            .filter { $0 != dominant && $0 != .idle }
            .min { $0.urgencyRank < $1.urgencyRank }
    }

    /// `✉n`, the unread answers in the row, from two on: one is what green already says.
    var unreadBadge: String? {
        let count = sessions.filter { $0.status == .ready }.map(\.unreadAnswers).reduce(0, +)
        return count >= 2 ? "✉\(count)" : nil
    }

    /// The person's name wins; a single conversation is called by its title; several by the folder.
    var displayName: String {
        alias ?? (sessions.count == 1 ? primary.displayName : primary.folderName)
    }

    var context: ContextGauge? { primary.context }
    var activeSubagents: Int { sessions.reduce(0) { $0 + $1.activeSubagents } }
    var listeners: Int { sessions.reduce(0) { $0 + $1.listeners } }
    var updatedAt: Date { sessions.map(\.updatedAt).max() ?? primary.updatedAt }

    /// Solid; dashed while stuck on a tool; hollow when the state was read from the
    /// session's own file rather than heard (D176), the Mac's own sign for «base data».
    func lampStyle(now: Date) -> LampStyle {
        if status == .working && primary.stuckTool(at: now) != nil { return .stalled }
        return primary.stateBasis != nil ? .hollow : .solid
    }

    /// Only the sessions in the most urgent state: opening must not consume an answer behind it.
    var sessionIdsToClear: [String] {
        sessions.filter { $0.status == status }.map(\.id)
    }
}

/// How the person wants the column: their order, names, hidden rows, the filter.
struct LayoutOptions: Sendable, Equatable {
    var onlyWaiting = false
    /// Project keys in the person's order. Nothing else moves a row (D23).
    var order: [String] = []
    var hidden: Set<String> = []
    var names: [String: String] = [:]
    var conversationOrder: [String: [String]] = [:]
    var showsResting = false
}

/// What stays out of the column, said in one row: hiding is not forgetting.
struct HiddenSummary: Sendable, Equatable {
    let sessionCount: Int
    let status: LightStatus
    let names: [String]
    var needsAttention: Bool { status.clearsOnFocus }
}

/// Rows at rest for half a day, folded into one line at the foot of the column (U2).
struct RestingSummary: Sendable, Equatable {
    let rows: [LightRow]
    let isOpen: Bool

    /// The Mac's own figure, not a copy of it: the two columns fold the same rows.
    static let after: TimeInterval = LampBoardCore.RestingSummary.after

    var line: String {
        "Resting · \(rows.count) — " + rows.map(\.displayName).joined(separator: ", ")
    }
}

struct LightsRendering: Sendable, Equatable {
    let rows: [LightRow]
    let hidden: HiddenSummary?
    /// How many sessions «only what's waiting» left out: said, not hidden.
    let filteredOut: Int
    let resting: RestingSummary?

    static let empty = LightsRendering(rows: [], hidden: nil, filteredOut: 0, resting: nil)

    /// The row in a keyboard slot, 1-based, in the person's order.
    func row(inSlot slot: Int) -> LightRow? {
        guard slot >= 1, slot <= rows.count else { return nil }
        return rows[slot - 1]
    }
}

/// From sessions to rows: a pure function, so every rule here is tested without drawing.
enum LightLayout {

    static func render(_ sessions: [LightSession], options: LayoutOptions, now: Date?) -> LightsRendering {
        guard !sessions.isEmpty else { return .empty }
        let ordered = sessions.sorted(by: urgencyFirst)
        let visible = ordered.filter { !options.hidden.contains($0.projectKey) }
        let putAside = ordered.filter { options.hidden.contains($0.projectKey) }

        let grouped = group(visible, options: options)
        let filtered = options.onlyWaiting ? grouped.filter { $0.status.clearsOnFocus } : grouped
        let removed = grouped.filter { row in !filtered.contains { $0.id == row.id } }
        let rows = sorted(filtered, options: options)
        let resting = now.map { now in rows.filter { isResting($0, now: now) } } ?? []

        return LightsRendering(
            rows: rows.filter { row in !resting.contains { $0.id == row.id } },
            hidden: summary(of: putAside, options: options),
            filteredOut: removed.reduce(0) { $0 + $1.count },
            resting: resting.isEmpty ? nil : RestingSummary(rows: resting, isOpen: options.showsResting)
        )
    }

    /// The order a project's sessions arrive in: most urgent, then the longest wait, then the id.
    static func urgencyFirst(_ lhs: LightSession, _ rhs: LightSession) -> Bool {
        if lhs.status.urgencyRank != rhs.status.urgencyRank { return lhs.status.urgencyRank < rhs.status.urgencyRank }
        if lhs.statusSince != rhs.statusSince { return lhs.statusSince < rhs.statusSince }
        return lhs.id < rhs.id
    }

    private static func isResting(_ row: LightRow, now: Date) -> Bool {
        row.sessions.allSatisfy { $0.status == .idle } && now.timeIntervalSince(row.updatedAt) >= RestingSummary.after
    }

    private static func group(_ sessions: [LightSession], options: LayoutOptions) -> [LightRow] {
        var byProject: [String: [LightSession]] = [:]
        var keys: [String] = []
        for session in sessions {
            let key = session.projectKey
            if byProject[key] == nil { keys.append(key) }
            byProject[key, default: []].append(session)
        }
        return keys.compactMap { key in
            guard let members = byProject[key] else { return nil }
            return LightRow(id: key, sessions: members, alias: options.names[key],
                            conversationOrder: options.conversationOrder[key] ?? [])
        }
    }

    /// The person's order and nothing else: urgency never moves a row (D23).
    /// A project not yet in the order sorts after every known one, by name.
    private static func sorted(_ rows: [LightRow], options: LayoutOptions) -> [LightRow] {
        rows.sorted { lhs, rhs in
            let left = options.order.firstIndex(of: lhs.id) ?? Int.max
            let right = options.order.firstIndex(of: rhs.id) ?? Int.max
            if left != right { return left < right }
            let byName = lhs.primary.folderName.localizedStandardCompare(rhs.primary.folderName)
            if byName != .orderedSame { return byName == .orderedAscending }
            return lhs.id < rhs.id
        }
    }

    private static func summary(of sessions: [LightSession], options: LayoutOptions) -> HiddenSummary? {
        guard !sessions.isEmpty else { return nil }
        let urgent = sessions.map(\.status).min { $0.urgencyRank < $1.urgencyRank } ?? .idle
        let names = Set(sessions.map { options.names[$0.projectKey] ?? $0.folderName })
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return HiddenSummary(sessionCount: sessions.count, status: urgent, names: names)
    }
}

/// The person's order, kept as a list of project keys.
enum RowOrder {

    /// New projects go to the end, in the order they were first seen (D23).
    static func adopting(_ keys: [String], into order: [String]) -> [String] {
        var result = order
        for key in keys where !result.contains(key) { result.append(key) }
        return result
    }

    /// A drag in Edit mode: the rows at `offsets` among `visible` dropped before
    /// `destination` (SwiftUI's `onMove`). Rows off screen keep their places.
    static func moving(offsets: IndexSet, to destination: Int, in order: [String], visible: [String]) -> [String] {
        guard !offsets.isEmpty, offsets.allSatisfy(visible.indices.contains) else { return order }
        var moved = visible
        let picked = offsets.sorted().map { visible[$0] }
        let before = offsets.filter { $0 < destination }.count
        moved.removeAll { picked.contains($0) }
        moved.insert(contentsOf: picked, at: min(max(0, destination - before), moved.count))
        // The visible rows take, in their new order, the places they held in the whole order.
        let full = adopting(visible, into: order)
        let slots = full.indices.filter { visible.contains(full[$0]) }
        var result = full
        for (slot, key) in zip(slots, moved) { result[slot] = key }
        return result
    }

    /// Moves `key` one place up (`-1`) or down (`+1`) among `visible`, the rows on screen.
    static func moving(_ key: String, by offset: Int, in order: [String], visible: [String]) -> [String] {
        guard let index = visible.firstIndex(of: key) else { return order }
        let target = index + offset
        guard visible.indices.contains(target) else { return order }
        let neighbour = visible[target]
        var result = adopting(visible, into: order)
        guard let from = result.firstIndex(of: key), let to = result.firstIndex(of: neighbour) else { return order }
        result.swapAt(from, to)
        return result
    }
}
