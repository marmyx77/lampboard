import LampBoardCore
import SwiftUI

/// The sheet over a page: as tall as what it says, at most three quarters of the screen.
struct PocketSheetView: View {
    let sheet: PocketSheet
    let project: String?
    let desk: PocketDesk
    let most: CGFloat
    let foot: CGFloat
    let close: () -> Void

    @Environment(\.pocketWide) private var wide
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 0) {
                    Text(title).ink(16, .bold).foregroundStyle(InboxInk.ink).accessibilityAddTraits(.isHeader).accessibilityIdentifier("pocket.sheet.title")
                    Spacer(minLength: 8)
                    Button("Close", action: close).buttonStyle(PocketButtonStyle(look: .ghost, small: true, weight: .bold)).accessibilityIdentifier("pocket.sheet.close")
                }
                content
            }
            .padding(.top, 10).padding(.horizontal, 16).padding(.bottom, foot)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .frame(height: min(height, most))
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18).fill(InboxInk.panel)
                .overlay { UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18).strokeBorder(InboxInk.line2, lineWidth: 1).mask(alignment: .top) { edge } }
                .shadow(color: .black.opacity(0.45), radius: 16, y: 12)
                .ignoresSafeArea(edges: .bottom)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("pocket.sheet")
    }

    /// A phone's sheet has an edge on top alone; an iPad's also at its sides.
    @ViewBuilder private var edge: some View {
        if wide { Rectangle() } else { Rectangle().frame(height: 19) }
    }

    private var title: String {
        switch sheet {
        case .goal: return goal == nil ? "Add a goal" : "Change the goal"
        case .number: return "New number"
        case .work: return "What works on it"
        case .cap(let slug): return "Cap of \(slug)"
        case .log: return "Log"
        case .instructions: return "Instructions"
        case .runs: return "Last runs"
        case .changes: return "Changes"
        case .ask: return "Ask for changes"
        case .routine(let id): return routine(id)?.title ?? "Recurring"
        case .gaps: return "Without a count"
        }
    }

    private var goal: Pocket.Goal? { project.flatMap { desk.project($0)?.goal } }
    private func routine(_ id: String) -> Pocket.Routine? { project.flatMap { desk.project($0)?.routines.value?.first { $0.id == id } } }

    @ViewBuilder private var content: some View {
        let name = project ?? ""
        switch sheet {
        case .goal: PocketGoalSheet(project: name, desk: desk, close: close)
        case .number: if let goal { PocketNumberSheet(goal: goal, project: name, desk: desk, close: close) }
        case .work: work
        case .cap(let slug): if let role = desk.role(slug, in: name), let cap = role.cap { PocketCapSheet(role: role, cap: cap, project: name, desk: desk, close: close) }
        case .log(let run): PocketLogSheet(run: run, desk: desk)
        case .instructions(let slug): PocketFileSheet(role: slug, project: name, desk: desk)
        case .runs(let slug): PocketEntries(id: slug) { await desk.source.runs(slug, in: name) }
        case .changes(let slug): PocketEntries(id: slug) { await desk.source.changes(slug, in: name) }
        case .ask(let item): PocketAskSheet(item: item, project: name, desk: desk, close: close)
        case .routine(let id): if let routine = routine(id) { PocketRoutineSheet(routine: routine, project: name, desk: desk, close: close) }
        case .gaps: PocketEntries(id: "gaps") { gaps }
        }
    }

    private var gaps: [PocketEntry] {
        let known = desk.usage.values.compactMap(\.value).first { !$0.gaps.isEmpty }?.gaps ?? []
        return known.enumerated().map { PocketEntry(id: $0.offset, title: $0.element.name, text: $0.element.why) }
    }

    private var work: some View {
        PocketList {
            if let work = goal?.work, !work.isEmpty {
                ForEach(Array(work.enumerated()), id: \.offset) { place, one in
                    if place > 0 { PocketRule() }
                    PocketLine(title: one.title, text: one.why) { EmptyView() }
                }
            } else {
                Text(Pocket.noWork).ink(12.5).foregroundStyle(InboxInk.muted).padding(.vertical, 10).padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// `.fld`: a name over a field.
struct PocketField<Content: View>: View {
    let name: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).ink(12).foregroundStyle(InboxInk.muted)
            content
        }
    }
}

extension View {
    /// `.fi`.
    func pocketInput() -> some View {
        font(.system(size: 13)).foregroundStyle(InboxInk.ink).padding(.vertical, 7).padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .inboxBox(InboxInk.window, InboxInk.line2, radius: 7)
    }

    func pocketError() -> some View { ink(12).foregroundStyle(InboxInk.redInk) }
}

private struct PocketNumberSheet: View {
    let goal: Pocket.Goal
    let project: String
    let desk: PocketDesk
    let close: () -> Void
    @State private var text = ""

    var body: some View {
        let entry = Pocket.reading(text, goal)
        PocketField(name: goal.measure ?? "Where it stands") {
            TextField(goal.current.map(Pocket.number) ?? "", text: $text).keyboardType(.decimalPad).pocketInput().accessibilityIdentifier("pocket.number.field")
        }
        if case .refused(let why) = entry { Text(why).pocketError().accessibilityIdentifier("pocket.number.error") }
        Button("Save") {
            guard case .ok(let value) = entry else { return }
            close()
            desk.press(.reading(value), in: project)
        }
        .buttonStyle(PocketButtonStyle(look: .primary))
        .disabled({ if case .refused = entry { return true }; return false }())
        .accessibilityIdentifier("pocket.number.save")
        if !goal.readings.isEmpty {
            PocketList {
                ForEach(Array(goal.readings.enumerated()), id: \.offset) { place, reading in
                    if place > 0 { PocketRule() }
                    PocketLine(title: Pocket.number(reading.value), text: reading.said) { EmptyView() }
                }
            }
        }
    }
}

private struct PocketGoalSheet: View {
    let project: String
    let desk: PocketDesk
    let close: () -> Void
    @State private var draft: Pocket.GoalDraft?

    private var goal: Pocket.Goal? { desk.project(project)?.goal }
    private var binding: Binding<Pocket.GoalDraft> { Binding(get: { draft ?? Pocket.GoalDraft(goal) }, set: { draft = $0 }) }
    private static let days: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var body: some View {
        let problem = binding.wrappedValue.problem
        PocketField(name: "In one sentence") {
            TextField("", text: binding.text, axis: .vertical).lineLimit(2...4).pocketInput().accessibilityIdentifier("pocket.goal.sentence")
        }
        HStack(alignment: .bottom, spacing: 10) {
            PocketField(name: "Counted in") { TextField("orders a week", text: binding.measure).pocketInput().accessibilityIdentifier("pocket.goal.measure") }
            PocketField(name: "Up to") { TextField("", text: binding.target).keyboardType(.decimalPad).pocketInput().accessibilityIdentifier("pocket.goal.target") }.frame(width: 80)
        }
        InboxFlow(spacing: 10, lineSpacing: 11) {
            PocketField(name: "By") { by }
            PocketField(name: "State") {
                choice(Pocket.words(binding.wrappedValue.state), id: "state") {
                    ForEach(Pocket.Goal.State.allCases, id: \.self) { state in Button(Pocket.words(state)) { binding.wrappedValue.state = state } }
                }
            }
            PocketField(name: "Looked after by") {
                choice(binding.wrappedValue.owner.isEmpty ? "nobody" : binding.wrappedValue.owner, id: "owner") {
                    ForEach(owners, id: \.self) { slug in Button(slug) { binding.wrappedValue.owner = slug } }
                    Button("nobody") { binding.wrappedValue.owner = "" }
                }
            }
        }
        if let problem, draft != nil { Text(problem).pocketError().accessibilityIdentifier("pocket.goal.problem") }
        Button("Save") {
            let wanted = binding.wrappedValue
            Task { if await desk.save(wanted, in: project) { close() } }
        }
        .buttonStyle(PocketButtonStyle(look: .primary)).disabled(problem != nil || desk.doing).accessibilityIdentifier("pocket.goal.save")
        Text(Pocket.readNext).ink(12).foregroundStyle(InboxInk.muted)
    }

    private var owners: [String] { (desk.project(project)?.team.value?.roles ?? []).filter { $0.proposal == nil }.map(\.slug) }

    @ViewBuilder private var by: some View {
        if let day = GoalDay(binding.wrappedValue.by) {
            HStack(spacing: 6) {
                DatePicker("By", selection: Binding(get: { day.date }, set: { binding.wrappedValue.by = Self.days.string(from: $0) }), displayedComponents: .date)
                    .labelsHidden().datePickerStyle(.compact).tint(InboxInk.accent).accessibilityIdentifier("pocket.goal.by")
                Button("No day") { binding.wrappedValue.by = "" }.buttonStyle(PocketButtonStyle(look: .ghost, small: true)).accessibilityIdentifier("pocket.goal.noday")
            }
        } else {
            Button("Choose a day") { binding.wrappedValue.by = Self.days.string(from: desk.source.now) }.buttonStyle(PocketButtonStyle(small: true)).accessibilityIdentifier("pocket.goal.day")
        }
    }

    private struct GoalDay {
        let date: Date
        @MainActor init?(_ text: String) {
            guard let date = PocketGoalSheet.days.date(from: text) else { return nil }
            self.date = date
        }
    }

    private func choice<Items: View>(_ chosen: String, id: String, @ViewBuilder items: () -> Items) -> some View {
        Menu { items() } label: {
            HStack(spacing: 6) {
                Text(chosen).font(.system(size: 13))
                PocketIconView(.chevron, size: 11).rotationEffect(.degrees(90)).foregroundStyle(PocketInk.faint)
            }
            .foregroundStyle(InboxInk.ink).padding(.vertical, 7).padding(.horizontal, 10).frame(minHeight: 32)
            .inboxBox(InboxInk.window, InboxInk.line2, radius: 7)
            .contentShape(Rectangle().inset(by: -6))
        }
        .accessibilityIdentifier("pocket.goal.\(id)")
    }
}

private struct PocketCapSheet: View {
    let role: Pocket.Role
    let cap: Pocket.Cap
    let project: String
    let desk: PocketDesk
    let close: () -> Void
    @State private var text = ""

    var body: some View {
        let entry = Pocket.capEntry(text, cap)
        PocketField(name: "Thousands of tokens a week") {
            TextField(String(Pocket.suggested(cap)), text: $text).keyboardType(.numberPad).pocketInput().accessibilityIdentifier("pocket.cap.field")
        }
        if case .refused(let why) = entry {
            Text(why).pocketError().accessibilityIdentifier("pocket.cap.error")
        } else {
            Text("What this cap stopped goes on, once. What you stopped stays stopped.").ink(12).foregroundStyle(InboxInk.muted)
        }
        Button(role.holds.contains(.cap) ? "Raise and resume" : "Save") {
            guard case .ok(let thousands) = entry else { return }
            close()
            desk.press(.raise(role.slug, thousands: thousands), in: project)
        }
        .buttonStyle(PocketButtonStyle(look: .primary))
        .disabled({ if case .refused = entry { return true }; return false }())
        .accessibilityIdentifier("pocket.cap.save")
        .onAppear { text = String(Pocket.suggested(cap)) }
    }
}

private struct PocketAskSheet: View {
    let item: String
    let project: String
    let desk: PocketDesk
    let close: () -> Void
    @State private var text = ""

    var body: some View {
        let by = desk.project(project)?.team.value?.roles.first { $0.proposal?.item == item }?.proposal?.by
        TextField("What to change", text: $text, axis: .vertical).lineLimit(3...6).pocketInput().accessibilityIdentifier("pocket.ask.field")
        Button("Send" + (by.map { " to \($0)" } ?? "")) {
            close()
            desk.press(.askForChanges(item: item), words: text.trimmed, in: project)
        }
        .buttonStyle(PocketButtonStyle(look: .primary)).disabled(text.trimmed.isEmpty).accessibilityIdentifier("pocket.ask.send")
    }
}

private struct PocketRoutineSheet: View {
    let routine: Pocket.Routine
    let project: String
    let desk: PocketDesk
    let close: () -> Void

    var body: some View {
        let sheet = Pocket.sheet(routine, machine: desk.project(project)?.machines.first)
        Text(sheet.text).ink(12).foregroundStyle(InboxInk.muted).accessibilityIdentifier("pocket.routine.text")
        PocketButtons(buttons: sheet.buttons) { verb in
            if case .runRoutine = verb { close() }
            desk.press(verb, in: project)
        }
        PocketEntries(id: routine.id) { await desk.source.history(routine.id, in: project) }
    }
}

private struct PocketFileSheet: View {
    let role: String
    let project: String
    let desk: PocketDesk
    @State private var file: PocketFile?
    @State private var read = false

    var body: some View {
        Group {
            if let file {
                Text(file.text).ink(11.5, mono: true).foregroundStyle(PocketInk.termInk).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10).padding(.horizontal, 12)
                    .background(RoundedRectangle(cornerRadius: 8).fill(PocketInk.termBox)).accessibilityIdentifier("pocket.file.text")
                Text(file.note).ink(12).foregroundStyle(InboxInk.muted)
            } else if read {
                Text("They could not be read.").ink(12.5).foregroundStyle(InboxInk.muted).accessibilityIdentifier("pocket.file.failed")
            } else {
                PocketSkeleton(lines: 2)
            }
        }
        .task(id: role) {
            file = await desk.source.instructions(role, in: project)
            read = true
        }
    }
}

/// `.logv`: a run's lines, the newest in view.
private struct PocketLogSheet: View {
    let run: String
    let desk: PocketDesk
    @State private var log: PocketLog?
    @State private var read = false
    @State private var earlier = false

    var body: some View {
        Group {
            if let log {
                ScrollViewReader { reader in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 0) {
                            if log.earlier {
                                Button("Load earlier") { earlier = true }.buttonStyle(.plain).ink(12).foregroundStyle(InboxInk.accent).accessibilityIdentifier("pocket.log.earlier")
                            }
                            ForEach(log.lines) { line in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(line.time).ink(11.5, line: 1.6, mono: true).foregroundStyle(PocketInk.faint)
                                    Text(line.text).ink(11.5, line: 1.6, mono: true).foregroundStyle(ink(line.kind))
                                }
                                .accessibilityElement(children: .combine)
                                .id(line.id)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8).padding(.horizontal, 10)
                    }
                    .onAppear { if let last = log.lines.last { reader.scrollTo(last.id, anchor: .bottom) } }
                }
                .frame(height: 248)
                .padding(1)
                .inboxBox(PocketInk.termBox, InboxInk.line, radius: 10)
                .accessibilityIdentifier("pocket.log")
                Text(log.state).ink(12).foregroundStyle(InboxInk.muted).accessibilityIdentifier("pocket.log.state")
            } else if read {
                PocketNote(kind: .bad, icon: .know, title: "The log cannot be read", text: "The run itself goes on.").accessibilityIdentifier("pocket.log.failed")
            } else {
                PocketSkeleton(lines: 4)
            }
        }
        .task(id: earlier) {
            while !Task.isCancelled {
                log = await desk.source.log(run, earlier: earlier)
                read = true
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    private func ink(_ kind: PocketLogLine.Kind) -> Color {
        switch kind {
        case .tool: return InboxInk.accentInk
        case .error: return InboxInk.redInk
        case .words: return PocketInk.termInk
        }
    }
}

/// A list that is only read, once.
private struct PocketEntries: View {
    let id: String
    let read: () async -> [PocketEntry]?
    @State private var entries: [PocketEntry]?
    @State private var done = false

    var body: some View {
        Group {
            if let entries, !entries.isEmpty {
                PocketList {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { place, entry in
                        if place > 0 { PocketRule() }
                        PocketLine(title: entry.title, text: entry.text) { if let tag = entry.tag { PocketTag(text: tag, kind: kind(entry.tone)) } }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("pocket.entries")
            } else if done {
                Text(entries == nil ? "They could not be read." : "Nothing yet.").ink(12.5).foregroundStyle(InboxInk.muted).accessibilityIdentifier("pocket.entries.none")
            } else {
                PocketSkeleton(lines: 3)
            }
        }
        .task(id: id) {
            entries = await read()
            done = true
        }
    }

    private func kind(_ tone: PocketEntry.Tone) -> PocketTag.Kind {
        switch tone {
        case .plain: return .plain
        case .good: return .good
        case .warn: return .warn
        case .bad: return .bad
        }
    }
}
