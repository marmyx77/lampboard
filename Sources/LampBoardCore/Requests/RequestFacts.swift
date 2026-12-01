import Foundation

/// A request as an app reads it, beside its item's row (docs/10): what the form draws, and
/// what was answered so far. An app that predates it draws the item's plain choices.
public struct RequestFacts: Codable, Sendable, Hashable {
    /// The shape of this value. A reader that does not know the number draws no form.
    public static let version = 1

    public var v: Int
    /// `Engine.RequestKind` and `RequestState`, as words: one a reader does not know is skipped.
    public var kind: String
    public var state: String
    public var title: String?
    public var summary: String?
    /// The payload as it was written, its long texts cut (`cut`), or absent past the size of a line.
    public var payload: Engine.JSON?
    public var result: Engine.JSON?
    /// Something was left out or cut: the whole is `item.request`'s.
    public var cut: Bool?
    /// What it is about, at the version it was asked of: a list of `place` and `target`.
    public var bound: Engine.JSON?
    /// The run that asks is still at work: a yes is not taken yet, and a no is.
    public var preparing: Bool?
    /// The visit it is part of: `id`, `title`, `summary`.
    public var bundle: Engine.JSON?
    /// Of a decision, the items that moved since it was proposed: what is strict about them is not done.
    public var changed: [String]?
    /// The task whose run asked it: what one obligation of an approval and a review is about (A-A22).
    public var task: String?
    /// The role it is addressed to, as `project/role` (A-A07).
    public var addressee: String?
    /// Who may answer it, in words: lampd's, never guessed by an app (A-U05).
    public var mayAnswer: AudienceWords.Said?

    public init(v: Int = RequestFacts.version, kind: String, state: String, title: String? = nil, summary: String? = nil, payload: Engine.JSON? = nil,
                result: Engine.JSON? = nil, cut: Bool? = nil, bound: Engine.JSON? = nil, preparing: Bool? = nil, bundle: Engine.JSON? = nil, changed: [String]? = nil,
                task: String? = nil, addressee: String? = nil, mayAnswer: AudienceWords.Said? = nil) {
        self.task = task
        self.addressee = addressee
        self.mayAnswer = mayAnswer
        self.v = v
        self.kind = kind
        self.state = state
        self.title = title
        self.summary = summary
        self.payload = payload
        self.result = result
        self.cut = cut
        self.bound = bound
        self.preparing = preparing
        self.bundle = bundle
        self.changed = changed
    }

    /// Set aside by the person: out of the way, and still answerable.
    public var dismissed: Bool {
        guard case .object(let fields)? = result else { return false }
        return state == RequestState.pending.rawValue && fields["outcome"] == .string("dismissed")
    }

    /// One row's bytes, one text's characters, and what every row's forms may weigh together.
    public static let rowBudget = 24_000, textKept = 600, payloadBudget = 100_000

    /// The whole of a stored row (`RequestDesk`).
    /// - Parameter preparing: the run that asks is still at work.
    /// - Parameter creator: who asked it, by the name the person knows it by.
    public static func whole(_ row: Engine.Request, preparing: Bool = false, changed: [String]? = nil, creator: String? = nil) -> RequestFacts {
        guard case .object(let fields) = row.payload else { return RequestFacts(kind: row.kind.rawValue, state: row.state.rawValue) }
        func text(_ name: String) -> String? { if case .string(let value)? = fields[name] { return value }; return nil }
        return RequestFacts(kind: row.kind.rawValue, state: row.state.rawValue, title: text("title"), summary: text("summary"),
                            payload: fields["payload"], result: row.result, bound: row.bound,
                            preparing: preparing && row.state == .pending ? true : nil, bundle: fields["bundle"], changed: row.state == .pending ? changed : nil,
                            task: row.sourceRun.flatMap { $0.split(separator: "#").first.map(String.init) },
                            addressee: row.addressee,
                            mayAnswer: AudienceWords.said(ResolverPolicy.snapshot(column: row.resolver), creator: creator, addressee: row.addressee))
    }

    /// What travels beside a row.
    public func carried() -> RequestFacts {
        guard size > Self.rowBudget else { return self }
        var out = self
        out.cut = true
        out.payload = payload.map { Self.shortened($0) }
        out.result = result.map { Self.shortened($0) }
        if out.size > Self.rowBudget { out.bound = nil }
        if out.size > Self.rowBudget { out.payload = nil }
        if out.size > Self.rowBudget { out.result = nil }
        return out
    }

    /// With no form: where the line is full.
    public var bare: RequestFacts { RequestFacts(kind: kind, state: state, title: title, cut: true, preparing: preparing, bundle: bundle, changed: changed) }

    public var size: Int { (try? JSONEncoder().encode(self).count) ?? 0 }

    private static func shortened(_ json: Engine.JSON) -> Engine.JSON {
        switch json {
        case .string(let text): return .string(text.count > textKept ? String(text.prefix(textKept)) + "…" : text)
        case .array(let items): return .array(items.map(shortened))
        case .object(let fields): return .object(fields.mapValues(shortened))
        default: return json
        }
    }
}

/// A request asked for whole, from an offset: `v1`'s `item.request`, `MacToNode.request`.
/// It comes as a picture does, in pieces (`ItemPiece`): the JSON of `RequestFacts`.
public struct ItemRequestFetch: Codable, Equatable, Sendable {
    public var item: String
    public var offset: Int

    public init(item: String, offset: Int = 0) {
        self.item = item
        self.offset = offset
    }

    public var problem: String? {
        if !V1Validation.isSessionId(item) { return "not an item id" }
        return offset < 0 ? "not an offset" : nil
    }

    /// A piece of `whole`.
    public func piece(of whole: Data) -> ItemPiece {
        guard offset <= whole.count else { return ItemPiece(item: item, why: "not an offset of that request") }
        let part = whole.dropFirst(offset).prefix(ItemUpload.maxPiece)
        return ItemPiece(item: item, offset: offset, data: Data(part).base64EncodedString(), last: offset + part.count >= whole.count)
    }
}
