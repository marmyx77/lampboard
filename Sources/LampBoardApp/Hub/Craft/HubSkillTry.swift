import Foundation
import LampBoardCore
import SwiftUI

/// Try it (T-S14, mock 7): a skill tried by a role's agent on one of its versions, in a hidden
/// task of its own; each try's words, what it took, stopped while it goes, deleted once over.
struct HubSkillTry: View {
    @ObservedObject var skills: HubSkills
    let host: String
    let machine: SkillsMachine
    let skill: SkillWire
    /// The roles of the machine's teams: `project/role`, its name.
    let roles: [(key: String, name: String)]

    var body: some View {
        let why = SkillsScreen.why(machine, .try, now: skills.now)
        VStack(alignment: .leading, spacing: 0) {
        RecField(label: "Give it this") { RecArea(text: $skills.tryInput, lines: 2, id: "hub.skill.try.input") }.frame(maxWidth: 640, alignment: .leading)
        HStack(alignment: .bottom, spacing: 10) {
            RecField(label: "As") {
                RecSelect(options: [(value: "", title: "Choose a role")] + roles.map { (value: $0.key, title: $0.name) }, value: $skills.tryRole, id: "hub.skill.try.role")
            }
            RecField(label: "With version") {
                RecSelect(options: skill.versions.reversed().map { (value: $0.n, title: "\($0.n)") }, value: $skills.tryVersion, id: "hub.skill.try.version")
            }
            Button("Try it") { skills.tryIt(host, skill) }.buttonStyle(RecButtonStyle(kind: .primary))
                .why(why ?? (skills.tryRole.isEmpty ? "Choose the role whose agent tries it" : skills.tryInput.trimmed.isEmpty ? "Give it something to do" : nil))
                .accessibilityIdentifier("hub.skill.try.go")
        }
        .padding(.top, 8)
        RecHint("In a hidden folder. Nothing of \(project) is touched.").padding(.top, 6)
        ForEach(skills.trials) { trial in box(trial).padding(.top, 12) }
        }
        .onAppear { skills.listTrials(host, skill.id) }
    }

    private var project: String { skills.tryRole.split(separator: "/").first.map(String.init) ?? "the project" }

    @ViewBuilder private func box(_ t: SkillTrial) -> some View {
        RecBox {
            HStack(spacing: 6) {
                Text(SkillTrialWords.title(t)).css(12.5, .bold)
                Spacer(minLength: 0)
                if t.state.isOver {
                    Button("Again") { skills.tried(host, skill, "again", t) }.buttonStyle(RecButtonStyle(size: .small))
                        .why(SkillsScreen.why(machine, .try, now: skills.now)).accessibilityIdentifier("hub.skill.try.again")
                    Button("Delete") { skills.tried(host, skill, "delete", t) }.buttonStyle(RecButtonStyle(kind: .ghost, size: .small))
                        .why(SkillsScreen.why(machine, .try, now: skills.now)).accessibilityIdentifier("hub.skill.try.delete")
                } else {
                    Button("Stop") { skills.tried(host, skill, "cancel", t) }.buttonStyle(RecButtonStyle(kind: .danger, size: .small))
                        .why(SkillsScreen.why(machine, .try, now: skills.now)).accessibilityIdentifier("hub.skill.try.stop")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            RecRule()
            VStack(alignment: .leading, spacing: 6) {
                Text(t.input).wraps(12).foregroundStyle(HubPalette.muted)
                if let output = t.output, !output.isEmpty { RecMono(output) }
                if let error = t.error, t.state == .failed { RecWrong(text: error) }
            }
            .padding(10)
            RecRule()
            Text(SkillTrialWords.footer(t)).wraps(11.5).foregroundStyle(HubPalette.muted).padding(.horizontal, 12).padding(.vertical, 7)
        }
        .accessibilityIdentifier("hub.skill.try.\(t.id)")
    }
}

extension HubSkills {
    /// The tries of a skill, and again while one of them goes.
    func listTrials(_ host: String, _ id: String) {
        ask(host, SkillAsk(verb: .try, skill: id, mode: "list")) { [weak self] answer in self?.heardTrials(host, id, answer) }
    }

    func tryIt(_ host: String, _ s: SkillWire) {
        let a = SkillAsk(verb: .try, skill: s.id, version: tryVersion > 0 ? tryVersion : nil, text: tryInput, role: tryRole, mode: "start")
        does(host, a, "It was not tried") { [weak self] answer in
            self?.heardTrials(host, s.id, answer)
            self?.say("Trying it in a hidden folder")
        }
    }

    func tried(_ host: String, _ s: SkillWire, _ mode: String, _ t: SkillTrial) {
        does(host, SkillAsk(verb: .try, skill: s.id, name: t.id, mode: mode), mode == "cancel" ? "Not stopped" : mode == "delete" ? "Not deleted" : "Not tried again") { [weak self] answer in
            self?.heardTrials(host, s.id, answer)
        }
    }

    private func heardTrials(_ host: String, _ id: String, _ answer: SkillAnswer) {
        guard trialsOf?.host == host, trialsOf?.id == id, let found = answer.trials else { return }
        trials = found
        guard found.contains(where: { !$0.state.isOver }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.trialsOf?.host == host, self.trialsOf?.id == id, self.tab == .tryIt else { return }
            self.listTrials(host, id)
        }
    }
}
