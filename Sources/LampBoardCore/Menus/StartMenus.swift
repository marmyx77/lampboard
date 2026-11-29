import Foundation

/// One start a menu offers (D188): a new conversation or a fork of the row's,
/// whether it outlives its terminal, the permission mode chosen for it, and the
/// account it signs in with.
public struct StartPlan: Equatable, Hashable, Sendable {
    public enum Kind: Equatable, Hashable, Sendable { case new, fork }

    public let kind: Kind
    /// In tmux, where it outlives the Hub; else it ends when its terminal closes (D168).
    public let keepsRunning: Bool
    /// The mode chosen for this one (D185, D202): bypass when skipping, Auto
    /// when that was chosen, Settings' when `nil`. What a launcher is given.
    public let permissions: NewSession.Permissions?
    /// The default account when `nil` (D187).
    public let account: NewSession.Account?

    public init(kind: Kind, keepsRunning: Bool = true, permissions: NewSession.Permissions? = nil, account: NewSession.Account? = nil) {
        self.kind = kind
        self.keepsRunning = keepsRunning
        self.permissions = permissions
        self.account = account
    }

    public init(kind: Kind, keepsRunning: Bool = true, skipping: Bool, account: NewSession.Account? = nil) {
        self.init(kind: kind, keepsRunning: keepsRunning, permissions: skipping ? .bypass : nil, account: account)
    }

    /// No permission asked, for this one (D185).
    public var skipping: Bool { permissions == .bypass }
}

/// A start as a menu names it.
public struct StartOffer: Equatable, Sendable {
    public let kind: StartPlan.Kind
    public let keepsRunning: Bool
    public let title: String

    public static let keepsRunning = StartOffer(kind: .new, keepsRunning: true, title: ActionName.keepsRunning.label)
    public static let endsWhenClosed = StartOffer(kind: .new, keepsRunning: false, title: ActionName.endsWhenClosed.label)
    public static let fork = StartOffer(kind: .fork, keepsRunning: true, title: ActionName.fork.label)
}

extension Menus {

    /// The starts a place offers (D188), in one shape wherever a session starts
    /// from a menu: a project in the Hub, a row, a conversation under a row.
    /// First its own starts; then the same skipping permissions; before that the
    /// same in Auto where Settings' mode, `startsIn`, is another (D202): where it is
    /// Auto its own starts are that already. Then, for each
    /// other account, the same again, skipping or not; and «New session here…»
    /// last, where the form takes a name, a folder typed or browsed, and any of
    /// these together. Before 2.4.7 a project offered the accounts but no way to
    /// skip permissions in one, a row offered neither, and the form was only in
    /// the panel's ⋯ (13 November 2026).
    public static func starts(_ offers: [StartOffer], accounts: [NewSession.Account], on host: String? = nil,
                              form: Bool = true, startsIn: NewSession.Permissions = .auto) -> [MenuEntry] {
        let suffix = host.map { " on \($0)" } ?? ""
        func items(_ mode: NewSession.Permissions?, _ account: NewSession.Account?) -> [MenuEntry] {
            offers.map { offer in
                .item(.start(StartPlan(kind: offer.kind, keepsRunning: offer.keepsRunning, permissions: mode, account: account)),
                      offer.title + suffix)
            }
        }
        func all(_ account: NewSession.Account?) -> [MenuEntry] {
            items(nil, account)
                + (startsIn == .auto ? [] : [.submenu(ActionName.inAuto.label, items(.auto, account))])
                + [.submenu(ActionName.skippingPermissions.label, items(.bypass, account))]
        }
        var entries = all(nil)
        for account in accounts { entries.append(.submenu(ActionName.startAs(account.name), all(account))) }
        if form { entries.append(.item(.newSessionHere, ActionName.newSessionHere.label)) }
        return entries
    }
}
