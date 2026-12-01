import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The whole circuit with real processes: `lampd` itself, a `systemd-run` that
/// is a script (it runs the unit's command, detached, and keeps its pid), and a
/// `claude` that is a script. No agent, no token, no network.
struct CostCircuit {
    let home: String
    let binary: String
    var paths: LampDPaths { LampDPaths.current(environment: ["HOME": home, "LAMPBOARD_HOME": home]) }
    var folder: String { home + "/work/shop" }

    static func make(_ t: Assertions) -> CostCircuit? {
        let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("LampD").path
        let binary = ProcessInfo.processInfo.environment["LAMPD_BIN"] ?? here
        guard FileManager.default.isExecutableFile(atPath: binary) else { t.fail("no lampd to run at \(binary): build the LampD product"); return nil }
        let c = CostCircuit(home: NSTemporaryDirectory() + "circuit-\(UUID().uuidString)", binary: binary)
        for dir in ["/bin", "/work/shop", "/.config/lampd", "/.claude", "/pids"] {
            try? FileManager.default.createDirectory(atPath: c.home + dir, withIntermediateDirectories: true)
        }
        _ = TaskRunnerSuite.script(in: c.home + "/bin", "systemd-run", """
        unit=; while [ "$1" != "--" ]; do [ "$1" = --unit ] && unit=$2; case "$1" in --setenv=*) export "${1#--setenv=}";; esac; shift; done; shift
        echo "$unit" >> "\(c.home)/units"
        setsid "\(c.home)/bin/alone" "$@" > "\(c.home)/pids/$unit.out" 2>&1 < /dev/null &
        echo $! > "\(c.home)/pids/$unit"
        """)
        // As systemd: the unit's process has nothing of the one that asked.
        _ = FileManager.default.createFile(atPath: c.home + "/bin/alone", contents: Data("""
        #!/bin/bash
        for fd in /proc/$$/fd/*; do fd=${fd##*/}; [ "$fd" -gt 2 ] && eval "exec $fd>&-" 2>/dev/null; done
        while [ -f "\(c.home)/wait" ]; do sleep 0.05; done
        exec "$@"

        """.utf8), attributes: [.posixPermissions: 0o755])
        _ = TaskRunnerSuite.script(in: c.home + "/bin", "systemctl", """
        for last; do :; done; unit=${last%.service}
        show=; [ "$2" = show ] && show=1
        # The value alone, or with its name.
        name=ActiveState=; case "$*" in *--value*) name=;; esac
        echo "$*" >> "\(c.home)/systemctl"
        [ -f "\(c.home)/pids/$unit" ] || { [ "$2" = show ] && echo "${name}inactive"; exit 0; }
        # The unit's whole control group, as systemd: here, its session.
        sid=$(cat "\(c.home)/pids/$unit")
        found=inactive
        for stat in /proc/[0-9]*/stat; do
            pid=${stat#/proc/}; pid=${pid%/stat}
            set -- $(sed 's/.*) //' "$stat" 2>/dev/null)
            [ "$4" = "$sid" ] && [ "$1" != Z ] || continue
            found=active
            [ "$show" ] || kill -TERM "$pid" 2>/dev/null
        done
        [ "$show" ] && echo "$name$found"; exit 0
        """)
        try? TeamsConfig(projects: ["shop": .init(mode: .org, director: "ceo", folder: c.folder, roles: ["ceo", "cto", "cfo"])]).encoded()
            .write(to: URL(fileURLWithPath: c.paths.teamsFile))
        // «slow» goes on until «go» is there; each step spends what the file says.
        c.claude("echo init")
        return c
    }

    /// The fake claude's body: `/bin/sh`, its prompt on standard input.
    func claude(_ body: String) {
        _ = TaskRunnerSuite.script(in: home + "/bin", "claude", "cat > /dev/null\n" + body)
    }

    static func say(_ object: [String: Any]) -> String {
        "printf '%s\\n' '" + String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self) + "'"
    }

    static func spent(_ id: String, _ input: Int, session: String = "11111111-1111-4111-8111-111111111111", model: String = "claude-sonnet-5") -> String {
        say(["type": "assistant", "session_id": session, "message": ["id": id, "model": model, "content": [["type": "text", "text": "x"]],
                                                                      "usage": ["input_tokens": input, "output_tokens": 0]] as [String: Any]])
    }

    static func ended(_ input: Int, cost: Double = 0.01, session: String = "11111111-1111-4111-8111-111111111111", models: [(String, Int, Double)] = []) -> String {
        var object: [String: Any] = ["type": "result", "subtype": "success", "is_error": false, "result": "Done.", "session_id": session, "total_cost_usd": cost]
        let list = models.isEmpty ? [("claude-sonnet-5", input, cost)] : models
        object["modelUsage"] = Dictionary(uniqueKeysWithValues: list.map { ($0.0, ["inputTokens": $0.1, "costUSD": $0.2] as [String: Any]) })
        return say(object)
    }

    @discardableResult
    func lampd(_ args: [String], environment: [String: String] = [:], input: Data? = nil) -> (code: Int32, out: String, err: String) {
        let process = Process(), out = Pipe(), err = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = args
        process.environment = ["HOME": home, "LAMPBOARD_HOME": home, "PATH": "\(home)/bin:/usr/bin:/bin", "LAMPD_CLAUDE_ENGINE": "cli", "LAMPD_SYSTEMD_RUN": home + "/bin/systemd-run", "LAMPD_SYSTEMCTL": home + "/bin/systemctl", "TZ": "UTC"]
            .merging(environment) { _, new in new }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err
        guard (try? process.run()) != nil else { return (-1, "", "not run") }
        let said = out.fileHandleForReading.readDataToEndOfFile(), wrong = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: said, as: UTF8.self), String(decoding: wrong, as: UTF8.self))
    }

    func spec(_ id: String, _ extra: [String: Any] = [:]) -> String {
        let path = home + "/\(id).json"
        let object = (["id": id, "adapter": "claude", "folder": folder, "instructions": "Tidy."] as [String: Any]).merging(extra) { _, new in new }
        try? JSONSerialization.data(withJSONObject: object).write(to: URL(fileURLWithPath: path))
        return path
    }

    /// True as soon as it is so; false after `seconds`.
    func until(_ seconds: Double = 20, _ body: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if body() { return true }
            usleep(50_000)
        }
        return body()
    }

    func run(_ id: String, _ n: Int = 1) -> Engine.Run? { try? Store.open(paths).read { try $0.get(Engine.Run.self, Engine.Run.id(id, n)) } }
    func runs(_ id: String) -> Int { (try? Store.open(paths).read { try $0.all(Engine.Run.self, where: "execution = ?", [.text(id)]).count }) ?? -1 }
    func ended(_ id: String, _ n: Int = 1) -> Bool { until { run(id, n)?.state.isEnded == true } }
    var task: (String) -> TaskRecord? { { TaskLedger(paths: paths).snapshot().tasks[$0] } }

    func costs(_ args: [String] = []) -> CostReport? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CostReport.self, from: Data(lampd(["costs", "--period", "all", "--json"] + args).out.utf8))
    }

    func remove() {
        for file in (try? FileManager.default.contentsOfDirectory(atPath: home + "/pids")) ?? [] {
            if let pid = (try? String(contentsOfFile: home + "/pids/" + file, encoding: .utf8)).flatMap({ Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) { kill(-pid, SIGKILL) }
        }
        try? FileManager.default.removeItem(atPath: home)
    }
}

enum CostCircuitSuite {

    static func with(_ t: Assertions, _ body: (CostCircuit) throws -> Void) {
        guard let c = CostCircuit.make(t) else { return }
        defer { c.remove() }
        do { try body(c) } catch { t.fail("threw: \(error)") }
    }

    static let suite = TestSuite("lampd: what a run costs, with real processes", [

        TestCase("start, run, end: the run's cost is in «lampd costs» with nobody asking for it, and asked again it is the same") { t in
            with(t) { c in
                c.claude([CostCircuit.spent("m1", 10), CostCircuit.ended(30, cost: 0.3, models: [("a", 10, 0.1), ("b", 20, 0.2)])].joined(separator: "\n"))
                let out = c.lampd(["task", "start", "--spec", c.spec("t1")])
                t.expectEqual(out.code, 0, out.out + out.err)
                t.expect(c.ended("t1"), "it ended")
                t.expect(c.until { (c.costs()?.total.events ?? 0) > 0 }, "counted at its end")
                let total = c.costs()?.total
                t.expectEqual(total?.input, 30)
                t.expectEqual(c.costs(["--by", "model"])?.rows.map(\.key).sorted(), ["a", "b"], "the split per model, from the run's own receipts")
                t.expectEqual(c.costs(["--by", "model"])?.rows.map(\.totals.input).sorted(), [10, 20])
                t.expectEqual(c.costs(["--by", "biller"])?.rows.map(\.key), ["anthropic"])
                t.expectEqual(total?.includedMicroUsd, 300_000, "no key in its environment: the plan's")
                t.expectEqual(total?.owedMicroUsd, 0)
                t.expectEqual(c.lampd(["round"]).code, 0)
                t.expectEqual(c.lampd(["costs", "--count-again", "--period", "all", "--json"]).code, 0)
                t.expectEqual(c.costs()?.total, total, "the round and «count again» add nothing")
                let words = c.lampd(["costs", "--period", "all"]).out
                t.expect(words.contains("30 tokens (input 30, cache written 0, cache read 0, output 0); owed $0.00; in a plan, worth $0.30 at the list price and not owed"), words)
                t.expectEqual(c.lampd(["costs", "--from", "2026-02-30"]).code, 2)
                t.expectEqual(c.lampd(["costs", "--by", "nothing"]).code, 2)
                t.expectEqual(c.lampd(["costs", "--gaps"]).code, 0)
            }
        },
        TestCase("a team's conversation the person had is counted by the round (real lampd), once") { t in
            with(t) { c in
                let config = #"{"registro":true}"#
                try Data(config.utf8).write(to: URL(fileURLWithPath: c.paths.configFile))
                _ = try Store.open(c.paths)
                CostLedgerSuite.transcript(c.paths, [CostLedgerSuite.line("m1", at: Date(), input: 7, cwd: c.folder)], folder: c.folder)
                for _ in 0..<2 { t.expectEqual(c.lampd(["round"]).code, 0) }
                t.expectEqual(c.costs(["--by", "kind"])?.rows.map(\.key), ["conversation"])
                t.expectEqual(c.costs(["--project", "shop"])?.total.input, 7)
            }
        },
    ])
}
