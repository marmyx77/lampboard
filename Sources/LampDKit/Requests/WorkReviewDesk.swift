// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: the review policy of
// server/src/services/issue-review-policy.ts, read under the lock of
// `assertRequestConfirmationResolutionAllowedUnderLock`, and the completion of a review card in
// `acceptRequestConfirmation` of server/src/services/issue-thread-interactions.ts. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: one store, one write; see Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// The review rule of each piece of work (A-I27), where it is kept and where it is asked: in the
/// very write of every verdict, so that a rule changed a moment before is the one that counts.
enum WorkReviewDesk {

    static func standing(_ tx: StoreTransaction, _ item: String) throws -> WorkReviewRule.Standing {
        guard let row = try tx.query("SELECT policy, requester FROM workReviews WHERE item = ?", [.text(item)]).first else { return .init() }
        return .init(policy: row["policy"]?.text.flatMap(ResolverPolicy.init(rawValue:)) ?? .humanOnly, requester: row["requester"]?.text)
    }

    /// The rule written, as the person or a run sets it.
    static func set(_ tx: StoreTransaction, _ item: String, _ policy: ResolverPolicy, by: String) throws {
        let at = SQLValue.text(EngineRowCodec.stamp(tx.at))
        try tx.query("""
            INSERT INTO workReviews (item, policy, setBy, at) VALUES (?, ?, ?, ?)
            ON CONFLICT (item) DO UPDATE SET policy = excluded.policy, setBy = excluded.setBy, at = excluded.at
            """, [.text(item), .text(policy.rawValue), .text(by), at])
    }

    // theirs: server/src/services/issue-review-policy.ts#resolveIssueReviewRequester at dadbc495 (written when it moves, not read back from the log)
    /// Who handed it over, written only when it moves into review: a run that says so again while
    /// it is there changes nothing of who did.
    static func handedOver(_ tx: StoreTransaction, _ item: String, by: String) throws {
        let at = SQLValue.text(EngineRowCodec.stamp(tx.at))
        try tx.query("""
            INSERT INTO workReviews (item, policy, requester, requestedAt, at) VALUES (?, 'anyone', ?, ?, ?)
            ON CONFLICT (item) DO UPDATE SET requester = excluded.requester, requestedAt = excluded.requestedAt
            """, [.text(item), .text(by), at, at])
    }

    /// Who gives a verdict, by the name a request's answer is written with.
    static func who(_ device: String) -> WorkReviewRule.Who? {
        if device.hasPrefix(systemPrefix) { return nil }
        if device.hasPrefix(ItemActor.agentPrefix) { return .agent(String(device.dropFirst(ItemActor.agentPrefix.count))) }
        return .person
    }

    /// lampd's own rules answer with this prefix: they are no person and no agent.
    static let systemPrefix = "system:"

    // MARK: a request that is a verdict

    /// The work a request is a verdict on, and its rule; nil when it is none.
    /// - Parameter entry: the request's own item.
    static func verdict(on row: Engine.Request, _ tx: StoreTransaction, entry: RegistroState.Entry?) throws -> (work: Engine.Work, standing: WorkReviewRule.Standing)? {
        guard [.requestConfirmation, .requestCheckboxConfirmation].contains(row.kind), let work = try RequestWakes.work(of: row, tx) else { return nil }
        let standing = try standing(tx, work.item)
        let creator = entry.flatMap { RequestDesk.agent(of: $0.item, run: row.sourceRun) }
        guard WorkReviewRule.isVerdict(creator: creator, inReview: work.state == .inReview, standing) else { return nil }
        return (work, standing)
    }

    /// Why this answer may not be given by who gives it, by the rule of the work it is a verdict
    /// on; nil when it may, or when it is no verdict.
    static func answerRefusal(_ row: Engine.Request, device: String, _ tx: StoreTransaction, entry: RegistroState.Entry?) throws -> String? {
        guard let who = who(device), let (_, standing) = try verdict(on: row, tx, entry: entry),
              let why = WorkReviewRule.refusal(who, standing) else { return nil }
        return "\(why) (\(WorkReviewRule.code))"
    }

    // MARK: a review card

    /// A card that asks one reviewer for the verdict on the whole work.
    static func isCard(_ row: Engine.Request) -> Bool {
        guard let request = RequestDesk.request(row), case .confirmation(let ask) = request.payload, let target = ask.target else { return false }
        return target.kind == .custom && target.key == WorkReviewRule.cardKey
    }

    // theirs: server/src/services/issue-thread-interactions.ts#acceptRequestConfirmation (native completion review: otherPending, configuredReviewPending) at dadbc495
    /// A review card answered: each reviewer answers their own, and the work moves only when none
    /// waits any more. A yes from the last: done, or back to its role while the review the task
    /// requires is wanting; a no from any: back to its role.
    /// - Returns: the work as it is now; nil when the request is no review card.
    static func answered(_ tx: StoreTransaction, _ row: Engine.Request, entry: RegistroState.Entry?, by: String) throws -> Engine.Work? {
        guard isCard(row), [.accepted, .rejected].contains(row.state), let (work, _) = try verdict(on: row, tx, entry: entry) else { return nil }
        if row.state == .rejected {
            return try tx.move(Engine.Work.self, work.item, seen: .inReview, version: work.version, event: .release, by: "review card refused").won ?? work
        }
        let others = try tx.all(Engine.Request.self, where: "state = 'pending' AND item <> ?", [.text(row.item)], order: "createdAt, item")
        for other in others {
            if try RequestWakes.work(of: other, tx)?.item == work.item { return work }
        }
        if try RequiredReviewDesk.refusal(work.item, tx) != nil {
            return try tx.move(Engine.Work.self, work.item, seen: .inReview, version: work.version, event: .release, by: "review card accepted").won ?? work
        }
        guard let done = try tx.move(Engine.Work.self, work.item, seen: .inReview, version: work.version, event: .finish, by: "review card accepted").won else { return work }
        try CheckoutDesk.done(tx, work.item)
        // Work in review is an open item: its close goes with it, as the person's approve does.
        try tx.post(RegistroEvent(at: tx.at, .closed(item: work.item, reason: .done, by: by)))
        return done
    }
}

extension WorkCommand {
    /// `lampd work review-policy`: who may give the verdict on this work (A-I27).
    static func reviewPolicy(_ paths: LampDPaths, _ item: String, _ o: Options, _ caller: WorkCaller, now: Date) throws -> Output {
        guard let word = o.value("policy"), let policy = ResolverPolicy(rawValue: word) else {
            return Output(text: "work review-policy needs --policy anyone|not_creator|human_only", code: 2)
        }
        let who: WorkReviewRule.Who
        switch caller {
        case .person: who = .person
        case .run(_, let project, let role): who = .agent("\(project)/\(role)")
        case .agent(let why): throw CheckoutDesk.Refused("only the person, or a role's run, says who reviews a piece of work (\(why))")
        }
        let said = try TaskLedger(paths: paths).transact(now: now) { tx -> Output in
            guard try tx.get(Engine.Work.self, item) != nil else { throw CheckoutDesk.Refused("\(item) is no piece of work") }
            let before = try WorkReviewDesk.standing(tx, item)
            if let why = WorkReviewRule.changeRefusal(from: before, to: policy, who) { return Output(text: "\(why) (\(WorkReviewRule.code))", code: 2) }
            try WorkReviewDesk.set(tx, item, policy, by: caller.name)
            return Output(text: "\(item): its verdict is \(Self.words(policy))", code: 0)
        }
        return said
    }

    static func words(_ policy: ResolverPolicy) -> String {
        switch policy {
        case .anyone: return "anyone's"
        case .notCreator: return "anyone's but who handed it over"
        case .humanOnly: return "the person's alone"
        }
    }
}
