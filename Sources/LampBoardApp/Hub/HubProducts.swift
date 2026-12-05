import LampBoardCore
import SwiftUI

/// What an item made, a card each (A-W13): its kind, its title, where it stands, who made it, its
/// link, and a picture's thumbnail or a table's first rows, through its machine. Only what its
/// machine sent in `facts.review`. The card folds, and opens by itself when something new is made.
struct HubInboxProducts: View {
    @ObservedObject var feed: HubInboxFeed
    @ObservedObject var previews: HubProductPreviews
    let row: RegistroInboxJSON.RowPayload

    var body: some View {
        let made = ItemReview.shown(row.facts?.review?.products ?? [])
        if !made.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button { feed.productsOpen.toggle() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: feed.productsOpen ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                        Text(ProductWords.count(made.count)).ink(11.5, .semibold)
                    }
                    .foregroundStyle(HubPalette.muted).contentShape(Rectangle())
                }
                .buttonStyle(.plain).tooltip(feed.productsOpen ? "Fold what it made" : "Show what it made")
                .accessibilityIdentifier("hub.inbox.products.fold")
                if feed.productsOpen {
                    ForEach(made) { product in
                        let line = InboxItem.line(product)
                        HubProductCard(product: line, preview: previews.preview(product, row: row.id), open: { feed.hands.open($0) },
                                       openFile: line.opens.map { opens in { feed.hands.openMade(HubInboxFeed.split(row.id)?.host, opens.folder, opens.path) } })
                    }
                }
            }
            .padding(.top, 16)
            .accessibilityElement(children: .contain).accessibilityIdentifier("hub.inbox.products")
        }
    }
}

struct HubProductCard: View {
    let product: InboxItem.ProductLine
    var preview: HubProductPreviews.Shown?
    let open: (URL) -> Void
    /// A file an agent delivered, opened where it is: a double click on its name does the same.
    var openFile: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            line
            switch preview {
            case .table(let table)?: HubProductTable(table: table)
            case .refused(let why)?:
                Text(why).ink(11.5).foregroundStyle(HubPalette.muted).accessibilityIdentifier("hub.product.preview.\(product.id)")
            default: EmptyView()
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .inboxBox(HubPalette.panel, HubPalette.line2, radius: 9)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(product.label) \(product.title), \(product.status)" + (product.by.map { ", made by \($0)" } ?? ""))
        .accessibilityIdentifier("hub.product.\(product.id)")
    }

    private var line: some View {
        HStack(spacing: 10) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                if let openFile {
                    Text(product.title).ink(13, .semibold).foregroundStyle(HubPalette.ink).lineLimit(1).truncationMode(.middle)
                        .onTapGesture(count: 2) { openFile() }
                } else {
                    Text(product.title).ink(13, .semibold).foregroundStyle(HubPalette.ink).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                }
                HStack(spacing: 6) {
                    Text(product.status).ink(11.5, .medium).foregroundStyle(Self.ink(product.tone))
                    if let by = product.by { Text("by \(by)").ink(11.5).foregroundStyle(HubPalette.muted).lineLimit(1) }
                    if let file = product.file { Text(file).ink(11.5).foregroundStyle(HubPalette.muted).lineLimit(1).truncationMode(.middle) }
                }
            }
            Spacer(minLength: 8)
            if let link = product.link {
                Button("Open") { open(link) }.buttonStyle(InboxButtonStyle(kind: .ghost)).help(link.absoluteString)
                    .accessibilityIdentifier("hub.product.open.\(product.id)")
            } else if let openFile, let opens = product.opens {
                Button("Open") { openFile() }.buttonStyle(InboxButtonStyle(kind: .ghost)).help(opens.path)
                    .accessibilityIdentifier("hub.product.open.\(product.id)")
            }
        }
    }

    /// A picture's own thumbnail when its machine gave its bytes; else its kind's glyph.
    @ViewBuilder private var thumbnail: some View {
        if case .picture(let image)? = preview {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).frame(width: 64, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 7)).accessibilityIdentifier("hub.product.thumbnail.\(product.id)")
        } else {
            VStack(spacing: 2) {
                Image(systemName: Self.symbol(product.kind)).font(.system(size: 14)).foregroundStyle(HubPalette.inkSoft)
                Text(product.label).ink(9, .semibold).foregroundStyle(HubPalette.muted).lineLimit(1)
            }
            .frame(width: 44, height: 40)
            .background(RoundedRectangle(cornerRadius: 7).fill(HubPalette.soft))
        }
    }

    /// The system's symbol of its kind; a PDF's three bars are a page here.
    static func symbol(_ kind: String) -> String {
        ProductArt.Kind(rawValue: kind).flatMap { ProductArt(kind: $0).symbol } ?? "doc.richtext"
    }

    static func ink(_ tone: ProductStatusWords.Tone) -> Color {
        switch tone {
        case .good: return HubPalette.greenInk
        case .asks: return InboxInk.accentInk
        case .bad: return InboxInk.redInk
        case .plain: return HubPalette.muted
        }
    }
}

/// A table's first rows, as many as a card holds; the rest is the file's.
struct HubProductTable: View {
    let table: CsvPreview

    var body: some View {
        let columns = Array(table.columns.prefix(ProductPreview.shownColumns))
        let rows = table.rows.prefix(ProductPreview.shownRows)
        VStack(alignment: .leading, spacing: 4) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                GridRow { ForEach(columns.indices, id: \.self) { Text(columns[$0]).ink(11.5, .semibold).foregroundStyle(HubPalette.ink) } }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, cells in
                    GridRow { ForEach(columns.indices, id: \.self) { i in Text(i < cells.count ? cells[i] : "").ink(11.5).foregroundStyle(HubPalette.inkSoft) } }
                }
            }
            let more = table.rows.count > rows.count || table.isTruncated || table.columns.count > columns.count
            if more { Text("The first rows: open the file to see all of it.").ink(11).foregroundStyle(HubPalette.muted) }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(HubPalette.soft))
        .accessibilityElement(children: .combine).accessibilityIdentifier("hub.product.table")
    }
}
