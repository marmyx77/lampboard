// Follows Paperclip's packages/shared/src/validators/issue.ts at dadbc495, the five
// interaction payloads. MIT, Copyright (c) 2025 Paperclip AI. See Ported/PAPERCLIP.md.
import Foundation

/// A form: one to sixty-four questions with one submit (A-I02, A-I03).
public struct QuestionSet: Sendable, Equatable {
    public static let schema = "lampboard.question_set.v1"

    public enum Mode: String, Sendable, CaseIterable {
        case single = "single_select"
        case multi = "multi_select"
        case text
    }

    public enum Input: String, Sendable, CaseIterable { case text, number, integer }

    public struct Option: Sendable, Equatable {
        public var id: String
        /// As it was written, spaces and all; `name` is it trimmed.
        public var label: String
        public var description: String?
        public var recommended: Bool
        public var name: String { label.trimmed }
    }

    /// A written alternative to the options.
    public struct Custom: Sendable, Equatable {
        public var label: String?
        public var placeholder: String?
    }

    public struct Validation: Sendable, Equatable {
        public var minLength: Int?
        public var maxLength: Int?
        public var pattern: String?
        public var input: Input?
        public var minimum: Double?
        public var maximum: Double?
    }

    public struct Question: Sendable, Equatable {
        public var id: String
        public var header: String?
        public var prompt: String
        public var help: String?
        public var required: Bool
        public var mode: Mode
        public var initialText: String?
        public var options: [Option]
        public var custom: Custom?
        public var validation: Validation?
    }

    public var title: String?
    public var description: String?
    public var submitLabel: String?
    public var questions: [Question]
}

/// A yes or a no, with its own labels and, when it says so, a reason for the no (A-I05).
public struct Confirmation: Sendable, Equatable {
    public var prompt: String
    public var acceptLabel: String?
    public var rejectLabel: String?
    public var rejectRequiresReason: Bool
    public var rejectReasonLabel: String?
    public var allowDeclineReason: Bool
    public var declineReasonPlaceholder: String?
    public var details: String?
    /// What to look at before answering: a web address.
    public var href: String?
    public var hrefLabel: String?
    /// What it is a yes of, at its version (A-I09).
    public var target: ItemTarget?
    /// The deliverable of a task it is a review of (A-I41).
    public var review: ReviewBinding?
}

/// Any of a known list, then a yes or a no (A-I06).
public struct CheckboxConfirmation: Sendable, Equatable {
    public struct Option: Sendable, Equatable {
        public var id: String
        public var label: String
        public var description: String?
    }

    public var ask: Confirmation
    public var options: [Option]
    public var defaults: [String]
    public var minSelected: Int
    public var maxSelected: Int?
}

/// A verdict for each of a list, in one sitting or more (A-I07).
public struct ItemVerdicts: Sendable, Equatable {
    public enum Verdict: String, Sendable, CaseIterable { case approve, reject, `defer` }

    public struct Thing: Sendable, Equatable {
        public var id: String
        public var label: String
        public var description: String?
        public var preview: String?
        public var href: String?
        public var target: ItemTarget?
        public var review: ReviewBinding?
    }

    public var prompt: String
    public var details: String?
    public var things: [Thing]
    public var verdicts: [Verdict]
    public var reasonOn: [Verdict]
    public var reasonLabel: String?
    public var allowBulkApprove: Bool
    public var target: ItemTarget?
}

/// Work proposed, as a tree (A-I01's fifth kind; what accepting makes is A-I08).
public struct SuggestedTasks: Sendable, Equatable {
    public struct Draft: Sendable, Equatable {
        public var key: String
        public var parent: String?
        public var title: String
        public var description: String?
        public var role: String?
    }

    public var drafts: [Draft]
}

/// What an agent asks of the person, whole: a kind, the fields they share, and its payload.
public struct ItemRequest: Sendable, Equatable {

    public enum Payload: Sendable, Equatable {
        case questions(QuestionSet)
        case confirmation(Confirmation)
        case checkbox(CheckboxConfirmation)
        case verdicts(ItemVerdicts)
        case tasks(SuggestedTasks)
        case decision(Decision)

        public var kind: Engine.RequestKind {
            switch self {
            case .questions: return .askUserQuestions
            case .confirmation: return .requestConfirmation
            case .checkbox: return .requestCheckboxConfirmation
            case .verdicts: return .requestItemVerdicts
            case .tasks: return .suggestTasks
            case .decision: return .decision
            }
        }
    }

    public var title: String?
    public var summary: String?
    public var idempotencyKey: String?
    public var continuation: Engine.Continuation
    public var sourceRun: String?
    public var sourceComment: String?
    /// What it is about: a newer request of the same kind by the same owner on the same
    /// subject takes its place (A-I12).
    public var subject: String?
    /// Beside the older one, not in its place.
    public var parallel: Bool
    /// The visit it is part of: `id`, `title`, `summary` (A-D11).
    public var bundle: Engine.JSON?
    public var payload: Payload
    /// The payload as it was written.
    public var json: Engine.JSON
    /// Who may answer it, as its agent asks (A-I20); nil, what its kind is when nobody asks.
    public var resolverPolicy: ResolverPolicy? = nil
    /// The one agent it is addressed to, `<project>/<role>` (A-I21): only it, or the person, answers.
    public var addressee: String? = nil

    /// A word of the person's on it takes its place (A-I11); no, unless it says so.
    public var supersedeOnWord: Bool { if case .object(let fields) = json { return fields["supersedeOnUserComment"] == .bool(true) }; return false }

    public var kind: Engine.RequestKind { payload.kind }
    public var bundleId: String? { if case .object(let fields)? = bundle, case .string(let id)? = fields["id"] { return id }; return nil }

    /// What the person reads as its title when it has none of its own.
    public var heading: String {
        if let title { return title }
        switch payload {
        case .questions(let set): return set.title ?? set.questions.first?.prompt.trimmed ?? ""
        case .confirmation(let ask): return ask.prompt
        case .checkbox(let box): return box.ask.prompt
        case .verdicts(let list): return list.prompt
        case .tasks(let tasks): return "\(tasks.drafts.count) proposed task\(tasks.drafts.count == 1 ? "" : "s")"
        case .decision(let decision): return decision.title
        }
    }
}
