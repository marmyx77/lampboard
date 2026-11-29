import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The road of the Hub's team pages (D290), with the binary itself: `lampd
/// mac-link`, a line down it, the answer up it, the engine moved or not.
enum CrewSuite {

    static let agent = ["CLAUDECODE": "1"]

    /// One ask down a link of its own, and its answer.
    static func ask(_ c: CostCircuit, _ ask: CrewAsk, environment: [String: String] = [:], within: Double = 25) -> CrewAnswer? {
        guard let line = MacNodeLink.encode(MacToNode(crew: ask, at: Date())) else { return nil }
        return raw(c, line, environment: environment, within: within).first { $0.id == ask.id }
    }

    static func raw(_ c: CostCircuit, _ line: String, environment: [String: String] = [:], within: Double = 25) -> [CrewAnswer] {
        signal(SIGPIPE, SIG_IGN)
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: c.binary)
        process.arguments = ["mac-link"]
        process.environment = ["HOME": c.home, "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin", "LAMPD_SYSTEMD_RUN": c.home + "/bin/systemd-run",
                               "LAMPD_SYSTEMCTL": c.home + "/bin/systemctl", "TZ": "UTC"].merging(environment) { _, new in new }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let reader = LineReader(output.fileHandleForReading)
        input.fileHandleForWriting.write(Data((line + "\n").utf8))
        _ = c.until(within) { !reader.answers.isEmpty }
        try? input.fileHandleForWriting.close()
        process.terminate()
        process.waitUntilExit()
        return reader.answers
    }

    final class LineReader: @unchecked Sendable {
        private let lock = NSLock()
        private var rest = Data(), found: [CrewAnswer] = []
        var answers: [CrewAnswer] { lock.withLock { found } }
        init(_ handle: FileHandle) {
            Thread.detachNewThread { [self] in
                while true {
                    let data = handle.availableData
                    if data.isEmpty { return }
                    lock.withLock {
                        rest.append(data)
                        while let end = rest.firstIndex(of: 10) {
                            let line = String(decoding: rest[rest.startIndex..<end], as: UTF8.self)
                            rest = Data(rest[rest.index(after: end)...])
                            if let answer = MacNodeLink.decode(NodeToMac.self, line)?.crew { found.append(answer) }
                        }
                    }
                }
            }
        }
    }

    static func shop(_ c: CostCircuit) {
        BudgetCircuitSuite.config(c)
        try? Data(#"{"executor":true,"registro":true,"teams":["shop"]}"#.utf8).write(to: URL(fileURLWithPath: c.paths.configFile))
        var draft = TeamDraft(name: "shop", description: "The shop.", mode: .org, director: "ceo", roles: [
            .init(slug: "ceo", name: "CEO", instructions: "Lead."), .init(slug: "cto", name: "CTO", instructions: "Build.", reportsTo: "ceo"),
            .init(slug: "cfo", name: "CFO", instructions: "Count.", reportsTo: "cto")])
        draft.description = "The shop."
        _ = TeamCommand.apply(paths: c.paths, folder: c.folder, change: .init(files: draft.files(slug: "shop")), now: Date())
    }

    static func with(_ name: String, _ body: @escaping (Assertions, CostCircuit) throws -> Void) -> TestCase {
        TestCase(name) { t in CostCircuitSuite.with(t) { c in shop(c); try body(t, c) } }
    }

    struct Missing: Error {}
    static func need<T>(_ value: T?) throws -> T {
        guard let value else { throw Missing() }
        return value
    }

    static func standing(_ c: CostCircuit, _ role: String) -> RoleStanding? { (try? EngineRoleStore(Store.open(c.paths)).standing("shop/\(role)")) ?? nil }
    static func page(_ c: CostCircuit, _ role: String) -> CrewRolePage? { ask(c, CrewAsk(.role, project: "shop", role: role))?.role }

    /// A claude that says one line and goes on for a minute.
    static func busy(_ c: CostCircuit, _ id: String = "work", role: String = "ceo") -> Bool {
        c.claude([CostCircuit.spent("m1", 10), "echo $$ > \(c.home)/claude.pid", "sleep 60", CostCircuit.ended(10)].joined(separator: "\n"))
        guard case .launched = BudgetCircuitSuite.start(c, id, role: role) else { return false }
        return c.until { c.run(id)?.state == .running && BudgetCircuitSuite.alive(c) }
    }

    static let suite = TestSuite("lampd: the Hub's team pages, with the binary", reads + life + runs + line + files)

    static let reads: [TestCase] = [
        with("the team as it stands comes back with the ask's own id: its roles, their state, who is above") { t, c in
            let query = CrewAsk(.team, project: "shop")
            let answer = CrewSuite.ask(c, query)
            t.expectEqual(answer?.id, query.id)
            t.expectEqual(answer?.team?.roles.map(\.slug).sorted(), ["ceo", "cfo", "cto"])
            t.expectEqual(answer?.team?.roles.map(\.state), [.ready, .ready, .ready])
            t.expectEqual(answer?.team?.role("ceo")?.runsHere, true, "lampd runs the director")
            t.expectEqual(answer?.team?.role("cto")?.runsHere, false)
            t.expectEqual(CrewSuite.ask(c, CrewAsk(.team, project: "nothing"))?.ok, false)
        },
        with("a field this lampd does not know is not taken as less: nothing is answered and nothing is done") { t, c in
            let odd = #"{"crew":{"id":"x","verb":"pause","project":"shop","role":"cto","until":"tomorrow"},"at":"\#(ISO8601DateFormatter().string(from: Date()))"}"#
            t.expectEqual(raw(c, odd, within: 2).count, 0)
            t.expectNil(standing(c, "cto"))
        },
        with("every act from an agent's shell is refused, and moves nothing; the reads are answered") { t, c in
            guard busy(c) else { return t.fail("no run") }
            let acts: [CrewAsk] = [
                .init(.pause, project: "shop", role: "cto"), .init(.resume, project: "shop", role: "cto"), .init(.terminate, project: "shop", role: "cto"),
                .init(.retry, project: "shop", role: "cto"), .init(.stop, project: "shop", role: "ceo", task: "work"), .init(.again, project: "shop", role: "ceo", task: "work"),
                .init(.takeOut, project: "shop", task: "work"), .init(.putBack, project: "shop", task: "work"),
                .init(.quiet, project: "shop", role: "ceo", run: "work#1"), .init(.discard, project: "shop", role: "ceo", wake: "w"), .init(.wake, project: "shop", role: "ceo"),
                .init(.give, project: "shop", role: "ceo", text: "Do it"), .init(.may, project: "shop", role: "ceo", on: false), .init(.test, project: "shop", role: "ceo"),
                .init(.draft, project: "shop", agent: "claude"), .init(.write, project: "shop", role: "ceo", text: "Mine", path: "notes.md"),
                .init(.remove, project: "shop", role: "ceo", path: "notes.md"), .init(.save, project: "shop", change: .init(files: ["agents/ceo/AGENTS.md": "x"], was: [:])),
                .init(.add, project: "shop", role: "new", change: .init(files: [:], was: [:])),
                .init(.keep, project: "shop", role: "ceo"),
            ]
            t.expectEqual(Set(acts.map(\.verb)), Set(CrewAsk.Verb.allCases.filter { !$0.isRead }), "every act there is")
            let files = TeamFolder.read(folder: c.folder).files
            for act in acts {
                let answer = CrewSuite.ask(c, act, environment: agent)
                t.expectEqual(answer?.ok, false, "\(act.verb.rawValue)")
                t.expect(answer?.words?.contains("only the person may") == true, "\(act.verb.rawValue): \(answer?.words ?? "no answer")")
            }
            t.expectEqual(c.run("work")?.state, .running)
            t.expectNil(c.run("work")?.stopRequestedAt)
            t.expectNil(standing(c, "cto"))
            t.expectEqual(TeamFolder.read(folder: c.folder).files, files)
            t.expectEqual(CrewSuite.ask(c, CrewAsk(.team, project: "shop"), environment: agent)?.ok, true)
            _ = CrewSuite.ask(c, .init(.stop, project: "shop", role: "ceo", task: "work"))
        },
    ]

    static let life: [TestCase] = [
        with("Pause puts the person's hold and no other; Resume takes away only theirs and says what is left") { t, c in
            t.expectEqual(CrewSuite.ask(c, .init(.pause, project: "shop", role: "cto"))?.ok, true)
            t.expectEqual(standing(c, "cto")?.holds, [.manual])
            try Store.open(c.paths).write { _ = try RoleGate.budget(true, project: "shop", role: "cto", in: $0) }
            let team = CrewSuite.ask(c, CrewAsk(.team, project: "shop"))?.team
            t.expectEqual(team?.role("cto")?.holds, [.manual, .budget])
            t.expectEqual(team?.role("cfo")?.pausedBosses, ["cto"], "who answers to it is told")
            _ = CrewSuite.ask(c, .init(.resume, project: "shop", role: "cto"))
            t.expectEqual(standing(c, "cto")?.holds, [.budget], "the cap's is not the person's to lift by resuming")
            t.expectEqual(CrewWords.holds(try need(CrewSuite.ask(c, CrewAsk(.team, project: "shop"))?.team?.role("cto"))).map(\.text), ["Cap reached"])
        },
        with("Pausing a role that works stops its run, proven gone, and says whose pause it was") { t, c in
            guard busy(c) else { return t.fail("no run") }
            t.expectEqual(page(c, "ceo")?.role.run?.run, "work#1")
            t.expectEqual(CrewSuite.ask(c, .init(.pause, project: "shop", role: "ceo"))?.ok, true)
            t.expect(c.until { !BudgetCircuitSuite.alive(c) }, "its process")
            _ = c.lampd(["round"])
            t.expect(c.until { _ = c.lampd(["round"]); return c.run("work")?.state == .cancelled }, "its run: \(String(describing: c.run("work")?.state))")
            let seen = try need(CrewSuite.page(c, "ceo"))
            t.expectEqual(seen.runs.first.map { CrewPage.end($0).words }, "stopped by your pause")
            t.expectEqual(seen.role.holds, [.manual])
        },
        with("a role that enters by the person's hand is written, begun and tried: never ready without its test") { t, c in
            let before = TeamFolder.read(folder: c.folder).files
            var draft = TeamDraft(try need(TeamFolder.check(folder: c.folder).team))
            t.expectEqual(draft.addRole(name: "Returns"), "returns")
            let files = draft.files(slug: "shop")
            // This claude says no hello.
            c.claude("echo nothing")
            let answer = CrewSuite.ask(c, .init(.add, project: "shop", role: "returns", change: .init(files: files, was: before.filter { files[$0.key] != nil })), within: 60)
            t.expectEqual(answer?.ok, true, answer?.words ?? "no answer")
            t.expectEqual(standing(c, "returns")?.state, .verifying)
            t.expect(standing(c, "returns")?.error != nil, "it says why")
            let role = try need(CrewSuite.ask(c, CrewAsk(.team, project: "shop"))?.team?.role("returns"))
            t.expect(CrewWords.state(role, agent: "Claude Code", machine: "lab").text.hasPrefix("test failed · "), CrewWords.state(role).text)
            t.expectEqual(CrewSuite.ask(c, .init(.add, project: "shop", role: "returns", change: .init(files: files, was: [:])))?.ok, false, "once")
        },
        with("May propose, off and on, is the engine's own word of it") { t, c in
            t.expectEqual(page(c, "cto")?.mayPropose, true)
            t.expectEqual(CrewSuite.ask(c, .init(.may, project: "shop", role: "cto", on: false))?.ok, true)
            t.expectEqual(page(c, "cto")?.mayPropose, false)
            t.expectNotNil(RoleMay.refusal(paths: c.paths, project: "shop", role: "cto"))
        },
        with("a draft is tested as it would run and nothing is saved; under STOP nothing is started") { t, c in
            let before = TeamFolder.read(folder: c.folder).files
            let test = CrewSuite.ask(c, .init(.draft, project: "shop", agent: "claude"), within: 60)?.test
            t.expectEqual(test?.agent, "claude")
            t.expect(test?.checks.isEmpty == false)
            t.expectEqual(TeamFolder.read(folder: c.folder).files, before)
            try RegistroSwitches(paths: c.paths).setStopped(project: "shop", true)
            t.expectEqual(CrewSuite.ask(c, .init(.draft, project: "shop", agent: "claude"))?.ok, false)
        },
    ]

    static let runs: [TestCase] = [
        with("Stop is written first, is called done when the process is gone, and a run of another project is not this page's") { t, c in
            guard busy(c) else { return t.fail("no run") }
            let card = CrewPage.card(try need(CrewSuite.page(c, "ceo")?.role.run), now: Date(), machine: "lab", reachable: true)
            t.expectEqual(card.canStop, true)
            t.expectEqual(CrewSuite.ask(c, .init(.stop, project: "other", role: "ceo", task: "work"))?.ok, false)
            t.expectEqual(c.run("work")?.stopRequestedAt, nil)
            let answer = CrewSuite.ask(c, .init(.stop, project: "shop", role: "ceo", task: "work"), within: 40)
            t.expectEqual(answer?.ok, true, answer?.words ?? "")
            t.expectEqual(BudgetCircuitSuite.alive(c), false, "its process is gone when it is called stopped")
            t.expectEqual(c.run("work")?.stopBy, "mac")
            let last = try need(CrewSuite.page(c, "ceo")?.runs.first)
            t.expectEqual(CrewPage.end(last).words, "stopped by you")
            t.expectEqual(CrewPage.ended(last).title.hasPrefix("Stopped by you at "), true)
            t.expectEqual(CrewPage.ended(last).again, true)
        },
        with("the log of a run is read in pages, and only by its own project") { t, c in
            guard busy(c) else { return t.fail("no run") }
            let name = "work#1"
            t.expect(c.until { CrewSuite.ask(c, .init(.log, project: "shop", role: "ceo", log: RunLogQuery(run: name)))?.log?.entries.isEmpty == false }, "its first words")
            t.expectEqual(CrewSuite.ask(c, .init(.log, project: "other", role: "ceo", log: RunLogQuery(run: name)))?.ok, false)
            t.expectEqual(CrewSuite.ask(c, .init(.log, project: "shop", role: "cto", log: RunLogQuery(run: name)))?.ok, false)
            _ = CrewSuite.ask(c, .init(.stop, project: "shop", role: "ceo", task: "work"), within: 40)
        },
        with("Wait 30 min is of that run, and a run that is not going takes none") { t, c in
            guard busy(c) else { return t.fail("no run") }
            t.expectEqual(CrewSuite.ask(c, .init(.quiet, project: "shop", role: "ceo", run: "work#1", minutes: 30))?.ok, true)
            t.expect(page(c, "ceo")?.role.run?.quiet?.snoozedUntil != nil, "looked at again later")
            _ = CrewSuite.ask(c, .init(.stop, project: "shop", role: "ceo", task: "work"), within: 40)
            t.expectEqual(CrewSuite.ask(c, .init(.quiet, project: "shop", role: "ceo", run: "work#1", minutes: 30))?.ok, false)
        },
    ]

    static let line: [TestCase] = [
        with("given words, the director has them in line; taken back they are nobody's; a role nothing runs takes none") { t, c in
            try RegistroSwitches(paths: c.paths).setStopped(project: "shop", true)
            let given = CrewSuite.ask(c, .init(.give, project: "shop", role: "ceo", text: "Use the new price list"))
            t.expectEqual(given?.ok, true, given?.words ?? "")
            let message = try need(CrewSuite.page(c, "ceo")?.messages.first)
            t.expectEqual(message.text, "Use the new price list")
            t.expectEqual(message.by, "you")
            t.expectEqual(CrewSuite.ask(c, .init(.discard, project: "shop", role: "cto", wake: message.wake))?.ok, false, "of another role's")
            t.expectEqual(CrewSuite.ask(c, .init(.discard, project: "shop", role: "ceo", wake: message.wake))?.ok, true)
            t.expectEqual(page(c, "ceo")?.messages.count, 0)
            t.expectEqual(CrewSuite.ask(c, .init(.discard, project: "shop", role: "ceo", wake: message.wake))?.ok, false, "once")
            t.expectEqual(CrewSuite.ask(c, .init(.give, project: "shop", role: "cto", text: "Anything"))?.ok, false)
            t.expectEqual(page(c, "cto")?.messages.count, 0, "no word is kept for nobody")
        },
        with("a wake asked under STOP waits, and says why it waits") { t, c in
            try RegistroSwitches(paths: c.paths).setStopped(project: "shop", true)
            t.expectEqual(CrewSuite.ask(c, .init(.wake, project: "shop", role: "ceo"))?.ok, true)
            let line = try need(CrewSuite.page(c, "ceo")?.line.first)
            t.expectEqual(line.title, "Your message")
            t.expectEqual(line.why, "Waits: STOP is on")
        },
    ]

    static let files: [TestCase] = [
        with("a role's files are read and written; somebody's since is not written over; a path out of its folder is refused") { t, c in
            t.expectEqual(CrewSuite.ask(c, .init(.files, project: "shop", role: "cto"))?.files?.map(\.path), ["AGENTS.md"])
            let text = try need(CrewSuite.ask(c, .init(.file, project: "shop", role: "cto", path: "AGENTS.md"))?.text)
            let path = c.folder + "/agents/cto/AGENTS.md"
            try (text + "\nSomebody else's.").write(toFile: path, atomically: true, encoding: .utf8)
            let stale = CrewSuite.ask(c, .init(.write, project: "shop", role: "cto", text: text + "\nMine.", path: "AGENTS.md", change: .init(files: [:], was: ["AGENTS.md": text])))
            t.expectEqual(stale?.ok, false)
            t.expectEqual(stale?.now?["AGENTS.md"], text + "\nSomebody else's.")
            t.expect(try String(contentsOfFile: path, encoding: .utf8).hasSuffix("Somebody else's."))
            let fresh = CrewSuite.ask(c, .init(.write, project: "shop", role: "cto", text: text + "\nMine.", path: "AGENTS.md", change: .init(files: [:], was: ["AGENTS.md": text + "\nSomebody else's."])))
            t.expectEqual(fresh?.ok, true, fresh?.words ?? "")
            t.expectNil(CrewSuite.ask(c, .init(.file, project: "shop", role: "cto", path: "../ceo/AGENTS.md"), within: 2)?.text)
        },
        with("the settings are written only while they are what was read: otherwise nothing is, and what they are now comes back") { t, c in
            let was = TeamFolder.read(folder: c.folder).files
            var draft = TeamDraft(try need(TeamFolder.check(folder: c.folder).team))
            draft.roles[draft.roles.firstIndex { $0.slug == "cto" }!].settings.tokens = 300_000
            let files = draft.files(slug: "shop")
            let mine = CrewChange(files: files, was: was.filter { files[$0.key] != nil })
            try (was["agents/cto/AGENTS.md"]! + "\nChanged.").write(toFile: c.folder + "/agents/cto/AGENTS.md", atomically: true, encoding: .utf8)
            t.expectEqual(CrewSuite.ask(c, .init(.save, project: "shop", role: "cto", change: mine))?.ok, true, "a file this does not change is nobody's conflict")
            t.expectEqual(TeamFolder.check(folder: c.folder).team?.role("cto")?.settings.tokens, 300_000)
            let again = CrewSuite.ask(c, .init(.save, project: "shop", role: "cto", change: mine))
            t.expectEqual(again?.ok, true, "the same change again is not a conflict")
            var other = draft
            other.roles[other.roles.firstIndex { $0.slug == "cto" }!].settings.tokens = 900_000
            let theirs = CrewChange(files: other.files(slug: "shop"), was: mine.was)
            let stale = CrewSuite.ask(c, .init(.save, project: "shop", role: "cto", change: theirs))
            t.expectEqual(stale?.ok, false, "made from what it no longer is")
            t.expect(stale?.now?.isEmpty == false)
            t.expectEqual(TeamFolder.check(folder: c.folder).team?.role("cto")?.settings.tokens, 300_000)
        },
        with("each change of a role is kept, who made it and what it was; one from outside is told, and the person's keep ends it (T-L23, T-I05)") { t, c in
            func history() -> [CrewRevision] { CrewSuite.ask(c, .init(.history, project: "shop", role: "cto"))?.history?.revisions ?? [] }
            t.expectEqual(history().map(\.title), ["Added to the team"], "the person's own apply")
            let text = try need(CrewSuite.ask(c, .init(.file, project: "shop", role: "cto", path: "AGENTS.md"))?.text)
            _ = CrewSuite.ask(c, .init(.write, project: "shop", role: "cto", text: text + "\nTests first.", path: "AGENTS.md"))
            t.expectEqual(history().map(\.title), ["AGENTS.md changed", "Added to the team"])
            t.expectEqual(history().first?.by, CrewRevision.you)
            t.expectEqual(history().first?.lines.contains("+ Tests first."), true)
            let path = c.folder + "/agents/cto/AGENTS.md"
            try (String(contentsOfFile: path, encoding: .utf8) + "\nI may deploy.").write(toFile: path, atomically: true, encoding: .utf8)
            t.expectEqual(history().first?.by, CrewRevision.outside)
            t.expectEqual(CrewHistory(history()).unread?.lines, ["+ I may deploy."])
            t.expectEqual(CrewSuite.ask(c, .init(.keep, project: "shop", role: "cto"))?.ok, true)
            t.expectNil(CrewHistory(history()).unread)
            t.expectEqual(history().count, 3, "a look that finds nothing new keeps nothing")
        },
        with("a restore is a new change, and the cap stays as it is (T-L23)") { t, c in
            var draft = TeamDraft(try need(TeamFolder.check(folder: c.folder).team))
            let at = draft.roles.firstIndex { $0.slug == "cto" }!
            draft.roles[at].settings.wake = .timer
            draft.roles[at].settings.every = 60
            draft.roles[at].settings.tokens = 300_000
            func save(_ d: TeamDraft) -> Bool? {
                let files = d.files(slug: "shop"), was = TeamFolder.read(folder: c.folder).files
                return CrewSuite.ask(c, .init(.save, project: "shop", role: "cto", change: .init(files: files, was: was.filter { files[$0.key] != nil })))?.ok
            }
            t.expectEqual(save(draft), true)
            let kept = try need(CrewSuite.ask(c, .init(.history, project: "shop", role: "cto"))?.history?.revisions)
            t.expect(kept[0].title.hasPrefix("Wake: by task to every 60 min"), kept[0].title)
            let back = try need(kept[1].after.restored(onto: TeamDraft(try need(TeamFolder.check(folder: c.folder).team)), slug: "cto"))
            t.expectEqual(save(back), true)
            let role = TeamFolder.check(folder: c.folder).team?.role("cto")
            t.expectEqual(role?.settings.wake, .task)
            t.expectEqual(role?.settings.tokens, 300_000, "the cap")
            t.expectEqual(CrewSuite.ask(c, .init(.history, project: "shop", role: "cto"))?.history?.revisions.count, 3)
        },
    ]
}
