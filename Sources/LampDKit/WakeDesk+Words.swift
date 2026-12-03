import Foundation
import LampBoardCore

/// What a role reads when it is woken for its own work, or for nothing but what was said to it.
extension WakeDesk {

    /// The piece of work a wake is about, when it is this role's: nil for what is of no
    /// item, or of one that is only read of.
    static func taskKey(_ tx: StoreTransaction, _ wake: Engine.Wake) throws -> String? {
        guard let item = wake.item, !reason(wake).isDerived, let row = try tx.get(Engine.Work.self, item), row.role == wake.role, row.project == wake.project else { return nil }
        return item
    }

    /// A wake about one piece of work rides only with a run about that piece: of another, or of
    /// none, it waits for a run of its own.
    // theirs: server/src/services/heartbeat.ts (wakes coalesce per agent and task) at dadbc495
    static func rides(_ tx: StoreTransaction, _ wake: Engine.Wake, with item: String?) throws -> Bool {
        guard let key = try taskKey(tx, wake) else { return true }
        return key == item
    }

    /// Woken by its clock: what it checks at each such wake, and what it found last (R18).
    /// - Parameter whySaid: the wakes' «why» is in the words already, and with it what the
    ///   clock carried (WakeRound.timers): then they are said once, there. A director's words say no «why».
    static func standing(_ tx: StoreTransaction, _ scope: Scope, _ wakes: [Engine.Wake], whySaid: Bool = false) throws -> String? {
        guard wakes.contains(where: { reason($0) == .timer }) else { return nil }
        if whySaid, wakes.contains(where: { if case .object(let o)? = $0.payload, case .bool(true)? = o["standing"] { return true } else { return false } }) { return nil }
        return StandingCheck.guidance(try RoutineDesk.standing(tx, project: scope.project, role: scope.role), stamp: EngineRowCodec.stamp)
    }

    /// - Parameter item: the piece of work the run is about.
    /// How a manager answers what was passed up to it (T-C15).
    static let passedUpWords = """
        Your reports passed blocked items up to you. In your final answer, for each you settle or have an opinion on, one line: NOTE <item-id>: <your decision or opinion>
        What you say nothing of goes up to your own manager in 30 minutes, and at the top to the person.
        """

    static func words(_ tx: StoreTransaction, _ scope: Scope, run: Engine.Run, item: RegistroState.Entry?, wakes: [Engine.Wake], lines: [String],
                      footing: Footing, preamble: String?, registro: RegistroState? = nil) throws -> String {
        let read = "lampd item list --project \(scope.project) --open"
        var parts: [String] = []
        if let preamble { parts.append(preamble) }
        if let goal = footing.goal { parts.append(TaskExecutor.goalLead + Untrusted.line(goal)) }
        parts.append("You are \(scope.role) of \(scope.project). You are woken" + (TeamWaker.reasons(wakes).map { " (\($0))" } ?? "") + ".")
        parts += TeamWaker.freshParts(footing.session == nil, handoff: footing.note, read: read)
        if let entry = item {
            let id = entry.item.id
            let row = try tx.get(Engine.Work.self, id)
            parts.append(row?.run == run.id
                ? "Your piece of work is \(id). It was checked out for you, by this run: do not take it again."
                : "The piece of work you are woken for is \(id), and it is not in your hands (\(row?.state.rawValue ?? "unknown")): lampd work take --item \(id) before you work on it, and leave it if that answers no.")
            // Whole where the conversation may not have it; else its title, and where to read the rest (A-M04).
            let whole = readsWhole(fresh: footing.session == nil, wakes: wakes, run: run)
            let detail = whole ? entry.item.detail.map { "\n" + $0 } ?? "" : ""
            parts.append(Untrusted.quoted(WakeWords.cut(entry.item.title + detail, WakeWords.descriptionChars, more: "lampd item show --item \(id)"))
                         + (whole || entry.item.detail == nil ? "" : "\n(Its description is in this conversation already: lampd item show --item \(id) to read it again.)"))
        }
        // What woke it, rendered whole: words in order and whose, parts, waits, answers (A-M05).
        if let entry = item, let registro {
            let since = run.predecessor.flatMap { try? tx.get(Engine.Run.self, $0) }?.startedAt
            parts.append(try rendered(tx, run: run, entry: entry, wakes: wakes, state: registro, resumed: footing.session != nil, since: since))
        }
        // Going on after an end: the instruction of its cause, and the work first (A-M17).
        if let recovery = try recoveryWords(tx, run: run, wakes: wakes, role: scope.role) { parts.append(recovery) }
        if let cut = footing.cut { parts.append(cut) }
        if let id = item?.item.id, let summary = try tx.summary(id) { parts.append("Where it stands, after its last run:\n\n" + Untrusted.quoted(summary)) }
        let why = wakes.compactMap { wake -> String? in
            guard case .object(let fields)? = wake.payload, case .string(let text)? = fields["why"] else { return nil }
            return "- " + text
        }
        if !why.isEmpty { parts.append(why.joined(separator: "\n")) }
        let words = wakes.compactMap { wake in Self.words(wake).map { WakeWords.Message(id: wake.id, by: wake.actor, at: wake.requestedAt, text: $0) } }
        if !words.isEmpty { parts.append("Said to you:\n" + WakeWords.render(words, more: read).joined(separator: "\n")) }
        if !lines.isEmpty { parts.append(Untrusted.quoted(WakeWords.cut(lines.joined(separator: "\n"), WakeWords.descriptionChars, more: read))) }
        // A manager with what its reports passed up to it (T-C15): its word on each, as the director gives it.
        if wakes.contains(where: { Self.reason($0) == .itemBlocked }) { parts.append(Self.passedUpWords) }
        if let checks = try standing(tx, scope, wakes, whySaid: true) { parts.append(checks) }
        if let entry = item {
            let id = entry.item.id
            // What asks the person, and was not handed over by them, is settled by their answer (WorkCloser).
            let handed = try tx.fact(id)["assignedBy"]?.text == WorkCaller.person.name
            let theirs = entry.isOpen && entry.asksThePerson && entry.settleRefusal(holder: true, handedOver: handed) != nil
            parts.append((theirs ? "It asks the person: only their answer settles it. " : "") + """
            When you stop, leave it where it stands: \(theirs ? "" : "lampd item resolve --item \(id) --by \(scope.role) --result \"<what came of it>\" when it is done, ")\
            lampd work review --item \(id) when \(theirs ? "it waits for their answer" : "somebody must look at it"), \
            lampd work block --item \(id) --on <item> when it waits for another, lampd work release --item \(id) when it goes back to be done.
            """)
        }
        return parts.joined(separator: "\n\n")
    }
}
