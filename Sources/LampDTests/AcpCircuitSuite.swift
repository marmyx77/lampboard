import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// A run on the ACP engine through the whole circuit, with the binary itself (E-E33, D405):
/// `lampd task start` by a person, the unit's `lampd task exec`, inside it `lampd task acp`
/// past the run's own gates, and a bridge that is a script (`FakeAcpBridge`). The engine is
/// lampd's default for the machine, as the person's lampd has it.
enum AcpCircuitSuite {

    static let suite = TestSuite("lampd: a run on ACP, the whole circuit", [
        TestCase("E-E33: a person's task runs on ACP by default, through task exec and task acp; the claude program is never run") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            let bridge = FakeAcpBridge.make()
            defer { try? FileManager.default.removeItem(atPath: bridge) }
            for name in [AcpBridge.program, "mode"] { try? FileManager.default.copyItem(atPath: bridge + "/" + name, toPath: m.home + "/bin/" + name) }
            let acp = [ClaudeEngine.machineVariable: "acp"]
            let script = "#!/bin/sh\necho ran >> '\(m.home)/calls'\n"
            _ = FileManager.default.createFile(atPath: m.home + "/bin/claude", contents: Data(script.utf8), attributes: [.posixPermissions: 0o755])
            let spec = TaskSpec(id: "acp", adapter: .claude, folder: m.home + "/work", instructions: "Tidy the notes.")
            let file = m.home + "/acp.json"
            _ = FileManager.default.createFile(atPath: file, contents: try? TaskContract.encoder.encode(spec))
            let began = m.call(["task", "start", "--spec", file], environment: acp)
            t.expectEqual(began.code, 0, began.out)
            let run = m.finished("acp")
            t.expectEqual(run?.outcome, .pass, run?.failure?.detail ?? "no run: \((try? String(contentsOfFile: m.home + "/unit.log", encoding: .utf8)) ?? "")")
            t.expectEqual(run?.evidence?.engine, "acp \(AcpBridge.version)")
            t.expectEqual(run?.session, FakeAcpBridge.session)
            let units = (try? String(contentsOfFile: m.home + "/units", encoding: .utf8)) ?? ""
            t.expect(units.contains("--setenv=\(ClaudeEngine.machineVariable)=acp"), "the machine's engine reaches its unit: \(units)")
            let methods = FakeAcpBridge.methods(m.home + "/bin")
            t.expectEqual(methods, ["initialize", "session/new", "session/set_mode", "session/prompt"])
            let prompt = (((FakeAcpBridge.params(m.home + "/bin", "session/prompt")?["prompt"] as? [[String: Any]])?.first)?["text"] as? String) ?? ""
            t.expect(prompt.hasPrefix("Tidy the notes."), prompt)
            t.expect(!FileManager.default.fileExists(atPath: m.home + "/calls"), "the claude program itself was not run: the bridge was")
        },
    ])
}
