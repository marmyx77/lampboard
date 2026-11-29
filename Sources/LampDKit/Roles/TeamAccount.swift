import Foundation
import LampBoardCore

/// Which folder an account's name is on this machine (T-H15): the person's own map, by
/// which a team's account is the one its runs sign in with.
public enum TeamAccount {

    static func file(_ paths: LampDPaths) -> String { paths.configDirectory + "/accounts.json" }

    /// Names and absolute folders; what is not that is not read.
    public static func known(_ paths: LampDPaths) -> [String: String] {
        guard let data = FileManager.default.contents(atPath: file(paths)), let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map.filter { $0.value.hasPrefix("/") }
    }

    /// The folder a team's entry runs with after its account was said: the one it had while
    /// the account is the same.
    static func folder(_ account: String, previous: TeamsConfig.Team?, paths: LampDPaths) -> String? {
        if let previous, previous.account == account || (previous.account == nil && account == "default") { return previous.configDir }
        return account == "default" ? nil : known(paths)[account]
    }

    /// What is to be said of a team's account; nil when it is the one its runs use.
    static func note(_ team: TeamsConfig.Team, paths: LampDPaths) -> String? {
        guard let account = team.account, account != "default", team.configDir == nil else { return nil }
        return "account \(account) has no folder on this machine: its roles run on the default account (lampd team account --name \(account) --folder <folder>)"
    }

    /// `lampd team account`: the map, read by anybody and changed by the person. The teams
    /// on that account run with its folder from then on.
    public static func set(paths: LampDPaths, name: String?, folder: String?, forget: Bool, caller: Caller) -> TeamCommand.Output {
        guard let name else {
            let map = known(paths)
            return .init(text: map.isEmpty ? "no account has a folder here: the default one alone" : map.sorted { $0.key < $1.key }.map { "\($0.key)  \($0.value)" }.joined(separator: "\n"), code: 0)
        }
        if case .agent(let why) = caller { return .init(text: "an account's folder is the person's to say (\(why))", code: 2) }
        guard name != "default", TeamAction.isName(name) else { return .init(text: "\(name) is not an account's name: the default one has no folder to say", code: 2) }
        guard forget != (folder != nil) else { return .init(text: "team account --name n --folder f | --forget", code: 2) }
        if let folder {
            var isFolder: ObjCBool = false
            guard folder.hasPrefix("/"), FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else {
                return .init(text: "\(folder) is not a folder of this machine", code: 2)
            }
        }
        do {
            try LampDPaths.makeDirectory(paths.configDirectory)
            try FileLock.with(file(paths) + ".lock") {
                var map = known(paths)
                map[name] = folder
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
                try AtomicFile.write(try encoder.encode(map), to: file(paths))
            }
            let touched = try TeamCommand.updateTeams(paths) { config -> [String] in
                let on = config.projects.filter { $0.value.account == name }.keys.sorted()
                for project in on { config.projects[project] = config.projects[project]?.on(configDir: folder) }
                return on
            }
            return .init(text: (folder.map { "\(name): \($0)" } ?? "\(name) is forgotten") + (touched.isEmpty ? "" : "; runs of \(touched.joined(separator: ", ")) from now on"), code: 0)
        } catch { return .init(text: "\(error)", code: 1) }
    }
}
