import Foundation

/// The one step `lampd` writes on a card of its own (D360-D362): try a run once more, go on from a
/// run nobody can prove ended, try a role again. Read back into one of three verbs and never run as
/// a line of shell: a step written by anybody else, or in another shape, is nothing here.
public enum CardStep: Equatable, Sendable {
    case retry(task: String)
    case resume(task: String)
    case roleTest(project: String, role: String)
    /// A role in error back to idle, as `lampd role clear` (T-L20, Paperclip's clear-error).
    case roleClear(project: String, role: String)
    /// An ask-first action's card (A-I30): the person's yes to that very call, run once.
    case approve(action: String)

    /// What a machine says when it runs them (`payload.can`).
    public static let can = "step"
    /// What a machine says when it drops a card's task (`payload.can`).
    public static let dropCan = "drop"

    /// The task a run's card is about, which «Drop it» drops; nil for a role's test.
    public var task: String? {
        switch self {
        case .retry(let task), .resume(let task): return task
        case .roleTest, .roleClear, .approve: return nil
        }
    }

    /// Whether the card has its second button: «Drop it» for a run's task, «Decline» for an action.
    public var drops: Bool {
        if case .approve = self { return true }
        return task != nil
    }

    /// The second button's words.
    public var dropLabel: String {
        if case .approve = self { return "Decline" }
        return "Drop it"
    }

    /// The card's step, when `lampd` wrote the card and the step is one of the three.
    public static func of(_ item: RegistroItem) -> CardStep? {
        guard item.author == "lampd", item.source.via == ItemSource.executor else { return nil }
        return of(item.step)
    }

    public static func of(_ step: String?) -> CardStep? {
        guard let words = step?.split(separator: " ").map(String.init), words.count >= 4, words[0] == "lampd" else { return nil }
        func value(_ name: String) -> String? {
            guard let at = words.firstIndex(of: "--" + name), at + 1 < words.count, isName(words[at + 1]) else { return nil }
            return words[at + 1]
        }
        switch (words[1], words[2]) {
        case ("task", "retry") where words.count == 5: return value("id").map { .retry(task: $0) }
        case ("task", "resume") where words.count == 5: return value("id").map { .resume(task: $0) }
        case ("action", "approve") where words.count == 5: return value("id").map { .approve(action: $0) }
        case ("role", "test") where words.count == 7:
            guard let project = value("project"), let role = value("role") else { return nil }
            return .roleTest(project: project, role: role)
        case ("role", "clear") where words.count == 7:
            guard let project = value("project"), let role = value("role") else { return nil }
            return .roleClear(project: project, role: role)
        default: return nil
        }
    }

    /// Letters, digits and `._-:/@`, as `lampd` names a task, a project or a role.
    static func isName(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 200 && !text.hasPrefix("-")
            && text.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || "._-:/@".unicodeScalars.contains($0) }
    }

    /// Whether a press runs it here (D346). «Try now» spends the role's hello, and no cap counts a
    /// hello yet: it is refused, and drawn as a command to copy, until one does.
    public var runs: Bool {
        if case .roleTest = self { return false }
        return true
    }

    /// Said when «Try now» is pressed all the same.
    public static let helloWaits = "«Try now» spends the role's hello, and no cap counts a hello yet: it waits for that"

    /// The mock's words for its button, and under it.
    public var label: String {
        switch self {
        case .retry: return "Try once more"
        case .resume: return "Go on from there"
        case .roleTest: return "Try now"
        case .roleClear: return "Clear error"
        case .approve: return "Approve and run"
        }
    }

    /// Its words on a card of this kind: a task held because it could not start (E-F13) is the
    /// person's to put right, and «Try again» starts it, as `lampd task resume`.
    public func label(on kind: ItemKind?) -> String { heldAtStart(kind) ? "Try again" : label }

    public func small(on kind: ItemKind?) -> String? { heldAtStart(kind) ? "Starts it again, as it is set up now" : small }

    private func heldAtStart(_ kind: ItemKind?) -> Bool {
        if case .resume = self, kind == .onlyYou { return true }
        return false
    }

    /// The mock's line under it; none under «Try now».
    public var small: String? {
        switch self {
        case .retry: return "Starts one new run"
        case .resume: return "Reads what it had done first"
        case .roleTest: return nil
        case .roleClear: return "Back to idle; nothing is started"
        case .approve: return "Runs exactly these words, once"
        }
    }
}
