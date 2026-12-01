import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// No verb of `lampd` acts on `--help`, `-h`, or an argument it does not know:
/// the table (`LampDArguments`), then the real binary under a home of its own,
/// whose files must be the same bytes after. `lampd stop --help` had turned the
/// global STOP on.
enum ArgumentsSuite {

    /// Every verb that writes, by family, in a form that would act.
    static let families: [(name: String, verbs: [[String]])] = [
        ("stop and resume", [["stop"], ["stop", "--project", "shop"], ["resume"], ["resume", "--project", "shop"]]),
        ("away", [["away", "on"], ["away", "off"]]),
        ("guard", [["guard"]]),
        ("item", [["item", "review", "--product", "p"], ["item", "deliver", "--item", "q", "--file", "a"], ["item", "revision", "--item", "q"], ["item", "new", "--kind", "question", "--project", "shop", "--title", "x"],
                  ["item", "--kind", "question", "--project", "shop", "--title", "x"],
                  ["voce", "new", "--kind", "question", "--project", "shop", "--title", "x"],
                  ["item", "probe", "--project", "shop", "--identity", "k", "--fail"],
                  ["item", "answer", "--item", "q1", "--text", "yes", "--device", "mac"],
                  ["item", "seen", "--item", "q1"], ["item", "resolve", "--item", "q1"], ["item", "withdraw", "--item", "q1"],
                  ["item", "snooze", "--item", "q1", "--until", "+5m"], ["item", "give", "--item", "q1", "--to", "you"],
                  ["item", "close", "--item", "q1", "--reason", "done"], ["item", "message", "--session", "s1"],
                  ["item", "relink", "--from", "a", "--to", "b"], ["item", "gone", "--owner", "shop/qa"],
                  ["item", "note", "--item", "q1", "--text", "x"], ["item", "respond", "--item", "q1", "--response", "{}"],
                  ["item", "skip", "--item", "q1"], ["item", "dismiss", "--item", "q1"],
                  ["item", "product", "add", "--item", "q1", "--type", "branch", "--title", "x"], ["item", "product", "update", "--product", "p1", "--primary"],
                  ["item", "product", "move", "--product", "p1", "--to", "merged"]]),
        ("catalog", [["catalog", "check", "/tmp/nowhere", "--write"], ["catalog", "list", "/tmp/nowhere"], ["catalog", "show", "/tmp/nowhere", "--ref", "x"],
                     ["catalog", "file", "/tmp/nowhere", "--ref", "x", "--path", "y"], ["skill", "audit", "/tmp/nowhere"]]),
        ("skill", [["skill", "list"], ["skill", "show", "--skill", "x"], ["skill", "file", "--skill", "x", "--path", "y"], ["skill", "add", "/tmp/nowhere"],
                   ["skill", "update", "--skill", "x"], ["skill", "reset", "--skill", "x"], ["skill", "remove", "--skill", "x"], ["skill", "new", "--name", "x"],
                   ["skill", "edit", "--skill", "x", "--version", "1"], ["skill", "rename", "--skill", "x", "--name", "y"], ["skill", "fork", "--skill", "x"],
                   ["skill", "scan", "/tmp/nowhere"], ["team", "inputs", "--folder", "/tmp/nowhere"], ["team", "export", "--folder", "/tmp/nowhere", "--zip", "/tmp/x.zip"],
                   ["team", "install", "/tmp/x.zip", "--folder", "/tmp/nowhere"], ["team", "chat", "--project", "shop"]]),
        ("routine", [["routine", "new", "--project", "shop", "--title", "x"], ["routine", "list"], ["routine", "show", "--routine", "x"],
                     ["routine", "schedule", "--routine", "x", "--cron", "c", "--zone", "z"], ["routine", "on", "--trigger", "x"], ["routine", "run", "--routine", "x"], ["routine", "tick"],
                     ["routine", "when", "--cron", "c", "--zone", "z"]]),
        ("team", [["team", "apply", "--folder", "/tmp/nowhere", "--files", "-"], ["team", "wake", "--project", "shop"],
                  ["team", "done", "--project", "shop"]]),
        ("task", [["task", "run", "--spec", "/tmp/none.json"], ["task", "start", "--spec", "/tmp/none.json"],
                  ["task", "resume", "--id", "t1"], ["task", "exec", "--id", "t1", "--run", "1"], ["task", "list"]]),
        ("round and collect", [["round"], ["collect"]]),
        ("devices", [["devices", "add", "--name", "x", "--read", "k", "--action", "k"], ["devices", "revoke", "x"]]),
        ("release, name, move, projects", [["release"], ["name", "x"], ["move", "--back"], ["move", "--session", "s1", "--back"],
                                           ["projects", "list"]]),
        ("the service and the Mac's link", [["serve"], ["mac-link"], ["v1-stdio", "--device", "d1"], ["look"]]),
    ]

    static func refused(_ v: LampDArguments.Verdict) -> Bool { if case .refused = v { return true } else { return false } }

    static let suite = TestSuite("lampd: arguments", families.map { family in
        TestCase("\(family.name): the verb runs as it is written, and never on --help, -h, an unknown option or a word too many") { t in
            for verb in family.verbs {
                let said = verb.joined(separator: " ")
                t.expectEqual(LampDArguments.check(verb), .run, said)
                for odd in ["--help", "-h", "--dry-run", "-n", "--project=shop", "extra"] {
                    // `name` takes words of its own: «extra» is part of the name.
                    if odd == "extra", verb[0] == "name" { continue }
                    t.expect(refused(LampDArguments.check(verb + [odd])), "\(said) \(odd)")
                }
                // Help right after the verb too, before what it needs.
                let path = verb.prefix { !$0.hasPrefix("-") }.prefix(verb.count > 1 && ["item", "voce", "team", "task", "devices", "projects", "catalog", "skill", "routine"].contains(verb[0]) ? 2 : 1)
                for help in ["--help", "-h"] { t.expect(refused(LampDArguments.check(Array(path) + [help])), "\(path) \(help)") }
            }
        }
    } + [
        TestCase("a name is never an option: --help, -h or another option in its place is refused, and so is one given twice") { t in
            for args in [["stop", "--project"], ["stop", "--project", "--help"], ["stop", "--project", "-h"], ["resume", "--project", "--all"],
                         ["stop", "--project", "a", "--project", "b"], ["team", "apply", "--folder", "/x", "--files", "x"],
                         ["item", "note", "--item", "--text", "x"], ["away"], ["away", "maybe"], ["devices", "revoke"], ["projects", "attach", "/x"],
                         ["projects", "attach", "--", "/x", "/y"], ["move", "/x"], ["frobnicate"], ["team"], ["item", "frobnicate"]] {
                t.expect(refused(LampDArguments.check(args)), args.joined(separator: " "))
            }
            // What the apps and the units send.
            for args in [["item", "answer", "--item", "q1", "--device", "phone", "--text", "-h"], ["projects", "attach", "--", "--odd"],
                         ["item", "new", "--kind", "question", "--project", "p", "--title", "t", "--option", "a=A", "--option", "b=B"],
                         ["item", "close", "--item", "q1", "--reason", "done", "--by", "phone"], ["item", "seen", "--item", "q", "--device", "phone"],
                         ["team", "apply", "--folder", "/x", "--files", "-"], ["v1-stdio", "--device", "d", "--role", "read"],
                         ["task", "exec", "--id", "t", "--run", "2"], ["name", "The", "node"], ["usage", "--cached"], ["collect", "--since", "6h"]] {
                t.expectEqual(LampDArguments.check(args), .run, args.joined(separator: " "))
            }
            if case .refused(_, let code) = LampDArguments.check(["guard", "--help"]) {
                t.expectEqual(code, 1, "2 would ask Claude Code to block the call")
            } else { t.fail("guard --help runs") }
        },

        TestCase("the Mac's link drops a team action with a verb or a field it does not know, and does nothing") { t in
            let p = ExecutorSuite.home()
            let client = MacLinkClient(paths: p) { _ in true }
            func line(_ team: String) -> String { #"{"team":\#(team),"at":"2026-11-29T00:00:00Z"}"# }
            for odd in [#"{"verb":"stop","project":"shop","help":true}"#, #"{"verb":"help","project":"shop"}"#, #"{"verb":"stop","project":"--help"}"#] {
                client.take(line(odd))
                t.expect(!RegistroSwitches(paths: p).stopped(project: "shop"), odd)
            }
            t.expect(!FileManager.default.fileExists(atPath: p.stateDirectory + "/stop-projects"), "nothing was written")
            let good = MacNodeLink.encode(MacToNode(team: TeamAction(verb: .stop, project: "shop"), at: Date()))
            client.take(good ?? "")
            t.expect(RegistroSwitches(paths: p).stopped(project: "shop"), "the same line, right, stops it: the refusals above were seen")
        },

        TestCase("the binary itself: a verb with --help, -h or an unknown argument says its usage, exits non-zero and changes no file") { t in
            let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("LampD").path
            let binary = ProcessInfo.processInfo.environment["LAMPD_BIN"] ?? here
            guard FileManager.default.isExecutableFile(atPath: binary) else { return t.fail("no lampd to run at \(binary): build the LampD product") }
            let home = NSTemporaryDirectory() + "lampd-args-\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: home) }
            for folder in ["/.local/state/lampd/stop-projects", "/.config/lampd", "/.ssh"] {
                try? FileManager.default.createDirectory(atPath: home + folder, withIntermediateDirectories: true)
            }
            // Something each verb could change: a stopped project, keys, a configuration.
            for (path, text) in ["/.local/state/lampd/stop-projects/shop": "", "/.ssh/authorized_keys": "# mine\n", "/.config/lampd/config.json": "{}"] {
                try? Data(text.utf8).write(to: URL(fileURLWithPath: home + path))
            }
            func files() -> [String: Data] {
                let all = FileManager.default.enumerator(atPath: home)?.compactMap { $0 as? String } ?? []
                return Dictionary(uniqueKeysWithValues: all.map { ($0, FileManager.default.contents(atPath: home + "/" + $0) ?? Data()) })
            }
            /// nil when it was still running after ten seconds: it acted.
            func run(_ args: [String]) -> (code: Int32, error: String)? {
                let process = Process(), err = Pipe()
                process.executableURL = URL(fileURLWithPath: binary)
                process.arguments = args
                process.environment = ["HOME": home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": home, "PATH": "/nowhere"]
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = FileHandle.nullDevice
                process.standardError = err
                guard (try? process.run()) != nil else { return nil }
                let end = Date().addingTimeInterval(10)
                while process.isRunning, Date() < end { Thread.sleep(forTimeInterval: 0.01) }
                if process.isRunning { process.terminate(); process.waitUntilExit(); return nil }
                return (process.terminationStatus, String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
            }
            let before = files()
            for family in families {
                // `release` is the table's only: were the check broken, it would stop the units of the machine the suite runs on.
                for verb in family.verbs where verb != ["release"] {
                    for odd in ["--help", "-h", "--dry-run"] {
                        guard let out = run(verb + [odd]) else { t.fail("\(verb) \(odd) went on running"); continue }
                        t.expect(out.code != 0, "\(verb) \(odd) exits non-zero")
                        t.expect(out.error.contains("usage: lampd \(verb[0] == "voce" ? "item" : verb[0])"), "\(verb) \(odd): \(out.error)")
                    }
                }
            }
            t.expectEqual(files(), before, "no file was made, changed or removed")
            // And a verb that is right does act: the comparison above can fail.
            t.expectEqual(run(["stop"])?.code, 0)
            t.expect(files() != before, "lampd stop writes its file")
        },
    ])
}
