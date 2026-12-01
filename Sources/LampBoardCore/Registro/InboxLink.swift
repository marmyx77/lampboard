// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// ui/src/lib/attention-views.ts `parseAttentionView` (a view named by its link; the default when it
// names one this person cannot open) and the `/inbox/<view>` routes of ui/src/App.tsx. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: LampBoard's views (To do, Waiting, Done and Done's places), a URL
// scheme of the Mac's in place of a route, and an item opened by its id. See Ported/PAPERCLIP.md.
import Foundation

/// A link to a view of the Inbox, or to one item (A-U08):
///
///     lampboard://inbox                    To do, the default
///     lampboard://inbox/waiting            Waiting
///     lampboard://inbox/done/archived      Done, one of its places (kept, expired, archived, runs)
///     lampboard://inbox/archived           the same, said short
///     lampboard://inbox/item/<host>/<id>   one item, on its own view
///
/// Whatever it does not know opens the default, as theirs: a link never fails.
public struct InboxLink: Equatable, Sendable {
    public var view: ItemPlace.View
    /// Of Done: which of its places.
    public var place: InboxList.Place?
    /// One item, by its merged id (`host/id`).
    public var item: String?

    public init(view: ItemPlace.View = .todo, place: InboxList.Place? = nil, item: String? = nil) {
        self.view = view
        self.place = place
        self.item = item
    }

    public static let scheme = "lampboard"
    public static let host = "inbox"
    /// The views a link may name: the tabs of the Inbox.
    public static let views: [ItemPlace.View] = [.todo, .waiting, .done]

    /// What a URL asks for; nil when it is not a link to the Inbox at all.
    public static func of(_ url: URL) -> InboxLink? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == host else { return nil }
        return of(path: url.path)
    }

    /// The view a path names; the default for anything else.
    // theirs: ui/src/lib/attention-views.ts#parseAttentionView at dadbc495
    public static func of(path: String) -> InboxLink {
        let parts = path.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
        guard let first = parts.first?.lowercased() else { return InboxLink() }
        if first == "item" {
            let id = parts.dropFirst().joined(separator: "/")
            // A merged id is `host/id`: anything less is no item, and the default opens.
            return id.contains("/") && !id.hasPrefix("/") && !id.hasSuffix("/") ? InboxLink(item: id) : InboxLink()
        }
        if let place = InboxList.Place(rawValue: first), place != .kept { return InboxLink(view: .done, place: place) }
        guard let view = ItemPlace.View(rawValue: first), views.contains(view) else { return InboxLink() }
        guard view == .done else { return InboxLink(view: view) }
        return InboxLink(view: .done, place: parts.dropFirst().first.flatMap { InboxList.Place(rawValue: $0.lowercased()) } ?? .kept)
    }

    /// The link that opens this, as the Mac would hand it to somebody.
    public var url: URL {
        var path = item.map { "/item/" + $0 } ?? "/" + view.rawValue
        if item == nil, view == .done, let place, place != .kept { path += "/" + place.rawValue }
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = Self.host
        parts.path = path
        return parts.url ?? URL(string: "\(Self.scheme)://\(Self.host)")!
    }
}
