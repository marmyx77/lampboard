import Foundation

/// What a gesture on a row of the Hub's column does: the panel row's own modifiers
/// (D165), and a double click for the session one gesture away. Plain, the project
/// page (the mock's). Decided here so that the tests ask the same rule a hand meets.
public enum HubRows {

    public enum Click: String, Sendable, Equatable {
        /// The project page.
        case page
        /// Its most urgent conversation, read.
        case open
        /// ⌘: the same, as the panel's ⌘ opens it in the Hub.
        case openInHub
        /// ⌥: without marking it read.
        case peek
        /// ⇧: its folder, on this Mac.
        case folder
        /// A sample: a click only reads it (U4).
        case sample
    }

    public static func click(clicks: Int, command: Bool, option: Bool, shift: Bool, isSample: Bool, isRemote: Bool) -> Click {
        if isSample { return .sample }
        if command { return .openInHub }
        if option { return .peek }
        if shift, !isRemote { return .folder }
        return clicks > 1 ? .open : .page
    }

    /// A project's name in the column, as on its page: what the person called it, else its
    /// folder. The panel names a row of one conversation after the conversation, which
    /// the Hub lists under it.
    public static func name(_ row: ColumnRow) -> String { row.alias ?? row.workspace.name }

    /// Its second line: the conversation's, after the title of the only one there is.
    public static func line(_ row: ColumnRow, _ activity: String) -> String {
        guard row.count == 1, row.displayName != name(row) else { return activity }
        return row.displayName + (activity.isEmpty ? "" : " · " + activity)
    }

    /// How far a conversation moves in its project's stored order to take the place of
    /// another as the Hub shows them: the director is drawn first wherever it is stored.
    public static func offset(of id: String, toPlaceOf target: String, stored: [String]) -> Int? {
        guard id != target, let from = stored.firstIndex(of: id), let to = stored.firstIndex(of: target) else { return nil }
        return to - from
    }

    /// The same for «Move up» and «Move down»: past the director, whose place is not
    /// theirs. `nil` when there is nowhere to go, and for the director itself.
    public static func offset(of id: String, step: Int, stored: [String], director: String?) -> Int? {
        guard id != director else { return nil }
        let shown = stored.filter { $0 != director }
        guard let at = shown.firstIndex(of: id), shown.indices.contains(at + step) else { return nil }
        return offset(of: id, toPlaceOf: shown[at + step], stored: stored)
    }

    /// The panel's ring in the mock's place for the context: where something was read,
    /// and, dashed, on a session at work whose context was not read yet. A watched
    /// command has none.
    public static func showsRing(_ session: SessionState) -> Bool {
        session.harness != .command && (session.context != nil || session.status != .idle)
    }

    /// The projects the column leaves out, drawn in the Hub all the same: the ones the
    /// filter takes away. Hidden ones are apart: hiding them is what their line says.
    public static func leftOut(_ rendering: ColumnRendering, everything: ColumnRendering, hidden: Set<String>) -> (filtered: [ColumnRow], hidden: [ColumnRow]) {
        let drawn = Set((rendering.rows + (rendering.resting?.rows ?? [])).map(\.id))
        let missing = (everything.rows + (everything.resting?.rows ?? [])).filter { !drawn.contains($0.id) }
        return (missing.filter { !hidden.contains($0.workspace.key) }, missing.filter { hidden.contains($0.workspace.key) })
    }
}
