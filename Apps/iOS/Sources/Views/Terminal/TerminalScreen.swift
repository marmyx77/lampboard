import LampBoardCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The terminal of a session: its name in the bar, the terminal in the «Night» theme,
/// and above the keyboard what answering needs: Yes and No when a permission waits,
/// then the keys a phone keyboard lacks. Where the source does not allow a terminal —
/// a Mac with it off (Q17), a machine that does not answer — the reason, in words,
/// and the way to what can still be read.
struct TerminalScreen: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let sessionId: String
    /// ⌘1–9 from an iPad keyboard while the terminal has the keys.
    let onSlot: (Int) -> Void
    /// ⌘J: the next session that needs you.
    let onNext: () -> Void
    /// The last answer, when there is no terminal to open.
    let openReading: () -> Void
    /// Somewhere else: the project's shell (W3).
    var openElsewhere: (Destination) -> Void = { _ in }
    /// Off screen because another tab is in front (iPad, P2): true, and the
    /// client stays; what to give back if the window leaves it meanwhile.
    var hidden: (@escaping () -> Void) -> Bool = { _ in false }
    var shown: () -> Void = {}
    /// A line of the person's own sent here (D199).
    var spoke: () -> Void = {}

    @State private var terminal: TerminalSession?
    /// Whose `terminal` is: the row may change under the screen.
    @State private var shownId: String?
    /// A Yes on a command that destroys, waiting for the second yes.
    @State private var confirming: PendingAllow?
    /// The project's files beside the session, citing into its terminal (H1.7-1).
    @State private var showingFiles = false
    @State private var importing = false
    @State private var photo: PhotosPickerItem?
    @State private var pickingPhoto = false
    private let keyboard = HardwareKeyboard.shared

    var body: some View {
        VStack(spacing: 0) {
            if let session = store.session(sessionId) {
                // A Mac that said its switch is off (Q17): the reason, never a dead terminal
                // with answer buttons that cannot reach it.
                if let terminal, !store.terminalIsOffOnThisMac(session) {
                    if store.launch.showSentBytes {
                        Text("sent " + HexBytes.string(terminal.lastSent))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 2)
                            .accessibilityIdentifier("terminal.lastSent")
                        // The screen's words and the size rule's last step, for the UI tests.
                        Text(terminal.screenText)
                            .font(.system(size: 1))
                            .frame(height: 1)
                            .opacity(0.01)
                            .accessibilityIdentifier("terminal.screen")
                        Text(terminal.sizeNote.isEmpty ? "-" : terminal.sizeNote)
                            .font(.system(size: 1))
                            .frame(height: 1)
                            .opacity(0.01)
                            .accessibilityIdentifier("terminal.sizeRule")
                        Text("view \(terminal.viewSize) · tmux \(terminal.tmuxSize)")
                            .font(.system(size: 1))
                            .frame(height: 1)
                            .opacity(0.01)
                            .accessibilityIdentifier("terminal.sizes")
                        Text(terminal.lookNote.isEmpty ? "-" : terminal.lookNote)
                            .font(.system(size: 1))
                            .frame(height: 1)
                            .opacity(0.01)
                            .accessibilityIdentifier("terminal.look")
                        Text(terminal.tmuxClients.isEmpty ? "-" : terminal.tmuxClients)
                            .font(.system(size: 1))
                            .frame(height: 1)
                            .opacity(0.01)
                            .accessibilityIdentifier("terminal.clients")
                        // Milliseconds from the attach asked to its first bytes on screen.
                        Text(terminal.firstFrame.isEmpty ? "-" : terminal.firstFrame)
                            .font(.system(size: 1))
                            .frame(height: 1)
                            .opacity(0.01)
                            .accessibilityIdentifier("terminal.firstFrame")
                    }
                    // One controller per connection: a terminal attached again after
                    // going off screen must not keep the view of the one given back.
                    TerminalHost(session: terminal, onSlot: onSlot, onNext: onNext)
                        .id(ObjectIdentifier(terminal))
                        .overlay(alignment: .bottom) {
                            if let reason = terminal.closedReason {
                                ClosedNote(reason: reason)
                            } else if let notice = terminal.notice {
                                ConnectingNote(text: notice)
                            }
                        }
                    if session.status == .awaiting, let ask = session.pendingAsk,
                       terminal.answeredAsk != session.statusSince {
                        PermissionBar(ask: ask, hints: keyboard.isAttached) { answer in
                            if answer == .yes, let impact = AskImpact.warning(for: ask) {
                                confirming = PendingAllow(sessionId: session.id, ask: ask, impact: impact)
                            } else {
                                terminal.answer(answer, askedAt: session.statusSince)
                            }
                        }
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                    if keyboard.isAttached {
                        KeyHints()
                    } else {
                        KeyBar(session: terminal)
                    }
                } else {
                    unavailable(session)
                }
            } else {
                ContentUnavailableView("This session is gone", systemImage: "circle.dashed",
                                       description: Text("It ended, or its machine no longer reports it."))
            }
        }
        .background(Color(RGBA(liveHex: store.terminalLook.theme.card)).ignoresSafeArea())
        .animation(.easeOut(duration: 0.2), value: store.session(sessionId)?.status)
        .navigationTitle(store.session(sessionId)?.displayName ?? "Terminal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.panel, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            if let session = store.session(sessionId) {
                ToolbarItem(placement: .principal) {
                    SessionTitle(session: session, machine: store.machineName(for: session))
                }
            }
            // The last answer, to read at any time, whatever the lamp; back is the terminal.
            if store.session(sessionId) != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: openReading) {
                        Label(ActionName.readLastAnswer.label, systemImage: "text.bubble")
                    }
                    .accessibilityLabel(ActionName.readLastAnswer.label)
                    .accessibilityHint("Opens the session's last answer to read; back returns to the terminal")
                    .accessibilityIdentifier("terminal.read")
                }
            }
            // The iPad's column already says it; a phone's pushed screen has no column.
            if store.isDemo && sizeClass != .regular {
                DemoToolbarItem()
            }
            if let session = store.session(sessionId), store.actions(for: session) != nil {
                ToolbarItem(placement: .topBarTrailing) { projectMenu(session) }
            }
        }
        .sheet(isPresented: $showingFiles) {
            if let session = store.session(sessionId) {
                NavigationStack {
                    FilesView(sourceId: session.sourceId, root: session.project, relative: nil) { citation in
                        terminal?.paste(citation)
                        showingFiles = false
                    }
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingFiles = false } } }
                }
                .preferredColorScheme(.dark)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            let reading = url.startAccessingSecurityScopedResource()
            defer { if reading { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return }
            attach(data, named: url.lastPathComponent)
        }
        .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self) else { return }
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                attach(data, named: "photo." + ext)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.terminal")
        .confirmationDialog(confirming.map { "This command \($0.impact)" } ?? "",
                            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible, presenting: confirming) { pending in
            Button("Allow", role: .destructive) {
                confirming = nil
                if let session = store.session(pending.sessionId) {
                    terminal?.answer(.yes, askedAt: session.statusSince)
                }
            }
            Button("Cancel", role: .cancel) { confirming = nil }
        } message: { pending in
            Text(pending.ask)
        }
        .onAppear {
            shown()
            attach()
        }
        // A terminal off screen is a connection given back: with NodeLink it is an
        // ssh channel and a tmux client, not only a view.
        .onDisappear {
            guard let terminal else { return }
            let id = sessionId, terminals = store.terminals
            guard !hidden({
                terminal.onDroppedFiles = nil
                terminals.park(id)
            }) else { return }
            rest(terminal)
        }
        .onChange(of: sessionId) { _, _ in
            if let terminal { rest(terminal, as: shownId) }
            terminal = nil
            attach()
        }
    }

    /// Off screen the terminal is kept, one of the last four, and gives its tmux
    /// client back (H1.1-5, Q7); back on screen it attaches again at once.
    /// The view stays where it is drawn: an off-screen terminal that comes back is the
    /// same one in the same controller, and nothing of it is moved (`takeLater`).
    private func rest(_ terminal: TerminalSession, as id: String? = nil) {
        terminal.onDroppedFiles = nil
        terminal.onLine = nil
        store.terminals.park(id ?? sessionId)
    }

    private func attach() {
        let id = sessionId
        shownId = id
        guard let session = store.terminals.checkout(id, make: { store.makeTerminal(for: id) }) else {
            terminal = nil
            return
        }
        session.recordsScreen = store.launch.showSentBytes
        session.onDroppedFiles = { providers in dropped(providers) }
        session.onLine = spoke
        // Another only when the kept one ended, or was the oldest of five.
        if terminal !== session { terminal = session }
        // «Mention in…» waits here for this terminal: put in once, never sent.
        if let text = store.takePaste(for: sessionId) { session.paste(text) }
    }

    /// Files dropped on the terminal (iPad): each copied to the project's
    /// attachments on its machine, then cited, as «Attach a File…» does.
    private func dropped(_ providers: [NSItemProvider]) {
        for provider in providers {
            let type = provider.registeredTypeIdentifiers.compactMap(UTType.init).first { $0.conforms(to: .data) }
                ?? .data
            let base = provider.suggestedName ?? "dropped"
            let name = type.preferredFilenameExtension.map { base.lowercased().hasSuffix("." + $0) ? base : base + "." + $0 }
                ?? base
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                guard let data else { return }
                Task { @MainActor in attach(data, named: name) }
            }
        }
    }

    /// The project beside the session (W3): its files, an attachment, its shell.
    private func projectMenu(_ session: LightSession) -> some View {
        Menu {
            Button { showingFiles = true } label: { Label("Files", systemImage: "doc.text") }
                .accessibilityIdentifier("terminal.files")
            Button { pickingPhoto = true } label: { Label("Attach a photo…", systemImage: "photo") }
            Button { importing = true } label: { Label("Attach a file…", systemImage: "paperclip") }
                .accessibilityIdentifier("terminal.attachFile")
            if store.launch.uiTesting {
                // The tests cannot drive the system's pickers: a small file of their own.
                Button("Attach a Test File") { attach(Data("Example attachment\n".utf8), named: "example note.txt") }
                    .accessibilityIdentifier("terminal.attachTest")
            }
            Button {
                openElsewhere(.live(LiveTerminal(sourceId: session.sourceId, kind: .shell(root: session.project),
                                                 title: "Shell · \(session.folderName)")))
            } label: {
                Label("Shell", systemImage: "terminal")
            }
            .accessibilityIdentifier("terminal.shell")
        } label: {
            Image(systemName: "paperclip")
                .font(.system(size: 16, weight: .regular))
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Project")
        .accessibilityIdentifier("terminal.project")
    }

    /// A file copied into the project's attachments on its machine by SFTP, then
    /// cited in the prompt as Claude Code's Read takes it, without Enter (H1.2-9).
    private func attach(_ data: Data, named name: String) {
        guard let session = store.session(sessionId), let actions = store.actions(for: session) else { return }
        let root = session.project
        Task {
            guard let citation = await store.perform("Copying \(name)…", title: "Attach", {
                try await actions.attach(Array(data), named: name, into: root)
            }) else { return }
            terminal?.paste(citation + " ")
        }
    }

    private func unavailable(_ session: LightSession) -> some View {
        let availability = store.terminalAvailability(for: session)
        let off = availability == .offOnThisMac
        return VStack(spacing: 14) {
            Image(systemName: off ? "lock.laptopcomputer" : "wifi.exclamationmark")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
            Text(off ? "Terminal is off on this Mac" : "Can't reach \(store.machineName(for: session))")
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            Text(availability.explanation ?? "This session's terminal cannot be opened from here.")
                .font(.system(.body, design: .rounded))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("terminal.unavailable")
            Button(action: openReading) {
                Text("Read the last answer").padding(.horizontal, 22)
            }
            .buttonStyle(AskButtonStyle(prominent: false))
            .padding(.top, 6)
            .accessibilityIdentifier("terminal.readInstead")
        }
        .padding(32)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window)
    }
}

/// Claude Code is asking for a permission: the answer as two native buttons above the
/// keyboard, a thumb's reach away, sending the dialog's own keys (`1`, Esc). The
/// dialog stays in the terminal above for whoever wants to read it whole.
struct PermissionBar: View {
    let ask: String
    /// A hardware keyboard: say which key does the same.
    let hints: Bool
    let answer: (PermissionAnswer) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(Theme.lamp(.awaiting))
                    .accessibilityHidden(true)
                Text(ask)
                    .font(.system(.subheadline, design: .monospaced).weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Claude asks: \(ask)")
            HStack(spacing: 10) {
                button(.no, title: "No, tell Claude…", short: "No", prominent: false)
                button(.yes, title: "Yes", short: "Yes", prominent: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.askEdge).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("terminal.permission")
    }

    private func button(_ answer: PermissionAnswer, title: String, short: String, prominent: Bool) -> some View {
        Button { self.answer(answer) } label: {
            HStack(spacing: 8) {
                // The whole words when they fit; at the largest text sizes, the one word.
                ViewThatFits(in: .horizontal) {
                    Text(title).lineLimit(1)
                    Text(short).lineLimit(1)
                }
                if hints {
                    Text(answer.keyHint)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).strokeBorder(lineWidth: 1).opacity(0.5))
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(AnswerButtonStyle(prominent: prominent))
        .accessibilityIdentifier("answer.\(answer.rawValue)")
        .accessibilityHint(answer == .yes ? "Sends 1: allow it" : "Sends Escape: decline, then type what to do instead")
    }
}

/// The permission's buttons: 50 points tall, the system's continuous corners.
private struct AnswerButtonStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, design: .rounded).weight(.semibold))
            .foregroundStyle(prominent ? Theme.onAccent : Theme.ink)
            .frame(minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(prominent ? Theme.accent : Color.white.opacity(0.12)))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .sensoryFeedback(.impact(weight: .medium), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}

/// With a hardware keyboard the keys are on the keys: the bar gives way to the
/// shortcuts a phone keyboard would not have told you.
struct KeyHints: View {
    var body: some View {
        HStack(spacing: 18) {
            hint("esc", "⌘.")
            hint("rows", "⌘1–9")
            hint("next waiting", "⌘J")
            hint("mode", "⇧⇥")
            Spacer(minLength: 0)
        }
        .font(.system(.footnote, design: .rounded))
        .padding(.horizontal, 14)
        .frame(minHeight: 36)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("terminal.keyHints")
    }

    private func hint(_ what: String, _ keys: String) -> some View {
        HStack(spacing: 5) {
            Text(keys).font(.system(.footnote, design: .monospaced).weight(.semibold)).foregroundStyle(Theme.ink)
            Text(what).foregroundStyle(Theme.muted)
        }
    }
}

/// The session ended under the terminal: said, not left as a frozen screen.
struct ClosedNote: View {
    let reason: String

    var body: some View {
        Label(reason, systemImage: "bolt.horizontal.circle")
            .font(.footnote.weight(.medium))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(Theme.panel))
            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1))
            .padding(10)
            .accessibilityIdentifier("terminal.closed")
    }
}

/// The terminal is on its way: said where the session-ended note would be.
struct ConnectingNote: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(Theme.muted)
            Text(text)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Capsule().fill(Theme.panel))
        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1))
        .padding(10)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("terminal.connecting")
    }
}

/// The keys a phone keyboard lacks, in the order Claude Code needs them; Return
/// pinned at the right end with the keyboard's own key. Each is a button the tests
/// find by its key: `key.esc`, `key.shiftTab`, …
struct KeyBar: View {
    let session: TerminalSession
    /// The scrolling part does not end at the screen's edge: a fade and a chevron say so.
    @State private var moreToTheRight = true

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(BarKey.bar, id: \.self) { key in keyButton(key) }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .modifier(TracksScrollEnd(moreToTheRight: $moreToTheRight))
            .overlay(alignment: .trailing) {
                if moreToTheRight {
                    // Solid under the chevron, so it never sits on top of a key's own glyph.
                    ZStack(alignment: .trailing) {
                        LinearGradient(stops: [.init(color: Theme.panel.opacity(0), location: 0),
                                               .init(color: Theme.panel, location: 0.55)],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: 48)
                        Image(systemName: "chevron.compact.right")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                            .padding(.trailing, 2)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
                }
            }
            HStack(spacing: 6) {
                ForEach(BarKey.pinned, id: \.self) { key in keyButton(key) }
            }
            .padding(.horizontal, 6)
            .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
            Button {
                session.toggleKeyboard()
            } label: {
                Image(systemName: session.keyboardShown ? "keyboard.chevron.compact.down" : "keyboard")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 46, height: 52)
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

    private func keyButton(_ key: BarKey) -> some View {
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
            .foregroundStyle(key == .ctrl && session.controlArmed ? Theme.onAccent : Theme.ink)
            .frame(minWidth: 44, minHeight: RowMetrics.minimumTarget)
            .padding(.horizontal, 2)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(key == .ctrl && session.controlArmed ? Theme.accent
                          : key == .enter ? Theme.accentSoft : Theme.line)
            )
        }
        .buttonStyle(KeyPressStyle())
        .accessibilityLabel(key.accessibilityName)
        .accessibilityValue(key == .ctrl ? (session.controlArmed ? "on" : "off") : "")
        .accessibilityIdentifier("key.\(key.rawValue)")
    }
}

/// Whether the key bar's scroll has more to its right (iOS 18 reports the geometry;
/// before that the hint simply stays).
private struct TracksScrollEnd: ViewModifier {
    @Binding var moreToTheRight: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.x + geometry.containerSize.width < geometry.contentSize.width - 4
            } action: { _, more in
                withAnimation(.easeOut(duration: 0.15)) { moreToTheRight = more }
            }
        } else {
            content
        }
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
