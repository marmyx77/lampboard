import Foundation

/// The word that says a piece of work is done, from the run that has it.
///
/// Paperclip's assignee closes its own issue from its run (`PATCH status done` with a comment,
/// `assertAgentIssueMutationAllowed`): an agent settles what is its own work. What asks the
/// person stays theirs: a question or a step only they take, which they have not answered,
/// said a word on, or handed over themselves, is settled by their answer and by no agent's.
extension RegistroState.Entry {

    /// It asks the person something: a question, or a step only they take.
    public var asksThePerson: Bool { item.kind == .question || item.kind == .onlyYou }

    /// Why an agent may not settle it now, in words, or nil.
    /// - Parameters:
    ///   - holder: the agent is the run that has it as its work, proved (`WorkCloser`).
    ///   - handedOver: the person gave it to that role as work themselves.
    ///   - person: the person settles it themselves: their own word needs none before it.
    public func settleRefusal(holder: Bool, handedOver: Bool = false, person: Bool = false) -> String? {
        if person {
            if item.kind == .problem { return "its check closes it, not a word" }
            return closed != nil && !isPending ? "it is closed already" : nil
        }
        guard holder else { return settleRefusal }
        if item.kind == .problem { return "its check closes it, not a word" }
        if closed != nil, !isPending { return "it is closed already" }
        if personSpokeLast || handedOver || !asksThePerson { return nil }
        return "it asks the person, and only their answer settles it, not its assignee's word: "
            + "leave it with them (lampd work review --item \(item.id)); it is done when they answer"
    }
}
