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

    /// `lampd team account --json` (J3): the accounts a team may be put on here, the default
    /// first, each with its week as it was last read for its runs; nothing is asked of the provider.
    public static func list(paths: LampDPaths) -> TeamCommand.Output {
        func week(_ folder: String?) -> TeamAccounts.Week? {
            guard let kept = ExecutorWindows.load(ExecutorWindows.file(paths, account: CostAccounts.claude(folder))),
                  case .read(_, let week?) = kept.windows else { return nil }
            return TeamAccounts.Week(percent: week.percent, resetsAt: week.resetsAt)
        }
        let others = known(paths).sorted { $0.key < $1.key }.map { TeamAccounts.Account(name: $0.key, folder: $0.value, week: week($0.value)) }
        return .init(text: TeamAccounts(accounts: [.init(name: "default", week: week(nil))] + others).json, code: 0)
    }

    /// A project's team put on `name`, an account registered here, as the person's change (J7):
    /// in its file and teams.json, as team apply writes `account:`; then every task of it held on
    /// the old account's quota signs in from the new one. The ids of those, for the caller to resume.
    public static func move(paths: LampDPaths, project: String, name: String, now: Date) -> (out: TeamCommand.Output, held: [String]) {
        guard TeamAction.isName(project), TeamAction.isName(name) else { return (.init(text: "a project and an account are named by their names", code: 2), []) }
        guard name == "default" || known(paths)[name] != nil else {
            return (.init(text: "\(name) is not registered here: lampd team account --name \(name) --folder <its Claude folder>", code: 2), [])
        }
        let applied = TeamCommand.account(paths: paths, project: project, name: name, now: now)
        guard applied.code == 0 else { return (applied, []) }
        let configDir = TeamsConfig.load(paths.teamsFile).projects[project]?.configDir
        guard Store.exists(paths) else { return (applied, []) }
        let held = (try? Store.open(paths).write { tx -> [String] in
            var out: [String] = []
            for var record in try tx.tasks().all where record.team?.project == project && record.status == .suspended && onQuota(record.reason) {
                record.spec.configDir = configDir
                try tx.put(record)
                out.append(record.id)
            }
            return out
        }) ?? []
        return (applied, held)
    }

    /// A task held because its account had no credit left, as the executor's admission says it.
    static func onQuota(_ reason: String?) -> Bool {
        InterviewHold.of(status: "suspended", reason: reason, stopped: false, paused: false, account: nil, resumesAt: nil)?.kind == .quota
    }

    /// What was held, started again from a command the Mac asks over ssh (J2): written here,
    /// started by lampd's service, so its unit is the service's whatever this process lacks.
    static func handOver(paths: LampDPaths, environment: [String: String]) -> (String) -> Void {
        { id in _ = TaskExecutor.handingOver(paths: paths, config: LampDConfig.load(paths.configFile).config, environment: environment).resume(id: id, now: Date()) }
    }

    /// `lampd team account --project p --use n`: the person's word; what was held goes on now.
    static func use(paths: LampDPaths, project: String, name: String, caller: Caller, resume: (String) -> Void, now: Date) -> TeamCommand.Output {
        if case .agent(let why) = caller { return .init(text: "a project's account is the person's to say (\(why))", code: 2) }
        let moved = move(paths: paths, project: project, name: name, now: now)
        guard moved.out.code == 0 else { return moved.out }
        moved.held.forEach(resume)
        return .init(text: "\(project) runs on \(name)" + (moved.held.isEmpty ? "" : "; going on: \(moved.held.joined(separator: ", "))"), code: 0)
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
