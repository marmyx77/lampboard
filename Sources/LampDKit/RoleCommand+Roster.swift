import Foundation
import LampBoardCore

/// `lampd role show|proposals|revise|duplicate|purge` (T-H17, T-L28, T-L29, T-L31).
extension RoleCommand {

    /// A role as a page shows it: its settings, its life, what may be done with it.
    struct Shown: Encodable {
        let project: String, role: String, name: String?, title: String?, reportsTo: String?, skills: [String], agent: String?, account: String?
        let state: String, status: String, holds: [String], version: Int, error: String?, badge: RoleBadge?
        let startable: Bool, why: String?, warning: String?, chain: [RoleChain.Link], actions: [RoleRoster.Offered]
        let mayBeAssigned: Bool, notAssigned: String?, may: RoleSwitches.State
        let settings: [String: String]
        /// The skills lampd's shelf gives it, each mounted on its runs or missing, and a warning for each missing (E-E10).
        let skillsGiven: [SkillStore.RoleSkill], skillWarnings: [String]
    }

    static func shown(_ standing: RoleStanding, members: [RoleChain.Member], paths: LampDPaths) throws -> Shown {
        let gate = RoleGate(paths: paths)
        let holds = standing.holds(with: gate.switches(standing.project))
        let answer = gate.ask(standing.project, standing.role)
        let team = TeamsConfig.load(paths.teamsFile).projects[standing.project]
        let package = team?.folder.flatMap { TeamFolder.check(folder: $0).team }
        let role = package?.role(standing.role)
        let eligibility = RoleEligibility.of(standing.role, among: members)
        var settings: [String: String] = [:]
        if let s = role?.settings {
            settings = ["wake": s.wake.rawValue, "runs": s.runs.rawValue, "permissions": s.permissions.rawValue, "host": s.host.rawValue]
            settings["every"] = s.every.map(String.init)
            settings["tokens"] = s.tokens.map(String.init)
        }
        let given = SkillStore(paths: paths).roleSkills(standing.project, standing.role)
        return Shown(project: standing.project, role: standing.role, name: role?.name, title: role?.title, reportsTo: role?.reportsTo, skills: role?.skills ?? [],
                     agent: role?.settings.agent.rawValue, account: team?.account, state: standing.state.rawValue, status: standing.status.rawValue,
                     holds: holds.map(\.rawValue), version: standing.version, error: standing.error,
                     badge: RoleBadge.of(standing.state, holds: holds, error: standing.error, waiting: standing.operation?.pendingReason),
                     startable: answer.goes, why: answer.goes ? nil : answer.words, warning: eligibility.health.warning, chain: eligibility.health.chain,
                     actions: RoleRoster.actions(state: standing.state, holds: holds, error: standing.error, gate: answer.goes ? nil : answer.words),
                     mayBeAssigned: eligibility.mayBeAssigned, notAssigned: eligibility.assignmentRefusal(),
                     may: try RoleSwitches.state(paths: paths, project: standing.project, role: standing.role), settings: settings,
                     skillsGiven: given.skills, skillWarnings: given.warnings)
    }

    public static func show(project: String, role: String, json: Bool, keeper: RoleKeeper) -> TeamCommand.Output {
        do {
            guard let standing = try keeper.standings(project).first(where: { $0.role == role }) else { return .init(text: "\(role) is not a role of \(project)", code: 2) }
            let found = try shown(standing, members: RoleMembers.live(project, paths: keeper.paths), paths: keeper.paths)
            if json {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                return .init(text: String(decoding: try encoder.encode(found), as: UTF8.self), code: 0)
            }
            var lines = [line(standing, RoleGate(paths: keeper.paths))]
            if let badge = found.badge { lines.append("  \(badge.label)\(badge.detail.map { ". " + $0 } ?? "")\(badge.retry.map { " " + $0 } ?? "")") }
            lines.append("  " + found.chain.map(\.slug).joined(separator: " → ") + " → you")
            if let warning = found.warning { lines.append("  ! " + warning) }
            found.skillWarnings.forEach { lines.append("  ! " + $0) }
            if let why = found.why { lines.append("  not started: " + why) }
            lines.append("  " + found.actions.map { $0.action.rawValue + ($0.why.map { " (\($0))" } ?? "") }.joined(separator: ", "))
            return .init(text: lines.joined(separator: "\n"), code: 0)
        } catch { return .init(text: "\(error)", code: 1) }
    }

    // MARK: proposals

    struct ProposalRow: Encodable {
        let item: String, role: String, stage: String, words: String, by: String?, note: String?, prior: String?, createdAt: Date, proposal: RoleProposal
        /// Where its yes is, while it is being made.
        let hire: String?, reason: String?
        let messages: [String]
    }

    // theirs: ui/src/pages/Approvals.tsx at dadbc495
    /// The proposals of a project: those that wait for the person, or every one, newest first.
    public static func proposals(paths: LampDPaths, project: String, all: Bool, json: Bool) -> TeamCommand.Output {
        do {
            let rows = try RegistroStore(paths: paths).state().all.filter { $0.item.owner.project == project }.compactMap { entry -> ProposalRow? in
                guard let proposal = entry.item.proposal, let stage = RoleProposal.stage(of: entry), all || stage == .proposed else { return nil }
                let hire = Store.exists(paths) ? try Store.open(paths).read { try $0.get(RoleHireDesk.Hire.self, entry.item.id) } : nil
                return ProposalRow(item: entry.item.id, role: proposal.role, stage: stage.rawValue, words: stage.words, by: entry.item.owner.role, note: RoleProposal.note(of: entry),
                                   prior: entry.item.prior?.item, createdAt: entry.item.createdAt, proposal: proposal, hire: hire?.state.rawValue, reason: hire?.reason,
                                   messages: entry.thread.filter { $0.message.what != "answer" }.map { ($0.message.name ?? $0.message.by) + ": " + $0.message.text })
            }.sorted { ($0.createdAt, $0.item) > ($1.createdAt, $1.item) }
            if json {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                encoder.dateEncodingStrategy = .iso8601
                return .init(text: String(decoding: try encoder.encode(rows), as: UTF8.self), code: 0)
            }
            guard !rows.isEmpty else { return .init(text: all ? "no role was proposed in \(project)" : "no proposal waits for your yes in \(project)", code: 3) }
            return .init(text: rows.map { "\($0.item)  \($0.role): \($0.words)\($0.by.map { ", by \($0)" } ?? "")\($0.note.map { " («\($0)»)" } ?? "")" }.joined(separator: "\n"), code: 0)
        } catch { return .init(text: "\(error)", code: 1) }
    }

    // MARK: a copy

    /// A role's copy as a draft of the person's: its words and its settings, with a name of
    /// its own, written nowhere until it is finished.
    public static func duplicate(paths: LampDPaths, project: String, role: String, caller: Caller, now: @escaping () -> Date = Date.init) -> TeamCommand.Output {
        if case .agent(let why) = caller { return .init(text: "a copy of a role is the person's to make (\(why))", code: 2) }
        guard let folder = TeamsConfig.load(paths.teamsFile).projects[project]?.folder, let found = TeamFolder.check(folder: folder).team?.role(role) else {
            return .init(text: "\(role) is not a role of \(project)", code: 2)
        }
        let taken = Set(RoleMembers.live(project, paths: paths).filter { $0.status != .terminated }.map(\.slug))
        let copy = RoleRoster.copy(found, of: project, taken: taken)
        do {
            let drafts = RoleDrafts(paths: paths, now: now)
            let row = try drafts.begin(UUID().uuidString.lowercased(), project: project, name: copy.name)
            let filled = try drafts.set(row.id, JSONEncoder().encode(copy), expecting: row.revision)
            return .init(text: try line(filled, json: false), code: 0)
        } catch let refusal as RoleKeeper.Refusal { return .init(text: refusal.description, code: 2) } catch { return .init(text: "\(error)", code: 1) }
    }
}
