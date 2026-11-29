import AppKit
import LampBoardCore

/// How tall the panel wants to be, its own file so that `PanelController` stays under
/// the eight hundred lines this project refuses. Measured with the functions the column
/// lays out with: two formulas once agreed right up until a project was opened, and the
/// last row was cut in half.
extension PanelController {

    /// The tallest it can be: under the menu bar's icon it hangs a little below the bar,
    /// and as tall as the screen it went past the bottom by as much.
    var ceiling: CGFloat? {
        (panel.screen ?? NSScreen.main).map { $0.visibleFrame.height - (home == .menuBar ? Self.underLamp : 0) }
    }

    static var underLamp: CGFloat { 4 }

    func wantedSize(_ rendering: ColumnRendering) -> NSSize {
        // The service rows — hidden summary, filter note — take up space as the
        // others and have to be counted, otherwise the last one ends up clipped.
        let extras = (rendering.hidden != nil ? 1 : 0) + (rendering.filteredOut > 0 ? 1 : 0)
        let restingRows = rendering.resting.map { $0.isOpen ? $0.rows : [] } ?? []
        let issue = store.issue != nil || store.awayNote != nil
        let reports = allowance.reports.filter { AllowanceLines.shown(in: $0) != nil }.count
        let bands = (samples.isOn || TrialStage.mode != nil ? 1 : 0) + (tips.current == nil ? 0 : (compact ? 1 : TipBand.lines))
        guard !compact else {
            let blocks = rendering.rows.map { narrow($0, resting: false) } + restingRows.map { narrow($0, resting: true) }
            return NSSize(width: Layout.width(compact: true), height: Layout.height(
                ofBlocks: blocks, extras: extras, showsIssue: issue, allowanceLines: reports, showsLampMaster: showsLampMaster,
                bandLines: bands, resting: (rendering.resting != nil, 0), bar: 0, empty: 0, compact: true))
        }
        let nothing = rendering.rows.isEmpty && rendering.hidden == nil && rendering.resting == nil && rendering.filteredOut == 0
        let directors = hubDirectors?() ?? []
        let groups = (rendering.rows + restingRows).map { row in
            PanelMetrics.groupHeight(
                ProjectColumn.group(row, isOpen: preferences.expandedRows.contains(row.id), directors: directors, onlyWaiting: columnOptions.onlyWaiting),
                asking: restingRows.contains { $0.id == row.id } ? [] : queue.inlineSessions, sizes: Layout.sizes)
        }
        return NSSize(width: Layout.width(compact: false), height: PanelMetrics.wideHeight(
            groups: groups, extras: extras, resting: rendering.resting != nil, showsIssue: issue, allowanceLines: reports, bandLines: bands,
            bar: Layout.barHeight(results: bar.shownResults.count, answer: bar.shownAnswer != nil),
            empty: nothing ? Layout.emptyGuidance : 0, sizes: Layout.sizes))
    }

    /// The narrow panel's blocks, as they always were: a light a project, and a dot a
    /// conversation of an opened one.
    private func narrow(_ row: ColumnRow, resting: Bool) -> CGFloat {
        let open = row.count > 1 && preferences.expandedRows.contains(row.id)
        return Layout.blockHeight(
            rowCount: row.count,
            shownConversations: open ? Layout.lines(of: row, in: preferences.expandedRows).count : 0,
            hasTail: open && Layout.tail(of: row, in: preferences.expandedRows) != nil,
            compact: true, asks: !resting && row.sessions.contains { queue.inlineSessions.contains($0.id) }, singleLine: resting)
    }

    /// A project dragged by its heading, in the panel or in the Hub: one order (D195).
    func placeBefore(_ row: ColumnRow, _ anchor: String?, _ last: String?) {
        preferences.rowOrder = RowOrder.placing(row.workspace.key, before: anchor, after: last, in: preferences.rowOrder)
        rebuildContent()
    }

    /// What the panel draws and where, for the tests (fake home only).
    func report() -> [String: Any] {
        guard let content = panel.contentView else { return [:] }
        let ceiling = self.ceiling ?? 0
        return ["drawn": Tooltip.words(under: content), "boxes": Tooltip.boxes(under: content), "width": panel.frame.width, "height": panel.frame.height,
                "ceiling": ceiling, "windowNumber": panel.windowNumber, "visible": panel.isVisible, "narrow": compact,
                "wanted": wantedSize(ColumnLayout.render(store.state.adding(samples.sessions()), options: columnOptions, now: Date())).height]
    }

    /// A click on what is drawn there with these first words, and a project carried onto
    /// another by its heading, with the events a hand makes (fake home only).
    func testClick(_ words: String, keys: [String], clicks: Int) {
        guard let view = Tooltip.anchor(under: panel.contentView, startingWith: words) else { return }
        HubTestDrop.click(view, in: panel, keys: keys, clicks: clicks)
    }

    func testMenu(_ words: String) {
        guard let view = Tooltip.anchor(under: panel.contentView, startingWith: words) else { return }
        HubTestDrop.readMenu(of: view, in: panel)
    }

    func testDrag(_ words: String, onto other: String) {
        guard let view = Tooltip.anchor(under: panel.contentView, startingWith: words),
              let target = Tooltip.anchor(under: panel.contentView, startingWith: other) else { return }
        HubTestDrop.carry(view, to: target, in: panel)
    }

    /// What the headings ask of the Hub, on the panel's actions.
    func withHeadings(_ actions: RowActions) -> RowActions {
        var actions = actions
        actions.placeBefore = { [weak self] in self?.placeBefore($0, $1, $2) }
        actions.openProject = { [weak self] row in self?.openHubProject?(row.hubRef) }
        actions.project = { [weak self] row in
            var project = self?.hubProject?(row.hubRef) ?? ProjectColumn.Project()
            if project.path.isEmpty { project.path = row.workspace.path }
            if project.host == nil { project.host = row.workspace.host }
            return project
        }
        actions.directors = { [weak self] in self?.hubDirectors?() ?? [] }
        return actions
    }
}
