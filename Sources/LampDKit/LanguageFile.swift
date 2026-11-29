import Foundation
import LampBoardCore

/// The language agents write to the person in, as this machine knows it: the
/// person's choice, kept with their other preferences, and what the Mac says
/// `system` is.
public enum LanguageFile {

    public static func chosen(_ paths: LampDPaths) -> String? { PreferencesFile(path: paths.preferencesFile).load().language?.value }

    /// The tag to ask agents for, or nil: none chosen and no Mac heard is no language.
    public static func tag(_ paths: LampDPaths) -> String? {
        ItemLanguage.tag(chosen: chosen(paths), mac: MacStateFile(path: paths.macStateFile).load().settings?.language)
    }

    public static func sentence(_ paths: LampDPaths) -> String? { ItemLanguage.sentence(tag(paths)) }

    /// Sets it; false when it is not one.
    public static func set(_ value: String, paths: LampDPaths, now: Date) throws -> Bool {
        var taken = false
        try PreferencesFile(path: paths.preferencesFile).update { taken = $0.setLanguage(value, at: now) }
        return taken
    }
}
