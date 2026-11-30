// Follows Paperclip's server/src/services/confirmation-comment-resolution.ts at dadbc495. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: the person's word on the item itself, by its id; a
// word in a session is none. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// The person's plain answer, written as the form's by the agent that asked (A-I22): with the
/// word it is, which is theirs, on this item, after the question, and the last they said there.
extension RequestDesk {

    static let wordField = "fromWord"

    // theirs: server/src/services/confirmation-comment-resolution.ts#resolveConfirmationFromComment at dadbc495
    public func relay(_ item: String, _ response: Engine.JSON, word id: String, by asker: RequestAsker, now: Date) throws -> Answered {
        guard let (_, row, request) = try load(item), let entry = RegistroStore(paths: paths).state()[item] else { return .refused("\(item) asks nothing with a form") }
        guard [.requestConfirmation, .requestCheckboxConfirmation].contains(row.kind) else { return .refused("only a yes or a no, or a list, is answered from their words: \(item) is a \(row.kind.rawValue)") }
        guard !asker.isPerson, asker.owns(entry.item) else { return .refused("\(item) is another agent's: only the one that asked it writes their answer") }
        guard let word = entry.thread.first(where: { $0.message.id == id })?.message else { return .refused("no word \(id) on \(item)") }
        if let why = Self.wordRefusal(word, entry) { return .refused(why) }
        if let why = Self.responseRefusal(request, response) { return .refused(why) }
        // Said before, with the same word or another: the first is the one.
        if row.state != .pending { return again(item, row, request, response, device: word.device ?? "", now: now) }
        return try respond(item, response, device: word.device ?? "lampd item", now: now, patternsChecked: false, word: word)
    }

    /// Why a word is no answer, or nil.
    static func wordRefusal(_ word: ItemMessage, _ entry: RegistroState.Entry) -> String? {
        guard word.by == "you", word.device != nil else { return "\(word.id) is not the person's" }
        guard word.what == nil, !word.text.trimmed.isEmpty else { return "\(word.id) is not words of theirs: \(word.what ?? "it says nothing")" }
        guard RequestStanding.directions(entry).contains(where: { $0.id == word.id }) else { return "\(word.id) was said before this was asked" }
        guard let last = entry.thread.last(where: { $0.message.by == "you" && $0.message.what != "answer" })?.message, last.id == word.id else { return "they said something after \(word.id): read that" }
        return nil
    }

    /// Their defaults are not their answer.
    static func responseRefusal(_ request: ItemRequest, _ response: Engine.JSON) -> String? {
        guard case .object(let fields) = response, case .string(let decision)? = fields["decision"], ["accept", "reject"].contains(decision) else { return "decision is accept or reject" }
        if case .checkbox = request.payload, decision == "accept", fields["selectedOptionIds"] == nil { return "say which, with selectedOptionIds: what was checked by default is not their answer" }
        return nil
    }
}
