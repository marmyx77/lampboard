import Foundation
import LampBoardCore

/// The phone's way in: from «something is amber» to «I answered it» in the fewest
/// steps. Pure functions, so every rule here is tested without drawing.

/// An answer to Claude Code's permission dialog, as the keys the dialog reads.
///
/// `1` picks «Yes» whatever the highlight; Esc is «No, and tell Claude what to do
/// differently». Never `2`: in Claude Code's dialogs the second choice is a kind of
/// yes («…and don't ask again»), so a number for «no» would grant what it denies.
enum PermissionAnswer: String, CaseIterable, Sendable, Equatable {
    case yes
    case no

    var bytes: [UInt8] {
        switch self {
        case .yes: return [0x31]
        case .no: return [0x1b]
        }
    }

    /// The key a hardware keyboard would press for it, shown beside the button.
    var keyHint: String {
        switch self {
        case .yes: return "1"
        case .no: return "esc"
        }
    }
}

/// What an Allow would let run, when it destroys: the Core's own reading of the
/// command (`PermissionImpact`, D87), the same words the Mac's card shows. A
/// command it does not know is not said to be safe; it is said nothing about.
enum AskImpact {
    /// `deletes recursively` for `Bash: rm -rf build`, or `nil`.
    static func warning(for ask: String?) -> String? {
        guard let ask else { return nil }
        let parts = ask.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let (tool, line) = parts.count == 2 ? (parts[0], parts[1]) : ("Bash", ask)
        guard let impact = PermissionImpact.of(tool: tool, line: line), PermissionImpact.warns(impact) else { return nil }
        return impact
    }
}

/// An Allow that waits for a second yes: the command destroys.
struct PendingAllow: Identifiable, Equatable, Sendable {
    let sessionId: String
    let ask: String
    let impact: String
    var id: String { sessionId }
}

/// The sessions that need the person, in the person's order: the column's rows from
/// the top, a project's conversations in their order, then the hidden ones (hiding is
/// not forgetting). The column itself never moves for this (D23).
enum WaitingQueue {

    static func needingYou(rows: [LightRow], hidden: [LightSession] = []) -> [LightSession] {
        let inRows = rows.flatMap { row in row.members.filter { $0.status == .awaiting } }
        let seen = Set(inRows.map(\.id))
        let inHidden = hidden.filter { $0.status == .awaiting && !seen.contains($0.id) }
            .sorted(by: LightLayout.urgencyFirst)
        return inRows + inHidden
    }

    /// What the jump bar points at: the first session of the queue whose row is not on
    /// screen, and how many more wait out of sight. A row in view already carries its
    /// own way in (Allow, Deny, a tap), so the bar never repeats it; nil when every
    /// waiting session is in view.
    static func jumpTarget(in queue: [LightSession], onScreen: Set<String>) -> JumpTarget? {
        let outOfSight = queue.filter { !onScreen.contains($0.id) }
        guard let first = outOfSight.first else { return nil }
        return JumpTarget(session: first, more: outOfSight.count - 1)
    }

    /// The next one after `current`, wrapping; the first when `current` is not in the list.
    static func next(after current: String?, in queue: [LightSession]) -> LightSession? {
        guard !queue.isEmpty else { return nil }
        guard let current, let index = queue.firstIndex(where: { $0.id == current }) else { return queue[0] }
        return queue[(index + 1) % queue.count]
    }
}

/// The count of what waits, as a headline and the line under it.
struct WaitingSummary: Equatable, Sendable {
    let headline: String
    let detail: String?
    /// The state the headline is about: its lamp stands beside it.
    let status: LightStatus?

    static func of(_ sessions: [LightSession]) -> WaitingSummary {
        let needs = sessions.filter { $0.status == .awaiting }.count
        let toRead = sessions.filter { $0.status == .ready && $0.agent != .command }.count
        let stopped = sessions.filter { $0.status == .failed }.count
        let working = sessions.filter { $0.status == .working }.count

        var parts: [(LightStatus, String)] = []
        if needs > 0 { parts.append((.awaiting, "\(needs) \(needs == 1 ? "needs" : "need") you")) }
        if toRead > 0 { parts.append((.ready, "\(toRead) to read")) }
        if stopped > 0 { parts.append((.failed, "\(stopped) stopped")) }

        guard let first = parts.first else {
            // Rows read from the sessions' own files show a wait for the person
            // but not an answer to read: «nothing needs you» would claim what
            // nobody heard (D176).
            let unheard = sessions.filter { $0.stateBasis != nil }.count
            var details: [String] = []
            if working > 0 { details.append("\(working) working") }
            if unheard > 0 {
                details.append("\(unheard) read from session files, where an answer to read would not show")
                return WaitingSummary(headline: "Nothing seen waiting", detail: details.joined(separator: " · "), status: nil)
            }
            return WaitingSummary(headline: "Nothing needs you", detail: details.first, status: nil)
        }
        let rest = parts.dropFirst().map(\.1)
        return WaitingSummary(headline: first.1, detail: rest.isEmpty ? nil : rest.joined(separator: " · "),
                              status: first.0)
    }
}

/// The line under a session's name in the terminal and the reading: where it runs and
/// how full its context is. The Hub's «machine · surface · mode · letter», with what a
/// phone reader can use: no surface (it is always a terminal here), the mode only when
/// it is not the default, the model spelled out.
enum SessionMeta {

    static func line(for session: LightSession, machine: String) -> String {
        var parts = [machine]
        if let context = session.context {
            parts.append(context.percent == nil ? context.familyName : "\(context.familyName) \(context.label)")
        } else if session.agent != .claudeCode {
            parts.append(session.agent.displayName)
        }
        if let mode = session.permissionMode, let words = modeWords(mode) { parts.append(words) }
        return parts.joined(separator: " · ")
    }

    /// Claude Code's own names for its modes; nothing for the default one.
    static func modeWords(_ mode: String) -> String? {
        switch mode {
        case "", "default": return nil
        case "acceptEdits": return "accepting edits"
        case "plan": return "plan mode"
        case "bypassPermissions": return "bypassing permissions"
        default: return mode
        }
    }
}

/// Finding a row by what it says: its name, its folder, its machine, what it is doing.
enum LightsSearch {

    static func filter(_ rows: [LightRow], query: String, machine: (String) -> String, now: Date) -> [LightRow] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return rows }
        return rows.filter { row in
            let haystack = ([row.displayName, row.project, machine(row.sourceId), RowText.activity(for: row, now: now)]
                + row.sessions.map(\.displayName)).joined(separator: " ").lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    /// `@name message` (H1.6-4), read by the Mac bar's own rule (`CommandBar`):
    /// the sessions the name finds, by their names, and what to say. `nil` for
    /// any other query, and for a name with nothing to say yet.
    static func mention(_ rows: [LightRow], query: String) -> (sessions: [LightSession], message: String)? {
        guard case .mention(let name, let message) = CommandBar.parse(query), !name.isEmpty, !message.isEmpty else { return nil }
        let wanted = name.lowercased()
        let found = rows.flatMap(\.sessions).filter { session in
            session.displayName.lowercased().contains(wanted) || session.folderName.lowercased().contains(wanted)
        }
        // The one called exactly so, when there is one, as the Mac's bar does.
        let exact = found.filter { $0.displayName.lowercased() == wanted || $0.folderName.lowercased() == wanted }
        return (exact.count == 1 ? exact : found, message)
    }
}

/// The session the jump bar offers, and how many others wait out of sight.
struct JumpTarget: Equatable {
    let session: LightSession
    let more: Int
}
