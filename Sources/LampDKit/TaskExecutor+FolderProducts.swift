import Foundation
import LampBoardCore

extension TaskExecutor {

    /// What a run of an item left in its folder is that item's products (E-K8 with E-I): each commit
    /// once, each file left changed once (the store's productsOnce: item, provider, id). A run of no
    /// item leaves none.
    func leftProducts(_ run: Engine.Run, commits: [(id: String, title: String)], changed: [String], folder: String, now: Date) {
        guard !commits.isEmpty || !changed.isEmpty, let item = item(of: run) else { return }
        let drafts = RunProducts.left(commits: commits.map { ($0.id, $0.title, DiffReader.totals(of: $0.id, in: folder)) }, changed: changed, folder: folder)
        let desk = ProductDesk(paths: paths)
        for draft in drafts { _ = try? desk.add(draft, item: item, run: run.id, now: now) }
    }

    // theirs: server/src/routes/issues.ts#resolveWorkProductCreatedByRunId at dadbc495 (a product is the run's that says so)
    /// Whether another run was open in a folder that meets this one's while it ran (A-W15, A-W11): then what
    /// the folder holds at its end is not shown to be its own, and none of it is credited to it. What its own
    /// tools said they wrote is still its (`ProductDesk.adopt`). What cannot be read is shared.
    func sharedWindow(_ run: String, spot: FolderSpot, now: Date) -> Bool {
        guard let store = try? Store.open(paths) else { return true }
        return (try? store.read { tx -> Bool in
            guard let mine = try tx.get(Engine.Run.self, run) else { return true }
            let began = mine.startedAt ?? mine.createdAt
            for other in try tx.all(FolderRun.self, where: "run <> ?", [.text(run)], order: "at, run") where other.spot.meets(spot) {
                guard let row = try tx.get(Engine.Run.self, other.run), let start = row.startedAt, start <= now else { continue }
                if row.endedAt.map({ $0 > began }) ?? !row.state.isEnded { return true }
            }
            return false
        }) ?? true
    }

    /// The item a run carries out: its execution's, else the one its wake was about.
    private func item(of run: Engine.Run) -> String? {
        try? Store.open(paths).read { tx -> String? in
            if let item = try tx.get(Engine.Execution.self, run.execution)?.item { return item }
            return try tx.query("SELECT item FROM wakes WHERE run = ? AND item IS NOT NULL LIMIT 1", [.text(run.id)]).first?["item"]?.text
        } ?? nil
    }
}
