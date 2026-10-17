import Foundation
import LampBoardCore

/// The words a row carries: its second line, its right-hand slot, the sentence
/// VoiceOver reads and the card a long press shows.
///
/// The phone's own, beside the Core's `RowActivity` and `RowSummary`, which work
/// on the Mac's reducer state (`SessionState`, `Workspace`): a phone receives rows
/// already reduced, and its machine travels in the row's badge, not as `@host`.
/// The words themselves are the Mac's: the states' labels and the failure
/// reasons come from the Core.
enum RowText {

    /// Past this the second line is cut with an ellipsis.
    static let maxActivity = 80

    /// What the session is doing now, in the fewest words that say it.
    ///
    /// The Mac prefixes `@host` on a remote row. On the phone every row is
    /// remote, so the machine travels in the badge instead and the line keeps its words.
    static func activity(for row: LightRow, now: Date) -> String {
        let session = row.primary
        let doing: String?
        switch row.status {
        case .awaiting:
            doing = ask(for: session)
        case .failed:
            doing = session.failureReason?.detailedLabel ?? "the turn failed"
        case .working:
            if let stuck = session.stuckTool(at: now) {
                doing = "stuck \(ShortSpan.label(seconds: now.timeIntervalSince(stuck.since))) on " + (stuck.detail ?? stuck.tool)
            } else if let tool = session.runningTool {
                doing = tool.detail.map { "\(tool.tool) \($0)" } ?? tool.tool
            } else {
                doing = "working"
            }
        case .ready:
            doing = session.lastMessage.flatMap(firstLine) ?? "an answer to read"
        case .waiting:
            let holding = counted(session.waitingOn)
            doing = holding.isEmpty ? LightStatus.waiting.label : "waiting on " + holding
        case .idle:
            // Read from the session's file, idle is all it can say: a question
            // waiting for the person would look the same. Never passed off as calm.
            doing = session.stateBasis == .sessionFile ? Self.idleFromFile : nil
        }
        var parts = [doing ?? session.agent.displayName]
        if row.count > 1 { parts.append("+\(row.count - 1)") }
        return clean(parts.joined(separator: " · "))
    }

    /// The second line of an idle row read from the session's own file (D176).
    /// A wait for the person shows from the file (amber); an answer to read does not.
    /// Short enough to stay whole on a phone; VoiceOver says it in full.
    static let idleFromFile = "idle by its file · unread answers don't show"

    /// The second line of an amber row read from the session's own file: Claude
    /// Code's file says something waits for the person, never what. Nothing to
    /// Allow or Deny from here; opening the session is the way to answer.
    static let awaitingFromFile = "open it to answer"

    /// What a waiting session asks, in the words the row can honestly give: the
    /// question when its source carries one, otherwise that it waits.
    static func ask(for session: LightSession) -> String {
        if let ask = session.pendingAsk { return ask }
        return session.stateBasis == .sessionFile ? awaitingFromFile : LightStatus.awaiting.label
    }

    /// The right-hand slot: how long while it works, why when it stopped, how long ago otherwise.
    static func timeLabel(for session: LightSession, updatedAt: Date, now: Date) -> String {
        switch session.status {
        case .working, .waiting:
            if let stuck = session.stuckTool(at: now) {
                return "⌛ " + ShortSpan.label(seconds: now.timeIntervalSince(stuck.since))
            }
            return ShortSpan.label(seconds: now.timeIntervalSince(session.statusSince))
        case .failed:
            return (session.failureReason ?? .unknown).shortLabel
        case .idle, .awaiting, .ready:
            return ShortSpan.label(since: updatedAt, now: now)
        }
    }

    static func timeLabel(for row: LightRow, now: Date) -> String {
        timeLabel(for: row.primary, updatedAt: row.updatedAt, now: now)
    }

    /// One sentence for VoiceOver: the name, how many, the state, what it does, the context.
    /// The Mac's sentence, plus what the row's small marks say with colour or a glyph
    /// alone (the covered state's dot, `⚠`, `✉N`, the pin), which VoiceOver cannot see.
    static func accessibilitySentence(for row: LightRow, machine: String?, now: Date,
                                      expanded: Bool = false, focused: Bool = false) -> String {
        var parts = [row.displayName, row.status.label, activity(for: row, now: now)]
        if row.count > 1 { parts.insert("\(row.count) conversations", at: 1) }
        if !expanded, let covered = row.recalledStatus { parts.append("one also " + covered.label) }
        if let unread = row.unreadBadge { parts.append("\(unread.dropFirst()) unread answers") }
        if let conflict = row.sessions.compactMap(\.fileConflict).first { parts.append("file conflict on " + conflict) }
        if focused { parts.append("in focus") }
        if let machine { parts.append("on " + machine) }
        if row.primary.stateBasis == .sessionFile {
            parts.append("read from the session's file: an answer to read or a failure would not show")
        }
        // The ring's letter, spelled: VoiceOver cannot read a letter drawn in a ring.
        if let context = row.context { parts.append("context \(context.familyName) \(context.label)") }
        return parts.joined(separator: ", ")
    }

    /// The card's lines, the long-press preview.
    static func card(for row: LightRow, machine: String?, now: Date) -> [String] {
        var lines: [String] = []
        let session = row.primary
        lines.append("\(row.status.label.capitalized) · \(timeLabel(for: row, now: now))")
        if let machine { lines.append("on \(machine)") }
        lines.append(session.project)
        if row.count > 1 {
            for member in row.members {
                lines.append("\(member.status.label) — \(member.displayName)")
            }
        } else {
            lines.append(activity(for: row, now: now))
        }
        if let context = row.context {
            lines.append("Context \(context.label) · \(context.familyName) · \(session.agent.displayName)")
        }
        if let conflict = session.fileConflict { lines.append("⚠ " + conflict) }
        if let basis = session.stateBasis {
            lines.append(contentsOf: basis.unknowns.map { $0.prefix(1).uppercased() + $0.dropFirst() })
        }
        return lines
    }

    /// The bar's count: «1 needs you · 2 to read · 1 stopped». Nil when nothing waits.
    static func countLine(_ sessions: [LightSession]) -> String? {
        let needs = sessions.filter { $0.status == .awaiting }.count
        let toRead = sessions.filter { $0.status == .ready && $0.agent != .command }.count
        let stopped = sessions.filter { $0.status == .failed }.count
        var parts: [String] = []
        if needs > 0 { parts.append("\(needs) \(needs == 1 ? "needs" : "need") you") }
        if toRead > 0 { parts.append("\(toRead) to read") }
        if stopped > 0 { parts.append("\(stopped) stopped") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// `shell, monitor ×2`.
    static func counted(_ types: [String]) -> String {
        var totals: [(String, Int)] = []
        for type in types {
            if let index = totals.firstIndex(where: { $0.0 == type }) { totals[index].1 += 1 } else { totals.append((type, 1)) }
        }
        return totals.map { $0.1 > 1 ? "\($0.0) ×\($0.1)" : $0.0 }.joined(separator: ", ")
    }

    /// The machine as the second line names it, the Mac's `@host`: a host name's first
    /// label (`build.example.com` → `build`), a name with words kept whole, never long.
    static func machineShort(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let short: String
        if !trimmed.contains(" "), trimmed.contains("."), let label = trimmed.split(separator: ".").first, !label.isEmpty {
            short = String(label)
        } else {
            short = trimmed
        }
        return short.count > 16 ? String(short.prefix(15)) + "…" : short
    }

    /// The badge that says which machine: the first letter of the name the pairing gave it.
    static func machineInitial(_ name: String) -> String {
        guard let first = name.first(where: { $0.isLetter || $0.isNumber }) else { return "R" }
        return String(first).uppercased()
    }

    private static func firstLine(_ message: String) -> String? {
        message.prefix(2_000).split(whereSeparator: \.isNewline).map(String.init)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// One line: control characters become spaces, so a tab does not glue two words.
    private static func clean(_ text: String) -> String {
        let flat = String(String.UnicodeScalarView(text.unicodeScalars.map {
            CharacterSet.controlCharacters.contains($0) ? " " : $0
        })).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.count > maxActivity ? String(flat.prefix(maxActivity - 1)) + "…" : flat
    }
}
