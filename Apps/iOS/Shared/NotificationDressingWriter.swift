import Foundation
import UserNotifications

/// The dressing written onto a notification: the extension's last step, kept
/// here so the app's tests run it too.
enum NotificationDressingWriter {
    static func apply(_ dressing: PushDressing, to content: UNMutableNotificationContent) {
        content.title = dressing.title
        content.body = dressing.body
        content.categoryIdentifier = dressing.category
        content.threadIdentifier = dressing.thread
        content.sound = dressing.sound ? .default : nil
        switch dressing.level {
        case .timeSensitive: content.interruptionLevel = .timeSensitive
        case .active: content.interruptionLevel = .active
        case .passive: content.interruptionLevel = .passive
        }
        if let badge = dressing.badge { content.badge = NSNumber(value: badge) }
        var info: [AnyHashable: Any] = ["verified": dressing.verdict == "fresh"]
        if let source = dressing.sourceId { info["source"] = source }
        if let session = dressing.session { info["session"] = session }
        if let event = dressing.event { info["event"] = event }
        if let about = dressing.about { info["about"] = about }
        if let item = dressing.item { info["item"] = item }
        // The envelope stays out of what the app is handed: it was opened here.
        content.userInfo = info
    }
}

