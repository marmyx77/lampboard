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

/// The brakes, with real processes (E-W19, D410): `lampd serve` itself, a `systemd-run` that is
/// a script, and a stand-in agent that fails every time. What a storm is, counted on the clock:
/// so many runs of one role on one piece of work in so many seconds. Retries off unless the
/// case turns them on, as they come.
enum BrakesCircuitSuite {

    static let t0 = WorkF.t0

    /// A team of a director, dev and qa, run by the stand-in; a lampd serving it, looking every second.
    final class Box {
        let c: CostCircuit
        var p: LampDPaths { c.paths }
        private var service: Process?

        /// - Parameter starts: false, the agent is not executable: each run of it cannot start.
        /// - Parameter stand: writes the stand-in instead, before its grant is (D262).
        init?(_ t: Assertions, starts: Bool = true, busyResetsIn: Int? = nil, quota: Bool = false, stand: ((CostCircuit) -> Void)? = nil) {
            guard let c = CostCircuit.make(t) else { return nil }
            self.c = c
            ExecutorSuite.config(c.paths, #"{"executor":true,"registro":true,"teams":["shop"],"probeInterval":1}"#)
            if let stand { stand(c) } else if let busyResetsIn { busyOnce(resetsIn: busyResetsIn, quota: quota) } else { agent(executable: starts) }
            let team = #"{"shop":{"mode":"org","director":"ceo","account":"default","folder":"\#(c.folder)","adapter":"command","command":"\#(c.home)/bin/agent","roles":["ceo","dev","qa"]}}"#
            TeamSuite.teams(c.paths, team)
            AgentGrants(paths: c.paths).seed(now: Date())
            CheckoutSuite.letRoles(c.paths, TeamsConfig.load(c.paths.teamsFile).projects["shop"]!, ["dev", "qa"])
            for id in ["a20", "b20", "a21", "b21", "c22"] { WorkF.item(c.paths, id, at: Date()) }
            try? Store.open(c.paths).write { try $0.set(RoleSwitch.name(project: "shop"), to: RoleSwitch.on, by: "person") }
        }

        deinit {
            stop()
            c.remove()
        }

        /// The stand-in: it fails every time. Woken about a20, it first takes it and says it waits for
        /// b20 again, as a role that could not get on would.
        func agent(executable: Bool = true) {
            let body = """
                #!/bin/bash
                export HOME='\(c.home)' LAMPBOARD_HOME='\(c.home)'
                spec=$(cat)
                echo "$(date +%s.%N) $LAMPBOARD_TASK_ID" >> '\(c.home)/agent.log'
                for pair in a20:b20; do
                  item=${pair%%:*}; on=${pair##*:}
                  case "$spec" in *"$item"*)
                    '\(c.binary)' work take --item "$item" >> '\(c.home)/agent.said' 2>&1
                    '\(c.binary)' work block --item "$item" --on "$on" >> '\(c.home)/agent.said' 2>&1;;
                  esac
                done
                printf '{"id":"%s","outcome":"fail","text":"box no","session":null,"failure":{"category":"other","detail":"box no"},"tokens":{"input":30,"cacheWrite":0,"cacheRead":0,"output":5,"calls":1},"products":[],"costUsd":0}\\n' "$LAMPBOARD_TASK_ID"
                exit 1

                """
            _ = FileManager.default.createFile(atPath: c.home + "/bin/agent", contents: Data(body.utf8), attributes: [.posixPermissions: executable ? 0o755 : 0o644])
        }

        /// The stand-in as a provider that answers 429 once: its first run fails busy, with when it
        /// resets; every one after passes.
        func busyOnce(resetsIn seconds: Int, quota: Bool = false) {
            let body = """
                #!/bin/bash
                spec=$(cat)
                echo "$(date +%s.%N) $LAMPBOARD_TASK_ID" >> '\(c.home)/agent.log'
                if [ ! -e '\(c.home)/answered-429' ] && [[ "$spec" == *c22* ]]; then
                  touch '\(c.home)/answered-429'
                  at=$(date -u -d "+\(seconds) seconds" +%Y-%m-%dT%H:%M:%SZ)
                  printf '{"id":"%s","outcome":"fail","text":"429","session":null,"failure":{"category":"\(quota ? "quotaExhausted" : "transient")","code":"\(quota ? "quota" : "busy")","detail":"\(quota ? "usage limit reached" : "429 Too Many Requests")","resetsAt":"%s"},"tokens":{"input":0,"cacheWrite":0,"cacheRead":0,"output":0,"calls":1},"products":[],"costUsd":0}\\n' "$LAMPBOARD_TASK_ID" "$at"
                  exit 1
                fi
                printf '{"id":"%s","outcome":"pass","text":"done","session":null,"tokens":{"input":30,"cacheWrite":0,"cacheRead":0,"output":5,"calls":1},"products":[],"costUsd":0}\\n' "$LAMPBOARD_TASK_ID"

                """
            _ = FileManager.default.createFile(atPath: c.home + "/bin/agent", contents: Data(body.utf8), attributes: [.posixPermissions: 0o755])
        }

        func serve() {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "exec \"$0\" serve >> \"$1\" 2>&1", c.binary, c.home + "/serve.log"]
            process.environment = ["HOME": c.home, "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin", "LAMPD_CLAUDE_ENGINE": "cli",
                                   "LAMPD_SYSTEMD_RUN": c.home + "/bin/systemd-run", "LAMPD_SYSTEMCTL": c.home + "/bin/systemctl", "TZ": "UTC"]
            process.standardInput = FileHandle.nullDevice
            try? process.run()
            service = process
        }

        func stop() {
            guard let service, service.isRunning else { return }
            kill(service.processIdentifier, SIGTERM)
            if !c.until(15, { !service.isRunning }) { kill(service.processIdentifier, SIGKILL) }
            service.waitUntilExit()
            self.service = nil
        }

        /// As a machine that goes down: lampd and every unit's processes killed at once, nothing said (red 3).
        func crash() {
            if let service { kill(service.processIdentifier, SIGKILL); service.waitUntilExit(); self.service = nil }
            for unit in (try? FileManager.default.contentsOfDirectory(atPath: c.home + "/pids")) ?? [] where !unit.hasSuffix(".out") {
                guard let text = try? String(contentsOfFile: c.home + "/pids/" + unit, encoding: .utf8),
                      let session = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { continue }
                kill(-session, SIGKILL)
            }
        }

        @discardableResult
        func person(_ words: [String]) -> String {
            let out = c.lampd(words)
            return "[\(out.code)] " + out.out + out.err
        }

        /// The runs of a role about a piece of work, or of every piece, oldest first.
        func runs(_ role: String, _ item: String? = nil) -> [Engine.Run] {
            (try? Store.open(p).read { tx in
                try tx.all(Engine.Run.self, where: "project = 'shop' AND role = ?", [.text(role)], order: "createdAt, n").filter { run in
                    try item == nil || tx.get(Engine.Execution.self, run.execution)?.item == item
                }
            }) ?? []
        }

        func wakes(_ role: String, _ item: String) -> [String] {
            ((try? Store.open(p).read { try $0.all(Engine.Wake.self, where: "project = 'shop' AND role = ? AND item = ?", [.text(role), .text(item)], order: "requestedAt, rowid") }) ?? [])
                .map { "\($0.reason) \($0.state.rawValue)\($0.holdReason.map { "(\($0))" } ?? "")" }
        }

        /// What it did, to read when a case is red.
        var said: String {
            let lines = { (name: String) in ((try? String(contentsOfFile: self.c.home + "/" + name, encoding: .utf8)) ?? "").split(separator: "\n").suffix(12).joined(separator: "\n") }
            return "agent:\n\(lines("agent.said"))\nserve:\n\(lines("serve.log"))"
        }

        /// Watches for so long, and says the runs of a role on a piece of work that began in it.
        func watch(_ seconds: TimeInterval, _ role: String, _ item: String? = nil) -> [Engine.Run] {
            let before = Set(runs(role, item).map(\.id))
            usleep(UInt32(seconds * 1_000_000))
            return runs(role, item).filter { !before.contains($0.id) }
        }
    }

    static func with(_ t: Assertions, starts: Bool = true, busyResetsIn: Int? = nil, quota: Bool = false, _ body: (Box) throws -> Void) {
        guard let box = Box(t, starts: starts, busyResetsIn: busyResetsIn, quota: quota) else { return }
        do { try body(box) } catch { t.fail("threw: \(error)") }
    }

    static func line(_ runs: [Engine.Run]) -> String {
        runs.map { "\($0.id) \($0.state.rawValue)\($0.errorCode.map { " " + $0 } ?? "")" }.joined(separator: ", ")
    }

    /// Runs of qa on a piece of work, once the person has given it and what it waits for has ended.
    static func given(_ b: Box, _ item: String, waitsFor other: String? = nil) {
        b.serve()
        if let other { b.person(["work", "depends", "--item", item, "--on", other]) }
        b.person(["work", "assign", "--item", item, "--to", "qa"])
        if let other {
            usleep(3_000_000)
            b.c.close(other)
        }
    }

    static let suite = TestSuite("lampd: the brakes, with real processes and an agent that always fails", [

        // The collaudo box on 193e76cd: a role's transient failure, its retry counting down; the role-error card
        // was in the Registro ten seconds after, and in no row of `lampd inbox --json` a quarter of an hour later,
        // held for the director's window as any other problem of a role's.
        // theirs: server/src/services/heartbeat/agent-status.ts#settledStatus (a failed run puts the agent in error,
        // whatever is scheduled after it) and server/src/services/attention.ts (agent_error_alert while agents.status = 'error',
        // no window) at dadbc495
        TestCase("E-T8: a transient failure, its retry counting down: the role's error card is in the person's Inbox at once, beside the countdown, never held for the director") { t in
            with(t, busyResetsIn: 600) { b in
                b.person(["retries", "on"])
                given(b, "c22")
                let card = { RegistroStore(paths: b.p).state().all.first { $0.isOpen && $0.item.identityKey == "attention:role-error:shop/qa" } }
                guard b.c.until(60, { card() != nil }) else { return t.fail("no role-error card: \(line(b.runs("qa", "c22"))) \(b.said)") }
                let counting = b.runs("qa", "c22").contains { $0.state == .scheduled }
                t.expect(counting, "its retry counts down: \(line(b.runs("qa", "c22")))")
                let json = b.c.lampd(["inbox", "--json"]).out, rows = b.c.lampd(["inbox"]).out
                t.expect(json.contains(card()?.item.id ?? "?"), "in the Inbox's JSON at once: \(json.prefix(1200))")
                t.expect(rows.contains(card()?.item.title ?? "?"), "in its rows: \(rows)")
            }
        },

        // The collaudo box on b17a0c1e: dev's automatic retry of e18 queued and braked for 50 minutes; the
        // person gave dev m08d, whose wake was held «behind» it, and dev did not run at all.
        // theirs: another issue is a run of its own; the brake defers only that issue's automatic wake (dadbc495).
        TestCase("E-W25: a role's automatic retry of one piece of work, braked by the spacing, holds no slot: what the person gives it next starts at once") { t in
            with(t) { b in
                let now = Date()
                // a21 is dev's work, given a while back and read by the run that failed.
                _ = WorkCommand.run(["assign", "--item", "a21", "--to", "dev"], paths: b.p, caller: .person, now: now - 60)
                try Store.open(b.p).write { tx in
                    _ = try tx.query("UPDATE wakes SET state = 'delivered' WHERE item = 'a21'")
                    try tx.set(RetrySwitch.name, to: "on", by: "person")
                    for (id, state, at) in [("w0", RunState.failed, now - 90), ("w1", RunState.failed, now - 30), ("w2", RunState.queued, now)] {
                        var record = TaskRecord(id: id, spec: RunSuite.spec(b.p, id), origin: .auto, team: .init(project: "shop", role: "dev"), status: state == .queued ? .ready : .failed, at: at)
                        record.item = "a21"
                        record.spec.folder = b.c.folder
                        try tx.put(record)
                        var row = Engine.Run(execution: id, n: 1, project: "shop", role: "dev", state: state, unit: "lampboard-task-\(id)", account: "a", at: at)
                        row.queuedAt = at
                        if state != .queued { row.launchedAt = at; row.startedAt = at; row.endedAt = at + 5 }
                        try tx.insert(row)
                        if state != .queued { try tx.note(run: row.id, kind: RetryDesk.automaticKind, sourceEvent: RetryDesk.automaticKind, by: "check") }
                        let wake = WakeDesk.make(.init(project: "shop", role: "dev"), .blockersResolved, source: .automation, item: "a21", by: .lampd, "work", key: "dependency:a21:\(id)", at: at)
                        try tx.insert(wake)
                        try WakeDesk.attach(tx, wake, to: row.id)
                    }
                }
                b.serve()
                b.person(["work", "assign", "--item", "b21", "--to", "dev"])
                t.expect(b.c.until(20) { b.runs("dev", "b21").contains { $0.startedAt != nil || $0.state.isEnded } },
                         "the person's work goes: \(line(b.runs("dev"))) \(b.runs("dev").map { $0.detail ?? "" }) \(b.wakes("dev", "b21"))\n\(b.said)")
                t.expectEqual(b.runs("dev", "a21").last?.state, .queued, "the braked retry still waits its time: \(line(b.runs("dev", "a21")))")
            }
        },

        // The collaudo box on 472cc8cf: 13 runs of qa in two minutes, one every 8 s, each «released»,
        // each admitted work.automatic: what the person gave, and what it waited for ended, went again
        // at once after every run that failed before its agent did anything.
        // Theirs says why the breaker is there: «one production task ran 11,000+ failed runs this way».
        // theirs: server/src/services/recovery/dependency-wake-circuit-breaker.ts#decideDependencyWakeCircuit at dadbc495
        TestCase("E-W19 storm: what it waited for ended, its role's run fails; retries off, no second run of it in 30 s") { t in
            with(t, starts: false) { b in
                given(b, "a20", waitsFor: "b20")
                let storm = b.watch(30, "qa", "a20")
                t.expect(!storm.isEmpty, "it ran once: \(b.wakes("qa", "a20"))\n\(b.said)")
                t.expect(storm.count <= 1, "\(storm.count) runs of qa on a20 in 30 s: \(line(storm))\n\(b.wakes("qa", "a20"))")
                t.expect(b.wakes("qa", "a20").allSatisfy { $0.hasSuffix("held(retry_off)") }, "what woke it waits for the person: \(b.wakes("qa", "a20"))")
            }
        },

        TestCase("E-W19: a role's run that fails and says its work waits again for what has ended: woken by nothing, retries off") { t in
            with(t) { b in
                given(b, "a20", waitsFor: "b20")
                let runs = b.watch(30, "qa", "a20")
                t.expectEqual(runs.count, 1, "\(line(runs))\n\(b.wakes("qa", "a20"))\n\(b.said)")
                t.expect(b.said.contains("a20 waits for b20"), b.said)
            }
        },

        // E-R7, D410: the unchanged refusal's back-off is retries'; off, nothing of it starts by itself, the person's word does.
        TestCase("could_not_start, retries off: not tried again by itself; what woke it waits for the person, whose word goes") { t in
            with(t, starts: false) { b in
                given(b, "c22")
                let runs = b.watch(30, "qa", "c22")
                t.expectEqual(runs.map { $0.errorCode ?? "-" }, ["could_not_start"], "\(line(runs))\n\(b.wakes("qa", "c22"))")
                t.expect(b.wakes("qa", "c22").allSatisfy { $0.hasSuffix("held(retry_off)") }, "\(b.wakes("qa", "c22"))")
                let at = Date()
                try RegistroStore(paths: b.p).append([RegistroEvent(at: at, .said(item: "c22", message: ItemMessage(id: "m-go-on", by: "you", text: "Please go on.", at: at), back: nil))])
                t.expect(b.c.until(30) { b.runs("qa", "c22").filter { $0.state != .scheduled }.count >= 2 }, "the person's word went: \(line(b.runs("qa", "c22")))\n\(b.wakes("qa", "c22"))")
            }
        },

        // A spawn error is theirs a bootstrap failure, providerWorkStarted false, and its lane the preparation's.
        // theirs: server/src/adapters/process/execute.ts#executeProcess at dadbc495
        // theirs: server/src/services/heartbeat/retries.ts#usesServerRestartLane at dadbc495
        // E-R7 (the live sweep's red, b2 on 2087e03e): refused again in the same words, the state did not change: two minutes, not thirty seconds.
        // theirs: server/src/services/recovery/assigned-work-sweep.ts#refusalsInState at dadbc495
        TestCase("could_not_start, retries on: the preparation lane: tried again at once, then, refused the same way, two minutes after; never at every look") { t in
            with(t, starts: false) { b in
                b.person(["retries", "on"])
                given(b, "c22")
                let runs = b.watch(20, "qa", "c22")
                let ran = runs.filter { $0.state != .scheduled }
                t.expectEqual(ran.map { $0.errorCode ?? "-" }, ["could_not_start", "could_not_start"], "the first, and once at once: \(line(runs))")
                t.expectEqual(ran.last?.lane, .preparation, "\(line(runs))")
                let next = runs.first { $0.state == .scheduled }
                t.expectEqual(next?.lane, .preparation, "\(line(runs))")
                let wait = next.flatMap { run in run.notBefore.map { $0.timeIntervalSince(run.createdAt) } } ?? 0
                t.expect(wait >= 119 && wait <= 121, "two minutes, an unchanged refusal's: \(wait)")
            }
        },

        // The live box on 2087e03e: the Nous agent's server answered 429, its run failed «busy» with
        // resetsAt +30 s; the person's word after it made a run that stayed queued for ten minutes,
        // through looks, a restart, a grant revoked, and said nowhere why.
        // theirs: server/src/services/heartbeat/retries.ts (a provider's limit waits until its reset, then the run goes) at dadbc495
        TestCase("a provider's 429, retries off: the person's word after it starts its run once the limit resets, never held by the automatic brake; while it waits it says why") { t in
            // The stand-in is written before its grant is: a changed agent is another agent (D262).
            with(t, busyResetsIn: 8) { b in
                given(b, "c22")
                t.expect(b.c.until(30) { b.runs("qa", "c22").contains { $0.state.isEnded } }, "the first run ended: \(line(b.runs("qa", "c22")))\n\(b.said)")
                t.expectEqual(b.runs("qa", "c22").first?.state, .failed, line(b.runs("qa", "c22")))
                // The person's word, as the Mac or `item say` at the box door writes it.
                let at = Date()
                try RegistroStore(paths: b.p).append([RegistroEvent(at: at, .said(item: "c22", message: ItemMessage(id: "m-go-on", by: "you", text: "Please go on.", at: at), back: nil))])
                let say = "you: Please go on."
                var why: String?
                let went = b.c.until(60) {
                    if let waiting = b.runs("qa", "c22").first(where: { $0.state == .queued }) {
                        let said = b.person(["task", "list"])
                        why = said.split(separator: "\n").first { $0.contains(waiting.execution) && $0.contains("wait") }.map(String.init) ?? why
                    }
                    return b.runs("qa", "c22").contains { $0.state == .succeeded }
                }
                t.expect(went, "the person's run went once the limit reset: \(say)\n\(line(b.runs("qa", "c22")))\n\(b.wakes("qa", "c22"))\n\(b.person(["task", "list"]))\n\(b.person(["work", "show", "--item", "c22"]))\n\(b.person(["item", "show", "--item", "c22"]))\n\(b.said)")
                t.expect(why?.contains("429") == true, "while it waited, its line said why: \(why ?? b.person(["task", "list"]))")
                // Not before the reset it was told: started then, it would only meet the limit again.
                let first = b.runs("qa", "c22").first, second = b.runs("qa", "c22").first { $0.state == .succeeded }
                if let ended = first?.endedAt, let started = second?.startedAt { t.expect(started.timeIntervalSince(ended) >= 6, "it waited for the reset: \(started.timeIntervalSince(ended)) s") }
            }
        },

        // The live box on 193e76cd: retries off, a piece of work whose run ended on the account's quota
        // was started again by itself at the reset, a dispatcher work.repair (red 6). D410: nothing starts
        // by itself after a failure while retries are off, a quota's included; the person's word does.
        TestCase("D410, red 6: retries off, a run ended on quota is not started again by itself at the reset, by no road; retries on takes it up") { t in
            with(t, busyResetsIn: 6, quota: true) { b in
                given(b, "c22")
                t.expect(b.c.until(30) { b.runs("qa", "c22").contains { $0.state.isEnded } }, "the first run ended: \(line(b.runs("qa", "c22")))\n\(b.said)")
                let after = b.watch(30, "qa", "c22")
                t.expect(after.isEmpty, "nothing by itself past the reset: \(line(after))\n\(b.wakes("qa", "c22"))")
                let repairs = (try? Store.open(b.p).read { try $0.query("SELECT run FROM runEvents WHERE kind = ?", [.text(RetryDesk.repairKind)]) }) ?? []
                t.expectEqual(repairs.count, 0, "no work.repair: \(repairs)")
                b.person(["retries", "on"])
                t.expect(b.c.until(30) { b.runs("qa", "c22").contains { $0.state == .succeeded } }, "the person's word takes it up: \(line(b.runs("qa", "c22")))\n\(b.wakes("qa", "c22"))")
            }
        },

        // D410: «With it off, all of them are written, held, and wait for the person»; on, they go.
        TestCase("D410: what a failed run left held while retries were off is taken up at the next look once the person says on, once") { t in
            with(t) { b in
                given(b, "a21")
                t.expect(b.c.until(30) { b.runs("qa", "a21").contains { $0.state.isEnded } && b.wakes("qa", "a21").allSatisfy { $0.hasSuffix("held(retry_off)") } },
                         "failed, its wakes held: \(b.wakes("qa", "a21"))\n\(b.said)")
                let before = b.runs("qa", "a21").count
                b.person(["retries", "on"])
                t.expect(b.c.until(20) { b.runs("qa", "a21").count > before }, "taken up: \(b.wakes("qa", "a21"))")
                let again = b.watch(20, "qa", "a21")
                t.expect(again.isEmpty, "once: its own failure is not taken up again by itself: \(line(again))")
            }
        },
    ])

    // theirs: server/src/services/recovery/task-automatic-attempts.ts#taskAutomaticAttempts at dadbc495
    // theirs: server/src/services/recovery/assigned-work-invariant.ts#CONTINUATION_CAP at dadbc495
    static let cap = TestSuite("lampd: a piece of work tried again and again", [
        // Red 11 (E-R6), box b2 on 2087e03e: the six starts of the hour came a flat two minutes apart.
        // theirs: server/src/services/recovery/assigned-work-invariant.ts#continuationAllowance at dadbc495
        TestCase("E-W19, E-T9, E-R6: a role whose run on a piece of work failed starts on it again by itself six times in an hour, 2, 4, 8, 15 and 15 minutes apart, whatever wakes it; the seventh waits") { t in
            WorkF.with(t) { p in
                CheckoutSuite.team(p, items: ["i1"])
                try Store.open(p).write { try $0.set(RoleSwitch.name(project: "shop"), to: RoleSwitch.on, by: "person") }
                _ = WorkCommand.run(["assign", "--item", "i1", "--to", "qa"], paths: p, caller: .person, now: t0)
                let m = RetrySuite.machine(p)
                m.control.other = .inactive
                // Each woken by what it waited for, which ended again: no repair, no card, lampd's own wake.
                func run(_ n: Int, state: RunState, at: TimeInterval) throws {
                    let id = "w\(n)"
                    try Store.open(p).write { tx in
                        var record = TaskRecord(id: id, spec: RunSuite.spec(p, id), origin: .auto, team: .init(project: "shop", role: "qa"), status: .ready, at: t0)
                        record.item = "i1"
                        try tx.put(record)
                        var row = Engine.Run(execution: id, n: 1, project: "shop", role: "qa", state: state, unit: "lampboard-task-\(id)", account: "a", at: t0 + at)
                        row.queuedAt = row.createdAt
                        if state != .queued { row.startedAt = row.createdAt; row.endedAt = row.createdAt + 5 }
                        try tx.insert(row)
                        if state != .queued { try tx.note(run: row.id, kind: RetryDesk.automaticKind, sourceEvent: RetryDesk.automaticKind, by: "check") }
                        let wake = WakeDesk.make(.init(project: "shop", role: "qa"), .blockersResolved, source: .automation, item: "i1", by: .lampd, "work",
                                                 key: "dependency:i1:\(n)", at: row.createdAt)
                        try tx.insert(wake)
                        try WakeDesk.attach(tx, wake, to: row.id)
                    }
                }
                func line() -> String { "\(m.runs().map { "\($0.id) \($0.state) \($0.errorCode ?? "") \($0.detail ?? "")" })" }
                func failed(_ n: Int, at: TimeInterval) throws {
                    try Store.open(p).write { try $0.query("UPDATE runs SET state = 'failed', startedAt = ?, endedAt = ? WHERE id = ?", [.text(EngineRowCodec.stamp(t0 + at)), .text(EngineRowCodec.stamp(t0 + at + 1)), .text("w\(n)#1")]) }
                }
                try run(1, state: .failed, at: 60)
                // Queued at `made`; the spacing after the start before it (each started a second past `goes`) lets it go at
                // `goes`: 2, 4, 8, 15, 15 minutes from start to start, as theirs spaces each attempt from the latest (E-R6).
                let plan: [(n: Int, made: TimeInterval, goes: TimeInterval)] = [(2, 120, 120), (3, 180, 240), (4, 300, 480), (5, 600, 960), (6, 1000, 1860), (7, 1900, 2760)]
                for (i, one) in plan.enumerated() {
                    try run(one.n, state: .queued, at: one.made)
                    if one.goes > one.made {
                        m.executor.dispatchDue(now: t0 + one.goes - 20, enabled: ["shop"])
                        t.expectEqual(m.launcher.units.count, i, "the \(one.n)th not before its spacing: \(line())")
                    }
                    m.executor.dispatchDue(now: t0 + one.goes + 1, enabled: ["shop"])
                    t.expectEqual(m.launcher.units.count, i + 1, "the \(one.n)th goes at its time: \(line())")
                    try failed(one.n, at: one.goes + 2)
                }
                try run(8, state: .queued, at: 2800)
                m.executor.dispatchDue(now: t0 + 3000, enabled: ["shop"])
                t.expectEqual(m.launcher.units.count, 6, "the seventh try in an hour waits")
                t.expectEqual(m.runs().first { $0.execution == "w8" }?.state, .queued, "waiting, not given up")
                m.executor.dispatchDue(now: t0 + 121 + 3600 + 1, enabled: ["shop"])
                t.expectEqual(m.launcher.units.count, 7, "when the oldest leaves the hour")
            }
        },

        // Red 3, its core shape (box 1, ceo): eleven starts by itself in the hour held the run the person's
        // answer and assignment had joined, for up to an hour. D329: the person's word waiting behind it, the role goes now.
        TestCase("D329, red 3: the hour's cap full of starts by itself, a run that carries the person's answer or assignment starts now; one that carries none waits, and says why") { t in
            WorkF.with(t) { p in
                CheckoutSuite.team(p, items: ["i1"])
                try Store.open(p).write { try $0.set(RoleSwitch.name(project: "shop"), to: RoleSwitch.on, by: "person") }
                _ = WorkCommand.run(["assign", "--item", "i1", "--to", "qa"], paths: p, caller: .person, now: t0)
                let m = RetrySuite.machine(p)
                m.control.other = .inactive
                try Store.open(p).write { tx in
                    // Six starts by itself of qa's on i1 this hour, each a card's.
                    for n in 1...6 {
                        let id = "c\(n)"
                        var record = TaskRecord(id: id, spec: RunSuite.spec(p, id), origin: .auto, team: .init(project: "shop", role: "qa"), status: .done, at: t0)
                        record.item = "i1"
                        try tx.put(record)
                        var row = Engine.Run(execution: id, n: 1, project: "shop", role: "qa", state: .succeeded, unit: "lampboard-task-\(id)", account: "a", at: t0 + Double(n) * 60)
                        row.startedAt = row.createdAt; row.endedAt = row.createdAt + 5
                        try tx.insert(row)
                        try tx.note(run: row.id, kind: RetryDesk.cardKind, sourceEvent: RetryDesk.cardKind, by: "check")
                    }
                    for (id, reason, by) in [("held", WakeReason.problemBack, RewakeThrottle.Actor.lampd), ("answer", .personAnswered, .lampd), ("given", .assigned, .person)] {
                        var record = TaskRecord(id: id, spec: RunSuite.spec(p, id), origin: .auto, team: .init(project: "shop", role: "qa"), status: .ready, at: t0)
                        record.item = "i1"
                        try tx.put(record)
                        var row = Engine.Run(execution: id, n: 1, project: "shop", role: "qa", state: .queued, unit: "lampboard-task-\(id)", account: "a", at: t0 + 600)
                        row.queuedAt = row.createdAt
                        try tx.insert(row)
                        let wake = WakeDesk.make(.init(project: "shop", role: "qa"), reason, source: .automation, item: "i1", by: by, by == .person ? "you" : WakeDesk.cardActor,
                                                 key: "k-\(id)", at: row.createdAt)
                        try tx.insert(wake)
                        try WakeDesk.attach(tx, wake, to: row.id)
                    }
                }
                func state(_ id: String) -> RunState? { m.runs().first { $0.execution == id }?.state }
                // One at a time per role: the first that may go goes; the next goes once it has ended.
                for k in 0..<3 {
                    m.executor.dispatchDue(now: t0 + 700 + Double(k) * 10, enabled: ["shop"])
                    try Store.open(p).write { try $0.query("UPDATE runs SET state = 'succeeded', startedAt = ?1, endedAt = ?1 WHERE state IN ('launching', 'launched', 'running')", [.text(EngineRowCodec.stamp(t0 + 701 + Double(k) * 10))]) }
                }
                t.expectEqual(state("answer"), .succeeded, "the person's answer goes now: \(m.runs().map { "\($0.id) \($0.state)" })")
                t.expectEqual(state("given"), .succeeded, "the person's assignment goes now")
                t.expectEqual(state("held"), .queued, "a card's own start waits for the hour")
                let line = m.executor.waitingLines(now: t0 + 730).joined(separator: "\n")
                t.expect(line.contains("held#1") && line.contains("started by itself"), "and says why: \(line)")
            }
        },

        // Red 6, the live box on 193e76cd: retries off, a piece of work whose run ended on quota was started
        // again at the reset by a dispatcher work.repair. Whatever road queued it, the launch is the one door.
        TestCase("D410, red 6: retries off, a repair of failed work queued by any road (a card of lampd's, recovery, a limit's reset) is not launched; held for the person; retries on, it goes") { t in
            WorkF.with(t) { p in
                CheckoutSuite.team(p, items: ["i1"])
                try Store.open(p).write { try $0.set(RoleSwitch.name(project: "shop"), to: RoleSwitch.on, by: "person") }
                _ = WorkCommand.run(["assign", "--item", "i1", "--to", "qa"], paths: p, caller: .person, now: t0)
                let m = RetrySuite.machine(p)
                m.control.other = .inactive
                try Store.open(p).write { try $0.set(RetrySwitch.name, to: "off", by: "person") }
                try Store.open(p).write { tx in
                    for (id, state) in [("q1", RunState.failed), ("q2", RunState.queued)] {
                        var record = TaskRecord(id: id, spec: RunSuite.spec(p, id), origin: .auto, team: .init(project: "shop", role: "qa"), status: .ready, at: t0)
                        record.item = "i1"
                        try tx.put(record)
                        var row = Engine.Run(execution: id, n: 1, project: "shop", role: "qa", state: state, unit: "lampboard-task-\(id)", account: "a", at: t0 + (id == "q1" ? 0 : 60))
                        row.queuedAt = row.createdAt
                        if state != .queued {
                            row.startedAt = row.createdAt; row.endedAt = row.createdAt + 5
                            row.failure = TaskFailure(code: .quota, detail: "usage limit reached", resetsAt: t0 + 30)
                        }
                        try tx.insert(row)
                    }
                    // What a card of lampd's woke it for: the limit's card closed at the reset.
                    let wake = WakeDesk.make(.init(project: "shop", role: "qa"), .problemBroken, source: .automation, item: "i1", by: .lampd, WakeDesk.cardActor, key: "card:i1", at: t0 + 60)
                    try tx.insert(wake)
                    try WakeDesk.attach(tx, wake, to: "q2#1")
                }
                m.executor.dispatchDue(now: t0 + 61, enabled: ["shop"])
                t.expectEqual(m.launcher.units.count, 0, "not launched: \(m.runs().map { "\($0.id) \($0.state) \($0.errorCode ?? "")" })")
                t.expectEqual(m.runs().first { $0.execution == "q2" }?.errorCode, TaskExecutor.retriesOffCode)
                let held = (try? Store.open(p).read { try $0.all(Engine.Wake.self, where: "idempotencyKey = 'card:i1'") }) ?? []
                t.expectEqual(held.map { $0.holdReason ?? $0.state.rawValue }, [WakeAdmission.Hold.retryOff.rawValue], "what woke it waits for the person")
            }
        },

        // theirs: server/src/__tests__/heartbeat-issue-liveness-escalation.test.ts › heartbeat issue graph liveness escalation › wakes again once the failure backoff has passed
        TestCase("E-W19, D410: retries off, a role whose run failed after what it waited for ended is not woken by it again, at 1, 5 or 25 minutes; the person's word on asks once") { t in
            WorkCausesSuite.with(t, automatic: false) { s in
                _ = s.person(["assign", "--item", "b", "--to", "cto", "--backlog"])
                WorkCausesSuite.waiting(s, "a", "qa", on: ["b"], by: "shop/ceo")
                s.close("b")
                try Store.open(s.p).write { try $0.query("UPDATE work SET state = 'todo' WHERE item = 'b'") }
                func count() -> Int { WorkCausesSuite.resolved(s, "qa").count }
                var seen = 0, starts = 0
                let begun = s.now
                // Every ten seconds for two hours: each run fails, and another says it waits again.
                while s.now < begun + 7200 {
                    s.now += 10
                    s.m.look(s.now)
                    guard count() > seen else { continue }
                    seen = count()
                    starts += 1
                    try Store.open(s.p).write { tx in
                        try tx.query("UPDATE wakes SET state = 'cancelled' WHERE role = 'qa' AND state <> 'cancelled'")
                        try tx.query("UPDATE runs SET state = 'cancelled' WHERE role = 'qa' AND state IN ('queued', 'launching', 'launched')")
                        let id = "f\(seen)"
                        var row = Engine.Execution(id: id, origin: "auto", status: "failed", spec: ExecutorSuite.spec(s.p, id: id), createdAt: s.now, updatedAt: s.now)
                        row.project = "shop"; row.role = "qa"; row.item = "a"
                        try tx.insert(row)
                        var run = Engine.Run(execution: id, n: 1, project: "shop", role: "qa", state: .failed, unit: id, account: "a", at: s.now)
                        // Ended after what it waited for did, as a run woken by it.
                        run.startedAt = s.now
                        run.endedAt = s.now + 1
                        try tx.insert(run)
                        try tx.query("UPDATE work SET state = 'blocked' WHERE item = 'a'")
                        try tx.fact("a", [("blockedAt", .text(EngineRowCodec.stamp(s.now))), ("blockedBy", .text("shop/ceo"))])
                    }
                }
                t.expectEqual(starts, 1, "woken once, by what ended; its failure waits for the person: \(WorkCausesSuite.resolved(s, "qa"))")
                s.put(RetrySwitch.name)
                s.m.executor.brakes = Set(RetrySwitch.Brake.allCases)
                s.now += 10
                s.m.look(s.now)
                t.expectEqual(count(), seen + 1, "on: asked again, its wait long past")
            }
        },

        // The live box on dc072100 (E-R6): dev on a clock of a minute, every run of it on r6c failed; its starts
        // by itself came 09:14:58, 09:17:00, 09:19:01, 09:21:02, 09:23:02: a role's two minutes, never 2, 4, 8, 15.
        // theirs: server/src/services/recovery/assigned-work-invariant.ts#continuationAllowance at dadbc495
        TestCase("E-R6: a role on a clock of a minute, whose every run on its piece of work fails: the starts its clock carries onto it are spaced 2, 4, 8 minutes, never a flat two") { t in
            WorkWakesSuite.with(t) { s in
                _ = s.person(["timer", "--project", "shop", "--role", "qa", "--every", "1"])
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                var launched: [Engine.Run] = []
                for _ in 0..<80 where launched.count < 5 {
                    s.look(15)
                    launched += s.m.runs().filter { $0.role == "qa" && $0.state == .launched }
                    _ = s.runAll(failure: #"{"category":"other","detail":"the box said no","resetsAt":null}"#)
                }
                // Theirs spaces each from the attempt before it (continuationAllowance: spacingWindow[0], the latest, plus
                // 2·2ⁿ⁻¹ minutes), an attempt being a start: 2, 4, 8 minutes between the starts after the role's first two
                // (the person's assignment, then the role's two minutes). Live on b17a0c1e: 2, 2, 4, 6, from the run's making.
                let gaps = zip(launched.dropFirst(), launched).map { Int((($0.launchedAt ?? .distantPast).timeIntervalSince($1.launchedAt ?? .distantPast) / 60).rounded()) }
                t.expect(gaps.count == 4 && gaps[1] >= 2 && gaps[2] >= 4 && gaps[3] >= 8, "spaced from the start before: \(gaps) minutes between starts \(s.runs("qa")) \(s.wakes("qa"))")
            }
        },
    ])
}

extension CostCircuit {
    /// The item closed in the Registro, as the person or a role's word would.
    func close(_ item: String) { try? RegistroStore(paths: paths).append([RegistroEvent(at: Date(), .resolved(item: item, by: "dev", result: nil))]) }
}
