// E-K6, E-T17: Paperclip's cases from server/src/services/heartbeat/agent-directory-busy.test.ts and
// server/src/__tests__/agent-instruction-save-history.test.ts, agent-instruction-revisions.test.ts and
// agent-directory-lock-crash-point.test.ts at dadbc495, adapted to a role's home that a project's
// setup gives (D411).
import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

enum AgentHomeSuite {

    static let t0 = WorkF.t0
    typealias Agent = WorkspaceSuite.Agent

    static let entry = "agents/ceo/AGENTS.md"

    /// The shop with a home for its roles, let by the person, and the director's own file.
    static func homed(_ p: LampDPaths, looks: Bool = true) -> WorkF.Machine {
        WorkF.shop(p)
        let folder = ExecutorSuite.folder(p)
        try? FileManager.default.createDirectory(atPath: folder + "/agents/ceo", withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: folder + "/" + entry, contents: Data("You are the director.\n".utf8))
        WorkspaceSuite.declare(p, #"{"agentHome": true}"#)
        _ = WorkspaceSuite.allow(p)
        return WorkspaceSuite.woken(p, looks: looks)
    }

    static func text(_ p: LampDPaths, _ path: String) -> String? { try? String(contentsOfFile: ExecutorSuite.folder(p) + "/" + path, encoding: .utf8) }

    static let busy = TestSuite("lampd: a role's home another run holds (E-T17)", [

        // theirs: server/src/services/heartbeat/agent-directory-busy.test.ts › agent directory preparation while another run of the agent holds it › defers an ordinary start at once, with no wait added to the run-start path
        TestCase("an ordinary start is deferred at once, with no wait") { t in
            var calls = 0, slept: [TimeInterval] = []
            do {
                _ = try AgentHomeBusy.prepare({ () throws -> Int in calls += 1; throw AgentHomeBusy.Busy() }, sleep: { slept.append($0) })
                t.fail("prepared")
            } catch { t.expect(error is AgentHomeBusy.Deferral, "\(error)") }
            t.expectEqual(calls, 1)
            t.expectEqual(slept, [])
        },

        // theirs: server/src/services/heartbeat/agent-directory-busy.test.ts › agent directory preparation while another run of the agent holds it › lets a reattach wait its turn in process instead of a deferred full re-preparation
        TestCase("a reattach waits its turn in its own process: 100, 200, 400 ms") { t in
            var attempts = 0, slept: [TimeInterval] = []
            let got = try? AgentHomeBusy.prepare({ () throws -> String in
                attempts += 1
                if attempts < 4 { throw AgentHomeBusy.Busy() }
                return "prepared"
            }, wait: AgentHomeBusy.reattachWait, sleep: { slept.append($0) })
            t.expectEqual(got, "prepared")
            t.expectEqual(slept.map { Int(($0 * 1000).rounded()) }, [100, 200, 400])
        },

        // theirs: server/src/services/heartbeat/agent-directory-busy.test.ts › agent directory preparation while another run of the agent holds it › still defers a reattach once its bounded wait runs out
        TestCase("a reattach is still deferred once its bounded wait runs out, never past it") { t in
            var clock = Date(timeIntervalSince1970: 0)
            do {
                _ = try AgentHomeBusy.prepare({ () throws -> Int in throw AgentHomeBusy.Busy() }, wait: 5, now: { clock }, sleep: { clock += $0 })
                t.fail("prepared")
            } catch { t.expect(error is AgentHomeBusy.Deferral) }
            t.expect(clock.timeIntervalSince1970 <= 5, "\(clock.timeIntervalSince1970)")
        },

        // theirs: server/src/services/heartbeat/agent-directory-busy.test.ts › agent directory preparation while another run of the agent holds it › does not retry other failures
        TestCase("another failure is not tried again") { t in
            struct Other: Error {}
            var calls = 0
            do { _ = try AgentHomeBusy.prepare({ () throws -> Int in calls += 1; throw Other() }, wait: 30, sleep: { _ in }); t.fail("prepared") } catch { t.expect(error is Other) }
            t.expectEqual(calls, 1)
        },

        TestCase("the deferral: 5 to 15 seconds") { t in
            t.expectEqual(AgentHomeBusy.delay(random: { 0 }), 5)
            t.expectEqual(AgentHomeBusy.delay(random: { 1 }), 14.99)
            t.expectEqual(AgentHomeBusy.delay(random: { -3 }), 5)
        },

        TestCase("a queued run whose home is held waits 5–15 s, uncharged, thirty times at most; then it is refused with its cause") { t in
            WorkF.with(t) { p in
                let m = homed(p, looks: false)
                // Its earlier run still holds the home: a process of its own.
                guard let home = AgentHome(paths: p, project: "shop", role: "ceo"), let held = home.take() else { return t.fail("no home") }
                defer { held.release() }
                let units = m.launcher.units.count
                var at = t0 + 1
                var counts: [Int] = []
                for _ in 0..<400 {
                    m.look(at)
                    let row = try? Store.open(p).read { try $0.query("SELECT count, until FROM agentHomeDeferrals") }.first
                    if let c = row?["count"]?.int, counts.last != c { counts.append(c) }
                    if m.runs().contains(where: { $0.errorCode == AgentHomeBusy.code }) { break }
                    at += 61
                }
                t.expectEqual(m.launcher.units.count, units, "nothing was launched while it was busy")
                t.expectEqual(counts.first, 1)
                t.expectEqual(counts.last, AgentHomeBusy.maxDeferrals)
                let refused = m.runs().first { $0.errorCode == AgentHomeBusy.code }
                t.expect(refused != nil, "\(m.runs().map { "\($0.state.rawValue) \($0.errorCode ?? "-")" })")
                t.expectEqual(refused?.attempt ?? 0, m.runs().first?.attempt ?? -1, "uncharged: no attempt spent")
            }
        },
    ])

    static let home = TestSuite("lampd: a role's home, its working copy saved back (E-K6)", [

        TestCase("the run works in $AGENT_HOME: its copy of agents/ceo/, what it changes there saved back as a revision by ceo, from its run") { t in
            WorkF.with(t) { p in
                let m = homed(p)
                let a = Agent(line: { ExecutorSuite.answer($0) }) { invocation in
                    guard let home = invocation.environment[AgentHome.variable] ?? nil else { return t.fail("no AGENT_HOME") }
                    t.expectEqual(try? String(contentsOfFile: home + "/instructions/AGENTS.md", encoding: .utf8), "You are the director.\n")
                    try? "You are the director. Answer in one line.\n".write(toFile: home + "/instructions/AGENTS.md", atomically: true, encoding: .utf8)
                    try? "kept\n".write(toFile: home + "/instructions/notes.md", atomically: true, encoding: .utf8)
                    t.expect(AgentHome(paths: p, project: "shop", role: "ceo")?.isBusy == true, "held while it runs")
                }
                WorkspaceSuite.run(m, a, at: t0 + 70)
                t.expectEqual(m.states(), ["succeeded"])
                t.expect(a.read?.contains("$AGENT_HOME/instructions") == true, "told of its home")
                t.expectEqual(text(p, entry), "You are the director. Answer in one line.\n")
                t.expectEqual(text(p, "agents/ceo/notes.md"), "kept\n")
                let history = TeamCommand.history(paths: p, project: "shop", role: "ceo", json: false).text
                t.expect(history.contains("ceo"), history)
                t.expect(AgentHome(paths: p, project: "shop", role: "ceo")?.isBusy == false, "let go after")
            }
        },

        // theirs (adapted): server/src/__tests__/agent-instruction-revisions.test.ts › canonical instruction revisions › requires a matching initial content token and serializes competing saves
        TestCase("the person changed the file meanwhile: the copy is not written over it, it is kept aside, and said red") { t in
            WorkF.with(t) { p in
                let m = homed(p)
                let a = Agent(line: { ExecutorSuite.answer($0) }) { invocation in
                    let home = (invocation.environment[AgentHome.variable] ?? nil) ?? ""
                    try? "The run's words.\n".write(toFile: home + "/instructions/AGENTS.md", atomically: true, encoding: .utf8)
                    try? "The person's words.\n".write(toFile: ExecutorSuite.folder(p) + "/" + entry, atomically: true, encoding: .utf8)
                }
                WorkspaceSuite.run(m, a, at: t0 + 70)
                t.expectEqual(text(p, entry), "The person's words.\n")
                let notes = (try? Store.open(p).read { try $0.query("SELECT payload FROM runEvents WHERE kind LIKE '%note%' OR payload LIKE '%working copy%'") }) ?? []
                t.expect(WorkspaceLog(paths: p).ops(project: "shop").contains { $0.isRed && ($0.detail ?? "").contains("not saved back") }, "\(notes.count)")
                let aside = (try? FileManager.default.contentsOfDirectory(atPath: p.stateDirectory + "/agent-homes/shop/ceo/conflicts")) ?? []
                t.expectEqual(aside.count, 1)
            }
        },

        // theirs (adapted): server/src/__tests__/agent-directory-lock-crash-point.test.ts › directory-lock crash point › fails with the lock's own busy error, so preparation defers it like real contention
        TestCase("a run that died with its copy: the next one saves it back first, then makes its own") { t in
            WorkF.with(t) { p in
                _ = homed(p)
                guard let home = AgentHome(paths: p, project: "shop", role: "ceo"), let held = home.take() else { return t.fail("no home") }
                _ = try home.prepare(run: "dead#1", folder: ExecutorSuite.folder(p), now: t0)
                try "Left by a run that died.\n".write(toFile: home.copy + "/AGENTS.md", atomically: true, encoding: .utf8)
                held.release()
                guard let again = home.take() else { return t.fail("the lock died with its process") }
                let said = try home.prepare(run: "next#1", folder: ExecutorSuite.folder(p), now: t0 + 1)
                again.release()
                t.expect(said.first?.contains("saved back") == true, "\(said)")
                t.expectEqual(text(p, entry), "Left by a run that died.\n")
                t.expectEqual(try? String(contentsOfFile: home.copy + "/AGENTS.md", encoding: .utf8), "Left by a run that died.\n")
            }
        },

        TestCase("off as it comes: no home, no AGENT_HOME, no deferral") { t in
            WorkF.with(t) { p in
                let m = WorkspaceSuite.woken(p)
                let a = WorkspaceSuite.agent()
                WorkspaceSuite.run(m, a, at: t0 + 70)
                t.expectEqual(a.environment[AgentHome.variable], nil)
                t.expect(!FileManager.default.fileExists(atPath: p.stateDirectory + "/agent-homes"))
            }
        },
    ])
}
