import Foundation
import LampBoardCore

/// The projects' goals, in `goals.json` beside `teams.json`: the node's own file, so
/// that a role working in its project's folder does not rewrite what it is for.
public struct GoalStore {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    var file: String { paths.configDirectory + "/goals.json" }

    static func coder() -> (JSONEncoder, JSONDecoder) {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        return (encoder, decoder)
    }

    /// Nil when the file is there and cannot be read: never taken for «no goals».
    public func load() -> [String: ProjectGoal]? {
        guard FileManager.default.fileExists(atPath: file) else { return [:] }
        guard let data = FileManager.default.contents(atPath: file) else { return nil }
        return try? Self.coder().1.decode([String: ProjectGoal].self, from: data)
    }

    public func goal(_ project: String) -> ProjectGoal? { load()?[project] }

    /// Read, changed and written under its lock.
    public func edit(_ project: String, _ edit: ProjectGoal.Edit, roles: [String]?, now: Date) throws -> ProjectGoal.Change {
        guard TeamAction.isName(project) else { return .refused(["\(project) is not a project's name"]) }
        try LampDPaths.makeDirectory(paths.configDirectory)
        return try FileLock.with(file + ".lock") {
            guard var all = load() else { throw LampDError.io("\(file) cannot be read: nothing was written") }
            let change = ProjectGoal.applying(edit, to: all[project], roles: roles, now: now)
            if case .goal(let goal) = change {
                all[project] = goal
                try AtomicFile.write(try Self.coder().0.encode(all), to: file)
            }
            return change
        }
    }
}

/// `lampd goal set|show`.
public enum GoalCommand {

    /// `lampd goal show|set`, its words checked by `LampDArguments`.
    public static func run(_ arguments: [String], paths: LampDPaths, caller: Caller, now: Date) -> TeamCommand.Output {
        func option(_ name: String) -> String? {
            arguments.firstIndex(of: "--\(name)").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        guard let project = option("project") else { return .init(text: "goal show|set needs --project", code: 2) }
        switch arguments.dropFirst().first {
        case "show": return show(paths: paths, project: project, json: arguments.contains("--json"))
        case "set":
            let status = option("status").map { ProjectGoal.Status(rawValue: $0) }
            if let status, status == nil { return .init(text: "--status is one of \(ProjectGoal.Status.allCases.map(\.rawValue).joined(separator: ", "))", code: 2) }
            let expect = option("expect").map { Int($0) }
            if let expect, expect == nil { return .init(text: "--expect is a revision's number", code: 2) }
            let edit = ProjectGoal.Edit(text: option("text"), measure: option("measure"), target: option("target"), current: option("current"),
                                        by: option("by"), status: status ?? nil, owner: option("owner"), expecting: expect ?? nil)
            return set(paths: paths, project: project, edit: edit, caller: caller, now: now)
        default: return .init(text: "goal show|set --project p", code: 2)
        }
    }

    public static func show(paths: LampDPaths, project: String, json: Bool) -> TeamCommand.Output {
        guard let all = GoalStore(paths: paths).load() else { return .init(text: "goals.json cannot be read", code: 1) }
        guard let goal = all[project] else { return .init(text: "\(project) has no goal", code: 3) }
        if json, let data = try? GoalStore.coder().0.encode(goal) { return .init(text: String(decoding: data, as: UTF8.self), code: 0) }
        return .init(text: "\(goal.status.rawValue): \(goal.line)" + (goal.owner.map { " — \($0)" } ?? "") + " (revision \(goal.revision))", code: 0)
    }

    /// The goal is the person's: an agent says where its measure stands, and no more.
    public static func set(paths: LampDPaths, project: String, edit: ProjectGoal.Edit, caller: Caller, now: Date) -> TeamCommand.Output {
        if case .agent(let why) = caller {
            let measured = ProjectGoal.Edit(current: edit.current, expecting: edit.expecting)
            guard edit == measured, edit.current != nil else {
                return .init(text: "the goal is the person's to set (\(why)): an agent may only say --current", code: 2)
            }
        }
        guard let team = TeamsConfig.load(paths.teamsFile).projects[project] else { return .init(text: "\(project) is not a project of teams.json; nothing was written", code: 2) }
        do {
            switch try GoalStore(paths: paths).edit(project, edit, roles: team.roles ?? [], now: now) {
            case .refused(let why): return .init(text: why.joined(separator: "; ") + "; nothing was written", code: 2)
            case .unchanged(let goal): return .init(text: "unchanged: \(goal.line)", code: 0)
            case .goal(let goal): return .init(text: "\(goal.status.rawValue): \(goal.line) (revision \(goal.revision))", code: 0)
            }
        } catch { return .init(text: "\(error)", code: 1) }
    }
}
