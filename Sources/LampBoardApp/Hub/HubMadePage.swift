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

/// «Made» (A-W11): what the items the Inbox carries made, by item, newest first, a page at a time;
/// one project, one agent, or what the person starred, which their machine keeps.
struct HubMadePage: View {
    @ObservedObject var inbox: HubInboxFeed
    let openItem: (String) -> Void

    var body: some View {
        let rows = InboxList.rows(inbox.inbox)
        let all = ProductGallery(rows)
        let look = inbox.made
        let shown = look.shown(rows)
        let stars = ProductGallery.stars(rows)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Made").css(13, .semibold)
                Text(ProductWords.count(shown.groups.reduce(0) { $0 + $1.products.count })).css(13).foregroundStyle(HubPalette.muted)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 24).frame(height: 53)
            CrewRule()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Everything made").tracking(-0.2).css(20, .bold)
                    Text("By agents, for tasks. Drafts and scraps are left out, and a file that is also a delivery appears once.")
                        .css(12.5).foregroundStyle(HubPalette.muted).padding(.top, 4)
                    HubMadeFilters(inbox: inbox, all: all).padding(.top, 12)
                    if let why = shown.why ?? (inbox.saidBad ? inbox.said : nil) {
                        Text(why).css(13).foregroundStyle(InboxInk.redInk).padding(.top, 18).accessibilityIdentifier("hub.made.said")
                    }
                    if shown.groups.isEmpty, shown.why == nil {
                        Text(look.narrowed ? "Nothing matches." : look.starred ? "Nothing starred yet: star an item's work with ☆." : ProductGallery.empty).css(13)
                            .foregroundStyle(HubPalette.muted).padding(.top, 18).accessibilityIdentifier("hub.made.empty")
                    }
                    ForEach(shown.groups) { group in groupView(group, starred: stars[group.id] != nil) }
                    if shown.next {
                        Button("More") { inbox.made.pages += 1 }.buttonStyle(InboxButtonStyle()).padding(.top, 18)
                            .tooltip("More: the next page of what was made").accessibilityIdentifier("hub.made.more")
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

    private func groupView(_ group: ProductGallery.Group, starred: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button { star(group, on: !starred) } label: {
                    Image(systemName: starred ? "star.fill" : "star").font(.system(size: 12)).foregroundStyle(starred ? HubPalette.amberInk : HubPalette.muted)
                }
                .buttonStyle(.plain).tooltip((starred ? "Unstar what «" : "Star what «") + group.title + "» made")
                .accessibilityLabel(starred ? "Unstar" : "Star").accessibilityIdentifier("hub.made.star.\(group.id)")
                Button(group.title) { openItem(group.id) }.buttonStyle(MockLinkStyle(size: 13.5, weight: .semibold))
                    .accessibilityIdentifier("hub.made.item.\(group.id)")
                Text("· \(group.project) · \(ProductWords.count(group.products.count))").css(12).foregroundStyle(HubPalette.muted)
            }
            ForEach(group.products) { product in
                HubMadeCard(inbox: inbox, previews: inbox.previews, product: product, row: group.id)
            }
        }
        .padding(.top, 18)
    }

    /// Kept by the item's machine: the page shows it starred when that machine says so.
    private func star(_ group: ProductGallery.Group, on: Bool) { inbox.act(group.id, .star, on: on) }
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

/// One thing made, as the item's own card draws it: a picture with its thumbnail, fetched through
/// its machine as there (A-W13, m3); a table's rows stay on the item's page.
struct HubMadeCard: View {
    @ObservedObject var inbox: HubInboxFeed
    @ObservedObject var previews: HubProductPreviews
    let product: ItemReview.Product
    let row: String

    var body: some View {
        let preview = ProductPreview.thumbnail(product) == nil ? nil : previews.preview(product, row: row)
        HubProductCard(product: InboxItem.line(product), preview: preview) { inbox.hands.open($0) }
    }
}
