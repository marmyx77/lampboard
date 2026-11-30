// Follows Paperclip's server/src/services/issue-thread-interactions.ts at dadbc495,
// `assertInteractionContextIsCurrent` and `expireInteractionsSupersededByComment`. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: a word on an item of the same conversation; words
// in a session bind nothing (D196). See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

extension RequestDesk {

    // MARK: asked from a stale context (A-I19)

    /// The person's words to this conversation it has not been given: read before it asks again.
    /// A conversation that is not known, and the person, are let be.
    static func unheard(_ asker: RequestAsker, _ state: RegistroState, now: Date) -> [(item: String, message: String?, text: String)] {
        guard !asker.isPerson, let session = asker.session else { return [] }
        func mine(_ entry: RegistroState.Entry) -> Bool { entry.item.owner.chain.contains(session) }
        let answers = AnswerCourier.due(state, now: now).filter(mine).compactMap { entry in AnswerCourier.message(entry).map { (entry.item.id, String?.none, $0) } }
        let words = AnswerCourier.messages(state, now: now).filter { mine($0.entry) && $0.word.message.by == "you" }
            .map { ($0.entry.item.id, String?.some($0.word.message.id), "On \($0.entry.item.id) «\(AnswerCourier.title($0.entry))»: \($0.word.message.text)") }
        return answers + words
    }

    // theirs: server/src/services/issue-thread-interactions.ts#create (newer_comment_not_delivered) at dadbc495
    /// Why a question is not asked yet, or nil. What is printed is heard: the same command again
    /// is taken. A yes, a list and a decision are of another time, and wait for nothing.
    public func staleContext(_ kind: ItemKind, request: Engine.RequestKind?, by asker: RequestAsker, now: Date) throws -> String? {
        guard kind == .question, [nil, .askUserQuestions].contains(request) else { return nil }
        let store = RegistroStore(paths: paths)
        let unheard = Self.unheard(asker, store.state(), now: now)
        guard !unheard.isEmpty, let session = asker.session else { return nil }
        try store.append(unheard.map { item, message, _ in
            message.map { RegistroEvent(at: now, .carried(item: item, message: $0, session: session, outcome: .delivered, detail: "read with lampd item new")) }
                ?? RegistroEvent(at: now, .delivery(item: item, session: session, outcome: .delivered, detail: "read with lampd item new"))
        })
        return "the person said this since, and you had not read it. Read it, and ask again only if it still matters:\n" + unheard.map(\.text).joined(separator: "\n\n")
    }

    // MARK: overtaken by a word, when it said it may be (A-I11)

    static let supersededOutcome = "superseded_by_comment"

    // theirs: server/src/services/issue-thread-interactions.ts#expireInteractionsSupersededByComment at dadbc495
    /// The pending ones that opted in, and have a word of the person's on them since they were
    /// asked: expired with that word, the verdicts kept. A row that cannot be read stays as it is
    /// and stops no other; the word itself is the Registro's, and is not lost.
    @discardableResult
    public func supersede(_ state: RegistroState, only: Set<String>? = nil, now: Date) throws -> [String] {
        guard Store.exists(paths) else { return [] }
        let store = try Store.open(paths)
        var out: [String] = []
        for row in try store.read({ try $0.all(Engine.Request.self, where: "state = 'pending'", order: "createdAt, item") }) where only?.contains(row.item) ?? true {
            guard let request = Self.request(row), request.supersedeOnWord, let entry = state[row.item], entry.isOpen, let word = RequestStanding.direction(entry) else { continue }
            let result = Self.closing(over: row.result, ["outcome": .string(Self.supersededOutcome), "wordId": .string(word.id)])
            let won = try? store.write { tx -> Bool in
                guard try tx.move(Engine.Request.self, row.item, seen: .pending, version: row.version, event: .expire, by: "a word", change: {
                    $0.result = result
                    $0.resolvedBy = word.device
                    $0.resolvedAt = now
                }).won != nil else { return false }
                try tx.post(RegistroEvent(at: now, .closed(item: row.item, reason: .superseded, by: word.device ?? "lampd item")))
                return true
            }
            if won == true { out.append(row.item) }
        }
        _ = try? store.flush([.registro])
        return out
    }
}
