import AppKit
import Foundation
import LampBoardCore
import LocalAuthentication
import SwiftUI

/// What a button does outside the Registro: a browser, a conversation, the
/// pasteboard, who the person is.
@MainActor
struct HubInboxHands {
    var open: (URL) -> Void = { _ in }
    /// A file a run made, read where it is and opened (machine, its folder, its path).
    var openMade: (_ host: String?, _ folder: String, _ path: String) -> Void = { _, _, _ in }
    /// The conversation shown at the centre, opened from the item; false when this
    /// Mac has no row for it.
    var show: (_ from: RegistroInboxJSON.RowPayload, _ session: String) -> Bool = { _, _ in false }
    /// Taken up again in its folder; shown when it was asked from an item to be read.
    var resume: (_ session: String, _ folder: String, _ host: String?, _ from: RegistroInboxJSON.RowPayload?, _ name: String?) -> Void = { _, _, _, _, _ in }
    /// A conversation of a project started; false when the person is asked where first.
    /// `failed` says why one that was started did not come up.
    var start: (_ project: String, _ folder: String?, _ host: String?, _ failed: @escaping @MainActor (String) -> Void) -> Bool = { _, _, _, _ in false }
    /// The project's page, from the project's name in an item's header; false when
    /// nothing here says where the project is.
    var project: (_ project: String, _ folder: String?, _ host: String?) -> Bool = { _, _, _ in false }
    /// A conversation's state in the column, when it has a row there.
    var status: (_ session: String) -> SessionStatus? = { _ in nil }
    var copy: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// Said aloud where the screen is read aloud: a refusal is not only drawn (A-U04).
    var announce: (String) -> Void = { text in
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
    /// Pictures the person chooses.
    var pictures: (_ several: Bool) -> [Data] = { HubInboxPictures.choose(several: $0) }
    /// Touch ID, or the account's password.
    var confirm: (_ reason: String, _ answer: @escaping @MainActor (Bool) -> Void) -> Void = { reason, answer in
        let context = LAContext()
        var problem: NSError?
        // A Mac with nothing to ask with still has its person in front of it.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else { return answer(true) }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { yes, _ in
            Task { @MainActor in answer(yes) }
        }
    }
    /// A role proposal answered where its team is; false when no team here has it.
    var proposal: (_ host: String, _ item: String, _ add: Bool) -> Bool = { _, _, _ in false }
}

/// The Inbox's words outside its page.
enum HubInboxText {

    /// The one time on the right of a project page's row.
    static func time(_ row: RegistroInboxJSON.RowPayload, now: Date) -> String {
        let clock = row.time.formatted(date: .omitted, time: .shortened)
        switch (row.section, row.phase) {
        case ("broken", "back"?): return "back \(clock)"
        case ("broken", "cant_tell"?): return "no check since \(clock)"
        case ("needsYou", _) where row.deadline != nil: return "by \(clock)"
        default: return RelativeTime.label(for: row.time, now: now)
        }
    }

    /// The last real check, or that it stopped.
    static func beat(_ inbox: RegistroInboxJSON.Payload) -> String {
        guard let beat = inbox.heartbeat else { return "Can't check: no machine has looked yet" }
        let clock = beat.formatted(date: .omitted, time: .shortened)
        return inbox.cantCheck ? "Can't check since \(clock)" : "Checked \(clock)"
    }

    /// Said while a machine's link connects: at launch, or back from a moment of quiet (item 45).
    static let connecting = "Connecting to lampd…"

    /// Under «Inbox» in the column: can't check first, then the Core's line.
    @MainActor static func columnLine(_ feed: HubInboxFeed) -> (text: String, bad: Bool) {
        guard let inbox = feed.inbox else { return (feed.connecting ? connecting : "Nothing comes here yet", false) }
        return inbox.cantCheck ? (beat(inbox), true) : feed.list.column
    }

    /// The tooltip's words: what waits, the first broken thing, the next deadline.
    static func tooltip(_ inbox: RegistroInboxJSON.Payload) -> String {
        var parts = inbox.cantCheck ? [beat(inbox)] : []
        if let words = InboxList.headline(inbox) { parts.append(words) }
        let broken = inbox.rows.filter { $0.section == "broken" && $0.phase != "back" }
        if let first = broken.first { parts.append((broken.count > 1 ? "\(broken.count) broken: " : "Broken: ") + first.title) }
        if let next = inbox.rows.filter({ $0.section == "needsYou" && $0.deadline != nil }).min(by: { $0.deadline! < $1.deadline! }), let deadline = next.deadline {
            parts.append("Next: \(next.title) by \(deadline.formatted(date: .omitted, time: .shortened))")
        }
        return parts.isEmpty ? "Inbox" : parts.joined(separator: " · ")
    }
}

/// The row above the sessions: the one number, and the line under it.
struct HubInboxRow: View {
    @ObservedObject var feed: HubInboxFeed
    let selected: Bool
    let open: () -> Void

    var body: some View {
        let inbox = feed.inbox, line = HubInboxText.columnLine(feed), count = feed.list.todoCount
        Button(action: open) {
            MockColumnRow(selected: selected, title: "Inbox", line: line.text, bad: line.bad) {
                MockTray().foregroundStyle(HubPalette.accent).padding(.top, 1)
            } trailing: {
                if inbox?.cantCheck == true {
                    MockCount(text: "!", bad: true)
                } else if count > 0 {
                    MockCount(text: "\(count)", bad: false)
                }
            }
        }
        .buttonStyle(.plain)
        .tooltip(inbox.map(HubInboxText.tooltip) ?? "Inbox")
        .accessibilityIdentifier("hub.inbox")
        // What the one line has no room for (W11).
        .help(inbox.map(HubInboxText.tooltip) ?? "Nothing comes here yet: the Inbox says the next step")
        .accessibilityLabel("Inbox, \(count) to do, \(line.text)\(inbox?.cantCheck == true ? ", can't check" : "")")
    }
}
