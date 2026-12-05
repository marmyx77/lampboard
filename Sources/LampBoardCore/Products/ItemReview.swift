// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: the review state of a work
// product (packages/shared/src/types/work-product.ts), the review card of
// server/src/services/stalled-review-decisions.ts, and the gallery of
// server/src/services/company-artifacts.ts. MIT, Copyright (c) 2025 Paperclip AI. Changed: one
// person reviews, so a piece of work in review waits on them at once and no stall is timed; the
// gallery is of what the Inbox carries, by item. See Ported/PAPERCLIP.md.
import Foundation

/// What an item's work and what it made say of their review (A-A18, A-W02), as `lampd` sends it
/// beside the row (`facts.review`, docs/10): absent, the machine did not say.
public struct ItemReview: Codable, Sendable, Hashable {

    /// One product of the item, as its card draws it (A-W13).
    public struct Product: Codable, Sendable, Hashable, Identifiable {
        public var id: String
        public var title: String
        /// `Engine.ProductType`.
        public var type: String
        /// `ProductState`, and its `review` read from it.
        public var status: String
        public var reviewState: String
        /// Where it leads: an `http` or `https` address, never a path.
        public var url: String?
        /// `ProductArt.Kind` and its label («PDF», «URL»).
        public var kind: String
        public var label: String
        public var file: String?
        public var updatedAt: Date
        /// The role whose run made it, when a run did (A-W11's agent filter).
        public var by: String?
        /// When the person starred this card on «Made» (A-W11, m3); absent, not starred.
        public var starredAt: Date?
        /// Where a file an agent delivered is on its machine: its folder and its path in it. The name alone could
        /// not be opened from another machine (real use, 4 December 2026).
        public var folder: String?
        public var path: String?

        public init(id: String, title: String, type: String, status: String, reviewState: String, url: String? = nil, kind: String, label: String,
                    file: String? = nil, updatedAt: Date, by: String? = nil, starredAt: Date? = nil) {
            self.id = id; self.title = title; self.type = type; self.status = status; self.reviewState = reviewState
            self.url = url; self.kind = kind; self.label = label; self.file = file; self.updatedAt = updatedAt; self.by = by
            self.starredAt = starredAt
        }

        // theirs: server/src/services/work-products.ts#toIssueWorkProduct at dadbc495
        public init(_ row: Engine.Product) {
            let art = ProductArt(row)
            self.init(id: row.id, title: row.title, type: row.type.rawValue, status: row.state.rawValue, reviewState: row.state.review,
                      url: ProductWords.link(row), kind: art.kind.rawValue, label: art.label, file: art.filename, updatedAt: row.updatedAt)
            let place = MarkdownProduct.place(row)
            (folder, path) = (place?.folder, place?.path)
        }
    }

    /// `WorkState`, when the item is a piece of work.
    public var work: String?
    public var role: String?
    public var products: [Product]
    /// What looks after the work in review besides the person, when something does (A-A18):
    /// `request`, `run`, `wake`, `monitor`, `recovery`.
    public var path: String?
    /// The request it is, when the path is one.
    public var pathItem: String?
    /// In review, and nothing looks after it: the person's verdict is all it waits for.
    public var stalled: Bool?
    /// When the person starred what it made on «Made» (A-W11); absent, not starred.
    public var starredAt: Date?
    /// The person's word the work comes from, by id, as its machine traces it through the work it is
    /// part of (J4): their first task, or a task they made of a proposal.
    public var fromYou: String?

    public init(work: String? = nil, role: String? = nil, products: [Product] = [], path: String? = nil, pathItem: String? = nil, stalled: Bool? = nil,
                starredAt: Date? = nil) {
        self.work = work
        self.role = role
        self.products = products
        self.path = path
        self.pathItem = pathItem
        self.stalled = stalled
        self.starredAt = starredAt
    }

    /// The kinds of path a review can have, as Paperclip's review attention names them.
    public enum Path: String, Sendable, CaseIterable { case request, run, wake, monitor, recovery }

    /// What a card lists: one line a thing, its latest. A file written again by a later run is
    /// still one file (real use, 4 December 2026, item 60: SALUTO.md was listed Active, Draft,
    /// Active), and so is a file the agent delivered that git or the folder saw too (item 86). The
    /// same file is its folder and path, else its name; a page, its address.
    public static func shown(_ products: [Product]) -> [Product] {
        func key(_ p: Product) -> String {
            if let path = p.path { return "path\u{1F}" + spot(p.folder, path) }
            if let url = p.url { return "url\u{1F}" + url }
            if let file = p.file { return "file\u{1F}" + file }
            return "title\u{1F}" + p.kind + "\u{1F}" + p.title
        }
        var latest: [String: Int] = [:]
        for (index, product) in products.enumerated() {
            let k = key(product)
            if let was = latest[k], products[was].updatedAt > product.updatedAt { continue }
            latest[k] = index
        }
        let kept = Set(latest.values)
        return products.enumerated().filter { kept.contains($0.offset) }.map(\.element)
    }

    /// A file's folder and path as one, without the `.` and the doubled `/` that say the same place.
    static func spot(_ folder: String?, _ path: String) -> String {
        ((folder ?? "") + "/" + path).split(separator: "/").filter { $0 != "." }.joined(separator: "/")
    }

    /// Nothing to say: no work and nothing made.
    public static func of(work: Engine.Work?, products: [Engine.Product]) -> ItemReview? {
        guard work != nil || !products.isEmpty else { return nil }
        return ItemReview(work: work?.state.rawValue, role: work?.role, products: products.map(Product.init))
    }

    /// The person's word is what it waits for: its work is in review, or, with no work, something
    /// it made is ready for a look. As `ReviewVerdict` takes it, and nothing else.
    // theirs: server/src/services/attention.ts#attentionService at dadbc495
    public var awaitsVerdict: Bool {
        // A review something else looks after is answered there: only a stalled one takes the verbs here.
        // theirs: server/src/services/attention.ts#attentionService (stalled reviews are inline-resolvable) at dadbc495
        if let work { return work == WorkState.inReview.rawValue && stalled != false }
        return products.contains { $0.status == ProductState.readyForReview.rawValue }
    }

    /// The three verbs a verdict is given with.
    public static let verbs: [RegistroAction.Verb] = [.approve, .requestChanges, .sendBack]
    /// Their words on the command line: `lampd item approve|request-changes|send-back`.
    public static let commandWords: [RegistroAction.Verb: String] = [.approve: "approve", .requestChanges: "request-changes", .sendBack: "send-back"]
}

/// A product's state in the words a card says it with.
public enum ProductStatusWords {
    public static func of(_ status: String) -> String {
        switch ProductState(rawValue: status) {
        case .draft?: return "Draft"
        case .active?: return "Active"
        case .readyForReview?: return "Waiting for your review"
        case .approved?: return "Approved"
        case .changesRequested?: return "Changes requested"
        case .merged?: return "Merged"
        case .closed?: return "Closed"
        case .failed?: return "Failed"
        case .archived?: return "Archived"
        case nil: return status
        }
    }

    /// Drawn as good, as asking, as bad, or plain.
    public enum Tone: String, Sendable { case good, asks, bad, plain }

    public static func tone(_ status: String) -> Tone {
        switch ProductState(rawValue: status) {
        case .approved?, .merged?: return .good
        case .readyForReview?: return .asks
        case .changesRequested?, .failed?: return .bad
        default: return .plain
        }
    }
}

/// «Made»: what the items the Inbox carries made, grouped by item (A-W11).
public struct ProductGallery: Sendable, Equatable {

    public struct Group: Sendable, Equatable, Identifiable {
        /// The row's id, with its machine.
        public var id: String
        public var title: String
        public var project: String
        public var products: [ItemReview.Product]
        public var latest: Date
        /// When the person starred the item whole, as `lampd item product star --item` does.
        public var starredAt: Date? = nil
    }

    public let groups: [Group]
    /// Every project that made something, for the filter, in order.
    public let projects: [String]
    /// Every role whose runs made something, for the agent filter, in order.
    public let agents: [String]
    /// The kinds of what was made, for the kind filter, in the order of `ProductArt.Kind`.
    public let kinds: [String]

    /// Noise is not shown: a draft is not made yet, and what was archived was put away (company-artifacts.ts).
    static let hidden: Set<String> = [ProductState.draft.rawValue, ProductState.archived.rawValue]

    // theirs: server/src/services/company-artifacts.ts#buildArtifactGroups at dadbc495
    /// - Parameters:
    ///   - project: only this project's; nil, all.
    ///   - search: words its title, its file's name or its item's title holds, whatever their case.
    ///   - agent: only what this role's runs made (theirs: `agentId`, the artifact's `createdByAgent`).
    public init(_ rows: [RegistroInboxJSON.RowPayload], project: String? = nil, kind: String? = nil, search: String = "", agent: String? = nil) {
        var seen: Set<String> = []
        var all: [Group] = [], projects: Set<String> = [], agents: Set<String> = [], kinds: Set<String> = []
        let words = search.trimmed.lowercased()
        for row in rows where seen.insert(row.id).inserted {
            let made = (row.facts?.review?.products ?? []).filter { !Self.hidden.contains($0.status) }
            guard !made.isEmpty else { continue }
            projects.insert(row.project)
            agents.formUnion(made.compactMap(\.by))
            kinds.formUnion(made.map(\.kind))
            if let project, row.project != project { continue }
            let kept = Self.once(made).filter { product in
                (kind == nil || product.kind == kind) && (agent == nil || product.by == agent)
                    && (words.isEmpty || [product.title, product.file ?? "", row.title].contains { $0.lowercased().contains(words) })
            }
            guard !kept.isEmpty else { continue }
            // theirs: server/src/services/company-artifacts.ts#sortArtifacts at dadbc495
            let sorted = kept.sorted { $0.updatedAt != $1.updatedAt ? $0.updatedAt > $1.updatedAt : $0.id > $1.id }
            all.append(Group(id: row.id, title: row.title, project: row.project, products: sorted, latest: sorted[0].updatedAt,
                             starredAt: row.facts?.review?.starredAt))
        }
        groups = all.sorted { $0.latest != $1.latest ? $0.latest > $1.latest : $0.id > $1.id }
        self.projects = projects.sorted()
        self.agents = agents.sorted()
        let order = ProductArt.Kind.allCases.map(\.rawValue)
        self.kinds = kinds.sorted { (order.firstIndex(of: $0) ?? order.count, $0) < (order.firstIndex(of: $1) ?? order.count, $1) }
    }

    // theirs: server/src/services/company-artifacts.ts (work product attachments deduplicated) at dadbc495
    /// A file that is also a product is one thing made: of products naming the same file on one
    /// item, the newest stands for it.
    static func once(_ made: [ItemReview.Product]) -> [ItemReview.Product] {
        var newest: [String: ItemReview.Product] = [:]
        for product in made {
            guard let file = product.file else { continue }
            if let known = newest[file], (known.updatedAt, known.id) >= (product.updatedAt, product.id) { continue }
            newest[file] = product
        }
        return made.filter { product in product.file.map { newest[$0]?.id == product.id } ?? true }
    }

    public var count: Int { groups.reduce(0) { $0 + $1.products.count } }

    /// A kind as the filter names it, as the mock's «All kinds» does (m3).
    public static func kindTitle(_ kind: String) -> String {
        let titles = ["document": "Document", "pdf": "PDF", "slides": "Slides", "sheet": "Table", "archive": "Package", "code": "Code",
                      "file": "File", "link": "Link", "image": "Picture", "video": "Video"]
        return titles[kind] ?? kind.prefix(1).uppercased() + kind.dropFirst()
    }

    /// What a card says it is (m3): a link by what it leads to, anything else by its kind.
    public static func cardKind(_ product: ItemReview.Product) -> String {
        let types = ["preview_url": "Preview", "pull_request": "Pull request", "runtime_service": "Service", "branch": "Branch", "commit": "Commit"]
        return types[product.type] ?? kindTitle(product.kind)
    }

    /// What the person starred, by row, with when: the item whole or any of its cards, the latest;
    /// what `page(_:_:starred:)` orders the starred view by.
    public static func stars(_ rows: [RegistroInboxJSON.RowPayload]) -> [String: Date] {
        var out: [String: Date] = [:]
        for row in rows {
            let review = row.facts?.review
            if let at = ([review?.starredAt] + (review?.products ?? []).map(\.starredAt)).compactMap({ $0 }).max() { out[row.id] = at }
        }
        return out
    }

    /// What the page says when there is nothing to show.
    public static let empty = "Nothing made yet in the items your Inbox carries."
}
