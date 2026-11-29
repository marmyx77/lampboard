// Ported from Paperclip (github.com/paperclipai/paperclip), ui/src/lib/assignees.ts at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: an item's owner, its
// conversation and its log in place of an issue's activity; one person. See
// Ported/PAPERCLIP.md.
import Foundation

/// To whom an item is given first (T-C18).
public enum GiveSuggestion: Equatable, Sendable {
    case role(String)
    case conversation(String)
    case person

    // theirs: ui/src/lib/assignees.ts#assigneeValueFromSelection at dadbc495
    /// As a gift names it: `project/role`, `project#session`, `you`.
    public var text: String {
        switch self {
        case .role(let key), .conversation(let key): return key
        case .person: return "you"
        }
    }

    // theirs: ui/src/lib/assignees.ts#parseAssigneeValue at dadbc495
    /// Nil for nobody. A bare role is one of `project`.
    public init?(_ text: String, project: String) {
        let words = text.trimmed
        guard !words.isEmpty else { return nil }
        if words == "you" { self = .person; return }
        if let hash = words.firstIndex(of: "#") {
            guard words.index(after: hash) < words.endIndex, words.startIndex < hash else { return nil }
            self = .conversation(words)
            return
        }
        guard words.contains("/") else { self = .role("\(project)/\(words)"); return }
        let parts = words.components(separatedBy: "/")
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        self = .role(words)
    }

    // theirs: ui/src/lib/assignees.ts#formatAssigneeUserLabel at dadbc495
    public var label: String {
        switch self {
        case .person: return "You"
        case .role(let key): return GiveTarget.name(of: key)
        case .conversation(let key): return GiveTarget.name(of: key)
        }
    }

    // theirs: ui/src/lib/assignees.ts#suggestedCommentAssigneeValue at dadbc495
    /// The role that last handed the person this item; then the last role that wrote in
    /// it; then its own. Never the one named, which has it now.
    /// - Parameter current: who asks, or has it, as `project/role`.
    public static func of(_ entry: RegistroState.Entry, current: String? = nil) -> GiveSuggestion? {
        let project = entry.item.owner.project
        func key(_ role: String?) -> String? {
            guard let role, TeamFormat.isSlug(role) else { return nil }
            let key = "\(project)/\(role)"
            return key == current ? nil : key
        }
        // Its writer handed it to the person, unless it was given on since.
        let handed = entry.givenTo == nil || entry.givenTo == "you" ? key(entry.item.owner.role) : nil
        if let suggested = entry.item.suggested.flatMap({ GiveSuggestion($0, project: project) }), suggested.text != current { return suggested }
        if let handed { return .role(handed) }
        for word in entry.thread.reversed() where word.message.by == "agent" {
            if let key = key(word.message.name) { return .role(key) }
        }
        return key(entry.item.owner.role).map { .role($0) }
    }

    /// The ones an item may be given to, the one it is suggested to first (T-C18).
    public static func first(_ targets: [GiveTarget], for entry: RegistroState.Entry) -> [GiveTarget] {
        let current = entry.givenTo.flatMap { GiveSuggestion($0, project: entry.item.owner.project)?.text }
        guard let wanted = of(entry, current: current), let i = targets.firstIndex(where: { $0.id == wanted.text }) else { return targets }
        return [targets[i]] + targets[..<i] + targets[(i + 1)...]
    }
}
