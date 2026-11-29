import Foundation
import LampBoardCore

/// A worktree this engine made, or began to: written before git is asked.
struct Worktree: EngineRow {
    static let table = "folderWorktrees"
    static let key = ["id"]
    static let columns: [String: Engine.Column] = ["branchMade": .bool, "print": .json, "attempt": .int, "device": .int, "createdAt": .date, "updatedAt": .date]

    enum State: String, Codable, Sendable { case preparing, ready, left, gone, failed, removing, removed }

    var id: String
    /// Whose it is (`FolderPlan.task`).
    var task: String
    var project: String
    /// The project's checkout it was made from, and its repository's own directory.
    var root: String
    var repository: String
    var path: String
    var gitDir: String?
    var branch: String
    /// The branch was made with it; one there already is the person's.
    var branchMade: Bool
    /// The commit it was made at, and the word that said it.
    var base: String
    var baseRef: String?
    var print: FolderFreshness.Print
    var attempt: Int
    var device: Int?
    var state: State
    var why: String?
    /// The run it was made for.
    var run: String
    var createdAt: Date
    var updatedAt: Date

    /// What git keeps as the reason it is locked: the proof that this engine made it.
    var mark: String { "lampd \(id)" }
}

/// Where a run works.
struct FolderRun: EngineRow {
    static let table = "folderRuns"
    static let key = ["run"]
    static let columns: [String: Engine.Column] = ["spot": .json, "shares": .bool, "beside": .json, "given": .json, "prior": .json, "report": .json, "at": .date, "updatedAt": .date]

    var run: String
    var task: String
    var spot: FolderSpot
    var shares: Bool
    var worktree: String?
    /// Those that were in the same folder when it went in, to be told.
    var beside: [String]?
    var given: FolderGuard.Given?
    /// The folder the task had before, when it had one and this is another.
    var prior: FolderHints.Prior?
    /// The commit it began at.
    var head: String?
    var leftHead: String?
    var leftChanges: String?
    /// `exec`, which saw its process go, or `sweep`, which found it gone.
    var leftBy: String?
    var report: FolderReport?
    var at: Date
    var updatedAt: Date

    init(run: String, task: String, spot: FolderSpot, shares: Bool, at: Date, updatedAt: Date) {
        self.run = run
        self.task = task
        self.spot = spot
        self.shares = shares
        self.at = at
        self.updatedAt = updatedAt
    }

    var left: FolderQuiet.Left? { leftBy.map { .init(head: leftHead, changes: leftChanges, ended: $0 == FolderRun.byExec) } }
    static let byExec = "exec", bySweep = "sweep"
}

/// What a run left in its folder (E-K8).
struct FolderReport: Codable, Equatable, Sendable {
    struct Commit: Codable, Equatable, Sendable {
        var id: String
        var title: String
    }
    var branch: String?
    var commits: [Commit]
    var moreCommits: Int
    /// The branch no longer holds the commit the run began at.
    var rewritten: Bool
    var changed: [String]
    var moreChanged: Int
    /// git could not be asked, and why.
    var failed: String?
    static let shown = 100

    var isEmpty: Bool { commits.isEmpty && changed.isEmpty && failed == nil && !rewritten }
}

extension StoreTransaction {

    func folderPolicy(_ scope: String) throws -> Engine.JSON? {
        try query("SELECT policy FROM folderPolicies WHERE scope = ?", [.text(scope)]).first?["policy"]?.text
            .flatMap { try? EngineRowCodec.decoder.decode(Engine.JSON.self, from: Data($0.utf8)) }
    }

    func set(folderPolicy policy: Engine.JSON?, scope: String, by: String) throws {
        guard let policy else { try query("DELETE FROM folderPolicies WHERE scope = ?", [.text(scope)]); return }
        let text = String(decoding: try EngineRowCodec.encoder.encode(policy), as: UTF8.self)
        try query("INSERT INTO folderPolicies (scope, policy, by, at) VALUES (?, ?, ?, ?) ON CONFLICT (scope) DO UPDATE SET policy = excluded.policy, by = excluded.by, at = excluded.at",
                  [.text(scope), .text(text), .text(by), .text(EngineRowCodec.stamp(at))])
    }

    /// The worktree a task has now, whatever state it is in.
    func worktree(of task: String) throws -> Worktree? {
        try all(Worktree.self, where: "task = ? AND state IN ('preparing', 'ready', 'removing')", [.text(task)]).first
    }

    /// `state`, from the one its writer saw; false when somebody else moved it.
    @discardableResult
    func move(worktree id: String, from seen: [Worktree.State], to next: Worktree.State, why: String? = nil, change: (inout Worktree) -> Void = { _ in }) throws -> Bool {
        guard var row = try get(Worktree.self, id), seen.contains(row.state) else { return false }
        row.state = next
        row.why = why ?? row.why
        change(&row)
        row.updatedAt = at
        try update(row)
        return true
    }

    /// The last run that worked in a worktree before this one, said what it left or not;
    /// one in which nothing was ever spawned left it as it was.
    func lastIn(worktree id: String, before run: String) throws -> FolderRun? {
        for row in try all(FolderRun.self, where: "worktree = ? AND run <> ?", [.text(id), .text(run)], order: "at DESC, rowid DESC") {
            if row.left == nil, try get(Engine.Run.self, row.run)?.workStarted == false { continue }
            return row
        }
        return nil
    }

    /// The run that has a worktree, or is being given it.
    func holder(of worktree: Worktree) throws -> String? {
        try folderHolders(but: "").first { $0.0.worktree == worktree.id || ($0.0.worktree == nil && $0.0.task == worktree.task) }?.1.id
    }

    /// The runs that have a folder now, with a process that may be alive in it.
    func folderHolders(but run: String) throws -> [(FolderRun, Engine.Run)] {
        let live = try all(Engine.Run.self, where: "id <> ? AND state IN ('launching', 'launched', 'launch_unsure', 'running', 'stopping', 'settling')", [.text(run)])
        return try live.compactMap { one in
            if let row = try get(FolderRun.self, one.id) { return (row, one) }
            // One an earlier lampd launched: it is in the folder its task names. What something else runs is nobody's here to say.
            guard one.unit != TaskExecutor.externalUnit, let record = try record(one.execution) else { return nil }
            return (FolderRun(run: one.id, task: FolderPlan.task(record, item: nil), spot: WorktreeGit.spot(record.spec.folder), shares: true, at: one.createdAt, updatedAt: one.createdAt), one)
        }
    }
}
