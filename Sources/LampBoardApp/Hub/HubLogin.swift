import AppKit
import LampBoardCore
import SwiftUI

/// «Log in on <machine>» (E-N3): the machine's own `claude /login`, held by its lampd; its page
/// opened here, the code the person pastes sent back. The token is Claude Code's, written on that
/// machine by Claude Code: LampBoard never sees it.
struct HubLogin: View {
    @ObservedObject var crew: HubCrew
    let host: String?
    let project: String
    let machine: String
    let canAct: Bool
    @State private var session: String?
    @State private var page: URL?
    @State private var code = ""
    @State private var words: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let page, session != nil {
                HStack(spacing: 6) {
                    Button("Open the sign-in page") { NSWorkspace.shared.open(page) }.crew(.primary, .small)
                    Button("Cancel") { send("cancel") }.crew(.plain, .small).disabled(busy)
                }
                HStack(spacing: 6) {
                    TextField("Paste the code from the page", text: $code).textFieldStyle(.roundedBorder).frame(width: 280)
                        .accessibilityIdentifier("hub.login.code")
                    Button("Sign in") { send(code) }.crew(.primary, .small).disabled(code.isEmpty || busy)
                }
            } else {
                Button("Log in on \(machine)") { send("start") }.crew(.plain, .small).disabled(!canAct || busy || host == nil)
                    .accessibilityIdentifier("hub.login.start")
            }
            if busy { Text(session == nil ? "Starting Claude Code's sign-in on \(machine)…" : "Waiting for Claude Code on \(machine)…").css(12).foregroundStyle(HubPalette.muted) }
            else if let words { Text(words).css(12).foregroundStyle(HubPalette.muted) }
        }
    }

    private func send(_ text: String) {
        guard let host, !busy else { return }
        busy = true
        let ask = CrewAsk(.login, project: project, run: text == "start" ? nil : session, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
        Task {
            let answer = await crew.ask(ask, host: host, patience: 150)
            busy = false
            guard let login = answer?.login else { words = answer?.words ?? "\(machine) did not answer. Nothing was changed."; return }
            words = login.words
            switch login.state {
            case .open:
                session = login.session
                page = login.url.flatMap(URL.init(string:))
            case .signedIn, .failed, .cancelled:
                session = nil; page = nil; code = ""
            }
        }
    }
}
