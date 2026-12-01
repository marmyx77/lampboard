// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/required-quality-review.ts and the part of issue-thread-interactions.ts
// that opens its cards, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: one person,
// one machine, a card is an item. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// The review a task needs, where it is kept and where it is asked of (A-I41): an agent asks for
/// one, the person gives it, and a task that has not all of it is not done.
public struct RequiredReviewDesk: Sendable {
    let paths: LampDPaths
    let reader: TargetReader

    public init(paths: LampDPaths, reader: TargetReader = TargetReader()) {
        self.paths = paths
        self.reader = reader
    }

    public enum Wrote: Equatable { case written, again, refused(String) }

    static func requirement(_ task: String, _ tx: StoreTransaction) throws -> RequiredReview? {
        guard let text = try tx.query("SELECT requirement FROM requiredReviews WHERE task = ?", [.text(task)]).first?["requirement"]?.text else { return nil }
        return RequiredReview.read(try JSONDecoder().decode(Engine.JSON.self, from: Data(text.utf8))).review
    }

    /// - Parameter next: nil takes it away.
    public func require(_ next: RequiredReview?, of task: String, by asker: RequestAsker, now: Date) throws -> Wrote {
        guard let entry = RegistroStore(paths: paths).state()[task] else { return .refused("no such item: \(task)") }
        let store = try Store.open(paths)
        return try store.write { tx -> Wrote in
            let before = try Self.requirement(task, tx)
            if let why = RequiredReview.changeRefusal(from: before, to: next, isPerson: asker.isPerson) { return .refused(why) }
            guard before != next else { return .again }
            let isDone = try tx.get(Engine.Work.self, task)?.state == .done || (!entry.isOpen && entry.closed?.reason == .done)
            if isDone, let next {
                let missing = try Self.missing(task, next, tx, reader)
                if !missing.isEmpty { return .refused("\(task) is done: open it again before it asks for a review. \(RequiredReview.words(missing))") }
            }
            try tx.query("DELETE FROM requiredReviews WHERE task = ?", [.text(task)])
            if let next {
                try tx.query("INSERT INTO requiredReviews (task, project, requirement, hash, setBy, at) VALUES (?, ?, ?, ?, ?, ?)",
                             [.text(task), .text(entry.item.owner.project), .text(try RequestDesk.text(next.json)), .text(next.hash),
                              .text(asker.isPerson ? "person" : asker.scope?.role ?? asker.session ?? "agent"), .text(EngineRowCodec.stamp(now))])
            }
            return .written
        }
    }

    /// Where the review of a task stands; nil when it needs none.
    public func state(_ task: String) throws -> (review: RequiredReview, missing: [RequiredReview.Missing])? {
        guard Store.exists(paths) else { return nil }
        return try Store.open(paths).read { tx in
            guard let review = try Self.requirement(task, tx) else { return nil }
            return (review, try Self.missing(task, review, tx, reader))
        }
    }

    // theirs: server/src/services/required-quality-review.ts#assertRequiredQualityReviewComplete at dadbc495
    /// Why a task is not done, or nil: asked in the transaction that would say it is.
    static func refusal(_ task: String, _ tx: StoreTransaction, reader: TargetReader = TargetReader()) throws -> String? {
        guard let review = try requirement(task, tx) else { return nil }
        let missing = try missing(task, review, tx, reader)
        return missing.isEmpty ? nil : RequiredReview.words(missing)
    }

    public func refusal(_ task: String) throws -> String? {
        guard Store.exists(paths) else { return nil }
        return try Store.open(paths).read { try Self.refusal(task, $0, reader: reader) }
    }

    private static func missing(_ task: String, _ review: RequiredReview, _ tx: StoreTransaction, _ reader: TargetReader) throws -> [RequiredReview.Missing] {
        var targets: [String: ItemTarget] = [:]
        let cards = try tx.query("SELECT item, slot, thing, hash FROM reviewCards WHERE task = ? ORDER BY rowid", [.text(task)]).compactMap { found -> RequiredReview.Card? in
            guard let item = found["item"]?.text, let slot = found["slot"]?.text, let hash = found["hash"]?.text, let row = try tx.get(Engine.Request.self, item) else { return nil }
            let thing = found["thing"]?.text, bound = RequestBound(row.bound)
            targets["\(item) \(slot)"] = thing.map { bound?.thing($0)?.target } ?? bound?.whole?.target
            return RequiredReview.Card(item: item, slot: slot, hash: hash, state: row.state, verdict: verdict(row, thing), isPersons: isPersons(row))
        }
        // What an accepted one was of, and not what a later round found there.
        return review.missing(cards) { card in
            guard let target = targets["\(card.item) \(card.slot)"], let was = target.revision, case .at(let version) = reader.look(target) else { return false }
            return version == was
        }
    }

    private static func verdict(_ row: Engine.Request, _ thing: String?) -> ItemVerdicts.Verdict? {
        guard let thing else { return row.state == .accepted ? .approve : row.state == .rejected ? .reject : nil }
        guard [.pending, .answered].contains(row.state), case .object(let fields)? = ItemRequest.rows(row.result)[thing], case .string(let word)? = fields["verdict"] else { return nil }
        return ItemVerdicts.Verdict(rawValue: word)
    }

    /// Given by the person's own hand on a device: what an agent wrote of their words is not it.
    private static func isPersons(_ row: Engine.Request) -> Bool {
        guard case .object(let fields)? = row.result, fields[RequestDesk.wordField] == nil else { return false }
        return row.resolvedBy.map { $0 != "lampd" } ?? (row.state == .pending)
    }

    // MARK: a card of it

    // theirs: server/src/services/required-quality-review.ts#bindQualityReview at dadbc495
    /// A request that reviews a deliverable, with what is required now written in it.
    func bind(_ request: ItemRequest, project: String) throws -> Result<ItemRequest, RequestDesk.NotProposed> {
        let reviews = request.reviews
        guard let task = reviews.first?.binding.task else { return .success(request) }
        func no(_ why: String) -> Result<ItemRequest, RequestDesk.NotProposed> { .failure(.init(why: why)) }
        guard reviews.allSatisfy({ $0.binding.task == task }) else { return no("one card reviews the deliverables of one task") }
        guard Set(reviews.map(\.binding.key)).count == reviews.count else { return no("the keys of a review are unique in one card") }
        guard let entry = RegistroStore(paths: paths).state()[task], entry.item.owner.project == project else { return no("\(task) is not an item of \(project)") }
        let (review, plans) = try Store.open(paths).read { tx in
            (try Self.requirement(task, tx), try tx.query("SELECT DISTINCT p.path AS path FROM planRuns p JOIN executions e ON e.id = p.execution WHERE e.item = ?", [.text(task)]).compactMap { $0["path"]?.text })
        }
        guard let review else { return no("\(task) asks for no review") }
        for (_, binding, target) in reviews {
            guard review.slots.contains(where: { $0.key == binding.key }) else { return no("\(binding.key) is none of what \(task) asks to review: \(review.slots.map(\.key).joined(separator: ", "))") }
            guard let target, target.kind == .file || target.kind == .commit else { return no("\(binding.key): a review is of a file or a commit, in its target") }
            if target.kind == .file, let path = target.path, plans.contains(path) { return no("\(binding.key): a review is of what the work made, not of its plan") }
        }
        return .success(request.stamped(review.hash))
    }

    enum Held: Equatable { case go, again(String), refused(String) }

    /// In the write that opens a card: one waits for each deliverable, and at most ten for a task.
    /// The same card under another key is the one that waits, and that key is remembered.
    static func hold(_ request: ItemRequest, _ row: Engine.Request, owns: (String) -> Bool, _ tx: StoreTransaction, now: Date) throws -> Held {
        let reviews = request.reviews
        guard let task = reviews.first?.binding.task else { return .go }
        guard let review = try requirement(task, tx), reviews.allSatisfy({ $0.binding.hash == review.hash }) else { return .refused("what \(task) asks to review changed: read it again") }
        let keys = Set(reviews.map(\.binding.key))
        let pending = try tx.query("SELECT DISTINCT c.item AS item FROM reviewCards c JOIN requests r ON r.item = c.item WHERE c.task = ? AND r.state = 'pending'", [.text(task)]).compactMap { $0["item"]?.text }
        for item in pending {
            guard let other = try tx.get(Engine.Request.self, item) else { continue }
            let judged = ItemRequest.rows(other.result)
            let waiting = try tx.query("SELECT slot, thing FROM reviewCards WHERE item = ?", [.text(item)])
                .filter { $0["thing"]?.text.map { judged[$0] == nil } ?? true }.compactMap { $0["slot"]?.text }
            guard !keys.isDisjoint(with: waiting) else { continue }
            guard owns(item), other.kind == row.kind, other.payload == row.payload, other.sourceComment == row.sourceComment else {
                return .refused("\(item) waits for the person's review of \(keys.intersection(waiting).sorted().joined(separator: ", ")) already")
            }
            return try alias(row, item, tx, now: now)
        }
        return pending.count < RequiredReview.maxSlots ? .go : .refused("\(pending.count) reviews of \(task) wait for the person already")
    }

    private static func alias(_ row: Engine.Request, _ item: String, _ tx: StoreTransaction, now: Date) throws -> Held {
        guard let key = row.idempotencyKey else { return .again(item) }
        let known = try tx.query("SELECT COUNT(*) AS n FROM requestAliases WHERE item = ?", [.text(item)]).first?["n"]?.int ?? 0
        guard known < RequiredReview.maxAliases else { return .refused("\(item) was asked again under \(known) other keys: it waits for the person") }
        try tx.query("INSERT INTO requestAliases (project, key, item, at) VALUES (?, ?, ?, ?)", [.text(row.project), .text(key), .text(item), .text(EngineRowCodec.stamp(now))])
        return .again(item)
    }

    /// The request another key of which this is, when it was asked again so.
    static func aliased(_ row: Engine.Request, _ tx: StoreTransaction) throws -> Engine.Request? {
        guard let key = row.idempotencyKey, let item = try tx.query("SELECT item FROM requestAliases WHERE project = ? AND key = ?", [.text(row.project), .text(key)]).first?["item"]?.text else { return nil }
        return try tx.get(Engine.Request.self, item)
    }

    static func keep(_ request: ItemRequest, _ item: String, _ tx: StoreTransaction) throws {
        for (thing, binding, _) in request.reviews {
            try tx.query("INSERT INTO reviewCards (item, task, slot, thing, hash) VALUES (?, ?, ?, ?, ?)",
                         [.text(item), .text(binding.task), .text(binding.key), thing.map(SQLValue.text) ?? .null, .text(binding.hash ?? "")])
        }
    }

    /// The task a card reviews for has ended: asked in the write of the verdict.
    static func isTaskClosed(_ item: String, _ tx: StoreTransaction) throws -> Bool {
        for task in try tx.query("SELECT DISTINCT task FROM reviewCards WHERE item = ?", [.text(item)]).compactMap({ $0["task"]?.text }) {
            if let state = try tx.get(Engine.Work.self, task)?.state, state == .done || state == .cancelled { return true }
        }
        return false
    }
}

extension ItemRequest {
    /// The verdicts a result has so far, by thing.
    static func rows(_ result: Engine.JSON?) -> [String: Engine.JSON] {
        guard case .object(let fields)? = result, case .array(let items)? = fields["items"] else { return [:] }
        return Dictionary(items.compactMap { item -> (String, Engine.JSON)? in
            guard case .object(let row) = item, case .string(let id)? = row["id"] else { return nil }
            return (id, item)
        }, uniquingKeysWith: { a, _ in a })
    }
}

/// `lampd item require`: the review a task needs, and where it stands.
public enum RequiredReviewCommand {
    public static func run(_ args: [String], paths: LampDPaths, asker: RequestAsker, now: Date) -> (output: Data, problem: String?) {
        let o = Options(args), desk = RequiredReviewDesk(paths: paths)
        guard let item = o.value("item") else { return (Data(), "item require needs --item") }
        do {
            if o.flag("none") || !o.values("deliverable").isEmpty {
                var next: RequiredReview?
                if !o.flag("none") {
                    let slots = o.values("deliverable").map { text -> Engine.JSON in
                        let parts = text.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                        return .object(["key": .string(parts[0]), "label": .string(parts.count > 1 ? parts[1] : parts[0])])
                    }
                    let read = RequiredReview.read(.object(["version": .number(1), "deliverables": .array(slots)]))
                    guard let made = read.review else { return (Data(), "not written:\n  " + read.problems.map(\.description).joined(separator: "\n  ")) }
                    next = made
                }
                if case .refused(let why) = try desk.require(next, of: item, by: asker, now: now) { return (Data(), why) }
            }
            guard let state = try desk.state(item) else { return (Data(#"{"required":false}"#.utf8) + Data("\n".utf8), nil) }
            let missing = state.missing.map { row -> [String: Any] in
                var out: [String: Any] = ["key": row.slot.key, "label": row.slot.label, "reason": row.reason.rawValue]
                if let item = row.item { out["item"] = item }
                return out
            }
            let out: [String: Any] = ["required": true, "satisfied": missing.isEmpty, "deliverables": state.review.slots.map { ["key": $0.key, "label": $0.label] }, "missing": missing]
            return (try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys, .withoutEscapingSlashes]) + Data("\n".utf8), nil)
        } catch { return (Data(), "\(error)") }
    }

    /// Why an agent may not say a task is done, or nil: the person's review of it is wanting.
    public static func settleRefusal(_ item: String?, paths: LampDPaths, asker: RequestAsker) -> String? {
        guard !asker.isPerson, let item else { return nil }
        do {
            if let why = try RequiredReviewDesk(paths: paths).refusal(item) { return "\(item) is not done: \(why)" }
            return try reviewRuleRefusal(item, paths: paths, asker: asker)
        } catch { return "\(item): its review cannot be read: \(error)" }
    }

    /// An agent that says work in review is done gives its verdict: the work's rule says whether it
    /// may (A-I27). An agent that is no role's run cannot be told from who handed it over.
    static func reviewRuleRefusal(_ item: String, paths: LampDPaths, asker: RequestAsker) throws -> String? {
        guard Store.exists(paths) else { return nil }
        return try Store.open(paths).read { tx -> String? in
            guard try tx.get(Engine.Work.self, item)?.state == .inReview else { return nil }
            var standing = try WorkReviewDesk.standing(tx, item)
            let me = asker.scope.flatMap(RequestDesk.agent)
            if me == nil, standing.policy == .notCreator { standing.requester = nil }
            return WorkReviewRule.refusal(.agent(me ?? "an agent"), standing).map { "\(item) is in review: \($0) (\(WorkReviewRule.code))" }
        }
    }
}
