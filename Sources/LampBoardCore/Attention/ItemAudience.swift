// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/attention.ts `resolveAttentionAudience` and `escalationOwnerAudience`,
// packages/shared/src/attention-audience.ts `ATTENTION_AUDIENCE_REASON_TEXT`. MIT, Copyright (c)
// 2025 Paperclip AI. Changed: one person, and roles as principals beside them: the project's
// decision owner is its director, else the person; nobody's card is the pool. See Ported/PAPERCLIP.md.
import Foundation

/// Who an item is in front of, and why (A-A07): the first step of the table that names somebody.
public enum ItemAudience {

    public enum Reason: String, Codable, Sendable, CaseIterable {
        case addressee, conversation, reviewer, assignee, instigator, requester
        case escalationOwner = "escalation_owner", projectOwner = "project_owner", budgetOwner = "budget_owner", none

        /// The «Why me?» line, to the person; nil when it is addressed to nobody.
        // theirs: packages/shared/src/attention-audience.ts#ATTENTION_AUDIENCE_REASON_TEXT at dadbc495
        public var text: String? {
            switch self {
            case .addressee: return "Sent to you"
            case .conversation: return "You started this chat"
            case .reviewer: return "You are the reviewer"
            case .assignee: return "Assigned to you"
            case .instigator: return "You created the original task"
            case .requester: return "You requested this"
            case .escalationOwner: return "You are the default decision owner"
            case .projectOwner: return "You own this project's decisions"
            case .budgetOwner: return "You own budget escalation"
            case .none: return nil
            }
        }
    }

    /// The person, a role (`project/role`), everyone looking at the machine, or nobody yet.
    public enum Who: Equatable, Sendable {
        case person
        case role(String)
        case company
        case pool
    }

    public struct Audience: Equatable, Sendable {
        public var who: Who
        public var reason: Reason
        /// A budget's hard stop is also on the machine's own view.
        public var alsoInCompany = false
        public init(_ who: Who, _ reason: Reason, alsoInCompany: Bool = false) {
            self.who = who
            self.reason = reason
            self.alsoInCompany = alsoInCompany
        }
    }

    /// What a card says of who it is for.
    public struct Input: Equatable, Sendable {
        /// The machine's own alert, nobody's work.
        public var companyScoped = false
        public var escalatesToBudgetOwner = false
        public var addressee: Who?
        public var requestedBy: Who?
        public var owner: Who?
        public var reviewer: Who?
        public init() {}
    }

    /// What is known of the work it is about.
    public struct Work: Equatable, Sendable {
        /// The conversation it came from is the person's own.
        public var conversation: Who?
        public var assignee: Who?
        /// Who made the first work up its chain.
        public var instigator: Who?
        /// The project's decision owner: its director, in an Org chart.
        public var projectOwner: Who?
        public init() {}
    }

    /// The machine's: the person, who owns its decisions and its caps.
    public struct Machine: Equatable, Sendable {
        public var defaultDecisionOwner: Who? = .person
        public var budgetOwner: Who? = .person
        public init() {}
    }

    // theirs: server/src/services/attention.ts#resolveAttentionAudience at dadbc495
    public static func resolve(_ input: Input, _ work: Work?, _ machine: Machine = Machine()) -> Audience {
        // The machine's alerts are its own; a budget's hard stop also goes to its owner.
        if input.companyScoped {
            if input.escalatesToBudgetOwner, let owner = machine.budgetOwner { return Audience(owner, .budgetOwner, alsoInCompany: true) }
            return Audience(.company, .none)
        }
        if let who = input.addressee { return Audience(who, .addressee) }
        if let who = input.requestedBy { return Audience(who, .requester) }
        if let who = input.owner { return Audience(who, .assignee) }
        if let who = work?.conversation { return Audience(who, .conversation) }
        if let who = input.reviewer { return Audience(who, .reviewer) }
        if let who = work?.assignee { return Audience(who, .assignee) }
        if let who = work?.instigator { return Audience(who, .instigator) }
        if let who = work?.projectOwner { return Audience(who, .projectOwner) }
        if let who = machine.defaultDecisionOwner { return Audience(who, .escalationOwner) }
        return Audience(.pool, .none)
    }

    /// How deep the chain of an item's first work is followed.
    public static let maxChain = 50

    /// The audience of an item of the Registro: what lampd and the person wrote of it.
    /// - Parameters:
    ///   - addressee: the role a request is addressed to, as the engine keeps it.
    ///   - director: the project's director, in an Org chart.
    public static func of(_ entry: RegistroState.Entry, in state: RegistroState, addressee: String? = nil, director: String? = nil) -> Audience {
        let item = entry.item
        var input = Input()
        // A cap of the machine or of an account: the machine's; a role's or a project's has its owner too.
        if item.source.via == "budget" {
            input.companyScoped = true
            input.escalatesToBudgetOwner = item.kind == .onlyYou
        }
        if let given = entry.givenTo { input.addressee = given == "you" ? .person : .role(given) }
        else if let addressee { input.addressee = .role(addressee) }
        switch item.kind {
        case .onlyYou, .roleProposal, .quotaExhausted: input.owner = .person
        case .delivered, .readyToTry: input.reviewer = .person
        default: break
        }
        var work = Work()
        // Its own conversation, not a role's: the person started it.
        if item.owner.role == nil, !item.owner.chain.isEmpty { work.conversation = .person }
        if let gone = entry.ownerGoneTo { work.assignee = gone == "you" ? .person : .role(gone) }
        work.instigator = instigator(entry, in: state)
        if let director, item.owner.role != nil, item.owner.role != director { work.projectOwner = .role("\(item.owner.project)/\(director)") }
        return resolve(input, work)
    }

    /// The person, when the first item up its chain is one they wrote.
    static func instigator(_ entry: RegistroState.Entry, in state: RegistroState) -> Who? {
        var current: RegistroState.Entry? = entry.joinedTo.flatMap { state[$0] }
        var seen: Set<String> = [entry.item.id]
        for _ in 0..<maxChain {
            guard let one = current, seen.insert(one.item.id).inserted else { return nil }
            if one.item.author == "you" || one.item.source.via == "person" { return .person }
            current = one.joinedTo.flatMap { state[$0] }
        }
        return nil
    }
}
