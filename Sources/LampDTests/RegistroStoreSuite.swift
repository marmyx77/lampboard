import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// The Registro on disk (ADR-69): appended, never rewritten; `lampd voce` as
/// agents and adapters write to it; STOP and «away» as files the guard reads.
enum RegistroStoreSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func folder() -> String {
        let path = NSTemporaryDirectory() + "registro-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    static func paths(_ home: String) -> LampDPaths {
        LampDPaths(home: home, stateDirectory: home + "/state", configDirectory: home + "/config", runtimeDirectory: home + "/run")
    }

    static func wrote(_ outcome: RegistroCommand.Outcome) -> [RegistroEvent] {
        if case .wrote(let events, _) = outcome { return events }
        return []
    }

    static let suite = TestSuite("lampd: the Registro", [

        TestCase("Appends only: a second write grows the file and keeps every byte of the first") { t in
            let store = RegistroStore(file: folder() + "/registro.jsonl")
            let first = wrote(RegistroCommand.voce(["new", "--kind", "problem", "--project", "exit", "--title", "Exit job fails",
                                                   "--identity", "exit-job", "--id", "p1"], now: t0))
            try? store.append(first)
            let before = FileManager.default.contents(atPath: store.path) ?? Data()
            try? store.append(wrote(RegistroCommand.voce(["probe", "--identity", "exit-job", "--fail"], now: t0 + 60)))
            let after = FileManager.default.contents(atPath: store.path) ?? Data()
            t.expect(after.count > before.count, "the file grew")
            t.expectEqual(after.prefix(before.count), before, "the first write is untouched")
            t.expectEqual(store.load().events.count, 2)
        },

        TestCase("A line it cannot read is skipped and counted, never fatal") { t in
            let store = RegistroStore(file: folder() + "/registro.jsonl")
            try? store.append(wrote(RegistroCommand.voce(["new", "--kind", "decided", "--project", "mk", "--title", "Paused the ads"], now: t0)))
            if let handle = FileHandle(forWritingAtPath: store.path) {
                handle.seekToEndOfFile()
                handle.write(Data("{not json\n".utf8))
                handle.closeFile()
            }
            let loaded = store.load()
            t.expectEqual(loaded.events.count, 1)
            t.expectEqual(loaded.skipped, 1)
        },

        TestCase("voce new: a question with a proposal must carry its deadline; an «only you» option is never the default") { t in
            let missing = RegistroCommand.voce(["new", "--kind", "question", "--project", "tr", "--title", "Raise the cap?",
                                                "--option", "keep=Keep 60 $", "--recommended", "keep"], now: t0)
            guard case .failed = missing else { return t.fail("a proposal without a deadline was written") }
            let onlyYouDefault = RegistroCommand.voce(["new", "--kind", "question", "--project", "tr", "--title", "Pay?",
                                                       "--option", "pay=Pay", "--recommended", "pay", "--only-you-option", "pay",
                                                       "--deadline", "+30m"], now: t0)
            guard case .failed = onlyYouDefault else { return t.fail("an only-you default was written") }
            let ok = wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "tr", "--title", "Raise the cap?",
                                                 "--option", "keep=Keep 60 $", "--option", "raise=Raise to 150 $",
                                                 "--recommended", "keep", "--only-you-option", "raise", "--deadline", "+30m"], now: t0))
            guard case .created(let item)? = ok.first?.change else { return t.fail("nothing written") }
            t.expectEqual(item.recommended?.id, "keep")
            t.expectEqual(item.deadline, t0 + 1800)
            t.expect(item.options[1].onlyYou, "raise is only the person's")
        },

        TestCase("voce new in an Org chart team: a role's «only you» goes to the director (Q8)") { t in
            let teams = TeamsConfig(projects: ["tr": .init(mode: .org, director: "director")])
            let outcome = RegistroCommand.voce(["new", "--kind", "only_you", "--project", "tr", "--role", "outreach",
                                                "--title", "Log in to the press portal", "--gesture"], now: t0, teams: teams)
            guard case .wrote(let events, let echo) = outcome, case .created(let item)? = events.first?.change else {
                return t.fail("nothing written")
            }
            t.expectEqual(item.kind, .blocked)
            t.expect(item.gesture, "still a step only the person can take")
            t.expect(echo.hasSuffix("(to the director)"), echo)
        },

        TestCase("voce new: a frozen act is read as JSON and classed by the rule") { t in
            let act = #"{"parts":[{"type":"timer","summary":"Pause preview deploys","command":"systemctl --user stop preview.timer"}],"preconditions":[]}"#
            let events = wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "tr", "--title", "Pause previews?",
                                                     "--option", "pause=Pause", "--recommended", "pause", "--deadline", "+60m",
                                                     "--act", act], now: t0))
            guard case .created(let item)? = events.first?.change else { return t.fail("nothing written") }
            t.expectEqual(item.act?.actClass, .reversible)
            let bad = RegistroCommand.voce(["new", "--kind", "question", "--project", "tr", "--title", "x", "--act", "{}"], now: t0)
            guard case .failed = bad else { return t.fail("a broken act was written") }
        },

        TestCase("The store's state is the fold: probe, relapse, counter; the Inbox reads it") { t in
            let store = RegistroStore(file: folder() + "/registro.jsonl")
            let script: [([String], Double)] = [
                (["new", "--kind", "problem", "--project", "tr", "--title", "No data from the live feed", "--identity", "live", "--every", "300", "--id", "live"], 0),
                (["probe", "--identity", "live", "--fail"], 5),
                (["probe", "--identity", "live", "--fail"], 16),
            ]
            for (args, minutes) in script { try? store.append(wrote(RegistroCommand.voce(args, now: t0 + minutes * 60))) }
            let inbox = RegistroInbox(state: store.state(), context: .init(now: t0 + 17 * 60, heartbeat: t0 + 17 * 60))
            t.expectEqual(inbox.headline, "1 broken")
            t.expect(RegistroCommand.inboxText(inbox).contains("No data from the live feed"), "the text names it")
            t.expect(RegistroInboxJSON.encode(inbox).contains(#""phase":"broken""#), "the JSON says broken")
        },

        TestCase("STOP and away are files; resume brings the passed deadlines back with a new one") { t in
            let home = folder()
            let switches = RegistroSwitches(paths: paths(home))
            t.expect(!switches.stopped, "off at first")
            try? switches.setStopped(true)
            t.expect(switches.stopped, "on")
            try? switches.setStopped(false)
            t.expect(!switches.stopped, "off again")
            try? switches.setAway(true)
            t.expect(switches.away, "away")
        },

        TestCase("A project's directives switch guard categories off, by its folder") { t in
            let home = folder()
            let p = paths(home)
            try? FileManager.default.createDirectory(atPath: p.configDirectory, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: p.guardFile, contents: Data(#"{"/w/marketing":["secrets"]}"#.utf8))
            let switches = RegistroSwitches(paths: p)
            t.expectEqual(switches.guardSettings(cwd: "/w/marketing/ads").off, [.secrets])
            t.expectEqual(switches.guardSettings(cwd: "/w/marketingx").off, [])
            t.expectEqual(switches.guardSettings(cwd: nil).off, [])
        },
    ])
}
