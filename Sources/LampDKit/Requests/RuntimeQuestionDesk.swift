// Follows Paperclip's server/src/services/native-runtime/native-interaction-bridge.ts at dadbc495:
// a runtime's own question becomes the same card, and leaves the queue once it is answered by
// either road. MIT, Copyright (c) 2025 Paperclip AI. Changed: the runtime is a session's
// AskUserQuestion, heard on the hooks' port; the session's own answer is seen, not read. See
// Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A session's `AskUserQuestion` in the Inbox (A-I40, D403): filed when the hooks' port hears it,
/// answered there or in the session, and never left waiting once either has answered it.
public struct RuntimeQuestionDesk: Sendable {
    public let paths: LampDPaths

    public init(paths: LampDPaths) { self.paths = paths }

    /// How the item says it was asked.
    public static let via = "runtime_question"

    // theirs: server/src/services/native-runtime/native-interaction-bridge.ts#routeNativeAttention at dadbc495 (adapted:
    // their runtime files its own request; here the hooks' port hears the session's)
    /// The item of a question the gate holds; the same question again is the same item.
    /// - Parameter folder: where the session runs, as its hooks said; its project's.
    @discardableResult
    public func file(_ question: PermissionGate.Request, folder: String?, now: Date) throws -> String? {
        guard let request = RuntimeQuestion.request(question), let folder else { return nil }
        let id = RuntimeQuestion.id(question)
        let store = RegistroStore(paths: paths)
        if store.state()[id] != nil { return id }
        let words = RequestCommand.words(request, ["new", "--project", ProjectName.of(folder), "--id", id, "--session", question.sessionId])
        let teams = TeamsConfig.load(paths.teamsFile)
        guard case .wrote(let events, _) = RegistroCommand.voce(words, now: now, teams: teams, inSession: true, state: store.state(),
                                                                 format: LampDConfig.load(paths.configFile).config.itemFormat,
                                                                 language: nil, filer: { _, _ in nil }),
              case .created(var item)? = events.first?.change else { return nil }
        item.source.via = Self.via
        var made = events
        made[0] = RegistroEvent(at: events[0].at, .created(item))
        switch try RequestDesk(paths: paths).file(request, item: item, events: made, by: RequestAsker(session: question.sessionId), now: now) {
        case .written, .again: return id
        case .refused: return nil
        }
    }

    // theirs: server/src/services/native-runtime/native-interaction-bridge.ts#resolveNativeAttentionStatus at dadbc495 (a stale
    // attention is suppressed, never asked again)
    /// The session went on past its question: answered on the Mac's panel, in its own dialog, or
    /// in the Inbox and carried. Each of its questions asked before `now` leaves the queue: one
    /// still open is closed as answered there, one answered here is settled.
    @discardableResult
    public func moved(session: String, now: Date) throws -> [String] {
        let store = RegistroStore(paths: paths)
        let prefix = "ask-" + String(session.prefix(8)) + "-"
        var out: [String] = []
        for entry in store.state().all where entry.item.id.hasPrefix(prefix) && entry.item.source.via == Self.via
            && entry.item.owner.chain.contains(session) && entry.openedAt <= now {
            if entry.isOpen {
                if try close(entry.item.id, now: now) { out.append(entry.item.id) }
            } else if entry.isPending {
                try store.append([RegistroEvent(at: now, .settled(item: entry.item.id, by: "the session"))])
                out.append(entry.item.id)
            }
        }
        return out
    }

    // theirs: server/src/services/native-runtime/native-interaction-bridge.ts#projectInteractionResponse at dadbc495
    /// The person's choice for a question its gate still holds, by its place: only one they gave
    /// in the Inbox, of the question's own options; nil for anything else (A-I40).
    public func choice(_ question: PermissionGate.Request) throws -> Int? {
        guard let (_, row, _) = try RequestDesk(paths: paths).load(RuntimeQuestion.id(question)), row.state == .answered,
              case .success = RuntimeQuestion.project(row, agent: question.sessionId),
              row.resolvedBy.map({ !$0.hasPrefix(ItemActor.agentPrefix) && !$0.hasPrefix(WorkReviewDesk.systemPrefix) }) == true,
              case .gate(let place) = RuntimeQuestion.road(row.result, options: question.options, waiting: true) else { return nil }
        return place
    }

    /// Given to the session through its gate: settled, and carried no more.
    public func answeredAtGate(_ question: PermissionGate.Request, now: Date) throws {
        try RegistroStore(paths: paths).append([RegistroEvent(at: now, .settled(item: RuntimeQuestion.id(question), by: "the session"))])
    }

    /// Closed as answered in the session: its request with it, and nothing carried to it.
    private func close(_ item: String, now: Date) throws -> Bool {
        guard let (store, row, _) = try RequestDesk(paths: paths).load(item), row.state == .pending else {
            try RegistroStore(paths: paths).append([RegistroEvent(at: now, .closed(item: item, reason: .seenInConversation, by: "the session"))])
            return true
        }
        let result = RequestDesk.closing(over: row.result, ["outcome": .string("answered_in_session")])
        let won = try store.write { tx -> Bool in
            guard try tx.move(Engine.Request.self, item, seen: .pending, version: row.version, event: .cancel, by: "the session", change: {
                $0.result = result
                $0.resolvedBy = "the session"
                $0.resolvedAt = now
            }).won != nil else { return false }
            try tx.post(RegistroEvent(at: now, .closed(item: item, reason: .seenInConversation, by: "the session")))
            return true
        }
        _ = try? store.flush([.registro])
        return won
    }
}

extension HookTee {
    /// The hooks' port files each question a session asks, and lets it go when the session goes on.
    public func keepQuestions(in paths: LampDPaths, log: @escaping (String) -> Void) {
        asked = { question, folder in
            do { try RuntimeQuestionDesk(paths: paths).file(question, folder: folder, now: Date()) } catch { log("hooks: a session's question not filed: \(error)") }
        }
        moved = { session in
            do { try RuntimeQuestionDesk(paths: paths).moved(session: session, now: Date()) } catch { log("hooks: a session's question not let go: \(error)") }
        }
        // The person's answer in the Inbox, to the question still held (A-I40).
        let keyFile = (paths.hookTokenFile as NSString).deletingLastPathComponent + "/check-key"
        checkKey = { (try? String(contentsOfFile: keyFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
        inboxChoice = { question in (try? RuntimeQuestionDesk(paths: paths).choice(question)) ?? nil }
        answeredHere = { question in
            do { try RuntimeQuestionDesk(paths: paths).answeredAtGate(question, now: Date()) } catch { log("hooks: a session's question not settled: \(error)") }
        }
    }
}
