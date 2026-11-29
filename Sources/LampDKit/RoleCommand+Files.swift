import Foundation
import LampBoardCore

/// `lampd role chart|files|read|write|remove`.
extension RoleCommand {

    /// The team as a tree, or the managers above one role.
    public static func chart(paths: LampDPaths, project: String, role: String?, json: Bool) -> TeamCommand.Output {
        guard let folder = TeamsConfig.load(paths.teamsFile).projects[project]?.folder, let roles = TeamFolder.check(folder: folder).team?.roles else {
            return .init(text: "\(project) has no team that can be read", code: 2)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let role {
            guard roles.contains(where: { $0.slug == role }) else { return .init(text: "\(role) is not a role of \(project)", code: 2) }
            let above = RoleChain.above(role, in: roles).map(\.slug)
            if json { return .init(text: (try? encoder.encode(above)).map { String(decoding: $0, as: UTF8.self) } ?? "[]", code: 0) }
            return .init(text: above.isEmpty ? "\(role) answers to you" : ([role] + above + ["you"]).joined(separator: " → "), code: 0)
        }
        let tree = RoleChain.tree(roles)
        if json { return .init(text: (try? encoder.encode(tree)).map { String(decoding: $0, as: UTF8.self) } ?? "[]", code: 0) }
        func lines(_ nodes: [RoleChain.Node], _ depth: Int) -> [String] {
            nodes.flatMap { [String(repeating: "  ", count: depth) + $0.role + " (\($0.name))"] + lines($0.reports, depth + 1) }
        }
        return .init(text: lines(tree, 0).joined(separator: "\n"), code: 0)
    }

    /// The words a new role starts from, or which there are.
    public static func template(_ name: String?, as role: String, project: String) -> TeamCommand.Output {
        guard let name else {
            return .init(text: RoleTemplate.allCases.map { "\($0.rawValue)  \($0.title): \($0.capabilities)" }.joined(separator: "\n"), code: 0)
        }
        guard let found = RoleTemplate(rawValue: name) else { return .init(text: "template is one of \(RoleTemplate.allCases.map(\.rawValue).joined(separator: ", "))", code: 2) }
        return .init(text: found.instructions(name: role, project: project), code: 0)
    }

    /// Why the team could not be read with these words in the role's entry. A team that is
    /// wrong already is not made worse by being mended.
    static func broken(_ folder: String, role: String, _ text: String) -> String? {
        var (files, _) = TeamFolder.read(folder: folder)
        let name = (folder as NSString).lastPathComponent
        guard TeamFormat.check(files: files, folder: name).team != nil else { return nil }
        files["agents/\(role)/\(RoleBundle.entry)"] = text
        let after = TeamFormat.check(files: files, folder: name)
        return after.team == nil ? "nothing was written: " + after.problems.map(\.description).joined(separator: "; ") : nil
    }

    public enum FileAsk: Equatable { case list(json: Bool), read(String), write(String, Data), remove(String) }

    /// A role's files. Read by anybody; changed by the person (D232).
    public static func files(paths: LampDPaths, project: String, role: String, ask: FileAsk, caller: Caller) -> (output: TeamCommand.Output, data: Data?) {
        func said(_ text: String, _ code: Int32) -> (output: TeamCommand.Output, data: Data?) { (.init(text: text, code: code), nil) }
        guard let folder = TeamsConfig.load(paths.teamsFile).projects[project]?.folder else { return said("\(project) has no team in teams.json", 2) }
        guard let files = RoleFiles(folder: folder, role: role), FileManager.default.fileExists(atPath: files.root) else {
            return said("\(role) is not a role of \(project)", 2)
        }
        if case .agent(let why) = caller {
            switch ask {
            case .write, .remove: return said("a role's files are the person's to change (\(why))", 2)
            case .list, .read: break
            }
        }
        do {
            switch ask {
            case .list(let json):
                let list = try files.list()
                if json {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                    encoder.dateEncodingStrategy = .iso8601
                    return said(String(decoding: try encoder.encode(list), as: UTF8.self), 0)
                }
                let iso = ISO8601DateFormatter()
                return said(list.map { f in
                    "\(f.path)  \(f.size) bytes\(f.binary ? ", binary" : "")  \(RoleBundle.dateLabel(f) { iso.string(from: $0) })"
                }.joined(separator: "\n"), 0)
            case .read(let path): return (.init(text: "", code: 0), try files.read(path))
            case .write(let path, let data):
                guard let text = String(data: data, encoding: .utf8), !data.contains(0) else { return said("a role's file is text", 2) }
                if path == RoleBundle.entry, let why = broken(folder, role: role, text) { return said(why, 2) }
                RoleHistory(paths: paths).look(project, folder: folder, now: Date())
                try files.write(path, text)
                RoleHistory(paths: paths).look(project, folder: folder, by: CrewRevision.you, only: [role], now: Date())
                return said("\(path) written", 0)
            case .remove(let path):
                RoleHistory(paths: paths).look(project, folder: folder, now: Date())
                try files.delete(path)
                RoleHistory(paths: paths).look(project, folder: folder, by: CrewRevision.you, only: [role], now: Date())
                return said("\(path) removed", 0)
            }
        } catch let refusal as RoleFiles.Refusal { return said(refusal.description, 2) } catch { return said("\(error)", 1) }
    }
}
