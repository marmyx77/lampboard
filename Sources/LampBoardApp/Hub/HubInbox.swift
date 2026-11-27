import Combine
import Foundation
import LampBoardCore
import SwiftUI

/// The Registro's Inbox in the Hub (ADR-69, D191): one row at the top of the
/// column, and one page at the centre — Broken, Needs you, FYI, History. The
/// rows of the sessions do not change: the Inbox sits above them, apart.
@MainActor
final class HubInboxFeed: ObservableObject {
    /// Every machine's Inbox, as one (the person sees everything, Q9).
    @Published private(set) var inbox: RegistroInboxJSON.Payload?
    @Published var chosen: String?
    @Published var historyShown = false
    private var watch: AnyCancellable?

    init(inboxes: AnyPublisher<[String: RegistroInboxJSON.Payload], Never>) {
        watch = inboxes.map(RegistroInboxJSON.merge).receive(on: RunLoop.main)
            .sink { [weak self] merged in self?.inbox = merged }
    }

    /// For the tests and the demo: a fixed Inbox.
    init(fixed: RegistroInboxJSON.Payload?) { inbox = fixed }

    var row: RegistroInboxJSON.RowPayload? {
        guard let chosen else { return nil }
        return inbox?.rows.first { $0.id == chosen }
    }
}

/// What the Inbox draws, worked out without SwiftUI so the tests read it.
enum HubInboxText {

    static func sectionTitle(_ section: String) -> String {
        switch section {
        case "broken": return "Broken"
        case "needsYou": return "Needs you"
        case "fyi": return "FYI"
        default: return "History"
        }
    }

    /// The one time on the right of a row.
    static func time(_ row: RegistroInboxJSON.RowPayload, now: Date) -> String {
        let clock = row.time.formatted(date: .omitted, time: .shortened)
        switch (row.section, row.phase) {
        case ("broken", "back"?): return "back \(clock)"
        case ("broken", "cant_tell"?): return "no check since \(clock)"
        case ("broken", _): return RelativeTime.label(for: row.time, now: now)
        case ("needsYou", _): return row.deadline != nil ? "by \(clock)" : RelativeTime.label(for: row.time, now: now)
        default: return RelativeTime.label(for: row.time, now: now)
        }
    }

    /// The line under the headline: the last real check, or that it stopped.
    static func beat(_ inbox: RegistroInboxJSON.Payload) -> String {
        guard let beat = inbox.heartbeat else { return "Can't check: no machine has looked yet" }
        let clock = beat.formatted(date: .omitted, time: .shortened)
        return inbox.cantCheck ? "Can't check since \(clock)" : "Checked \(clock)"
    }

    static func color(_ mark: String) -> Color {
        switch mark {
        case "red": return HubPalette.red
        case "amber": return HubPalette.amber
        case "green": return HubPalette.green
        default: return HubPalette.muted
        }
    }

    static func detailLines(_ row: RegistroInboxJSON.RowPayload) -> [String] {
        var lines: [String] = []
        lines.append("\(row.project) · \(row.account)")
        if row.count > 1 { lines.append("\(row.count) times") }
        if let phase = row.phase { lines.append("State: \(phaseText(phase))") }
        if let deadline = row.deadline {
            lines.append("If you do nothing: the deadline falls at \(deadline.formatted(date: .abbreviated, time: .shortened)); "
                         + "a proposal runs on its own only where the project switched it on, and only if the rule calls it reversible.")
        } else if row.section == "needsYou" {
            lines.append("If you do nothing: nothing happens, it waits for you.")
        }
        if row.maybeAnswered { lines.append("You wrote in the conversation since: maybe answered, the agent confirms.") }
        if let note = row.directorNote { lines.append("The director: \(note)") }
        if row.directorUnseen { lines.append("The director has not seen this: it is not answering.") }
        if let gone = row.ownerGoneTo { lines.append("Its owner is gone: passed to \(gone).") }
        if let reason = row.closeReason { lines.append("Closed: \(reason.replacingOccurrences(of: "_", with: " ")).") }
        return lines
    }

    static func phaseText(_ phase: String) -> String {
        switch phase {
        case "broken": return "broken"
        case "back": return "back, watching"
        case "cant_tell": return "can't tell: the check itself is not running"
        case "history": return "closed"
        default: return phase
        }
    }
}

/// The row above the sessions: the one number, and the headline.
struct HubInboxRow: View {
    @ObservedObject var feed: HubInboxFeed
    let selected: Bool
    let open: () -> Void

    var body: some View {
        let inbox = feed.inbox
        Button(action: open) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "tray.full").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle((inbox?.needsYou ?? 0) > 0 ? HubPalette.amber : HubPalette.muted).padding(.top, 2)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text("Inbox").font(.system(size: 13, weight: .semibold)).foregroundStyle(HubPalette.ink)
                        Spacer(minLength: 4)
                        if let count = inbox?.needsYou, count > 0 {
                            Text("\(count)").font(.system(size: 10, weight: .bold)).monospacedDigit()
                                .foregroundStyle(HubPalette.window)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(HubPalette.amber))
                        }
                    }
                    Text(inbox.map { $0.cantCheck ? HubInboxText.beat($0) : $0.headline } ?? "No machine sends an Inbox yet")
                        .font(.system(size: 11))
                        .foregroundStyle(inbox?.cantCheck == true ? HubPalette.red : HubPalette.muted)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? HubPalette.accentSoft : .clear))
            .overlay(alignment: .leading) {
                if selected { Rectangle().fill(HubPalette.accent).frame(width: 3) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hub.inbox")
        .accessibilityLabel("Inbox, \(inbox?.needsYou ?? 0) need you")
    }
}

/// The page at the centre.
struct HubInboxView: View {
    @ObservedObject var feed: HubInboxFeed

    var body: some View {
        HStack(spacing: 0) {
            list.frame(minWidth: 300, idealWidth: 380, maxWidth: 460)
            Rectangle().fill(HubPalette.line).frame(width: 1)
            detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(HubPalette.panel)
        .accessibilityIdentifier("hub.inbox.page")
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let inbox = feed.inbox {
                VStack(alignment: .leading, spacing: 2) {
                    Text(inbox.headline).font(.system(size: 15, weight: .semibold)).foregroundStyle(HubPalette.ink)
                    Text(HubInboxText.beat(inbox)).font(.system(size: 11))
                        .foregroundStyle(inbox.cantCheck ? HubPalette.red : HubPalette.muted)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                Rectangle().fill(HubPalette.line).frame(height: 1)
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(["broken", "needsYou", "fyi"], id: \.self) { section in
                            let rows = inbox.rows.filter { $0.section == section }
                            if !rows.isEmpty { sectionView(section, rows) }
                        }
                        let history = inbox.rows.filter { $0.section == "history" }
                        if !history.isEmpty {
                            Button(feed.historyShown ? "Hide History" : "History (\(history.count))") { feed.historyShown.toggle() }
                                .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(HubPalette.accent).padding(.horizontal, 14).padding(.vertical, 8)
                            if feed.historyShown { sectionView("history", history) }
                        }
                    }
                }
            } else {
                Text("No machine sends an Inbox yet. It comes from lampd, the service on a Linux machine.")
                    .font(.system(size: 12)).foregroundStyle(HubPalette.muted).padding(14)
                Spacer()
            }
        }
    }

    private func sectionView(_ section: String, _ rows: [RegistroInboxJSON.RowPayload]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(HubInboxText.sectionTitle(section).uppercased())
                .font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(HubPalette.muted)
                .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 4)
            ForEach(rows, id: \.id) { row in rowView(row) }
        }
    }

    private func rowView(_ row: RegistroInboxJSON.RowPayload) -> some View {
        let chosen = feed.chosen == row.id
        return Button { feed.chosen = row.id } label: {
            HStack(alignment: .top, spacing: 8) {
                Group {
                    if row.mark == "hollow" {
                        Circle().stroke(HubPalette.red, lineWidth: 1.5)
                    } else {
                        Circle().fill(HubInboxText.color(row.mark))
                    }
                }
                .frame(width: 8, height: 8).padding(.top, 4)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(HubPalette.ink)
                        .lineLimit(2).multilineTextAlignment(.leading)
                    Text(row.project + (row.count > 1 ? " · ×\(row.count)" : "") + (row.maybeAnswered ? " · maybe answered" : ""))
                        .font(.system(size: 11)).foregroundStyle(HubPalette.muted).lineLimit(1)
                }
                Spacer(minLength: 6)
                Text(HubInboxText.time(row, now: Date())).font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(HubPalette.muted)
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(chosen ? HubPalette.accentSoft : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hub.inbox.row.\(row.id)")
    }

    @ViewBuilder private var detail: some View {
        if let row = feed.row {
            VStack(alignment: .leading, spacing: 10) {
                Text(HubInboxText.sectionTitle(row.section).uppercased())
                    .font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(HubPalette.muted)
                Text(row.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(HubPalette.ink)
                ForEach(HubInboxText.detailLines(row), id: \.self) { line in
                    Text(line).font(.system(size: 12.5)).foregroundStyle(HubPalette.ink.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Answering from here comes with the next step; today the agent's conversation is where you answer.")
                    .font(.system(size: 11)).foregroundStyle(HubPalette.muted)
            }
            .padding(18)
        } else {
            Text("Choose an item to see what it is, what happens if you do nothing, and where it comes from.")
                .font(.system(size: 12)).foregroundStyle(HubPalette.muted).padding(18)
        }
    }
}
