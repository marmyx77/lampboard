import Foundation
import LampBoardCore
import SwiftUI

/// A project's one goal as its machine's lampd keeps it (T-G05): shown on the project
/// page, set by the person, over `lampd ask`. The `- Goal:` line of CLAUDE.md is what
/// agents read; the goal the Hub shows and changes is lampd's.
enum HubGoal {
    static func ask(_ ask: GoalAsk, host: String) async -> (answer: GoalAnswer?, said: String?) {
        // lampd's refusal is its answer: only a machine not reached is «did not answer».
        guard let script = TeamWire.askScript(.goal(ask)) else { return (nil, "the ask cannot be written") }
        guard let out = await ProjectSource.sshData(host, script) else { return (nil, "\(host) did not answer") }
        guard case .goal(let answer)? = TeamWire.read(TeamAnswer.self, out) else {
            return (nil, String(decoding: out, as: UTF8.self).split(separator: "\n").first.map(String.init) ?? "no answer from lampd")
        }
        await MainActor.run { HubGoalChanges.shared.changes = HubGoalChanges.shared.changes.after(ask, answer, host: host) }
        return (answer, nil)
    }

    /// A new project's goal, written where the Hub reads it: lampd's, once its team is there.
    static func keep(_ text: String, project: String, host: String) async -> String? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return nil }
        let (answer, said) = await ask(GoalAsk(.set, project: project, edit: .init(text: words)), host: host)
        return answer?.ok == true ? nil : (answer?.words ?? said)
    }
}

/// The goals changed on each machine, as this Mac set them: every open goal card of the machine reads again.
@MainActor final class HubGoalChanges: ObservableObject {
    static let shared = HubGoalChanges()
    @Published var changes = GoalChanges()
}

struct HubGoalCard: View {
    let ref: HubProjectRef
    let host: String
    /// The CLAUDE.md line, said when lampd keeps no goal for a project with no team.
    let line: String?
    let hasTeam: Bool
    let openClaudeMD: () -> Void
    /// What carries the goal (m8 «What works on it»): the project's open work and recurring work.
    var work: [(title: String, why: String)] = []
    @State private var goal: ProjectGoal?
    @State private var read = false
    @State private var problem: String?
    @State private var editing = false
    @State private var text = ""
    @State private var measure = ""
    @State private var target = ""
    @State private var current = ""
    @State private var by = ""
    @State private var status = ProjectGoal.Status.active.rawValue
    @State private var owner = ""
    @State private var parent = ""
    /// The project's roles and the other goals of its machine, as lampd lists them.
    @State private var roles: [String] = []
    @State private var others: [(name: String, line: String)] = []
    /// The machine's projects with their goals, as lampd lists them: the tree, what is under this one.
    @State private var machine: [GoalAnswer.Project] = []
    @State private var saving = false
    @State private var numbering = false
    @State private var number = ""
    @State private var showingWork = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            card
            if editing { form }
            if numbering { numberForm }
            if let problem { RecWrong(text: problem).accessibilityIdentifier("hub.project.goalProblem") }
        }
        .task(id: ref) {
            await load()
            // A change made elsewhere (the phone, another Mac, `lampd goal`) is on the card at its next look.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(GoalChanges.look * 1_000_000_000))
                if !Task.isCancelled { await refresh() }
            }
        }
        .onReceive(HubGoalChanges.shared.$changes.map { [host] in $0.count(host: host) }.removeDuplicates().dropFirst()) { _ in
            Task { await refresh() }
        }
        .onReceive(HubStartTest.shared.$wish) { wish in
            if wish["goalEdit"] != nil, hasTeam { begin() }
            if let value = wish["goalStatus"] { status = value }
            if let value = wish["goalOwner"] { owner = value }
            if let value = wish["goalParent"] { parent = value }
            if wish["goalSave"] != nil, editing { Task { await save() } }
            if let value = wish["goalNumber"] { beginNumber(); number = value }
            if wish["goalNumberSave"] != nil, numbering { Task { await saveNumber() } }
            if wish["goalWork"] != nil { showingWork = true }
        }
    }

    /// m8's `.gc`: the sentence, the number of its target with the state's chip, the bar, by when
    /// and who looks after it, and its three buttons; a framed box, as the phone's.
    @ViewBuilder private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let goal {
                let words = GoalSave.card(goal)
                Text(words.text).css(14.5, .semibold, lines: nil).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(HubPalette.ink).accessibilityIdentifier("hub.project.goal")
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let current = words.current { Text(current).css(17, .semibold).monospacedDigit().foregroundStyle(HubPalette.ink) }
                    if let of = words.of { Text(of).css(12.5).foregroundStyle(HubPalette.muted) }
                    Spacer(minLength: 0)
                    chip(words)
                }
                .padding(.top, 8)
                if let bar = words.bar { meter(bar).padding(.top, 7) }
                if !words.foot.isEmpty { Text(words.foot).css(12.5).foregroundStyle(HubPalette.muted).padding(.top, 7).accessibilityIdentifier("hub.project.goalFacts") }
                if hasTeam {
                    HubFlow(spacing: 6) {
                        Button("New number") { beginNumber() }.buttonStyle(GoalButtonStyle(plain: true)).accessibilityIdentifier("hub.project.goalNumber")
                        Button("Change") { begin() }.buttonStyle(GoalButtonStyle(plain: false)).accessibilityIdentifier("hub.project.goalEdit")
                        Button("What works on it") { showingWork.toggle() }.buttonStyle(GoalButtonStyle(plain: false))
                            .popover(isPresented: $showingWork, arrowEdge: .bottom) { workList }
                            .accessibilityIdentifier("hub.project.goalWork")
                    }
                    .padding(.top, 10)
                }
            } else {
                Text(read && hasTeam ? Pocket.noGoal.title : "Goal").css(14.5, .semibold).foregroundStyle(HubPalette.ink).accessibilityIdentifier("hub.project.goal")
                Text(shown).css(12, lines: nil).fixedSize(horizontal: false, vertical: true).foregroundStyle(HubPalette.muted).padding(.top, 4)
                if hasTeam, read {
                    Button(Pocket.noGoal.button) { begin() }.buttonStyle(RecButtonStyle(kind: .primary)).padding(.top, 10).accessibilityIdentifier("hub.project.goalEdit")
                } else if !hasTeam, line == nil {
                    Button("Open CLAUDE.md", action: openClaudeMD).buttonStyle(RecButtonStyle(kind: .ghost)).padding(.top, 10).accessibilityIdentifier("hub.project.addGoal")
                }
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 12)
        .frame(maxWidth: Self.width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(HubPalette.line, lineWidth: 1))
        .tooltip(goal.map(facts) ?? "")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.project.goalCard")
    }

    /// As wide as the phone's card in m8's right-hand column.
    static let width: CGFloat = 292

    /// m8's `.tag`: Going, Planned, Reached, Dropped.
    private func chip(_ words: Pocket.GoalCard) -> some View {
        let (ink, fill): (Color, Color) = switch words.tone {
        case .info: (CrewInk.accentInk, HubPalette.accentSoft)
        case .good: (HubPalette.greenInk, CrewInk.greenSoft)
        case .plain: (HubPalette.inkSoft, HubPalette.soft)
        }
        return Text(words.state).css(11, .semibold).foregroundStyle(ink).padding(.horizontal, 6).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 5).fill(fill)).accessibilityIdentifier("hub.project.goalState")
    }

    /// m8's `.meter`: 8 points, the accent over the soft.
    private func meter(_ share: Double) -> some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(HubPalette.soft)
                RoundedRectangle(cornerRadius: 4).fill(HubPalette.accent).frame(width: box.size.width * min(1, max(0, share)))
            }
        }
        .frame(height: 8).accessibilityValue("\(Int((share * 100).rounded())) percent")
    }

    /// m8's sheet «What works on it»: the project's open work and its recurring work, which carry
    /// the project's goal unless a task names its own (T-G02, T-G03).
    private var workList: some View {
        // The goals right under this one first (T-G05), then the project's own work.
        let work = GoalTree.under(ref.name, in: machine).map { (title: $0.title, why: $0.why) } + self.work
        return VStack(alignment: .leading, spacing: 0) {
            Text("What works on it").css(13, .semibold).padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            if work.isEmpty {
                Text(Pocket.noWork).css(12.5, lines: nil).foregroundStyle(HubPalette.muted).padding(.horizontal, 14).padding(.bottom, 12)
            }
            ForEach(Array(work.enumerated()), id: \.offset) { index, one in
                if index > 0 { RecRule() }
                VStack(alignment: .leading, spacing: 1) {
                    Text(one.title).css(13)
                    Text(one.why).css(12).foregroundStyle(HubPalette.muted)
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
            }
            if !machine.isEmpty { HubGoalTree(project: ref.name, host: host, machine: machine) }
        }
        .frame(width: 300, alignment: .leading).padding(.bottom, 6)
        .background(HubPalette.panel).foregroundStyle(HubPalette.ink)
        .accessibilityIdentifier("hub.project.goalWorkList")
    }

    /// m8's sheet «New number»: one field, Save; the rest of the goal as it is.
    private var numberForm: some View {
        HStack(spacing: 6) {
            RecInput(placeholder: "Now", text: $number, width: 90, id: "hub.project.goalNumberField")
            Button("Save") { Task { await saveNumber() } }.buttonStyle(RecButtonStyle(kind: .primary, size: .small)).disabled(saving)
                .accessibilityIdentifier("hub.project.goalNumberSave")
            Button("Cancel") { numbering = false; problem = nil }.buttonStyle(RecButtonStyle(kind: .ghost, size: .small))
            Text(Pocket.readNext).css(12).foregroundStyle(HubPalette.muted)
        }
    }

    private func beginNumber() {
        editing = false
        number = goal?.current.map(Pocket.number) ?? ""
        problem = nil
        numbering = true
    }

    private func saveNumber() async {
        guard let before = goal else { return }
        switch GoalSave.number(number, before) {
        case .failure(let refused): problem = refused.why
        case .success(let edit):
            saving = true
            defer { saving = false }
            let (answer, said) = await HubGoal.ask(GoalAsk(.set, project: ref.name, edit: edit), host: host)
            let outcome = GoalSave.outcome(answer, said: said, sent: before.revision, host: host, before: before)
            goal = outcome.goal
            numbering = outcome.editing
            problem = outcome.problem
        }
    }

    private var shown: String {
        if let goal { return goal.line }
        if !read { return "reading it from \(host)…" }
        if let line, !hasTeam { return line }
        return hasTeam ? "not set yet. lampd on \(host) keeps it, and every role of the team is told it." : "not set yet: a team's lampd keeps it, or a line “- Goal: …” in its CLAUDE.md."
    }

    private func facts(_ g: ProjectGoal) -> String {
        var out = [g.status.rawValue]
        if let owner = g.owner { out.append("answered for by \(owner)") }
        if let parent = g.parent { out.append("under \(parent)'s goal") }
        out.append("revision \(g.revision), \(g.updatedAt.formatted(date: .abbreviated, time: .shortened))")
        out.append("kept by lampd on \(host)")
        return out.joined(separator: " · ")
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            RecInput(placeholder: "What it is for, in one line", text: $text, wide: true, id: "hub.project.goalText")
            HStack(spacing: 8) {
                RecInput(placeholder: "Measure (customers)", text: $measure, width: 170)
                RecInput(placeholder: "Now", text: $current, width: 70)
                RecInput(placeholder: "Target", text: $target, width: 70)
                RecInput(placeholder: "By yyyy-MM-dd", text: $by, width: 120)
            }
            // Paperclip's goal properties: status, owner, parent goal; each written through lampd.
            HStack(alignment: .top, spacing: 8) {
                RecField(label: "Status") {
                    RecSelect(options: ProjectGoal.Status.allCases.map { (value: $0.rawValue, title: $0.rawValue.capitalized) }, value: $status, id: "hub.project.goalStatus")
                }
                RecField(label: "Owner") {
                    RecSelect(options: ownerOptions, value: $owner, id: "hub.project.goalOwner")
                }
                RecField(label: "Parent goal") {
                    RecSelect(options: parentOptions, value: $parent, id: "hub.project.goalParent")
                }
            }
            HStack(spacing: 6) {
                Button("Save") { Task { await save() } }.buttonStyle(RecButtonStyle(kind: .primary, size: .small)).disabled(saving).accessibilityIdentifier("hub.project.goalSave")
                Button("Cancel") { editing = false; problem = nil }.buttonStyle(RecButtonStyle(kind: .ghost, size: .small))
                if saving { ProgressView().controlSize(.small) }
            }
        }
        .frame(maxWidth: 640, alignment: .leading)
    }

    /// The roles to pick from, with the one chosen even when lampd no longer lists it.
    private var ownerOptions: [(value: String, title: String)] {
        let all = owner.isEmpty || roles.contains(owner) ? roles : roles + [owner]
        return [(value: "", title: "None")] + all.map { (value: $0, title: $0) }
    }

    /// The machine's other goals, each as its project and its line.
    private var parentOptions: [(value: String, title: String)] {
        var all = others.map { (value: $0.name, title: $0.name + " · " + $0.line) }
        if !parent.isEmpty, !others.contains(where: { $0.name == parent }) { all.append((value: parent, title: parent)) }
        return [(value: "", title: "No parent")] + all
    }

    private func begin() {
        numbering = false
        status = goal?.status.rawValue ?? ProjectGoal.Status.active.rawValue
        owner = goal?.owner ?? ""
        parent = goal?.parent ?? ""
        text = goal?.text ?? line ?? ""
        measure = goal?.measure ?? ""
        current = GoalSave.field(goal?.current)
        target = GoalSave.field(goal?.target)
        by = goal?.by ?? ""
        problem = nil
        editing = true
    }

    private func load() async {
        let (answer, said) = await HubGoal.ask(GoalAsk(.show, project: ref.name), host: host)
        read = true
        goal = answer?.goal
        problem = answer == nil ? "The goal could not be read from \(host): \(said ?? "no answer")" : nil
        await readMachine()
    }

    /// The goal and the machine's goals read again, quietly: an edit under way keeps the goal it was read at.
    private func refresh() async {
        guard hasTeam else { return }
        if !editing, !numbering, !saving, let fresh = await HubGoal.ask(GoalAsk(.show, project: ref.name), host: host).answer, fresh.ok {
            // A read that crossed a save does not put back the older goal.
            if fresh.goal != goal, !editing, (fresh.goal?.revision ?? 0) >= (goal?.revision ?? 0) { goal = fresh.goal }
        }
        await readMachine()
    }

    /// Who may own it and what it may serve: the project's roles, the machine's other goals and their tree.
    private func readMachine() async {
        guard hasTeam, let projects = await HubGoal.ask(GoalAsk(.list), host: host).answer?.projects else { return }
        guard projects != machine else { return }
        machine = projects
        roles = projects.first { $0.name == ref.name }?.roles ?? []
        others = projects.compactMap { project -> (name: String, line: String)? in
            guard project.name != ref.name, let goal = project.goal else { return nil }
            return (name: project.name, line: goal.line.count > 48 ? String(goal.line.prefix(47)) + "…" : goal.line)
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let sent = goal?.revision ?? 0
        let edit = GoalAsk.Edit(text: text, measure: measure, target: target, current: current, by: by,
                                status: status, owner: owner, parent: parent, expect: sent)
        let (answer, said) = await HubGoal.ask(GoalAsk(.set, project: ref.name, edit: edit), host: host)
        let outcome = GoalSave.outcome(answer, said: said, sent: sent, host: host, before: goal)
        goal = outcome.goal
        editing = outcome.editing
        problem = outcome.problem
        // A parent changed moves this goal in the tree.
        if answer?.ok == true { await readMachine() }
    }
}

/// m8's `.btn.sm` in the goal card: 11.5 points, 12 aside, 34 high; plain on the soft, or ghost.
struct GoalButtonStyle: ButtonStyle {
    let plain: Bool
    func makeBody(configuration: Configuration) -> some View { Drawn(configuration: configuration, plain: plain) }

    private struct Drawn: View {
        let configuration: ButtonStyleConfiguration
        let plain: Bool
        @State private var hovering = false
        var body: some View {
            configuration.label.css(11.5)
                .foregroundStyle(plain || hovering ? HubPalette.ink : HubPalette.muted)
                .padding(.horizontal, 12).frame(minHeight: 34)
                .background(RoundedRectangle(cornerRadius: 7).fill(plain ? HubPalette.soft : hovering ? HubPalette.soft : .clear))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(plain ? HubPalette.line2 : .clear, lineWidth: 1))
                .opacity(configuration.isPressed ? 0.8 : 1)
                .contentShape(RoundedRectangle(cornerRadius: 7)).onHover { hovering = $0 }.fixedSize()
        }
    }
}

/// «Talk to the chief» (T-O08, T-O09): the project's one chat with its primary agent,
/// opened on its machine and its welcome asked once; the chat is its item in the Inbox.
/// The button names whom it is with: «Talk to front-desk» for a team with no chief (J4).
struct HubChatRow: View {
    let ref: HubProjectRef
    let host: String
    /// The button's words, from the team its machine sent (`ChatOpened.talkLabel`).
    var label = "Talk to the chief"
    /// What the chief suggested in the chat, still open: each can become a task, by the person.
    var suggestions: [RegistroInboxJSON.RowPayload] = []
    /// The project's open first conversation, opened at the centre by its task (J2).
    var openInterview: (String) -> Void = { _ in }
    /// The top role, when its machine says it is paused (`ChatOpened.pausedPrimary`), read as pressed.
    var paused: () -> String? = { nil }
    /// That role resumed on its machine, as the team page's «Resume» does; false when not sent.
    var resume: (String) -> Bool = { _ in false }
    @State private var said: String?
    /// The paused role «Talk» stopped at: «Resume» is offered beside the words.
    @State private var held: String?
    @State private var asking = false
    @State private var made: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button(asking ? "Opening…" : label) { Task { await open() } }.buttonStyle(RecButtonStyle(kind: .ghost, size: .small))
                    .disabled(asking).accessibilityIdentifier("hub.project.talk")
                if let held {
                    Button("Resume \(held)") { Task { await resumeAndTalk(held) } }.buttonStyle(RecButtonStyle(kind: .primary, size: .small))
                        .disabled(asking).accessibilityIdentifier("hub.project.talkResume")
                }
                if let said { Text(said).css(12).foregroundStyle(HubPalette.muted).lineLimit(2).accessibilityIdentifier("hub.project.talkSaid") }
            }
            if !suggestions.isEmpty {
                RecBox(most: 640) {
                    Text("Suggested in the chat").css(12.5, .semibold).padding(.horizontal, 12).padding(.vertical, 8)
                    ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, row in
                        RecRule()
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.title).css(13).lineLimit(2)
                                Text(made[row.id] ?? "A suggestion is not work until you make it one.").css(12).foregroundStyle(HubPalette.muted).lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Make it a task") { Task { await task(row.id) } }.buttonStyle(RecButtonStyle(kind: .primary, size: .small))
                                .disabled(made[row.id] != nil).accessibilityIdentifier("hub.project.makeTask.\(row.id)")
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                    }
                }
            }
        }
        .onReceive(HubStartTest.shared.$wish) { wish in
            if wish["talk"] != nil { Task { await open() } }
            if let id = wish["makeTask"] { Task { await task(id) } }
        }
    }

    /// `lampd team chat --task` there, as the person: the suggestion given to the primary as work, once.
    private func task(_ id: String) async {
        let script = NewSession.posix("exec \"$HOME/.local/bin/lampd\" team chat --project \(NewSession.shellQuoted(ref.name)) --task \(NewSession.shellQuoted(id)) 2>&1")
        guard let out = await ProjectSource.ssh(host, script) else { made[id] = "\(host) did not answer: nothing was made."; return }
        let last = out.split(separator: "\n").last.map(String.init) ?? ""
        let line = out.split(separator: "\n").map(String.init).last { $0.contains(" accepted: ") }
        made[id] = line.map { "Made a task: " + ($0.components(separatedBy: " accepted: ").last ?? $0) + "." } ?? (last.isEmpty ? "No answer from lampd." : last)
        said = made[id]
    }

    /// The paused top role resumed, then the chat opened once its machine says it may run: a welcome
    /// asked of a paused role is let go, so it is asked only after.
    private func resumeAndTalk(_ role: String) async {
        guard resume(role) else { said = "Not sent: \(host) is not connected. \(role) is still paused."; return }
        asking = true
        said = "Resuming \(role)…"
        var waited = 0
        while paused() == role, waited < 40 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            waited += 1
        }
        asking = false
        guard paused() != role else { said = "\(host) has not said \(role) is resumed yet: press \(label) again in a moment."; return }
        held = nil
        await open()
    }

    private func open() async {
        // A team added paused: nothing would read the chat, and the welcome would be let go. Said, with Resume.
        if let role = paused() {
            held = role
            said = ChatOpened.pausedWords(role)
            return
        }
        held = nil
        asking = true
        defer { asking = false }
        // Where talking goes, as one object (J2): the open first conversation is opened, not said.
        let asked = NewSession.posix("exec \"$HOME/.local/bin/lampd\" team chat --project \(NewSession.shellQuoted(ref.name)) --welcome --json 2>&1")
        if let out = await ProjectSource.ssh(host, asked), let opened = ChatOpened.read(out) {
            if let task = opened.interview { said = nil; openInterview(task); return }
            said = "Its chat with \(opened.role) is in the Inbox. " + (opened.text.split(separator: "\n").last.map { $0.prefix(1).uppercased() + $0.dropFirst() + "." } ?? "")
            return
        }
        // A lampd that does not know --json: its words, as before.
        let script = NewSession.posix("exec \"$HOME/.local/bin/lampd\" team chat --project \(NewSession.shellQuoted(ref.name)) --welcome 2>&1")
        guard let out = await ProjectSource.ssh(host, script) else { said = "\(host) did not answer."; return }
        let lines = out.split(separator: "\n").map(String.init)
        guard let first = lines.first, first.hasPrefix("chat ") else { said = lines.first ?? "No answer from lampd."; return }
        let with = first.components(separatedBy: " with ").last?.components(separatedBy: ":").first ?? "the chief"
        said = "Its chat with \(with) is in the Inbox. " + (lines.last.map { $0.prefix(1).uppercased() + $0.dropFirst() + "." } ?? "")
    }
}
