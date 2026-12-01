import LampBoardCore
import SwiftUI

/// What an item made, a card each (A-W13): its kind, its title, where it stands, and its link.
/// Only what its machine sent in `facts.review`.
struct HubInboxProducts: View {
    let products: [InboxItem.ProductLine]
    let open: (URL) -> Void

    var body: some View {
        if !products.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(ProductWords.count(products.count)).ink(11.5, .semibold).foregroundStyle(HubPalette.muted)
                ForEach(products) { HubProductCard(product: $0, open: open) }
            }
            .padding(.top, 16)
            .accessibilityElement(children: .contain).accessibilityIdentifier("hub.inbox.products")
        }
    }
}

struct HubProductCard: View {
    let product: InboxItem.ProductLine
    let open: (URL) -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 2) {
                Image(systemName: Self.symbol(product.kind)).font(.system(size: 14)).foregroundStyle(HubPalette.inkSoft)
                Text(product.label).ink(9, .semibold).foregroundStyle(HubPalette.muted).lineLimit(1)
            }
            .frame(width: 44, height: 40)
            .background(RoundedRectangle(cornerRadius: 7).fill(HubPalette.soft))
            VStack(alignment: .leading, spacing: 2) {
                Text(product.title).ink(13, .semibold).foregroundStyle(HubPalette.ink).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                HStack(spacing: 6) {
                    Text(product.status).ink(11.5, .medium).foregroundStyle(Self.ink(product.tone))
                    if let file = product.file { Text(file).ink(11.5).foregroundStyle(HubPalette.muted).lineLimit(1).truncationMode(.middle) }
                }
            }
            Spacer(minLength: 8)
            if let link = product.link {
                Button("Open") { open(link) }.buttonStyle(InboxButtonStyle(kind: .ghost)).help(link.absoluteString)
                    .accessibilityIdentifier("hub.product.open.\(product.id)")
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .inboxBox(HubPalette.panel, HubPalette.line2, radius: 9)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(product.label) \(product.title), \(product.status)")
        .accessibilityIdentifier("hub.product.\(product.id)")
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

/// «Made» (A-W11): what the items the Inbox carries made, by item, newest first; one project or all.
struct HubMadePage: View {
    @ObservedObject var inbox: HubInboxFeed
    let openItem: (String) -> Void
    @State private var project: String?

    var body: some View {
        let rows = InboxList.rows(inbox.inbox)
        let gallery = ProductGallery(rows, project: project)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Made").css(13, .semibold)
                Text(ProductWords.count(gallery.count)).css(13).foregroundStyle(HubPalette.muted)
                Spacer(minLength: 8)
                Picker("Project", selection: $project) {
                    Text("All projects").tag(String?.none)
                    ForEach(ProductGallery(rows).projects, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .pickerStyle(.menu).fixedSize().accessibilityIdentifier("hub.made.project")
            }
            .padding(.horizontal, 24).frame(height: 53)
            CrewRule()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Made").tracking(-0.2).css(20, .bold)
                    Text("What the items in your Inbox made, by item.").css(12.5).foregroundStyle(HubPalette.muted).padding(.top, 4)
                    if gallery.groups.isEmpty {
                        Text(ProductGallery.empty).css(13).foregroundStyle(HubPalette.muted).padding(.top, 18).accessibilityIdentifier("hub.made.empty")
                    }
                    ForEach(gallery.groups) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Button(group.title) { openItem(group.id) }.buttonStyle(MockLinkStyle(size: 13.5, weight: .semibold))
                                    .accessibilityIdentifier("hub.made.item.\(group.id)")
                                Text("· \(group.project) · \(ProductWords.count(group.products.count))").css(12).foregroundStyle(HubPalette.muted)
                            }
                            ForEach(group.products) { product in
                                HubProductCard(product: InboxItem.line(product)) { inbox.hands.open($0) }
                            }
                        }
                        .padding(.top, 18)
                    }
                }
                .frame(maxWidth: HubInboxItemView.widest, alignment: .leading)
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(HubPalette.window).foregroundStyle(HubPalette.ink)
        .accessibilityIdentifier("hub.made.page")
    }
}
