import AppKit
import Combine
import Foundation
import LampBoardCore

/// A project the Hub names: its folder, and its machine when not this Mac.
struct HubProjectRef: Hashable, Sendable {
    let root: String
    let host: String?
    var name: String { (root as NSString).lastPathComponent }
}

/// The pages the centre shows instead of a session (§4.7), as the mock does.
enum HubTeamPage: Equatable {
    var isProject: Bool { project != nil }
    /// The project a page of the project is about: its page, its team's, a role's run.
    var project: HubProjectRef? {
        switch self {
        case .project(let ref), .teamHow(let ref), .roleRun(let ref, _), .role(let ref, _): return ref
        default: return nil
        }
    }

    case newProject
    case attach
    case addTeam(HubProjectRef)
    case changeTeam(HubProjectRef)
    /// The project page (the mock's `projView`): a click on a project in the column.
    case project(HubProjectRef)
    /// «How it works»: who reports to whom, and how the manager wakes (the mock's `teamView`).
    case teamHow(HubProjectRef)
    /// A role at rest: what is known of it, read only (the mock's `runView`).
    case roleRun(HubProjectRef, String)
    /// A role's page (mock 4): a slug, «proposal:» and its item, «draft:» and its id.
    case role(HubProjectRef, String)
    /// What was spent, the caps, the accounts (mock 5): no project's.
    case usage
    /// What the items made, by item (A-W11).
    case made
    /// Recurring work, one of it, and the sheet that makes one (parity mock 6).
    case recurring
    case routine(RecurringRef)
    case newRoutine
    /// The ready-made teams and the skills (parity mock 7).
    case craft(HubCraftPage)
    /// A project's first conversation on a machine, by its task.
    case interview(String, String)
}

/// The teams in the Hub (§4.3, §4.7, §9): what the machines' `lampd` say of
/// their teams as they run, the teams of this Mac's folders read from the disk,
/// and the sheets that make and change them. Writing goes through the same
/// `TeamFolder.apply` here and through `lampd team apply` on a machine.
@MainActor
final class HubTeams: ObservableObject {

    /// Each machine's teams, as its `lampd` last sent them.
    @Published private(set) var nodes: [String: TeamsWire] = [:]
    /// This Mac's teams, by folder, read from the disk.
    @Published private(set) var local: [String: TeamLive] = [:]
    /// The page at the centre, when one is open; a page opened starts with
    /// nothing said of the last one.
    @Published var page: HubTeamPage? {
        didSet {
            if page != nil, page != oldValue, page?.isProject == false { result = nil }
            // Back at a page, or at the centre: nothing to go back to any more.
            if page == nil || page?.isProject == true { returnTo = nil }
        }
    }
    /// Where Cancel and a write go back to: the project page a sheet was opened from.
    private(set) var returnTo: HubTeamPage?

    /// A sheet opened from the project page, which it goes back to.
    func open(_ next: HubTeamPage, from: HubTeamPage?) {
        returnTo = from
        page = next
    }

    /// Cancel, or a sheet done: back to the page it was opened from, else the centre.
    func close() {
        let back = returnTo
        returnTo = nil
        page = back
    }
    /// What the last write said, under the buttons.
    @Published var result: String?
    @Published var busy = false
    /// The last diff shown by «Change team…», for the tests' report.
    @Published var lastChange: TeamChange?
    /// What the last look at a folder found, for the tests' report.
    @Published var lastFound: [String]?
    /// Under a fake home, what a page starts with, as a person's hands would
    /// leave it: a folder to look at, roles off and added, the diff shown.
    var preset: (folder: String?, off: [String], add: [String], review: Bool)?

    let projects: ProjectStore
    /// The team pages' link to the machines (D290); nil where there is none.
    var crew: HubCrew?
    /// The Usage page's link (D293), and the accounts' limits as the panel reads them.
    var spend: HubSpend?
    var allowance: () -> [AllowanceReport] = { [] }
    var readAllowance: () -> Void = {}
    /// What the role's page at the centre has open.
    let look = HubRoleLook()
    private let send: (String, RegistroAction) -> Bool
    private let sendTeam: (String, TeamAction) -> Bool
    private var watch: AnyCancellable?
    /// Projects whose team was just added paused: their page offers «Resume all».
    @Published var addedPaused: Set<HubProjectRef> = []
    /// The new project a ready-made team is being chosen for.
    var fresh: NewProject?
    /// «Stop this team…» asked: the project page shows its confirmation.
    @Published var stopAsk: HubProjectRef?
    /// What the last team action sent, for the tests' report.
    @Published private(set) var lastAction: TeamAction?
    /// The last answer to a proposal sent, for the tests' report.
    @Published private(set) var lastAnswer: RegistroAction?

    init(nodes: AnyPublisher<[String: TeamsWire], Never>, projects: ProjectStore,
         sendTeam: @escaping (String, TeamAction) -> Bool = { _, _ in false },
         send: @escaping (String, RegistroAction) -> Bool) {
        self.projects = projects
        self.send = send
        self.sendTeam = sendTeam
        watch = nodes.receive(on: RunLoop.main).sink { [weak self] in
            self?.nodes = $0
            // A machine says its teams again when its store moved: its caps may have too.
            if let spend = self?.spend { Task { await spend.reloadCaps() } }
        }
    }

    /// `~/.lampboard/teams.json`: this Mac's teams, in the file shape the
    /// Registro's routing reads.
    static var localTeamsFile: URL { AppConfig.homeDirectory.appendingPathComponent(".lampboard/teams.json") }
    /// Where a role that leaves a team on this Mac is kept.
    static var removedRoles: String { AppConfig.homeDirectory.appendingPathComponent(".lampboard/removed-roles").path }

    // MARK: - Reading

    /// The conversations that direct a team, on every machine: first among their project's.
    var directors: Set<String> {
        Set(nodes.values.flatMap { $0.teams.compactMap(\.directorSession) } + local.values.compactMap(\.directorSession))
    }

    /// The project's team as it runs, and the machine that said it: a
    /// machine's `lampd` first (or the tests' «test»), else this Mac's disk.
    func team(_ ref: HubProjectRef) -> (host: String?, live: TeamLive)? {
        if let host = ref.host, let live = nodes[host]?.teams.first(where: { $0.folder == ref.root }) { return (host, live) }
        if let live = nodes["test"]?.teams.first(where: { $0.folder == ref.root }) { return ("test", live) }
        guard ref.host == nil, let live = local[ref.root] else { return nil }
        return (nil, live)
    }

    /// Who holds a project's team, or would: the `lampd` of its machine, or nobody.
    func place(_ ref: HubProjectRef) -> TeamStanding.Place { .of(host: ref.host ?? team(ref)?.host) }

    /// Whether a machine's `lampd` can be asked something now.
    var isConnected: (String) -> Bool = { _ in false }

    /// Whether the machine that runs a project's team can be asked anything (P10).
    func reach(_ ref: HubProjectRef) -> DisabledReason.TeamReach {
        let host = team(ref)?.host
        // Under a fake home the machine «test» is always there.
        return .of(host: host, connected: host.map { (AppConfig.isUsingHomeOverride && $0 == "test") || isConnected($0) } ?? false)
    }

    /// Reads a folder of this Mac again, off the main thread.
    func reload(_ ref: HubProjectRef) {
        guard ref.host == nil else { return }
        let root = ref.root, teamsFile = Self.localTeamsFile.path
        Task.detached(priority: .userInitiated) {
            var found: TeamLive? = TeamFolder.hasTeam(root)
                ? TeamLive.make(folder: root, check: TeamFolder.check(folder: root), state: RegistroState(), ledgers: [:], now: Date())
                : nil
            found?.directorSession = TeamsConfig.load(teamsFile).projects[(root as NSString).lastPathComponent]?.directorSession
            let live = found
            await MainActor.run { [weak self] in self?.local[root] = live }
        }
    }

    /// The team's files as they are now, here or on its machine.
    func files(_ ref: HubProjectRef) async -> [String: String]? {
        if let host = ref.host {
            guard let out = await ProjectSource.ssh(host, TeamFolder.filesScript(folder: ref.root)) else { return nil }
            return try? JSONDecoder().decode([String: String].self, from: Data(out.utf8))
        }
        let root = ref.root
        return await Task.detached { TeamFolder.hasTeam(root) ? TeamFolder.read(folder: root).files : nil }.value
    }

    /// The team as it is now, read whole (instructions and all).
    func package(_ ref: HubProjectRef) async -> (team: TeamPackage, files: [String: String])? {
        guard let files = await files(ref), let team = TeamFormat.check(files: files, folder: ref.name).team else { return nil }
        return (team, files)
    }

    // MARK: - Writing

    /// A draft's files for the project, or nil with the reason said under the buttons: a
    /// save that would read back as another team is never written (D224).
    func written(_ draft: TeamDraft, _ ref: HubProjectRef) -> [String: String]? {
        let slug = TeamDraft.slug(folder: ref.name)
        if let why = draft.refusal(slug: slug) { result = why + " Nothing was written."; return nil }
        return draft.files(slug: slug)
    }

    /// A team written into the project's folder and registered (§4.7).
    @discardableResult
    func apply(_ ref: HubProjectRef, files: [String: String], removing: [String] = [], directorSession: String? = nil, base: [String: String]? = nil) async -> Bool {
        busy = true
        defer { busy = false }
        let (passed, text): (Bool, String)
        if let host = ref.host {
            // What it was made from goes with it: changed by somebody since, it is refused there (T-L21).
            let change = (try? JSONEncoder().encode(TeamApplyWire(files: files, remove: removing, directorSession: directorSession, base: base))) ?? Data()
            // The script always ends in `exit <code>`, so ssh's own exit is 0 unless ssh failed.
            let out = await ProjectSource.ssh(host, TeamFolder.applyScript(folder: ref.root), input: change)
            (passed, text) = TeamFolder.applied(out ?? "")
        } else {
            let root = ref.root, file = Self.localTeamsFile, keep = Self.removedRoles
            (passed, text) = await Task.detached {
                Self.applyHere(folder: root, files: files, removing: removing, teamsFile: file, keep: keep, directorSession: directorSession, base: base)
            }.value
        }
        result = text
        Diagnostics.log("teams: apply \(ref.name)\(ref.host.map { " on \($0)" } ?? ""): \(passed ? "passed" : "refused")")
        reload(ref)
        return passed
    }

    /// The same as `lampd team apply`, on this Mac: checked before writing, then
    /// `~/.lampboard/teams.json`. Nothing on this Mac keeps a Registro, so a
    /// leaving role's items stay where they are.
    nonisolated static func applyHere(folder: String, files: [String: String]?, removing: [String], teamsFile: URL,
                                      keep: String, directorSession: String? = nil, base: [String: String]? = nil) -> (Bool, String) {
        // As a machine's `TeamDesk` compares it: what it would write over is what was read.
        if let files, let base {
            let found = TeamFolder.read(folder: folder).files
            if let path = files.keys.sorted().first(where: { files[$0] != found[$0] && found[$0] != base[$0] }) {
                return (false, "✗ \(path) changed since you read it: read it again, and say what you change of it\nNothing written.")
            }
        }
        let applied = TeamFolder.apply(folder: folder, files: files, removing: removing, keep: keep)
        guard let team = applied.team else {
            return (false, (applied.problems.map { "✗ \($0)" } + [applied.wrote ? "" : "Nothing written."]).filter { !$0.isEmpty }
                .joined(separator: "\n"))
        }
        var config = TeamsConfig.load(teamsFile.path)
        let project = (folder as NSString).lastPathComponent
        var entry = TeamsConfig.entry(team, folder: folder, previous: config.projects[project])
        if let directorSession, team.mode == .org { entry.directorSession = directorSession }
        config.projects[project] = entry
        do {
            try FileManager.default.createDirectory(at: teamsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try config.encoded().write(to: teamsFile, options: .atomic)
        } catch {
            return (false, "✗ teams.json not written: \(error.localizedDescription)")
        }
        return (true, ([TeamFolder.summary(team, project: project)] + applied.notes.map { "· \($0)" }).joined(separator: "\n"))
    }

    /// «Create project»: the folder, its files and its team, then Projects.
    @discardableResult
    func create(_ p: NewProject) async -> Bool {
        let problems = p.problems
        guard problems.isEmpty else { result = problems.joined(separator: "\n"); return false }
        busy = true
        let ref = HubProjectRef(root: p.folder, host: p.host)
        let made: String?
        if let host = p.host {
            made = await ProjectSource.ssh(host, NewSession.posix(p.script)) == "made\n" ? nil : "The folder was not made on \(host)."
        } else {
            made = await Task.detached { Self.makeHere(p) }.value
        }
        busy = false
        if let made { result = made; return false }
        var unkept: String?
        if let files = p.teamFiles {
            guard await apply(ref, files: files) else { return false }
            // One goal: on a machine its lampd keeps it, beside the CLAUDE.md line agents read (T-G05).
            if let host = p.host { unkept = await HubGoal.keep(p.goal, project: p.folderName, host: host) }
        }
        // Made here: in Projects at once, and kept there with no session in it.
        projects.add(path: p.folder, host: p.host, made: true)
        result = "Created \(p.folder)\(p.host.map { " on \($0)" } ?? "")." + (unkept.map { " Its goal is in CLAUDE.md only: \($0)" } ?? "")
        returnTo = nil
        page = nil
        return true
    }

    /// The folder on this Mac: made, its files where none are, git. nil when done.
    nonisolated static func makeHere(_ p: NewProject) -> String? {
        let fm = FileManager.default
        if TeamFolder.hasTeam(p.folder), p.team != nil { return "\(p.folder) already has a team: use Change team… there." }
        do {
            try fm.createDirectory(atPath: p.folder, withIntermediateDirectories: true)
            for (path, text) in p.baseFiles where !fm.fileExists(atPath: p.folder + "/" + path) {
                try Data(text.utf8).write(to: URL(fileURLWithPath: p.folder + "/" + path), options: .atomic)
            }
        } catch {
            return "The folder was not made: \(error.localizedDescription)"
        }
        guard p.git, !fm.fileExists(atPath: p.folder + "/.git") else { return nil }
        guard git(["init", "-q"], in: p.folder) else { return "The folder is made, but git init failed there." }
        if !p.remote.isEmpty { _ = git(["remote", "add", "origin", NewProject.remoteURL(p.remote)], in: p.folder) }
        return nil
    }

    nonisolated private static func git(_ arguments: [String], in folder: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", folder] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// A role proposal answered from the team column: the answer alone, as a phone gives
    /// it. The node carries the yes out: it writes the role, tests it, and says on the
    /// item what came of it (D234).
    func answer(_ proposal: TeamLive.Proposal, host: String?, ref: HubProjectRef, add: Bool) async {
        let option = add ? RoleProposal.add : RoleProposal.notNow
        let action = RegistroAction(item: proposal.item, verb: .answer, option: option)
        lastAnswer = action
        let went = host.map { send($0, action) } ?? false
        guard went else { result = "Not sent: \(host ?? "this Mac") keeps no Registro here."; return }
        result = add ? "Adding \(proposal.name): it is written and tested on \(host ?? "its machine"), and its item says when it is ready."
            : "Not now: \(proposal.name) is not added."
    }

    /// The project page's «+ Add role» (the mock's inline form): a role written
    /// into the team, under its director, with a team file's defaults.
    @discardableResult
    func addRole(_ ref: HubProjectRef, name: String) async -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = TeamFormat.slugify(clean)
        guard !slug.isEmpty else { result = "The role needs a name with letters or digits."; return false }
        guard let read = await package(ref) else { result = "The team could not be read: \(clean) is not added."; return false }
        var draft = TeamDraft(read.team, files: read.files)
        guard !draft.roles.contains(where: { $0.slug == slug }) else { result = "\(clean) is already in the team."; return false }
        draft.roles.append(TeamDraft.Role(slug: slug, name: clean, instructions: RoleTemplate.standard(name: clean, project: ref.name),
                                          reportsTo: read.team.director ?? read.team.manager))
        let problems = draft.problems
        guard problems.isEmpty else { result = problems.joined(separator: "\n"); return false }
        guard let files = written(draft, ref), await apply(ref, files: files, base: read.files) else { return false }
        result = "Added \(clean)."
        return true
    }

    /// An item's answer from a team page: the road of the Inbox's own. False when nothing went.
    func answerItem(_ action: RegistroAction, host: String) -> Bool { send(host, action) }
    /// Stop, resume or wake a team on its machine (`lampd stop|resume --project`,
    /// `lampd team wake`): over the Mac link, as the Inbox's answers go. A team
    /// of this Mac's disk runs nothing, so there is nothing to stop or wake there.
    @discardableResult
    func act(_ action: TeamAction, ref: HubProjectRef) -> Bool {
        stopAsk = nil
        guard let host = team(ref)?.host else { result = "No lampd runs this team: there is nothing of it to change from here."; return false }
        lastAction = action
        let went = sendTeam(host, action)
        let what: String
        switch action.verb {
        case .wake: what = "wake \(action.role ?? "the manager")"
        case .stop, .resume: what = action.verb.rawValue + " the team"
        case .rolePause: what = "pause \(action.role ?? "the role")"
        case .roleResume: what = "resume \(action.role ?? "the role")"
        case .roleRetry: what = "try \(action.role ?? "the role") again"
        case .roleEnd: what = "end \(action.role ?? "the role")"
        case .rolesResume: what = "resume every role you paused"
        case .forget: what = "remove the project"
        }
        result = went ? "Sent to \(host): \(what)." : "Not sent: \(host) is not connected. Nothing changed there; try again when it is."
        Diagnostics.log("teams: \(action.verb.rawValue) \(action.project)\(action.role.map { "/" + $0 } ?? "") → \(host): \(went ? "sent" : "not sent")")
        return went
    }

    /// «Resume all» under a team added paused: every role the person paused resumes on its machine.
    /// Not sent (the machine away), the note stays to be pressed again.
    func resumeAll(_ ref: HubProjectRef) {
        if act(TeamAction(verb: .rolesResume, project: ref.name), ref: ref) { addedPaused.remove(ref) }
    }

    /// What a machine said of a team put in, under the buttons.
    func said(_ text: String) { result = text }

    /// The same for a project whose team is not written yet.
    func act(_ action: TeamAction, host: String) {
        lastAction = action
        _ = sendTeam(host, action)
    }

    /// What the tests and the screenshots draw without a `lampd`: under a fake
    /// home, `.lampboard/test-teams.json` as the machine «test» (as the Inbox's).
    static func withTestTeams(_ fleet: AnyPublisher<[String: TeamsWire], Never>) -> AnyPublisher<[String: TeamsWire], Never> {
        guard AppConfig.isUsingHomeOverride else { return fleet }
        let file = AppConfig.homeDirectory.appendingPathComponent(".lampboard/test-teams.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: file), let fixed = try? decoder.decode(TeamsWire.self, from: data) else { return fleet }
        return fleet.map { $0.merging(["test": fixed]) { mine, _ in mine } }.eraseToAnyPublisher()
    }
}
