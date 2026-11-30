import Foundation
import LampBoardCore

/// `lampd item reply` and `lampd item list --answerable`: an agent's road to another agent's
/// request (A-I20). Who answers is the run, never what its words say.
public enum RequestReplyCommand {

    /// `item reply` and `item list --answerable` whole, the answer carried after; nil for another verb.
    public static func output(_ arguments: [String], paths: LampDPaths, scope: RunScope?, input: () -> Data) -> TeamCommand.Output? {
        guard ["item", "voce"].contains(arguments.first ?? "") else { return nil }
        let rest = Array(arguments.dropFirst(2)), desk = RequestDesk(paths: paths)
        switch arguments.dropFirst().first {
        case "list" where arguments.contains("--answerable"):
            // None outside a run: the person's hands answer as the person.
            return .init(text: answerable(desk.answerable(by: scope), state: RegistroStore(paths: paths).state()), code: 0)
        case "reply":
            switch run(rest, desk: desk, scope: scope, now: Date(), input: input) {
            case .failure(let error): return .init(text: "\(error)", code: 1)
            case .success(let words):
                // The answer goes to the agent that asked, if its session runs here.
                if let item = Options(rest).value("item") { AnswerCourier(paths: paths).run(now: Date(), only: [item]) }
                return .init(text: words, code: 0)
            }
        default: return nil
        }
    }

    public static func run(_ args: [String], desk: RequestDesk, scope: RunScope?, now: Date, input: () -> Data) -> Result<String, LampDError> {
        let o = Options(args)
        guard let item = o.value("item") else { return .failure(.invalid("item reply --item id --response <json>|-")) }
        guard let written = o.value("response"), let response = RequestCommand.json(written, input: input) else {
            return .failure(.invalid("--response is the answer's JSON, or - for the standard input"))
        }
        do {
            switch try desk.reply(item, response, by: scope, now: now) {
            case .taken(let words): return .success(words)
            case .refused(let code, let words): return .failure(.invalid("\(words) [\(code)]"))
            }
        } catch {
            return .failure(.invalid("not written: \(error)"))
        }
    }

    /// One JSON line for each: what it is, whose, and who may answer it.
    public static func answerable(_ rows: [Engine.Request], state: RegistroState) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return rows.compactMap { row -> String? in
            guard let entry = state[row.item] else { return nil }
            var fields: [String: String] = ["item": row.item, "project": row.project, "kind": row.kind.rawValue, "title": entry.item.title,
                                            "resolverPolicy": ResolverPolicy.snapshot(column: row.resolver).effective.rawValue]
            if let addressee = row.addressee { fields["addressee"] = addressee }
            if let role = entry.item.owner.role { fields["by"] = "\(row.project)/\(role)" }
            return (try? encoder.encode(fields)).map { String(decoding: $0, as: UTF8.self) }
        }.joined(separator: "\n")
    }
}
