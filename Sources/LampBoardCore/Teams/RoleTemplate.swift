// Ported from Paperclip (github.com/paperclipai/paperclip),
// skills/paperclip-create-agent/references/agents/*.md, baseline-role-guide.md and
// server/src/onboarding-assets/default/AGENTS.md at dadbc495. MIT, Copyright (c) 2025
// Paperclip AI. Changed: a role of a project; what a role is told of the person added
// after its words. See Ported/PAPERCLIP.md.
import Foundation

/// The words a new role starts from (T-H13, T-H16): one short paragraph of who it is
/// and what it owns, and how it speaks to the person. No manual of work: the project's
/// own files and its skills are that.
public enum RoleTemplate: String, CaseIterable, Sendable {
    case coder, qa, security, ux

    public var title: String {
        switch self {
        case .coder: return "Software Engineer"
        case .qa: return "QA Engineer"
        case .security: return "Security Engineer"
        case .ux: return "Principal Product Designer (UX)"
        }
    }

    /// What such a role is asked for, one line.
    public var capabilities: String {
        switch self {
        case .coder: return "Implements coding tasks, writes and edits code, debugs issues, adds focused tests, and coordinates with QA and engineering leadership."
        case .qa: return "Owns manual and automated QA workflows, reproduces defects, validates fixes end-to-end, captures evidence, and reports concise actionable findings."
        case .security: return "Owns security posture across code, architecture, APIs, deployments, dependencies, and agent tool use; threat-models early, reviews concretely, and drives remediations with evidence."
        case .ux: return "Owns product UX strategy, interaction design, user research, and design-system quality."
        }
    }

    func words(name: String, project: String) -> String {
        switch self {
        case .coder: return "You are \(name), a software engineer at \(project). You own software implementation and maintenance for the project."
        case .qa: return "You are \(name), a QA engineer at \(project). You verify product behavior, reproduce defects, and report actionable findings with evidence."
        case .security: return "You are \(name), a security engineer at \(project). You own security reviews, threat modeling, and security defect remediation. Handle private vulnerabilities through the project's confidential disclosure workflow."
        case .ux: return "You are \(name), a product designer at \(project). You own product user experience, interaction design, accessibility, and design-system coherence."
        }
    }

    public func instructions(name: String, project: String) -> String { words(name: Self.named(name), project: project) + "\n\n" + Self.contract(project) }

    // theirs: server/src/onboarding-assets/default/AGENTS.md at dadbc495
    /// A role nobody wrote words for.
    public static func standard(name: String, project: String) -> String { "You are \(named(name)), a role of \(project).\n\n" + contract(project) }

    static func named(_ name: String) -> String {
        let words = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? "a role" : words
    }

    /// What every role is told of the person it works for.
    static func contract(_ project: String) -> String {
        "Say at the end of each turn what you did and what you need. Settle what you can under the project's directives; what only the person can decide or do, "
            + "ask them once, with your proposal, through `lampd item new --project \(project)`."
    }
}
