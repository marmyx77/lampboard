import Foundation
import LampBoardCore

/// `lampd folder …`: where tasks work, as the person sets it, and the worktrees made for them.
public enum FolderCommand {

    public static let usage = "lampd folder set|list|show|check|remove"

    public static func main(_ arguments: [String], paths: LampDPaths, environment: [String: String]) -> Int32 {
        let output = run(arguments, paths: paths, caller: .current(environment: environment), now: Date())
        if output.code == 0 || output.code == 3 { print(output.text) } else { FileHandle.standardError.write(Data((output.text + "\n").utf8)) }
        return output.code
    }

    static func run(_ arguments: [String], paths: LampDPaths, caller: Caller, now: Date) -> TeamCommand.Output {
        func option(_ name: String) -> String? {
            arguments.firstIndex(of: "--\(name)").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        func no(_ why: String) -> TeamCommand.Output { .init(text: why + "; nothing was done", code: 2) }
        let store: Store
        do { store = try Store.open(paths, now: { now }) } catch { return .init(text: "\(error)", code: 1) }
        let json = arguments.contains("--json")
        do {
            switch arguments.dropFirst().first {
            case "set":
                if let why = PersonOnly.refusal(caller, to: "say where tasks work") { return .init(text: why, code: 2) }
                return try set(arguments, option: option, store: store, paths: paths, now: now)
            case "list": return try list(store, json: json)
            case "show":
                guard let id = option("id") else { return no("folder show needs --id") }
                return try show(id, store: store, paths: paths, json: json)
            case "check":
                guard let id = option("id") else { return no("folder check needs --id") }
                guard let row = try find(id, store) else { return .init(text: "no worktree \(id)", code: 1) }
                let stays = WorktreeKeeper(paths: paths, store: store).reasonsToStay(row)
                return stays.isEmpty ? .init(text: "\(row.path) may be taken away: lampd folder remove --id \(short(row))", code: 0)
                    : .init(text: "\(row.path) stays:\n" + stays.map { "  " + $0 }.joined(separator: "\n"), code: 3)
            case "remove":
                if let why = PersonOnly.refusal(caller, to: "take a folder away") { return .init(text: why, code: 2) }
                guard let id = option("id") else { return no("folder remove needs --id") }
                guard let row = try find(id, store) else { return .init(text: "no worktree \(id)", code: 1) }
                switch try WorktreeKeeper(paths: paths, store: store).remove(row.id) {
                case .removed: return .init(text: "\(row.path) was taken away; its branch «\(row.branch)» stays", code: 0)
                case .stays(let why): return .init(text: "\(row.path) stays:\n" + why.map { "  " + $0 }.joined(separator: "\n"), code: 3)
                }
            default: return no("usage: \(usage)")
            }
        } catch { return .init(text: "\(error)", code: 1) }
    }

    /// A worktree by its id, or the beginning of it when only one begins so.
    private static func find(_ id: String, _ store: Store) throws -> Worktree? {
        let all = try store.read { try $0.all(Worktree.self, order: "createdAt, rowid") }
        if let one = all.first(where: { $0.id == id }) { return one }
        let some = all.filter { id.count >= 4 && $0.id.hasPrefix(id) }
        return some.count == 1 ? some[0] : nil
    }

    private static func short(_ row: Worktree) -> String { String(row.id.prefix(8)) }

    // MARK: set

    private static func set(_ arguments: [String], option: (String) -> String?, store: Store, paths: LampDPaths, now: Date) throws -> TeamCommand.Output {
        func no(_ why: String) -> TeamCommand.Output { .init(text: why + "; nothing was done", code: 2) }
        let named = [option("project"), option("folder"), option("task")].compactMap { $0 }.count + (arguments.contains("--machine") ? 1 : 0)
        guard named == 1 else { return no("folder set needs one of --project, --folder, --task, --machine") }
        let teams = TeamsConfig.load(paths.teamsFile)
        let scope: String
        var isTask = false
        if let project = option("project") {
            guard teams.projects[project] != nil else { return no("\(project) is not a project of teams.json") }
            scope = FolderPlan.scope(project: project)
        } else if let folder = option("folder") {
            guard folder.hasPrefix("/"), WorktreeGit.isFolder(folder) else { return no("\(folder) is not a folder here, by its absolute path") }
            scope = FolderPlan.scope(folder: WorktreeGit.spot(folder).path)
        } else if let task = option("task") {
            guard TaskExecutor.validId(task) else { return no("\(task) is no task's id") }
            scope = FolderPlan.scope(task: task)
            isTask = true
        } else { scope = FolderPlan.machine }

        if arguments.contains("--clear") {
            try store.write { try $0.set(folderPolicy: nil, scope: scope, by: "person") }
            return .init(text: "\(scope): as it is everywhere else", code: 0)
        }
        let before = try store.read { try $0.folderPolicy(scope) }
        var policy = (isTask ? FolderPolicy.task(before) : FolderPolicy.project(before)) ?? FolderPolicy()
        if arguments.contains("--off") { guard !isTask else { return no("a task has no policy to turn off: --work shared") }; policy.enabled = false }
        else { policy.enabled = true }
        if let work = option("work") {
            switch work {
            case "shared": policy.mode = .shared; policy.strategy = nil
            case "worktree": policy.mode = .isolated; policy.strategy = policy.strategy ?? FolderStrategy(.worktree)
            default: return no("--work is shared or worktree")
            }
        }
        if let word = option("together") {
            guard let found = FolderConcurrency(rawValue: word) else { return no("--together is \(FolderConcurrency.allCases.map(\.rawValue).joined(separator: ", "))") }
            policy.concurrency = found
        }
        if let word = option("pull-request") {
            guard ["yes", "no"].contains(word) else { return no("--pull-request is yes or no") }
            policy.pullRequest = word == "yes"
        }
        func word(_ name: String) -> FolderStrategy.Word? { option(name).map { $0 == "none" ? .none : .said($0) } }
        let words = [word("base"), word("branch-template"), word("in"), option("branch").map { .said($0) }].compactMap { $0 }
        if !words.isEmpty {
            guard policy.mode == .isolated, scope != FolderPlan.machine else { return no("--base, --branch, --branch-template and --in are of a worktree: --work worktree, of a project, a folder or a task") }
            var strategy = policy.strategy ?? FolderStrategy(.worktree)
            if let base = word("base") { strategy.baseRef = base }
            if let template = word("branch-template") { strategy.branchTemplate = template }
            if let parent = word("in") { strategy.parent = parent }
            if let branch = option("branch") {
                strategy.existingBranch = branch == "none" ? nil : branch
                guard isTask || branch == "none" else { return no("--branch is one task's: two cannot work on one branch") }
            }
            policy.strategy = strategy
        }
        if let problem = policy.problem { return no(problem) }
        if scope == FolderPlan.machine, policy.pullRequest != nil || policy.concurrency != nil { return no("of the machine only --work and --off are said") }
        try store.write { try $0.set(folderPolicy: policy.json(project: !isTask), scope: scope, by: "person") }
        return .init(text: "\(scope): \(said(policy))", code: 0)
    }

    private static func said(_ policy: FolderPolicy) -> String {
        var out = [policy.enabled ? "" : "off", policy.mode.map { $0 == .isolated ? "each task in a worktree of its own" : "in the project's folder" } ?? "",
                   policy.concurrency.map { $0 == .allow ? "several at once in the project's folder" : "one at a time in the project's folder" } ?? "",
                   policy.pullRequest == true ? "its work ends in a pull request" : ""]
        if let strategy = policy.strategy {
            if let base = strategy.baseRef.value { out.append("from «\(base)»") }
            if let branch = strategy.existingBranch { out.append("on «\(branch)»") }
            if let template = strategy.branchTemplate.value { out.append("named «\(template)»") }
            if let parent = strategy.parent.value { out.append("in \(parent)") }
        }
        let words = out.filter { !$0.isEmpty }
        return words.isEmpty ? "as it is everywhere else" : words.joined(separator: ", ")
    }

    // MARK: list, show

    private static func list(_ store: Store, json: Bool) throws -> TeamCommand.Output {
        let (policies, rows, waits) = try store.read { tx in
            (try tx.query("SELECT scope FROM folderPolicies ORDER BY scope").compactMap { $0["scope"]?.text }.map { ($0, try tx.folderPolicy($0)) },
             try tx.all(Worktree.self, where: "state NOT IN ('removed', 'failed')", order: "createdAt, rowid"),
             try tx.query("SELECT w.run AS run FROM folderWaits w JOIN runs r ON r.id = w.run WHERE r.state = 'queued' ORDER BY r.queuedAt, r.id").compactMap { $0["run"]?.text })
        }
        if json {
            struct Shown: Encodable { var policies: [String: Engine.JSON]; var worktrees: [Worktree]; var waiting: [String] }
            let shown = Shown(policies: Dictionary(uniqueKeysWithValues: policies.compactMap { p in p.1.map { (p.0, $0) } }), worktrees: rows, waiting: waits)
            return .init(text: String(decoding: try EngineRowCodec.encoder.encode(shown), as: UTF8.self), code: 0)
        }
        var lines = policies.map { scope, raw in "\(scope): \(said((scope.hasPrefix("task:") ? FolderPolicy.task(raw) : FolderPolicy.project(raw)) ?? FolderPolicy()))" }
        lines += rows.map { "\(short($0))  \($0.state.rawValue)  \($0.task)  «\($0.branch)»  \($0.path)" + ($0.why.map { "  (\($0))" } ?? "") }
        lines += waits.map { "\($0) waits for its folder" }
        return .init(text: lines.isEmpty ? "every task works in its project's folder, one at a time" : lines.joined(separator: "\n"), code: 0)
    }

    /// Of a worktree, or of a run (`<task>#<n>`): where it worked, and what it left there.
    private static func show(_ id: String, store: Store, paths: LampDPaths, json: Bool) throws -> TeamCommand.Output {
        let worktree = try find(id, store)
        let rows = try store.read { tx -> [FolderRun] in
            if let worktree { return try tx.all(FolderRun.self, where: "worktree = ?", [.text(worktree.id)], order: "at, rowid") }
            return try tx.get(FolderRun.self, id).map { [$0] } ?? []
        }
        guard worktree != nil || !rows.isEmpty else { return .init(text: "no worktree and no run \(id)", code: 1) }
        if json {
            struct Shown: Encodable { var worktree: Worktree?; var runs: [FolderRun] }
            return .init(text: String(decoding: try EngineRowCodec.encoder.encode(Shown(worktree: worktree, runs: rows)), as: UTF8.self), code: 0)
        }
        var lines: [String] = []
        if let worktree {
            lines.append("\(worktree.path)  \(worktree.state.rawValue)" + (worktree.why.map { " (\($0))" } ?? ""))
            lines.append("on «\(worktree.branch)», from \(worktree.base.prefix(10))\(worktree.baseRef.map { " (\($0))" } ?? ""), for \(worktree.task)")
        }
        for row in rows {
            lines.append("\(row.run)  \(row.given?.path ?? row.spot.path)")
            guard let report = row.report else { lines.append("  it has not said what it left"); continue }
            if let failed = report.failed { lines.append("  what it left is not known: \(failed)") }
            lines += report.commits.map { "  \($0.id.prefix(10))  \($0.title)" }
            if report.moreCommits > 0 { lines.append("  and \(report.moreCommits) more commits") }
            if report.rewritten { lines.append("  its branch no longer has the commit it began at") }
            if !report.changed.isEmpty { lines.append("  not committed: \(report.changed.prefix(20).joined(separator: ", "))" + (report.changed.count + report.moreChanged > 20 ? " and \(report.changed.count + report.moreChanged - 20) more" : "")) }
            if report.isEmpty { lines.append("  nothing") }
        }
        return .init(text: lines.joined(separator: "\n"), code: 0)
    }
}
