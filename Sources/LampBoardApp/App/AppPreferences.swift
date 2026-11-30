import Foundation
import LampBoardCore

/// What is remembered of LampBoard as an app (D194): whether it is in the Dock,
/// and where the Hub was. Apart from `Preferences.swift`, which is at the length
/// this project refuses.
extension Preferences {

    private enum AppKey {
        static let hidesFromDock = "app.hidesFromDock"
        static let keepsFloatingLights = "panel.keepsFloatingLights"
        static let hubPlace = "hub.place"
        static let hubSelection = "hub.selection"
        static let hubFullScreen = "hub.fullScreen"
        static let hubLastShown = "hub.lastShown"
        static let hubLastColumn = "hub.lastColumn"
        static let hubCloseSaid = "hub.closeSaid"
        static let updateAt = "app.updateAt"
        static let agentLanguage = "agents.language"
    }

    private var store: UserDefaults { Self.sharedDefaults }

    /// «Show LampBoard in the Dock»: on unless switched off.
    var showsInDock: Bool {
        get { !store.bool(forKey: AppKey.hidesFromDock) }
        nonmutating set { store.set(!newValue, forKey: AppKey.hidesFromDock) }
    }

    /// «Keep the floating lights while the Hub is open»: off.
    var keepsFloatingLights: Bool {
        get { store.bool(forKey: AppKey.keepsFloatingLights) }
        nonmutating set { store.set(newValue, forKey: AppKey.keepsFloatingLights) }
    }

    /// Where the Hub is, written as it changes. A version without it had no Hub
    /// to restore.
    var hubPlace: HubPlace {
        get { store.string(forKey: AppKey.hubPlace).flatMap(HubPlace.init(rawValue:)) ?? .closed }
        nonmutating set {
            guard newValue != hubPlace else { return }
            store.set(newValue.rawValue, forKey: AppKey.hubPlace)
        }
    }

    /// What the Hub was on: a conversation, the Inbox, Today, or a project.
    var hubSelection: HubSelection? {
        get { store.string(forKey: AppKey.hubSelection).flatMap(HubSelection.init(stored:)) }
        nonmutating set {
            guard newValue != hubSelection else { return }
            store.set(newValue?.stored, forKey: AppKey.hubSelection)
        }
    }

    var hubFullScreen: Bool {
        get { store.bool(forKey: AppKey.hubFullScreen) }
        nonmutating set { store.set(newValue, forKey: AppKey.hubFullScreen) }
    }

    var hubLastShown: Bool {
        get { store.bool(forKey: AppKey.hubLastShown) }
        nonmutating set { store.set(newValue, forKey: AppKey.hubLastShown) }
    }

    var hubLastColumn: String? {
        get { store.string(forKey: AppKey.hubLastColumn) }
        nonmutating set { store.set(newValue, forKey: AppKey.hubLastColumn) }
    }

    /// «Language agents write to you in»: chosen here or on another device, with its
    /// date; nil while nobody ever chose.
    var agentLanguage: RowPreferences.Stamped<String>? {
        get {
            guard let kept = store.dictionary(forKey: AppKey.agentLanguage), let value = kept["value"] as? String, let at = kept["at"] as? Date else { return nil }
            return RowPreferences.Stamped(value, at: at)
        }
        nonmutating set {
            guard newValue != agentLanguage else { return }
            store.set(newValue.map { ["value": $0.value, "at": $0.at] }, forKey: AppKey.agentLanguage)
        }
    }

    /// This Mac's own languages, the first its own: what «system» means.
    static var macLanguages: [String] { Locale.preferredLanguages }

    /// The first close of the Hub was explained.
    var hubCloseSaid: Bool {
        get { store.bool(forKey: AppKey.hubCloseSaid) }
        nonmutating set { store.set(newValue, forKey: AppKey.hubCloseSaid) }
    }

    /// When an update quit this app to come back as the new one.
    var updateAt: Date? {
        get { store.object(forKey: AppKey.updateAt) as? Date }
        nonmutating set { store.set(newValue, forKey: AppKey.updateAt) }
    }
}
