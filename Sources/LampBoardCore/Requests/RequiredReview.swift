// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/required-quality-review.ts and `requiredQualityReviewSchema` of
// packages/shared/src/validators/issue.ts at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a deliverable is a file or a commit at its version, the card is an item of its own,
// and what is asked lives beside the task. See Ported/PAPERCLIP.md.
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// What the person must have judged before a task is done (A-I41): each thing of a short list, by
/// a verdict of theirs on that exact version. No verdict is ever a permission to publish.
public struct RequiredReview: Sendable, Equatable {

    public struct Slot: Codable, Sendable, Equatable {
        public var key: String
        public var label: String
        public init(key: String, label: String) { self.key = key; self.label = label }
    }

    public static let version = 1
    /// How many a task may ask for, and how many cards of it may wait at once.
    public static let maxSlots = 10
    /// How many other keys of the same request are remembered.
    public static let maxAliases = 100

    public var slots: [Slot]
    public init(slots: [Slot]) { self.slots = slots }

    // theirs: packages/shared/src/validators/issue.ts#requiredQualityReviewSchema at dadbc495
    public static func read(_ json: Engine.JSON) -> (review: RequiredReview?, problems: [RequestProblem]) {
        var problems: [RequestProblem] = []
        guard let shape = RequestShape(json, "", strict: true, into: &problems) else { return (nil, problems) }
        if shape.whole("version", 1...1) == nil, !shape.has("version") { shape.fail("version", "is needed: 1") }
        let slots = shape.objects("deliverables", 1...maxSlots) { o, _ -> Slot in
            let key = o.text("key", max: 80, min: 1, needed: true, verbatim: true) ?? ""
            if o.has("key"), !isKey(key) { o.fail("key", "is a small letter, then small letters, digits, - and _") }
            return Slot(key: key, label: o.text("label", max: 120, min: 1, needed: true) ?? "")
        }
        shape.unique("deliverables", slots.map(\.key), field: "key", "each deliverable has its own key")
        shape.finish()
        problems += shape.problems
        return (problems.isEmpty ? RequiredReview(slots: slots) : nil, problems)
    }

    static func isKey(_ text: String) -> Bool {
        let c = Array(text.utf8)
        guard let first = c.first, (0x61...0x7A).contains(first), c.count <= 80 else { return false }
        return c.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2D || $0 == 0x5F }
    }

    public var json: Engine.JSON {
        .object(["version": .number(Double(Self.version)), "deliverables": .array(slots.map { .object(["key": .string($0.key), "label": .string($0.label)]) })])
    }

    // theirs: server/src/services/required-quality-review.ts#qualityReviewRequirementHash at dadbc495
    /// What is asked, as one word: another label is another requirement, another order is not.
    public var hash: String {
        // Each with its length, so that nothing runs into the next.
        let text = slots.sorted { $0.key < $1.key }.map { "\($0.key.utf8.count):\($0.key)\($0.label.utf8.count):\($0.label)" }.joined()
        return SHA256.hash(data: Data("\(Self.version):\(text)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // theirs: server/src/services/required-quality-review.ts#assertQualityReviewPolicyMutation at dadbc495
    /// Who may put `next` where this is: an agent may ask for a review, and only the person
    /// changes or takes away one that is asked for.
    public static func changeRefusal(from before: RequiredReview?, to next: RequiredReview?, isPerson: Bool) -> String? {
        guard let before, before.hash != next?.hash, !isPerson else { return nil }
        return "only the person changes the review a task needs"
    }

    // MARK: where it stands

    public enum Reason: String, Sendable { case missing, pending, notApproved = "not_approved", stale }

    public struct Missing: Sendable, Equatable {
        public var slot: Slot
        public var reason: Reason
        public var item: String?
        public init(slot: Slot, reason: Reason, item: String? = nil) { self.slot = slot; self.reason = reason; self.item = item }
        public var words: String { "\(slot.label) (\(slot.key)): \(reason == .notApproved ? "not approved" : reason.rawValue)\(item.map { ", \($0)" } ?? "")" }
    }

    /// One thing of one card that was asked for a slot.
    public struct Card: Sendable, Equatable {
        public var item: String
        public var slot: String
        /// What was required when it was asked.
        public var hash: String
        public var state: RequestState
        /// The person's own word on it: nil while there is none.
        public var verdict: ItemVerdicts.Verdict?
        /// The person gave it, and no agent wrote it for them.
        public var isPersons: Bool
        public init(item: String, slot: String, hash: String, state: RequestState, verdict: ItemVerdicts.Verdict?, isPersons: Bool) {
            self.item = item; self.slot = slot; self.hash = hash; self.state = state; self.verdict = verdict; self.isPersons = isPersons
        }
    }

    // theirs: server/src/services/required-quality-review.ts#readRequiredQualityReview at dadbc495
    /// What is still wanting, each with why. Of a slot, the newest card alone speaks.
    /// - Parameters:
    ///   - cards: oldest first.
    ///   - isCurrent: what a card is about is as it was when it was asked.
    public func missing(_ cards: [Card], isCurrent: (Card) -> Bool) -> [Missing] {
        slots.compactMap { slot in
            guard let last = cards.last(where: { $0.slot == slot.key }) else { return Missing(slot: slot, reason: .missing) }
            let same = cards.filter { $0.item == last.item && $0.slot == slot.key }
            let reason: Reason?
            if same.count != 1 { reason = .notApproved } else if last.hash != hash { reason = .stale } else if last.verdict != .approve || !last.isPersons {
                reason = last.state == .pending && last.verdict == nil ? .pending : .notApproved
            } else { reason = isCurrent(last) ? nil : .stale }
            return reason.map { Missing(slot: slot, reason: $0, item: last.item) }
        }
    }

    public static func words(_ missing: [Missing]) -> String { "the person's review is wanting: " + missing.map(\.words).joined(separator: "; ") }

    /// The same, said to the person when their own word is refused for it: each thing by its name,
    /// no keys and no ids, and what they can do.
    public static func personWords(_ missing: [Missing]) -> String {
        let parts = missing.map { one -> String in
            switch one.reason {
            case .missing: return "\(one.slot.label) has not been put to you for review yet"
            case .pending: return "\(one.slot.label) waits for your verdict on its own card"
            case .notApproved: return "\(one.slot.label) is not approved"
            case .stale: return "\(one.slot.label) changed after you reviewed it"
            }
        }
        let next = missing.allSatisfy { $0.reason == .pending } ? "Give your verdict there first." : "Send it back, and its agent puts it to you."
        return "It needs your review first: \(parts.joined(separator: "; ")). \(next) Nothing was changed."
    }
}

/// Which deliverable of which task a card is of.
public struct ReviewBinding: Sendable, Equatable {
    public var key: String
    /// The item the work is.
    public var task: String
    /// What was required when it was asked: written by `lampd`, whatever is said.
    public var hash: String?

    public init(key: String, task: String, hash: String? = nil) { self.key = key; self.task = task; self.hash = hash }

    public static let field = "qualityReview"

    static func read(_ shape: RequestShape) -> ReviewBinding {
        let key = shape.text("key", max: 80, min: 1, needed: true, verbatim: true) ?? ""
        if shape.has("key"), !RequiredReview.isKey(key) { shape.fail("key", "is the key of a deliverable") }
        return ReviewBinding(key: key, task: shape.text("task", max: 200, min: 1, needed: true, verbatim: true) ?? "", hash: shape.text("requirementHash", max: 64, verbatim: true))
    }

    public var json: Engine.JSON {
        var out: [String: Engine.JSON] = ["key": .string(key), "task": .string(task)]
        if let hash { out["requirementHash"] = .string(hash) }
        return .object(out)
    }
}

extension ItemRequest {
    /// What it reviews, each with the thing it is, nil for the whole of it.
    public var reviews: [(thing: String?, binding: ReviewBinding, target: ItemTarget?)] {
        switch payload {
        case .confirmation(let ask): return ask.review.map { [(nil, $0, ask.target)] } ?? []
        case .verdicts(let list): return list.things.compactMap { thing in thing.review.map { (thing.id, $0, thing.target) } }
        case .questions, .checkbox, .tasks, .decision: return []
        }
    }

    /// With what was required written in each, waiting beside its sisters, and not overtaken by
    /// a word: only a verdict decides it.
    public func stamped(_ hash: String) -> ItemRequest {
        guard !reviews.isEmpty, case .object(var body) = json else { return self }
        func stamp(_ value: Engine.JSON) -> Engine.JSON {
            guard case .object(var fields) = value, case .object(var review)? = fields[ReviewBinding.field] else { return value }
            review["requirementHash"] = .string(hash)
            fields[ReviewBinding.field] = .object(review)
            return .object(fields)
        }
        body["supersedeOnUserComment"] = .bool(false)
        if case .array(let things)? = body["items"] { body["items"] = .array(things.map(stamp)) }
        if case .object(let whole) = stamp(.object(body)) { body = whole }
        var fields: [String: Engine.JSON] = ["kind": .string(kind.rawValue), "payload": .object(body)]
        if let title { fields["title"] = .string(title) }
        guard var out = ItemRequest.read(.object(fields), strict: false).request else { return self }
        (out.summary, out.idempotencyKey, out.sourceRun, out.sourceComment, out.subject) = (summary, idempotencyKey, sourceRun, sourceComment, subject)
        out.bundle = bundle
        out.continuation = .wakeAssignee
        out.parallel = true
        return out
    }
}
