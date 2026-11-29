import AppKit
import LampBoardCore

/// What a person decides of a project, by its folder: its name, whether it is in
/// the column, its quiet, its place. The row's menu in the panel and the project's
/// menu in the Hub change the same choices; a project with no conversation has
/// them too.
extension PanelController {

    func toggleHidden(_ key: String) {
        preferences.hiddenWorkspaces = Preferences.toggling(key, in: preferences.hiddenWorkspaces)
        rebuildContent()
    }

    func toggleMuted(_ key: String) {
        preferences.mutedWorkspaces = Preferences.toggling(key, in: preferences.mutedWorkspaces)
        rebuildContent()
    }

    func toggleCalmBlink(_ key: String) {
        preferences.calmBlinkWorkspaces = Preferences.toggling(key, in: preferences.calmBlinkWorkspaces)
        rebuildContent()
    }

    func move(project key: String, by offset: Int) {
        preferences.rowOrder = RowOrder.moving(key, by: offset, among: visibleKeys(), in: preferences.rowOrder)
        rebuildContent()
    }

    /// The projects drawn right now, top to bottom: what a drag or a "move" is
    /// relative to. The full order also holds hidden, filtered and sessionless
    /// projects, which the user cannot see and therefore cannot mean.
    ///
    /// Keys rather than paths, because the same path on two machines is two
    /// projects and moving one must not move the other. See `Workspace.key`.
    func visibleKeys() -> [String] {
        ColumnLayout.render(store.state, options: columnOptions).rows.map(\.workspace.key)
    }

    /// "Rename…" of a project: the name its row shows, by folder, and nothing else changes.
    func rename(_ workspace: Workspace, shownAs name: String) {
        guard let answer = Alerts.ask(
            title: "Rename “\(name)”",
            message: "Only what the panel shows changes. The session, its window and its "
                + "folder (\(workspace.path)) keep their names. Leave it empty to go back to the original.",
            initialValue: RowNames.name(of: workspace.key, in: preferences.rowNames) ?? "",
            placeholder: workspace.name,
            confirmTitle: "Rename"
        ) else { return }
        preferences.rowNames = RowNames.renaming(workspace.key, to: answer, in: preferences.rowNames)
        store.republish()
        rebuildContent()
    }
}
