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

    /// The item a run carries out: its execution's, else the one its wake was about.
    private func item(of run: Engine.Run) -> String? {
        try? Store.open(paths).read { tx -> String? in
            if let item = try tx.get(Engine.Execution.self, run.execution)?.item { return item }
            return try tx.query("SELECT item FROM wakes WHERE run = ? AND item IS NOT NULL LIMIT 1", [.text(run.id)]).first?["item"]?.text
        } ?? nil
    }
}
