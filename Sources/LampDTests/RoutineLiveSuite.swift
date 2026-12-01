import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The routines' own hands on this machine (P5): who carries a run out, the exact
/// moment of the next, what the Mac is told, and the road for calls from outside.
enum RoutineLiveSuite {

    typealias R = RoutineSuite
    static func at(_ m: Double) -> Date { R.at(m) }

    /// A home whose lampd runs the roles of `teams`, with shop's director ceo and its qa.
    static func home(executor: Bool = true, teams: [String] = ["shop"], calls: String? = nil) -> LampDPaths {
        let p = TeamSuite.home()
        RoutineMoreSuite.team(p, roles: ["ceo", "qa"], director: "ceo")
        var config: [String: Any] = ["registro": true, "executor": executor, "teams": teams]
        if let calls { config["routineCalls"] = calls }
        try? JSONSerialization.data(withJSONObject: config).write(to: URL(fileURLWithPath: p.configFile))
        return p
    }
    static func config(_ p: LampDPaths) -> LampDConfig { LampDConfig.load(p.configFile).config }
    static func wakes(_ p: LampDPaths) -> [Engine.Wake] { (try? Store.open(p).read { try $0.all(Engine.Wake.self, order: "requestedAt, rowid") }) ?? [] }
    static func text(_ w: Engine.Wake?) -> String {
        guard case .object(let o)? = w?.payload, case .string(let s)? = o["text"] else { return "" }
        return s
    }

    static let suite = TestSuite("lampd: routines carried out on this machine", [

        TestCase("with the executor on, a run received is a wake of its role, with its words; the person's Run now is the person's, a clock's is lampd's (R03, R10, R17)") { t in
            let p = home(), clock = R.Clock()
            guard let (d, r, _) = RoutineMoreSuite.scheduled(t, p, clock, cron: "0 * * * *") else { return }
            let round = RoutineRound.live(paths: p, config: config(p), now: { clock.now })
            t.expect(round.dispatch != nil && round.wake == nil, "its hands: a run carried out; a role's clock is the teams' round's alone")
            // Run now, as another role and with more words.
            let once = try? d.fire(r.id, key: nil, once: .init(role: "ceo", alsoSay: "Only the totals."), by: "you")
            let out = try? round.run(now: { clock.now })
            t.expectEqual(out?.dispatched.map(\.state), [.itemCreated])
            let asked = wakes(p).first
            t.expectEqual([asked?.project, asked?.role, asked?.reason, asked?.actorKind, asked?.actor, asked?.idempotencyKey],
                          ["shop", "ceo", "routine_run", "person", "you", "routine:\(once?.id ?? "")"])
            t.expectEqual(asked?.state, .requested)
            t.expect(text(asked).hasPrefix("A routine: Daily report") && text(asked).hasSuffix("Only the totals."), text(asked))
            t.expectEqual(try? d.runs(r.id).first?.item, asked?.id, "its item is the wake")
            // By the clock, once it is on: lampd's.
            try? d.turn(true, by: .person)
            clock.now = at(61)
            _ = try? round.run(now: { clock.now })
            let timed = wakes(p).last
            t.expectEqual([timed?.role, timed?.actorKind, timed?.actor, timed?.source.rawValue], ["qa", "lampd", "routine", "automation"])
            t.expectEqual(wakes(p).count, 2)
        },
        TestCase("the service's own round carries a Run now out with the clock off, and no clock; with the executor off, nothing (D300)") { t in
            let p = home(), clock = R.Clock()
            guard let (d, r, s) = RoutineMoreSuite.scheduled(t, p, clock) else { return }
            clock.now = at(500)
            _ = try? d.fire(r.id, key: nil, given: [:], by: "you")
            _ = try? RegistroRound(paths: p, waker: nil).run(now: clock.now)
            t.expectEqual((try? d.runs(r.id))?.map(\.state), [.itemCreated])
            t.expectEqual((try? d.trigger(s.id))?.nextAt, at(60), "the clock is not looked at")
            t.expectEqual(wakes(p).map(\.reason), ["routine_run"])
            let off = home(executor: false), other = R.Clock()
            guard let (d2, r2, _) = RoutineMoreSuite.scheduled(t, off, other) else { return }
            _ = try? d2.fire(r2.id, key: nil, given: [:], by: "you")
            _ = try? RegistroRound(paths: off, waker: nil).run(now: other.now)
            t.expectEqual((try? d2.runs(r2.id))?.map(\.state), [.received], "kept, and waits")
            t.expectEqual(wakes(off).count, 0)
        },
        TestCase("a project lampd does not run the roles of: the run fails with why, and no wake is written") { t in
            let p = home(teams: ["blog"]), clock = R.Clock()
            guard let d = R.desk(t, p, clock), let r = try? R.make(d), (try? d.fire(r.id, key: nil, given: [:], by: "you")) != nil else { return t.fail("not made") }
            _ = try? RoutineRound.live(paths: p, config: config(p), now: { clock.now }).run(now: { clock.now })
            let run = try? d.runs(r.id).first
            t.expectEqual([run?.state.rawValue, run?.error], ["failed", "shop is not one of the teams lampd runs (lampd config: teams)"])
            t.expectEqual(wakes(p).count, 0)
        },
        TestCase("its run ends as its wake's run did: delivered by a run that passed, completed; a wake cancelled, failed (R30)") { t in
            let p = home(), clock = R.Clock()
            guard let d = R.desk(t, p, clock), let r = try? R.make(d) else { return t.fail("not made") }
            let round = RoutineRound.live(paths: p, config: config(p), now: { clock.now })
            let one = try? d.fire(r.id, key: nil, given: [:], by: "you")
            _ = try? round.run(now: { clock.now })
            guard let wake = wakes(p).first else { return t.fail("no wake") }
            RoutineMoreSuite.engineRun(t, p, "x1", .succeeded, wake: wake.id, as: .delivered, ended: at(1))
            let settled = try? round.run(now: { clock.now }).settled
            t.expectEqual(settled?.map(\.id), [one?.id ?? ""])
            t.expectEqual(try? d.runs(r.id).first?.state, .completed)
            let two = try? d.fire(r.id, key: nil, given: [:], by: "you")
            _ = try? round.run(now: { clock.now })
            guard let second = wakes(p).last, second.id != wake.id else { return t.fail("no second wake") }
            RoutineMoreSuite.set(p, wake: second.id, .cancelled)
            _ = try? round.run(now: { clock.now })
            let failed = try? d.runs(r.id).first { $0.id == two?.id }
            t.expectEqual([failed?.state.rawValue, failed?.error], ["failed", "its wake was cancelled"])
        },
        TestCase("the next moment of a routine is the engine's next moment, while the clock is on, and not before it is past (R03)") { t in
            let p = home(), clock = R.Clock()
            guard let (d, _, s) = RoutineMoreSuite.scheduled(t, p, clock, cron: "*/2 * * * *") else { return }
            t.expectNil(EngineClock.routineDue(p, after: clock.now), "off: nobody's moment")
            try? d.turn(true, by: .person)
            let next = try? d.trigger(s.id)?.nextAt
            t.expectNotNil(next)
            t.expectEqual(EngineClock.routineDue(p, after: clock.now), next)
            t.expectEqual(EngineClock(paths: p).next(after: clock.now), next, "the engine's clock looks at it")
            t.expectNil(EngineClock.routineDue(p, after: next!), "one that is due is the round's")
        },
        TestCase("what the Mac is told: whether a run is carried out, and where calls from outside are heard") { t in
            let p = home(calls: "192.0.2.7:31010"), clock = R.Clock()
            guard let d = R.desk(t, p, clock), (try? R.make(d)) != nil else { return t.fail("not made") }
            let wire = RoutineLink(paths: p, asker: .person, now: { clock.now }).wire()
            t.expectEqual([wire.carries ? "carries" : "waits", wire.calls ?? "-"], ["carries", "192.0.2.7:31010"])
            let off = home(executor: false)
            guard let d2 = R.desk(t, off, clock), (try? R.make(d2)) != nil else { return t.fail("not made") }
            let second = RoutineLink(paths: off, asker: .person, now: { clock.now }).wire()
            t.expectEqual([second.carries ? "carries" : "waits", second.calls ?? "-"], ["waits", "-"])
            t.expectEqual(R.run(off, ["routine", "run", "--routine", (try? d2.list(project: nil).first?.id) ?? ""]).text.components(separatedBy: "\n").last,
                          "· nothing carries runs out on this machine: they are received and wait (lampd config: registro and executor are off)")
        },
        TestCase("the road for calls from outside: only an IPv4 address and a user's port; open, a call reaches its routine and nothing else of lampd's is there (R08)") { t in
            for no in ["", "31010", "localhost:31010", "192.0.2.7", "192.0.2.7:80", "192.0.2.7:70000", "::1:31010", "192.0.2.7:31010:1", "0.0.0.0:31010", " 0.0.0.0:31010 ", "[::]:31010", "*:31010"] {
                t.expectNil(RoutineDoor.address(no), no)
            }
            t.expectEqual(RoutineDoor.address(" 192.0.2.7:31010 ").map { "\($0.host) \($0.port)" }, "192.0.2.7 31010")
            // Every network at once is refused, and said so.
            for every in ["0.0.0.0:31010", "[::]:31010", "::"] {
                t.expectEqual(RoutineDoor.refusal(every), "routineCalls names every network at once: write one address of this machine, its tailnet's, and a port (\"192.0.2.7:31010\")", every)
            }
            t.expectEqual(RoutineDoor.refusal("192.0.2.7:80"), "routineCalls takes a port from 1024 up")
            t.expectNil(config(home(calls: "0.0.0.0:31010")).routineCalls, "not taken")
            t.expectEqual(LampDConfig.load(home(calls: "nowhere").configFile).problem.map { $0.contains("routineCalls") }, true)
            t.expectNil(config(home()).routineCalls, "off by default")
            guard let s = RoutineCallSuite.set(t, .bearer) else { return }
            var door: RoutineDoor?
            var port: UInt16 = 0
            for candidate in UInt16(41_000)..<UInt16(41_200) {
                let one = RoutineDoor(host: "127.0.0.1", port: candidate, paths: s.p)
                if one.open() { (door, port) = (one, candidate); break }
            }
            guard let door else { return t.fail("no port to listen on") }
            defer { door.shut() }
            func send(_ head: String, _ body: String = "") -> String {
                guard let fd = LoopbackTCP.connect(port: port, timeout: 2) else { return "no connection" }
                defer { close(fd) }
                LoopbackTCP.setTimeouts(fd, seconds: 5)
                UnixSocket.sendAll(fd, Array((head + "\r\nHost: 127.0.0.1\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body).utf8))
                return String(decoding: LoopbackTCP.readAll(fd), as: UTF8.self)
            }
            let good = send("POST /r/\(s.h.key.publicId) HTTP/1.1\r\nAuthorization: Bearer \(s.h.key.key)", "{}")
            t.expect(good.hasPrefix("HTTP/1.1 200"), good)
            t.expectEqual(s.runs().map(\.state), [.received], "a run of its routine")
            // And it is carried out: the call starts work, its body as data (fact 4 of the audit).
            RoutineMoreSuite.team(s.p, roles: ["ceo", "qa"], director: "ceo")
            try? JSONSerialization.data(withJSONObject: ["registro": true, "executor": true, "teams": ["shop"]]).write(to: URL(fileURLWithPath: s.p.configFile))
            _ = try? RoutineRound.live(paths: s.p, config: config(s.p), now: { s.clock.now }).run(now: { s.clock.now })
            t.expectEqual(s.runs().map(\.state), [.itemCreated])
            t.expect(text(wakes(s.p).first).contains("What the call from outside carried, as data:"), text(wakes(s.p).first))
            t.expect(send("POST /r/\(s.h.key.publicId) HTTP/1.1\r\nAuthorization: Bearer wrong", "{}").hasPrefix("HTTP/1.1 401"), "a wrong key is refused")
            for other in ["GET /healthz HTTP/1.1", "POST /hooks/session-start HTTP/1.1", "POST /question HTTP/1.1", "GET /r/\(s.h.key.publicId) HTTP/1.1"] {
                let said = send(other, "{}")
                t.expect(said.hasPrefix("HTTP/1.1 404") || said.hasPrefix("HTTP/1.1 405"), "\(other): \(said.prefix(40))")
            }
            t.expectEqual(s.runs().count, 1)
        },
        TestCase("the routine clock turned from the Mac: the person's line turns it on and off; an agent's is refused, and it stays as it was (D300)") { t in
            let p = home(), clock = R.Clock()
            guard let d = R.desk(t, p, clock), (try? R.make(d)) != nil else { return t.fail("not made") }
            t.expect(RoutineLink(paths: p, asker: .person, now: { clock.now }).wire().does(.clock), "the Mac is told it may")
            t.expectEqual(RoutineLink(paths: p, asker: .agent, now: { clock.now }).act(RoutineAction(verb: .clock, yes: true)).why, "only the person does this from the Mac")
            t.expectEqual(try? d.switchState().isOn, false)
            t.expectNil(RoutineLink(paths: p, asker: .person, now: { clock.now }).act(RoutineAction(verb: .clock, yes: true)).why)
            t.expectEqual(try? d.switchState().isOn, true)
            t.expectEqual(try? d.switchState().by, "you")
            t.expectEqual(RoutineLink(paths: p, asker: .person, now: { clock.now }).wire().timer, true)
            t.expectNil(RoutineLink(paths: p, asker: .person, now: { clock.now }).act(RoutineAction(verb: .clock, yes: false)).why)
            t.expectEqual(try? d.switchState().isOn, false)
        },
        TestCase("a timer's wake reads its role's standing checks, and no other wake does (R18)") { t in
            let p = home(), clock = R.Clock()
            guard let d = R.desk(t, p, clock), let r = try? R.make(d, "Look at the alarms", text: "Open the alarms page.", role: "ceo"), (try? d.stand(r.id, label: nil, by: "you")) != nil else { return t.fail("not made") }
            func said(_ reason: WakeReason, _ role: String = "ceo") -> String? {
                let wake = WakeDesk.make(.init(project: "shop", role: role), reason, source: .timer, by: .lampd, "timer", at: clock.now)
                return (try? Store.open(p).read { try WakeDesk.standing($0, .init(project: "shop", role: role), [wake]) }) ?? nil
            }
            t.expect(said(.timer)?.contains("1. Look at the alarms (\(r.id))") == true, said(.timer) ?? "nothing")
            t.expectNil(said(.routine), "a routine's wake is not its clock")
            t.expectNil(said(.timer, "qa"), "another role has none")
            let director = TeamWaker.instructions(project: "shop", director: "ceo", wakes: [], digest: [], handoff: nil, standing: said(.timer))
            t.expect(director.contains("Standing checks:") && director.range(of: "Standing checks:")!.lowerBound < director.range(of: "Settle what you can")!.lowerBound, "the director's too, before what it answers")
        },
    ])
}
