import Foundation
import LampBoardCore

/// The person's answer to a request by every road — the Mac's link, the phone's `v1`, a
/// terminal: judged and written in the desk's own step, so that of two devices one is
/// first and the other is told.
extension ItemDesk {

    static let requestVerbs: Set<RegistroAction.Verb> = [.respond, .skip, .dismiss]

    /// What is slow, done before the step: the patterns of a form's answers.
    /// - Returns: why it is not taken, or nil.
    func requestPatterns(_ action: RegistroAction, device: String, now: Date) throws -> ItemRefusal? {
        guard action.verb == .respond, let response = action.response else { return nil }
        let desk = RequestDesk(paths: paths)
        guard case .go(_, _, _, let checks) = try desk.judge(action.item, response, device: device, look: false, now: now),
              let why = desk.patterns(checks) else { return nil }
        return ItemRefusal(item: action.item, why: why, code: .invalid)
    }

    /// Inside the step: judged again, and written.
    func request(_ action: RegistroAction, device: String, now: Date) throws -> RequestDesk.Answered {
        let desk = RequestDesk(paths: paths)
        switch action.verb {
        case .respond: return try desk.respond(action.item, action.response ?? .null, device: device, now: now, patternsChecked: true)
        case .skip: return try desk.leave(action.item, action.cancel == true ? .cancel : .skip, reason: action.text, device: device, now: now)
        default: return try desk.leave(action.item, .dismiss, reason: action.text, device: device, now: now)
        }
    }

    /// Why it was not taken, as the roads say it; an answer said before is no refusal.
    func refusal(of answered: RequestDesk.Answered, _ action: RegistroAction) -> ItemRefusal? {
        guard case .refused(let why) = answered else { return nil }
        let entry = RegistroStore(paths: paths).state()[action.item]
        let code: ItemRefusal.Code = entry == nil ? .notFound : entry?.closed?.reason == .answered ? .alreadyAnswered : entry?.isOpen == false ? .closed : .invalid
        return ItemRefusal(item: action.item, why: why, code: code, by: entry?.closedBy.map(ItemWords.device), at: entry?.closed?.at, answer: entry?.answer)
    }

    /// Taken, with what it came to: what a terminal prints.
    public func take(request action: RegistroAction, device: String, now: Date) throws -> (answered: RequestDesk.Answered, refused: ItemRefusal?) {
        if let problem = action.problem { return (.refused(problem), ItemRefusal(item: action.item, why: problem, code: .invalid)) }
        if let refused = try requestPatterns(action, device: device, now: now) { return (.refused(refused.why), refused) }
        let store = RegistroStore(paths: paths)
        try LampDPaths.makeDirectory((store.path as NSString).deletingLastPathComponent)
        let taken = try FileLock.with(store.path + ".desk.lock") { () -> (answered: RequestDesk.Answered, refused: ItemRefusal?) in
            let answered = try request(action, device: device, now: now)
            return (answered, refusal(of: answered, action))
        }
        // The effects of a choice, past the step: killed here, the next look goes on with them.
        switch taken.answered {
        case .refused: return taken
        case .already:
            _ = try DecisionDesk(paths: paths).run(action.item, now: now)
            return taken
        case .taken(_, let resolved, let complete):
            guard let done = try DecisionDesk(paths: paths).run(action.item, now: now) else { return taken }
            return (.taken(words: done.words, resolved: resolved, complete: complete), nil)
        }
    }
}
