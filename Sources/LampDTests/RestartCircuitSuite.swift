import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Red 3, its third shape (box b2): the machine killed hard while a role was mid-run, lampd started
/// again; the role's queued runs never started, through another restart. With real processes:
/// `lampd serve` itself, the units of a script `systemd-run`, and a stand-in that waits mid-run.
enum RestartCircuitSuite {

    typealias Box = BrakesCircuitSuite.Box

    /// The stand-in: it waits while `hold` is there, then ends well.
    static func waiting(_ c: CostCircuit) {
        let body = """
            #!/bin/bash
            spec=$(cat)
            echo "$(date +%s.%N) $LAMPBOARD_TASK_ID" >> '\(c.home)/agent.log'
            while [ -e '\(c.home)/hold' ]; do sleep 0.1; done
            printf '{"id":"%s","outcome":"pass","text":"done","session":null,"tokens":{"input":30,"cacheWrite":0,"cacheRead":0,"output":5,"calls":1},"products":[],"costUsd":0}\\n' "$LAMPBOARD_TASK_ID"

            """
        _ = FileManager.default.createFile(atPath: c.home + "/bin/agent", contents: Data(body.utf8), attributes: [.posixPermissions: 0o755])
    }

    static func started(_ b: Box) -> Int {
        ((try? String(contentsOfFile: b.c.home + "/agent.log", encoding: .utf8)) ?? "").split(separator: "\n").count
    }

    static let suite = TestSuite("lampd: started again after the machine went down (red 3)", [

        TestCase("red 3, third shape: killed hard while its role is mid-run, a run of it queued behind; lampd started again, the queued run starts") { t in
            // The stand-in is written before its grant is: a changed agent is another agent (D262).
            guard let b = Box(t, stand: waiting) else { return }
            _ = FileManager.default.createFile(atPath: b.c.home + "/hold", contents: Data())
            BrakesCircuitSuite.given(b, "c22")
            t.expect(b.c.until(30) { started(b) == 1 }, "qa's run is going: \(BrakesCircuitSuite.line(b.runs("qa", "c22")))\n\(b.said)")
            // The person's word while it runs: a run of qa's behind it.
            let at = Date()
            try? RegistroStore(paths: b.p).append([RegistroEvent(at: at, .said(item: "c22", message: ItemMessage(id: "m-more", by: "you", text: "One more thing.", at: at), back: nil))])
            t.expect(b.c.until(20) { b.runs("qa").contains { $0.state == .queued } || !b.wakes("qa", "c22").filter { $0.contains("held") }.isEmpty },
                     "something of qa's waits behind it: \(BrakesCircuitSuite.line(b.runs("qa")))\n\(b.wakes("qa", "c22"))")
            b.crash()
            try? FileManager.default.removeItem(atPath: b.c.home + "/hold")
            b.serve()
            let went = b.c.until(90) { started(b) >= 2 && b.runs("qa").contains { $0.state == .succeeded } }
            t.expect(went, "after the restart qa's waiting run started: \(BrakesCircuitSuite.line(b.runs("qa")))\n\(b.wakes("qa", "c22"))\n\(b.person(["task", "list"]))\n\(b.said)")
        },
    ])
}
