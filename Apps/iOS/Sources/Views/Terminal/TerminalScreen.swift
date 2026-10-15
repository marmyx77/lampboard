import SwiftUI

/// The terminal of a session: the Hub's header, the terminal in the «Night» theme,
/// and the key bar above the keyboard. Where the source does not allow a terminal —
/// a Mac with it off (Q17), a machine that does not answer — the reason, in words.
struct TerminalScreen: View {
    @Environment(LightsStore.self) private var store
    let sessionId: String
    /// ⌘1–9 from an iPad keyboard while the terminal has the keys.
    let onSlot: (Int) -> Void

    @State private var terminal: TerminalSession?

    var body: some View {
        VStack(spacing: 0) {
            if let session = store.session(sessionId) {
                SessionHeader(session: session, machine: store.machineName(for: session.sourceId))
                if let terminal {
                    if store.launch.showSentBytes {
                        Text("sent " + HexBytes.string(terminal.lastSent))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 2)
                            .accessibilityIdentifier("terminal.lastSent")
                    }
                    TerminalHost(session: terminal, onSlot: onSlot)
                        .id(sessionId)
                    KeyBar(session: terminal)
                } else {
                    unavailable(session)
                }
            } else {
                ContentUnavailableView("This session is gone", systemImage: "circle.dashed",
                                       description: Text("It ended, or its machine no longer reports it."))
            }
        }
        .background(Color(LightPalette.terminalBackground).ignoresSafeArea())
        .navigationTitle("Terminal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.panel, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.terminal")
        .onAppear(perform: attach)
        .onChange(of: sessionId) { _, _ in
            terminal = nil
            attach()
        }
    }

    private func attach() {
        guard terminal == nil, let transport = store.makeTerminal(for: sessionId) else { return }
        terminal = TerminalSession(transport: transport)
    }

    private func unavailable(_ session: LightSession) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "terminal")
                .font(.system(size: 28))
                .foregroundStyle(Theme.muted)
            Text(store.terminalAvailability(for: session).explanation
                 ?? "This session's terminal cannot be opened from here.")
                .font(.body)
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("terminal.unavailable")
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window)
    }
}

/// The keys a phone keyboard lacks, in the order Claude Code needs them.
/// Each is a button the tests find by its key: `key.esc`, `key.shiftTab`, …
struct KeyBar: View {
    let session: TerminalSession

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(BarKey.bar, id: \.self) { key in
                    Button {
                        session.press(key)
                    } label: {
                        Group {
                            if let symbol = key.symbol {
                                Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                            } else {
                                Text(key.title).font(.system(size: 15, weight: .medium, design: .rounded))
                            }
                        }
                        .foregroundStyle(key == .ctrl && session.controlArmed ? Theme.window : Theme.ink)
                        .frame(minWidth: 44, minHeight: 40)
                        .padding(.horizontal, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(key == .ctrl && session.controlArmed ? Theme.accent : Theme.line)
                        )
                    }
                    .buttonStyle(KeyPressStyle())
                    .accessibilityLabel(key.accessibilityName)
                    .accessibilityValue(key == .ctrl ? (session.controlArmed ? "on" : "off") : "")
                    .accessibilityIdentifier("key.\(key.rawValue)")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .safeAreaInset(edge: .trailing, spacing: 0) {
            Button {
                session.toggleKeyboard()
            } label: {
                Image(systemName: session.keyboardShown ? "keyboard.chevron.compact.down" : "keyboard")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 48, height: 52)
                    .background(Theme.panel)
                    .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
            }
            .buttonStyle(KeyPressStyle())
            .accessibilityLabel(session.keyboardShown ? "Hide keyboard" : "Show keyboard")
            .accessibilityIdentifier("key.keyboard")
        }
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("terminal.keyBar")
    }
}

/// A key that dims while pressed, as a keyboard key does.
private struct KeyPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}
