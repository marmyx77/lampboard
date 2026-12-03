// Ported from Paperclip (github.com/paperclipai/paperclip), ui/src/components/agents/AgentBulkRoster.tsx,
// AgentBulkSettingsSheet.tsx and AgentRosterFilters.tsx at dadbc495 (several agents of one harness
// given one default model; the roster's filters). MIT, Copyright (c) 2025 Paperclip AI. Changed: a
// team's roles in its chart, the model only (a project has one account); see Ported/PAPERCLIP.md.
import Foundation

/// Several roles chosen on the chart, given one model (T-L29).
public enum CrewBulk {
    /// A chosen role: its agent, and the model it was told; nil for its default.
    public struct Member: Equatable, Sendable {
        public var slug: String
        public var name: String
        public var agent: RoleSettings.Agent
        public var model: String?
        public init(slug: String, name: String, agent: RoleSettings.Agent, model: String?) {
            (self.slug, self.name, self.agent, self.model) = (slug, name, agent, model)
        }
    }

    public struct Change: Equatable, Sendable {
        public var slug: String
        public var name: String
        public var from: String
        public var to: String
        public init(slug: String, name: String, from: String, to: String) { (self.slug, self.name, self.from, self.to) = (slug, name, from, to) }
    }

    /// What the sheet says before anything is written.
    public struct Plan: Equatable, Sendable {
        public var title: String
        public var note: String
        /// The models they have now: one, or how many different.
        public var now: String
        public var changes: [Change]
        public var already: String?
    }

    /// The model a role runs when the person said none.
    public static let byDefault = "Its default"

    /// The sheet's words when none of the chosen roles takes a model: what they run on, by name (T-L29).
    public static func none(_ agents: [String]) -> String {
        let named = agents.isEmpty ? "" : agents.joined(separator: " and ") + " "
        return "None of these \(named)roles has models to choose from."
    }

    // theirs: ui/src/components/agents/AgentBulkRoster.tsx#AgentBulkRoster at dadbc495 (groups by harness)
    /// The chosen roles by agent, each agent that has models to choose from, in the order chosen.
    public static func groups(_ chosen: [Member]) -> [(agent: RoleSettings.Agent, members: [Member])] {
        var out: [(agent: RoleSettings.Agent, members: [Member])] = []
        for member in chosen where !RoleModel.choices(agent: member.agent.rawValue).isEmpty {
            if let at = out.firstIndex(where: { $0.agent == member.agent }) { out[at].members.append(member) } else { out.append((member.agent, [member])) }
        }
        return out
    }

    // theirs: ui/src/components/agents/AgentBulkSettingsSheet.tsx#AgentBulkSettingsSheet at dadbc495
    /// - Parameters:
    ///   - members: the chosen roles of one agent.
    ///   - chosen: how many roles were chosen in all.
    ///   - model: the one to give them; `default` for their default.
    public static func plan(_ members: [Member], chosen: Int, model: String) -> Plan {
        let label = members.first.map { AgentChoice($0.agent).label } ?? ""
        let others = chosen - members.count
        let note = others > 0 ? "\(others) other chosen role\(others == 1 ? "" : "s") won’t change." : "Change their default model."
        let models = members.map { $0.model ?? byDefault }
        let distinct = Set(models)
        let now = distinct.count == 1 ? models[0] : "\(distinct.count) different models"
        let wanted = model == "default" ? nil : model
        let changes = members.filter { $0.model != wanted }.map { Change(slug: $0.slug, name: $0.name, from: $0.model ?? byDefault, to: wanted ?? byDefault) }
        let same = members.count - changes.count
        let already = same == 0 ? nil : "\(same) already ha\(same == 1 ? "s" : "ve") it."
        return Plan(title: "Change \(members.count) \(label) role\(members.count == 1 ? "" : "s")", note: note, now: now, changes: changes, already: already)
    }
}

extension CrewChart {
    /// The roster's filter past twelve roles, as mock m4 draws it (T-L29).
    public static func offersFilters(_ roles: Int) -> Bool { roles > 12 }

    /// The agents of the chart's roles, each once: what the agent filter offers.
    public static func agents(_ nodes: [Node]) -> [String] {
        var out: [String] = []
        for node in nodes where node.kind == .role && !node.agent.isEmpty && !out.contains(node.agent) { out.append(node.agent) }
        return out.sorted()
    }
}
