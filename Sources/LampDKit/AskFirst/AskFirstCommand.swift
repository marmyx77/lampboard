import Foundation
import LampBoardCore

/// `lampd action`: ask-first actions (A-I30), off unless the person turns them on.
///
///   lampd action ask                 a run's call, as JSON on standard input: {"tool","argv","cwd","summary"}
///   lampd action show --id id        where one stands
///   lampd action list [--state s]
///   lampd action approve --id id [--remember]     the person's: run it, once
///   lampd action decline --id id                  the person's: it does not run
///   lampd action forget --project p --role r --tool t   the person's: «remember» taken back
public enum AskFirstCommand {

    public typealias Output = TeamCommand.Output

    static let verbs: [LampDArguments.Verb] = [
        .init(path: ["action", "ask"], usage: "action ask   (a run's call as JSON on standard input: {\"tool\",\"argv\",\"cwd\",\"summary\"})"),
        .init(path: ["action", "show"], values: ["id"], usage: "action show --id id"),
        .init(path: ["action", "list"], values: ["state"], usage: "action list [--state pending|approved|executing|executed|failed|declined|expired]"),
        .init(path: ["action", "approve"], values: ["id"], flags: ["remember"], usage: "action approve --id id [--remember]   (the person's: runs it, once)"),
        .init(path: ["action", "decline"], values: ["id"], usage: "action decline --id id   (the person's)"),
        .init(path: ["action", "forget"], values: ["project", "role", "tool"], usage: "action forget --project p --role r --tool t   (the person's)"),
    ]

    public static func run(_ arguments: [String], paths: LampDPaths, input: () -> Data, environment: [String: String]) -> Output {
        let o = Options(Array(arguments.dropFirst(2)))
        var desk = AskFirstDesk(paths: paths)
        desk.environment = environment
        do {
            switch arguments.dropFirst().first ?? "" {
            case "ask":
                guard let call = try? JSONDecoder().decode(AskFirst.Call.self, from: input()) else {
                    return Output(text: "action ask reads one call as JSON on standard input: {\"tool\",\"argv\",\"cwd\",\"summary\"}", code: 2)
                }
                switch try desk.ask(call, token: environment[RunToken.variable]) {
                case .pending(let row):
                    return Output(text: "\(row.id) pending: the person approves or declines it on its card; you are woken with what came of it. Do not run it yourself.", code: 0)
                case .ran(let row):
                    return Output(text: "\(row.id) approved: the person said yes to \(row.call.tool) for good. lampd runs it once; you are woken with what came of it. Do not run it yourself.", code: 0)
                }
            case "show":
                guard let id = o.value("id"), let row = try desk.row(id) else { return Output(text: "no such action", code: 1) }
                return Output(text: line(row), code: 0)
            case "list":
                let state = o.value("state").flatMap(AskFirst.State.init)
                let rows = try desk.list(state: state)
                return Output(text: rows.isEmpty ? "no actions" : rows.map(line).joined(separator: "\n"), code: 0)
            case "approve":
                guard let id = o.value("id") else { return Output(text: "action approve --id id", code: 2) }
                let row = try desk.approve(id, remember: o.flag("remember"))
                return Output(text: line(row), code: row.state == .executed ? 0 : 1)
            case "decline":
                guard let id = o.value("id") else { return Output(text: "action decline --id id", code: 2) }
                return Output(text: line(try desk.decline(id)), code: 0)
            case "forget":
                guard let project = o.value("project"), let role = o.value("role"), let tool = o.value("tool") else { return Output(text: "action forget --project p --role r --tool t", code: 2) }
                return Output(text: try desk.forget(project: project, role: role, tool: tool) ? "forgotten: \(tool) of \(project)/\(role) asks again" : "nothing was remembered", code: 0)
            default:
                return Output(text: "no such verb", code: 2)
            }
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    static func line(_ row: AskFirstDesk.Row) -> String {
        "\(row.id)  \(row.state.rawValue)  \(row.project)/\(row.role ?? "-")  \(row.call.tool): \(row.call.shownWords.joined(separator: " "))"
            + (row.result.map { "\n  " + $0.replacingOccurrences(of: "\n", with: "\n  ") } ?? "")
    }
}
