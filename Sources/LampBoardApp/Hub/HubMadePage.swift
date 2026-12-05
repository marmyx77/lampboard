import LampBoardCore
import SwiftUI

/// What «Made» shows: one project or all, one kind or all, one agent or all, the words searched,
/// everything or only what is starred, and how many pages of it (A-W11).
struct HubMadeLook: Equatable {
    var project: String?
    var kind: String?
    var agent: String?
    var search = ""
    var starred = false
    var pages = 1

    /// Whether anything narrows the list: its empty page says «Nothing matches.» then (m3).
    var narrowed: Bool { project != nil || kind != nil || agent != nil || !search.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The pages shown, each from the cursor the one before gave, and whether there is more.
    func shown(_ rows: [RegistroInboxJSON.RowPayload]) -> (groups: [ProductGallery.Group], next: Bool, why: String?) {
        let stars = ProductGallery.stars(rows)
        var groups: [ProductGallery.Group] = [], cursor: String?
        for _ in 0..<max(1, pages) {
            switch GalleryQuery.read(project: project, kind: kind, agent: agent, search: search, starred: starred, cursor: cursor) {
            case .failure(let invalid): return (groups, false, invalid.why)
            case .success(let query):
                let page = ProductGallery.page(rows, query, starred: stars)
                groups += page.groups
                cursor = page.next
            }
            if cursor == nil { break }
        }
        return (groups, cursor != nil, nil)
    }
}

/// «Made» (A-W11, m3): what the items the Inbox carries made, by item, newest first, a page at a
/// time, in cards three a row; one project, kind or agent, or what the person starred, card by card,
/// which their machine keeps.
struct HubMadePage: View {
    @ObservedObject var inbox: HubInboxFeed
    /// Each machine's projects: what a project taken away made is left out (`ProductGallery.kept`).
    var projects: [String: Set<String>] = [:]
    var openInbox: () -> Void = {}
    let openItem: (String) -> Void

    var body: some View {
        let rows = ProductGallery.kept(InboxList.rows(inbox.inbox), projects: projects)
        let all = ProductGallery(rows)
        let look = inbox.made
        let shown = look.shown(rows)
        VStack(spacing: 0) {
            // m3's `.crumb`: Inbox / Everything made.
            HStack(spacing: 8) {
                Button("Inbox", action: openInbox).buttonStyle(MockLinkStyle(size: 13, weight: .regular)).accessibilityIdentifier("hub.made.crumb")
                Text("/").css(13).foregroundStyle(HubPalette.muted)
                Text("Everything made").css(13, .semibold)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 24).frame(height: 53)
            .accessibilityValue(ProductWords.count(shown.groups.reduce(0) { $0 + $1.products.count }))
            CrewRule()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Everything made").tracking(-0.2).css(20, .bold)
                    Text("By agents, for tasks. Drafts and scraps are left out, and a file that is also a delivery appears once.")
                        .css(12).foregroundStyle(HubPalette.muted).padding(.top, 4)
                    HubMadeFilters(inbox: inbox, all: all).padding(.top, 10).padding(.bottom, 4)
                    if let why = shown.why ?? (inbox.saidBad ? inbox.said : nil) {
                        Text(why).css(13).foregroundStyle(InboxInk.redInk).padding(.top, 14).accessibilityIdentifier("hub.made.said")
                    }
                    if shown.groups.isEmpty, shown.why == nil {
                        Text(look.narrowed ? "Nothing matches." : look.starred ? "Nothing starred yet: star a card with ☆." : ProductGallery.empty).css(13)
                            .foregroundStyle(HubPalette.muted).padding(.top, 14).accessibilityIdentifier("hub.made.empty")
                    }
                    ForEach(shown.groups) { group in groupView(group) }
                    if shown.next {
                        Button("More") { inbox.made.pages += 1 }.buttonStyle(InboxButtonStyle()).padding(.top, 4)
                            .tooltip("More: the next page of what was made").accessibilityIdentifier("hub.made.more")
                    }
                }
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(HubPalette.window).foregroundStyle(HubPalette.ink)
        .accessibilityIdentifier("hub.made.page")
    }

    /// m3's `.h3` over its `.gal`: the item's title in capitals, its project and agents, then its cards.
    private func groupView(_ group: ProductGallery.Group) -> some View {
        let agents = group.products.compactMap(\.by).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Button { openItem(group.id) } label: { Text(group.title.uppercased()).tracking(0.66).css(11, .semibold) }
                    .buttonStyle(.plain).foregroundStyle(CrewInk.faint)
                    .tooltip("Open «\(group.title)» in the Inbox").accessibilityIdentifier("hub.made.item.\(group.id)")
                Text(([group.project] + agents).joined(separator: " · ")).css(11, .medium).foregroundStyle(CrewInk.faint)
            }
            MadeCardsLayout {
                ForEach(group.products) { product in
                    HubMadeCard(inbox: inbox, previews: inbox.previews, product: product, row: group.id) { openItem(group.id) }
                }
            }
        }
        .padding(.top, 10).padding(.bottom, 6)
    }
}

/// m3's `.gal`: as many cards a row as `MadeGrid` says fit, each as wide as the others, 8 apart.
struct MadeCardsLayout: SwiftUI.Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 690
        let (columns, cell) = grid(width)
        let heights = rowHeights(subviews, columns: columns, cell: cell)
        return CGSize(width: width, height: heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * CGFloat(MadeGrid.gap))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
        let (columns, cell) = grid(bounds.width)
        let heights = rowHeights(subviews, columns: columns, cell: cell)
        var y = bounds.minY
        for (r, row) in MadeGrid.rows(subviews.count, columns: columns).enumerated() {
            for (c, index) in row.enumerated() {
                let x = bounds.minX + CGFloat(c) * (cell + CGFloat(MadeGrid.gap))
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: cell, height: heights[r]))
            }
            y += heights[r] + CGFloat(MadeGrid.gap)
        }
    }

    private func grid(_ width: CGFloat) -> (Int, CGFloat) {
        let columns = MadeGrid.columns(width: Double(width))
        return (columns, max(0, (width - CGFloat(columns - 1) * CGFloat(MadeGrid.gap)) / CGFloat(columns)))
    }

    private func rowHeights(_ subviews: LayoutSubviews, columns: Int, cell: CGFloat) -> [CGFloat] {
        MadeGrid.rows(subviews.count, columns: columns).map { row in
            row.map { subviews[$0].sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }.max() ?? 0
        }
    }
}

/// The mock's row of filters (m3 «made»): Search, All projects, All kinds, All agents, Starred.
/// Each change starts again from the first page.
struct HubMadeFilters: View {
    @ObservedObject var inbox: HubInboxFeed
    let all: ProductGallery

    var body: some View {
        let look = inbox.made
        HStack(spacing: 8) {
            RecInput(placeholder: "Search", text: Binding(get: { look.search }, set: { inbox.made.search = $0; inbox.made.pages = 1 }), width: 150, id: "hub.made.search")
            RecSelect(options: [(value: "", title: "All projects")] + all.projects.map { (value: $0, title: $0) },
                      value: choice(\.project), id: "hub.made.project")
            RecSelect(options: [(value: "", title: "All kinds")] + all.kinds.map { (value: $0, title: ProductGallery.kindTitle($0)) },
                      value: choice(\.kind), id: "hub.made.kind")
            RecSelect(options: [(value: "", title: "All agents")] + all.agents.map { (value: $0, title: $0) },
                      value: choice(\.agent), id: "hub.made.agent")
            Button { inbox.made.starred.toggle(); inbox.made.pages = 1 } label: {
                HStack(spacing: 5) {
                    Image(systemName: look.starred ? "star.fill" : "star").font(.system(size: 11))
                    Text("Starred")
                }
            }
            .buttonStyle(RecButtonStyle(kind: look.starred ? .on : .plain, size: .small))
            .tooltip("Starred: only what you starred, last starred first")
            .accessibilityValue(look.starred ? "on" : "off").accessibilityIdentifier("hub.made.starred")
        }
    }

    /// One filter of the look as a menu's choice: empty is «All».
    private func choice(_ key: WritableKeyPath<HubMadeLook, String?>) -> Binding<String> {
        Binding(get: { inbox.made[keyPath: key] ?? "" }, set: { inbox.made[keyPath: key] = $0.isEmpty ? nil : $0; inbox.made.pages = 1 })
    }
}

/// One thing made, as m3's `.g` draws it: its thumbnail (a picture's own, fetched through its machine,
/// A-W13) or its kind's glyph, its name, its kind, and its own star. A click opens its link, or its item.
struct HubMadeCard: View {
    @ObservedObject var inbox: HubInboxFeed
    @ObservedObject var previews: HubProductPreviews
    let product: ItemReview.Product
    let row: String
    let openItem: () -> Void

    var body: some View {
        let preview = ProductPreview.thumbnail(product) == nil ? nil : previews.preview(product, row: row)
        let line = InboxItem.line(product)
        let starred = product.starredAt != nil
        HStack(alignment: .center, spacing: 9) {
            thumbnail(preview)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text(product.title).css(12.5, .semibold).foregroundStyle(HubPalette.ink).lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading).tooltip(product.title)
                    Button { inbox.act(row, .star, option: product.id, on: !starred) } label: {
                        Image(systemName: starred ? "star.fill" : "star").font(.system(size: 11))
                            .foregroundStyle(starred ? HubPalette.amber : CrewInk.faint).frame(width: 20, height: 16)
                    }
                    .buttonStyle(.plain).tooltip(starred ? "Unstar «\(product.title)»" : "Star «\(product.title)»")
                    .accessibilityLabel(starred ? "Unstar" : "Star").accessibilityValue(starred ? "on" : "off")
                    .accessibilityIdentifier("hub.made.star.\(product.id)")
                }
                Text(ProductGallery.cardKind(product)).css(11.5).foregroundStyle(HubPalette.muted).lineLimit(1)
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture { if let link = line.link { inbox.hands.open(link) } else { openItem() } }
        .tooltip(line.link.map { "Open \($0.absoluteString)" } ?? "Open its item in the Inbox")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(ProductGallery.cardKind(product)) \(product.title), \(line.status)" + (product.by.map { ", made by \($0)" } ?? ""))
        .accessibilityIdentifier("hub.product.\(product.id)")
    }

    /// m3's glyphs: a preview and a video play, a pull request links, a table is a grid, a package a box.
    static func glyph(_ product: ItemReview.Product) -> String {
        let glyphs = ["Preview": "play", "Video": "play", "Pull request": "link", "Table": "square.grid.2x2", "Package": "archivebox",
                      "Document": "doc.text", "Picture": "doc.text"]
        return glyphs[ProductGallery.cardKind(product)] ?? HubProductCard.symbol(product.kind)
    }

    /// m3's `.th`: 30 points, the picture itself when its machine gave its bytes.
    @ViewBuilder private func thumbnail(_ preview: HubProductPreviews.Shown?) -> some View {
        if case .picture(let image)? = preview {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityIdentifier("hub.product.thumbnail.\(product.id)")
        } else {
            Image(systemName: Self.glyph(product)).font(.system(size: 12)).foregroundStyle(HubPalette.muted)
                .frame(width: 30, height: 30).background(RoundedRectangle(cornerRadius: 6).fill(HubPalette.soft))
        }
    }
}
