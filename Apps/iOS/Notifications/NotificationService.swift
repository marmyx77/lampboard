import Foundation
import LampBoardCore
import UserNotifications

/// The Notification Service Extension (§2.8, point 3): every alert the relay
/// delivers carries a placeholder in clear and the real text sealed in `lb.e`.
/// This opens it with the key of the pair it belongs to, drops what is old or
/// already shown, writes the real text, and gives a category — the actions —
/// only to what it could verify. The badge is the sum of every source's counts.
///
/// What it cannot verify stays the placeholder, with no actions and no sound:
/// iOS gives an extension no way to drop a notification (that needs an
/// entitlement LampBoard does not ask for), so the honest best is a quiet one
/// that offers nothing to act on.
final class NotificationService: UNNotificationServiceExtension {

    private var handler: ((UNNotificationContent) -> Void)?
    private var best: UNMutableNotificationContent?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        handler = contentHandler
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }
        best = content
        let sealed = (request.content.userInfo["lb"] as? [String: Any])?["e"] as? String
        let dressing = PushDressing.dress(sealed: sealed, vault: .shared(), at: Date())
        NotificationDressingWriter.apply(dressing, to: content)
        PushLog.write(dressing)
        contentHandler(content)
    }

    /// Out of time: what was there, bare — never the half-made one.
    override func serviceExtensionTimeWillExpire() {
        if let handler, let best {
            NotificationDressingWriter.apply(.placeholder("out of time"), to: best)
            handler(best)
        }
    }
}
