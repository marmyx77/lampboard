import LampBoardCore
import SwiftUI

/// A terminal that is not a row's yet (W3): the tmux session a New session or
/// a Resume just started, or a shell in a project's folder. The same terminal,
/// key bar and keyboard as a row's; its title is what was started.
struct LiveTerminalScreen: View {
    @Environment(LightsStore.self) private var store
    let terminal: LiveTerminal
    let onSlot: (Int) -> Void
    let onNext: () -> Void
    /// Off screen because another tab is in front (iPad, P2), and back.
    var hidden: (@escaping () -> Void) -> Bool = { _ in false }
    var shown: () -> Void = {}
    /// A line of the person's own sent here (D199).
    var spoke: () -> Void = {}

    @State private var session: TerminalSession?
    private let keyboard = HardwareKeyboard.shared

    var body: some View {
        VStack(spacing: 0) {
            if let session {
                if store.launch.showSentBytes {
                    Text(session.screenText)
                        .font(.system(size: 1))
                        .frame(height: 1)
                        .opacity(0.01)
                        .accessibilityIdentifier("terminal.screen")
                    // The conversation it runs, for the tests to find its row by.
                    Text(terminal.sessionId ?? "-")
                        .font(.system(size: 1))
                        .frame(height: 1)
                        .opacity(0.01)
                        .accessibilityIdentifier("live.session")
                }
                TerminalHost(session: session, onSlot: onSlot, onNext: onNext)
                    .id(ObjectIdentifier(session))
                    .overlay(alignment: .bottom) {
                        if let reason = session.closedReason {
                            ClosedNote(reason: reason)
                        } else if let notice = session.notice {
                            ConnectingNote(text: notice)
                        }
                    }
                if keyboard.isAttached {
                    KeyHints()
                } else {
                    KeyBar(session: session)
                }
            } else {
                ContentUnavailableView("Can't open it", systemImage: "wifi.exclamationmark",
                                       description: Text("\(store.machineName(for: terminal.sourceId)) cannot be reached right now."))
                    .accessibilityIdentifier("live.unavailable")
            }
        }
        .background(Color(RGBA(liveHex: store.terminalLook.theme.card)).ignoresSafeArea())
        .navigationTitle(terminal.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.panel, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.live")
        .onAppear {
            shown()
            open()
        }
        .onDisappear {
            if let session, hidden({ session.close() }) { return }
            session?.close()
            session = nil
        }
    }

    private func open() {
        guard session == nil, let transport = store.makeTerminal(terminal) else { return }
        let made = TerminalSession(transport: transport)
        made.recordsScreen = store.launch.showSentBytes
        made.onLine = spoke
        session = made
    }
}
