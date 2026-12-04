// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/onboarding-first-task-admission.ts and
// server/src/services/confirmation-decision.ts, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: values in place of rows; the plan is told by the hash of its words; a message is the
// person's by who wrote it. See Ported/PAPERCLIP.md.
import Foundation

/// A proposal an agent makes on a project's first task, and what the person said.
public struct FirstTaskProposal: Codable, Sendable, Equatable {

    public enum Kind: String, Codable, Sendable, CaseIterable { case confirmation, checkbox }
    public enum Outcome: String, Codable, Sendable, CaseIterable { case accepted, rejected }

    public struct Option: Codable, Sendable, Equatable {
        public var id: String
        public var label: String
        public var detail: String?
        /// What it is: a role, a task, recurring work; nil when the role said nothing.
        public var kind: String?
        public init(id: String, label: String, detail: String? = nil, kind: String? = nil) {
            (self.id, self.label, self.detail, self.kind) = (id, label, detail, kind)
        }
    }

    /// Who decided: the person's own hand, or an agent that read their message.
    public enum By: Codable, Sendable, Equatable { case person, agent(run: String, message: String) }

    public struct Decision: Codable, Sendable, Equatable {
        public var outcome: Outcome
        public var by: By
        public var selected: [String]
        public var reason: String?
        public init(_ outcome: Outcome, by: By, selected: [String] = [], reason: String? = nil) {
            (self.outcome, self.by, self.selected, self.reason) = (outcome, by, selected, reason)
        }
    }

    public var n: Int
    public var kind: Kind
    public var title: String
    public var text: String
    public var options: [Option]
    public var min: Int
    public var max: Int?
    /// The plan it asks for, by the hash of its words; nil is no plan's.
    public var plan: String?
    /// The task it was made on, by the run that made it.
    public var run: String?
    public var by: String
    /// An action of its own kind, which is no proposal: a tool, a key, a connection.
    public var isGoverned: Bool
    public var at: Date
    public var dismissedAt: Date?
    public var decision: Decision?

    public init(n: Int, kind: Kind, title: String, text: String, options: [Option] = [], min: Int = 1, max: Int? = nil, plan: String? = nil, run: String? = nil, by: String, isGoverned: Bool = false, at: Date) {
        (self.n, self.kind, self.title, self.text, self.options, self.min, self.max) = (n, kind, title, text, options, min, max)
        (self.plan, self.run, self.by, self.isGoverned, self.at) = (plan, run, by, isGoverned, at)
    }

    /// The decision as it stands: a selection that is none of what was asked is no acceptance.
    // theirs: server/src/services/confirmation-decision.ts#readPersistedConfirmationDecision at dadbc495
    var decided: Decision? {
        guard let decision else { return nil }
        guard kind == .checkbox, decision.outcome == .accepted else { return decision }
        let allowed = Set(options.map(\.id))
        guard !decision.selected.isEmpty, Set(decision.selected).count == decision.selected.count, decision.selected.allSatisfy(allowed.contains), decision.selected.count >= min,
              max.map({ decision.selected.count <= $0 }) ?? true else { return nil }
        return decision
    }

    /// What the person chose, as it was asked.
    public var approved: [Option] { decided?.outcome == .accepted ? (decided?.selected ?? []).compactMap { id in options.first { $0.id == id } } : [] }
}

/// What may be done on a first task, from what is written and from nothing an agent says.
public enum FirstTaskGate {

    public struct Message: Sendable, Equatable {
        public var id: String
        public var task: String
        /// The person wrote it, and no agent for them.
        public var isPersons: Bool
        public var text: String
        public var at: Date
        public init(id: String, task: String, isPersons: Bool, text: String, at: Date) {
            (self.id, self.task, self.isPersons, self.text, self.at) = (id, task, isPersons, text, at)
        }
    }

    public struct Context: Sendable {
        public var task: String
        /// The hash of the plan as it is now; nil when there is none.
        public var plan: String?
        public var proposals: [FirstTaskProposal]
        public var message: @Sendable (String) -> Message?
        /// The task a run was of.
        public var taskOfRun: @Sendable (String) -> String?
        public init(task: String, plan: String?, proposals: [FirstTaskProposal], message: @escaping @Sendable (String) -> Message?, taskOfRun: @escaping @Sendable (String) -> String?) {
            (self.task, self.plan, self.proposals, self.message, self.taskOfRun) = (task, plan, proposals, message, taskOfRun)
        }
    }

    public static func hash(_ plan: String) -> String { CatalogInventory.sha256(Data(plan.utf8)) }

    /// The latest one, before what came of it is asked: a later one that waits, or was
    /// refused, never falls back to an older yes.
    static func latest(_ c: Context, planOnly: Bool = false) -> FirstTaskProposal? {
        c.proposals.filter { !$0.isGoverned && (!planOnly || $0.plan != nil) }.max { ($0.at, $0.n) < ($1.at, $1.n) }
    }

    /// The person's own decision: their hand, or their message on this very task after
    /// it was asked, read by a run of this task.
    static func persons(_ p: FirstTaskProposal?, _ c: Context) -> FirstTaskProposal.Decision? {
        guard let p, let decision = p.decided else { return nil }
        if let run = p.run, c.taskOfRun(run) != c.task { return nil }
        if case .agent(let run, let id) = decision.by {
            guard let message = c.message(id), message.isPersons, message.task == c.task, message.at >= p.at, message.text.trimmingCharacters(in: .whitespacesAndNewlines) != "/new",
                  c.taskOfRun(run) == c.task else { return nil }
        }
        return decision
    }

    /// What the latest proposal came to, as the person said it. A plan that changed
    /// after its yes needs another; a yes to a later piece of work keeps the plan's.
    // theirs: server/src/services/onboarding-first-task-admission.ts#readOnboardingFirstTaskDecision at dadbc495
    public static func decision(_ c: Context) -> FirstTaskProposal.Outcome? {
        let last = latest(c)
        guard let decision = persons(last, c) else { return nil }
        if decision.outcome == .rejected { return .rejected }
        var target = last?.plan
        if target == nil {
            let planned = latest(c, planOnly: true)
            if let d = persons(planned, c), d.outcome == .accepted { target = planned?.plan }
        }
        if c.plan != nil || target != nil { guard let target, target == c.plan else { return nil } }
        return .accepted
    }

    public static let acceptanceRequired = "First-task proposal requires human acceptance before creating execution tasks."

    /// Why a run of this task may not make work yet, or nil.
    // theirs: server/src/services/onboarding-first-task-admission.ts#assertOnboardingFirstTaskCreationAllowed at dadbc495
    public static func creation(_ c: Context, waitsFor blockers: [String] = []) -> String? {
        guard decision(c) == .accepted else { return acceptanceRequired }
        return dependency(of: c.task, waitsFor: blockers)
    }

    /// A child cannot wait for the first task: that one waits for it.
    // theirs: server/src/services/onboarding-first-task-admission.ts#assertOnboardingFirstTaskDependenciesAllowed at dadbc495
    public static func dependency(of firstTask: String, waitsFor blockers: [String]) -> String? {
        blockers.contains(firstTask) ? "First-task execution tasks cannot be blocked by their onboarding task. Take it out, keep the others, and make the onboarding task wait for the child." : nil
    }

    /// It may be closed when the person said yes, or no; never by an agent's own word.
    // theirs: server/src/services/onboarding-first-task-admission.ts#onboardingFirstTaskCompletionAllowed at dadbc495
    public static func mayClose(_ c: Context) -> Bool { decision(c) != nil }

    /// What the person approved of the plan there is, and nothing else of it.
    public static func approvedPlan(_ c: Context) -> (plan: String, options: [FirstTaskProposal.Option])? {
        guard let plan = c.plan, let p = latest(c, planOnly: true), p.plan == plan, persons(p, c)?.outcome == .accepted else { return nil }
        return (plan, p.approved)
    }
}

/// The first task's brief: which skill it is, and how one task is proposed. Fixed when
/// the task is made.
// theirs: server/src/services/onboarding-first-task-assets.ts#buildOnboardingFirstTaskBrief at dadbc495
public enum FirstTaskBrief {
    public enum Mode: String, Codable, Sendable, CaseIterable { case confirmation, plan }

    public static func text(_ mode: Mode) -> String {
        """
        Use the `first-task` skill (/first-task) for this first task. Read its SKILL.md and follow it before responding, including on subsequent wakes of this task.

        Single-task proposal mode: `\(mode.rawValue)`.
        """
    }

    /// The name a new project's first agent is given by its role, unless the person wrote one.
    // theirs: ui/src/lib/onboarding-agent-role.ts#nextAgentNameForRole at dadbc495
    public static let defaultName = "Chief of staff"
    public static let roleNames = ["ceo": "CEO", "cto": "CTO", "cmo": "CMO", "cfo": "CFO", "engineer": "Engineer", "designer": "Designer", "pm": "PM", "qa": "QA", "devops": "DevOps", "researcher": "Researcher", "general": "General"]

    /// The roles a new project's first agent may have, the chief of staff first (T-O15).
    public static let roles: [(key: String, name: String)] = [("chief", defaultName)]
        + ["ceo", "cto", "cmo", "cfo", "engineer", "designer", "pm", "qa", "devops", "researcher", "general"].map { ($0, roleNames[$0] ?? $0) }

    /// The name a role gives, the chief's included, unless the person wrote their own.
    public static func agentName(_ current: String, role: String) -> String {
        guard role == "chief" else { return name(current, role: role) }
        let flat = current.trimmingCharacters(in: .whitespacesAndNewlines)
        return flat.isEmpty || roleNames.values.contains(flat) ? defaultName : current
    }

    public static func name(_ current: String, role: String) -> String {
        let flat = current.trimmingCharacters(in: .whitespacesAndNewlines)
        return flat.isEmpty || flat == defaultName || roleNames.values.contains(flat) ? roleNames[role] ?? current : current
    }
}

/// Where a project's first conversation can be kept (New project): a machine's lampd keeps it,
/// this Mac keeps none.
public enum FirstTaskPlace {
    /// Why «Talk it through» and «Give it one task» cannot be chosen here, and the machine one
    /// click switches to; nil when they can.
    public static func why(machine: String, hosts: [String]) -> (text: String, switchTo: String?)? {
        guard machine.isEmpty else { return nil }
        // Real use, 4 December 2026: grey, with no word of which machine to pick.
        guard let host = hosts.first else {
            return ("A machine's lampd keeps the first conversation; this Mac keeps none. Connect one in Settings › Other machines to start here.", nil)
        }
        return ("A machine's lampd keeps the first conversation; this Mac keeps none. Choose to run it on \(host).", host)
    }
}
