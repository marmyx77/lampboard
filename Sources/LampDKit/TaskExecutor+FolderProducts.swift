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

    // MARK: a run's word (A-M08, red 13)

    /// A run's comment on an item, kept as its progress: the end's «did it say a word» reads it.
    // theirs: server/src/services/recovery/successful-run-handoff.ts (a run-authored comment is the run's word) at dadbc495
    public static func saidBy(paths: LampDPaths, run: String, item: String, now: Date) {
        guard Store.exists(paths) else { return }
        _ = try? Store.open(paths, now: { now }).write { tx in
            guard try tx.get(Engine.Run.self, run) != nil else { return }
            _ = try tx.note(run: run, kind: StoreTransaction.progressKind, sourceEvent: "said:\(item)", by: "exec", payload: .object(["said": .string(item)]))
        }
    }

    // MARK: what the folder held as the run began (red 12)

    static func startFile(_ paths: LampDPaths, _ run: String) -> String {
        paths.stateDirectory + "/folder-starts/" + run.replacingOccurrences(of: "/", with: "_") + ".json"
    }

    /// The folder's uncommitted paths as a run begins, each with its mark.
    static func keepStart(_ paths: LampDPaths, _ run: String, _ marks: [String: String]) {
        try? LampDPaths.makeDirectory(paths.stateDirectory + "/folder-starts")
        if let data = try? JSONEncoder().encode(marks) { try? AtomicFile.write(data, to: startFile(paths, run)) }
    }

    /// What a run changed in its folder: the paths changed now that were not there as it began, or are not
    /// what they were. A file another run left, untracked, before this one began is never this run's.
    /// With nothing kept of its start (a run begun before it was kept), what the folder says.
    static func changedSinceStart(_ paths: LampDPaths, _ run: String, folder: String, said: [String]) -> [String] {
        guard let data = FileManager.default.contents(atPath: startFile(paths, run)),
              let start = try? JSONDecoder().decode([String: String].self, from: data) else { return said }
        guard let now = try? WorktreeGit(folder).changes() else { return [] }
        return now.paths.filter { start[$0] == nil || start[$0] != now.marks[$0] }.prefix(FolderReport.shown).map { $0 }
    }

    /// The item a run carries out: its execution's, else the one its wake was about.
    private func item(of run: Engine.Run) -> String? {
        try? Store.open(paths).read { tx -> String? in
            if let item = try tx.get(Engine.Execution.self, run.execution)?.item { return item }
            return try tx.query("SELECT item FROM wakes WHERE run = ? AND item IS NOT NULL LIMIT 1", [.text(run.id)]).first?["item"]?.text
        } ?? nil
    }
}
