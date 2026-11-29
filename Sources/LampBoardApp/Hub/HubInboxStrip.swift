import AppKit
import LampBoardCore
import SwiftUI

/// The item a conversation was opened from, while that conversation is at the centre.
struct HubFromItem: Equatable {
    let id: String
    let title: String
    let session: String

    init(_ row: RegistroInboxJSON.RowPayload, session: String) {
        id = row.id
        title = row.title
        self.session = session
    }
}

/// The mock's `.strip`: the item, over its conversation, and the way back.
struct HubInboxStrip: View {
    @ObservedObject var model: HubModel

    var body: some View {
        if let from = model.fromItem, from.session == model.selected, let feed = model.deps.inbox {
            HStack(spacing: 10) {
                InboxIconView(.tray)
                Text(from.title).ink(12.5).truncationMode(.tail).accessibilityIdentifier("hub.inbox.strip")
                Spacer(minLength: 10)
                Button("Back to Inbox") { model.backToInbox() }.buttonStyle(InboxButtonStyle(kind: .primary))
                    .accessibilityIdentifier("hub.inbox.back")
            }
            .foregroundStyle(InboxInk.accentInk)
            .padding(.horizontal, 16).padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(InboxInk.strip, ignoresSafeAreaEdges: [])
            .overlay(alignment: .bottom) { Rectangle().fill(InboxInk.accentLine).frame(height: 1) }
            .background(HubInboxSpoke(model: model, feed: feed, from: from))
        }
    }
}

extension HubModel {
    /// The Inbox again, on the item.
    func backToInbox() {
        guard let from = fromItem else { return choose(Self.inboxId) }
        deps.inbox?.open(from.id)
        choose(Self.inboxId)
    }
}

/// Tells the item's machine that the person wrote in the conversation opened from
/// it (D199): only for a line they sent with keys this window itself passed on to
/// that conversation's terminal, none of it pasted or put there by anything else.
struct HubInboxSpoke: NSViewRepresentable {
    let model: HubModel
    let feed: HubInboxFeed
    let from: HubFromItem

    func makeNSView(context: Context) -> Ear { Ear() }
    func updateNSView(_ view: Ear, context: Context) { view.listen(model, feed, from) }

    @MainActor final class Ear: NSView {
        private weak var model: HubModel?
        private var feed: HubInboxFeed?
        private var from: HubFromItem?
        private var line = SpokeWatch()
        private var monitor: Any?
        private var written: NSObjectProtocol?

        func listen(_ model: HubModel, _ feed: HubInboxFeed, _ from: HubFromItem) {
            self.model = model
            self.feed = feed
            guard self.from != from else { return }
            self.from = from
            line = SpokeWatch()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.heard(event)
                return event
            }
            written = NotificationCenter.default.addObserver(forName: SharedTerminalView.wrote, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let view = note.object as? NSView, view === self.terminal else { return }
                    self.line.wrote()
                }
            }
        }

        private func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let written { NotificationCenter.default.removeObserver(written) }
            monitor = nil
            written = nil
        }

        /// The terminal at the centre, when it is the conversation opened from the item.
        private var terminal: NSView? {
            guard let model, let from, model.fromItem == from, model.selected == from.session, case .terminal(let target) = model.centre else { return nil }
            return model.terminal(for: target)
        }

        private func heard(_ event: NSEvent) {
            guard let window, event.window === window, window.isKeyWindow, let terminal, window.firstResponder === terminal,
                  let shared = terminal as? SharedTerminalView else { return }
            let key = Self.key(event)
            // What was put there before this began is in the line too.
            if shared.hasForeign { line.wrote() }
            let theirs = line.press(key)
            if key == .enter || key == .drops { shared.hasForeign = false }
            // Into an attach that ended, or an ssh still asking, nothing reached its agent.
            guard theirs, shared.process?.running == true, shared.getTerminal().bracketedPasteMode, let from else { return }
            feed?.spoke(from.id)
        }

        static func key(_ event: NSEvent) -> SpokeWatch.Key {
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            switch event.keyCode {
            case 36, 76: return flags.isEmpty ? .enter : .other
            case 51: return flags.contains(.command) || flags.contains(.control) ? .drops : .backspace
            case 53: return .drops
            case 48, 115...126: return .other
            default: break
            }
            if flags.contains(.control) { return ["c", "u"].contains(event.charactersIgnoringModifiers) ? .drops : .other }
            if flags.contains(.command) { return .other }
            return (event.characters ?? "").isEmpty ? .other : .writes
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let written { NotificationCenter.default.removeObserver(written) }
        }
    }
}

extension HubInboxFeed {
    /// They wrote in the conversation opened from an item, said once its machine takes it.
    func spoke(_ id: String) {
        guard let (host, _) = Self.split(id), can(host).contains("spoke") else { return }
        act(id, .spoke)
    }
}
