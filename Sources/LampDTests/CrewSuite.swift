import Foundation
@testable import LampBoardCore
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
        lines(c, line, environment: environment, until: { $0.contains { $0.crew != nil } }, within: within).compactMap(\.crew)
    }

    static func lines(_ c: CostCircuit, _ line: String, environment: [String: String] = [:], until enough: ([NodeToMac]) -> Bool, within: Double = 25) -> [NodeToMac] {
        signal(SIGPIPE, SIG_IGN)
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: c.binary)
        process.arguments = ["mac-link"]
        process.environment = ["HOME": c.home, "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin", "LAMPD_CLAUDE_ENGINE": "cli", "LAMPD_SYSTEMD_RUN": c.home + "/bin/systemd-run",
                               "LAMPD_SYSTEMCTL": c.home + "/bin/systemctl", "TZ": "UTC"].merging(environment) { _, new in new }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let reader = LineReader(output.fileHandleForReading)
        try? input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
        _ = c.until(within) { enough(reader.answers) || !process.isRunning }
        try? input.fileHandleForWriting.close()
        process.terminate()
        process.waitUntilExit()
        return reader.answers
    }

    final class LineReader: @unchecked Sendable {
        private let lock = NSLock()
        private var rest = Data(), found: [NodeToMac] = []
        var answers: [NodeToMac] { lock.withLock { found } }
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
                            if let said = MacNodeLink.decode(NodeToMac.self, line) { found.append(said) }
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

    /// The binary with something on its standard input.
    static func fed(_ c: CostCircuit, _ args: [String], _ data: Data) throws -> (code: Int32, out: String, err: String) {
        let file = c.home + "/fed-\(UUID().uuidString)"
        try data.write(to: URL(fileURLWithPath: file))
        let process = Process(), out = Pipe(), err = Pipe()
        process.executableURL = URL(fileURLWithPath: c.binary)
        process.arguments = args
        process.environment = ["HOME": c.home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin", "TZ": "UTC"]
        process.standardInput = FileHandle(forReadingAtPath: file)
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let said = out.fileHandleForReading.readDataToEndOfFile(), wrong = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: said, as: UTF8.self), String(decoding: wrong, as: UTF8.self))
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
                .init(.give, project: "shop", role: "ceo", text: "Do it"), .init(.may, project: "shop", role: "ceo", text: "propose", on: false), .init(.test, project: "shop", role: "ceo"),
                .init(.engine, project: "shop", role: "ceo", text: "cli"), .init(.model, project: "shop", role: "ceo", text: "claude-haiku-4-5"), .init(.effort, project: "shop", role: "ceo", text: "high"),
                .init(.clear, project: "shop", role: "ceo"), .init(.login, project: "shop", text: "start"),
                .init(.write, project: "shop", role: "ceo", text: "Mine", path: "notes.md"), .init(.restore, project: "shop", role: "ceo", seq: 1),
                .init(.duplicate, project: "shop", role: "ceo"), .init(.purge, project: "shop", role: "ceo"), .init(.revise, project: "shop", role: "ceo", text: "Less"),
                .init(.draftNew, project: "shop", text: "Returns", draft: "d1"), .init(.draftSet, project: "shop", text: "{}", draft: "d1"), .init(.draftTest, project: "shop", draft: "d1"),
                .init(.draftFinish, project: "shop", draft: "d1"), .init(.draftDrop, project: "shop", draft: "d1"),
                .init(.remove, project: "shop", role: "ceo", path: "notes.md"), .init(.save, project: "shop", change: .init(files: ["agents/ceo/AGENTS.md": "x"], was: [:])),
                .init(.roles, project: "shop", on: true), .init(.clock, project: "shop", role: "ceo", text: CrewClock.Setting(every: 1).text),
                .init(.watchdog, project: "shop", role: "ceo", path: "w1", on: true), .init(.setupLet, project: "shop", on: true),
            ]
            t.expectEqual(Set(acts.map(\.verb)), Set(CrewAsk.Verb.allCases.filter { !$0.isRead }), "every act there is")
            let files = TeamFolder.read(folder: c.folder).files
            for act in acts {
                t.expectNil(CrewSuite.ask(c, act, environment: agent), "\(act.verb.rawValue): the link itself is the person's")
                // And past the link: the desk reads who runs it.
                let answer = CrewDesk(paths: c.paths, environment: ["HOME": c.home], caller: .agent("a run")).answer(act)
                t.expectEqual(answer.ok, false, act.verb.rawValue)
                t.expect(answer.words?.contains("only the person may") == true, "\(act.verb.rawValue): \(answer.words ?? "")")
            }
            t.expectEqual(c.run("work")?.state, .running)
            t.expectNil(c.run("work")?.stopRequestedAt)
            t.expectNil(standing(c, "cto"))
            t.expectEqual(TeamFolder.read(folder: c.folder).files, files)
            t.expectEqual(CrewDesk(paths: c.paths, environment: ["HOME": c.home], caller: .agent("a run")).answer(CrewAsk(.team, project: "shop")).ok, true)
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
        with("a role is set up on its machine as it is written, tested without being saved, and enters only tested (T-L26, T-L13, T-H02)") { t, c in
            let before = TeamFolder.read(folder: c.folder).files
            t.expectEqual(CrewSuite.ask(c, .init(.draftNew, project: "shop", text: "Returns", draft: "d1"))?.ok, true)
            func draft() -> CrewDraft? { CrewSuite.ask(c, CrewAsk(.team, project: "shop"))?.team?.drafts.first }
            t.expectEqual(draft()?.text("name"), "Returns")
            let words = #"{"agent":"claude","reportsTo":"cto","tokens":300000,"instructions":"You take returns."}"#
            t.expectEqual(CrewSuite.ask(c, .init(.draftSet, project: "shop", text: words, expect: "1", draft: "d1"))?.ok, true)
            t.expectEqual(draft()?.revision, 2)
            t.expectEqual(CrewSuite.ask(c, .init(.draftSet, project: "shop", text: words, expect: "1", draft: "d1"))?.ok, false, "from an older writing of it")
            t.expectEqual(CrewSuite.ask(c, .init(.draftTest, project: "other", draft: "d1"))?.ok, false, "another project's")
            // This claude says no hello.
            c.claude("echo nothing")
            let test = CrewSuite.ask(c, .init(.draftTest, project: "shop", draft: "d1"), within: 60)
            t.expectEqual(test?.test?.agent, "claude", test?.words ?? "")
            t.expectEqual(TeamFolder.read(folder: c.folder).files, before, "nothing of it is saved by testing it")
            t.expectNil(standing(c, "returns"))
            let finished = CrewSuite.ask(c, .init(.draftFinish, project: "shop", draft: "d1"), within: 60)
            t.expect(finished != nil, "answered")
            t.expect(standing(c, "returns")?.state != .ready, "never ready without its test: \(String(describing: standing(c, "returns")?.state))")
            t.expectNil(draft()?.id, "no more being set up")
        },
        with("a draft thrown away is nobody's, and the same one again is the same") { t, c in
            _ = CrewSuite.ask(c, .init(.draftNew, project: "shop", text: "Returns", draft: "d1"))
            t.expectEqual(CrewSuite.ask(c, .init(.draftDrop, project: "shop", draft: "d1"))?.ok, true)
            t.expectEqual(CrewSuite.ask(c, CrewAsk(.team, project: "shop"))?.team?.drafts.count, 0)
            t.expectEqual(CrewSuite.ask(c, .init(.draftNew, project: "shop", text: "Returns", draft: "d1"))?.ok, true, "Undo")
            t.expectEqual(CrewSuite.ask(c, CrewAsk(.team, project: "shop"))?.team?.drafts.first?.id, "d1")
        },
        with("what a role may do, off and on, is the engine's own word of it (T-H12, T-C09)") { t, c in
            t.expectEqual(page(c, "cto")?.may["propose"], true)
            t.expectEqual(CrewSuite.ask(c, .init(.may, project: "shop", role: "cto", text: "propose", on: false))?.ok, true)
            t.expectEqual(CrewSuite.ask(c, .init(.may, project: "shop", role: "cto", text: "assign", on: false))?.ok, true)
            t.expectEqual(CrewSuite.ask(c, .init(.may, project: "shop", role: "cto", text: RoleInteraction.commentOnOthers.rawValue, on: false))?.ok, true)
            let may = page(c, "cto")?.may
            t.expectEqual([may?["propose"], may?["assign"], may?[RoleInteraction.commentOnOthers.rawValue]], [false, false, false])
            t.expectNotNil(RoleMay.refusal(paths: c.paths, project: "shop", role: "cto"))
            t.expectEqual(CrewSuite.ask(c, .init(.may, project: "shop", role: "cto", text: "anything", on: false))?.ok, false)
        },
        with("settings not saved are tested as they would run; under STOP nothing is started (T-L13)") { t, c in
            let before = TeamFolder.read(folder: c.folder).files
            let test = CrewSuite.ask(c, .init(.test, project: "shop", role: "cto", text: #"{"agent":"claude"}"#), within: 60)
            t.expectEqual(test?.test?.agent, "claude", test?.words ?? "")
            t.expectEqual(CrewSuite.ask(c, .init(.test, project: "shop", role: "cto", text: #"{"token":"x"}"#))?.ok, false)
            t.expectEqual(TeamFolder.read(folder: c.folder).files, before)
            try RegistroSwitches(paths: c.paths).setStopped(project: "shop", true)
            t.expectNil(CrewSuite.ask(c, .init(.test, project: "shop", role: "cto", text: #"{"agent":"claude"}"#))?.test)
        },
        with("a copy of a role is set up, not made; one that left is removed for good only when it cost nothing (T-L29, T-L19)") { t, c in
            t.expectEqual(CrewSuite.ask(c, .init(.duplicate, project: "shop", role: "cfo"))?.ok, true)
            t.expectEqual(CrewSuite.ask(c, CrewAsk(.team, project: "shop"))?.team?.drafts.first?.text("name"), "CFO Copy")
            t.expectEqual(CrewSuite.ask(c, .init(.purge, project: "shop", role: "cfo"))?.ok, false, "it is in the team")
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
            // G1: a role of a team lampd runs keeps it, held, until its team's roles start.
            let kept = CrewSuite.ask(c, .init(.give, project: "shop", role: "cto", text: "Anything"))
            t.expect(kept?.ok == true && (kept?.words ?? "").contains("«Roles start by themselves»"), kept?.words ?? "")
            t.expectEqual(page(c, "cto")?.messages.count, 1, "kept for when roles start")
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
        with("a role's files are read and written; somebody's since is not written over; a path out of its folder is refused (T-I02)") { t, c in
            t.expectEqual(CrewSuite.ask(c, .init(.files, project: "shop", role: "cto"))?.files?.map(\.path), ["AGENTS.md"])
            let read = CrewSuite.ask(c, .init(.file, project: "shop", role: "cto", path: "AGENTS.md"))
            let text = try need(read?.text), token = try need(read?.token)
            let path = c.folder + "/agents/cto/AGENTS.md"
            t.expectEqual(CrewSuite.ask(c, .init(.write, project: "shop", role: "cto", text: text + "\nMine.", path: "AGENTS.md"))?.ok, false, "not written over unread")
            try (text + "\nSomebody else's.").write(toFile: path, atomically: true, encoding: .utf8)
            let stale = CrewSuite.ask(c, .init(.write, project: "shop", role: "cto", text: text + "\nMine.", path: "AGENTS.md", expect: token))
            t.expectEqual(stale?.ok, false)
            t.expectEqual(stale?.stale, true, stale?.words ?? "")
            t.expect(try String(contentsOfFile: path, encoding: .utf8).hasSuffix("Somebody else's."))
            let again = try need(CrewSuite.ask(c, .init(.file, project: "shop", role: "cto", path: "AGENTS.md")))
            let fresh = CrewSuite.ask(c, .init(.write, project: "shop", role: "cto", text: text + "\nMine.", path: "AGENTS.md", expect: again.token))
            t.expectEqual(fresh?.ok, true, fresh?.words ?? "")
            t.expectNil(CrewSuite.ask(c, .init(.file, project: "shop", role: "cto", path: "../ceo/AGENTS.md"), within: 2)?.text)
        },
        with("the settings are written only while they are what was read: the second of two is refused, said, and nothing of it written (T-L21)") { t, c in
            let was = TeamFolder.read(folder: c.folder).files
            func change(_ tokens: Int) throws -> CrewChange {
                var draft = TeamDraft(try need(TeamFolder.check(folder: c.folder).team))
                draft.roles[draft.roles.firstIndex { $0.slug == "cto" }!].settings.tokens = tokens
                return CrewChange(files: draft.files(slug: "shop"), was: was)
            }
            let first = try change(300_000), second = try change(900_000)
            t.expectEqual(CrewSuite.ask(c, .init(.save, project: "shop", role: "cto", change: first))?.ok, true)
            t.expectEqual(TeamFolder.check(folder: c.folder).team?.role("cto")?.settings.tokens, 300_000)
            let stale = CrewSuite.ask(c, .init(.save, project: "shop", role: "cto", change: second))
            t.expectEqual(stale?.ok, false)
            t.expectEqual(stale?.stale, true, stale?.words ?? "")
            t.expect(stale?.words?.contains("changed since you read it") == true, stale?.words ?? "")
            t.expectEqual(TeamFolder.check(folder: c.folder).team?.role("cto")?.settings.tokens, 300_000)
            // A file this does not change is nobody's conflict.
            let path = c.folder + "/agents/cfo/AGENTS.md"
            try (was["agents/cfo/AGENTS.md"]! + "\nChanged.").write(toFile: path, atomically: true, encoding: .utf8)
            let now = TeamFolder.read(folder: c.folder).files
            var draft = TeamDraft(try need(TeamFolder.check(folder: c.folder).team))
            draft.roles[draft.roles.firstIndex { $0.slug == "cto" }!].settings.tokens = 500_000
            var stillRead = now
            stillRead["agents/cfo/AGENTS.md"] = was["agents/cfo/AGENTS.md"]
            var mine = draft.files(slug: "shop")
            mine["agents/cfo/AGENTS.md"] = was["agents/cfo/AGENTS.md"]
            t.expectEqual(CrewSuite.ask(c, .init(.save, project: "shop", role: "cto", change: .init(files: mine, was: stillRead)))?.ok, true)
            t.expect(try String(contentsOfFile: path, encoding: .utf8).hasSuffix("Changed."), "and is not written over")
        },
        with("the Mac's own words to «lampd team apply» say what they were made from: the second of two is refused (T-L21, the Mac against the node)") { t, c in
            let was = TeamFolder.read(folder: c.folder).files
            func mac(_ tokens: Int) throws -> (code: Int32, out: String, err: String) {
                var draft = TeamDraft(try need(TeamFolder.check(folder: c.folder).team))
                draft.roles[draft.roles.firstIndex { $0.slug == "cto" }!].settings.tokens = tokens
                let wire = TeamApplyWire(files: draft.files(slug: "shop"), remove: [], directorSession: nil, base: was)
                return try fed(c, ["team", "apply", "--folder", c.folder, "--files", "-"], JSONEncoder().encode(wire))
            }
            t.expectEqual(try mac(300_000).code, 0)
            let second = try mac(900_000)
            t.expectEqual(second.code, 3, second.out + second.err)
            t.expect((second.out + second.err).contains("changed since you read it"), second.out + second.err)
            t.expectEqual(TeamFolder.check(folder: c.folder).team?.role("cto")?.settings.tokens, 300_000)
            t.expectEqual(TeamFolder.applied("\(second.out)\nexit 3").passed, false, "and the Mac reads it as refused")
        },
        // T-H01, T-H02: the very line the Hub's «Add it to the team» and «No» send, down the real binary.
        with("a proposed role: the Mac's «Add it to the team» line adds it on the machine, «No» adds nothing (T-H01, T-H02)") { t, c in
            func propose(_ slug: String) throws -> String {
                let json = RoleHireSuite.payload.replacingOccurrences(of: "growth", with: slug)
                let said = RegistroCommand.voce(["new", "--kind", "role_proposal", "--project", "shop", "--role", "cto", "--title", "Add a role", "--proposal", json],
                                                now: Date(), teams: TeamsConfig.load(c.paths.teamsFile), state: RegistroStore(paths: c.paths).state())
                guard case .wrote(let events, let echo) = said else { throw TeamDesk.Refusal("not proposed: \(said)") }
                try RegistroStore(paths: c.paths).append(events)
                // The echo names whom it went to after the id.
                return String(RegistroCommand.storedId(events, echo: echo, in: RegistroStore(paths: c.paths).state()).split(separator: " ").first ?? "")
            }
            // The link stays open until what the press does is seen, as the Mac's does.
            func press(_ item: String, _ option: String, until done: @escaping () -> Bool) -> [NodeToMac] {
                let line = MacNodeLink.encode(MacToNode(item: RegistroAction(item: item, verb: .answer, option: option), at: Date())) ?? ""
                return CrewSuite.lines(c, line, until: { _ in done() }, within: 30)
            }
            let yes = try propose("growth"), no = try propose("returns")
            let said = press(yes, RoleProposal.add) { TeamFolder.check(folder: c.folder).team?.role("growth") != nil }
            t.expect(TeamFolder.check(folder: c.folder).team?.role("growth") != nil, "growth is in the team's files: \(said.compactMap(\.refused)) \(RegistroStore(paths: c.paths).state()[yes].map { "\($0.isOpen) \($0.thread.map(\.message.text))" } ?? "no item")")
            let saidNo = press(no, RoleProposal.notNow) { RegistroStore(paths: c.paths).state()[no]?.isOpen == false }
            t.expect(RegistroStore(paths: c.paths).state()[no]?.isOpen == false, "the no closes it: \(saidNo.compactMap(\.refused))")
            t.expectNil(TeamFolder.check(folder: c.folder).team?.role("returns"), "and adds nothing")
        },
        with("each change of a role is kept, who made it and what it was; one on the disk is told; a restore is a new change and loses no file (T-L23)") { t, c in
            func history() -> [CrewRevision] { CrewSuite.ask(c, .init(.history, project: "shop", role: "cto"))?.history ?? [] }
            let before = history().count
            func token() -> String? { CrewSuite.ask(c, .init(.file, project: "shop", role: "cto", path: "AGENTS.md"))?.token }
            let text = try need(CrewSuite.ask(c, .init(.file, project: "shop", role: "cto", path: "AGENTS.md"))?.text)
            t.expectEqual(CrewSuite.ask(c, .init(.write, project: "shop", role: "cto", text: text + "\nTests first.", path: "AGENTS.md", expect: token()))?.ok, true)
            t.expectEqual(history().count, before + 1)
            t.expectEqual(history().first?.by, "person")
            t.expectEqual(history().first?.lines.contains("+ Tests first."), true, "\(history().first?.lines ?? [])")
            t.expectEqual(history().first?.paths, ["agents/cto/AGENTS.md"], "the role's own file, and no other")
            t.expectEqual(history().first?.restores(project: "shop", role: "cto").map(\.path), ["agents/cto/AGENTS.md"])
            let path = c.folder + "/agents/cto/AGENTS.md"
            try (String(contentsOfFile: path, encoding: .utf8) + "\nI may deploy.").write(toFile: path, atomically: true, encoding: .utf8)
            _ = c.lampd(["round"])
            t.expectEqual(history().first?.lines, ["+ I may deploy."], "\(history().map(\.summary))")
            t.expect(history().first?.by != "person")
            // Back to the person's own change: a new change, by the person; a file that is no text stays.
            let seq = try need(history().dropFirst().first?.seq)
            let logo = c.folder + "/agents/cto/logo.png"
            try Data([0, 1, 2, 255]).write(to: URL(fileURLWithPath: logo))
            _ = c.lampd(["round"])
            let count = history().count
            let withLogo = try need(history().first?.seq)
            let one = CrewSuite.ask(c, .init(.restore, project: "shop", role: "cto", path: "agents/cto/AGENTS.md", seq: seq))
            t.expectEqual(one?.ok, true, one?.words ?? "")
            let now = try String(contentsOfFile: path, encoding: .utf8)
            t.expect(!now.contains("deploy") && now.contains("Tests first."), now)
            t.expectEqual(history().count, count + 1)
            t.expectEqual(history().first?.by, "person")
            t.expectEqual(FileManager.default.contents(atPath: logo), Data([0, 1, 2, 255]), "kept")
            // The whole team as it was then has no picture; what it took away is kept, and comes back whole.
            t.expectEqual(CrewSuite.ask(c, .init(.restore, project: "shop", role: "cto", seq: seq))?.ok, true)
            t.expect(!FileManager.default.fileExists(atPath: logo), "as it was then")
            let back = CrewSuite.ask(c, .init(.restore, project: "shop", role: "cto", seq: withLogo))
            t.expectEqual(back?.ok, true, back?.words ?? "")
            t.expectEqual(FileManager.default.contents(atPath: logo), Data([0, 1, 2, 255]), "the same bytes")
        },
    ]
}
