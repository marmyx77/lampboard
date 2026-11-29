import LampBoardCore
import SwiftUI

/// «New session…» (H1.4-8): where, in which folder, under what name, in which
/// permission mode. It starts Claude Code in tmux on that machine (D133) under a
/// conversation id chosen here, and opens its terminal; the row follows when
/// the machine reports it.
///
/// Bypass from the start is offered greyed: the Mac turns it on and writes it
/// into the machine's service (W5, D169); until then the Core refuses it anyway.
struct NewSessionView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// The machine and folder it was opened for, when it was (a row's, a project's).
    var sourceId: String?
    var folder: String?
    let open: (Destination) -> Void

    @State private var chosenSource: String = ""
    @State private var chosenFolder = ""
    @State private var name = ""
    /// Picked here; until then, the machine's (`startMode`, D202).
    @State private var picked: NewSession.Permissions?
    @State private var projects: [AttachedProject] = []

    var body: some View {
        NavigationStack {
            Form {
                if store.actionSources.count > 1 {
                    Section("Machine") {
                        Picker("Machine", selection: $chosenSource) {
                            ForEach(store.actionSources, id: \.id) { Text($0.name).tag($0.id) }
                        }
                        .accessibilityIdentifier("new.machine")
                    }
                }
                Section {
                    TextField("/home/you/project", text: $chosenFolder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                        .accessibilityIdentifier("new.folder")
                    NavigationLink {
                        BrowseView(sourceId: chosenSource, start: chosenFolder.hasPrefix("/") ? chosenFolder : nil) { chosenFolder = $0 }
                    } label: {
                        Label("Browse…", systemImage: "folder")
                    }
                    .accessibilityIdentifier("new.browse")
                    ForEach(suggestions, id: \.self) { path in
                        Button {
                            chosenFolder = path
                        } label: {
                            HStack {
                                Text((path as NSString).lastPathComponent).foregroundStyle(Theme.ink)
                                Spacer()
                                if path == chosenFolder { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                            }
                        }
                        .accessibilityIdentifier("new.suggestion.\((path as NSString).lastPathComponent)")
                    }
                } header: {
                    Text("Folder")
                } footer: {
                    Text("The projects kept on \(machineName) and the folders its sessions work in. A folder Claude Code has not trusted yet asks in the terminal."
                         + (chosenFolder.hasPrefix("/") ? "" : " " + DisabledReason.folder))
                }
                Section("Name") {
                    TextField(chosenFolder.isEmpty ? "the folder's name" : (chosenFolder as NSString).lastPathComponent, text: $name)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("new.name")
                }
                Section {
                    mode(.auto, "Auto", NewSession.Permissions.auto.detail)
                    mode(.ask, "Ask", NewSession.Permissions.ask.detail)
                    mode(.allowBypass, "Bypass on ⇧⇥", NewSession.Permissions.allowBypass.detail)
                    mode(.bypass, "Bypass", bypassAllowed
                         ? "No prompt at all: the Mac's own mode for new sessions. Asks for Face ID."
                         : "Turned on from the Mac: LampBoard › Settings › \(SettingsCatalog.actingOnSessions) › \(SettingsCatalog.item(.sessionPermissions).label).",
                         disabled: !bypassAllowed)
                } header: {
                    Text("Permissions")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle(ActionName.newSession.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") { start() }
                        .disabled(!chosenFolder.hasPrefix("/") || chosenSource.isEmpty || store.actionBusy != nil)
                        .accessibilityIdentifier("new.start")
                }
            }
            .overlay { BusyNote() }
            .actionNoteAlert()
        }
        .onAppear {
            chosenSource = sourceId ?? store.actionSources.first?.id ?? ""
            if let folder { chosenFolder = folder }
        }
        .task(id: chosenSource) {
            // Bypass picked for one machine is not another's to allow.
            if picked == .bypass, !bypassAllowed { picked = nil }
            guard let actions = store.actions(forSource: chosenSource) else { return }
            projects = (try? await actions.projects()) ?? []
        }
    }

    private var machineName: String { store.machineName(for: chosenSource) }

    private var permissions: NewSession.Permissions {
        picked ?? store.actions(forSource: chosenSource)?.startMode ?? .auto
    }

    /// Bypass from the start, where the Mac wrote that its own mode is Bypass (W5).
    private var bypassAllowed: Bool { store.actions(forSource: chosenSource)?.bypassAllowed ?? false }

    /// The machine's projects: the ones kept, then the folders its sessions are in (the Core's list).
    private var suggestions: [String] {
        let seen = store.sessions(ofSource: chosenSource).map {
            ProjectList.Seen(id: $0.id, path: $0.project, host: nil, updatedAt: $0.updatedAt)
        }
        return Array(ProjectList.entries(attached: projects, sessions: seen).map(\.path).prefix(8))
    }

    private func mode(_ mode: NewSession.Permissions, _ title: String, _ detail: String, disabled: Bool = false) -> some View {
        Button {
            picked = mode
        } label: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(disabled ? Theme.muted : Theme.ink)
                    Text(detail).font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer()
                if permissions == mode { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
        }
        .disabled(disabled)
        .accessibilityIdentifier("new.permission.\(mode.rawValue)")
    }

    private func start() {
        guard let actions = store.actions(forSource: chosenSource) else { return }
        let folder = chosenFolder.trimmingCharacters(in: .whitespaces)
        let id = UUID().uuidString.lowercased()
        let source = chosenSource
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let permissions = self.permissions
        Task {
            let started = await store.perform("Starting on \(actions.machineName)…", title: "New session") {
                try await actions.start(folder: folder, name: wanted.isEmpty ? nil : wanted,
                                        start: .new(sessionId: id, permissions: permissions))
            }
            guard let tmux = started else { return }
            dismiss()
            afterDismissal { open(.live(LiveTerminal(sourceId: source, kind: .tmux(tmux),
                                    title: wanted.isEmpty ? (folder as NSString).lastPathComponent : wanted, sessionId: id))) }
        }
    }
}

extension View {
    /// What an action said, in the window or the sheet in front.
    func actionNoteAlert() -> some View { modifier(ActionNoteAlert()) }
}

struct ActionNoteAlert: ViewModifier {
    @Environment(LightsStore.self) private var store

    func body(content: Content) -> some View {
        content.alert(item: Binding(get: { store.actionNote }, set: { store.actionNote = $0 })) { note in
            Alert(title: Text(note.title), message: Text(note.message),
                  dismissButton: .default(Text("OK")))
        }
    }
}

/// The action under way, over the sheet or the screen that asked for it.
struct BusyNote: View {
    @Environment(LightsStore.self) private var store

    var body: some View {
        if let busy = store.actionBusy {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(Theme.muted)
                Text(busy)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Capsule().fill(Theme.panel))
            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("action.busy")
        }
    }
}

/// Somewhere else, once the sheet that asked for it has gone: a push made while
/// a sheet is still going away is lost on the iPhone.
@MainActor
func afterDismissal(_ work: @escaping @MainActor () -> Void) {
    Task { @MainActor in
        try? await Task.sleep(nanoseconds: 450_000_000)
        work()
    }
}
