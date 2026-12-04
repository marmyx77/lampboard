import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// What a run's row says of its end, and what it was told, through the executor
/// and a real process (E-F10, E-F12, E-F13, E-E3, E-E25, E-E32).
enum RunEndedSuite {
    typealias H = RunHealSuite

    static func row(_ ex: TaskExecutor, _ id: String) -> TaskRunRecord? { ex.ledger.snapshot().lastRun(id) }

    /// Wherever a run's lampd makes them: this process's temporary folder, and the one a
    /// lampd started with no TMPDIR has (on macOS the two are never the same).
    static func scratches(_ p: LampDPaths) -> [String] {
        let mine = (p.stateDirectory as NSString).standardizingPath
        let roots = Set([NSTemporaryDirectory(), "/tmp", RunScratch.root(p)].map { ($0 as NSString).standardizingPath })
        return roots.sorted().flatMap { root in
            ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter { $0.hasPrefix("lampboard-run-") }.filter {
                ((try? String(contentsOfFile: root + "/" + $0 + "/.lampboard-run-scratch.json", encoding: .utf8)) ?? "").contains(mine)
            }
        }
    }

    static let suite = TestSuite("lampd: a run that ended", [

        TestCase("E-X4: a run still in line, taken out: its item in progress is to do again and nobody's, nothing starts, and the person's word starts it with it") { t in
            // theirs: server/src/__tests__/heartbeat-run-privacy-routes.test.ts › heartbeat run privacy routes › Stop on a task waiting in line cancels its run and wake, frees the task, and logs both changes
            let t0 = WorkF.t0
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = WorkF.Machine(p)
                WorkF.item(p, "b1", at: t0)
                m.look(t0 + 1)
                let team = TeamsConfig.load(p.teamsFile).projects["shop"]!
                let pass = try WakeDesk(paths: p).pass(TeamWaker.role(p, .init(project: "shop", role: "ceo"), team: team, now: t0 + 61), now: t0 + 61)
                guard let id = pass.run, let execution = m.executor.openExecution(project: "shop", role: "ceo") else { return t.fail("not queued") }
                func work(_ item: String) -> Engine.Work? { (try? Store.open(p).read { try $0.get(Engine.Work.self, item) }) ?? nil }
                // b1 looks busy, as an earlier hand left it; o1 is in progress for another role.
                _ = try? Store.open(p).write { tx in
                    if var row = try tx.get(Engine.Work.self, "b1") {
                        row.state = .inProgress; row.role = "ceo"; row.run = nil
                        try tx.update(row)
                    } else { try tx.insert(Engine.Work(item: "b1", project: "shop", role: "ceo", state: .inProgress, at: t0)) }
                }
                t.expectEqual(work("b1")?.state, .inProgress)
                t.expectEqual(m.executor.stop(id: execution, RunSuite.stop(), now: { t0 + 62 }), .never(id))
                t.expectEqual(work("b1")?.state, .todo, "to do again")
                t.expectNil(work("b1")?.run, "and nobody's")
                let notes = (try? Store.open(p).read { try $0.query("SELECT payload FROM runEvents WHERE run = ? AND kind = 'work.release'", [.text(id)]) }) ?? []
                t.expectEqual(notes.count, 1, "said once, with why")
                let record = (try? Store.open(p).read { try $0.record(execution) }) ?? nil
                t.expectEqual(record?.status, .suspended)
                t.expect(record?.reason?.hasSuffix("before it started") == true, record?.reason ?? "")
                m.look(t0 + 1000)
                t.expectEqual(m.launcher.units.count, 0, "nothing starts by itself")
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 1100)
                m.look(t0 + 1101)
                t.expectEqual(m.launcher.units.count, 1, "the person's word: undone")
            }
        },

        TestCase("E-X4: what is another role's, or the person's own, stays as it is") { t in
            // theirs: server/src/services/heartbeat/stopped-waiting-task.ts#returnStoppedWaitingTaskToTodo at dadbc495 (its guards: the assignee, the person's own)
            let t0 = WorkF.t0
            for role in ["qa", nil] as [String?] {
                WorkF.with(t) { p in
                    WorkF.shop(p)
                    let m = WorkF.Machine(p)
                    WorkF.item(p, "b1", at: t0)
                    m.look(t0 + 1)
                    let team = TeamsConfig.load(p.teamsFile).projects["shop"]!
                    let pass = try WakeDesk(paths: p).pass(TeamWaker.role(p, .init(project: "shop", role: "ceo"), team: team, now: t0 + 61), now: t0 + 61)
                    guard let id = pass.run, let execution = m.executor.openExecution(project: "shop", role: "ceo") else { return t.fail("not queued") }
                    func work() -> Engine.Work? { (try? Store.open(p).read { try $0.get(Engine.Work.self, "b1") }) ?? nil }
                    _ = try? Store.open(p).write { tx in
                        if var row = try tx.get(Engine.Work.self, "b1") {
                            row.state = .inProgress; row.role = role
                            try tx.update(row)
                        } else { try tx.insert(Engine.Work(item: "b1", project: "shop", role: role, state: .inProgress, at: t0)) }
                    }
                    t.expectEqual(m.executor.stop(id: execution, RunSuite.stop(), now: { t0 + 62 }), .never(id))
                    t.expectEqual(work()?.state, .inProgress, "\(role ?? "the person")'s stays in progress")
                    t.expectEqual(work()?.role, role)
                }
            }
        },

        TestCase("E-X6: Don't try again, said at the moment the retry's time comes: whichever is first, it ends stopped, once, and nothing more starts") { t in
            // Ours: no case of theirs states this race (searched: heartbeat-retry-scheduling, wake-queue use-cases, task-retry).
            let t0 = WorkF.t0
            var first: [String: Int] = [:]
            for round in 0..<16 {
                WorkF.with(t) { p in
                    let m = RetrySuite.woken(p)
                    _ = m.run(t0 + 70, failure: WorkF.busy)
                    guard m.states().last == "scheduled", let execution = m.executor.openExecution(project: "shop", role: "ceo"),
                          let due = m.runs().last?.notBefore else { return t.fail("not scheduled") }
                    let units = m.launcher.units.count
                    let other = WorkF.Machine(p)
                    let group = DispatchGroup()
                    let at = due + 1
                    // Promotion and the Stop at once, from two lampd's of their own.
                    DispatchQueue.global().async(group: group) { if round % 2 == 0 { usleep(UInt32(round * 50)) }; _ = m.look(at) }
                    DispatchQueue.global().async(group: group) {
                        if round % 2 == 1 { usleep(UInt32(round * 50)) }
                        _ = other.executor.stop(id: execution, RunSuite.stop(), now: { at }, patience: 0.5)
                    }
                    group.wait()
                    let last = m.runs().last
                    let launched = m.launcher.units.count - units
                    first[launched == 0 ? "stop" : "promotion", default: 0] += 1
                    t.expect(launched <= 1, "round \(round): one start at most")
                    if launched == 0 {
                        t.expectEqual(last?.state, .cancelled, "round \(round): stopped before it started")
                        t.expectEqual(last?.workStarted, false)
                    } else {
                        t.expect(other.control.stops.contains(m.launcher.units.last!.name), "round \(round): its unit is asked to stop")
                    }
                    t.expectNil(m.executor.openExecution(project: "shop", role: "ceo").flatMap { _ in m.runs().last.map(\.state) == .scheduled ? "" : nil }, "never scheduled again")
                    for s in [100.0, 1000, 4000] as [TimeInterval] { _ = m.look(at + s) }
                    t.expectEqual(m.launcher.units.count - units, launched, "round \(round): nothing more starts")
                    t.expect(m.runs().filter { $0.state == .scheduled }.isEmpty, "round \(round): no retry waits")
                }
            }
            t.expect(first.values.reduce(0, +) == 16, "\(first)")
        },

        TestCase("E-E31: a run starts in the folder it was given, however its name is swapped with a link meanwhile (verifier three's race)") { t in
            let p = H.home()
            let folder = p.home + "/work-race", secret = p.home + "/secret-place", link = p.home + "/swap"
            for dir in [folder, secret] { try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
            try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: secret)
            let stop = Flag()
            typealias Exchange = @convention(c) (Int32, UnsafePointer<CChar>, Int32, UnsafePointer<CChar>, UInt32) -> Int32
            guard let symbol = dlsym(dlopen(nil, RTLD_NOW), "renameat2") else { return t.fail("no renameat2 here") }
            let exchange = unsafeBitCast(symbol, to: Exchange.self)
            let swapper = Thread {
                // RENAME_EXCHANGE: the folder's name and the link's change places, every half millisecond.
                while !stop.isSet { _ = exchange(AT_FDCWD, folder, AT_FDCWD, link, 2); usleep(500) }
            }
            swapper.start()
            let log = p.home + "/cwds"
            // 200 tries as before, and on until enough have started to tell, within two minutes: under a whole run's
            // load most starts are refused while the names change places, and 200 tries were once 5 starts.
            func started() -> Int { ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").count }
            let until = Date().addingTimeInterval(120)
            var tries = 0
            while tries < 200 || started() <= 20, Date() < until {
                let call = TaskInvocation(tool: "/bin/sh", arguments: ["-c", "pwd -P >> '\(log)'"], directory: folder, environment: [:], input: Data())
                _ = try? LiveTaskProcess().run(call, deadline: 10) { _ in true }
                tries += 1
            }
            stop.set()
            usleep(20_000)
            let seen = ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n")
            t.expect(seen.count > 20, "it started often enough to tell: \(seen.count) of \(tries)")
            t.expectEqual(seen.filter { $0.contains("secret-place") }.count, 0, "never where the link led")
        },

        TestCase("E-F10: each end by its one word, on its row, in the list and in the kept result's time") { t in
            let p = H.home()
            let ex = H.executor(p)
            func why(_ id: String, _ body: String, _ change: (inout TaskSpec) -> Void = { _ in }, process: TaskProcess = LiveTaskProcess()) -> RunEvidence? {
                var spec = TaskSpec(id: id, adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "x")
                change(&spec)
                _ = ex.start(spec, origin: .person, now: Date())
                ex.exec(id: id, run: 1, process: process, claude: FakeClaude.write(in: p.home, body), home: p.home)
                return row(ex, id)?.evidence
            }
            let opening = FakeClaude.say(FakeClaude.opening()) + "\n"
            t.expectEqual(why("ok", opening + FakeClaude.say(FakeClaude.result("Done.")))?.stopReason, .completed)
            let timed = why("time", opening + "sleep 30", { $0.timeoutSeconds = 10 }, process: Quick(seconds: 0.5))
            t.expectEqual(timed?.stopReason, .timeout)
            t.expectEqual(timed?.timeout, RunTimeoutPolicy(seconds: 10, source: .task, fired: true))
            t.expectEqual(row(ex, "ok")?.evidence?.timeout, RunTimeoutPolicy(seconds: 3600, source: .default))
            t.expectEqual(why("turns", FakeClaude.say(FakeClaude.result("", error: true, subtype: "error_max_turns")))?.stopReason, .maxTurns)
            t.expectEqual(why("cap", FakeClaude.say(FakeClaude.assistant("a")) + "\nsleep 30", { $0.tokenBudget = 100 })?.stopReason, .budgetPaused)
            let asked = RunSignals()
            Thread { Thread.sleep(forTimeInterval: 0.6); asked.ask(SIGTERM) }.start()
            t.expectEqual(why("asked", opening + "sleep 30", process: LiveTaskProcess(signals: asked))?.stopReason, .interrupted)
            t.expectEqual(why("left", opening + "sleep 30 &\nexit 3")?.stopReason, .backgroundStopped)
            t.expectEqual(row(ex, "left")?.evidence?.liveness?.reason, "work left in the background was stopped; nothing durable goes on")
            t.expectEqual(why("bad", FakeClaude.say(FakeClaude.result("odd", error: true)))?.stopReason, .adapterFailed)
            // A Stop somebody asked for by name is read from its row.
            for (id, by, expected) in [("person", "person", RunStopReason.cancelled), ("pause", "pause", .paused)] {
                let spec = TaskSpec(id: id, adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "x")
                _ = ex.start(spec, origin: .person, now: Date())
                try? Store.open(p).write { tx in
                    guard var run = try tx.get(Engine.Run.self, "\(id)#1") else { return }
                    run.stopRequestedAt = Date(); run.stopBy = by
                    try tx.save(run)
                }
                let signals = RunSignals()
                signals.ask(SIGTERM)
                ex.exec(id: id, run: 1, process: LiveTaskProcess(signals: signals), claude: FakeClaude.write(in: p.home, "exit 0"), home: p.home)
                t.expectEqual(row(ex, id)?.evidence?.stopReason, expected)
            }
            let list = ex.listLines().joined(separator: "\n")
            for words in ["its time was over", "its turns were over", "its cap was reached", "interrupted", "what it left running was stopped", "stopped", "its role was paused"] { t.expect(list.contains(", " + words), "\(words): \(list)") }
        },

        TestCase("E-F12: a run that only said what it will do is not work done: its row, the engine's and the list say so") { t in
            let p = H.home()
            let ex = H.executor(p)
            H.exec(p, ex, id: "plan", FakeClaude.say(FakeClaude.result("I will inspect the repo next and then implement the fix.")))
            t.expectEqual(row(ex, "plan")?.evidence?.liveness?.state, .planOnly)
            t.expectEqual((try? Store.open(p).read { try $0.get(Engine.Run.self, "plan#1") })??.liveness, "plan_only")
            t.expect(ex.listLines().joined().contains("it planned and did nothing (next: I will inspect the repo next"), ex.listLines().joined())
            func tool(_ name: String, _ id: String, refused: Bool = false) -> String {
                FakeClaude.say(#"{"type":"assistant","message":{"id":"m\#(id)","content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":{"command":"x"}}]}}"#)
                    + (refused ? "\n" + FakeClaude.say(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","is_error":true,"content":"no"}]}}"#) : "")
            }
            let said = "\n" + FakeClaude.say(FakeClaude.result("I will fix it next."))
            H.exec(p, ex, id: "acted", tool("Bash", "t1") + said)
            t.expectEqual(row(ex, "acted")?.evidence?.actions, 1)
            t.expectEqual(row(ex, "acted")?.evidence?.liveness?.state, .advanced)
            H.exec(p, ex, id: "read", tool("Read", "t1") + "\n" + tool("Grep", "t2") + said)
            t.expectEqual(row(ex, "read")?.evidence?.liveness?.state, .planOnly, "reading moves nothing")
            H.exec(p, ex, id: "refused", tool("Bash", "t1", refused: true) + said)
            t.expectEqual(row(ex, "refused")?.evidence?.liveness?.state, .planOnly, "nor does what was refused")
            H.exec(p, ex, id: "ask", FakeClaude.say(FakeClaude.result("I cannot proceed because I need access credentials.")))
            t.expectEqual(row(ex, "ask")?.evidence?.liveness?.state, .blocked)
            H.exec(p, ex, id: "cut", FakeClaude.say(FakeClaude.result("odd", error: true)))
            t.expectEqual(row(ex, "cut")?.evidence?.liveness?.state, .failed)
        },

        TestCase("E-F13, E-F4: a setup that is wrong holds its task with one item and its remedy, however often; a run that passes takes it back") { t in
            let p = H.home()
            let ex = H.executor(p)
            func start(_ id: String, _ body: String = "exit 0", _ change: (inout TaskSpec) -> Void = { _ in }) -> TaskResult? {
                var spec = TaskSpec(id: id, adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "x")
                change(&spec)
                _ = ex.start(spec, origin: .person, team: TaskRecord.TeamRef(project: "shop", role: "qa"), now: Date())
                return ex.exec(id: id, run: 1, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, body), home: p.home)
            }
            func setups() -> [RegistroItem] { H.open(p, "executor:setup:").map(\.item) }
            let gone = start("c1") { $0.configDir = p.home + "/nobody" }
            t.expectEqual(gone?.failure?.cause, "config_dir_missing")
            t.expectEqual(FakeClaude.calls(p.home), [], "nothing was started")
            t.expect(!FileManager.default.fileExists(atPath: p.home + "/nobody"), "and no empty account was made")
            t.expectEqual(ExecutorSuite.task(p, "c1")?.status, .suspended)
            t.expectEqual(setups().map(\.title), ["qa cannot run: the account's folder is not there"])
            // Its step is the person's «Try again» (`task resume`); what puts it right is said, to run on that machine.
            t.expectEqual(setups().first?.step, "lampd task resume --id c1")
            t.expect(setups().first?.detail?.contains("On that machine: CLAUDE_CONFIG_DIR='\(p.home)/nobody' claude /login.") == true, setups().first?.detail ?? "")
            for i in 2...4 { _ = start("c\(i)") { $0.configDir = p.home + "/nobody" } }
            t.expectEqual(setups().count, 1, "one of its role, however often")
            t.expectEqual(H.open(p, "executor:failed:").count, 0, "and no other says the same")
            t.expectEqual(ex.ledger.snapshot().runs.values.map(\.count).max(), 1, "nothing is tried again")
            let model = FakeClaude.say(FakeClaude.result("There's an issue with the selected model (opus-9). API Error: 404 model not found", error: true, more: #","api_error_status":404"#)) + "\nexit 1"
            t.expectEqual(start("m1", model) { $0.model = "opus-9" }?.failure?.code, .modelNotFound)
            t.expectEqual(setups().map(\.title), ["qa cannot run: «opus-9» is not a model of the account"], "its latest words")
            t.expectEqual(start("ok", FakeClaude.say(FakeClaude.result("Done.")))?.outcome, .pass)
            t.expectEqual(setups().count, 0, "back")
            let tools = FakeClaude.say(FakeClaude.result("API Error: 400 tools.17.custom.name: String should have at most 128 characters", error: true, more: #","api_error_status":400"#)) + "\nexit 1"
            t.expectEqual(start("t1", tools)?.failure?.cause, "provider_tool_definition_invalid")
            t.expectEqual(setups().map(\.title), ["qa cannot run: a tool it is given is one the provider does not take"])
        },

        TestCase("E-E25: the conversation the provider refuses for ever is moved aside and kept; a link, or another's, is not") { t in
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › auto-rotates session on previous_message_id 400 (synthetic-msg poisoning) and succeeds on retry
            let p = H.home()
            let ex = H.executor(p)
            let config = p.home + "/account"
            let folder = ExecutorSuite.folder(p)
            let project = config + "/projects/" + String(folder.map { $0.isASCII && ($0.isLetter || $0.isNumber) || $0 == "-" ? $0 : "-" })
            try? FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
            let file = project + "/\(FakeClaude.session).jsonl", other = project + "/\(FakeClaude.fresh).jsonl"
            for path in [file, other] { _ = FileManager.default.createFile(atPath: path, contents: Data("{}\n".utf8)) }
            let poisoned = H.resumes(FakeClaude.say(FakeClaude.result(H.poison, error: true)))
            let r = H.exec(p, ex, id: "p1", poisoned, session: FakeClaude.session, configDir: config)
            t.expectEqual(r?.outcome, .pass)
            t.expectEqual(r?.session, FakeClaude.fresh)
            t.expectEqual(FakeClaude.calls(p.home).count, 2, "one run, two starts")
            t.expect(!FileManager.default.fileExists(atPath: file) && FileManager.default.fileExists(atPath: other), "that one alone")
            let trash = p.stateDirectory + "/trash/sessions"
            let kept = (try? FileManager.default.contentsOfDirectory(atPath: trash)) ?? []
            t.expectEqual(kept.count, 1)
            t.expectEqual(try? String(contentsOfFile: trash + "/" + (kept.first ?? ""), encoding: .utf8), "{}\n", "and kept whole")
            t.expect(r?.run?.notes?.contains { $0.hasPrefix("its conversation was moved to \(trash)/") } == true, "\(r?.run?.notes ?? [])")
            // Only a poisoned one; and never through a link.
            _ = FileManager.default.createFile(atPath: file, contents: Data("{}\n".utf8))
            H.exec(p, ex, id: "p2", H.resumes(FakeClaude.say(H.unknown)), session: FakeClaude.session, configDir: config)
            t.expect(FileManager.default.fileExists(atPath: file), "one that is not known is not moved")
            // Twice in one second are two, each kept.
            H.exec(p, ex, id: "p2b", poisoned, session: FakeClaude.session, configDir: config)
            t.expect(!FileManager.default.fileExists(atPath: file), "the second too")
            t.expectEqual((try? FileManager.default.contentsOfDirectory(atPath: trash))?.count, 2)
            try? FileManager.default.removeItem(atPath: file)
            try? FileManager.default.createSymbolicLink(atPath: file, withDestinationPath: other)
            t.expectEqual(H.exec(p, ex, id: "p3", poisoned, session: FakeClaude.session, configDir: config)?.outcome, .pass)
            t.expect((try? FileManager.default.destinationOfSymbolicLink(atPath: file)) != nil && FileManager.default.fileExists(atPath: other), "a link is left as it is")
            // e25real: a folder reached by a link: its transcript lies under the folder's real name.
            let real = p.home + "/real-folder", linked = p.home + "/linked-folder"
            try? FileManager.default.createDirectory(atPath: real, withIntermediateDirectories: true)
            try? FileManager.default.createSymbolicLink(atPath: linked, withDestinationPath: real)
            let under = config + "/projects/" + PoisonedSession.folderName(URL(fileURLWithPath: real).resolvingSymlinksInPath().path)
            try? FileManager.default.createDirectory(atPath: under, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: under + "/\(FakeClaude.session).jsonl", contents: Data("{}\n".utf8))
            let moved = PoisonedSession.setAside(FakeClaude.session, directory: linked, config: config, into: trash, now: Date())
            t.expect(moved != nil && !FileManager.default.fileExists(atPath: under + "/\(FakeClaude.session).jsonl"), "found under its real name")
        },

        TestCase("E-E3, E-E32: a run is told who it is, over what it inherits, in a temporary folder of its own that goes with it") { t in
            let p = H.home()
            // A task nobody asked for by hand has its folder asked at every launch (E-C1): a registered one.
            _ = try? ProjectsStore(paths: p).attach(ExecutorSuite.folder(p))
            var ex = H.executor(p)
            setenv("LAMPBOARD_RUN_TOKEN", "somebody-else", 1)
            setenv("lampboard_run_role", "ceo", 1)
            defer { unsetenv("LAMPBOARD_RUN_TOKEN"); unsetenv("lampboard_run_role") }
            func told(_ id: String, _ origin: TaskRecord.Origin) -> [String: String] {
                let spec = TaskSpec(id: id, adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "x")
                _ = ex.start(spec, origin: origin, team: TaskRecord.TeamRef(project: "shop", role: "qa"), now: Date())
                ex.exec(id: id, run: 1, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, "env > '\(p.home)/env'\necho x > \"$TMPDIR/cache\"\nls \"$TMPDIR\" > '\(p.home)/ls'\n" + FakeClaude.say(FakeClaude.result("Done."))), home: p.home)
                let lines = ((try? String(contentsOfFile: p.home + "/env", encoding: .utf8)) ?? "").split(separator: "\n")
                return Dictionary(lines.compactMap { line in line.firstIndex(of: "=").map { (String(line[..<$0]), String(line[line.index(after: $0)...])) } }) { $1 }
            }
            let env = told("e1", .auto)
            t.expectEqual(["RUN_ID", "TASK_ID", "RUN_PROJECT", "RUN_ROLE", "RUN_ORIGIN"].map { env["LAMPBOARD_" + $0] }, ["e1#1", "e1", "shop", "qa", "auto"])
            // Its own token is lampd's word to it (D267); another's, inherited, is not passed on.
            t.expect(env["LAMPBOARD_RUN_TOKEN"] != "somebody-else" && env["lampboard_run_role"] == nil, "nothing of another's")
            let scratch = env["LAMPBOARD_RUN_SCRATCH"] ?? "none"
            t.expectEqual([env["TMPDIR"], env["TEMP"], env["TMP"]], [scratch, scratch, scratch])
            t.expectEqual(try? String(contentsOfFile: p.home + "/ls", encoding: .utf8), "cache\n", "it wrote there")
            t.expect(!FileManager.default.fileExists(atPath: scratch), "and it is gone")
            // In lampd's own folder of runs, never where its caller keeps temporary files (J4: they piled up there).
            t.expect(scratch.hasPrefix(RunScratch.root(p) + "/lampboard-run-e1-1-"), "\(scratch) is in \(RunScratch.root(p))")
            // What lampd was started with is its caller's, not a folder somebody chose for the run.
            ex.environment = ["TMPDIR": p.home + "/chosen", "TEMP": p.home + "/chosen"]
            let second = told("e2", .person)
            t.expectEqual([second["TMPDIR"], second["TEMP"]], [second["LAMPBOARD_RUN_SCRATCH"], second["LAMPBOARD_RUN_SCRATCH"]], "its own, not the caller's")
            t.expect(second["LAMPBOARD_RUN_SCRATCH"]?.hasPrefix(RunScratch.root(p) + "/") == true, "in its run folder")
            t.expect(((try? FileManager.default.contentsOfDirectory(atPath: p.home + "/chosen")) ?? []).isEmpty, "nothing left where the caller keeps its own")
            t.expectEqual(scratches(p).count, 0)
        },

        TestCase("E-E32: a run killed outright leaves its folder; the next round takes it away, and a live one's stays") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            func running(_ id: String) -> (claude: pid_t, unit: pid_t)? {
                for f in ["/claude.pid", "/unit.pid"] { try? FileManager.default.removeItem(atPath: m.home + f) }
                _ = m.start(id, "echo $$ > '\(m.home)/claude.pid'\nsleep 300")
                guard let claude = FakeClaude.pid(m.home + "/claude.pid"), let unit = FakeClaude.pid(m.home + "/unit.pid") else { return nil }
                return (claude, unit)
            }
            guard let dead = running("dead"), let live = running("live") else { return t.fail("not running") }
            t.expectEqual(scratches(m.paths).count, 2)
            kill(dead.unit, SIGKILL)
            t.expect(FakeClaude.gone(dead.claude, within: 5) && RunCircuitSuite.free(m, "dead"), "gone")
            // The service's look reaps (TeamWaker); `task list` only reads.
            let sweeper = TaskExecutor(paths: m.paths, launcher: SystemdRunLauncher(tool: "/bin/false"), selfPath: "", windows: { _ in .none })
            sweeper.reap(now: Date())
            // A sweep is bounded and goes round by the minute: with many folders of other runs about, a few rounds.
            for minute in 1..<400 where !scratches(m.paths).filter({ $0.contains("dead-1") }).isEmpty { sweeper.sweepScratch(now: Date() + Double(minute) * 60) }
            t.expectEqual(scratches(m.paths).filter { $0.contains("dead-1") }, [])
            t.expectEqual(scratches(m.paths).count, 1, "the live one's stays")
            kill(live.unit, SIGTERM)
            t.expect(FakeClaude.gone(live.claude, within: 5), "stopped")
            let until = Date().addingTimeInterval(5)
            while !scratches(m.paths).isEmpty, Date() < until { usleep(50_000) }
            t.expectEqual(scratches(m.paths), [])
        },

        TestCase("A-I43: whoever asks about a plan is told when a run begins and when it ends, whatever the end; a task with no plan tells nobody; one that cannot be told stops nothing") { t in
            let p = H.home()
            var ex = H.executor(p)
            let told = RunGrantedSuite.Collected()
            let folder = ExecutorSuite.folder(p)
            ex.plan = RunPlan(began: { id, n, spec in told.add("began \(id)#\(n) \(spec.planFile ?? "") \((try? String(contentsOfFile: spec.folder + "/PLAN.md", encoding: .utf8)) ?? "none")") },
                              ended: { end, spec in told.add("ended \(end.execution)#\(end.run) \(end.project) \(end.role ?? "-") \((try? String(contentsOfFile: spec.folder + "/PLAN.md", encoding: .utf8)) ?? "none")") })
            func run(_ id: String, _ body: String, _ change: (inout TaskSpec) -> Void = { _ in }) -> TaskResult? {
                var spec = TaskSpec(id: id, adapter: .claude, folder: folder, instructions: "x", planFile: "PLAN.md")
                change(&spec)
                _ = ex.start(spec, origin: .person, team: TaskRecord.TeamRef(project: "shop", role: "qa"), now: Date())
                return ex.exec(id: id, run: 1, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, body), home: p.home)
            }
            _ = run("p1", "printf one > PLAN.md\n" + FakeClaude.say(FakeClaude.result("Planned.")))
            t.expectEqual(told.all, ["began p1#1 PLAN.md none", "ended p1#1 shop qa one"])
            _ = run("p2", "printf two > PLAN.md\nkill -9 $$")
            _ = run("p3", "exit 0") { $0.configDir = p.home + "/nobody" }
            t.expectEqual(Array(told.all.dropFirst(2)), ["began p2#1 PLAN.md one", "ended p2#1 shop qa two", "began p3#1 PLAN.md two", "ended p3#1 shop qa two"], "killed, and never started")
            _ = run("p4", FakeClaude.say(FakeClaude.result("Done."))) { $0.planFile = nil }
            t.expectEqual(told.all.count, 6, "it plans in no file")
            struct Broken: Error, CustomStringConvertible { var description: String { "the store is full" } }
            ex.plan = RunPlan(began: { _, _, _ in throw Broken() }, ended: { _, _ in throw Broken() })
            let broken = run("p5", FakeClaude.say(FakeClaude.result("Done.")))
            t.expectEqual(broken?.outcome, .pass)
            t.expectEqual(broken?.run?.notes?.filter { $0.contains("the store is full") }.count, 2, "\(broken?.run?.notes ?? [])")
        },

        TestCase("A-I43: exec killed between the two: whoever proves it dead closes the pair, once told; a run that never began opens none") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            let told = RunGrantedSuite.Collected()
            var ex = TaskExecutor(paths: m.paths, launcher: SystemdRunLauncher(tool: "/bin/false"), selfPath: "", windows: { _ in .none })
            ex.plan = RunPlan(began: { id, n, _ in told.add("began \(id)#\(n)") }, ended: { end, _ in told.add("ended \(end.execution)#\(end.run) \(end.session ?? "-")") })
            _ = m.start("plan", FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.assistant("Working.")) + "\nprintf half > PLAN.md\necho $$ > '\(m.home)/claude.pid'\nsleep 300", plan: "PLAN.md")
            guard FakeClaude.pid(m.home + "/claude.pid") != nil, let unit = FakeClaude.pid(m.home + "/unit.pid") else { return t.fail("not running") }
            usleep(300_000)
            kill(unit, SIGKILL)
            t.expect(RunCircuitSuite.free(m, "plan", within: 25), "nothing of it is left")
            t.expectEqual(told.all, [], "its end is told by nobody yet")
            t.expectEqual(ex.reap(now: Date()), ["plan"])
            t.expectEqual(told.all, ["ended plan#1 \(FakeClaude.session)"], "and by whoever proved it, with its session")
            t.expectEqual(ex.reap(now: Date()), [])
            t.expectEqual(told.all.count, 1)
            _ = TaskRunnerSuite.script(in: m.home + "/bin", "systemd-run", "exit 0")
            _ = m.start("never", "exit 0", plan: "PLAN.md")
            t.expectEqual(ex.reap(now: Date() + 95), ["never"])
            t.expectEqual(told.all.count, 1, "it never began: no pair to close")
        },
        // The folder-race seam (integrator four): what the executor opened and asked of is what the spawn
        // starts in, by its descriptor, whatever the path names by then.
        TestCase("E-C1 with E-K1: the spawn starts in the folder the executor opened, not the one its path names at the spawn") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            let looked = p.home + "/looked", named = p.home + "/named"
            for folder in [looked, named] { try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
            guard let fd = FolderGate.open(looked), let name = RunFolder.name(of: fd) else { return t.fail("not opened") }
            t.expectEqual(name, looked, "the kernel's name of what was opened")
            RunFolder.hold(fd, at: named)
            let log = p.home + "/cwd"
            let call = TaskInvocation(tool: "/bin/sh", arguments: ["-c", "pwd -P > '\(log)'"], directory: named, environment: [:], input: Data())
            _ = try? LiveTaskProcess().run(call, deadline: 10) { _ in true }
            t.expectEqual(((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").trimmed, looked, "by the descriptor held, not by the path")
            t.expectNil(RunFolder.take(named), "taken by the spawn, once")
        },
        TestCase("E-C1 at the seam: a protected place is asked of the folder opened, by the kernel's name of it, not of the name it was given") { t in
            let p = ExecutorSuite.home()
            defer { try? FileManager.default.removeItem(atPath: p.home) }
            try? FileManager.default.createDirectory(atPath: p.home + "/.ssh", withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(atPath: p.home + "/work/plain", withIntermediateDirectories: true)
            try? FileManager.default.createSymbolicLink(atPath: p.home + "/work/in", withDestinationPath: p.home + "/.ssh")
            let ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
            func opened(_ folder: String) -> TaskExecutor.OpenedFolder {
                let record = TaskRecord(id: "t1", spec: TaskSpec(id: "t1", adapter: .command, folder: folder, instructions: "x", command: "/bin/true"), origin: .person, status: .ready, at: Date())
                return ex.openFolder(Engine.Run(execution: "t1", n: 1, state: .launched, unit: "u", account: "a", at: Date()), record, folder)
            }
            if case .refused(let why) = opened(p.home + "/work/in") { t.expect(why.contains(".ssh"), why) } else { t.fail("a link into ~/.ssh was opened to start in") }
            if case .opened(let fd, let name) = opened(p.home + "/work/plain") { t.expect(name.hasSuffix("/work/plain"), name); close(fd) } else { t.fail("a plain folder was not opened") }
        },
    ])

    /// A process whose time is over sooner than it was told.
    struct Quick: TaskProcess {
        let seconds: TimeInterval
        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            try LiveTaskProcess().run(invocation, deadline: seconds, line: line)
        }
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}
