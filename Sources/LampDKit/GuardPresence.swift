import Foundation
import LampBoardCore

/// Whether the guard holds an agent that works in a folder: what it denies is
/// never named to that agent as a command to use.
public enum GuardPresence {

    /// The hook as Claude Code reads it: in the person's settings, or in those of
    /// the folder and the ones above it. A folder not known is taken as guarded.
    public static func isOn(folder: String?, paths: LampDPaths) -> Bool {
        guard let folder, folder.hasPrefix("/") else { return true }
        var files = [paths.claudeDirectory + "/settings.json"]
        var place = (folder as NSString).standardizingPath
        while place != "/", !place.isEmpty {
            files += [place + "/.claude/settings.json", place + "/.claude/settings.local.json"]
            place = (place as NSString).deletingLastPathComponent
        }
        return files.contains { path in
            guard let data = FileManager.default.contents(atPath: path) else {
                // There and not readable says nothing, and is taken as guarded.
                return FileManager.default.fileExists(atPath: path)
            }
            return String(decoding: data, as: UTF8.self).range(of: #"lampd[\\"' ]+guard\b"#, options: .regularExpression) != nil
        }
    }

    /// Whether the agent that works there may run `lampd item <verb>`.
    public static func allows(_ verb: String, folder: String?, paths: LampDPaths) -> Bool {
        guard isOn(folder: folder, paths: paths) else { return true }
        if case .allow = OnlyYouGuard.check(tool: "Bash", command: "lampd item \(verb) --item x",
                                            .init(stopped: false, away: false, settings: RegistroSwitches(paths: paths).guardSettings(cwd: folder))) { return true }
        return false
    }
}
