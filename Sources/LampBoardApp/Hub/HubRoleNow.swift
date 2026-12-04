import LampBoardCore
import SwiftUI

/// The Now tab of a role's page: what holds it, its test, its run, what is in line,
/// the messages it reads next, its last runs, and why it did not run.
struct HubRoleNow: View {
    @ObservedObject var model: HubModel
    @ObservedObject var crew: HubCrew
    @ObservedObject var look: HubRoleLook
    let context: HubRoleContext

    private var slug: String { context.slug }
    private var project: String { context.ref.name }
    private var role: CrewRole { context.crew }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            life
            if let unsure = context.page?.unsure { cut(unsure) }
            holds
            if let page = context.page { HubRoleWakes(page: page) }
            HubRoleTest(look: look, crew: crew, context: context, again: testAgain, clear: clearIt)
            run
            line
            HubRoleWatches(crew: crew, context: context)
            if let page = context.page {
                messages(page)
                if ![.terminating, .cleaningUp].contains(role.state) { past(page); skips(page) }
            }
        }
    }

    private func act(_ ask: CrewAsk, _ said: String? = nil, undo: CrewAsk? = nil) {
        guard let host = context.host else { return }
        Task {
            await crew.act(ask, host: host, said: said, undo: undo.map { back in { Task { await crew.act(back, host: host) } } })
        }
    }

    // MARK: - Its life

    @ViewBuilder private var life: some View {
        if role.state == .preparing {
            CrewBox {
                CrewBoxHead(title: role.error == nil ? "Getting ready" : "It could not be made ready") {
                    Text("ticked by \(context.machine) as it goes").css(12).foregroundStyle(HubPalette.muted)
                }
                HubRoleSteps(steps: [("Folder and instructions", role.error == nil ? .going : .failed, nil, role.error), ("Test", .waiting, nil, nil)])
            }
            if role.error != nil {
                HStack {
                    Button("Try again") { act(.init(.retry, project: project, role: slug)) }.crew(.primary, .small).disabled(!context.canAct)
                    clearError
                }.padding(.top, 8)
            }
        }
        // In error after a run that failed (T-L20): the person's word puts it back to idle.
        if role.state == .ready, let error = role.error, CrewWords.clears(role) {
            CrewNote(look: .warn, icon: .know, title: "In error: " + error, text: "Clear error puts it back to idle; its runs and their logs stay. A task of it held because it could not start is started again; nothing else is.") {
                clearError
            }
            .accessibilityIdentifier("hub.role.inError")
        }
        if [.terminating, .cleaningUp].contains(role.state) {
            CrewNote(icon: .wait, title: "Leaving: waiting for its last run to end", text: (role.pendingReason.map { "Waiting: \($0). " } ?? "") + "The folder is kept until the process is gone.") {
                Button("Stop that run again") { act(.init(.retry, project: project, role: slug)) }.crew(.plain, .small).disabled(!context.canAct)
            }
        }
        if role.state == .terminated {
            CrewNote(icon: .box, title: "It left the team", text: "What it did and what it cost are kept.") {
                Button("Remove for good") { act(.init(.purge, project: project, role: slug), "Removed for good") }.crew(.plain, .small)
                    .disabled(!context.canAct || context.page?.hasCosts == true)
                if context.page?.hasCosts == true { Text("Kept because it has costs.").css(12).foregroundStyle(HubPalette.muted) }
            }
        }
    }

    private func cut(_ run: CrewRun) -> some View {
        CrewNote(look: .warn, icon: .know, title: "Not known how the last run ended", text: "\(run.title). Nothing was repeated by itself.") {
            Button("Go on from there") { act(.init(.again, project: project, role: slug, task: run.task), "It goes on from where it was") }.crew(.primary, .small).disabled(!context.canAct)
            clearError
            CrewOffControl(title: "Drop it", why: CrewOff.drop)
            Text(CrewOff.drop).css(12).foregroundStyle(HubPalette.muted)
        }
    }

    /// Its error back to idle (T-L20): what it did is kept; a task held at its start goes on, as lampd says.
    private var clearError: some View {
        Button("Clear error") { clearIt() }
            .crew(.plain, .small).disabled(!context.canAct).accessibilityIdentifier("hub.role.clear")
    }

    private func clearIt() {
        guard let host = context.host else { return }
        Task { if let answer = await crew.act(.init(.clear, project: project, role: slug), host: host), answer.ok { crew.show(CrewWords.cleared(answer.words)) } }
    }

    // MARK: - What holds it

    @ViewBuilder private var holds: some View {
        let holds = CrewWords.holds(role)
        // What holds it besides its own holds (J3): its account's quota, or a pause nobody named.
        let more = Array(CrewWords.held(role, now: HubClock.now()).dropFirst(holds.count))
        if !holds.isEmpty || !more.isEmpty {
            HubFlow(spacing: 6, lineSpacing: 6) {
                ForEach(more, id: \.self) { text in
                    HStack(spacing: 6) {
                        CrewGlyph(icon: .pause, size: 12)
                        Text(text).css(12)
                    }
                    .foregroundStyle(HubPalette.amberInk)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 7).fill(CrewInk.amberSoft))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(CrewInk.amberLine, lineWidth: 1))
                    .fixedSize()
                    .accessibilityElement(children: .combine).accessibilityIdentifier("hub.role.held")
                }
                ForEach(holds, id: \.hold) { hold in
                    let amber = hold.hold == .budget || hold.hold == .stop
                    HStack(spacing: 6) {
                        CrewGlyph(icon: hold.hold == .budget ? .gauge : .pause, size: 12)
                        Text(hold.text).css(12)
                    }
                    .foregroundStyle(amber ? HubPalette.amberInk : CrewInk.accentInk)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 7).fill(amber ? CrewInk.amberSoft : HubPalette.accentSoft))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(amber ? CrewInk.amberLine : CrewInk.accentLine, lineWidth: 1))
                    .fixedSize()
                    .accessibilityElement(children: .combine).accessibilityIdentifier("hub.role.hold.\(hold.hold.rawValue)")
                }
            }
            .padding(.top, 8)
            if holds.count > 1 { Text(CrewWords.severalHolds).crewWords(12).foregroundStyle(HubPalette.muted).padding(.top, 6) }
            if let cap = role.cap, role.holds.contains(.budget) {
                HStack(spacing: 6) {
                    Button("Raise the cap and resume") { model.openCaps(context.ref, incident: cap.incident) }.crew(.plain, .acts).disabled(!context.canAct)
                    if let back = cap.back { Text("or it comes back \(CrewWords.Clock().next(back, now: HubClock.now()))").css(12).foregroundStyle(HubPalette.muted) }
                }
                .padding(.top, 8)
            }
        }
        if let boss = CrewWords.bossPaused(role, names: context.name) { Text(boss).crewWords(12).foregroundStyle(HubPalette.amberInk).padding(.top, 8) }
        if let chain = role.chain { Text(chain).crewWords(12).foregroundStyle(CrewInk.redInk).padding(.top, 8) }
    }

    private func testAgain() {
        guard let host = context.host, !look.testing else { return }
        // One that waits for its test passes by it; one that works is only looked at.
        if role.state == .verifying { act(.init(.retry, project: project, role: slug)); return }
        look.testing = true
        look.test = nil
        Task {
            let answer = await crew.act(.init(.test, project: project, role: slug), host: host)
            look.testing = false
            look.test = answer?.test
        }
    }

    // MARK: - The run

    @ViewBuilder private var run: some View {
        if let run = role.run {
            card(run, CrewPage.card(run, now: HubClock.now(), machine: context.machine, reachable: context.canAct, askedTwice: look.stoppedTwice))
        } else if let page = context.page, let last = CrewPage.justStopped(page) {
            card(last, CrewPage.ended(last))
        }
    }

    private func card(_ run: CrewRun, _ card: CrewPage.Card) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let lamp = card.lamp { CrewLamp(lamp: lamp, size: 9) }
                Text(card.title).crewWords(13.5, .semibold)
                if let hint = card.hint { Text(hint).css(12).foregroundStyle(HubPalette.muted) }
                Spacer(minLength: 8)
                if card.again { Button("Run it again") { act(.init(.again, project: project, role: slug, task: run.task)) }.crew(.plain, .small).disabled(!context.canAct) }
                if card.hasLog, !card.isStopping { Button { look.tab = .log } label: { CrewLabel(text: "Log", icon: .log) }.crew(.plain, .small) }
                if card.isStopping {
                    Button(card.isStuck ? "Stop again" : "Stop") { look.stoppedTwice = true; stop(run) }.crew(card.isStuck ? .warn : .plain, .small).disabled(!card.canStop)
                } else if run.state.isLive {
                    Button { stop(run) } label: { CrewLabel(text: "Stop", icon: .stop) }.crew(.danger, .small).disabled(!card.canStop).help("S")
                        .accessibilityIdentifier("hub.role.stop")
                }
            }
            if let live = card.live {
                Text(live).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(CrewInk.termInk)
                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true).frame(minHeight: 16.1).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 7).fill(CrewInk.termBox))
                    .padding(.top, 8)
            }
            ForEach(card.lines, id: \.self) { Text($0).crewWords(12.5).foregroundStyle(HubPalette.muted).padding(.top, 5) }
            if card.isQuiet {
                HStack(spacing: 6) {
                    Button("Wait 30 min") { act(.init(.quiet, project: project, role: slug, run: run.run, minutes: 30), "Looked at again at \(CrewWords.Clock().hm(HubClock.now() + 1800))") }.crew(.plain, .acts)
                    Button("Not a problem") { act(.init(.quiet, project: project, role: slug, run: run.run), "Noted. Not raised again for this run") }.crew(.plain, .acts)
                    Button("Stop it") { stop(run) }.crew(.danger, .acts)
                }
                .disabled(!context.canAct)
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 10).fill(card.look == .bad ? CrewInk.badBox : card.look == .warn ? CrewInk.warnBox : HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(card.look == .bad ? CrewInk.redLine : card.look == .warn ? CrewInk.amberLine : HubPalette.line2, lineWidth: 1))
        .frame(maxWidth: 640, alignment: .leading)
        .padding(.top, 14)
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.role.run")
    }

    private func stop(_ run: CrewRun) { act(.init(.stop, project: project, role: slug, task: run.task)) }

    // MARK: - In line

    @ViewBuilder private var line: some View {
        let waiting = context.page?.line ?? []
        let canGive = role.runsHere
        if !waiting.isEmpty || canGive {
            CrewBox {
                CrewBoxHead(title: "In line") {
                    Text(waiting.isEmpty ? "nothing waits" : "\(waiting.count) waiting").css(12).foregroundStyle(HubPalette.muted)
                    if canGive { Button("Give it a task…") { look.giving.toggle() }.crew(.ghost, .small).disabled(!context.canAct).accessibilityIdentifier("hub.role.give") }
                    else { CrewOffControl(title: "Give it a task…", why: CrewOff.giveTask(context.live.director), ghost: true) }
                }
                ForEach(Array(waiting.enumerated()), id: \.offset) { index, one in
                    CrewRow(title: one.title, small: one.why, first: index == 0) {
                        if let task = one.task, one.retryAt != nil {
                            Button("Retry now") { act(.init(.again, project: project, role: slug, task: task), "\u{201C}\(one.title)\u{201D} is tried again now") }
                                .crew(.plain, .small).disabled(!context.canAct).accessibilityIdentifier("hub.role.retryNow")
                        }
                        if let task = one.task {
                            Button("Take out") {
                                act(.init(.takeOut, project: project, role: slug, task: task), "\u{201C}\(one.title)\u{201D} is out of line. Nothing started.", undo: .init(.putBack, project: project, role: slug, task: task))
                            }
                            .crew(.ghost, .small).disabled(!context.canAct)
                        }
                    }
                }
                if !canGive { CrewBoxFoot { Text(CrewOff.giveTask(context.live.director)) } }
            }
        }
        if look.giving { give }
    }

    private var give: some View {
        CrewBox {
            VStack(alignment: .leading, spacing: 8) {
                CrewLabelled(label: "What to do") { CrewField(label: "A task", text: $look.words, onSubmit: giveIt) }
                // Paperclip's new issue takes a watchdog (A-M15): the task is then an item of this role's, watched.
                CrewLabelled(label: "Watched by") {
                    CrewPick(label: "Watchdog", value: $look.watcher,
                             choices: [("", "Nobody")] + context.live.roles.filter { $0.slug != slug }.map { ($0.slug, $0.name) })
                        .frame(width: 220).accessibilityIdentifier("hub.role.giveWatcher")
                }
                if !look.watcher.isEmpty {
                    CrewLabelled(label: "What to look for") { CrewField(label: "Your words, under its mandate", text: $look.watchWords, onSubmit: giveIt) }
                }
                HStack(spacing: 6) {
                    Button("Give it", action: giveIt).crew(.primary, .small).disabled(look.words.trimmed.isEmpty || !context.canAct).accessibilityIdentifier("hub.role.giveGo")
                    Button("Cancel") { look.giving = false }.crew(.ghost, .small).keyboardShortcut(.cancelAction)
                    Text("It wakes at once, unless it is held.").css(12).foregroundStyle(HubPalette.muted)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
    }

    private func giveIt() {
        let words = look.words.trimmed
        guard !words.isEmpty, let host = context.host else { return }
        Task {
            let watcher = look.watcher, watchWords = look.watchWords.trimmed
            let watch = watcher.isEmpty ? nil : CrewGiveWatch(role: watcher, words: watchWords.isEmpty ? nil : watchWords)
            let answer = await crew.act(.init(.give, project: project, role: slug, text: words, watch: watch), host: host,
                                        said: "Given to \(context.role.name)" + (watch == nil ? "" : ", watched by \(watcher)") + (role.holds.isEmpty ? "" : ", who is held"))
            // What was typed stays until the machine has it.
            if answer?.ok == true { look.words = ""; look.watcher = ""; look.watchWords = ""; look.giving = false }
        }
    }

    // MARK: - Messages

    @ViewBuilder private func messages(_ page: CrewRolePage) -> some View {
        if !page.messages.isEmpty {
            CrewBox {
                CrewBoxHead(title: "Messages it reads next") { EmptyView() }
                ForEach(Array(page.messages.enumerated()), id: \.element.wake) { index, message in
                    CrewRow(title: message.text, small: "\(message.by), \(CrewWords.Clock().hm(message.at))" + (message.taken ? ", with the run in line" : ""), first: index == 0) {
                        if !message.taken {
                            ForEach(["Send now", "Up", "Edit"], id: \.self) { name in CrewOffControl(title: name, why: CrewOff.messages, ghost: true) }
                            Button("Discard") { act(.init(.discard, project: project, role: slug, wake: message.wake), "Message discarded") }.crew(.ghost, .small)
                                .disabled(!context.canAct || message.by != "you")
                        }
                    }
                }
                if page.messages.contains(where: { !$0.taken }) { CrewBoxFoot { Text(CrewOff.messages) } }
            }
        }
    }

    // MARK: - Last runs, and why not

    @ViewBuilder private func past(_ page: CrewRolePage) -> some View {
        let runs = CrewPage.past(page)
        CrewBox {
            CrewBoxHead(title: "Last runs") { EmptyView() }
            if runs.isEmpty { Text("It has not run yet.").css(12.5).foregroundStyle(HubPalette.muted).padding(.horizontal, 12).padding(.vertical, 9) }
            ForEach(Array(runs.enumerated()), id: \.element.run) { index, run in
                CrewRow(title: run.title, small: run.when, first: index == 0) {
                    CrewTag(text: run.tag, look: run.look)
                    Button("Summary") { look.summary = look.summary == run.run ? nil : run.run }.crew(look.summary == run.run ? .on : .ghost, .small)
                }
                if look.summary == run.run {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(run.summary, id: \.self) { Text($0).crewWords(12.5).foregroundStyle(HubPalette.inkSoft).textSelection(.enabled) }
                        if run.goOn { Button("Go on from here") { act(.init(.again, project: project, role: slug, task: run.task), "It goes on from there") }.crew(.plain, .small).disabled(!context.canAct).padding(.top, 4) }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 10)
                }
            }
        }
    }

    @ViewBuilder private func skips(_ page: CrewRolePage) -> some View {
        Button { look.whyOpen.toggle() } label: {
            HStack(spacing: 6) { MockChevron(open: look.whyOpen); Text("Why it did not run").css(12.5) }.foregroundStyle(HubPalette.inkSoft).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.top, 12).accessibilityIdentifier("hub.role.why")
        if look.whyOpen {
            CrewBox {
                if page.skips.isEmpty { Text(CrewWords.noSkips(page.role)).css(12.5).foregroundStyle(HubPalette.muted).padding(.horizontal, 12).padding(.vertical, 9) }
                ForEach(Array(page.skips.enumerated()), id: \.offset) { index, skip in
                    CrewRow(title: "\(skip.title), \(CrewWords.Clock().day(skip.at, now: page.at))", small: skip.why, first: index == 0)
                }
            }
        }
    }
}

/// The steps of a test, ticked (`.chk`).
struct HubRoleSteps: View {
    enum Mark { case done, failed, going, waiting }
    let steps: [(name: String, mark: Mark, hint: String?, small: String?)]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                if index > 0 { CrewRule() }
                HStack(alignment: .top, spacing: 10) {
                    CrewGlyph(icon: step.mark == .done ? .check : step.mark == .failed ? .cross : .wait)
                        .foregroundStyle(step.mark == .done ? HubPalette.green : step.mark == .failed ? HubPalette.red : step.mark == .going ? MockLamp.color(.working) : CrewInk.faint)
                        .frame(width: 18, alignment: .leading).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.name).css(13)
                        if let small = step.small { Text(small).crewWords(12).foregroundStyle(HubPalette.muted) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let hint = step.hint { Text(hint).css(12).foregroundStyle(HubPalette.muted) }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
    }
}

/// A role's test: being made, passed, or what failed of it and what mends it.
struct HubRoleTest: View {
    @ObservedObject var look: HubRoleLook
    @ObservedObject var crew: HubCrew
    let context: HubRoleContext
    let again: () -> Void
    /// Its error back to idle without a test (T-L20).
    var clear: (() -> Void)?

    var body: some View {
        let role = context.crew
        if role.state == .verifying, role.error != nil || role.busy || look.testing { box(failure: role.error.map { CrewFailure(error: $0, agent: context.role.agentLabel, machine: context.machine) }, test: nil, going: role.busy) }
        else if role.state == .verifying { waits }
        else if look.testing { box(failure: nil, test: nil, going: true) }
        else if let test = look.test { box(failure: test.verdict.map { CrewFailure($0, agent: context.role.agentLabel, machine: context.machine) }, test: test, going: false) }
        else if let at = role.tested, role.state == .ready, context.page?.runs.isEmpty == true { passed(at) }
    }

    private var waits: some View {
        CrewBox {
            CrewBoxHead(title: "Not tested yet") {
                Button("Test it") { again() }.crew(.primary, .small).disabled(!context.canAct)
            }
            Text("It works once its test passes. The test asks its agent to say hello: it spends a little.").crewWords(12.5).foregroundStyle(HubPalette.muted)
                .padding(.horizontal, 12).padding(.vertical, 9)
        }
    }

    private func passed(_ at: Date) -> some View {
        CrewBox {
            CrewBoxHead(title: "Passed at \(CrewWords.Clock().hm(at))") { Button("Test again") { again() }.crew(.plain, .small).disabled(!context.canAct) }
            HubRoleSteps(steps: CrewFailure.steps.map { ($0, .done, nil, nil) })
        }
    }

    private func box(failure: CrewFailure?, test: EnvironmentTest?, going: Bool) -> some View {
        let title = going ? "Testing it, as it would run" : failure == nil ? "Passed" + (test.map { " at \(CrewWords.Clock().hm($0.testedAt))" } ?? "") : "The test failed"
        return CrewBox {
            CrewBoxHead(title: title) {
                if !going {
                    Button("Test again") { again() }.crew(.plain, .small).disabled(!context.canAct)
                    if let clear, failure != nil, context.crew.error != nil {
                        Button("Clear error") { clear() }.crew(.plain, .small).disabled(!context.canAct).accessibilityIdentifier("hub.role.clear")
                    }
                }
            }
            HubRoleSteps(steps: CrewFailure.steps.enumerated().map { index, name in
                let mark: HubRoleSteps.Mark = going ? .going : failure.map { index < $0.step ? .done : index == $0.step ? .failed : .waiting } ?? .done
                let hint = mark == .done ? (index == 0 ? ProjectPage.tilde(context.ref.root, home: nil) : index == 2 ? context.live.account : nil) : nil
                return (name, mark, hint, failure.flatMap { index == $0.step ? detail($0, test) : nil })
            })
            if let failure, !going {
                CrewBoxFoot { Text(retries(failure)) }
                if failure.cause == .login {
                    CrewBoxFoot {
                        HubLogin(crew: crew, host: context.host, project: context.ref.name, machine: context.machine, canAct: context.canAct)
                    }
                }
            }
        }
    }

    private func detail(_ failure: CrewFailure, _ test: EnvironmentTest?) -> String {
        let why = test?.checks.last { $0.level == .error || ($0.level == .warn && $0.code.contains("hello_probe")) }
        return [failure.title + ".", why?.message, why?.hint].compactMap { $0 }.joined(separator: " ")
    }

    private func retries(_ failure: CrewFailure) -> String {
        let role = context.crew
        if role.state != .verifying { return "Nothing was changed by it." }
        if role.parked || failure.cause == .login { return failure.cause == .login ? "Sign in on \(context.machine), then test it again." : "Waits for your change." }
        return "Test it again when you want: a test is never made by itself."
    }
}
