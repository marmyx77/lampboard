// The rule of the first answer, and its words, ported from Paperclip
// (github.com/paperclipai/paperclip), server/src/services/attention-already-closed.ts
// and ui/src/lib/attention-close.ts at dadbc495. MIT, Copyright (c) 2025
// Paperclip AI. Changed: one person, so devices and agents instead of users; what
// was answered is said with it. See Ported/PAPERCLIP.md.
import Foundation

/// An action on an item that was not taken: why, in words for the person, and a
/// code that stays the same when the words change (A-I34).
// theirs: server/src/services/attention-already-closed.ts#attentionAlreadyClosedError at dadbc495
// theirs: ui/src/lib/attention-close.ts#attentionAlreadyClosedText at dadbc495
public struct ItemRefusal: Codable, Equatable, Sendable {

    public enum Code: String, Codable, Sendable, CaseIterable {
        /// The action itself lacks something.
        case invalid
        case notFound = "not_found"
        /// Another device, or an agent, was first (A-A11).
        case alreadyAnswered = "already_answered"
        case closed
        /// The question changed after it was read (D200).
        case stale
        case nobodyToTell = "nobody_to_tell"
        case nothingToUndo = "nothing_to_undo"
        case undoExpired = "undo_expired"
        case noAct = "no_act"
        case stopped
        case notSplittable = "not_splittable"
        case missingFile = "missing_file"
        case noSuchStep = "no_such_step"
        case notPutOff = "not_put_off"
        case cannotReopen = "cannot_reopen"
        case nothingToTakeBack = "nothing_to_take_back"
        case nothingOnItsWay = "nothing_on_its_way"
        case bothOpen = "both_open"
        case checkCloses = "check_closes"
        /// A code of a later version: the words say it.
        case other

        public init(from decoder: Decoder) throws {
            self = Code(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
        }
    }

    public var item: String
    public var why: String
    public var code: Code?
    /// Who settled it, when, and what was answered.
    public var by: String?
    public var at: Date?
    public var answer: String?

    public init(item: String, why: String, code: Code? = nil, by: String? = nil, at: Date? = nil, answer: String? = nil) {
        self.item = item
        self.why = why
        self.code = code
        self.by = by
        self.at = at
        self.answer = answer
    }

    /// Why an answer to a closed item is not one; nil when it would be.
    public static func answering(_ entry: RegistroState.Entry, option: String?, text: String?, device: String, now: Date) -> ItemRefusal? {
        guard !entry.isOpen, let closed = entry.closed, !entry.takesAnotherAnswer(at: now) else { return nil }
        let by = entry.closedBy.map(ItemWords.device)
        guard closed.reason == .answered else {
            return ItemRefusal(item: entry.item.id, why: "it is closed already (\(closed.reason.rawValue.replacingOccurrences(of: "_", with: " "))): your words are kept here, not sent",
                               code: .closed, by: by, at: closed.at)
        }
        // The same press twice, from the same device: its answer is the one there.
        let said = entry.read(option: option, version: nil).option ?? text
        if entry.closedBy == device, said == entry.answer { return nil }
        let label = entry.answer.map { id in entry.item.options.first { $0.id == id }?.label ?? id }
        let from = by.map { " from \($0)" } ?? ""
        return ItemRefusal(item: entry.item.id, why: "already answered\(from)\(label.map { ": «\($0)»" } ?? ""): your words are kept here, not sent",
                           code: .alreadyAnswered, by: by, at: closed.at, answer: label)
    }
}

extension RegistroState.Entry {
    /// An answer that did not arrive in its time is replaced by a newer one.
    public func takesAnotherAnswer(at: Date) -> Bool {
        guard let closed else { return isOpen }
        guard closed.reason == .answered || closed.reason == .undone, !delivery.delivered else { return false }
        return at.timeIntervalSince(closed.at) >= ItemDelivery.patience
    }

    /// The words of an answer that came after another: kept, and sent nowhere.
    public func late(option: String?, text: String?, at: Date, device: String) -> ItemMessage? {
        let label = option.map { id in item.options.first { $0.id == read(option: id, version: nil).option }?.label ?? id }
        guard let words = label ?? text, !words.isEmpty else { return nil }
        return ItemMessage(id: "late-\(device)-\(Int(at.timeIntervalSince1970 * 1000))", by: "you", text: words, at: at, device: device, what: "late")
    }
}
