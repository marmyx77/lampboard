import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Where a task is to work, as the person set it: its own settings, its project's, the machine's.
struct FolderPlan: Equatable {
    /// Whose folder it is: an item's, a role's, or the task's own.
    var task: String
    var project: String
    var folder: String
    /// Where the project's folder is, as turns are taken in it.
    var base: FolderSpot
    var mode: FolderMode
    var concurrency: FolderConcurrency
    var strategy: FolderStrategy?
    var pullRequest: Bool
    /// The words its branch is named from.
    var names: FolderBranch.Names

    var isWorktree: Bool { mode == .isolated && FolderRules.kind(strategy) == .worktree }

    /// A worktree is nobody else's: its turn is the task's own.
    var spot: FolderSpot { isWorktree ? FolderSpot(Self.mark + task, checkout: true) : base }
    private static let mark = "worktree of "

    /// The machine's own word for every project: in worktrees, or none ever.
    static let machine = "machine"
    static func scope(project: String) -> String { "project:" + project }
    static func scope(folder: String) -> String { "folder:" + folder }
    static func scope(task: String) -> String { "task:" + task }

    static func task(_ record: TaskRecord, item: String?) -> String {
        if let item { return "item:" + item }
        return record.team.map { "role:\($0.project)/\($0.role)" } ?? "task:" + record.id
    }

    /// Read in the caller's transaction: no process, only the names on disk.
    static func of(_ record: TaskRecord, teams: TeamsConfig, tx: StoreTransaction) throws -> FolderPlan {
        let execution = try tx.get(Engine.Execution.self, record.id)
        let base = WorktreeGit.spot(record.spec.folder)
        let real = WorktreeGit.real(record.spec.folder)
        // A task of no team in a project's folder is the project's.
        // A task of no team in a project's folder, or one inside it, is the project's: the nearest.
        let known = record.team?.project ?? teams.projects.compactMap { name, team in team.folder.map { (name, WorktreeGit.real($0)) } }
            .filter { FolderPath.inside(real, $0.1) && $0.1 != "/" }.max { ($0.1.utf8.count, $1.0) < ($1.1.utf8.count, $0.0) }?.0
        let machine = FolderPolicy.project(try tx.folderPolicy(Self.machine))
        let stored = FolderPolicy.project(try tx.folderPolicy(known.map(scope(project:)) ?? scope(folder: base.path)))
        let project = FolderRules.gated(FolderRules.withDefault(stored, isolateByDefault: machine?.enabled == true && machine?.mode == .isolated, hasRepository: base.checkout),
                                        worktreesOn: machine?.enabled ?? true)
        let own = FolderPolicy.task(try tx.folderPolicy(scope(task: record.id)))
        // What the machine's word turns off is off for a task too; its turns are its own all the same.
        let task = machine?.enabled == false ? own.map { FolderPolicy(concurrency: $0.concurrency, pullRequest: $0.pullRequest) } : own
        let mode = FolderRules.mode(project: project, task: task)
        return FolderPlan(task: Self.task(record, item: execution?.item), project: known ?? (base.path as NSString).lastPathComponent, folder: record.spec.folder, base: base,
                          mode: mode, concurrency: FolderRules.concurrency(project: project ?? stored, task: task), strategy: FolderRules.strategy(project: project, task: task, mode: mode),
                          pullRequest: task?.pullRequest ?? (project?.enabled == true ? project?.pullRequest : nil) ?? false,
                          names: .init(task: execution?.item ?? record.team?.role ?? record.id, title: "", project: known ?? "", role: record.team?.role ?? "",
                                       ref: (project?.strategy?.baseRef.value) ?? ""))
    }
}

/// A lock no child of this process keeps: one maker at a time in a repository, whoever asks.
enum RepositoryLock {
    static func with<T>(_ paths: LampDPaths, _ repository: String, wait: TimeInterval = 120, _ body: () throws -> T) throws -> T {
        let folder = paths.stateDirectory + "/folders"
        try LampDPaths.makeDirectory(folder)
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in repository.utf8 { hash = (hash ^ UInt64(b)) &* 0x100_0000_01b3 }
        let fd = open("\(folder)/\(String(hash, radix: 16)).lock", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw FolderRefusal(.notMade, "no lock could be made in \(folder)") }
        defer { close(fd) }
        // Counted in tries: a clock set back is no reason to wait for ever.
        var tries = Int(wait * 20)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard tries > 0 else { throw FolderRefusal(.notMade, "another task's worktree is being made in \(repository)") }
            tries -= 1
            usleep(50_000)
        }
        return try body()
    }
}
