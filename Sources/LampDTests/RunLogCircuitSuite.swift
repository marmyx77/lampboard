import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The whole circuit of a run's log with the binary itself: `lampd task start`, a
/// unit, a `claude` that is a script, and what `lampd task live`, `lampd task log`,
/// `lampd task quiet` and the `v1` channel say while it goes and after. No agent.
enum RunLogCircuitSuite {

    typealias Machine = RunCircuitSuite.Machine

    static func machine(_ t: Assertions, _ body: (Machine) -> Void) {
        guard let m = RunCircuitSuite.machine(t) else { return }
        defer {
            for (_, run) in TaskLedger(paths: m.paths).snapshot().runs { for r in run where r.phase.isLive { stop(m, r.task) } }
            try? FileManager.default.removeItem(atPath: m.home)
        }
        body(m)
    }

    /// Whatever of a run is left, ended.
    static func stop(_ m: Machine, _ id: String) {
        guard let store = try? Store.open(m.paths), let run = try? store.read({ try $0.get(Engine.Run.self, "\(id)#1") }), let group = run.pgid else { return }
        kill(-pid_t(group), SIGCONT)
        kill(-pid_t(group), SIGKILL)
    }

    static func payload(_ m: Machine, _ words: [String] = ["task", "live", "--json"]) -> RunsPayload? {
        try? V1Codec.decoder().decode(RunsPayload.self, from: Data(m.call(words).out.utf8))
    }

    static func page(_ m: Machine, _ id: String, _ more: [String] = []) -> RunLogPage? {
        try? V1Codec.decoder().decode(RunLogPage.self, from: Data(m.call(["task", "log", "--id", id, "--json"] + more).out.utf8))
    }

    static func tool(_ name: String, _ input: String) -> String {
        FakeClaude.say(#"{"type":"assistant","session_id":"\#(FakeClaude.session)","message":{"id":"m-\#(input)","content":[{"type":"tool_use","id":"t","name":"\#(name)","input":{"file_path":"\#(input)","content":"never shown"}}],"usage":{"input_tokens":1,"output_tokens":1}}}"#)
    }

    /// One `v1` connection to the machine's `lampd`, through `v1-stdio`.
    final class Channel {
        let process = Process()
        private let input = Pipe(), output = Pipe()
        private var reader = V1FrameReader()
        private var next = 1

        init(_ m: Machine, role: String = "read") {
            process.executableURL = URL(fileURLWithPath: m.lampd)
            process.arguments = ["v1-stdio", "--device", "phone", "--role", role]
            process.environment = m.environment
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try? process.run()
            _ = ask(.hello(protocol: V1Protocol.version, client: "test"))
        }

        deinit { if process.isRunning { process.terminate() } }

        func ask(_ request: V1Request, pace: useconds_t = 0, piece: Int = 1 << 16, within: TimeInterval = 20) -> V1Reply? {
            let id = next
            next += 1
            guard let json = try? V1Codec.encode(V1ClientMessage(id: id, request)) else { return nil }
            try? input.fileHandleForWriting.write(contentsOf: Data(V1Frame.encode(json)))
            let end = Date().addingTimeInterval(within)
            while Date() < end {
                if let frame = try? reader.next() {
                    if let message = try? V1Codec.decodeReply(frame), message.re == id { return message.reply }
                    continue
                }
                var bytes = [UInt8](repeating: 0, count: piece)
                let count = read(output.fileHandleForReading.fileDescriptor, &bytes, piece)
                if count <= 0 { return nil }
                reader.push(Array(bytes.prefix(count)))
                if pace > 0 { usleep(pace) }
            }
            return nil
        }
    }

    static let suite = TestSuite("lampd: a run followed", [

        TestCase("E-Q18 — a run that edits three files: each is named within five seconds of it, and nothing of it is kept after") { t in
            machine(t) { m in
                let script = [FakeClaude.say(FakeClaude.opening()), "sleep 1.2", tool("Edit", "src/a.swift"), "sleep 1.5", tool("Edit", "src/b.swift"), "sleep 1.5",
                              tool("Write", "src/c.swift"), FakeClaude.say(FakeClaude.assistant("Three files are changed.", id: "last")), "sleep 1.5",
                              FakeClaude.say(FakeClaude.result("All done."))]
                t.expectEqual(m.start("t1", script.joined(separator: "\n")).code, 0)
                var seen: [String] = [], states = Set<String>()
                let end = Date().addingTimeInterval(30)
                while m.run("t1")?.phase.isLive == true, Date() < end {
                    if let row = payload(m)?.runs.first {
                        states.insert("\(row.state) \(row.live?.phase.rawValue ?? "-")")
                        t.expectEqual(row.run, "t1#1")
                        t.expectNil(row.finalText, "never of one that goes")
                        for word in [row.live?.tool, row.live?.words] { if let word, !seen.contains(word) { seen.append(word) } }
                    }
                    usleep(50_000)
                }
                t.expectEqual(seen.filter { $0.contains("src/") }, ["Edit src/a.swift", "Edit src/b.swift", "Write src/c.swift"])
                t.expect(seen.contains("Three files are changed."), "its last words: \(seen)")
                // The phone's road to the same, with the read key and no service.
                let channel = Channel(m)
                guard case .runs(let over)? = channel.ask(.runs(RunsQuery(run: "t1#1"))) else { t.fail("no run over v1"); return }
                t.expectEqual(over.runs.map(\.finalText), ["All done."])
                guard case .runs(let none)? = channel.ask(.runs(RunsQuery())) else { t.fail("no runs over v1"); return }
                t.expectEqual(none.runs.count, 0)
                guard case .error(let nope)? = channel.ask(.runs(RunsQuery(run: "nope#1"))) else { t.fail("a run that is not there"); return }
                t.expectEqual(nope.code, .notFound)
                guard case .error(let bad)? = channel.ask(.runs(RunsQuery(run: "../t1#1"))) else { t.fail("a run that is a path"); return }
                t.expectEqual(bad.code, .badRequest)
                t.expect(states.contains("running preparing"), "before it says anything: \(states)")
                t.expect(states.contains("running running"), "\(states)")
                t.expectEqual(m.finished("t1")?.outcome, .pass)
                t.expectEqual(payload(m)?.runs.count, 0)
                t.expectEqual((try? FileManager.default.contentsOfDirectory(atPath: m.paths.stateDirectory + "/task-live"))?.count, 0, "idle is content-free")
                let row = payload(m, ["task", "live", "--id", "t1", "--run", "1", "--json"])?.runs.first
                t.expectEqual(row?.finalText, "All done.", "heartbeat-run-status-payload.test.ts:27")
                t.expectNil(row?.live)
                t.expectEqual(row?.state, "succeeded")
            }
        },

        TestCase("E-E19 — its log while it goes and after: the file, its row with bytes and hash, its event, and the same words by every road") { t in
            machine(t) { m in
                let script = [FakeClaude.say(FakeClaude.opening()), tool("Read", "notes.md"), "echo 'a warning' >&2", "sleep 2",
                              FakeClaude.say(FakeClaude.assistant("Read them.")), FakeClaude.say(FakeClaude.result("Done."))]
                t.expectEqual(m.start("t1", script.joined(separator: "\n")).code, 0)
                t.expect(RunLogWriterSuite.until(8) { page(m, "t1")?.entries.contains { $0.kind == .stderr } == true }, "read while it goes")
                t.expectEqual(page(m, "t1")?.state, .live)
                t.expectEqual(m.finished("t1")?.outcome, .pass)
                let log = page(m, "t1")
                t.expectEqual(log?.state, .complete)
                t.expectEqual(log?.entries.map(\.kind).sorted { $0.rawValue < $1.rawValue }, [.note, .result, .say, .start, .stderr, .tool])
                t.expectEqual(log?.gaps, [])
                t.expectEqual(log?.tries.map(\.run), ["t1#1"])
                t.expectEqual(page(m, "t1", ["--show", "tools"])?.entries.map(\.text), ["notes.md"])
                t.expectEqual(page(m, "t1", ["--show", "errors"])?.entries.map(\.text), ["a warning"])
                t.expectEqual(page(m, "t1", ["--find", "read them"])?.entries.map(\.kind), [.say])
                let file = m.paths.stateDirectory + "/task-logs/t1-1.ndjson"
                let store = try? Store.open(m.paths)
                let row = try? store?.read { try $0.get(Engine.RunLog.self, key: [.text("t1#1"), .int(1)]) }
                t.expectEqual(row?.path, "task-logs/t1-1.ndjson")
                t.expectEqual(row?.bytes, FileManager.default.contents(atPath: file)?.count)
                t.expectEqual(row?.sha256, RunLogHash.file(file))
                t.expectEqual(row?.records, RunLogWriterSuite.records(file, t).count)
                t.expectNotNil(row?.finalizedAt)
                let events = (try? store?.read { try $0.all(Engine.RunEvent.self, where: "run = ?", [.text("t1#1")], order: "seq") }) ?? []
                t.expectEqual(events.filter { $0.kind == "run.log" }.count, 1)
                t.expectEqual(events.map(\.seq), Array(1...max(1, events.count)), "its events have no hole")
                // Over v1, with the service stopped and the read key alone.
                let channel = Channel(m)
                guard case .runLog(let over)? = channel.ask(.runLog(RunLogQuery(run: "t1#1"))) else { t.fail("no page over v1"); return }
                t.expectEqual(over.entries, log?.entries)
                guard case .error(let refused)? = channel.ask(.runQuiet(RunQuiet(run: "t1#1", decision: .goOn))) else { t.fail("the read key said of a run"); return }
                t.expectEqual(refused.code, .forbidden)
                guard case .error(let unknown)? = channel.ask(.runLog(RunLogQuery(run: "nope#1"))) else { t.fail("a run that is not there"); return }
                t.expectEqual(unknown.code, .notFound)
                let raw = m.call(["task", "log", "--id", "t1", "--raw"]).out
                t.expectEqual(Data(raw.utf8), FileManager.default.contents(atPath: file))
                let text = m.call(["task", "log", "--id", "t1"]).out
                t.expect(text.contains("> Read notes.md") && text.contains("! a warning") && text.contains("  Done."), text)
            }
        },

        TestCase("E-E18, E-E17 — who runs it is on its row from the start; a claude that is not there says what, where and on which PATH, and that nothing began") { t in
            machine(t) { m in
                t.expectEqual(m.start("t1", FakeClaude.say(FakeClaude.opening()) + "\necho $$ > '\(m.home)/pid'\nsleep 2\n" + FakeClaude.say(FakeClaude.assistant("x")) + "\n"
                                      + FakeClaude.say(FakeClaude.result("Done."))).code, 0)
                let pid = FakeClaude.pid(m.home + "/pid")
                func row() -> Engine.Run? { (try? Store.open(m.paths)).flatMap { store in try? store.read { try $0.get(Engine.Run.self, "t1#1") } } ?? nil }
                t.expect(RunLogWriterSuite.until(5) { row()?.pid != nil }, "recorded while it goes")
                let there = row()
                t.expectEqual(there?.pid, pid.map(Int.init))
                t.expectEqual(there?.pgid, pid.map(Int.init), "at the head of its own group")
                t.expectEqual(there?.processStart, pid.map { RunIdentity.of($0).column } ?? nil)
                let who = there.flatMap { RunIdentity($0) }
                t.expectEqual(who?.verdict(), .alive)
                t.expectEqual(m.finished("t1")?.outcome, .pass)
                t.expectEqual(who?.verdict(), .dead)
                t.expectEqual(row()?.workStarted, true)
                t.expectNotNil(row()?.lastOutputAt)
                // Gone between the start and the unit's own look.
                try? FileManager.default.removeItem(atPath: m.home + "/bin/claude")
                _ = FileManager.default.createFile(atPath: m.home + "/bin/claude", contents: Data("#!/no/such/interpreter\n".utf8), attributes: [.posixPermissions: 0o755])
                let spec = TaskSpec(id: "t2", adapter: .claude, folder: m.home + "/work", instructions: "x")
                _ = FileManager.default.createFile(atPath: m.home + "/t2.json", contents: try? TaskContract.encoder.encode(spec))
                t.expectEqual(m.call(["task", "start", "--spec", m.home + "/t2.json"]).code, 0)
                let end = m.finished("t2")
                t.expectEqual(end?.failure?.code, .couldNotStart)
                // The PATH is said, and holds the run's folder: lampd named `lampd` puts its own folder first.
                for word in [m.home + "/bin/claude", "No such file", m.home + "/work", "PATH ", m.home + "/bin:"] {
                    t.expect(end?.failure?.detail.contains(word) == true, "\(word): \(end?.failure?.detail ?? "")")
                }
                let second = (try? Store.open(m.paths)).flatMap { store in try? store.read { try $0.get(Engine.Run.self, "t2#1") } } ?? nil
                t.expectEqual(second?.workStarted, false, "proof that nothing began")
                t.expectNil(second?.pid)
                t.expectEqual(page(m, "t2")?.state, .complete, "a log of nothing, closed")
            }
        },

        TestCase("E-M1, E-M2 — a process stopped is quiet from its last word, by the machine's clock; what the person says holds for that run and no other") { t in
            machine(t) { m in
                let script = FakeClaude.say(FakeClaude.opening()) + "\necho $$ > '\(m.home)/$N.pid'\nwhile :; do printf 'x'; sleep 0.1; done"
                for id in ["t1", "t2"] {
                    t.expectEqual(m.start(id, script.replacingOccurrences(of: "$N", with: id)).code, 0)
                    t.expect(RunLogWriterSuite.until(5) { FakeClaude.pid(m.home + "/\(id).pid") != nil }, id)
                }
                t.expect(RunLogWriterSuite.until(5) { payload(m)?.runs.filter { ($0.quiet.lastOutputAt ?? .distantPast) > Date().addingTimeInterval(-2) }.count == 2 }, "both write")
                guard let pid = FakeClaude.pid(m.home + "/t1.pid") else { t.fail("no process"); return }
                kill(-pid, SIGSTOP)
                let stopped = Date()
                usleep(3_500_000)
                let board = RunBoard(paths: m.paths)
                func row(_ id: String, _ after: TimeInterval) -> RunRow? { (try? board.payload(RunsQuery(run: "\(id)#1"), now: stopped + after).get())?.runs.first }
                let last = row("t1", 0)?.quiet.lastOutputAt ?? .distantPast
                t.expect(abs(last.timeIntervalSince(stopped)) < 1.5, "the last letter it wrote, with no line ended: \(last.timeIntervalSince(stopped)) s from the stop")
                t.expect((row("t2", 0)?.quiet.lastOutputAt ?? .distantPast).timeIntervalSince(stopped) > 1.5, "the other goes on")
                // As its clock will say, minute by minute.
                for (after, level) in [(298.0, RunSilence.Level.ok), (302, .suspicious), (898, .suspicious), (902, .critical)] {
                    t.expectEqual(row("t1", after)?.quiet.level, level, "\(after) s")
                }
                t.expectEqual(payload(m)?.runs.first { $0.run == "t1#1" }?.quiet.level, .ok, "now it is only seconds")
                // An agent does not say it, in a run or beside one.
                let mark = RunCommand(paths: m.paths, environment: [RunEnvironment.mark: "x"])
                t.expectEqual(mark.quiet(["--id", "t1", "--fine"], now: Date()).code, 3, "use-cases.test.ts:329, :345")
                t.expectEqual(RunCommand(paths: m.paths, environment: ["CLAUDECODE": "1"]).quiet(["--id", "t1", "--fine"], now: Date()).code, 3)
                // The person, at a terminal.
                t.expectEqual(m.call(["task", "quiet", "--id", "t1"]).code, 2)
                t.expectEqual(m.call(["task", "quiet", "--id", "t1", "--wait", "0"]).code, 2)
                t.expectEqual(m.call(["task", "quiet", "--id", "t1", "--wait", "30", "--fine"]).code, 2)
                t.expectEqual(m.call(["task", "quiet", "--id", "t9", "--fine"]).code, 1, "use-cases.test.ts:407")
                let said = Date()
                t.expectEqual(m.call(["task", "quiet", "--id", "t1", "--wait", "30"]).code, 0)
                t.expectEqual(row("t1", 1000)?.quiet.level, .snoozed)
                let until = row("t1", 1000)?.quiet.snoozedUntil ?? .distantPast
                t.expect(abs(until.timeIntervalSince(said) - 1800) < 3, "thirty minutes: \(until.timeIntervalSince(said))")
                t.expectEqual(row("t1", 1790)?.quiet.level, .snoozed)
                t.expectEqual(row("t1", 1810)?.quiet.level, .critical, "then it is looked at again")
                t.expectEqual(row("t2", 1000)?.quiet.level, .critical, "the other was said nothing of")
                // Over v1, with the action key: not a problem, and of that run only.
                let channel = Channel(m, role: "action")
                guard case .result(let done)? = channel.ask(.runQuiet(RunQuiet(run: "t1#1", decision: .dismissed))) else { t.fail("not taken"); return }
                t.expectEqual(done.op, "run.quiet")
                t.expectEqual(row("t1", 9000)?.quiet.level, .notApplicable)
                t.expectEqual(row("t2", 9000)?.quiet.level, .critical)
                let events = (try? Store.open(m.paths).read { tx -> [Engine.RunEvent] in try tx.all(Engine.RunEvent.self, where: "kind = 'run.watch'", order: "seq") }) ?? []
                t.expectEqual(events.map(\.by), ["lampd task quiet", "phone"], "audited: who said it")
                t.expectEqual(Set(events.map(\.run)), ["t1#1"])
                // It is over: nothing is said of it any more.
                for id in ["t1", "t2"] {
                    stop(m, id)
                    _ = m.finished(id)
                }
                t.expectEqual(m.call(["task", "quiet", "--id", "t1", "--wait", "30"]).code, 1)
                t.expectEqual(row("t1", 9000)?.quiet.level, .notApplicable)
                t.expectNil(row("t1", 9000)?.quiet.seconds)
            }
        },

        TestCase("A run that prints a fake .env: nothing of it in the log, in its row, or over v1") { t in
            machine(t) { m in
                let secrets = ["ghp_abcdefghijklmnopqrstuvwxyz0123456789", "sk-ant-api03-abcdefghijklmnop", "hunter2hunter2", "AKIAABCDEFGHIJKLMNOP"]
                let env = "GITHUB_TOKEN=\(secrets[0])\\\\nANTHROPIC_API_KEY=\(secrets[1])\\\\nDB_PASSWORD=\(secrets[2])\\\\nAWS=\(secrets[3])"
                let result = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t","content":"\#(env.replacingOccurrences(of: "\\\\", with: "\\"))"}]}}"#
                let script = [FakeClaude.say(FakeClaude.opening()), FakeClaude.say(result), "echo 'DB_PASSWORD=\(secrets[2])' >&2", FakeClaude.say(FakeClaude.assistant("The token is \(secrets[0]).")),
                              "sleep 1.5", FakeClaude.say(FakeClaude.result("It says \(secrets[0])."))]
                t.expectEqual(m.start("t1", script.joined(separator: "\n")).code, 0)
                var live = ""
                while m.run("t1")?.phase.isLive == true { live += m.call(["task", "live", "--json"]).out }
                _ = m.finished("t1")
                let channel = Channel(m)
                var over = ""
                if case .runLog(let page)? = channel.ask(.runLog(RunLogQuery(run: "t1#1"))) { over = RunCommand.json(page) }
                let places = ["log": m.call(["task", "log", "--id", "t1", "--raw"]).out, "page": m.call(["task", "log", "--id", "t1", "--json"]).out, "v1": over,
                              "live": live, "ended": m.call(["task", "live", "--id", "t1", "--json"]).out,
                              "follow": m.call(["task", "log", "--id", "t1", "--follow"]).out]
                for (name, text) in places {
                    t.expect(text.contains("***REDACTED***"), "\(name) says something was there: \(text.prefix(200))")
                    for secret in secrets { t.expect(!text.contains(secret), "\(secret) in \(name)") }
                }
            }
        },

        TestCase("The service sweeps what is old when it starts, and serves what is not") { t in
            machine(t) { m in
                try? LampDPaths.makeDirectory(m.paths.stateDirectory + "/task-logs")
                let files = RunLogFiles(paths: m.paths)
                for (id, days) in [("old", 31), ("young", 29)] {
                    let writer = RunLogWriter(RunName(execution: id, n: 1), files: files, pace: RunLogWriterSuite.quick())
                    writer.start()
                    writer.took(.out, RunLogWriterSuite.bytes("x\n"))
                    _ = writer.finish()
                    var times = [timeval(tv_sec: time(nil) - days * 86_400, tv_usec: 0), timeval(tv_sec: time(nil) - days * 86_400, tv_usec: 0)]
                    utimes(files.path(RunName(execution: id, n: 1), attempt: 1), &times)
                }
                try? RunLiveFiles(paths: m.paths).save(RunLive(run: "dead#1", updatedAt: Date() - 3600), RunName(execution: "dead", n: 1))
                let service = RunLogKillSuite.spawn(m, ["serve"])
                defer { service.reap() }
                t.expect(RunLogWriterSuite.until(20) { !RunLogFiles.exists(files.path(RunName(execution: "old", n: 1), attempt: 1)) }, "the old one is gone")
                t.expect(RunLogWriterSuite.until(5) { RunLiveFiles(paths: m.paths).load(RunName(execution: "dead", n: 1)) == nil }, "and what a dead run left")
                t.expectEqual(page(m, "young")?.entries.map(\.text), ["x"])
            }
        },

        TestCase("A dead session replaced inside the run: both starts are in the one log, the second said to be the second") { t in
            RunLogWriterSuite.with { paths, files in
                let folder = FakeClaude.folder()
                defer { try? FileManager.default.removeItem(atPath: folder) }
                let claude = FakeClaude.write(in: folder, """
                    case "$*" in *--resume*) echo 'No conversation found with session ID: \(FakeClaude.session)' >&2; exit 1;; esac
                    \(FakeClaude.say(FakeClaude.opening(FakeClaude.fresh)))
                    \(FakeClaude.say(FakeClaude.assistant("Afresh.", session: FakeClaude.fresh)))
                    \(FakeClaude.say(FakeClaude.result("Done.", session: FakeClaude.fresh)))
                    """)
                let recorder = RunRecorder(RunLogWriterSuite.name, paths: paths, environment: [:], pace: RunLogWriterSuite.quick())
                recorder.start()
                let spec = TaskSpec(id: "t1", adapter: .claude, folder: folder + "/work", instructions: "x", session: FakeClaude.session)
                let result = TaskRunner.run(spec, process: LiveTaskProcess().tapped(by: recorder), claude: claude, home: "/home/dev", deadline: 20,
                                            limits: RunLimits(grace: 1, terminalGrace: 0.3))
                recorder.finish()
                t.expectEqual(result.outcome, .pass, result.failure?.detail ?? "")
                let page = RunLogWriterSuite.page(paths)
                t.expectEqual(page?.entries.filter { $0.kind == .note }.map(\.text), ["Started claude", "Started claude, again"])
                t.expectEqual(page?.entries.filter { $0.kind == .stderr }.count, 1, "why the first ended")
                t.expectEqual(page?.entries.last?.text, "Done.")
                t.expectEqual(page?.gaps, [])
                t.expectEqual(files.attempts(RunLogWriterSuite.name), [1], "one run, one log")
            }
        },

        TestCase("A slow line: a page is small enough for it, the rest waits for the next, and the run goes on") { t in
            machine(t) { m in
                let script = "printf '%s\\n' '" + FakeClaude.opening() + "'\nfor i in $(seq 1 3000); do printf '{\"type\":\"assistant\",\"message\":{\"id\":\"m%d\",\"content\":[{\"type\":\"text\",\"text\":\"%d %s\"}]}}\\n' $i $i '"
                    + String(repeating: "y", count: 900) + "'; done\n" + FakeClaude.say(FakeClaude.result("Done."))
                t.expectEqual(m.start("t1", script).code, 0)
                let channel = Channel(m)
                var from = 0, seqs: [Int] = [], pages = 0
                // About 250 KB a second, 4 KB at a time.
                while pages < 200 {
                    guard case .runLog(let page)? = channel.ask(.runLog(RunLogQuery(run: "t1#1", from: from, limit: 500)), pace: 16_000, piece: 4096, within: 60) else {
                        if m.run("t1") == nil || pages == 0 { usleep(50_000); continue }
                        t.fail("no page")
                        return
                    }
                    pages += 1
                    t.expect(RunCommand.json(page).utf8.count < 700_000, "\(RunCommand.json(page).utf8.count)")
                    t.expect(page.gaps.isEmpty && page.damaged.isEmpty, "page \(pages)")
                    seqs += page.entries.map(\.seq)
                    from = page.next
                    if !page.more, page.state == .complete { break }
                    if !page.more { usleep(100_000) }
                }
                t.expectEqual(m.finished("t1", within: 60)?.outcome, .pass)
                // 1 is lampd's note, 2 the beginning, and the result is the last.
                t.expectEqual(seqs, Array(1...3003))
            }
        },
    ])
}
