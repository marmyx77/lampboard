import Foundation
import LampBoardCore

/// `lampd team history|diff|restore` and `lampd role history|diff|restore` (T-L23, T-I02).
extension TeamCommand {

    /// The words of `lampd team history|diff|restore|account`, off the command line.
    public static func said(_ arguments: [String], paths: LampDPaths, environment: [String: String]) -> Output {
        func option(_ name: String) -> String? { arguments.firstIndex(of: "--" + name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } }
        func flag(_ name: String) -> Bool { arguments.contains("--" + name) }
        let verb = arguments.dropFirst().first ?? "", caller = Caller.current(environment: environment)
        if verb == "account", flag("json"), option("name") == nil { return TeamAccount.list(paths: paths) }
        if verb == "account", let project = option("project"), let name = option("use") {
            return TeamAccount.use(paths: paths, project: project, name: name, caller: caller, resume: { id in
                _ = TaskExecutor.live(paths: paths, config: LampDConfig.load(paths.configFile).config, environment: environment)?.resume(id: id, now: Date())
            }, now: Date())
        }
        if verb == "account" { return TeamAccount.set(paths: paths, name: option("name"), folder: option("folder"), forget: flag("forget"), caller: caller) }
        guard let project = option("project") else { return Output(text: "team \(verb) needs --project", code: 2) }
        if verb == "roles" { return roles(paths: paths, project: project, word: arguments.dropFirst(2).first { !$0.hasPrefix("--") && $0 != project }, by: "person", now: Date()) }
        if verb == "history" {
            guard option("before") == nil || option("before").flatMap(Int.init) != nil else { return Output(text: "--before is a change's number", code: 2) }
            return history(paths: paths, project: project, role: option("role"), path: option("path"), before: option("before").flatMap(Int.init), json: flag("json"))
        }
        guard let to = option("to").flatMap(Int.init) else { return Output(text: "team \(verb) needs --to, a change's number", code: 2) }
        if verb == "diff" {
            guard let path = option("path") else { return Output(text: "team diff needs --path", code: 2) }
            guard option("from") == nil || option("from").flatMap(Int.init) != nil else { return Output(text: "--from is a change's number", code: 2) }
            return diff(paths: paths, project: project, path: path, from: option("from").flatMap(Int.init), to: to)
        }
        guard flag("yes") else { return Output(text: "team restore changes the team's files: say --yes", code: 2) }
        return restore(paths: paths, project: project, seq: to, path: option("path"), expect: option("expect"), caller: caller, now: Date())
    }

    struct HistoryWire: Encodable {
        struct Row: Encodable {
            let seq: Int, at: Date, by: String, source: String, run: String?, restoredFrom: Int?, summary: String, done: Bool, files: [String], changes: [TeamRevision.Change], item: String?
        }
        let changes: [Row], next: Int?
    }

    /// - Parameter role: the changes of one role's files alone.
    public static func history(paths: LampDPaths, project: String, role: String? = nil, path: String? = nil, before: Int? = nil, limit: Int = 50, json: Bool) -> Output {
        guard let desk = TeamDesk(paths: paths, project: project) else { return Output(text: "\(project) has no team in teams.json", code: 2) }
        do {
            let (saves, next) = try desk.history(path: path, role: role, before: before, limit: limit)
            let rows = try saves.map { save -> HistoryWire.Row in
                let files = try desk.files(of: save.seq).map(\.path)
                return .init(seq: save.seq, at: save.at, by: save.by, source: save.source, run: save.run, restoredFrom: save.restoredFrom,
                             summary: save.state == .failed ? "Not done: " + (save.note ?? "taken back") + ". " + TeamRevision.summary(changes: save.changes, files: files, restored: save.restoredFrom != nil)
                                : TeamRevision.summary(changes: save.changes, files: files, restored: save.restoredFrom != nil), done: save.state == .saved, files: files, changes: save.changes,
                             item: save.item == TeamEdits.nothing ? nil : save.item)
            }
            if json {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                encoder.dateEncodingStrategy = .iso8601
                return Output(text: String(decoding: try encoder.encode(HistoryWire(changes: rows, next: next)), as: UTF8.self), code: 0)
            }
            guard !rows.isEmpty else { return Output(text: "nothing was changed yet", code: 3) }
            let iso = ISO8601DateFormatter()
            let lines = rows.map { "\($0.seq)  \(iso.string(from: $0.at))  \($0.by == "disk" ? "on the disk" : $0.by)\($0.run.map { " (\($0))" } ?? "")  \($0.summary)" }
            return Output(text: (lines + (next.map { ["more: --before \($0)"] } ?? [])).joined(separator: "\n"), code: 0)
        } catch { return Output(text: "\(error)", code: 2) }
    }

    public static func diff(paths: LampDPaths, project: String, path: String, from: Int?, to: Int) -> Output {
        guard let desk = TeamDesk(paths: paths, project: project) else { return Output(text: "\(project) has no team in teams.json", code: 2) }
        do {
            let (removed, added) = try desk.diff(path, from: from, to: to)
            let lines = removed.map { "- " + $0 } + added.map { "+ " + $0 }
            return Output(text: lines.isEmpty ? "the same" : lines.joined(separator: "\n"), code: 0)
        } catch { return Output(text: "\(error)", code: 2) }
    }

    // theirs: server/src/routes/agents.ts#config-revisions rollback at dadbc495
    /// The files as a change left them, as another change; a role that comes back, leaves or
    /// is another by it goes as by «Change team». The person's alone: no cap, no permission
    /// and no word of a role is put back by an agent. A cap in force is not in the files.
    public static func restore(paths: LampDPaths, project: String, seq: Int, path: String?, expect: String?, caller: Caller, now: Date) -> Output {
        if case .agent(let why) = caller { return Output(text: "putting a team's files back is the person's to ask (\(why))", code: 2) }
        guard let desk = TeamDesk(paths: paths, project: project, now: { now }) else { return Output(text: "\(project) has no team in teams.json", code: 2) }
        do {
            var (edit, left) = try desk.restoring(seq, path: path)
            let said = left.isEmpty ? "" : "\n· left as they are, not kept or not to be taken away: \(left.joined(separator: ", "))"
            guard !(edit.write.isEmpty && edit.delete.isEmpty && edit.copy.isEmpty) else { return Output(text: "nothing to put back: it is as it was" + said, code: left.isEmpty ? 0 : 3) }
            edit.expect = expect
            try desk.commit(edit, by: "person", source: "restore", restoredFrom: seq)
            let out = apply(paths: paths, folder: desk.folder, change: nil, only: .of(edit, desk), now: now)
            return out.code == 0 ? Output(text: "put back as it was after \(seq)\n" + out.text + said, code: 0) : out
        } catch let refusal as TeamDesk.Refusal {
            return Output(text: (refusal.problems.isEmpty ? [refusal.description] : refusal.problems).joined(separator: "\n"), code: refusal.stale ? 3 : 2)
        } catch let unkept as TeamLimits.Unkept { return Output(text: unkept.description, code: 2) } catch { return Output(text: "\(error)", code: 1) }
    }
}
