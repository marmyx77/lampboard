// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/agent-instruction-working-copies.ts at dadbc495 (an edit a run made
// of its own instructions is the person's to keep, with its base said). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: a run works on the team's own files, so its edit is on the
// disk already and the person keeps it or has it put back. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// What a run changed of its team's files, asked of the person (T-I05): one item a change,
/// kept as it is or put back.
public struct TeamEdits {
    public let paths: LampDPaths
    public var now: () -> Date
    public init(paths: LampDPaths, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.now = now
    }

    static let keep = "keep", restore = "restore"
    static let via = "team files"

    /// Every registered team looked at. A team nobody has looked at yet is only taken note of.
    public static func round(paths: LampDPaths, now: Date) {
        for project in TeamsConfig.load(paths.teamsFile).projects.keys.sorted() {
            do { try TeamEdits(paths: paths, now: { now }).look(project) } catch {
                FileHandle.standardError.write(Data("lampd: \(project)'s files were not looked at: \(ProbeDiagnostic.errorName(error) ?? "?")\n".utf8))
            }
        }
        TeamEdits(paths: paths, now: { now }).settle()
        TeamRegistration(paths: paths, now: { now }).settle()
    }

    /// The change since the last look, kept; every change made while a run was going in the
    /// team's folder, whoever found it, is asked about once.
    func look(_ project: String) throws {
        guard let desk = TeamDesk(paths: paths, project: project, now: now), FileManager.default.fileExists(atPath: desk.folder) else { return }
        try desk.locked { store in
            try desk.adopt(store, desk.disk())
            let written = RegistroStore(paths: paths).state()
            let found = try store.read { try $0.all(TeamSave.self, where: "project = ? AND source = 'disk' AND state = 'saved' AND (item IS NULL OR item != ?)",
                                                    [.text(project), .text(Self.nothing)], order: "seq") }
            // Not asked yet, or named and killed before it was written; with no run going, a change
            // of what a role may do or spend is asked all the same: nobody knows whose it is.
            for save in found where save.item.map({ written[$0] == nil }) ?? true {
                if save.run != nil || Self.limits(save.changes) { try ask(store, save) } else if save.item == nil { try store.write { try $0.query("UPDATE teamSaves SET item = ? WHERE project = ? AND seq = ?", [.text(Self.nothing), .text(project), .int(Int64(save.seq))]) } }
            }
        }
    }

    /// What a role may do or spend, where it runs and on which account: the person's (D270).
    static func limits(_ changes: [TeamRevision.Change]) -> Bool {
        let fields: Set<String> = ["permissions", "tokens", "check", "agent", "runs", "host", "joined", "account", "budget", "manager", "shape"]
        return changes.contains { !fields.isDisjoint(with: $0.fields) }
    }

    /// When a team's files were last looked at; nil before the first time.
    static func lookedAt(_ paths: LampDPaths, _ project: String) -> Date? {
        guard Store.exists(paths) else { return nil }
        return (try? Store.open(paths).read { try $0.query("SELECT at FROM teamLooks WHERE project = ?", [.text(project)]).first?["at"]?.text })?.flatMap(EngineRowCodec.date)
    }

    /// In the place of an item: a change there is nothing to ask about.
    static let nothing = "-"

    /// The runs that were going at some moment since then, of the team's roles, and any other
    /// in its folder, under it or above it.
    static func runs(_ paths: LampDPaths, _ project: String, since: Date) -> [String] {
        let ledger = TaskLedger(paths: paths).snapshot()
        let home = TeamsConfig.load(paths.teamsFile).projects[project]?.folder.map(RoleGate.real)
        func inside(_ a: String, _ b: String) -> Bool { a == b || a.hasPrefix(b == "/" ? b : b + "/") }
        return ledger.all.flatMap { record -> [String] in
            guard let last = ledger.runs[record.id]?.last, last.phase.isLive || last.at >= since else { return [] }
            let place = RoleGate.real(record.spec.folder)
            guard record.team?.project == project || home.map({ inside(place, $0) || inside($0, place) }) == true else { return [] }
            return ["\(record.id)#\(last.run)"]
        }.sorted()
    }

    /// Who a run is of this team; nil for a run of another, or of none.
    static func role(of run: String, project: String, in paths: LampDPaths) -> String? {
        TaskLedger(paths: paths).snapshot().all.first { run.hasPrefix($0.id + "#") }.flatMap { $0.team?.project == project ? $0.team?.role : nil }
    }

    /// The item: what changed, by whom as far as it is known, and the two answers.
    func ask(_ store: Store, _ save: TeamSave) throws {
        let files = try store.read { try $0.all(TeamSaveFile.self, where: "project = ? AND seq = ?", [.text(save.project), .int(Int64(save.seq))], order: "path") }
        // Starter work under projects/ is work, not who a role is.
        let mine = files.filter { !$0.path.hasPrefix("projects/") }
        func name(_ item: String) throws {
            try store.write { try $0.query("UPDATE teamSaves SET item = ? WHERE project = ? AND seq = ?", [.text(item), .text(save.project), .int(Int64(save.seq))]) }
        }
        guard !mine.isEmpty else { return try name(Self.nothing) }
        let runs = (save.run ?? "").components(separatedBy: ",").map { ($0, Self.role(of: $0, project: save.project, in: paths)) }
        let roles = Set(runs.compactMap(\.1)).sorted(), others = runs.filter { $0.1 == nil }.map { "\($0.0) (a run of no role of the team)" }.sorted()
        let who = runs.isEmpty || save.run == nil ? "somebody" : roles.count == 1 && others.isEmpty ? roles[0] : roles.isEmpty && others.count == 1 ? "a run of no role of the team" : "a run of \((roles + others).joined(separator: " or "))"
        // The runs were going since the last look, but none when the files were written: nobody's run (G10).
        let byNoRun = save.run != nil && Self.noRunWent(at: Self.written(mine, folder: TeamsConfig.load(paths.teamsFile).projects[save.project]?.folder), of: runs.map(\.0), paths: paths)
        let own = !byNoRun && roles.count == 1 && others.isEmpty && mine.allSatisfy { $0.path.hasPrefix("agents/\(roles[0])/") }
        let team = TeamsConfig.load(paths.teamsFile).projects[save.project]
        let detail = mine.map(Self.lines).joined(separator: "\n\n")
        // Its name said first, and one nobody can guess: an item written under it is this one.
        let id = save.item ?? "team-files-\(save.project)-\(save.seq)-" + UUID().uuidString.prefix(8).lowercased()
        try name(id)
        var item = RegistroItem(
            id: id, kind: .question, title: byNoRun ? "The team's files changed on the disk, not by a run" : own ? "\(who) changed its own instructions" : "\(who) changed the team's files",
            detail: TeamRevision.summary(changes: save.changes, files: mine.map(\.path), restored: false) + ".\n\n" + detail,
            owner: ItemOwner(project: save.project), account: team?.account ?? "default", author: RoleProposal.maker,
            source: ItemSource(text: "\(save.project), change \(save.seq)", via: Self.via), createdAt: now(),
            options: [ItemOption(id: Self.keep, label: "Keep it"), ItemOption(id: Self.restore, label: "Put it back as it was")],
            why: "A role's words, its permissions and its cap are yours. The change is on the disk: it holds until you say.")
        item.edition = 1
        try RegistroStore(paths: paths).append(RegistroEvent(at: now(), .created(item)))
    }

    /// When the files a change names were last written, as the disk says: those still as the change left them.
    static func written(_ files: [TeamSaveFile], folder: String?) -> [Date] {
        guard let folder else { return [] }
        return files.compactMap { file in
            let path = folder + "/" + file.path
            guard file.afterSha != nil, let text = file.afterText, (try? String(contentsOfFile: path, encoding: .utf8)) == text else { return nil }
            return (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        }
    }

    /// Every file it could read was written after each of these runs had ended (G10). False when
    /// no time could be read, or a run goes on or its end is not known: then the runs since the
    /// last look are named, as before.
    static func noRunWent(at times: [Date], of runs: [String], paths: LampDPaths) -> Bool {
        guard !times.isEmpty, !runs.isEmpty, Store.exists(paths), let store = try? Store.open(paths) else { return false }
        let ends: [Date] = runs.compactMap { id in ((try? store.read({ try $0.get(Engine.Run.self, id) })) ?? nil)?.endedAt }
        guard ends.count == runs.count, let last = ends.max() else { return false }
        // Two seconds for a clock that writes a file's time coarser than a run's.
        return times.allSatisfy { $0 > last.addingTimeInterval(2) }
    }

    /// What cannot be read, in words.
    static func odd(_ file: TeamDesk.File) -> String {
        let parts = file.sha.components(separatedBy: ":")
        switch parts[0] {
        case "link": return "a link to " + file.sha.dropFirst("link:".count)
        case "deep": return "a folder too deep to be read"
        case "closed": return "a folder that cannot be read"
        case "name": return "a file whose name cannot be read"
        default: return "it cannot be read"
        }
    }

    static func lines(_ file: TeamSaveFile) -> String {
        if let odd = file.afterSha.map({ TeamDesk.File(sha: $0, text: nil, bytes: 0) }), odd.isOdd { return "\(file.path): \(Self.odd(odd))" }
        guard file.beforeText != nil || file.beforeSha == nil, file.afterText != nil || file.afterSha == nil else { return "\(file.path): not text" }
        let (removed, added) = TeamRevision.diff(file.beforeText ?? "", file.afterText ?? "")
        let shown = removed.prefix(12).map { "- " + $0 } + added.prefix(12).map { "+ " + $0 }
        let more = max(0, removed.count - 12) + max(0, added.count - 12)
        return ([file.path + (file.beforeSha == nil ? " (new)" : file.afterSha == nil ? " (removed)" : "")] + shown + (more > 0 ? ["… \(more) lines more"] : [])).joined(separator: "\n")
    }

    // MARK: the answer

    /// Every answer nobody carried out yet.
    func settle() {
        for entry in RegistroStore(paths: paths).state().all where entry.item.source.via == Self.via && entry.closed?.reason == .answered && entry.settledAt == nil {
            answered(entry.item.id)
        }
    }

    /// The answer carried out: kept, nothing more; put back, only while the files are still
    /// as the run left them. Said on the item.
    public func answered(_ id: String) {
        let registro = RegistroStore(paths: paths)
        guard let entry = registro.state()[id], entry.item.source.via == Self.via, entry.closed?.reason == .answered, entry.settledAt == nil,
              let save = (try? Store.open(paths).read({ try $0.all(TeamSave.self, where: "item = ?", [.text(id)]) }))?.first else { return }
        let at = max(now(), entry.closed?.at ?? now())
        func settled(_ words: String) { try? registro.append(RegistroEvent(at: at, .resolved(item: id, by: RoleProposal.maker, result: words))) }
        func back(_ words: String) {
            try? registro.append(RegistroEvent(at: at, .said(item: id, message: ItemMessage(id: "\(id)-\(entry.thread.count)", by: "agent", name: RoleProposal.maker, text: words, at: at), back: true)))
        }
        switch entry.answer {
        case Self.keep: settled("Kept as it is")
        case Self.restore:
            do {
                let left = try putBack(save)
                settled("Put back as it was" + (left.isEmpty ? "" : ", but for \(left.joined(separator: ", ")): take it away yourself"))
            } catch let refusal as TeamDesk.Refusal {
                back("It could not be put back: \((refusal.problems.isEmpty ? [refusal.description] : refusal.problems).joined(separator: "; ")).")
            } catch { back("It could not be put back.") }
        default:
            back("Say Keep it or Put it back: the change is still on the disk.")
        }
    }

    /// How those paths are after the changes that came since, as long as every one of them is
    /// a run's and is still asked; and the items that ask of nothing but them.
    func later(_ save: TeamSave, _ paths: [String]) throws -> (sha: [String: String?], items: [String]) {
        let state = RegistroStore(paths: self.paths).state()
        return try Store.open(self.paths).read { tx in
            var sha: [String: String?] = [:], items: [String] = [], closed: Set<String> = []
            for next in try tx.all(TeamSave.self, where: "project = ? AND seq > ? AND state = 'saved'", [.text(save.project), .int(Int64(save.seq))], order: "seq") {
                let files = try tx.all(TeamSaveFile.self, where: "project = ? AND seq = ?", [.text(next.project), .int(Int64(next.seq))], order: "path")
                let mine = files.filter { paths.contains($0.path) }
                guard !mine.isEmpty else { continue }
                let asked = next.source == "disk" && next.item.map { state[$0]?.isOpen == true } == true
                for file in mine { if asked, !closed.contains(file.path) { sha[file.path] = file.afterSha } else { closed.insert(file.path); sha[file.path] = nil } }
                if asked, mine.count == files.count, closed.isDisjoint(with: mine.map(\.path)), let item = next.item { items.append(item) }
            }
            return (sha, closed.isEmpty ? items : [])
        }
    }

    /// - Returns: what no program here can take away.
    @discardableResult
    func putBack(_ save: TeamSave) throws -> [String] {
        guard let desk = TeamDesk(paths: paths, project: save.project, now: now) else { throw TeamDesk.Refusal("\(save.project) has no team here") }
        let files = try desk.save(save.seq).files.filter { !$0.path.hasPrefix("projects/") }
        var edit = TeamDesk.Edit()
        // What runs changed of the same files since, and the person has not kept, goes with it.
        let since = try later(save, files.map(\.path))
        edit.was = Dictionary(uniqueKeysWithValues: files.map { ($0.path, since.sha[$0.path] ?? $0.afterSha) })
        for file in files {
            switch try Store.open(paths).read({ try desk.content(file.path, file.beforeSha, file.beforeText, in: $0) }) {
            case .text(let text): edit.write[file.path] = text
            case .absent: edit.delete.append(file.path)
            case .kept(let from, let was): edit.copy[file.path] = (from, was)
            case .unknown: throw TeamDesk.Refusal("the content of \(file.path) was not kept")
            }
        }
        let now = desk.disk(), left = edit.delete.filter { now[$0]?.isNameless == true }
        // A role that comes back or leaves by it goes as it goes by Change team.
        let before = desk.verdict(desk.disk()).team
        try desk.commit(edit, by: "person", source: "restore", restoredFrom: save.seq, check: { old, new in
            new.isValid || !old.isValid ? nil : .init("the team would have problems", problems: new.problems.map(\.description))
        })
        for item in since.items { try? RegistroStore(paths: paths).append(RegistroEvent(at: self.now(), .resolved(item: item, by: RoleProposal.maker, result: "Put back with the change before it"))) }
        guard let before, let after = desk.verdict(desk.disk()).team, before != after else { return left }
        _ = TeamCommand.apply(paths: paths, folder: desk.folder, change: nil, only: .of(edit, desk), now: self.now())
        return left
    }
}
