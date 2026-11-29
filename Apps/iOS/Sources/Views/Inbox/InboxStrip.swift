import LampBoardCore
import SwiftUI

/// The item a conversation was opened from, while that conversation is on screen.
struct InboxFrom: Equatable {
    let id: String
    let title: String
    let session: String
}

extension SceneRouter {
    /// An item chosen in the list, or from another item: in its own view of it, and
    /// no filter hides it.
    func choose(_ row: RegistroInboxJSON.RowPayload, in desk: InboxDesk) {
        if let project = inbox.project, project != row.project { inbox.project = nil }
        if inbox.sticky != row.id { inbox.sticky = nil }
        let view = desk.list(inbox).view(row)
        if view == .todo { inbox.view = .todo }
        inbox.chosen = row.id
    }

    /// Opened from outside (a notification, a link): the tab, the item, its own view.
    func show(item id: String, in desk: InboxDesk) {
        tab = .inbox
        if let row = desk.find(id) { inbox.view = desk.list(inbox).view(row) }
        inbox.chosen = id
    }

    /// The Inbox again, on the item the conversation was opened from.
    func backToInbox() {
        guard let from else { return }
        // Off screen it is given back, as a swipe back gives it.
        path.removeAll { $0.sessionId == from.session }
        tab = .inbox
        inbox.chosen = from.id
        self.from = nil
    }

    /// The item over its conversation: only while that conversation is the one on screen.
    func strip(over destination: Destination) -> InboxFrom? {
        guard let from, destination.sessionId == from.session else { return nil }
        return from
    }
}

/// Over the conversation opened from an item: its title, and the way back to it. On
/// an iPhone the mock's own header line; in a wide window the Hub's strip.
struct InboxStrip: View {
    let from: InboxFrom
    let wide: Bool
    let back: () -> Void

    var body: some View {
        Group {
            if wide {
                HStack(spacing: 10) {
                    InboxIconView(.tray)
                    Text(from.title).inkLine(12.5)
                    Spacer(minLength: 10)
                    Button("Back to Inbox", action: back).buttonStyle(InboxButtonStyle(kind: .primary)).accessibilityIdentifier("inbox.back")
                }
                .foregroundStyle(InboxInk.accentInk)
                .padding(.horizontal, 16).padding(.vertical, 6)
                .background(InboxInk.strip)
                .overlay(alignment: .bottom) { Rectangle().fill(InboxInk.accentLine).frame(height: 1) }
            } else {
                Button(action: back) {
                    HStack(spacing: 2) {
                        InboxIconView(.chevron).rotationEffect(.degrees(180))
                        Text(from.title).inkLine(14)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(InboxInk.accent)
                    .padding(.horizontal, 16).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(InboxInk.window)
                .overlay(alignment: .bottom) { Rectangle().fill(InboxInk.line).frame(height: 1) }
                .accessibilityLabel("Back to the Inbox: \(from.title)").accessibilityIdentifier("inbox.back")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inbox.strip")
    }
}
