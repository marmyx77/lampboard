import AppKit
import Combine
import LampBoardCore

/// The bar at the top of the wide panel wired in (D77): what it searches, what
/// its results do, `⌘K` while the panel holds the keyboard, and the panel
/// remeasured when its results come and go.
///
/// Its own file for the reason `PanelQueue.swift` is one: `PanelController`
/// stays under the eight hundred lines this project refuses.
extension PanelController {

    func wireBar() {
        bar.onOpenSession = { [weak self] id in
            guard let self, let session = self.session(named: id) else { return }
            self.activate(session: session)
        }
        bar.onAction = { [weak self] action in
            switch action {
            case .settings: self?.onOpenSettings?()
            case .gettingStarted: WelcomeWindowController.shared.show()
            case .samples: self?.startSamples()
            case .capabilities: CapabilitiesWindowController.shared.show()
            case .checkForUpdates: self?.checkForUpdates()
            case .legend: self?.onOpenLegend?()
            // Said in the bar itself, by the model.
            case .week: break
            case .inbox: AppMenu.shared.perform(.inbox)
            case .today: AppMenu.shared.perform(.today)
            case .newSession: AppMenu.shared.perform(.newSession)
            case .newProject: AppMenu.shared.perform(.newProject)
            }
        }
        // The same door a session's MCP call comes through: the same switch,
        // limits and daily ceiling (D62), and the answer drawn for the person.
        bar.onAsk = { [weak self] question in
            guard let lampMaster = self?.lampMaster else { return "LampMaster is not available." }
            return await lampMaster.askFromPanel(question).text
        }
        // Into the session's terminal in the Hub, waiting for Enter (D165);
        // where LampBoard has no terminal, into the session's own box (D81).
        bar.onSend = { [weak self] id, message in
            guard let self, let session = self.session(named: id) else {
                Diagnostics.log("bar: send to \(id) refused, no such session")
                return "That session is gone."
            }
            // On another machine: into its box there, over ssh (B3). No Plancia
            // can show it, so the bar says where it went.
            if let host = session.workspace.host {
                let content = PeerBox.preamble + "\n" + message.trimmingCharacters(in: .whitespacesAndNewlines)
                let sent = await Task.detached { RemotePeerSender.send(content: content, to: session.id, on: host) }.value
                switch sent {
                case .success: return "Sent to \(session.displayName) on \(host): it answers in its own window there."
                case .failure(let error): return "Not sent to \(host): \(error.short)"
                }
            }
            let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if self.proposeInHub?(id, text) == true { return "In \(session.displayName)'s terminal in the Hub: press Enter to send." }
            switch PeerSender().send(text, to: id) {
            case .success: return "Sent to \(session.displayName): it answers in its own window."
            case .failure: return "Not sent: \(session.displayName) has no way in from here. Open it in the Hub, or Move it to LampBoard."
            }
        }
        // The baton (5.4): the first session writes the handoff without a turn,
        // and it waits in the second's composer to be read and sent — never
        // sent by itself (D85). Where no Plancia can take it, it is copied.
        bar.onHandoff = { [weak self] from, to in
            guard let self, let source = self.session(named: from), self.session(named: to) != nil else {
                return "That session is gone."
            }
            guard let desk = self.askDesk else { return "Asking is not available." }
            let reply = await desk.reply(sessionId: from, question: Handoff.question, host: source.workspace.host)
            // Called off meanwhile: no Plancia opened and no clipboard taken behind the person's back.
            guard !Task.isCancelled else {
                Diagnostics.log("handoff \(from.prefix(8)): written after the bar moved on, dropped")
                return nil
            }
            guard reply.answered else { return "Handoff not written: " + reply.text }
            // The second may have gone while the first wrote: `propose` says so.
            return self.propose(handoff: Handoff.brief(from: source.displayName, text: reply.text), to: to)
        }
        bar.onAskSession = { [weak self] id, question in
            // The demo's sessions are invented: the script answers (D120).
            if TrialStage.mode != nil { return DemoScript.standard.sideAnswer(for: id) }
            guard let desk = self?.askDesk else { return "Asking is not available." }
            return await desk.ask(sessionId: id, question: question, host: self?.session(named: id)?.workspace.host)
        }
        // What was said (0.7): the index the app keeps, read off the main actor.
        if let index = searchIndex {
            bar.onSearch = { words in
                index.search(words, limit: 5).map { hit in
                    let title = hit.title ?? hit.cwd.map { ($0 as NSString).lastPathComponent } ?? String(hit.sessionId.prefix(8))
                    // Another machine's conversation says where, as its row's R does.
                    let machine = hit.host.map { " · R " + ($0.split(separator: "@").last.map(String.init) ?? $0) } ?? ""
                    return CommandBar.Found(sessionId: hit.sessionId, title: title + machine,
                                            cwd: hit.cwd, snippet: hit.snippet, host: hit.host)
                }
            }
            bar.onWeek = { index.weekSummary() }
        }
        bar.onConversation = { [weak self] id, foundCwd, host in
            if let self, let session = self.session(named: id) {
                self.activate(session: session)
                return "Opened."
            }
            // Not open anywhere this panel sees: Claude Code resumes it from its folder.
            // A command a person will paste: an id of a session's shape, and a
            // folder with no line break or control character, quoted for the shell.
            guard ModReport.isSessionId(id) else { return "That conversation has an id this panel will not put in a command." }
            let cwd = foundCwd.flatMap { path in
                path.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) } ? path : nil
            }
            var command = (cwd.map { "cd '\($0.replacingOccurrences(of: "'", with: "'\\''"))' && " } ?? "") + "claude --resume \(id)"
            // On another machine: the same, through ssh with a terminal.
            if let host {
                guard RemoteHostList.isUsable(host), !host.hasPrefix("-") else { return "That conversation's machine has a name this panel will not put in a command." }
                command = "ssh -t \(host) -- '\(command.replacingOccurrences(of: "'", with: "'\\''"))'"
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            return "Closed. To resume it, paste in a terminal (copied): \(command)"
        }
        // What the Hub's field shares; where a conversation opens is the Hub's own (`HubAskModel`).
        hubBar.onAction = bar.onAction
        hubBar.onAsk = bar.onAsk
        hubBar.onSend = bar.onSend
        hubBar.onHandoff = bar.onHandoff
        hubBar.onAskSession = bar.onAskSession
        hubBar.onSearch = bar.onSearch
        hubBar.onWeek = bar.onWeek
        hubBar.onConversation = bar.onConversation
        bar.onLayoutChange = { [weak self] in
            guard let self else { return }
            self.resizeToFit(self.store.state)
        }
        barKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            let key = event.charactersIgnoringModifiers?.lowercased()
            // ⌘N and ⇧⌘N as the ⋯ menu says, whether or not it is open (P7).
            if key == "n", modifiers == .command || modifiers == [.command, .shift] {
                AppMenu.shared.perform(modifiers == .command ? .newSession : .newProject)
                return nil
            }
            guard modifiers == .command else { return event }
            switch key {
            // ⌘, as everywhere on the Mac, and as the ⋯ menu says (U3).
            case ",": self.onOpenSettings?()
            case "k" where !self.isCompact: self.bar.focus()
            default: return event
            }
            return nil
        }
        barHotKey = GlobalHotKey { [weak self] in self?.summonBar() }
        barHotKey?.apply(preferences.barShortcut)
        NotificationCenter.default.publisher(for: .barShortcutChanged)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.barHotKey?.apply(self.preferences.barShortcut)
            }
            .store(in: &cancellables)

        // Which sessions can be asked without disturbing comes with their mods.
        askDesk?.$askable
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshBar() }
            .store(in: &cancellables)
        // The switch decides whether a question can be asked, and the bar says so.
        lampMaster?.$snapshot
            .map(\.enabled)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshBar() }
            .store(in: &cancellables)
        refreshBar()
    }

    /// The shortcut from anywhere: the panel comes up holding the keyboard, its
    /// bar open. Without activating the app — the panel is non-activating, so
    /// the application underneath stays the active one.
    func summonBar() {
        if home == .floating { bringLights() } else { panel.orderFrontRegardless() }
        panel.makeKey()
        guard !isCompact else { return }
        bar.focus()
    }

    /// The bar opened with `text` typed, for the catalogue's *Try* (U5): the
    /// panel widened and brought up key, the field ready for the rest.
    func openBar(typing text: String) {
        // `summon`, never `show`: that one is the panel's start-up, and run
        // again it wires every observer a second time.
        summon()
        if isCompact { toggleCompact() }
        panel.makeKey()
        bar.focus()
        bar.text = text
    }

    /// What typing in the bar and `⏎` do, for `--bar-type` on a fake home:
    /// waits up to two minutes for the text to find something it can act on,
    /// then submits once. `{first}` stands for the first row's name, which a
    /// test cannot know in advance.
    func typeIntoBar(_ text: String, attempts: Int = 60) {
        if isCompact, !store.state.sessions.isEmpty { toggleCompact() }
        refreshBar()
        // A row that has answered once: before, there is nothing to ask it about.
        // Its first word: `@name` ends at a space, and the rest would be the message.
        let first = currentRendering.rows.first.flatMap { row -> String? in
            guard row.primary.lastMessage != nil else { return nil }
            return RowActivity.flat(row.displayName).split(separator: " ").first.map(String.init)
        } ?? "{first}"
        bar.focus()
        bar.text = text.replacingOccurrences(of: "{first}", with: first)
        guard bar.shownResults.first?.sessionId != nil || bar.shownResults.first?.action != nil
                || bar.shownResults.first?.kind == .ask else {
            guard attempts > 0 else { return Diagnostics.log("bar-type: nothing found for it") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.typeIntoBar(text, attempts: attempts - 1) }
            return
        }
        Diagnostics.log("bar-type: \(bar.shownResults[0].title)")
        bar.submit()
    }

    func refreshBar() {
        for bar in [bar, hubBar] { bar.update(rows: currentRendering.rows, lampMasterEnabled: lampMaster?.snapshot.enabled ?? false,
                   sendingEnabled: preferences.messageSendingEnabled,
                   askable: TrialStage.mode != nil ? Set(DemoScript.standard.sessions.map(\.id)) : askDesk?.askable ?? []) }
    }
}
