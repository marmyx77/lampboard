import Foundation
import LampBoardCore

/// `lampd work messages|edit|discard|order|now`: what the person said to a role and no run
/// has read yet (E-W23, E-X5).
extension WorkCommand {

    static func messages(_ verb: String, _ paths: LampDPaths, _ o: Options, _ caller: WorkCaller, executor: () -> TaskExecutor?, now: Date) throws -> Output {
        guard caller == .person else { throw CheckoutDesk.Refused("what the person said is theirs to change") }
        do {
            switch verb {
            case "messages", "order":
                let scope = try scope(paths, o, caller, "read what they said to a role")
                if verb == "order" {
                    try TaskLedger(paths: paths).transact(now: now) { try WakeDesk.reorder($0, scope, list(o.value("ids"))) }
                }
                guard Store.exists(paths) else { return Output(text: o.flag("json") ? "[]" : "nothing waits", code: 0) }
                let waiting = try Store.open(paths).read { try WakeDesk.messages($0, scope) }
                return Output(text: o.flag("json") ? try json(waiting) : waiting.isEmpty ? "nothing waits" : waiting.map(line).joined(separator: "\n"), code: 0)
            default: break
            }
            guard let id = o.value("id")?.trimmed.nilIfEmpty else { throw CheckoutDesk.Refused("work \(verb) needs --id") }
            switch verb {
            case "edit":
                guard let text = o.value("text"), let version = try count(o, "version") else { throw CheckoutDesk.Refused("work edit needs --text and --version, as work messages says it") }
                let wake = try TaskLedger(paths: paths).transact(now: now) { try WakeDesk.edit($0, id, text: text, version: version) }
                return Output(text: line(wake), code: 0)
            case "discard":
                let version = try count(o, "version")
                try TaskLedger(paths: paths).transact(now: now) { try WakeDesk.discard($0, id, version: version) }
                return Output(text: "\(id) is taken back", code: 0)
            default:
                return try sendNow(paths, id, executor: executor, now: now)
            }
        } catch let fault as WakeDesk.MessageFault {
            return Output(text: "\(fault.code): \(fault.words)", code: fault == .notFound || fault == .empty ? 2 : 3)
        }
    }

    /// The turn that is going is stopped for it, as the message's own Stop, and the run
    /// behind starts with it. With nothing going it is only the first in line.
    static func sendNow(_ paths: LampDPaths, _ id: String, executor: () -> TaskExecutor?, now: Date) throws -> Output {
        let (wake, going) = try TaskLedger(paths: paths).transact(now: now) { tx -> (Engine.Wake, Engine.Run?) in
            let wake = try WakeDesk.first(tx, id)
            return (wake, try tx.openRuns(project: wake.project, role: wake.role).first { $0.state.isLive })
        }
        guard let going else { return Output(text: "\(id) is the first in line of \(wake.role)", code: 0) }
        guard let executor = executor() else { return Output(text: "\(id) is the first in line; there is no systemd here to stop \(going.id) with", code: 3) }
        let stopped = executor.stop(id: going.execution, .requested(by: .user, id: "lampd work now", message: true, reason: "a message of yours goes now", at: now))
        return Output(text: "\(id) is the first in line of \(wake.role); \(stopped.line)", code: stopped.exitCode == 1 ? 0 : stopped.exitCode)
    }

    struct MessageWire: Encodable { let id: String, version: Int, state: String, text: String, at: String, run: String? }

    private static func json(_ list: [Engine.Wake]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(list.map { MessageWire(id: $0.id, version: $0.version, state: $0.state.rawValue, text: WakeDesk.words($0) ?? "", at: EngineRowCodec.stamp($0.requestedAt), run: $0.run) }), as: UTF8.self)
    }
    private static func line(_ wake: Engine.Wake) -> String { "\(wake.id)  version \(wake.version)  \(wake.state.rawValue)  \(Untrusted.line(String((WakeDesk.words(wake) ?? "").prefix(200))))" }
}
