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

struct HubGoalCard: View {
    let ref: HubProjectRef
    let host: String
    /// The CLAUDE.md line, said when lampd keeps no goal for a project with no team.
    let line: String?
    let hasTeam: Bool
    let openClaudeMD: () -> Void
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
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                (Text("Goal").font(.system(size: 13, weight: .semibold)).foregroundColor(HubPalette.ink) + Text(" · " + shown))
                    .css(13, lines: nil).foregroundStyle(HubPalette.inkSoft).accessibilityIdentifier("hub.project.goal")
                if hasTeam, !editing {
                    Button(goal == nil ? "Set it" : "Change") { begin() }.buttonStyle(MockLinkStyle(size: 13, weight: .regular)).accessibilityIdentifier("hub.project.goalEdit")
                } else if !hasTeam, goal == nil, line == nil {
                    Button("Open CLAUDE.md", action: openClaudeMD).buttonStyle(MockLinkStyle(size: 13, weight: .regular)).accessibilityIdentifier("hub.project.addGoal")
                }
            }
            if let goal {
                Text(facts(goal)).css(12).foregroundStyle(HubPalette.muted).accessibilityIdentifier("hub.project.goalFacts")
                if let target = goal.target {
                    let done = min(1, max(0, (goal.current ?? 0) / max(target, 0.000_001)))
                    ProgressView(value: done).progressViewStyle(.linear).tint(HubPalette.accent).frame(maxWidth: 260)
                }
            }
            if editing { form }
            if let problem { RecWrong(text: problem).accessibilityIdentifier("hub.project.goalProblem") }
        }
        .task(id: ref) { await load() }
        .onReceive(HubStartTest.shared.$wish) { wish in
            if wish["goalEdit"] != nil, hasTeam { begin() }
            if let value = wish["goalStatus"] { status = value }
            if let value = wish["goalOwner"] { owner = value }
            if let value = wish["goalParent"] { parent = value }
            if wish["goalSave"] != nil, editing { Task { await save() } }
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
        status = goal?.status.rawValue ?? ProjectGoal.Status.active.rawValue
        owner = goal?.owner ?? ""
        parent = goal?.parent ?? ""
        text = goal?.text ?? line ?? ""
        measure = goal?.measure ?? ""
        current = goal?.current.map { String($0) } ?? ""
        target = goal?.target.map { String($0) } ?? ""
        by = goal?.by ?? ""
        problem = nil
        editing = true
    }

    private func load() async {
        let (answer, said) = await HubGoal.ask(GoalAsk(.show, project: ref.name), host: host)
        read = true
        goal = answer?.goal
        problem = answer == nil ? "The goal could not be read from \(host): \(said ?? "no answer")" : nil
        // Who may own it and what it may serve: the project's roles, the machine's other goals.
        guard hasTeam, let projects = await HubGoal.ask(GoalAsk(.list), host: host).answer?.projects else { return }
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
    }
}

/// «Talk to the chief» (T-O08, T-O09): the project's one chat with its primary agent,
/// opened on its machine and its welcome asked once; the chat is its item in the Inbox.
struct HubChatRow: View {
    let ref: HubProjectRef
    let host: String
    /// What the chief suggested in the chat, still open: each can become a task, by the person.
    var suggestions: [RegistroInboxJSON.RowPayload] = []
    @State private var said: String?
    @State private var asking = false
    @State private var made: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button(asking ? "Opening…" : "Talk to the chief") { Task { await open() } }.buttonStyle(RecButtonStyle(kind: .ghost, size: .small))
                    .disabled(asking).accessibilityIdentifier("hub.project.talk")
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

    private func open() async {
        asking = true
        defer { asking = false }
        let script = NewSession.posix("exec \"$HOME/.local/bin/lampd\" team chat --project \(NewSession.shellQuoted(ref.name)) --welcome 2>&1")
        guard let out = await ProjectSource.ssh(host, script) else { said = "\(host) did not answer."; return }
        let lines = out.split(separator: "\n").map(String.init)
        guard let first = lines.first, first.hasPrefix("chat ") else { said = lines.first ?? "No answer from lampd."; return }
        let with = first.components(separatedBy: " with ").last?.components(separatedBy: ":").first ?? "the chief"
        said = "Its chat with \(with) is in the Inbox. " + (lines.last.map { $0.prefix(1).uppercased() + $0.dropFirst() + "." } ?? "")
    }
}
