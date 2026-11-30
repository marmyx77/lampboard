import Foundation
import LampBoardCore

/// Looks at the worktrees this engine made, and takes one away at the person's word.
struct WorktreeKeeper {
    let paths: LampDPaths
    let store: Store
    var processes: (String) -> [Int32]? = { WorktreeGit.processes(in: $0, but: [ProcessInfo.processInfo.processIdentifier]) }

    // MARK: looking

    /// A folder as it is, against what it was when it was given.
    static func see(_ given: FolderGuard.Given) -> FolderGuard.Seen {
        guard given.path.hasPrefix("/"), let real = WorktreeGit.resolved(given.path) else { return .init(real: nil, isFolder: false) }
        guard WorktreeGit.isFolder(real) else { return .init(real: real, isFolder: false) }
        var seen = FolderGuard.Seen(real: real)
        guard given.repository != nil else { return seen }
        let git = WorktreeGit(given.path)
        do {
            seen.repository = try git.repository
            guard given.worktree, seen.repository != nil else { return seen }
            seen.top = try git.top
            seen.branch = try git.branch
            let top = given.top ?? given.real
            seen.registered = try git.worktrees().contains { FolderPath.same($0.path, top) }
        } catch { seen.failed = "\(error)" }
        return seen
    }

    /// What a folder is now, to be kept with the run it is given to.
    static func given(_ path: String, worktree row: Worktree? = nil) throws -> FolderGuard.Given {
        guard let real = WorktreeGit.resolved(path), WorktreeGit.isFolder(real) else { throw FolderRefusal(.notAFolder, "\(path) is not a folder here") }
        var out: FolderGuard.Given
        if let row {
            out = .init(path: path, real: real, repository: row.repository, worktree: true, branch: row.branch, top: WorktreeGit.real(row.path))
        } else {
            // A folder in a repository is still its, without git to ask.
            let repository = WorktreeGit.spot(path).checkout ? try WorktreeGit(path).repository : nil
            out = .init(path: path, real: real, repository: repository)
        }
        // Which folder it is, read through no link: what the spawn is to go into.
        guard let fd = FolderGate.open(real) else { throw FolderRefusal(.moved, "\(path) changed while it was looked at") }
        defer { close(fd) }
        (out.device, out.inode) = FolderGate.identity(fd)
        return out
    }

    static func given(of row: Worktree) -> FolderGuard.Given {
        .init(path: row.path, real: row.path, repository: row.repository, worktree: true, branch: row.branch, top: row.path)
    }

    func look(_ row: Worktree) -> FolderQuiet.Seen {
        var out = FolderQuiet.Seen()
        let given = Self.given(of: row)
        out.wrong = FolderGuard.check(given, Self.see(given), home: WorktreeGit.real(paths.home))
        let git = WorktreeGit(row.path)
        guard WorktreeGit.isFolder(row.path) else { return out }
        // A rebase has no branch of its own: it is said as what it is, and the branch is looked at when it ends.
        if let operation = (try? git.gitDirectory).flatMap({ $0 }).flatMap(WorktreeGit.operation(in:)) {
            out.operation = operation
            if out.wrong?.reason == .otherBranch { out.wrong = nil }
        }
        guard out.wrong == nil else { return out }
        out.processes = processes(row.path) ?? []
        do {
            out.head = try git.head
            out.changes = try git.changes().print
        } catch { out.wrong = FolderRefusal(.unknown, "\(error)") }
        return out
    }

    // MARK: what a run left

    static func report(_ path: String, from head: String?) -> (report: FolderReport, head: String?, changes: String?) {
        var out = FolderReport(branch: nil, commits: [], moreCommits: 0, rewritten: false, changed: [], moreChanged: 0, failed: nil)
        let git = WorktreeGit(path)
        do {
            out.branch = try git.branch
            let now = try git.head
            let changes = try git.changes()
            out.changed = Array(changes.paths.prefix(FolderReport.shown))
            out.moreChanged = max(0, changes.paths.count - FolderReport.shown)
            if let now, now != head {
                var range = [now]
                if let head {
                    out.rewritten = try !git.run(["merge-base", "--is-ancestor", head, now]).ok
                    range.append("^" + head)
                }
                let count = Int(try git.line(["rev-list", "--count"] + range) ?? "") ?? 0
                let said = try git.run(["log", "-z", "--no-show-signature", "--format=%H %s", "--max-count=\(FolderReport.shown)"] + range + ["--"])
                out.commits = said.out.split(separator: "\0").compactMap { line in
                    let words = line.split(separator: " ", maxSplits: 1)
                    return words.first.map { .init(id: String($0), title: words.count > 1 ? String(words[1].prefix(200)) : "") }
                }
                out.moreCommits = max(0, count - out.commits.count)
            }
            return (out, now, changes.print)
        } catch {
            out.failed = "\(error)"
            return (out, nil, nil)
        }
    }

    // MARK: taking one away

    /// Why a worktree stays, every reason at once; empty when it may go. Nothing is touched.
    /// - Parameter at: where it is now, when it was moved aside to be taken away.
    func reasonsToStay(_ row: Worktree, at: String? = nil) -> [String] {
        var out: [String] = []
        guard row.state == .ready || row.state == .left || (at != nil && row.state == .removing) else { return ["it is \(row.state.rawValue)"] }
        var row = row
        if let at { row.path = at }
        guard WorktreeGit.exists(row.path) else { return ["\(row.path) is not there: nothing to take away"] }
        if WorktreeGit.isLink(row.path) || !FolderPath.same(WorktreeGit.real(row.path), row.path) { return ["\(row.path) leads somewhere else now"] }
        if let device = row.device, WorktreeGit.device(row.path) != device { return ["\(row.path) is on another disk than it was made on"] }
        let given = Self.given(of: row)
        let seen = Self.see(given)
        if let wrong = FolderGuard.check(given, seen, home: WorktreeGit.real(paths.home)) { return [wrong.words] }
        // Moved aside, nobody is let in: who came before is the removal's own write's to see.
        if at == nil, let live = try? store.read({ try $0.holder(of: row) }) ?? nil { out.append("\(live) is working in it") }
        switch processes(row.path) {
        case nil: out.append("nobody can say which processes are in it")
        case let some?: if !some.isEmpty { out.append("process \(some.prefix(5).map(String.init).joined(separator: ", ")) is in it") }
        }
        let git = WorktreeGit(row.path)
        do {
            guard let gitDirectory = try git.gitDirectory, let was = row.gitDir, FolderPath.same(gitDirectory, was) else { return out + ["git keeps it elsewhere than when it was made"] }
            let entry = try git.worktrees().first { FolderPath.same($0.path, row.path) }
            // Unlocked by hand is the person's own word that git may take it; by another's mark, it is another's.
            if entry?.lock != row.mark { out.append("it has not the mark it was made with: somebody else has it in hand") }
            if let operation = WorktreeGit.operation(in: gitDirectory) { out.append("a \(operation) is under way in it") }
            let changes = try git.changes(ignored: true)
            if !changes.paths.isEmpty { out.append("it has \(changes.paths.count) file\(changes.paths.count == 1 ? "" : "s") git has not: \(changes.paths.prefix(5).joined(separator: ", "))") }
            out += try Self.stashes(git, branch: row.branch)
            out += try Self.onlyInReflog(git, gitDirectory: gitDirectory)
            if out.isEmpty { out += try Self.unreachable(git, repository: row.repository, since: row.createdAt) }
            out += Self.alternates(row.repository, admin: gitDirectory, worktree: row.path, since: row.createdAt)
            out += try Self.notPushed(git)
        } catch { out.append("\(error)") }
        return out
    }

    /// Commits only this worktree's HEAD remembers: a commit made on no branch, one a rebase
    /// left behind. They go with it, and the next `gc` takes them.
    // theirs: server/src/services/git-workspace-restoration.ts#unique_reflog_commits at dadbc495
    /// Commits nothing reaches, whatever a reflog says: with no reflog kept, or one expired. The
    /// repository's own, every worktree's: those written since this worktree was keep it. When it
    /// was written is the object file's change time, which the kernel sets and nobody can set back
    /// (a commit's own date is its author's word, and `touch` moves the change time to now); for one
    /// in a pack, the pack's; for one found nowhere, it keeps it. Older ones (an amend in the
    /// person's own checkout before) are no work of its.
    // theirs: server/src/services/git-workspace-expiration.ts#inspectBase (unreachable_base_objects) at dadbc495
    static func unreachable(_ git: WorktreeGit, repository: String, since made: Date) throws -> [String] {
        let said = try git.run(["fsck", "--unreachable", "--no-reflogs", "--no-progress", "--connectivity-only"], deadline: WorktreeGit.makeDeadline)
        guard said.ok else { return ["git could not say which commits nothing reaches"] }
        let commits = said.out.split(separator: "\n").compactMap { line -> String? in
            let words = line.split(separator: " ")
            return words.count == 3 && words[0] == "unreachable" && words[1] == "commit" ? String(words[2]) : nil
        }
        guard !commits.isEmpty else { return [] }
        guard commits.count <= 2_000 else { return ["\(commits.count) commits are reachable from nothing: too many to say none is its work"] }
        let since = made.timeIntervalSince1970.rounded(.down)
        let packs = ((try? FileManager.default.contentsOfDirectory(atPath: repository + "/objects/pack")) ?? []).filter { $0.hasSuffix(".pack") }
        let newestPack = packs.compactMap { WorktreeGit.changed(repository + "/objects/pack/" + $0) }.max()
        let mine = commits.first { id in
            let loose = repository + "/objects/" + id.prefix(2) + "/" + id.dropFirst(2)
            if let at = WorktreeGit.changed(loose) { return at >= since }
            // In a pack, or in none: the newest pack's time, or kept.
            return newestPack.map { $0 >= since } ?? true
        }
        guard let first = mine else { return [] }
        return ["commit \(first.prefix(10)) is reachable from no branch, tag or remote, and was written since it was: it would be lost with it"]
    }

    /// Where else the repository keeps objects (`objects/info/alternates`, and theirs, as git reads
    /// them, five deep): fsck does not count what is there. Keeps it: an alternate inside the
    /// worktree or its own folder of git's, an alternates file changed since it was made, one git
    /// would read in quotes, and an object written in an alternate since. The change time, as above.
    static func alternates(_ repository: String, admin: String, worktree: String, since made: Date) -> [String] {
        let since = made.timeIntervalSince1970.rounded(.down)
        var seen: Set<String> = [], out: [String] = []
        func read(_ objects: String, depth: Int) {
            let file = objects + "/info/alternates"
            guard depth <= 5, seen.insert(WorktreeGit.real(objects)).inserted, WorktreeGit.exists(file) else { return }
            if (WorktreeGit.changed(file) ?? .infinity) >= since { out.append("\(file) was changed since it was made"); return }
            guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { out.append("\(file) cannot be read"); return }
            for raw in text.split(separator: "\n").map(String.init) where !raw.isEmpty && !raw.hasPrefix("#") {
                if raw.hasPrefix("\"") { out.append("\(file) names a folder in quotes"); continue }
                let path = WorktreeGit.real(raw.hasPrefix("/") ? raw : objects + "/" + raw)
                if FolderPath.inside(path, WorktreeGit.real(worktree)) || FolderPath.inside(path, WorktreeGit.real(admin)) {
                    out.append("the repository keeps objects in \(path), which goes with it"); continue
                }
                if let written = Self.newest(in: path, since: since) { out.append("\(written) was written in \(path) since it was made"); continue }
                read(path, depth: depth + 1)
            }
        }
        read(repository + "/objects", depth: 0)
        return out
    }

    /// The first object or pack of an objects folder written since; nil when there is none.
    private static func newest(in objects: String, since: Double) -> String? {
        let fm = FileManager.default
        for dir in ((try? fm.contentsOfDirectory(atPath: objects)) ?? []).sorted() where dir.count == 2 || dir == "pack" {
            for name in (try? fm.contentsOfDirectory(atPath: objects + "/" + dir)) ?? [] {
                let path = objects + "/" + dir + "/" + name
                if (WorktreeGit.changed(path) ?? .infinity) >= since { return dir == "pack" ? name : dir + name }
            }
        }
        return nil
    }

    static func onlyInReflog(_ git: WorktreeGit, gitDirectory: String) throws -> [String] {
        guard WorktreeGit.exists(gitDirectory + "/logs/HEAD") else { return [] }
        let said = try git.run(["log", "-g", "--no-show-signature", "--format=%H", "HEAD", "--"])
        guard said.ok else { return ["git could not read where its HEAD has been"] }
        let commits = Array(Set(said.out.split(separator: "\n").map(String.init).filter { $0.count >= 40 })).sorted()
        guard !commits.isEmpty else { return [] }
        guard commits.count <= 2_000 else { return ["its HEAD has been at \(commits.count) commits: too many to say each is kept elsewhere"] }
        let left = try git.run(["rev-list", "-n", "1"] + commits + ["--not", "--branches", "--tags", "--remotes", "--glob=refs/stash", "--"])
        guard left.ok else { return ["git could not say whether where its HEAD has been is kept elsewhere"] }
        return left.line.isEmpty ? [] : ["commit \(left.line.prefix(10)), where its HEAD has been, is on no branch, tag or remote: it would be lost with it"]
    }

    /// A stash is the repository's, whatever folder it was made in: one of this branch, or of nobody can say which, keeps it.
    static func stashes(_ git: WorktreeGit, branch: String) throws -> [String] {
        let said = try git.run(["stash", "list", "-z", "--format=%gs"])
        guard said.ok else { return ["git could not list its stashes"] }
        let mine = said.out.split(separator: "\0").filter { line in
            guard let match = line.range(of: #"^(WIP on|On|autostash:? ?on) "#, options: .regularExpression) else { return true }
            let rest = line[match.upperBound...]
            if rest.hasPrefix("(no branch)") { return true }
            guard rest.contains(": ") else { return true }
            return rest.hasPrefix(branch + ": ")
        }
        return mine.isEmpty ? [] : ["a stash may be of its work: \(mine.prefix(3).map { String($0.prefix(80)) }.joined(separator: "; "))"]
    }

    /// Every commit it is on is on a remote now: asked of the remote, not of what was known of it.
    static func notPushed(_ git: WorktreeGit) throws -> [String] {
        guard let head = try git.head else { return ["it is on no commit"] }
        let remotes = try git.run(["remote"]).out.split(separator: "\n").map(String.init)
        guard !remotes.isEmpty else { return ["its commits are on no remote: the repository has none"] }
        let programs = git.remotePrograms()
        guard programs.isEmpty else { return ["its own configuration names how a remote is asked (\(programs.prefix(3).joined(separator: ", "))): nobody asks it for you"] }
        var unasked: [String] = []
        for remote in remotes {
            let said = try git.run(["ls-remote", "--heads", "--", remote], deadline: 60)
            guard said.ok else { unasked.append(remote); continue }
            for line in said.out.split(separator: "\n") {
                guard let id = line.split(separator: "\t").first.map(String.init), id.count >= 40 else { continue }
                if id == head { return [] }
                // A tip that is not here cannot be compared; the person fetches.
                if try git.run(["cat-file", "-e", id + "^{commit}"]).ok, try git.run(["merge-base", "--is-ancestor", head, id]).ok { return [] }
            }
        }
        if !unasked.isEmpty { return ["\(unasked.joined(separator: ", ")) did not answer: nobody can say its commits are there"] }
        return ["its commit \(head.prefix(10)) is on no remote"]
    }

    enum Removed: Equatable { case removed, stays([String]) }

    /// Where a worktree is put while it is taken away: beside it, in no place a run is given.
    static func aside(_ row: Worktree) -> String { (row.path as NSString).deletingLastPathComponent + "/.lampd-removing-" + row.id }

    /// `git worktree remove`, and nothing else: never forced, never of a folder nobody wrote down.
    /// Its branch stays. No run is let in while it goes. It is looked at twice: before anything
    /// is touched, and moved aside, where no run and nothing that knows it by its name can reach
    /// it, with nobody let in. Git, unforced, refuses a change written after; an ignored file
    /// written there in that moment, by something that found the folder aside, is what is left.
    func remove(_ id: String) throws -> Removed {
        guard let row = try store.read({ try $0.get(Worktree.self, id) }) else { return .stays(["no worktree \(id)"]) }
        return try RepositoryLock.with(paths, row.repository) {
            var row = row
            if row.state == .removing {
                guard try heal(row) else { return .removed }
                row = try store.read { try $0.get(Worktree.self, id) } ?? row
            }
            let stays = reasonsToStay(row)
            guard stays.isEmpty else { return .stays(stays) }
            FolderFault.reach(.looked)
            let (ours, live) = try store.write { tx -> (Bool, String?) in
                if let live = try tx.holder(of: row) { return (false, live) }
                // The state it had is in `why`, to go back to.
                return (try tx.move(worktree: id, from: [.ready, .left], to: .removing) { $0.why = "was \(row.state.rawValue)" }, nil)
            }
            guard ours else { return .stays([live.map { "\($0) is working in it" } ?? "somebody else moved it"]) }
            FolderFault.reach(.removing)
            let git = WorktreeGit(row.root), aside = Self.aside(row)
            guard !WorktreeGit.exists(aside) else { try giveBack(row); return .stays(["\(aside) is there already"]) }
            _ = try git.run(["worktree", "unlock", "--", row.path])
            let moved = try git.run(["worktree", "move", "--", row.path, aside], deadline: WorktreeGit.makeDeadline, errors: true)
            guard moved.ok else {
                try putBack(row, from: nil)
                return .stays(["git would not move it aside: \(moved.line.prefix(300))"])
            }
            _ = try git.run(["worktree", "lock", "--reason", row.mark, "--", aside])
            FolderFault.reach(.moved)
            var removing = row
            removing.state = .removing
            let last = reasonsToStay(removing, at: aside)
            guard last.isEmpty else { try putBack(row, from: aside); return .stays(last) }
            _ = try git.run(["worktree", "unlock", "--", aside])
            FolderFault.reach(.unlocked)
            let said = try git.run(["worktree", "remove", "--", aside], deadline: WorktreeGit.makeDeadline, errors: true)
            FolderFault.reach(.removed)
            guard said.ok else {
                try putBack(row, from: aside)
                return .stays(["git would not: \(said.line.prefix(300))"])
            }
            try store.write { tx in _ = try tx.move(worktree: id, from: [.removing], to: .removed, why: "by the person") }
            return .removed
        }
    }

    /// Back where it was, marked again, and its state given back.
    private func putBack(_ row: Worktree, from aside: String?) throws {
        let git = WorktreeGit(row.root)
        if let aside, WorktreeGit.exists(aside) {
            _ = try? git.run(["worktree", "unlock", "--", aside])
            _ = try? git.run(["worktree", "move", "--", aside, row.path], deadline: WorktreeGit.makeDeadline)
        }
        _ = try? git.run(["worktree", "lock", "--reason", row.mark, "--", row.path])
        try giveBack(row)
    }

    /// One whose removal was cut short, put right: false when it is gone. Asked inside the repository's lock.
    func heal(_ row: Worktree) throws -> Bool {
        let aside = Self.aside(row)
        if !WorktreeGit.exists(row.path) && !WorktreeGit.exists(aside) {
            try store.write { tx in _ = try tx.move(worktree: row.id, from: [.removing], to: .removed, why: "by the person") }
            return false
        }
        // Moved aside and not taken: back where it was.
        try putBack(row, from: WorktreeGit.exists(row.path) ? nil : aside)
        return true
    }

    private func giveBack(_ row: Worktree) throws {
        let was: Worktree.State = row.state == .removing ? (row.why == "was left" ? .left : .ready) : row.state
        try store.write { tx in
            // Another may have become the task's own meanwhile: then this is one that was left.
            let current = try tx.worktree(of: row.task)
            _ = try tx.move(worktree: row.id, from: [.removing], to: current.map { $0.id != row.id } == true ? .left : was)
        }
    }
}
