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
        /// Given to another first (A-A09).
        case alreadyGiven = "already_given"
        /// A date gone by.
        case past
        case notArchived = "not_archived"
        case cannotWithdraw = "cannot_withdraw"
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

    /// Said under a lead of the app's («Not done»), as one sentence: its own full stop kept, never two (J4).
    public func said(_ lead: String) -> String {
        let why = why.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(lead): \(why)" + ([".", "!", "?"].contains(why.last.map(String.init) ?? "") ? "" : ".")
    }

    /// Why an answer is not taken, in `answerRefusal`'s words (D206), with its code and, of
    /// one settled, who settled it and what was answered; nil when it would be.
    public static func answering(_ entry: RegistroState.Entry, option: String?, text: String?, files: [String] = [], seq: Int?, device: String,
                                 stuck: Bool, now: Date) -> ItemRefusal? {
        guard let why = entry.answerRefusal(option: option, text: text, files: files, seq: seq, device: device, stuck: stuck, at: now) else { return nil }
        guard !entry.isOpen, !stuck, let closed = entry.closed else {
            let code: Code = entry.item.kind == .problem ? .checkCloses : .stale
            return ItemRefusal(item: entry.item.id, why: why, code: code)
        }
        // A picture alone has no words to keep.
        let kept = entry.late(option: option, text: text, at: now, device: device) == nil ? "" : "; your words are kept here, not sent"
        let label = entry.answer?.nilIfEmpty.map { ItemLog.label($0, entry) }
        return ItemRefusal(item: entry.item.id, why: why + kept, code: closed.reason == .answered ? .alreadyAnswered : .closed,
                           by: entry.closedBy.map(ItemWords.device), at: closed.at, answer: closed.reason == .answered ? label : nil)
    }
}

extension RegistroState.Entry {
    /// The words of an answer that came after another: kept, and sent nowhere.
    public func late(option: String?, text: String?, at: Date, device: String) -> ItemMessage? {
        let label = option.map { id in item.options.first { $0.id == read(option: id, version: nil).option }?.label ?? id }
        guard let words = label ?? text, !words.isEmpty else { return nil }
        return ItemMessage(id: "late-\(device)-\(Int(at.timeIntervalSince1970 * 1000))", by: "you", text: words, at: at, device: device, what: "late")
    }
}
