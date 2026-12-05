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
        let asking = hiddenRows.filter { row in
            waiting.contains(row.workspace.key) || row.sessions.contains { $0.status.clearsOnFocus }
        }.count + hiddenEmpty.filter { waiting.contains($0.workspaceKey) }.count
        return ProjectColumn.HiddenZone(count: hiddenCount, waiting: asking)
    }
}
