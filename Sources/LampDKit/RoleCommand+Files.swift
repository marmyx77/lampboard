import Foundation
import LampBoardCore

/// `lampd role chart|files|read|write|remove`.
extension RoleCommand {

    /// The team as a tree, or the managers above one role.
    public static func chart(paths: LampDPaths, project: String, role: String?, json: Bool) -> TeamCommand.Output {
        guard let team = TeamsConfig.load(paths.teamsFile).projects[project], let folder = team.folder, let all = TeamFolder.check(folder: folder).team?.roles else {
            return .init(text: "\(project) has no team that can be read", code: 2)
        }
        let roles = all.filter { team.roles?.contains($0.slug) ?? true }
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

    /// - Parameter expect: the file as it was read (`role files`), or `none` for one that was
    ///   not there.
    public enum FileAsk: Equatable { case list(json: Bool), read(String), write(String, Data, expect: String? = nil), remove(String, expect: String? = nil) }

    /// A role's files. Read by anybody; changed by the person (D232).
    public static func files(paths: LampDPaths, project: String, role: String, ask: FileAsk, caller: Caller) -> (output: TeamCommand.Output, data: Data?) {
        func said(_ text: String, _ code: Int32) -> (output: TeamCommand.Output, data: Data?) { (.init(text: text, code: code), nil) }
        guard let folder = TeamsConfig.load(paths.teamsFile).projects[project]?.folder else { return said("\(project) has no team in teams.json", 2) }
        guard let files = RoleFiles(folder: folder, role: role), FileManager.default.fileExists(atPath: files.root) else {
            return said("\(role) is not a role of \(project)", 2)
        }
        let desk = TeamDesk(paths: paths, folder: folder), home = "agents/\(role)/"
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
                let there = desk.disk()
                let key = try RoleProof.machineKey(paths)
                struct Wire: Encodable { let path: String, size: Int, updatedAt: Date?, binary: Bool, token: String?, writer: String?, run: String?, savedAt: Date? }
                let rows = try list.map { f -> Wire in
                    let save = try desk.writer(of: home + f.path)
                    return Wire(path: f.path, size: f.size, updatedAt: f.updatedAt, binary: f.binary, token: there[home + f.path].map { TeamDesk.fileToken($0, home + f.path, key) },
                                writer: save?.by, run: save?.run, savedAt: save?.at)
                }
                if json {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                    encoder.dateEncodingStrategy = .iso8601
                    return said(String(decoding: try encoder.encode(rows), as: UTF8.self), 0)
                }
                let iso = ISO8601DateFormatter()
                return said(zip(list, rows).map { f, row in
                    "\(f.path)  \(f.size) bytes\(f.binary ? ", binary" : "")  \(RoleBundle.dateLabel(f) { iso.string(from: $0) })  \(row.token ?? "")"
                }.joined(separator: "\n"), 0)
            case .read(let path): return (.init(text: "", code: 0), try files.read(path))
            case .write(let path, let data, let expect):
                guard let text = String(data: data, encoding: .utf8), !data.contains(0) else { return said("a role's file is text", 2) }
                try files.writable(path, text)
                let receipt = try save(desk, home + path, text, expect: expect, paths: paths)
                return said(receipt.changed ? "\(path) written" : "\(path) is that already", 0)
            case .remove(let path, let expect):
                try files.removable(path)
                try save(desk, home + path, nil, expect: expect, paths: paths)
                return said("\(path) removed", 0)
            }
        } catch let refusal as RoleFiles.Refusal { return said(refusal.description, 2) } catch let refusal as TeamDesk.Refusal {
            return said((refusal.problems.isEmpty ? [refusal.description] : refusal.problems.map { "nothing was written: " + $0 }).joined(separator: "; "), refusal.stale ? 3 : 2)
        } catch { return said("\(error)", 1) }
    }

    // theirs: server/src/services/agent-instruction-revisions.ts#commitInternal at dadbc495
    /// One file saved by the team's door, as it was read by who saves it: a file that is
    /// there is not written over unread.
    @discardableResult
    static func save(_ desk: TeamDesk, _ path: String, _ text: String?, expect: String?, paths: LampDPaths) throws -> TeamDesk.Receipt {
        let key = try RoleProof.machineKey(paths)
        let there = desk.disk()[path]
        // The same words again are the same file, whoever sends them.
        if let text, there?.text == text { return try desk.commit(.init(write: [path: text]), by: "person", source: "write", check: { _, _ in nil }) }
        let now = there.map { TeamDesk.fileToken($0, path, key) } ?? "none"
        guard let expect = expect ?? (there == nil ? "none" : nil) else {
            throw TeamDesk.Refusal("\(path) is there: read it, and say which one you change (--expect, from lampd role files)", stale: true)
        }
        guard expect == now else { throw TeamDesk.Refusal("\(path) changed since you read it: read it again, and save your change of it", stale: true) }
        var edit = text.map { TeamDesk.Edit(write: [path: $0]) } ?? TeamDesk.Edit(delete: [path])
        edit.base = there?.text.map { [path: $0] } ?? [:]
        // A team that is wrong already is not made worse by being mended.
        return try desk.commit(edit, by: "person", source: text == nil ? "remove" : "write", check: { old, new in
            new.isValid || !old.isValid ? nil : .init("the team would have problems", problems: new.problems.map(\.description))
        })
    }
}
