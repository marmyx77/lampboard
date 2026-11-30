// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/agent-interaction-policy.ts and
// packages/shared/src/agent-interaction-permissions.ts at dadbc495. MIT, Copyright (c)
// 2025 Paperclip AI. Changed: over the Registro's items. Four of the eleven are not
// here: an agent configures no role (D270), so nothing is there to switch, and an
// item's words have no mentions. See Ported/PAPERCLIP.md.
import Foundation

/// What a role may do to another's, and let another do to it (T-C09): each on until the
/// person turns it off.
public enum RoleInteraction: String, Codable, Sendable, CaseIterable {
    case assignRoles = "canAssignTasksToAgents"
    case receiveAssignments = "canReceiveAssignmentsFromAgents"
    case assignPerson = "canAssignTasksToHumans"
    case commentOnOthers = "canCommentOnOtherTasks"
    case receiveComments = "canReceiveCommentsFromAgents"
    case editOthers = "canEditOtherTasks"
    case receiveEdits = "canReceiveTaskEditsFromAgents"

    public enum Operation: String, Sendable, CaseIterable { case assign, comment, edit }
    public enum Direction: String, Codable, Sendable { case incoming, outgoing }

    public struct Denial: Equatable, Sendable {
        public var setting: RoleInteraction
        /// Whose setting it is, as `project/role`.
        public var of: String
        public var direction: Direction
        public var operation: Operation
        public init(setting: RoleInteraction, of: String, direction: Direction, operation: Operation) {
            self.setting = setting
            self.of = of
            self.direction = direction
            self.operation = operation
        }
        /// As the agent is told.
        public var words: String {
            let parts = of.components(separatedBy: "/")
            return "\(setting.rawValue) of \(parts.last ?? of) is off, and that is final. Only the person changes it "
                + "(lampd role may --project \(parts.first ?? "") --role \(parts.last ?? "") --allow \(setting.rawValue))."
        }
    }

    /// What is asked: by whom, of whose item, for whom.
    public struct Ask: Sendable {
        /// `project/role`; nil for who is no role.
        public var actor: String?
        public var operation: Operation
        /// Who has the item, when it is there.
        public var owner: String?
        public var hasItem: Bool
        /// Who has the item above it.
        public var parentOwner: String?
        public var hasParent: Bool
        /// To whom it is given.
        public var target: String?
        public var toPerson: Bool
        public init(actor: String?, operation: Operation, owner: String? = nil, hasItem: Bool = false, parentOwner: String? = nil,
                    hasParent: Bool = false, target: String? = nil, toPerson: Bool = false) {
            self.actor = actor
            self.operation = operation
            self.owner = owner
            self.hasItem = hasItem
            self.parentOwner = parentOwner
            self.hasParent = hasParent
            self.target = target
            self.toPerson = toPerson
        }
    }

    // theirs: server/src/services/agent-interaction-policy.ts#agentInteractionDenial at dadbc495
    /// The first setting that says no; nil when none does. The actor's own first, then
    /// the other's.
    /// - Parameter isOff: whether the person turned a setting of a role off.
    public static func denial(_ ask: Ask, isOff: (String, RoleInteraction) -> Bool) -> Denial? {
        guard let actor = ask.actor else { return nil }
        func peer(_ target: String?, _ own: RoleInteraction, _ others: RoleInteraction, _ operation: Operation) -> Denial? {
            if target == actor { return nil }
            if isOff(actor, own) { return Denial(setting: own, of: actor, direction: .outgoing, operation: operation) }
            guard let target, isOff(target, others) else { return nil }
            return Denial(setting: others, of: target, direction: .incoming, operation: operation)
        }
        func edit() -> Denial? {
            if ask.hasItem, let no = peer(ask.owner, .editOthers, .receiveEdits, .edit) { return no }
            return ask.hasParent ? peer(ask.parentOwner, .editOthers, .receiveEdits, .edit) : nil
        }
        switch ask.operation {
        case .assign:
            if let no = edit() { return no }
            if let target = ask.target, let no = peer(target, .assignRoles, .receiveAssignments, .assign) { return no }
            if ask.toPerson, isOff(actor, .assignPerson) { return Denial(setting: .assignPerson, of: actor, direction: .outgoing, operation: .assign) }
            return nil
        case .comment: return peer(ask.owner, .commentOnOthers, .receiveComments, .comment)
        case .edit: return edit()
        }
    }
}
