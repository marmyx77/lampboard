import Foundation
import LampBoardCore

/// Points where a check may stop the process. Nothing sets it outside the checks.
package enum FolderFault: String, CaseIterable, Sendable {
    case written, made, ready, left, looked, removing, moved, unlocked, removed
    nonisolated(unsafe) package static var at: ((FolderFault) -> Void)?
    @inline(__always) static func reach(_ point: FolderFault) { at?(point) }
}

/// The worktree a task works in: taken up as it left it, or made. Nothing there is
/// ever deleted, moved or cleaned; one that is not quiet is left and another is made.
/// Follows Paperclip's `server/src/services/workspace-runtime.ts` (MIT).
struct WorktreeMaker {
    let paths: LampDPaths
    let store: Store

    struct Made: Equatable {
        var row: Worktree
        /// Where in it the run works: the project's folder may be one inside its checkout.
        var path: String
        var prior: FolderHints.Prior?
        var freshness: FolderFreshness
    }

    static let attempts = 50

    // theirs: server/src/services/workspace-runtime.ts#realizeExecutionWorkspace at dadbc495
    func prepare(_ plan: FolderPlan, run: String) throws -> Made {
        let project = try Project(plan)
        return try RepositoryLock.with(paths, project.repository) {
            let (known, left) = try store.read { tx -> (Worktree?, FolderRun?) in
                let known = try tx.worktree(of: plan.task)
                return (known, try known.flatMap { try tx.lastIn(worktree: $0.id, before: run) })
            }
            guard let known else { return try make(plan, project, run: run, prior: nil, freshness: .decide(stored: nil, exists: false, next: project.print)) }
            return try takeUp(known, left: left, plan, project, run: run)
        }
    }

    // MARK: the project's side

    /// The repository it is made from, read before anything is written.
    struct Project {
        var root: String
        var repository: String
        /// The project's folder inside its checkout, empty for its top.
        var inside: String
        var base: String
        var baseRef: String?
        var pinned: String?
        var print: FolderFreshness.Print
        var git: WorktreeGit

        // theirs: server/src/services/heartbeat/workspaces.ts#assertGitWorktreeBaseWorkspaceReady at dadbc495
        init(_ plan: FolderPlan) throws {
            guard WorktreeGit.isFolder(plan.folder) else { throw FolderRefusal(.notAFolder, "\(plan.folder) is not a folder here") }
            let git = WorktreeGit(plan.folder)
            guard let repository = try git.repository else { throw FolderRefusal(.notRepository, "\(plan.folder): \(FolderRules.needsRepository)") }
            if try git.isBare { throw FolderRefusal(.bare, "\(plan.folder) is a bare repository: no checkout of it is anybody's") }
            guard let top = try git.top else { throw FolderRefusal(.notRepository, "\(plan.folder): \(FolderRules.needsRepository)") }
            let real = WorktreeGit.real(plan.folder)
            guard FolderPath.inside(real, top) else { throw FolderRefusal(.otherRepository, "git finds \(top) at \(real)") }
            let inside = FolderPath.same(real, top) ? "" : String(decoding: Array(real.utf8).dropFirst(top.utf8.count + (top == "/" ? 0 : 1)), as: UTF8.self)
            let strategy = plan.strategy ?? FolderStrategy(.worktree)
            // A project that is itself a worktree has its tasks' beside it, under the first checkout.
            let first = try git.worktrees().first?.path ?? top
            let root = WorktreeGit.isFolder(first) && WorktreeGit.exists(first + "/.git") ? first : top
            let ref = strategy.baseRef.value
            if let pinned = strategy.existingBranch {
                if let why = FolderBranch.problem(pinned) { throw FolderRefusal(.noBranch, why) }
                guard let tip = try git.branchTip(pinned) else {
                    throw FolderRefusal(.noBranch, "«\(pinned)» is set as its branch and no branch of that name is in \(root): make it first, or set another")
                }
                base = tip
            } else if let ref {
                if let why = FolderBranch.refProblem(ref) { throw FolderRefusal(.noBase, why) }
                // Never fetched: what is not here is the person's to bring.
                guard let found = try git.commit(ref) ?? git.commit("refs/remotes/origin/" + ref) else {
                    throw FolderRefusal(.noBase, "«\(ref)», which its worktree begins from, is no commit of \(root): fetch it first, or set another")
                }
                base = found
            } else {
                if let operation = try git.gitDirectory.flatMap(WorktreeGit.operation(in:)) {
                    throw FolderRefusal(.underWay, "a \(operation) is under way in \(top): its worktree would begin from half of it")
                }
                guard let head = try git.head else { throw FolderRefusal(.noBase, "\(top) has no commit yet to make a worktree from") }
                base = head
            }
            self.git = git
            self.root = root
            self.repository = repository
            self.inside = inside
            baseRef = ref
            pinned = strategy.existingBranch
            print = .init(mode: plan.mode, project: real, strategy: plan.strategy, repository: repository, base: ref, concurrency: plan.concurrency, pullRequest: plan.pullRequest)
        }

        /// Where the task's worktrees are: `.claude/worktrees` of the repository, or where the person said.
        func parent(_ strategy: FolderStrategy?) throws -> String {
            guard let said = strategy?.parent.value else {
                let parent = root + "/.claude/worktrees"
                // Inside the repository, and not through a link to somewhere else.
                for part in [root + "/.claude", parent] where WorktreeGit.isLink(part) { throw FolderRefusal(.escapes, "\(part) is a link: a worktree made there would be somewhere else") }
                return parent
            }
            guard said.hasPrefix("/") else {
                let path = URL(fileURLWithPath: root).appendingPathComponent(said).standardizedFileURL.path
                guard FolderPath.inside(path, root) else { throw FolderRefusal(.escapes, "\(said) is outside of \(root)") }
                return path
            }
            return said.hasSuffix("/") && said != "/" ? String(said.dropLast()) : said
        }
    }

    // MARK: the one it has

    func takeUp(_ known: Worktree, left: FolderRun?, _ plan: FolderPlan, _ project: Project, run: String) throws -> Made {
        if known.state == .removing {
            // Whoever was taking it away is gone: this is inside the same lock.
            let keeper = WorktreeKeeper(paths: paths, store: store)
            guard try keeper.heal(known) else { return try make(plan, project, run: run, prior: nil, freshness: .decide(stored: nil, exists: false, next: project.print)) }
            guard let back = try store.read({ try $0.worktree(of: plan.task) }), back.state != .removing else { throw FolderRefusal(.gone, "\(known.path) is being removed") }
            return try takeUp(back, left: left, plan, project, run: run)
        }
        let freshness = FolderFreshness.decide(stored: known.print, exists: true, next: project.print)
        let seen = WorktreeKeeper(paths: paths, store: store).look(known)
        let made = known.state == .preparing ? known.base : left == nil ? known.base : nil
        var answer = FolderQuiet.decide(seen, left: left?.left, made: made)
        if case .reuse = answer, !FolderFreshness.may(reuse: known.branch, pinned: project.pinned) { answer = .another("its branch is set to «\(project.pinned ?? "")»") }
        if case .reuse = answer, freshness.action == .replace { answer = .another(freshness.said ?? "its settings changed") }
        // On a branch nobody set, or of another repository: not touched, not worked in, and not passed over either.
        switch answer {
        case .refused(let why):
            if freshness.action == .replace, why.reason != .otherBranch { return try another(known, "its settings changed", plan, project, run: run, freshness) }
            throw why
        case .another(let why):
            if seen.wrong?.reason == .gone, let device = known.device, let there = Self.device(above: known.path), there != device {
                throw FolderRefusal(.gone, "\(known.path), where its work is, was on a disk that is not there")
            }
            return try another(known, why, plan, project, run: run, freshness)
        case .reuse:
            let ready = try store.write { tx -> Worktree in
                try tx.move(worktree: known.id, from: [.preparing, .ready], to: .ready) {
                    $0.print = project.print
                    $0.gitDir = $0.gitDir ?? (try? WorktreeGit(known.path).gitDirectory) ?? nil
                }
                return try tx.get(Worktree.self, known.id) ?? known
            }
            return Made(row: ready, path: try place(ready, project), prior: nil, freshness: freshness)
        }
    }

    /// The one it had is left as it is, and said; another is made.
    private func another(_ known: Worktree, _ why: String, _ plan: FolderPlan, _ project: Project, run: String, _ freshness: FolderFreshness) throws -> Made {
        let there = WorktreeGit.isFolder(known.path)
        let changes = there ? try? WorktreeGit(known.path).changes() : nil
        try store.write { tx in _ = try tx.move(worktree: known.id, from: [.preparing, .ready], to: there ? .left : .gone, why: why) }
        let paths = changes?.paths ?? []
        let prior = there ? FolderHints.Prior(path: known.path, branch: known.branch, why: why, changed: Array(paths.prefix(FolderHints.Prior.shown)),
                                              more: max(0, paths.count - FolderHints.Prior.shown)) : nil
        return try make(plan, project, run: run, prior: prior, freshness: freshness.action == .reuse || freshness.action == .refresh ? .init(action: .create, changed: [], known: true) : freshness)
    }

    /// The folder in a worktree that is the project's own.
    private func place(_ row: Worktree, _ project: Project) throws -> String {
        guard !project.inside.isEmpty else { return row.path }
        let path = row.path + "/" + project.inside
        guard WorktreeGit.isFolder(path) else { throw FolderRefusal(.missing, "\(project.inside) is not in the commit its worktree begins from") }
        guard FolderPath.inside(WorktreeGit.real(path), WorktreeGit.real(row.path)) else { throw FolderRefusal(.escapes, "\(path) leads out of its worktree") }
        return path
    }

    // MARK: a new one

    private func make(_ plan: FolderPlan, _ project: Project, run: String, prior: FolderHints.Prior?, freshness: FolderFreshness) throws -> Made {
        let parent = try project.parent(plan.strategy)
        try Self.folders(parent, of: project)
        let realParent = WorktreeGit.real(parent)
        let wanted = project.pinned ?? FolderBranch.rendered(plan.strategy?.branchTemplate.value, plan.names)
        let taken = try project.git.worktrees()
        if let pinned = project.pinned, let there = taken.first(where: { $0.branch.map { FolderPath.same($0, pinned) } ?? false }) {
            // Wherever it is, somebody else put it there.
            throw FolderRefusal(.pinnedElsewhere, "«\(pinned)» is already worked on in \(there.path): let it go there, or set another branch")
        }
        var refused = FolderRefusal(.taken, "no free name is left for a worktree of «\(wanted)» in \(realParent)")
        for n in 1...Self.attempts {
            let branch = project.pinned ?? FolderBranch.attempt(wanted, n)
            let name = project.pinned.map { FolderBranch.attempt($0, n) } ?? branch
            guard let path = FolderBranch.folder(name, in: realParent), FolderPath.inside(path, realParent) else {
                throw FolderRefusal(.escapes, "«\(name)» would be outside of \(realParent)")
            }
            // Somebody's folder or somebody's branch: neither is taken over.
            if WorktreeGit.exists(path) || taken.contains(where: { FolderPath.same($0.path, path) }) { continue }
            // Written down for another that was there: it may come back.
            if try !store.read({ try $0.all(Worktree.self, where: "path = ? AND state IN ('preparing', 'ready', 'left', 'removing')", [.text(path)]) }).isEmpty { continue }
            if project.pinned == nil {
                // Any ref of that name, and any it would be inside of or around.
                if try project.git.line(["for-each-ref", "--count=1", "--format=%(refname)", "refs/heads/\(branch)"]) != nil { continue }
                if Self.around(branch).contains(where: { (try? project.git.branchTip($0)) ?? nil != nil }) { continue }
            }
            var row = Worktree(id: UUID().uuidString.lowercased(), task: plan.task, project: plan.project, root: project.root, repository: project.repository, path: path, gitDir: nil,
                               branch: branch, branchMade: project.pinned == nil, base: project.base, baseRef: project.baseRef, print: project.print, attempt: n,
                               device: WorktreeGit.device(realParent), state: .preparing, why: nil, run: run, createdAt: Date(), updatedAt: Date())
            row.createdAt = try store.write { tx -> Date in
                row.createdAt = tx.at
                row.updatedAt = tx.at
                try tx.insert(row)
                return tx.at
            }
            FolderFault.reach(.written)
            switch try add(row, project) {
            case .made: break
            case .refused(let why, let again):
                try store.write { tx in _ = try tx.move(worktree: row.id, from: [.preparing], to: .failed, why: why) }
                refused = FolderRefusal(.notMade, why)
                if again { continue }
                throw refused
            }
            FolderFault.reach(.made)
            return try finish(row, project, prior: prior, freshness: freshness)
        }
        throw refused
    }

    /// Made, and looked at before anybody works in it.
    private func finish(_ row: Worktree, _ project: Project, prior: FolderHints.Prior?, freshness: FolderFreshness) throws -> Made {
        let seen = WorktreeKeeper(paths: paths, store: store).look(row)
        if let wrong = seen.wrong {
            try store.write { tx in _ = try tx.move(worktree: row.id, from: [.preparing], to: .left, why: "made, and not as it was asked: \(wrong.words)") }
            throw wrong
        }
        let ready = try store.write { tx -> Worktree in
            try tx.move(worktree: row.id, from: [.preparing], to: .ready) { $0.gitDir = (try? WorktreeGit(row.path).gitDirectory) ?? nil }
            return try tx.get(Worktree.self, row.id) ?? row
        }
        FolderFault.reach(.ready)
        return Made(row: ready, path: try place(ready, project), prior: prior, freshness: freshness)
    }

    private enum Added { case made, refused(String, again: Bool) }
    static let lockDelays: [UInt32] = [100, 250, 500, 1_000, 2_000]

    /// `git worktree add`, locked with this engine's mark: the proof it made it, and what keeps
    /// `git worktree prune` from forgetting one on a disk that is not there.
    // theirs: server/src/services/workspace-runtime.ts#executeGitCommand at dadbc495
    private func add(_ row: Worktree, _ project: Project) throws -> Added {
        let git = WorktreeGit(project.root)
        let words = ["worktree", "add", "--quiet", "--lock", "--reason", row.mark] + (row.branchMade ? ["--no-track", "-b", row.branch, "--", row.path, row.base] : ["--", row.path, row.branch])
        for n in 0...Self.lockDelays.count {
            let said = try git.run(words, deadline: WorktreeGit.makeDeadline, errors: true)
            if said.ok { return .made }
            let why = "git made no worktree at \(row.path): \(String(said.line.prefix(300)))"
            // git's own file of settings is somebody else's for a moment; a branch half made is left, and said.
            let busy = said.out.range(of: #"could not lock config file|cannot lock ref|Unable to create '.*\.lock'"#, options: .regularExpression) != nil
            if busy, n < Self.lockDelays.count, !WorktreeGit.exists(row.path), !row.branchMade || (try? git.branchTip(row.branch)) ?? nil == nil {
                usleep(Self.lockDelays[n] * 1000)
                continue
            }
            return .refused(why, again: busy || said.out.contains("already exists") || said.out.contains("already checked out") || said.out.contains("already used"))
        }
        return .refused("git made no worktree at \(row.path)", again: false)
    }

    private static func device(above path: String) -> Int? {
        var at = path
        while at != "/" && !at.isEmpty {
            if let device = WorktreeGit.device(at) { return device }
            at = (at as NSString).deletingLastPathComponent
        }
        return WorktreeGit.device("/")
    }

    /// The branches a name is inside of: git keeps one or the other.
    static func around(_ branch: String) -> [String] {
        let parts = branch.split(separator: "/")
        return (1..<max(1, parts.count)).map { parts.prefix($0).joined(separator: "/") }
    }

    /// Made inside the repository alone: elsewhere the person made it, and one that is
    /// not there is a disk that is not there.
    private static func folders(_ path: String, of project: Project) throws {
        if WorktreeGit.isFolder(path) { return }
        guard FolderPath.inside(path, project.root) else { throw FolderRefusal(.notMade, "\(path), where worktrees are to be made, is not there: make it, or bring its disk back") }
        do { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) } catch {
            throw FolderRefusal(.notMade, "\(path), where worktrees are to be made, cannot be made: \(error.localizedDescription)")
        }
        guard WorktreeGit.isFolder(path) else { throw FolderRefusal(.notMade, "\(path) is not a folder") }
    }
}
