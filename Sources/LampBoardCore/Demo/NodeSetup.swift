import Foundation

/// How a person gets a team going (J1): teams run on `lampd`, LampBoard's service
/// on a Linux machine that stays on, and the Mac reaches it through a machine linked
/// in Settings › Other machines. The welcome, the empty Inbox and Settings say it in
/// the same words, with the install command of docs/guides/mac-and-node.md.
public enum NodeSetup {

    /// The guide the command comes from: a test holds the two together.
    public static let guide = "docs/guides/mac-and-node.md"

    /// On the Linux machine, from a checkout: the guide's own lines.
    public static let installLines = [
        "git clone https://github.com/marmyx77/lampboard.git",
        "cd lampboard",
        "Scripts/lampd-install.sh --name node --tee",
    ]

    /// The lines as one block, to copy.
    public static var install: String { installLines.joined(separator: "\n") }

    /// What lampd is, in one sentence.
    public static let what = "Teams run on lampd, LampBoard's service on a Linux machine that stays on."

    /// What a person does, in order.
    public static let steps = "Install lampd on that machine with the lines below, then add the machine in Settings › Other machines and press Connect…."

    /// Settings › Other machines, under the field.
    public static let settings = "\(what) Install it on the machine first: \(installLines.joined(separator: "; ")). "
        + "Then add it here and press Connect…. The guide is \(guide)."

    /// The Inbox with nothing in it: what fills it, and the next step.
    public struct Empty: Equatable, Sendable {
        public enum Next: Equatable, Sendable {
            /// No machine is linked: Settings › Other machines.
            case linkMachine
            /// A machine is linked and sends nothing: the install lines, and the team page's switch.
            case installLampd
        }
        public let title: String
        public let text: String
        public let next: Next
        public let button: String
    }

    /// - Parameter machines: the machines linked in Settings › Other machines.
    public static func empty(machines: [String]) -> Empty {
        let fills = "The Inbox fills with what your teams ask of you: questions, approvals, work to review."
        guard let first = machines.first else {
            return Empty(title: "Nothing comes here yet", text: "\(fills) \(what) Install it there, then link the machine.",
                         next: .linkMachine, button: "Link a machine…")
        }
        let linked = machines.count == 1 ? "\(first) is linked" : "\(machines.count) machines are linked"
        return Empty(title: "Nothing comes here yet",
                     text: "\(fills) \(linked), and no lampd sends an Inbox yet. "
                        + "Install lampd there, then turn on «Roles start by themselves» on a team's page: its first question comes here.",
                     next: .installLampd, button: "How to install lampd")
    }
}
