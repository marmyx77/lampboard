import LampBoardCore
import SwiftUI

/// What «Made» shows: one project or all, one agent or all, everything or only what is starred,
/// and how many pages of it (A-W11).
struct HubMadeLook: Equatable {
    var project: String?
    var agent: String?
    var starred = false
    var pages = 1

    /// The pages shown, each from the cursor the one before gave, and whether there is more.
    func shown(_ rows: [RegistroInboxJSON.RowPayload]) -> (groups: [ProductGallery.Group], next: Bool, why: String?) {
        let stars = ProductGallery.stars(rows)
        var groups: [ProductGallery.Group] = [], cursor: String?
        for _ in 0..<max(1, pages) {
            switch GalleryQuery.read(project: project, agent: agent, starred: starred, cursor: cursor) {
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
                Toggle("Starred", isOn: Binding(get: { look.starred }, set: { on in inbox.made.starred = on; inbox.made.pages = 1 }))
                    .toggleStyle(.checkbox).tooltip("Starred: only what you starred, last starred first").accessibilityIdentifier("hub.made.starred")
                Picker("Agent", selection: Binding(get: { look.agent }, set: { inbox.made.agent = $0; inbox.made.pages = 1 })) {
                    Text("All agents").tag(String?.none)
                    ForEach(all.agents, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .pickerStyle(.menu).fixedSize().accessibilityIdentifier("hub.made.agent")
                Picker("Project", selection: Binding(get: { look.project }, set: { inbox.made.project = $0; inbox.made.pages = 1 })) {
                    Text("All projects").tag(String?.none)
                    ForEach(all.projects, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .pickerStyle(.menu).fixedSize().accessibilityIdentifier("hub.made.project")
            }
            .padding(.horizontal, 24).frame(height: 53)
            CrewRule()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Made").tracking(-0.2).css(20, .bold)
                    Text("What the items in your Inbox made, by item.").css(12.5).foregroundStyle(HubPalette.muted).padding(.top, 4)
                    if let why = shown.why ?? (inbox.saidBad ? inbox.said : nil) {
                        Text(why).css(13).foregroundStyle(InboxInk.redInk).padding(.top, 18).accessibilityIdentifier("hub.made.said")
                    }
                    if shown.groups.isEmpty, shown.why == nil {
                        Text(look.starred ? "Nothing starred yet: star an item's work with ☆." : ProductGallery.empty).css(13)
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
                HubProductCard(product: InboxItem.line(product)) { inbox.hands.open($0) }
            }
        }
        .padding(.top, 18)
    }

    /// Kept by the item's machine: the page shows it starred when that machine says so.
    private func star(_ group: ProductGallery.Group, on: Bool) { inbox.act(group.id, .star, on: on) }
}
