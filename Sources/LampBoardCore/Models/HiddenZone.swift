import Foundation

extension ProjectColumn {

    /// The zone «Hidden» at the foot of the column, below «No session» (the person's decision,
    /// 5 December 2026): the projects the person hid, with a session or without. Closed by default,
    /// its header says only how many there are, or how many of them wait for the person. A project
    /// in it stays there whatever its agents do: only «Show», or a drag out of it, brings it back.
    public struct HiddenZone: Equatable, Sendable {
        /// The hidden projects, with a session and without.
        public let count: Int
        /// Of those, the ones where something waits for the person.
        public let waiting: Int
        /// The header's lamp (item 107): the most urgent of what waits, or «needs you» for an Inbox
        /// item; none when nothing waits. Read from what the count reads, so a count never shows
        /// without its lamp.
        public var lamp: SessionStatus? = nil

        public var isEmpty: Bool { count == 0 }

        /// «Hidden · 1 waiting», or «Hidden · 3» when nothing waits.
        public var header: String { waiting > 0 ? "Hidden · \(waiting) waiting" : "Hidden · \(count)" }
    }
}

extension ProjectColumn.List {

    /// The zone of the hidden projects.
    /// - Parameter waiting: `Workspace.key`s with something else that waits for the person (an
    ///   Inbox item that needs them): counted when the project is a hidden one.
    public func hiddenZone(waiting: Set<String> = []) -> ProjectColumn.HiddenZone {
        let rows = hiddenRows.filter { row in
            waiting.contains(row.workspace.key) || row.sessions.contains { $0.status.clearsOnFocus }
        }
        let asking = rows.count + hiddenEmpty.filter { waiting.contains($0.workspaceKey) }.count
        let asked = rows.flatMap(\.sessions).map(\.status).filter(\.clearsOnFocus)
        let lamp = asked.min { $0.urgencyRank < $1.urgencyRank } ?? (asking > 0 ? .awaiting : nil)
        return ProjectColumn.HiddenZone(count: hiddenCount, waiting: asking, lamp: lamp)
    }
}
