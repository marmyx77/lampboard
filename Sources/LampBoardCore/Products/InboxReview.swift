// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: the stalled review's three
// verbs (ui/src/components/inbox, server/src/services/stalled-review-decisions.ts) and the work
// product card (ui/src/components/task-chat/RichWorkProductCard.tsx). MIT, Copyright (c) 2025
// Paperclip AI. Changed: one person reviews, so the card is in To do at once; the note of a
// request for changes is what the person wrote under the item. See Ported/PAPERCLIP.md.
import Foundation

// What an item's page says of its review and of what it made (A-A18, A-W13), from `facts.review`.
extension InboxItem {

    /// One product as its card draws it: what it is, what it is called, where it stands, where it leads.
    public struct ProductLine: Sendable, Equatable, Identifiable {
        public var id: String
        public var title: String
        /// «PDF», «URL», «CSV».
        public var label: String
        /// `ProductArt.Kind`.
        public var kind: String
        public var status: String
        public var tone: ProductStatusWords.Tone
        public var link: URL?
        public var file: String?
        /// The role whose run made it, said on the card (A-W11).
        public var by: String?
        /// The file to open where it is, when it is one an agent delivered.
        public var opens: Opens?
    }

    public struct Opens: Sendable, Equatable {
        public var folder: String
        public var path: String
        public init(folder: String, path: String) { (self.folder, self.path) = (folder, path) }
    }

    // theirs: ui/src/components/task-chat/RichWorkProductCard.tsx#RichWorkProductCard at dadbc495
    /// What the item made, newest last as it was made; drafts too, said as drafts.
    public var products: [ProductLine] { ItemReview.shown(facts?.review?.products ?? []).map(Self.line) }

    /// One product's card, wherever it is drawn: on its item, or in «Made».
    public static func line(_ product: ItemReview.Product) -> ProductLine {
        ProductLine(id: product.id, title: product.title, label: product.label, kind: product.kind,
                    status: ProductStatusWords.of(product.status), tone: ProductStatusWords.tone(product.status),
                    link: product.url.flatMap { ItemLink($0)?.address }, file: product.file, by: product.by,
                    opens: product.folder.flatMap { folder in product.path.map { Opens(folder: folder, path: $0) } })
    }

    /// The verdict is the person's to give now: its machine says so, and takes the three verbs.
    public var awaitsReview: Bool { facts?.review?.awaitsVerdict == true && ItemReview.verbs.allSatisfy(has) }

    // theirs: server/src/services/stalled-review-decisions.ts#stalledReviewDecisionService at dadbc495
    /// The box over a piece of work handed over for a look: approve it, ask for changes with the
    /// words written under it, or send it back as it is.
    var reviewBox: InboxTripBox? {
        guard awaitsReview else { return nil }
        let role = facts?.review?.role ?? facts?.ownerName ?? row.project
        let waiting = facts?.review?.products.filter { $0.status == ProductState.readyForReview.rawValue }.count ?? 0
        let title = facts?.review?.work == WorkState.inReview.rawValue ? "\(role) handed this over for your review"
            : "\(waiting) thing\(waiting == 1 ? "" : "s") \(role) made wait\(waiting == 1 ? "s" : "") for your review"
        return InboxTripBox(title: title,
                            buttons: [ItemButton(.approve, "Approve", style: .primary), ItemButton(.askChanges, "Request changes…"),
                                      ItemButton(.sendBack, "Send back", style: .ghost)],
                            text: "Approve marks it done. To ask for changes, write them in the field below first: \(role) gets your note. "
                                + "Send back returns it to \(role) as it is.")
    }

    /// What a press of «Request changes…» with nothing written says.
    public static let changesNeedNote = "Write what to change in the field below, then press Request changes again."
}
