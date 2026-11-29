import Foundation
import LampBoardCore
import UIKit
import UserNotifications

/// What a notification does when the person touches it (§2.9, Q4): a tap opens
/// the session (amber and red in its terminal, a finished turn in its reading
/// view); «Don't alert me» silences that row on its machine.
///
/// Only a notification the extension verified carries a session: one it could
/// not vouch for has no category, so no action, and its tap opens the app.
///
/// There is no Allow on a notification before W12 (R3), and Deny comes with the
/// question itself: a row read from the session's file (every `lampd` row until
/// the hooks in W5) carries no question to deny, so its alert offers Open.
@MainActor
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {

    static let shared = NotificationRouter()

    static func categories() -> Set<UNNotificationCategory> {
        let open = UNNotificationAction(identifier: PushCategories.open, title: "Open",
                                        options: [.foreground, .authenticationRequired])
        let silence = UNNotificationAction(identifier: PushCategories.silence, title: "Don't alert me",
                                           options: [])
        return [
            UNNotificationCategory(identifier: PushCategories.waiting, actions: [open, silence], intentIdentifiers: [],
                                   options: [.hiddenPreviewsShowTitle]),
            UNNotificationCategory(identifier: PushCategories.session, actions: [open, silence], intentIdentifiers: [],
                                   options: [.hiddenPreviewsShowTitle]),
        ]
    }

    func install() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(Self.categories())
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        // The relay's challenge, should it ever arrive as a visible push (a
        // check's `simctl push` can deliver no other kind): answered, never shown.
        let info = notification.request.content.userInfo
        if RelayChallenge(userInfo: info) != nil {
            _ = await PushRegistrar.shared.didReceiveRemote(info)
            return []
        }
        return [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let verified = info["verified"] as? Bool ?? false
        let session = verified ? info["session"] as? String : nil
        let source = verified ? info["source"] as? String : nil
        let event = verified ? info["event"] as? String : nil
        let about = verified ? info["about"] as? String : nil
        let item = verified ? info["item"] as? String : nil
        let action = response.actionIdentifier
        await MainActor.run {
            switch action {
            case PushCategories.silence:
                if let session, let source { AppModel.store.silence(session: session, sourceId: source) }
            case UNNotificationDefaultActionIdentifier, PushCategories.open:
                if let url = PushLink.url(sourceId: source, session: session, event: event, about: about, item: item) {
                    UIApplication.shared.open(url)
                }
            default:
                break
            }
        }
    }
}
