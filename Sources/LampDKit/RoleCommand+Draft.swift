import Foundation
import LampBoardCore

/// `lampd role draft new|list|show|set|test|finish|drop` (T-L26).
extension RoleCommand {

    /// - Parameter hire: a yes carried out, and what came of it.
    public static func draft(_ verb: String, paths: LampDPaths, project: String?, id: String?, name: String?, expecting: Int?, data: () -> Data, hello: Bool, json: Bool,
                             caller: Caller, probe: () -> RoleProbe, hire: (String) -> RoleHireDesk.Hire?, now: @escaping () -> Date = Date.init) -> TeamCommand.Output {
        func said(_ text: String, _ code: Int32 = 0) -> TeamCommand.Output { .init(text: text, code: code) }
        // A role being set up is the person's, from its name to its end (D274).
        if case .agent(let why) = caller { return said("a role being set up is the person's (\(why)): propose one (lampd item new --kind role_proposal)", 2) }
        let drafts = RoleDrafts(paths: paths, now: now)
        do {
            switch verb {
            case "new":
                guard let project, let name else { return said("role draft new --project p --name n [--id x]", 2) }
                return said(try line(drafts.begin(id ?? UUID().uuidString.lowercased(), project: project, name: name), json: json))
            case "list":
                guard let project else { return said("role draft list --project p", 2) }
                let rows = try drafts.all(project).filter { $0.state == .open }
                return said(rows.isEmpty ? "nothing is being set up in \(project)" : try rows.map { try line($0, json: json) }.joined(separator: "\n"), rows.isEmpty ? 3 : 0)
            default:
                guard let id else { return said("role draft \(verb) needs --id", 2) }
                switch verb {
                case "show": return said(try line(drafts.get(id), json: true))
                case "set": return said(try line(drafts.set(id, data(), expecting: expecting), json: json))
                case "test":
                    let row = try drafts.get(id)
                    return RoleTrial.test(paths: paths, project: row.project, role: nil, data: try drafts.trial(row), hello: hello, json: json, probe: probe(), unsure: [], caller: caller)
                case "drop":
                    try drafts.drop(id)
                    return said("\(id) is dropped")
                case "finish":
                    // One at a time: two that finish it at once make one proposal and say one yes.
                    let item = try FileLock.with(paths.stateDirectory + "/role-draft.lock") {
                        let item = try drafts.finish(id)
                        guard let entry = RegistroStore(paths: paths).state()[item], RoleProposal.stage(of: entry) != .preparing else { return item }
                        var desk = ItemDesk(paths: paths)
                        desk.hire = { _ in }
                        _ = try desk.write(RegistroAction(item: item, verb: .answer, option: RoleProposal.add), device: "lampd role", now: now())
                        return item
                    }
                    guard let done = hire(item) else { return said("\(id): the yes is kept; it could not be carried out now", 3) }
                    switch done.state {
                    case .ready: return said("\(done.project)/\(done.role) is in the team, tested and ready")
                    case .failed: return said(done.reason ?? "it could not be made", 1)
                    default: return said("\(done.project)/\(done.role): \(done.state.rawValue). " + RoleGate(paths: paths).ask(done.project, done.role).words, 3)
                    }
                default: return said("role draft new|list|show|set|test|finish|drop", 2)
                }
            }
        } catch let refusal as RoleKeeper.Refusal { return said(refusal.description, 2) } catch { return said("\(error)", 1) }
    }

    static func line(_ row: RoleDrafts.Row, json: Bool) throws -> String {
        if json {
            struct Wire: Encodable { let id: String, project: String, revision: Int, state: String, draft: [String: Engine.JSON] }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return String(decoding: try encoder.encode(Wire(id: row.id, project: row.project, revision: row.revision, state: row.state.rawValue, draft: row.draft)), as: UTF8.self)
        }
        guard case .string(let name)? = row.draft["name"] else { return row.id }
        return "\(row.id)  \(name), being set up (\(row.revision))"
    }
}
