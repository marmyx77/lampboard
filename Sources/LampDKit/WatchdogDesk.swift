// The task watchdog's service ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/task-watchdogs.ts at dadbc495 (`upsertTaskWatchdog`, `tickTaskWatchdogs`).
// MIT, Copyright (c) 2025 Paperclip AI. Changed: a watch is a word in lampd's store, set by the
// person alone; a stop is a wake of the watching role's, once for each stop, in place of a review
// issue. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A role that watches a piece of work and all its parts (A-M11, A-M12): when the whole has
/// stopped, in a way nobody looked at yet, it is woken with its mandate (A-M10), once a stop.
public struct WatchdogDesk {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    public struct Watch: Codable, Equatable, Sendable {
        public var item: String
        public var project: String
        public var role: String
        public var instructions: String?
        public var setBy: String
        /// The stop it was woken for last: the same again, or less of it, wakes nobody.
        public var reviewed: StopClassifier.Snapshot?
    }

    static let prefix = "watchdog:"

    // MARK: the person's word

    public func set(_ watch: Watch, now: Date) throws {
        let json = String(decoding: try JSONEncoder().encode(watch), as: UTF8.self)
        try Store.open(paths, now: { now }).write { try $0.set(Self.prefix + watch.item, to: json, by: watch.setBy) }
    }

    @discardableResult
    public func clear(_ item: String) throws -> Bool {
        try Store.open(paths).write { tx in
            let had = try tx.setting(Self.prefix + item) != nil
            try tx.query("DELETE FROM engineSettings WHERE name = ?", [.text(Self.prefix + item)])
            return had
        }
    }

    public func of(_ item: String) -> Watch? {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return nil }
        return ((try? store.read { try $0.setting(Self.prefix + item) }) ?? nil).flatMap { try? JSONDecoder().decode(Watch.self, from: Data($0.utf8)) }
    }

    static func all(_ tx: StoreTransaction) throws -> [Watch] {
        try tx.query("SELECT value FROM engineSettings WHERE name LIKE ? ORDER BY name", [.text(Self.prefix + "%")])
            .compactMap { $0["value"]?.text.flatMap { try? JSONDecoder().decode(Watch.self, from: Data($0.utf8)) } }
    }

    // MARK: the tick

    /// Each watch looked at: the stops nobody looked at wake their watchdog. What it came to, by item.
    @discardableResult
    func tick(now: Date, enabled: Set<String>, automatic: Bool) -> [String: StopClassifier.Verdict] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [:] }
        let state = RegistroStore(paths: paths).state()
        var out: [String: StopClassifier.Verdict] = [:]
        let watches = (try? store.read { try Self.all($0) }) ?? []
        for watch in watches where enabled.contains(watch.project) {
            guard let verdict = try? store.read({ tx in try Self.classify(tx, watch, state: state, now: now) }) else { continue }
            out[watch.item] = verdict
            guard case .stopped(let snapshot) = verdict else { continue }
            _ = try? TaskLedger(paths: paths).transact(now: now) { tx in
                let scope = WakeDesk.Scope(project: watch.project, role: watch.role)
                guard try tx.notInvokable(scope) == nil else { return }
                let words = WatchdogMandate.text(item: watch.item, title: state[watch.item]?.item.title ?? watch.item, fingerprint: snapshot.fingerprint,
                                                 leaves: snapshot.materialLeaves, instructions: watch.instructions)
                let wake = WakeDesk.make(scope, .watchdogReview, source: .automation, item: watch.item,
                                         payload: .object(["text": .string(words), "stop": .string(snapshot.fingerprint)]),
                                         by: .lampd, "watchdog", key: "watchdog:\(watch.item):\(snapshot.fingerprint)", at: tx.at)
                _ = try WakeRound.ask(tx, wake, automatic: automatic)
                var next = watch
                next.reviewed = snapshot
                try tx.set(Self.prefix + watch.item, to: String(decoding: try JSONEncoder().encode(next), as: UTF8.self), by: "watchdog")
            }
        }
        return out
    }

    /// The watched work and its parts, as the classifier reads them.
    static func classify(_ tx: StoreTransaction, _ watch: Watch, state: RegistroState, now: Date) throws -> StopClassifier.Verdict {
        let rows = try tx.all(Engine.Work.self, where: "project = ?", [.text(watch.project)], order: "item")
        var parent: [String: String] = [:]
        for link in try tx.query("SELECT item, other FROM workLinks WHERE kind = 'child_of'") {
            if let item = link["item"]?.text, let other = link["other"]?.text { parent[item] = other }
        }
        let watchdogs = Set(try all(tx).map(\.item))
        let tasks = rows.map { row -> StopClassifier.Task in
            let entry = state[row.item]
            let status = entry.map { $0.isOpen ? row.state.rawValue : (row.state == .cancelled ? "cancelled" : "done") } ?? row.state.rawValue
            return StopClassifier.Task(id: row.item, parent: parent[row.item], title: entry?.item.title ?? row.item, status: status, assignee: row.role,
                                       person: row.role == nil && entry?.item.owner.role == nil ? "you" : nil,
                                       isWatchdog: watchdogs.contains(row.item) && row.item != watch.item, createdAt: row.createdAt)
        }
        var input = StopClassifier.Input(project: watch.project, root: watch.item, tasks: tasks)
        // Alive: a run that has it, a wake that waits for a run, a retry that counts down.
        var live: Set<String> = []
        for row in rows {
            if let run = row.run, let held = try tx.get(Engine.Run.self, run), held.state.isLive { live.insert(row.item) }
        }
        for wake in try tx.all(Engine.Wake.self, where: "state IN ('requested', 'queued') AND item IS NOT NULL") { if let item = wake.item { live.insert(item) } }
        for run in try tx.all(Engine.Run.self, where: "state IN ('scheduled', 'queued', 'launching', 'launched', 'running')") {
            if let item = try tx.get(Engine.Execution.self, run.execution)?.item { live.insert(item) }
        }
        input.live = live.sorted()
        input.blockers = try BlockerFacts.waits(tx).map { (blocker: $0.waitsFor, blocked: $0.item) }
        // What waits on the person: an open question or step of theirs about a part.
        input.interactions = state.all.filter { $0.isOpen && [ItemKind.question, .onlyYou].contains($0.item.kind) }.flatMap { entry in
            (entry.item.related ?? []).map { StopClassifier.Wait(task: $0, id: entry.item.id) }
        }
        input.now = now
        input.reviewed = watch.reviewed
        input.reviewedFingerprint = watch.reviewed?.fingerprint
        return StopClassifier.classify(input)
    }
}

/// `lampd item watchdog --item <id> --role <role> [--instructions <words>] | --clear`: the person's.
public enum WatchdogCommand {

    public static func output(_ arguments: [String], paths: LampDPaths, now: Date = Date()) -> TeamCommand.Output? {
        guard arguments.first == "item", arguments.dropFirst().first == "watchdog" else { return nil }
        func option(_ name: String) -> String? {
            guard let i = arguments.firstIndex(of: "--" + name), i + 1 < arguments.count else { return nil }
            return arguments[i + 1]
        }
        return run(paths: paths, item: option("item"), role: option("role"), instructions: option("instructions"), clear: arguments.contains("--clear"), now: now)
    }

    public static func run(paths: LampDPaths, item: String?, role: String?, instructions: String?, clear: Bool, now: Date) -> TeamCommand.Output {
        guard let item, !item.isEmpty else { return .init(text: "item watchdog --item <id> --role <role> [--instructions <words>] | --clear", code: 2) }
        let desk = WatchdogDesk(paths: paths)
        do {
            if clear { return try desk.clear(item) ? .init(text: "\(item): nobody watches it", code: 0) : .init(text: "\(item) had no watchdog", code: 1) }
            guard let entry = RegistroStore(paths: paths).state()[item] else { return .init(text: "no such item: \(item)", code: 1) }
            let project = entry.item.owner.project
            guard let role, !role.isEmpty else { return .init(text: "--role <role>: who watches it", code: 2) }
            guard let team = TeamsConfig.load(paths.teamsFile).projects[project], team.director == role || team.roles?.contains(role) == true else {
                return .init(text: "\(project) has no role \(role)", code: 1)
            }
            if let words = instructions, words.utf8.count > 4000 { return .init(text: "--instructions is at most 4000 bytes", code: 2) }
            // A new role or new words: the stop it looked at is looked at again.
            try desk.set(.init(item: item, project: project, role: role, instructions: instructions?.trimmed.nilIfEmpty, setBy: "you", reviewed: nil), now: now)
            return .init(text: "\(item): \(role) watches it and all its parts; when the whole stops, \(role) is woken to look", code: 0)
        } catch {
            return .init(text: "not kept: \(error)", code: 1)
        }
    }

    // MARK: A-M14

    /// `lampd item bug --from <item> --title <t> [--detail <d>] [--evidence <link>]…`: a fault of the
    /// product a watchdog found, filed apart from the work it watches, with what shows it. Only the
    /// run of the role that watches the work `--from` is part of.
    // theirs: server/src/routes/issues.ts (TASK_WATCHDOG_PRODUCT_BUG_ORIGIN_KIND) at dadbc495
    /// - Parameter watching: the work the asking run's watchdog wake is about (WatchdogScope.watched);
    ///   nil when the run is no watchdog's.
    // theirs: server/src/routes/issues.ts#resolveTaskWatchdogProductBugFollowUp at dadbc495
    public static func bug(paths: LampDPaths, from: String?, title: String?, detail: String?, evidence: [String], role: TaskRecord.TeamRef?, watching: String?, now: Date) -> TeamCommand.Output {
        guard let from, let title = title?.trimmed.nilIfEmpty else { return .init(text: "item bug --from <item> --title <words> [--detail <words>] [--evidence <link>]…", code: 2) }
        guard let role, let watching else { return .init(text: "only a watchdog's run files a product bug this way", code: 1) }
        guard let store = try? Store.open(paths), let watch = (try? store.read({ tx in try watcher(tx, of: from) })) ?? nil,
              watch.project == role.project, watch.role == role.role, watch.item == watching else {
            return .init(text: "\(role.role)'s run watches no work that \(from) is part of: a product bug of yours goes with lampd item new", code: 1)
        }
        if evidence.isEmpty { return .init(text: "--evidence <link>: what shows the bug, once at least", code: 2) }
        let body = [detail?.trimmed.nilIfEmpty, "Found by \(role.role), the watchdog of \(watch.item), while looking at \(from).", "Evidence:"].compactMap { $0 }
            + evidence.map { "- " + $0 }
        let id = "bug-\(from)-\(Int(now.timeIntervalSince1970))"
        var card = RegistroItem(id: id, kind: .problem, title: title, detail: body.joined(separator: "\n"), owner: ItemOwner(project: watch.project, role: nil),
                                account: "", author: role.role, source: ItemSource(text: evidence.joined(separator: " "), via: "watchdog"), createdAt: now,
                                identityKey: RegistroInbox.watchdogBugPrefix + "\(watch.item):\(title.lowercased())")
        card.edition = 1
        card.related = [from]
        do { try RegistroStore(paths: paths).append([RegistroEvent(at: now, .created(card))]) } catch { return .init(text: "not kept: \(error)", code: 1) }
        return .init(text: "\(id): filed apart from \(watch.item), for the person", code: 0)
    }

    // MARK: E-M6

    /// `lampd item reopen --item <id> [--why <words>]` from a watchdog's run: work of the tree it watches
    /// that a role closed by mistake, open again and its role woken for it, with the watchdog's words.
    /// Only the run whose wake is the watch of that tree; another watchdog's work, or work outside it, is
    /// refused (WatchdogScope). The person's `item reopen` is untouched.
    // theirs: server/src/routes/issues.ts (a task-watchdog run's scoped grant: comment, transition, reassign inside the watched subtree) at dadbc495
    public static func reopen(paths: LampDPaths, item: String?, why: String?, run: String, role: TaskRecord.TeamRef?, watching: String, now: Date) -> TeamCommand.Output {
        guard let item else { return .init(text: "item reopen --item <id> [--why <words>]", code: 2) }
        guard let role, let store = try? Store.open(paths), let watch = (try? store.read({ tx in try watcher(tx, of: watching) })) ?? nil,
              watch.project == role.project, watch.role == role.role, watch.item == watching else {
            return .init(text: "only the watchdog's run of the work reopens it this way", code: 1)
        }
        if let refusal = WatchdogScope.refusal(["item", "reopen", "--item", item], run: run, paths: paths) { return .init(text: refusal, code: 1) }
        let registro = RegistroStore(paths: paths)
        guard let entry = registro.state()[item] else { return .init(text: "\(item) is no item here", code: 2) }
        guard !entry.isOpen else { return .init(text: "\(item) is open: nothing to reopen", code: 0) }
        let words = why?.trimmed.nilIfEmpty ?? "Reopened by \(role.role), the watchdog of \(watching): it was closed before it was done."
        let message = ItemMessage(id: "wd-\(item)-\(Int(now.timeIntervalSince1970))", by: role.role, text: words, at: now)
        do {
            try registro.append([RegistroEvent(at: now, .reopened(item: item, by: role.role)), RegistroEvent(at: now, .said(item: item, message: message, back: nil))])
            let state = registro.state()
            _ = try TaskLedger(paths: paths).transact(now: now) { tx in
                try CheckoutDesk.follow(tx, state)
                if let row = try tx.get(Engine.Work.self, item) {
                    try CheckoutDesk.wake(tx, row, by: .agent("watchdog \(role.project)/\(role.role)"), key: "watchdog-reopen:\(item):\(Int(now.timeIntervalSince1970))", automatic: true)
                }
            }
        } catch { return .init(text: "not kept: \(error)", code: 1) }
        return .init(text: "\(item): open again, its role woken, by the watchdog of \(watching)", code: 0)
    }

    /// Every `--evidence <link>` of a command line, in order: the option is repeated, one link each.
    public static func evidence(_ arguments: [String]) -> [String] {
        arguments.indices.filter { arguments[$0] == "--evidence" && $0 + 1 < arguments.count }.map { arguments[$0 + 1] }
    }

    /// The watch whose work an item is part of: itself, or up its parents.
    static func watcher(_ tx: StoreTransaction, of item: String) throws -> WatchdogDesk.Watch? {
        let watches = Dictionary(try WatchdogDesk.all(tx).map { ($0.item, $0) }, uniquingKeysWith: { a, _ in a })
        var at: String? = item, seen: Set<String> = []
        while let one = at, seen.insert(one).inserted, seen.count <= StopClassifier.maxDepth {
            if let watch = watches[one] { return watch }
            at = try tx.query("SELECT other FROM workLinks WHERE item = ? AND kind = 'child_of'", [.text(one)]).first?["other"]?.text
        }
        return nil
    }
}
