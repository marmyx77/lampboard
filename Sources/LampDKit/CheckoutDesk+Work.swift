import Foundation
import LampBoardCore

/// The work itself: whose an item is, what it waits for, and how it follows the Registro,
/// where its words, its answers and its end are.
extension CheckoutDesk {

    struct Refused: Error, Equatable, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    /// The item's row, made from the Registro when there is none.
    static func row(_ tx: StoreTransaction, _ item: String, _ state: RegistroState, new: WorkState = .todo) throws -> Engine.Work {
        if let known = try tx.get(Engine.Work.self, item) { return known }
        guard let entry = state[item] else { throw Refused("no such item: \(item)") }
        guard entry.isOpen else { throw Refused("\(item) is closed") }
        let row = Engine.Work(item: item, project: entry.item.owner.project, state: new, at: tx.at)
        try tx.insert(row)
        try tx.fact(item, [])
        return row
    }

    /// Given to a role to do. A hold of the one it was taken from stays until that run ends.
    /// - Returns: the row, the role it was, and whether anything changed.
    @discardableResult
    static func assign(_ tx: StoreTransaction, _ item: String, to role: String, backlog: Bool = false, priority: String? = nil, by: WorkCaller,
                       state: RegistroState) throws -> (row: Engine.Work, from: String?, changed: Bool) {
        let row = try row(tx, item, state, new: backlog ? .backlog : .todo)
        guard !row.state.isOver else { throw Refused("\(item) is \(row.state.rawValue)") }
        guard !backlog || row.state == .backlog else { throw Refused("\(item) is \(row.state.rawValue) already: it is not put off") }
        if let priority, !QueueLine.priorities.contains(priority) { throw Refused("a priority is one of \(QueueLine.priorities.joined(separator: ", "))") }
        let same = row.role == role && (backlog || row.state != .backlog) && (priority == nil || priority == row.priority)
        guard !same else { return (row, row.role, false) }
        let event: WorkState.Event? = row.state == .backlog ? (backlog ? nil : .plan) : row.state == .inProgress && row.role != role ? .release : nil
        var after = row
        if let event {
            guard let won = try tx.move(Engine.Work.self, item, seen: row.state, version: row.version, event: event, by: by.name, change: {
                $0.role = role
                $0.priority = priority ?? $0.priority
            }).won else { throw Refused("\(item) was moved by somebody else") }
            after = won
        } else {
            guard try tx.claim(Engine.Work.self, item, column: "version", seen: .int(Int64(row.version)),
                               set: ["role": .text(role), "priority": .text(priority ?? row.priority)], by: by.name),
                  let won = try tx.get(Engine.Work.self, item) else { throw Refused("\(item) was moved by somebody else") }
            after = won
        }
        if row.role != role {
            let n = (try tx.fact(item)["assignment"]?.int ?? 0) + 1
            try tx.fact(item, [("assignment", .int(Int64(n))), ("assignedBy", .text(by.name))])
            if let before = row.role { try takeFrom(tx, item, role: before, project: row.project) }
        }
        return (after, row.role, true)
    }

    /// What it waits for, as a whole: these and no others. Within one project, and never
    /// in a ring.
    static func depends(_ tx: StoreTransaction, _ item: String, on others: [String], by: WorkCaller, state: RegistroState) throws {
        let row = try row(tx, item, state)
        let wanted = Set(others.filter { !$0.isEmpty })
        guard !wanted.contains(item) else { throw Refused("\(item) cannot wait for itself") }
        let before = Set(try tx.blockers(of: item))
        for other in wanted.subtracting(before).sorted() {
            let there = try Self.row(tx, other, state)
            guard there.project == row.project else { throw Refused("\(other) is of another project: work waits for work of its own") }
            guard try !tx.reaches(other, item, kind: "blocked_by") else { throw Refused("\(other) waits for \(item) already: a ring") }
        }
        guard wanted != before else { return }
        for gone in before.subtracting(wanted) { try tx.query("DELETE FROM workLinks WHERE item = ? AND kind = 'blocked_by' AND other = ?", [.text(item), .text(gone)]) }
        for new in wanted.subtracting(before) { try tx.link(item, "blocked_by", new, by: by.name) }
        try tx.fact(item, [("blockersEditedAt", .text(EngineRowCodec.stamp(tx.at)))])
    }

    /// Part of another, or of none.
    static func part(_ tx: StoreTransaction, _ item: String, of parent: String?, by: WorkCaller, state: RegistroState) throws {
        let row = try row(tx, item, state)
        if let parent {
            guard parent != item else { throw Refused("\(item) cannot be part of itself") }
            guard try Self.row(tx, parent, state).project == row.project else { throw Refused("\(parent) is of another project") }
            guard try !tx.reaches(parent, item, kind: "child_of") else { throw Refused("\(parent) is part of \(item) already: a ring") }
        }
        try tx.query("DELETE FROM workLinks WHERE item = ? AND kind = 'child_of'", [.text(item)])
        if let parent { try tx.link(item, "child_of", parent, by: by.name) }
    }

    /// Said to wait: by its own run, with the hold gone.
    static func block(_ tx: StoreTransaction, _ item: String, run: String, by: WorkCaller) throws -> Checkout.Refusal? {
        if let why = try letGo(tx, item, run: run, event: .block, by: by.name) { return why }
        try tx.fact(item, [("blockedAt", .text(EngineRowCodec.stamp(tx.at))), ("blockedBy", .text(by.name))])
        return nil
    }

    /// The rows follow the Registro: an item closed there is done here, or cancelled; one
    /// open again is to be done again. Once, whoever closed it and however.
    /// - Returns: the items that changed.
    @discardableResult
    static func follow(_ tx: StoreTransaction, _ state: RegistroState) throws -> [String] {
        var out: [String] = []
        for row in try tx.all(Engine.Work.self, order: "item") {
            guard let entry = state[row.item] else { continue }
            let event: WorkState.Event
            if entry.isOpen {
                guard row.state.isOver else { continue }
                event = .reopen
            } else {
                guard !row.state.isOver else { continue }
                // Given into its agent's conversation is out of the person's list, not done: its run's word ends it (E-R16).
                if entry.closed?.reason == .given, entry.settledAt == nil { continue }
                event = entry.closed.map({ dropped.contains($0.reason) }) == true ? .cancel : .finish
            }
            var row = row
            // For later, and done all the same.
            if row.state == .backlog, event == .finish, let begun = try tx.move(Engine.Work.self, row.item, seen: .backlog, version: row.version, event: .plan, by: "registro").won { row = begun }
            guard try tx.move(Engine.Work.self, row.item, seen: row.state, version: row.version, event: event, by: "registro").won != nil else { continue }
            if event == .finish { try done(tx, row.item) }
            out.append(row.item)
        }
        return out
    }

    /// Work finished, by whatever road (resolve, the person's approve, a review card's yes): its
    /// moment of done is written, and what waits on it reads it at the next look (E-W16, A-A18).
    static func done(_ tx: StoreTransaction, _ item: String) throws {
        try tx.fact(item, [("doneAt", .text(EngineRowCodec.stamp(tx.at)))])
    }

    /// Closed without having been done.
    private static let dropped: Set<CloseReason> = [.superseded, .notNow, .archived, .expiredHeld, .undone]
}

extension StoreTransaction {

    func link(_ item: String, _ kind: String, _ other: String, by: String) throws {
        try query("INSERT INTO workLinks (item, kind, other, by, at) VALUES (?, ?, ?, ?, ?)", [.text(item), .text(kind), .text(other), .text(by), .text(EngineRowCodec.stamp(at))])
    }

    /// Whether one leads to another by links of a kind.
    func reaches(_ from: String, _ to: String, kind: String) throws -> Bool {
        var seen: Set<String> = [], next = [from]
        while let one = next.popLast() {
            if one == to { return true }
            guard seen.insert(one).inserted else { continue }
            next += try query("SELECT other FROM workLinks WHERE item = ? AND kind = ?", [.text(one), .text(kind)]).compactMap { $0["other"]?.text }
        }
        return false
    }
}
