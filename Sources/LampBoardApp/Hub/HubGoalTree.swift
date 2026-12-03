import LampBoardCore
import SwiftUI

/// Under m8's «What works on it» (T-G05): the machine's goals as Paperclip's Goals page draws
/// them, each under its parent, and the projects linked to this one, as m8's rows: a line and
/// its small words, the percent where the iPad's column puts it.
struct HubGoalTree: View {
    let project: String
    let host: String
    let machine: [GoalAnswer.Project]

    var body: some View {
        let tree = GoalTree.nodes(machine, here: project)
        let linked = GoalTree.linked(project, in: machine)
        VStack(alignment: .leading, spacing: 0) {
            if tree.count > 1 {
                heading("Goals on \(host)")
                ForEach(Array(tree.enumerated()), id: \.offset) { index, node in
                    if index > 0 { RecRule() }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(node.text).css(13, node.here ? .semibold : .regular).lineLimit(2)
                            Text(node.project + "'s goal").css(12).foregroundStyle(HubPalette.muted)
                        }
                        Spacer(minLength: 0)
                        Text(node.percent ?? node.state).css(12).monospacedDigit().foregroundStyle(HubPalette.muted)
                    }
                    .padding(.leading, 14 + CGFloat(node.depth) * 16).padding(.trailing, 14).padding(.vertical, 7)
                    .accessibilityIdentifier("hub.project.goalTree.\(node.project)")
                }
            }
            heading("Projects")
            ForEach(Array(linked.enumerated()), id: \.offset) { index, one in
                if index > 0 { RecRule() }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(one.project).css(13)
                        Text(one.why).css(12).foregroundStyle(HubPalette.muted)
                    }
                    Spacer(minLength: 0)
                    if let percent = one.percent { Text(percent).css(12).monospacedDigit().foregroundStyle(HubPalette.muted) }
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
                .accessibilityIdentifier("hub.project.goalLinked.\(one.project)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.project.goalTree")
    }

    private func heading(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            RecRule()
            Text(title).css(12, .semibold).foregroundStyle(HubPalette.muted).padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 4)
        }
    }
}
