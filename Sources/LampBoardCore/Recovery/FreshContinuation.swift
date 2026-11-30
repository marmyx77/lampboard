// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/fresh-continuation-fallback.ts at dadbc495: `freshContinuationNote`
// and what it lists of a run that was cut off. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: what a run did is read from its own log, a call with no result being an outcome
// nobody knows; items of the Registro in place of subtasks and comments; one machine, one
// folder. See Ported/PAPERCLIP.md.
import Foundation

/// What a run that takes up a cut one is told of it (E-R22): which run, what it made, and
/// each of its actions whose outcome nobody knows.
public enum FreshContinuation {

    public struct Call: Equatable, Sendable {
        public var id: String
        public var name: String
        /// Its first words.
        public var detail: String
        public init(id: String, name: String, detail: String) { self.id = id; self.name = name; self.detail = detail }
    }

    static let most = 20
    static let detailChars = 160

    /// The calls of a run's log that have no result after them, in the order they were made.
    /// - Parameter lines: what its program wrote, a line each.
    public static func unverified(_ lines: [String]) -> [Call] {
        var open: [Call] = []
        for line in lines {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let message = object["message"] as? [String: Any], let content = message["content"] as? [[String: Any]] else { continue }
            for block in content {
                switch block["type"] as? String {
                case "tool_use":
                    guard let id = block["id"] as? String, !open.contains(where: { $0.id == id }) else { continue }
                    open.append(Call(id: id, name: block["name"] as? String ?? "a tool", detail: detail(block["input"])))
                case "tool_result":
                    if let id = block["tool_use_id"] as? String { open.removeAll { $0.id == id } }
                default: break
                }
            }
        }
        return open
    }

    static func detail(_ input: Any?) -> String {
        guard let input = input as? [String: Any] else { return "" }
        let first = ["command", "file_path", "path", "url", "pattern", "description", "prompt"].compactMap { input[$0] as? String }.first
            ?? input.keys.sorted().compactMap { input[$0] as? String }.first ?? ""
        let line = first.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.count > detailChars ? String(line.prefix(detailChars - 1)) + "…" : line
    }

    public struct Left: Equatable, Sendable {
        /// What it had read from the person.
        public var read: [String]
        /// Said by the person after it read: new to whoever goes on.
        public var changed: [String]
        public var items: [String]
        public var notes: [String]
        public init(read: [String] = [], changed: [String] = [], items: [String] = [], notes: [String] = []) { self.read = read; self.changed = changed; self.items = items; self.notes = notes }
    }

    /// It names no person who must act.
    // theirs: server/src/services/fresh-continuation-fallback.ts#freshContinuationNote at dadbc495
    public static func note(run: String, unverified: [Call], left: Left = Left()) -> String {
        let named = unverified.prefix(most).map { $0.detail.isEmpty ? $0.name : "\($0.name) «\($0.detail)»" }
        let more = unverified.count > most ? " and \(unverified.count - most) more" : ""
        let actions = named.isEmpty
            ? "No action of that run is recorded with an unknown outcome; check the recent history before repeating any side effect."
            : "These actions of that run have unverified outcomes: \(named.joined(separator: ", "))\(more). For each one, first check whether it took effect."
        let guidance = "Completed actions with recorded results are still not repeated; this applies only to the actions above, whose outcome is unknown. "
            + "If an action did not take effect, or repeating it is safe, do it again and continue. "
            + "If repeating it would be a step the person alone can take, or one that cannot be undone, ask for it in the Registro. "
            + "Nothing about the previous attempt needs to be restored before you continue."
        let read = left.read.isEmpty ? "" : " That run had already read these messages from the person: \(left.read.joined(separator: ", ")). Answer each once; what it did after reading is below."
        let changed = left.changed.isEmpty ? "" : " The person said these after that run read them, so it never saw them: \(left.changed.joined(separator: ", "))."
        var made: [String] = []
        if !left.items.isEmpty { made.append("wrote items \(left.items.joined(separator: ", "))") }
        if !left.notes.isEmpty { made.append("left notes on \(left.notes.joined(separator: ", "))") }
        let existing = made.isEmpty ? "" : " That run already did these, and they exist now: \(made.joined(separator: "; ")). Do not write them again; read them and continue from where they leave off."
        return "The previous attempt (run \(run)) was cut off before it finished. This run starts from the files as they are.\(read)\(changed)\(existing) \(actions) \(guidance)"
    }
}

/// How a role stands after its last runs (E-R23): it says what went wrong until one ends well.
public struct RoleTrouble: Codable, Equatable, Sendable {
    public var reason: String
    public var since: Date
    /// Runs in a row that did not end well.
    public var times: Int
    public init(reason: String, since: Date, times: Int) { self.reason = reason; self.since = since; self.times = times }

    static let most = 500

    // theirs: server/src/services/heartbeat/agent-status.ts#errorReason at dadbc495
    static func words(_ reason: String?) -> String? {
        guard let trimmed = reason?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed.count > most ? String(trimmed.prefix(most - 1)) + "…" : trimmed
    }

    public struct Run: Equatable, Sendable {
        public var state: RunState
        public var reason: String?
        public var endedAt: Date?
        /// The provider was not reached: nothing is wrong with the role.
        public var beforeWork: Bool
        public init(_ state: RunState, reason: String? = nil, endedAt: Date?, beforeWork: Bool = false) { self.state = state; self.reason = reason; self.endedAt = endedAt; self.beforeWork = beforeWork }
    }

    /// - Parameter runs: newest end first. One that is going says nothing; one stopped, or cut by the machine, neither.
    // theirs: server/src/services/heartbeat/agent-status.ts#settledStatus at dadbc495
    public static func of(_ runs: [Run]) -> RoleTrouble? {
        var out: RoleTrouble?
        for run in runs where run.endedAt != nil {
            switch run.state {
            case .succeeded: return out
            case .failed, .timedOut:
                // Before any work, the role is as it was.
                if run.state == .failed, run.beforeWork { if out == nil { return nil }; continue }
                let at = run.endedAt ?? .distantPast
                out = RoleTrouble(reason: out?.reason ?? words(run.reason) ?? "it ended without saying why", since: at, times: (out?.times ?? 0) + 1)
            default: if out == nil { return nil }
            }
        }
        return out
    }
}
