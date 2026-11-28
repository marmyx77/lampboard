import Foundation
import LampBoardCore
import UserNotifications

/// A withdraw (relay 1.1.0, §4.5): a silent push that takes away the alert of
/// one Registro item when the item leaves Needs you or Broken. Each such alert
/// came with an `apns-collapse-id`, which iOS keeps as the notification's
/// identifier, so the withdraw names it and the app removes it.
///
/// Only a push whose envelope opens with a paired machine's key takes anything
/// away: the relay vouches for the sender's capability, the envelope for the
/// machine. The counts it carries go on to the badge as any background push's.
enum PushWithdrawal {

    /// Removes the delivered alert the push names. True when it did.
    static func apply(_ userInfo: [AnyHashable: Any], vault: PushVault,
                      remove: ([String]) -> Void = { ids in
                          UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
                      }) -> Bool {
        guard let withdrawal = RelayWithdrawal(userInfo: userInfo), vault.open(withdrawal.envelope) != nil else { return false }
        remove([withdrawal.collapseId])
        return true
    }
}
