import Foundation
import LampBoardCore

/// Which agent runs a team's director, and the spec it is given (D262): the adapter
/// `teams.json` names, else the agent of the role's own file. One the executor does
/// not run is said, and the role is not woken as another one.
enum TeamSpec {

    static func agent(_ team: TeamsConfig.Team, role: String, registry: AgentRegistry) -> Result<AgentDescriptor, TaskSpecError> {
        if let named = team.adapter { return registry.require(named) }
        guard let folder = team.folder, let found = TeamFolder.check(folder: folder).team?.role(role) else { return registry.require(.claude) }
        if let agent = registry.find(role: found.settings.agent) { return .success(agent) }
        return .failure(TaskSpecError(message: "\(role)'s agent is \(AgentChoice(found.settings.agent).label), and the executor does not run it: "
                                      + "it runs \(registry.all.map(\.type.rawValue).joined(separator: ", "))"))
    }

    /// What every agent is given, and nothing that this one does not take.
    static func make(_ team: TeamsConfig.Team, agent: AgentDescriptor, id: String, folder: String, instructions: String, session: String?,
                     wake: WakePayload?) -> TaskSpec {
        let ownCommand = agent.type == .command || agent.type == .process
        return agent.fitted(TaskSpec(id: id, adapter: agent.type, folder: folder, instructions: instructions, session: session, maxTurns: team.maxTurns,
                                     tokenBudget: team.tokens, configDir: team.configDir, command: ownCommand ? team.command : nil,
                                     timeoutSeconds: team.timeoutSeconds, inactivitySeconds: team.inactivitySeconds,
                                     model: agent.type == .command ? nil : team.model, effort: agent.type == .command ? nil : team.effort,
                                     settings: team.settings, wake: wake))
    }
}
