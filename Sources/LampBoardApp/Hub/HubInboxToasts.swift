import AppKit
import Combine
import Foundation
import LampBoardCore
import UserNotifications

/// The Inbox's notifications (A-U19): what is addressed to the person by name, new in To do,
/// told once, never the item on screen. A click opens the item. Off with the panel's switch.
@MainActor
final class HubInboxToasts {
    private var planner = InboxToasts()
    private var watch: AnyCancellable?
    /// The item a notification's click opens: set where the Hub is made.
    static var open: ((String) -> Void)?
    static let key = "inboxItem"
    /// At most this many at once: a machine that comes back with ten is one look, not ten.
    static let atOnce = 3

    /// - Parameters:
    ///   - enabled: the person's switch for notifications.
    ///   - onScreen: the item open in front of the person, when the Inbox is visible.
    init(inbox: HubInboxFeed, enabled: @escaping () -> Bool, onScreen: @escaping () -> String?) {
        watch = inbox.$inbox.receive(on: RunLoop.main).sink { [weak self] payload in
            guard let self else { return }
            let due = self.planner.arrived(InboxList.rows(payload), onScreen: onScreen())
            guard enabled(), Bundle.main.bundleIdentifier != nil else { return }
            for row in due.prefix(Self.atOnce) { Self.post(row) }
            if due.count > Self.atOnce { Self.more(due.count - Self.atOnce) }
        }
    }

    static func post(_ row: RegistroInboxJSON.RowPayload) {
        let content = UNMutableNotificationContent()
        content.title = row.project
        content.body = row.title
        if let why = InboxClose.why(row) { content.subtitle = why }
        content.sound = .default
        content.userInfo = [key: row.id]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "lampboard.inbox.\(row.id)", content: content, trigger: nil)) { error in
            if let error { Task { @MainActor in Diagnostics.log("inbox notification NOT delivered: \(error.localizedDescription)") } }
        }
    }

    static func more(_ count: Int) {
        let content = UNMutableNotificationContent()
        content.title = "LampBoard"
        content.body = "\(count) more need\(count == 1 ? "s" : "") you in the Inbox"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "lampboard.inbox.more", content: content, trigger: nil)) { _ in }
    }
}
