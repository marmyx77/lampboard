import LampBoardCore
import SwiftUI

/// A row's action on its machine, waiting for its confirmation or its sheet (W3).
enum RowAction: Identifiable, Equatable {
    case end(LightSession)
    case move(LightSession, name: String)
    case message(LightSession)
    case mention(LightSession)
    case start(sourceId: String, folder: String)
    case files(sourceId: String, root: String)

    var id: String {
        switch self {
        case .end(let s): return "end:" + s.id
        case .move(let s, _): return "move:" + s.id
        case .message(let s): return "message:" + s.id
        case .mention(let s): return "mention:" + s.id
        case .start(let source, let folder): return "start:\(source):\(folder)"
        case .files(let source, let root): return "files:\(source):\(root)"
        }
    }

    var isConfirmation: Bool {
        switch self {
        case .end, .move: return true
        default: return false
        }
    }
}

/// The confirmations and sheets of a row's actions, with the Mac's words (D168, D135).
struct RowActionsModifier: ViewModifier {
    @Environment(LightsStore.self) private var store
    @Binding var action: RowAction?
    let open: (Destination) -> Void

    func body(content: Content) -> some View {
        content
            .confirmationDialog(confirmTitle, isPresented: confirming, titleVisibility: .visible, presenting: action) { action in
                switch action {
                case .end(let session):
                    Button("End Session", role: .destructive) { end(session) }
                        .accessibilityIdentifier("confirm.end")
                case .move(let session, let name):
                    Button("Move") { move(session, name: name) }
                        .accessibilityIdentifier("confirm.move")
                default:
                    EmptyView()
                }
                Button("Cancel", role: .cancel) { self.action = nil }
            } message: { action in
                Text(confirmMessage(action))
            }
            .sheet(item: sheetBinding) { action in
                Group {
                    switch action {
                    case .message(let session): MessageSheet(session: session)
                    case .mention(let session): MentionSheet(session: session, open: open)
                    case .start(let source, let folder): NewSessionView(sourceId: source, folder: folder, open: open)
                    case .files(let source, let root):
                        NavigationStack {
                            FilesView(sourceId: source, root: root, relative: nil, cite: nil)
                                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { self.action = nil } } }
                        }
                    default: EmptyView()
                    }
                }
                .preferredColorScheme(.dark)
            }
    }

    private var confirming: Binding<Bool> {
        Binding(get: { action?.isConfirmation == true }, set: { if !$0, action?.isConfirmation == true { action = nil } })
    }

    private var sheetBinding: Binding<RowAction?> {
        Binding(get: { action?.isConfirmation == false ? action : nil }, set: { if $0 == nil { action = nil } })
    }

    private var confirmTitle: String {
        switch action {
        case .end(let session)?: return "End “\(session.displayName)”?"
        case .move(_, let name)?: return "Move “\(name)” to LampBoard?"
        default: return ""
        }
    }

    private func confirmMessage(_ action: RowAction) -> String {
        switch action {
        case .end(let session):
            let machine = store.machineName(for: session.sourceId)
            let place = session.terminalTarget.map { "Claude Code stops, and its tmux session “\($0)” on \(machine) closes with it." }
                ?? "Its process on \(machine) is asked to stop and gets to save what it holds."
            let working = session.status == .working || session.status == .awaiting
            return place + (working ? "\n\nIt is in the middle of a turn: the turn is cut where it stands." : "")
                + "\n\nThe conversation is kept: Resume a conversation… in its project takes it up again."
        case .move(let session, _):
            let machine = store.machineName(for: session.sourceId)
            return "Its VS Code tab on \(machine) stops, and the conversation goes on in tmux on \(machine) with everything it remembers. "
                + "Close its tab in VS Code afterwards: a message typed there would be refused."
        default:
            return ""
        }
    }

    private func end(_ session: LightSession) {
        action = nil
        guard let actions = store.actions(for: session) else { return }
        Task {
            await store.perform("Ending \(session.displayName)…", title: "End session", { try await actions.end(session) },
                                said: { $0 })
            await store.refreshSource(session.sourceId)
        }
    }

    private func move(_ session: LightSession, name: String) {
        action = nil
        guard MoveHere.isBetweenTurns(session.status) else {
            store.actionNote = ActionNote(title: "Not in the middle of a turn",
                                          message: "This conversation is working, or waiting for an answer. Move it when it has finished.")
            return
        }
        guard let actions = store.actions(for: session) else { return }
        Task {
            guard let tmux = await store.perform("Moving \(name)…", title: "Move to LampBoard", {
                try await actions.move(session, name: name)
            }) else { return }
            open(.live(LiveTerminal(sourceId: session.sourceId, kind: .tmux(tmux), title: name, sessionId: session.id)))
        }
    }
}

/// «Send a message…» (H1.6-4): `@name message`, into the conversation's box on
/// its machine, once; Claude Code takes it as the person's, from LampBoard.
struct MessageSheet: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let session: LightSession
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Message", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityIdentifier("message.field")
                } footer: {
                    Text("Into \(session.displayName)'s conversation on \(store.machineName(for: session.sourceId)), as you: it answers in its own terminal.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle("@\(session.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { send() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.actionBusy != nil)
                        .accessibilityIdentifier("message.send")
                }
            }
            .overlay { BusyNote() }
            .actionNoteAlert()
        }
    }

    private func send() {
        guard let actions = store.actions(for: session) else { return }
        let words = text
        let session = self.session
        Task {
            guard await store.perform("Sending…", title: "Message", { try await actions.message(words, to: session) }) != nil
            else { return }
            dismiss()
            // Said once the sheet has gone, in the window behind it.
            try? await Task.sleep(nanoseconds: 600_000_000)
            store.actionNote = ActionNote(title: "Message", message: "Sent to \(session.displayName): it answers in its own terminal.")
        }
    }
}

/// «Mention in…» (H1.6-7, D172): the session's reference, `[session «name» id]`,
/// typed into another session's terminal without Enter, once.
struct MentionSheet: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let session: LightSession
    let open: (Destination) -> Void

    var body: some View {
        NavigationStack {
            List {
                let others = store.allSessions.filter {
                    $0.id != session.id && store.terminalAvailability(for: $0) == .available
                }
                if others.isEmpty { Text("No other session has a terminal to write it in.").foregroundStyle(Theme.muted) }
                ForEach(others) { other in
                    Button {
                        store.queuePaste(SessionMention.text(name: session.displayName, sessionId: session.id), into: other.id)
                        dismiss()
                        afterDismissal { open(.terminal(other.id)) }
                    } label: {
                        HStack(spacing: 10) {
                            LampView(status: other.status, size: 11, calm: true)
                            Text(other.displayName).foregroundStyle(Theme.ink)
                            Spacer()
                            Text(store.machineName(for: other.sourceId)).font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                    .accessibilityIdentifier("mention.\(other.id.prefix(8))")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle("Mention \(session.displayName) in…")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
