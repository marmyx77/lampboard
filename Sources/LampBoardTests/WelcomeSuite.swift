import LampBoardCore
import Foundation
import TestKit

/// The first minute (U4): seven screens on the person's own sessions, and three
/// sample rows in the real panel for whoever has no session at hand.
enum WelcomeSuite {

    private static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private static func facts(hooks: Bool = false, codex: Bool = false, row: Bool = false, accessibility: Bool = false,
                              helper: Bool = false, alerts: Bool = false, machine: Bool = false) -> Welcome.Facts {
        Welcome.Facts(connected: hooks, codexPresent: codex, hasRow: row, accessibility: accessibility,
                      helperInstalled: helper, alertsOn: alerts, machineLinked: machine)
    }

    /// The repository's root, for the guide the install lines come from.
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static let suite = TestSuite("Welcome and samples", [

        TestCase("Eight screens, one idea and one action each") { t in
            t.expectEqual(Welcome.Step.allCases.map(\.title), [
                "See every agent at a glance", "Your first lamp", "Three colours to know", "One click and you are there",
                "Answer without changing window", "⌘K finds everything", "Teams run on a machine that stays on", "That's it",
            ])
            for step in Welcome.Step.allCases {
                t.expect(step.text.count <= 240, "\(step.title): \(step.text.count) characters")
            }
        },

        TestCase("Each screen's button does what is missing, and says Next once it is done") { t in
            t.expectEqual(Welcome.Step.welcome.action(facts()), .connect("Connect Claude Code"))
            t.expectEqual(Welcome.Step.welcome.action(facts(codex: true)), .connect("Connect Claude Code and Codex"),
                          "Codex is named only where it is installed")
            t.expectEqual(Welcome.Step.welcome.action(facts(hooks: true)), .next)
            t.expectEqual(Welcome.Step.firstLamp.action(facts(hooks: true)), .practice,
                          "no row yet: samples, or wait for a session to speak")
            t.expectEqual(Welcome.Step.firstLamp.action(facts(hooks: true, row: true)), .next)
            t.expectEqual(Welcome.Step.click.action(facts(row: true)), .grantAccessibility)
            t.expectEqual(Welcome.Step.answer.action(facts()), .installHelper)
            t.expectEqual(Welcome.Step.answer.action(facts(helper: true)), .next)
            t.expectEqual(Welcome.Step.teams.action(facts()), .linkMachine, "no machine yet: Settings › Other machines")
            t.expectEqual(Welcome.Step.teams.action(facts(machine: true)), .next)
            t.expectEqual(Welcome.Step.done.action(facts()), .turnOnAlerts)
            t.expectEqual(Welcome.Step.done.action(facts(alerts: true)), .close)
        },

        // J1: nothing in the app led a new person to lampd.
        TestCase("J1: the welcome leads a new person to lampd, a machine that stays on, and Settings › Other machines") { t in
            let text = Welcome.Step.teams.text
            for words in ["lampd", "Linux", "Settings › Other machines", "team"] { t.expect(text.contains(words), "\(words): \(text)") }
            t.expect(Welcome.Step.allCases.contains { $0.text.contains("lampd") }, "some screen names lampd")
        },

        TestCase("J1: the install lines are the guide's own, word for word") { t in
            guard let guide = try? String(contentsOf: root.appendingPathComponent(NodeSetup.guide), encoding: .utf8) else { return t.fail("\(NodeSetup.guide) was not read") }
            let lines = Set(guide.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
            for line in NodeSetup.installLines { t.expect(lines.contains(line), "not in the guide: \(line)") }
            t.expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Scripts/lampd-install.sh").path), "the installer is there")
        },

        TestCase("J1: the empty Inbox says what fills it and gives the next step, and no internal words") { t in
            let none = NodeSetup.empty(machines: [])
            t.expectEqual(none.next, .linkMachine)
            t.expectEqual(none.button, "Link a machine…")
            for words in ["questions", "lampd", "Linux"] { t.expect(none.text.contains(words), "\(words): \(none.text)") }
            let linked = NodeSetup.empty(machines: ["node"])
            t.expectEqual(linked.next, .installLampd)
            t.expect(linked.text.contains("node is linked") && linked.text.contains("Roles start by themselves"), linked.text)
            t.expect(NodeSetup.empty(machines: ["a", "b"]).text.contains("2 machines are linked"), "counted")
            for said in [none.text, linked.text] { t.expect(!said.contains("not a green"), said) }
        },

        TestCase("J1: Settings › Other machines names lampd and how to install it") { t in
            let words = SettingsCatalog.item(.otherMacs).help
            t.expect(words.contains("lampd"), words)
            t.expect(words.contains("Scripts/lampd-install.sh"), words)
        },

        TestCase("Three sample rows, marked as such, under a folder no project has") { t in
            let samples = Samples.sessions(since: t0, now: t0, seen: [])
            t.expectEqual(samples.map(\.workspace.name), ["api", "docs-site", "events"])
            t.expect(samples.allSatisfy { Samples.isSample($0.id) }, "every id says sample")
            t.expect(samples.allSatisfy { $0.workspace.path.hasPrefix(Samples.folder) }, "and every folder")
            t.expect(!Samples.isSample("e868ec7e-60cf-459d-b5f3-55fec2bdfa2f"), "a real id is not one")
        },

        TestCase("The colours play out: api works, then has an answer, then asks") { t in
            func api(_ seconds: Double) -> SessionStatus? {
                Samples.sessions(since: t0, now: t0.addingTimeInterval(seconds), seen: []).first { $0.workspace.name == "api" }?.status
            }
            t.expectEqual(api(1), .working)
            t.expectEqual(api(9), .ready)
            t.expectEqual(api(17), .awaiting)
            let seen = Samples.sessions(since: t0, now: t0.addingTimeInterval(30), seen: [Samples.id("docs-site")])
            t.expectEqual(seen.first { $0.workspace.name == "docs-site" }?.status, .idle, "read, it rests")
        },

        TestCase("Added to the column's state, never to the store's") { t in
            let real = SessionState(id: "real-1", status: .working, workspace: Workspace(path: "/home/dev/web"),
                                    updatedAt: t0, statusSince: t0)
            let state = TrafficLightState(sessions: ["real-1": real])
            let shown = state.adding(Samples.sessions(since: t0, now: t0, seen: []))
            t.expectEqual(shown.sessions.count, 4)
            t.expectEqual(state.sessions.count, 1, "the state itself is unchanged")
        },
    ])
}
