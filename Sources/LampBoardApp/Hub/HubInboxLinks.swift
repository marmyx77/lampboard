import AppKit
import Foundation
import LampBoardCore

/// `lampboard://inbox/<view>` and `lampboard://inbox/item/<host>/<id>` (A-U08): the Hub opens on that
/// view of the Inbox, or on that item. What `InboxLink` does not know opens To do; nothing fails.
@MainActor
enum HubInboxLinks {
    /// What opens a link: set where the Hub is made. A link that comes before it waits for it.
    static var open: ((InboxLink) -> Void)? {
        didSet { if let open, let waiting { Self.waiting = nil; open(waiting) } }
    }
    private static var waiting: InboxLink?

    /// The URLs macOS handed the app: those of the Inbox are taken, the rest left.
    /// - Returns: whether one was.
    @discardableResult
    static func take(_ urls: [URL]) -> Bool {
        guard let link = urls.lazy.compactMap(InboxLink.of).last else { return false }
        Diagnostics.log("inbox link: \(link.url.absoluteString)")
        if let open { open(link) } else { waiting = link }
        return true
    }

    /// The feed shows what the link asks: the item on its own view, else the view and its place.
    static func show(_ link: InboxLink, on feed: HubInboxFeed) {
        if let item = link.item { return feed.open(item) }
        feed.show(link.view)
        if link.view == .done, let place = link.place { feed.show(place) }
    }
}
