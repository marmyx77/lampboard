import Combine
import LampBoardCore
import SwiftUI

/// One routine at the centre (mock 6): Now, Edit, History, Changes.
struct HubRoutinePage: View {
    @ObservedObject var recurring: HubRecurring
    let ref: RecurringRef
    /// The team's roles of a project, for «Who does it».
    let roles: (String) -> [String]
    let list: () -> Void
    let open: (RecurringRef) -> Void
    /// The sheet that makes another like this.
    let duplicate: (RoutineWire) -> Void
    /// The role's own last run, where a team here has it.
    let openRun: (RoutineWire) -> (() -> Void)?
    @State private var more = false
    private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        let machine = recurring.machine(ref.host), routine = recurring.routine(ref)
        VStack(spacing: 0) {
            RecCrumb {
                Button(RecurringList.heading, action: list).buttonStyle(MockLinkStyle(size: 12, weight: .regular)).accessibilityIdentifier("hub.routine.list")
                Text("/").css(13).foregroundStyle(HubPalette.muted)
                Text(routine?.title ?? "").css(13, .bold)
            }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    if let machine, let routine {
                        page(machine, routine, RecurringPage.make(machine, routine, now: recurring.now, here: .current))
                    } else {
                        RecNote(tone: .bad, icon: .know, title: "It is not there any more", text: "\(ref.host) does not say it.") { EmptyView() }
                    }
                }
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .modifier(RecPageFrame(recurring: recurring, tick: tick))
        .background(RecKeys { key in keyed(key) })
        .onAppear { if recurring.form?.of?.id != ref.id { recurring.opened(ref, tab: recurring.tab) } }
        .accessibilityIdentifier("hub.routine")
    }

    private func keyed(_ key: String) -> Bool {
        if let n = Int(key), RecurringPage.Tab.allCases.indices.contains(n - 1) { recurring.tab = RecurringPage.Tab.allCases[n - 1]; return true }
        if key == "r", let m = recurring.machine(ref.host), let r = recurring.routine(ref),
           RecurringPage.make(m, r, now: recurring.now, here: .current).run.enabled { recurring.askRun(ref); return true }
        guard key == "j" || key == "k" else { return false }
        let refs = recurring.list.sections.flatMap { $0.rows.map(\.ref) }
        guard let at = refs.firstIndex(of: ref) else { return false }
        let next = max(0, min(refs.count - 1, at + (key == "j" ? 1 : -1)))
        if next != at { open(refs[next]) }
        return true
    }

    @ViewBuilder private func page(_ m: RecurringMachine, _ r: RoutineWire, _ p: RecurringPage) -> some View {
        HStack(spacing: 10) {
            RecLamp(lamp: p.lamp, size: 12)
            Text(p.title).tracking(-0.2).css(20, .bold)
        }
        HubFlow(spacing: 10, lineSpacing: 4) { ForEach(p.meta, id: \.self) { Text($0).css(12.5).foregroundStyle(HubPalette.muted) } }
            .padding(.top, 4).padding(.bottom, 10)
        if p.gone {
            notes(p).padding(.top, -10)
        } else {
            actions(r, p)
            if let refused = recurring.refused, refused.ref == ref, recurring.tab != .edit { RecNote(refused.note).padding(.top, 12) }
            notes(p)
            if recurring.running == ref { RecurRunBox(recurring: recurring, ref: ref, routine: r, roles: roles(r.project)) }
            RecTabs(tabs: RecurringPage.Tab.allCases.map { (value: $0, title: $0.title) }, value: $recurring.tab)
                .padding(.top, 12)
            switch recurring.tab {
            case .now: RecurNow(recurring: recurring, ref: ref, machine: m, routine: r, page: p, openRun: openRun(r))
            case .edit: RecurEdit(recurring: recurring, host: ref.host, roles: roles(r.project), cancel: { recurring.opened(ref) }, saved: { open($0) })
            case .history: RecurHistory(recurring: recurring, ref: ref)
            case .changes: RecurChanges(recurring: recurring, ref: ref, machine: m)
            }
        }
    }

    private func actions(_ r: RoutineWire, _ p: RecurringPage) -> some View {
        HStack(spacing: 6) {
            Button { recurring.askRun(ref) } label: {
                HStack(spacing: 6) { RecIconView(.play); Text("Run now") }
            }
            .buttonStyle(RecButtonStyle(kind: .primary)).why(p.run.why).accessibilityIdentifier("hub.routine.run")
            Button(p.toggle.title) { press(p.toggle) }.buttonStyle(RecButtonStyle()).why(p.toggle.why).accessibilityIdentifier("hub.routine.toggle")
            Menu {
                Button(p.copy.title) { duplicate(r) }.disabled(!p.copy.enabled)
                Button("Open the last run") { openRun(r)?() }.disabled(openRun(r) == nil)
                Divider()
                Button(p.put.title, role: .destructive) { press(p.put) }.disabled(!p.put.enabled)
            } label: { MockDots() }
                .menuStyle(.button).buttonStyle(RecButtonStyle(kind: .ghost)).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("More").accessibilityIdentifier("hub.routine.more")
        }
    }

    private func notes(_ p: RecurringPage) -> some View {
        ForEach(Array(p.notes.enumerated()), id: \.offset) { _, n in
            Group {
                if let button = n.button {
                    RecNote(n.note) { Button(button.title) { press(button) }.buttonStyle(RecButtonStyle(kind: .primary)).why(button.why) }
                } else { RecNote(n.note) }
            }
            .padding(.top, 12)
        }
    }

    private func press(_ button: RecurringPage.Button) {
        switch button.act {
        case .run: recurring.askRun(ref)
        case .verb(let verb): recurring.perform(ref, verb)
        case .edit: recurring.tab = .edit
        }
    }
}

/// «For this run only».
struct RecurRunBox: View {
    @ObservedObject var recurring: HubRecurring
    let ref: RecurringRef
    let routine: RoutineWire
    let roles: [String]

    var body: some View {
        let wire = recurring.machine(ref.host)?.wire
        let later = wire?.can.contains("run.once") == true ? nil : "lampd on \(ref.host) does not do this yet"
        RecBox {
            Text("For this run only").css(12.5, .bold).padding(.horizontal, 12).padding(.vertical, 9)
            RecRule()
            VStack(alignment: .leading, spacing: 10) {
                RecField(label: "Who does it") {
                    RecSelect(options: ([routine.role].compactMap { $0 } + roles.filter { $0 != routine.role }).map { (value: $0, title: $0) },
                              value: Binding(get: { recurring.once.role ?? routine.role ?? "" }, set: { recurring.once.role = $0 == routine.role ? nil : $0 }), wide: true).why(later)
                }
                ForEach(RecurringPage.fields(routine)) { f in
                    let said = Binding(get: { recurring.values[f.name] ?? f.usual }, set: { recurring.values[f.name] = $0 })
                    RecField(label: f.label) {
                        if !f.options.isEmpty {
                            RecSelect(options: [(value: "", title: "Choose")].filter { _ in f.usual.isEmpty } + f.options.map { (value: $0, title: $0) }, value: said, wide: true)
                        } else {
                            RecInput(placeholder: f.name, text: said, wide: true, wrong: RecurringPage.wrong(f, said.wrappedValue) != nil, id: "hub.routine.value.\(f.name)")
                        }
                        if let wrong = RecurringPage.wrong(f, said.wrappedValue) { RecWrong(text: wrong) }
                    }
                }
                RecField(label: "Also say") { RecInput(placeholder: "Optional", text: Binding(get: { recurring.once.say }, set: { recurring.once.say = $0 }), wide: true, id: "hub.routine.say").why(later) }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            RecRule()
            HStack(spacing: 8) {
                Button("Run it") { recurring.run(ref) }.buttonStyle(RecButtonStyle(kind: .primary, size: .base))
                    .disabled(!RecurringPage.ready(routine, recurring.values)).accessibilityIdentifier("hub.routine.runIt")
                Button("Cancel") { recurring.askRun(ref) }.buttonStyle(RecButtonStyle(kind: .ghost, size: .base))
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
        }
        .padding(.top, 14)
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.routine.runBox")
    }
}

/// The tab Now: the run that goes, the next times, what it does.
struct RecurNow: View {
    @ObservedObject var recurring: HubRecurring
    let ref: RecurringRef
    let machine: RecurringMachine
    let routine: RoutineWire
    let page: RecurringPage
    let openRun: (() -> Void)?

    var body: some View {
        if let live = page.live {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    RecLamp(lamp: .working, size: 9)
                    Text("Running now").css(13, .semibold)
                    RecHint(live.since)
                    Spacer(minLength: 8)
                    Button("Open") { openRun?() }.buttonStyle(RecButtonStyle(size: .small)).why(openRun == nil ? "No team here has this role" : nil)
                    Button("Stop") { recurring.stop(ref) }.buttonStyle(RecButtonStyle(kind: .danger, size: .small))
                        .why(RecurringPage.why(machine, .stop, now: recurring.now) ?? (recurring.liveTask(ref) == nil ? "Its task is not made yet" : nil))
                        .disabled(recurring.stopping.contains(ref)).accessibilityIdentifier("hub.routine.stop")
                }
                Text(live.words).wraps(12.5).foregroundStyle(HubPalette.muted)
            }
            .padding(13)
            .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line2, lineWidth: 1))
            .padding(.top, 16)
        }
        if recurring.joined == ref {
            RecNote(tone: .plain, icon: .loop, title: "Joined the run going now", text: "You asked again while it ran, so nothing new started.") { EmptyView() }
                .padding(.top, 12)
        }
        if routine.schedule != nil {
            RecHeading("Next times")
            if let none = page.noTimes {
                RecHint(none)
            } else if page.never {
                RecNote(tone: .bad, icon: .know, title: "Never", text: "That date does not exist in the next 5 years.") { EmptyView() }.padding(.top, 12)
            } else {
                RecChips(page.times)
            }
            if machine.wire?.timer == false, page.noTimes == nil, !page.never {
                RecHint("No timer on \(ref.host) looks at them yet: nothing starts by itself.").padding(.top, 8)
            }
            if let gate = page.gate { Text(gate).wraps(13).foregroundStyle(HubPalette.muted).padding(.top, 10) }
        }
        if let hook = routine.hook { RecurHook(recurring: recurring, ref: ref, hook: hook, machine: machine) }
        if routine.standing {
            RecHeading("A standing check")
            RecHint("It has no clock. \(routine.role ?? "Its role") does it each time it wakes, and says what came of it.")
            if let run = routine.last {
                RecNote(tone: RecurringWords.tone(run.state), icon: run.state == .silent ? .know : .check,
                        title: "\(RecurringWords.tag(run.state)), \(RecurringWords.time(run.at, zone: .current))", text: run.why ?? "") { EmptyView() }
                    .padding(.top, 12)
            }
        }
        RecHeading("What it does")
        RecBox {
            RecPieces(text: routine.text ?? "").padding(.horizontal, 12).padding(.vertical, 10)
        }
    }
}

/// `.fires`.
struct RecChips: View {
    let words: [String]
    init(_ words: [String]) { self.words = words }
    var body: some View {
        HubFlow(spacing: 6, lineSpacing: 6) {
            ForEach(words, id: \.self) { word in
                Text(word).monospacedDigit().css(12).padding(.horizontal, 9).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6).fill(HubPalette.panel))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(HubPalette.line2, lineWidth: 1))
            }
        }
    }
}

/// The words of a routine, its names in braces as tags among them.
struct RecPieces: View {
    let text: String
    var body: some View {
        HubFlow(spacing: 0, lineSpacing: 0) {
            ForEach(Array(words.enumerated()), id: \.offset) { _, piece in
                if piece.isName { RecTag(text: piece.text, info: true) } else { Text(piece.text).css(13) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Word by word, so that a tag stands where its name does in the line.
    private var words: [(text: String, isName: Bool)] {
        RecurringWords.pieces(text).flatMap { piece -> [(text: String, isName: Bool)] in
            if piece.isName { return [piece] }
            var out: [String] = [""]
            for c in piece.text {
                out[out.count - 1].append(c == "\n" ? " " : c)
                if c == " " || c == "\n" { out.append("") }
            }
            return out.filter { !$0.isEmpty }.map { ($0, false) }
        }
    }
}

/// Calls from outside, on the tab Now.
struct RecurHook: View {
    @ObservedObject var recurring: HubRecurring
    let ref: RecurringRef
    let hook: RoutineHook
    let machine: RecurringMachine
    private var now: Date { recurring.now }

    var body: some View {
        RecHeading("Called from outside")
        RecHint(RecurringWords.called(hook.lastCall, refused: hook.refused, now: now, zone: .current))
        if hook.test {
            RecNote(tone: .plain, icon: .know, title: "Test mode", text: "Calls are received and shown here. Nothing starts.") {
                Button("Send a test") { recurring.call(ref, .call, hook) }.buttonStyle(RecButtonStyle()).why(RecurringPage.why(machine, .call, now: now))
                Button("Go live") { recurring.call(ref, .live, hook) }.buttonStyle(RecButtonStyle(kind: .primary)).why(RecurringPage.why(machine, .live, now: now))
            }
            .padding(.top, 12)
        }
        if let at = hook.received {
            RecBox {
                Text("Test received \(RecurringWords.time(at, zone: .current))").css(12.5, .bold).padding(.horizontal, 12).padding(.vertical, 9)
                RecRule()
                RecMono(hook.body ?? "").padding(10)
            }
            .padding(.top, 14)
        }
    }
}

/// `pre.mono`.
struct RecMono: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(RecInk.terminalInk).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 8).fill(RecInk.terminal))
    }
}
