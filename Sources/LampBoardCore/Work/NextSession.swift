// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/heartbeat/run-state.ts at dadbc495, `resolveNextSessionState`,
// `buildExplicitResumeSessionOverride` and the canonical-id rules beside them.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: a session's params are a value, its
// codec a pair of functions; what was not said is an enum case, not `undefined`.
// See Ported/PAPERCLIP.md.
import Foundation

/// The session the next run takes up, from the run that just ended (E-S5). A run
/// that says its session is gone clears it; what it said of it wins over what was
/// known; an adapter whose ids have a form of their own never adopts another, and
/// keeps the one it had when the run did not succeed.
public enum NextSession {

    public typealias Params = [String: Engine.JSON]

    public struct State: Equatable, Sendable {
        public var params: Params?
        public var displayId: String?
        public var session: String?
        public init(params: Params? = nil, displayId: String? = nil, session: String? = nil) {
            self.params = params
            self.displayId = displayId
            self.session = session
        }
        public static let none = State()
    }

    /// Whether an adapter's session ids have a form: one that does not is not a session.
    public enum Form: String, Sendable, CaseIterable {
        case anything
        /// `20260601_141558_c861e4`, or a UUID.
        case dated

        public var isCanonical: Bool { self == .dated }

        public func accepts(_ session: String?) -> Bool {
            guard let session, !session.trimmed.isEmpty else { return false }
            guard isCanonical else { return true }
            return session.range(of: Self.datedPattern, options: .regularExpression) != nil
        }

        static let datedPattern = "\\A(?:[0-9]{8}_[0-9]{6}_[A-Za-z0-9_-]{4,}|[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\\z"
    }

    /// How an adapter writes a session down and shows it.
    public struct Codec: Sendable {
        public var displayId: @Sendable (Params?) -> String?
        public init(displayId: @escaping @Sendable (Params?) -> String? = { NextSession.id($0) }) { self.displayId = displayId }
        public static let plain = Codec()
    }

    /// A field of an adapter's result: not said at all, said to be nothing, or said.
    public enum Word<Value: Sendable & Equatable>: Sendable, Equatable {
        case unsaid
        case said(Value?)
        var isSaid: Bool { self != .unsaid }
        var value: Value? { if case .said(let v) = self { return v }; return nil }
    }

    /// What the run said of its session.
    public struct Said: Sendable {
        public var clear: Bool
        public var params: Word<Params>
        public var session: Word<String>
        public var displayId: Word<String>
        public init(clear: Bool = false, params: Word<Params> = .unsaid, session: Word<String> = .unsaid, displayId: Word<String> = .unsaid) {
            self.clear = clear
            self.params = params
            self.session = session
            self.displayId = displayId
        }
    }

    public static func id(_ params: Params?) -> String? {
        guard case .string(let text)? = params?["sessionId"] else { return nil }
        return text.trimmed.nilIfEmpty == nil ? nil : text
    }

    public static func params(_ session: String) -> Params { ["sessionId": .string(session)] }

    static func shown(_ id: String?, max: Int = 128) -> String? { id?.nilIfEmpty.map { String($0.prefix(max)) } }
    private static func word(_ text: String?) -> String? { text.flatMap { $0.trimmed.isEmpty ? nil : $0 } }
    private static func full(_ params: Params?) -> Params? { params.flatMap { $0.isEmpty ? nil : $0 } }
    private static func canonical(_ params: Params?, _ form: Form) -> Params? {
        guard let params = full(params) else { return nil }
        return !form.isCanonical || form.accepts(id(params)) ? params : nil
    }

    // theirs: server/src/services/heartbeat/run-state.ts#resolveNextSessionState at dadbc495
    public static func resolve(_ said: Said, form: Form = .anything, codec: Codec = .plain, succeeded: Bool, previous: State) -> State {
        if said.clear { return .none }
        guard form.isCanonical else { return plain(said, codec: codec, previous: previous) }

        let kept = canonical(previous.params, form)
        let before = { () -> State in
            let shownBefore = shown(id(kept) ?? (form.accepts(previous.displayId) ? previous.displayId : nil)
                                    ?? (form.accepts(previous.session) ? previous.session : nil))
            return State(params: kept, displayId: shownBefore,
                         session: id(kept) ?? shownBefore ?? (form.accepts(previous.session) ? previous.session : nil))
        }
        // A failed run's words may be prose that looks like an id.
        guard succeeded else { return before() }
        let explicit = said.params.isSaid ? canonical(said.params.value, form) : nil
        guard let session = id(explicit) ?? word(said.session.value).flatMap({ form.accepts($0) ? $0 : nil })
                ?? word(said.displayId.value).flatMap({ form.accepts($0) ? $0 : nil }) else { return before() }
        return State(params: params(session), displayId: shown(session), session: session)
    }

    private static func plain(_ said: Said, codec: Codec, previous: State) -> State {
        let saidSession = word(said.session.value)
        let usePrevious = !said.params.isSaid && !said.session.isSaid && !said.displayId.isSaid
        let candidate = said.params.isSaid ? said.params.value
            : said.session.isSaid ? saidSession.map(params) : previous.params
        let written = full(candidate)
        let display = shown(word(said.displayId.value) ?? codec.displayId(written) ?? id(written)
                            ?? (usePrevious ? previous.displayId : nil) ?? saidSession ?? (usePrevious ? previous.session : nil))
        return State(params: written, displayId: display,
                     session: saidSession ?? id(written) ?? display ?? (usePrevious ? previous.session : nil))
    }

    /// The session of a run chosen by the person: its own params when they are the
    /// ones kept for its piece of work, else its ids, after first and before.
    // theirs: server/src/services/heartbeat/run-state.ts#buildExplicitResumeSessionOverride at dadbc495
    public static func resuming(run: String, before: String?, after: String?, runParams: Params? = nil,
                                kept: (params: Params?, displayId: String?, run: String?)?, form: Form = .anything,
                                codec: Codec = .plain) -> (displayId: String?, params: Params?)? {
        let after = shown(after), before = shown(before)
        let wanted = form.isCanonical ? (form.accepts(after) ? after : form.accepts(before) ? before : nil) : after ?? before
        let ofRun = form.isCanonical ? canonical(runParams, form) : nil
        let ofWork = canonical(kept?.params, form)
        let shownKept = shown(form.isCanonical
            ? id(ofWork) ?? (form.accepts(kept?.displayId) ? kept?.displayId : nil)
            : kept?.displayId ?? codec.displayId(ofWork) ?? id(ofWork))
        let reuse = kept != nil && (!form.isCanonical || ofWork != nil)
            && (kept?.run == run || (wanted != nil && shownKept == wanted))
        let chosen: Params? = reuse ? ofWork : ofRun ?? wanted.map(params)
        let display = reuse ? shownKept : ofRun != nil ? shown(id(ofRun)) : wanted
        return display == nil && chosen == nil ? nil : (display, chosen)
    }
}
