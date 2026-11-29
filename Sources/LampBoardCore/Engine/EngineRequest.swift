import Foundation

/// What an agent asks of the person, and how it ended (A-I01).
public enum RequestState: String, EngineState {
    case pending, accepted, rejected, answered, cancelled, expired, failed

    public static let noun = "request"

    public enum Event: String, CaseIterable, Sendable {
        case accept, reject, answer, cancel, expire, fail
    }

    public static let moves: [Event: [RequestState: RequestState]] = [
        .accept: [.pending: .accepted, .accepted: .accepted],
        .reject: [.pending: .rejected, .rejected: .rejected],
        .answer: [.pending: .answered, .answered: .answered],
        .cancel: [.pending: .cancelled, .cancelled: .cancelled],
        .expire: [.pending: .expired, .expired: .expired],
        .fail: [.pending: .failed, .failed: .failed],
    ]
}

extension Engine {

    /// The five kinds, as Paperclip names them, and a choice with effects (A-D01).
    public enum RequestKind: String, Codable, Sendable, CaseIterable {
        case askUserQuestions = "ask_user_questions"
        case requestConfirmation = "request_confirmation"
        case requestCheckboxConfirmation = "request_checkbox_confirmation"
        case requestItemVerdicts = "request_item_verdicts"
        case suggestTasks = "suggest_tasks"
        case decision

        /// The words of the person's each kind takes. What the machine does —
        /// cancel, expire, fail — every kind takes.
        public var takes: Set<RequestState.Event> {
            let decided: Set<RequestState.Event>
            switch self {
            case .askUserQuestions, .decision: decided = [.answer]
            case .requestItemVerdicts: decided = [.answer, .reject]
            case .requestConfirmation, .requestCheckboxConfirmation, .suggestTasks: decided = [.accept, .reject]
            }
            return decided.union([.cancel, .expire, .fail])
        }

        public func after(_ state: RequestState, _ event: RequestState.Event) -> EngineMove<RequestState> {
            guard takes.contains(event) else { return .refused("a \(rawValue) does not take \(event.rawValue)") }
            return state.after(event)
        }

        public var defaultContinuation: Continuation { self == .requestConfirmation ? .none : .wakeAssignee }
    }

    public enum Continuation: String, Codable, Sendable, CaseIterable {
        case none
        case wakeAssignee = "wake_assignee"
        case wakeAssigneeOnAccept = "wake_assignee_on_accept"
    }

    /// The engine's side of an item that asks. The item — its title, its
    /// options, its page — is the Registro's and keeps its shape (docs/10); the
    /// payload here is what the kind adds.
    public struct Request: EngineRow {
        public static let table = "requests"
        public static let key = ["item"]
        public static let columns: [String: Column] = [
            "version": .int, "schemaVersion": .int, "payload": .json, "result": .json, "bound": .json,
            "resolvedAt": .date, "createdAt": .date, "updatedAt": .date,
        ]

        public var item: String
        public var project: String
        public var kind: RequestKind
        /// Of the payload: 1.
        public var schemaVersion: Int
        public var payload: JSON
        public var state: RequestState
        public var result: JSON?
        /// What it is about, at the version it was asked of (`RequestBound`).
        public var bound: JSON?
        public var continuation: Continuation
        /// Who may resolve it: `anyone`, `person`, a role.
        public var resolver: String
        public var addressee: String?
        public var sourceRun: String?
        public var sourceComment: String?
        public var idempotencyKey: String?
        public var resolvedBy: String?
        public var resolvedAt: Date?
        public var version: Int
        public var createdAt: Date
        public var updatedAt: Date

        public init(item: String, project: String, kind: RequestKind, payload: JSON, continuation: Continuation? = nil,
                    resolver: String = "anyone", sourceRun: String? = nil, idempotencyKey: String? = nil, at: Date) {
            self.item = item; self.project = project; self.kind = kind; schemaVersion = 1; self.payload = payload
            state = .pending; self.continuation = continuation ?? kind.defaultContinuation; self.resolver = resolver
            self.sourceRun = sourceRun; self.idempotencyKey = idempotencyKey
            version = 1; createdAt = at; updatedAt = at
        }
    }
}

/// What the work made, and where its review is (A-W01, A-W02).
public enum ProductState: String, EngineState {
    case draft, active
    case readyForReview = "ready_for_review"
    case approved
    case changesRequested = "changes_requested"
    case merged, closed, failed, archived

    public static let noun = "product"

    public enum Event: String, CaseIterable, Sendable {
        case activate
        case askReview = "ask_review"
        case approve
        case askChanges = "ask_changes"
        case merge, close, fail, reopen, archive
    }

    static let open: [ProductState] = [.draft, .active, .readyForReview, .approved, .changesRequested]

    public static let moves: [Event: [ProductState: ProductState]] = [
        .activate: [.draft: .active, .active: .active],
        .askReview: [.draft: .readyForReview, .active: .readyForReview, .changesRequested: .readyForReview, .readyForReview: .readyForReview],
        .approve: [.readyForReview: .approved, .changesRequested: .approved, .approved: .approved],
        .askChanges: [.readyForReview: .changesRequested, .approved: .changesRequested, .changesRequested: .changesRequested],
        .merge: [.draft: .merged, .active: .merged, .readyForReview: .merged, .approved: .merged, .changesRequested: .merged, .merged: .merged],
        .close: .all(open, to: .closed).also([.closed: .closed]),
        .fail: .all(open, to: .failed).also([.failed: .failed]),
        .reopen: [.closed: .active, .failed: .active],
        .archive: .all(open + [.merged, .closed, .failed], to: .archived).also([.archived: .archived]),
    ]

    /// Their `reviewState`, read from the state and never kept beside it.
    public var review: String {
        switch self {
        case .readyForReview: return "needs_review"
        case .approved, .changesRequested: return rawValue
        default: return "none"
        }
    }
}

extension Engine {

    public enum ProductType: String, Codable, Sendable, CaseIterable {
        case previewUrl = "preview_url"
        case runtimeService = "runtime_service"
        case pullRequest = "pull_request"
        case branch, commit, artifact, document
    }

    public struct Product: EngineRow {
        public static let table = "products"
        public static let key = ["id"]
        public static let columns: [String: Column] = [
            "version": .int, "isPrimary": .bool, "metadata": .json, "createdAt": .date, "updatedAt": .date,
        ]

        public var id: String
        public var item: String
        public var project: String
        public var type: ProductType
        public var provider: String
        /// With the provider, one product an item.
        public var externalId: String?
        public var title: String
        public var url: String?
        public var summary: String?
        public var state: ProductState
        /// `unknown`, `healthy`, `unhealthy`.
        public var health: String
        public var isPrimary: Bool
        public var metadata: JSON?
        public var run: String?
        public var version: Int
        public var createdAt: Date
        public var updatedAt: Date

        public init(id: String, item: String, project: String, type: ProductType, provider: String, externalId: String? = nil,
                    title: String, url: String? = nil, state: ProductState = .active, run: String? = nil, at: Date) {
            self.id = id; self.item = item; self.project = project; self.type = type; self.provider = provider
            self.externalId = externalId; self.title = title; self.url = url; self.state = state
            health = "unknown"; isPrimary = false; self.run = run
            version = 1; createdAt = at; updatedAt = at
        }
    }
}
