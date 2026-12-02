import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Ask-first with the real lampd (A-I30), retries off as they come: the collaudo on dc072100 saw the
/// person approve an action, the action run once, and the run that gave its outcome back to the role
/// cancelled «retries_off», its wake held retry_off. What came of the person's yes is the person's word.
enum AskFirstCircuitSuite {

    typealias Box = BrakesCircuitSuite.Box

    /// The stand-in: its first run asks for one action, then ends well; every run after only ends well.
    static func asking(_ c: CostCircuit) {
        let body = """
            #!/bin/bash
            export HOME='\(c.home)' LAMPBOARD_HOME='\(c.home)'
            spec=$(cat)
            echo "$(date +%s.%N) $LAMPBOARD_TASK_ID" >> '\(c.home)/agent.log'
            if [ ! -e '\(c.home)/asked' ]; then
              touch '\(c.home)/asked'
              printf '{"tool":"deploy","argv":["/bin/echo","deployed"],"cwd":"\(c.folder)","summary":"Ship it."}' | '\(c.binary)' action ask >> '\(c.home)/agent.said' 2>&1
            fi
            printf '{"id":"%s","outcome":"pass","text":"done","session":null,"tokens":{"input":30,"cacheWrite":0,"cacheRead":0,"output":5,"calls":1},"products":[],"costUsd":0}\\n' "$LAMPBOARD_TASK_ID"

            """
        _ = FileManager.default.createFile(atPath: c.home + "/bin/agent", contents: Data(body.utf8), attributes: [.posixPermissions: 0o755])
    }

    static func started(_ b: Box) -> Int {
        ((try? String(contentsOfFile: b.c.home + "/agent.log", encoding: .utf8)) ?? "").split(separator: "\n").count
    }

    static func actions(_ b: Box, _ state: String) -> [String] {
        ((try? Store.open(b.p).read { try $0.query("SELECT id FROM askFirstActions WHERE state = ?", [.text(state)]) }) ?? []).compactMap { $0["id"]?.text }
    }

    static func continuations(_ b: Box) -> [String] {
        ((try? Store.open(b.p).read { try $0.all(Engine.Wake.self, where: "reason = ?", [.text(WakeReason.continuationNeeded.rawValue)]) }) ?? [])
            .map { "\($0.role) \($0.state.rawValue)\($0.holdReason.map { "(\($0))" } ?? "")" }
    }

    static let suite = TestSuite("lampd: an ask-first action approved, with the real lampd (A-I30)", [

        TestCase("A-I30, retries off: the person approves, the action runs once, and its role is woken once with what came of it, never held as a repair") { t in
            guard let b = Box(t, stand: asking) else { return }
            ExecutorSuite.config(b.p, #"{"executor":true,"registro":true,"teams":["shop"],"probeInterval":1,"askFirst":true}"#)
            BrakesCircuitSuite.given(b, "c22")
            t.expect(b.c.until(40) { !actions(b, "pending").isEmpty }, "the run asked: \(b.said)")
            guard let id = actions(b, "pending").first else { return }
            var said = ""
            // Approved once lampd's look has sealed its card.
            t.expect(b.c.until(20) { said = b.person(["action", "approve", "--id", id]); return said.hasPrefix("[0]") }, said)
            t.expect(b.c.until(40) { actions(b, "executed") == [id] }, "it ran: \(b.person(["action", "show", "--id", id]))")
            let went = b.c.until(40) { started(b) >= 2 && b.runs("qa").filter { $0.state == .succeeded }.count >= 2 }
            t.expect(went, "its role was woken with it: \(BrakesCircuitSuite.line(b.runs("qa")))\n\(continuations(b))\n\(b.said)")
            t.expectEqual(continuations(b), ["qa delivered"])
            t.expect(!b.runs("qa").contains { $0.errorCode == TaskExecutor.retriesOffCode }, BrakesCircuitSuite.line(b.runs("qa")))
            usleep(3_000_000)
            t.expectEqual(started(b), 2, "once")
        },
    ])
}
