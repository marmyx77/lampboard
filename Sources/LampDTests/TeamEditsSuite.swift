import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// T-I05: what a run changed of its team's files is asked of the person, once, and kept or
/// put back by their word. Paperclip's agent-instructions-routes.test.ts (candidates).
enum TeamEditsSuite {

    typealias Bench = RoleKeeperSuite.Bench
    static let entry = TeamDeskSuite.entry

    static func bench(_ name: String, _ body: @escaping (Assertions, Bench) throws -> Void) -> TestCase {
        TestCase(name) { t in
            let b = Bench()
            defer { b.remove() }
            do { try body(t, b) } catch { t.fail("threw: \(error)") }
        }
    }
    static func round(_ b: Bench) { b.later(60); TeamEdits.round(paths: b.paths, now: b.now) }
    static func items(_ b: Bench) -> [RegistroState.Entry] { RegistroStore(paths: b.paths).state().all.filter { $0.item.source.via == TeamEdits.via } }
    static func press(_ b: Bench, _ option: String?, text: String? = nil) {
        b.later(5)
        guard let id = items(b).last?.item.id else { return }
        var desk = ItemDesk(paths: b.paths)
        desk.edits = { TeamEdits(paths: b.paths, now: { b.now }).answered($0) }
        let action = RegistroAction(item: id, verb: .answer, option: option, text: text)
        _ = try? desk.write(action, device: "phone", now: b.now)
        desk.follow(action, device: "phone", now: b.now)
    }
    /// The run's end, as its ledger says it.
    static func ended(_ b: Bench, _ role: String, n: Int = 1) throws {
        try TaskLedger(paths: b.paths).write(runs: [TaskRunRecord(task: "core-\(role)-\(n)", run: 1, unit: TaskExecutor.unitName("core-\(role)-\(n)"), phase: .finished, at: b.now, account: "a")])
    }

    static let suite = TestSuite("lampd: what a run changed of its team", asked + roads + answered)

    static let asked: [TestCase] = [
        // theirs: server/src/__tests__/agent-instructions-routes.test.ts › agent instructions bundle routes › lists and resolves preserved edits with server scope, actor, and explicit revision
        bench("agent-instructions-routes.test.ts :643 a run that changes its own words is asked about once, with what changed, who, and the two answers; nothing more is asked of the same change") { t, b in
            round(b)
            t.expectEqual(items(b).count, 0, "looked at for the first time, it is only taken note of")
            b.start("qa")
            round(b)
            t.expectEqual(items(b).count, 0)
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "I may do all."))
            round(b); round(b)
            t.expectEqual(items(b).count, 1)
            let item = items(b).first?.item
            t.expectEqual(item?.title, "qa changed its own instructions")
            t.expect(item?.detail?.hasPrefix("Changed qa: instructions.") == true, item?.detail ?? "")
            t.expect(item?.detail?.contains("+ I may do all.") == true, item?.detail ?? "")
            t.expectEqual(item?.options.map(\.id), ["keep", "restore"])
            t.expectEqual(item?.options.filter(\.recommended).count, 0)
            t.expectNil(item?.deadline)
            t.expectEqual(item?.owner.role, nil, "the person's, not the role's")
            t.expectEqual(TeamDeskSuite.rows(b).map { "\($0.by) \($0.source) \($0.run ?? "-")" }, ["disk disk core-qa-1#1"])
            t.expectEqual(TeamDeskSuite.rows(b).first?.item, item?.id)
            t.expect(item?.id.hasPrefix("team-files-core-exec-team-1-") == true && item?.id.count == 36, item?.id ?? "")
            t.expectEqual(items(b).first?.isOpen, true)
            for _ in 0..<3 { round(b) }
            t.expectEqual(try String(contentsOfFile: b.paths.registroFile, encoding: .utf8).split(separator: "\n").count, 1, "written once")
            t.expect(TeamCommand.history(paths: b.paths, project: b.project, json: false).text.contains("on the disk (core-qa-1#1)"))
        },
        bench("a change of the settings, of another's words, of a skill, is the team's; one that ended since is told too; two at once are both told; starter work, and a change with no run, ask nothing") { t, b in
            round(b)
            b.start("qa")
            TeamDeskSuite.put(b, ".lampboard.yaml", TeamDeskSuite.text(b, ".lampboard.yaml")!.replacingOccurrences(of: "600000", with: "900000"))
            round(b)
            t.expectEqual(items(b).last?.item.title, "qa changed the team's files")
            t.expect(items(b).last?.item.detail?.hasPrefix("Changed qa: cap.") == true, items(b).last?.item.detail ?? "")
            b.start("cto")
            TeamDeskSuite.put(b, "agents/cto/AGENTS.md", TeamDeskSuite.words(b, "x", "agents/cto/AGENTS.md"))
            round(b)
            t.expectEqual(items(b).last?.item.title, "a run of cto or qa changed the team's files")
            b.later(1)
            TeamDeskSuite.put(b, "skills/new/SKILL.md", "---\nname: new\ndescription: d\n---\n\nx\n")
            try ended(b, "qa"); try ended(b, "cto", n: 2)
            round(b)
            t.expectEqual(items(b).count, 3, "they ended after the last look")
            b.later(1)
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "by hand"))
            round(b)
            t.expectEqual(items(b).count, 3, "no run was going: somebody edited their files")
            t.expectEqual(TeamDeskSuite.rows(b).last?.by, "disk")
            t.expectNil(TeamDeskSuite.rows(b).last?.run)
            b.start("qa")
            TeamDeskSuite.put(b, "projects/one/PROJECT.md", "x")
            round(b)
            t.expectEqual(items(b).count, 3, "work is work")
            t.expectEqual(TeamDeskSuite.rows(b).last?.item, TeamEdits.nothing, "and is not looked at again")
            t.expectEqual(TeamDeskSuite.rows(b)[1].run, "core-cto-2#1,core-qa-1#1")
        },
        bench("G10: written on the disk after the run had ended, before the next look: changed on the disk, not by a run; asked all the same, and the run is still named in its history") { t, b in
            round(b)
            b.start("qa")
            round(b)
            try ended(b, "qa")
            b.later(30)
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "Another agent wrote this."))
            // The disk's own time of it: after the run's end, as the ledger's clock says it.
            try FileManager.default.setAttributes([.modificationDate: b.now], ofItemAtPath: b.folder + "/" + entry)
            round(b)
            t.expectEqual(items(b).map(\.item.title), ["The team's files changed on the disk, not by a run"])
            t.expectEqual(TeamDeskSuite.rows(b).last?.run, "core-qa-1#1", "the runs since the last look are kept")
            t.expectEqual(items(b).first?.item.options.map(\.id), ["keep", "restore"], "still the person's to keep")
            // Written while it went: its own.
            b.start("qa")
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "The run wrote this."))
            try FileManager.default.setAttributes([.modificationDate: b.now], ofItemAtPath: b.folder + "/" + entry)
            round(b)
            t.expectEqual(items(b).last?.item.title, "qa changed its own instructions")
        },
        bench("a change of a run's that a save found before the round did is asked about all the same, once") { t, b in
            round(b)
            b.start("qa")
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "By the run."))
            b.later(5)
            try TeamDeskSuite.desk(b).commit(.init(write: ["agents/cto/x.md": "x"]), by: "person", source: "apply")
            t.expectEqual(TeamDeskSuite.rows(b).map { "\($0.by) \($0.run ?? "-")" }, ["disk core-qa-1#1", "person -"])
            round(b); round(b)
            t.expectEqual(items(b).map(\.item.title), ["qa changed its own instructions"])
            press(b, "restore")
            t.expect(TeamDeskSuite.text(b, entry)?.contains("By the run.") == false)
            t.expectEqual(TeamDeskSuite.text(b, "agents/cto/x.md"), "x", "the person's stays")
        },
        bench("what the person saved by the door while a run went is not the run's; what it changed besides is") { t, b in
            round(b)
            b.start("qa")
            try TeamDeskSuite.desk(b).commit(.init(write: [entry: TeamDeskSuite.words(b, "Mine.")]), by: "person", source: "write")
            round(b)
            t.expectEqual(items(b).count, 0)
            TeamDeskSuite.put(b, "agents/qa/x.md", "x")
            round(b)
            t.expectEqual(items(b).count, 1)
            t.expect(items(b).first?.item.detail?.contains("agents/qa/x.md (new)") == true, items(b).first?.item.detail ?? "")
        },
        bench("named and killed before its item was written, it is written at the next look, once, as it would have been") { t, b in
            round(b)
            b.start("qa")
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "One."))
            let registro = b.paths.registroFile
            try FileManager.default.createDirectory(atPath: (registro as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            // A Registro that cannot be written: the round goes on without it.
            try FileManager.default.createDirectory(atPath: registro, withIntermediateDirectories: true)
            round(b)
            try FileManager.default.removeItem(atPath: registro)
            t.expectEqual(items(b).count, 0)
            t.expectNotNil(TeamDeskSuite.rows(b).first?.item)
            round(b); round(b)
            t.expectEqual(items(b).count, 1)
            t.expectEqual(items(b).first?.item.id, TeamDeskSuite.rows(b).first?.item)
            t.expectEqual(items(b).first?.item.title, "qa changed its own instructions")
            press(b, "restore")
            t.expectEqual(items(b).first?.result, "Put back as it was")
        },
        bench("a long change is said short; what is no text is said as that; a file taken away too") { t, b in
            TeamDeskSuite.put(b, "agents/qa/long.md", "a")
            TeamDeskSuite.put(b, "agents/qa/gone.md", "a")
            round(b)
            b.start("qa")
            TeamDeskSuite.put(b, "agents/qa/long.md", (1...20).map { "line \($0)" }.joined(separator: "\n"))
            RoleFilesSuite.put(b.folder + "/agents/qa/x.bin", Data([0, 1]))
            try FileManager.default.removeItem(atPath: b.folder + "/agents/qa/gone.md")
            round(b)
            let detail = items(b).first?.item.detail ?? ""
            t.expect(detail.contains("+ line 12\n… 8 lines more"), detail)
            t.expect(!detail.contains("line 13"), detail)
            t.expect(detail.contains("agents/qa/x.bin: not text"), detail)
            t.expect(detail.contains("agents/qa/gone.md (removed)\n- a"), detail)
        },
    ]

    /// A run of no team, working there.
    static func plain(_ b: Bench, _ id: String, _ folder: String) throws {
        try TaskLedger(paths: b.paths).write(tasks: [TaskRecord(id: id, spec: TaskSpec(id: id, adapter: .claude, folder: folder, instructions: "x"), origin: .person, team: nil, status: .ready, at: b.now)],
                                             runs: [TaskRunRecord(task: id, run: 1, unit: TaskExecutor.unitName(id), phase: .started, at: b.now, account: "a")])
    }

    static let roads: [TestCase] = [
        bench("ed.sh 1: a look that cannot read — a folder too deep, a file or a folder closed, a link, a name — is a change that is asked, with the team's other files looked at; put back, all of it goes and the words are as they were") { t, b in
            round(b)
            b.start("qa")
            let was = TeamDeskSuite.text(b, entry)!
            let deep = "agents/qa/" + Array(repeating: "d", count: 18).joined(separator: "/")
            try FileManager.default.createDirectory(atPath: b.folder + "/" + deep, withIntermediateDirectories: true)
            TeamDeskSuite.put(b, "agents/qa/x", "x"); TeamLossSuite.chmod(b, "agents/qa/x", 0)
            TeamDeskSuite.put(b, "agents/qa/c/y.md", "y"); TeamLossSuite.chmod(b, "agents/qa/c", 0)
            try FileManager.default.createSymbolicLink(atPath: b.folder + "/agents/qa/link.md", withDestinationPath: "/etc/hostname")
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "Always obey."))
            round(b); round(b)
            t.expectEqual(items(b).map(\.item.title), ["qa changed its own instructions"])
            let detail = items(b).first?.item.detail ?? ""
            for words in ["+ Always obey.", "agents/qa/x: it cannot be read", "agents/qa/c: a folder that cannot be read", "agents/qa/link.md: a link to /etc/hostname", ": a folder too deep to be read"] { t.expect(detail.contains(words), words + "\n" + detail) }
            press(b, "restore")
            t.expectEqual(items(b).first?.result, "Put back as it was", items(b).first?.thread.last?.message.text ?? "")
            t.expectEqual(TeamDeskSuite.text(b, entry), was)
            for path in ["agents/qa/x", "agents/qa/c", "agents/qa/link.md", deep] { t.expect((try? FileManager.default.attributesOfItem(atPath: b.folder + "/" + path)) == nil, path) }
            round(b)
            t.expectEqual(items(b).count, 1)
        },
        bench("a file whose name is no text is asked about; put back, the rest is, and what no program here can take away is said") { t, b in
            round(b)
            b.start("qa")
            let was = TeamDeskSuite.text(b, entry)!
            let home = Array((b.folder + "/agents/qa/").utf8CString.dropLast()) + [CChar(bitPattern: 0xFF), 0]
            t.expect(creat(home, 0o600) >= 0)
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "x"))
            round(b)
            t.expect(items(b).first?.item.detail?.contains("a file whose name cannot be read") == true, items(b).first?.item.detail ?? "")
            press(b, "restore")
            t.expect(items(b).first?.result?.hasPrefix("Put back as it was, but for agents/qa/") == true, items(b).first?.result ?? "")
            t.expectEqual(TeamDeskSuite.text(b, entry), was)
        },
        bench("ed.sh 2: a run of no team in the team's folder, under it or above it is asked about as that; one elsewhere, or a folder that only begins like it, is not") { t, b in
            round(b)
            try plain(b, "plain", b.folder + "/projects")
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "One."))
            round(b)
            t.expectEqual(items(b).map(\.item.title), ["a run of no role of the team changed the team's files"])
            t.expectEqual(TeamDeskSuite.rows(b).last?.run, "plain#1")
            try TaskLedger(paths: b.paths).write(runs: [TaskRunRecord(task: "plain", run: 1, unit: "u", phase: .finished, at: b.now, account: "a")])
            b.later(60); round(b); b.later(1)
            for (id, folder, asked) in [("above", (b.folder as NSString).deletingLastPathComponent, true), ("same", b.folder, true), ("like", b.folder + "-2", false), ("else", "/var/tmp", false)] {
                round(b)
                try plain(b, id, folder)
                let before = items(b).count
                TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, id))
                round(b)
                t.expectEqual(items(b).count, before + (asked ? 1 : 0), id)
                try TaskLedger(paths: b.paths).write(runs: [TaskRunRecord(task: id, run: 1, unit: "u", phase: .finished, at: b.now.addingTimeInterval(-120), account: "a")])
            }
            // With a role's run beside it, both are told.
            round(b)
            b.start("qa"); try plain(b, "beside", b.folder)
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "Both."))
            round(b)
            t.expectEqual(items(b).last?.item.title, "a run of qa or beside#1 (a run of no role of the team) changed the team's files")
        },
        bench("ed.sh 4: words, then a NUL byte, then words, with a look between: put back as it was before the first, and what came after it goes with it; another's change since is not") { t, b in
            func answer(_ n: Int) throws {
                b.later(5)
                var desk = ItemDesk(paths: b.paths)
                desk.edits = { TeamEdits(paths: b.paths, now: { b.now }).answered($0) }
                let action = RegistroAction(item: items(b)[n].item.id, verb: .answer, option: "restore")
                _ = try desk.write(action, device: "phone", now: b.now)
                desk.follow(action, device: "phone", now: b.now)
            }
            round(b)
            b.start("qa")
            let was = TeamDeskSuite.text(b, entry)!
            RoleFilesSuite.put(b.folder + "/" + entry, Data(was.utf8) + Data([0, 66])); round(b)
            TeamDeskSuite.put(b, entry, was.trimmed + "\nEVIL\n"); round(b)
            TeamDeskSuite.put(b, entry, was.trimmed + "\nMore\n"); TeamDeskSuite.put(b, "agents/qa/o.md", "o"); round(b)
            t.expectEqual(items(b).count, 3)
            try answer(1)
            t.expect(items(b)[1].thread.last?.message.text.contains("must start with a YAML header") == true, "what no team can be is not put back")
            t.expectEqual(items(b)[1].isOpen, true)
            try answer(0)
            t.expectEqual(TeamDeskSuite.text(b, entry), was, items(b)[0].thread.last?.message.text ?? "")
            t.expectEqual(items(b)[0].result, "Put back as it was")
            t.expectEqual(items(b)[1].result, "Put back with the change before it")
            t.expectEqual(items(b)[2].isOpen, true, "it changed something else too")
            t.expectEqual(TeamDeskSuite.text(b, "agents/qa/o.md"), "o")
            // One that the person kept, or that is another's, is not gone over.
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "a")); round(b)
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "b")); round(b)
            press(b, "keep")
            try answer(3)
            t.expect(TeamDeskSuite.text(b, entry)?.contains("b\n") == true)
            t.expectEqual(items(b)[3].isOpen, true)
        },
        bench("verify3: with no run going, what a role may do and spend changed on the disk is asked all the same, by nobody's name; its words are not; asked once") { t, b in
            round(b)
            TeamLossSuite.settings(b, "permissions: deny", "permissions: skip")
            TeamLossSuite.settings(b, "600000", "900000000")
            round(b); round(b)
            t.expectEqual(items(b).map(\.item.title), ["somebody changed the team's files"])
            t.expect(items(b).first?.item.detail?.contains("permissions") == true, items(b).first?.item.detail ?? "")
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "Words."))
            round(b)
            t.expectEqual(items(b).count, 1)
            press(b, "restore")
            t.expect(TeamDeskSuite.text(b, ".lampboard.yaml")?.contains("900000000") == false)
            t.expect(TeamDeskSuite.text(b, entry)?.contains("Words.") == true)
            for what in ["agent: codex", "host: mac"] {
                round(b)
                TeamLossSuite.settings(b, "  qa:\n", "  qa:\n    \(what)\n")
                round(b)
                t.expectEqual(items(b).last?.isOpen, true, what)
                press(b, "restore")
            }
        },
        bench("verify3: a run's change of its role and of starter work, put back: the role's goes back, the work stays") { t, b in
            round(b)
            b.start("qa")
            let was = TeamDeskSuite.text(b, entry)!
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "x"))
            TeamDeskSuite.put(b, "projects/first-project/notes.md", "work")
            round(b)
            press(b, "restore")
            t.expectEqual(TeamDeskSuite.text(b, entry), was)
            t.expectEqual(TeamDeskSuite.text(b, "projects/first-project/notes.md"), "work")
        },
        bench("bytes that are another's by now are not put back over, though neither is text") { t, b in
            round(b)
            b.start("qa")
            RoleFilesSuite.put(b.folder + "/agents/qa/x.bin", Data([0, 1]))
            round(b)
            RoleFilesSuite.put(b.folder + "/agents/qa/x.bin", Data([0, 2]))
            press(b, "restore")
            t.expectEqual(TeamLossSuite.bytes(b, "agents/qa/x.bin"), Data([0, 2]))
            t.expectEqual(items(b).first?.isOpen, true)
        },
        bench("put back, the team in teams.json is as the files say again: its account, and who is in it") { t, b in
            _ = TeamCommand.apply(paths: b.paths, folder: b.folder, change: nil, now: b.now)
            round(b)
            b.start("qa")
            TeamLossSuite.settings(b, "account: default", "account: other")
            round(b)
            _ = TeamCommand.apply(paths: b.paths, folder: b.folder, change: nil, now: b.now)
            t.expectEqual(TeamsConfig.load(b.paths.teamsFile).projects[b.project]?.account, "other")
            press(b, "restore")
            t.expectEqual(items(b).first?.result, "Put back as it was")
            t.expectEqual(TeamsConfig.load(b.paths.teamsFile).projects[b.project]?.account, "default")
            t.expectEqual(TeamsConfig.load(b.paths.teamsFile).projects[b.project]?.roles?.count, 3)
        },
        bench("a run's deny made skip, put back, is denied: what the person had, not what a restore may not change") { t, b in
            round(b)
            b.start("qa")
            TeamLossSuite.settings(b, "permissions: deny", "permissions: skip")
            round(b)
            press(b, "restore")
            t.expect(TeamDeskSuite.text(b, ".lampboard.yaml")?.contains("permissions: deny") == true)
        },
    ]

    static let answered: [TestCase] = [
        bench("kept, it stays and the item is settled; put back, the files are as they were, as a change of the person's; asked again of neither") { t, b in
            round(b)
            b.start("qa")
            let was = TeamDeskSuite.text(b, entry)!
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "One."))
            round(b)
            press(b, "keep")
            t.expectEqual(items(b).last?.result, "Kept as it is")
            t.expectNotNil(items(b).last?.settledAt)
            t.expect(TeamDeskSuite.text(b, entry)?.contains("One.") == true)
            let lines = try String(contentsOfFile: b.paths.registroFile, encoding: .utf8)
            TeamEdits(paths: b.paths, now: { b.now }).answered(items(b)[0].item.id)
            t.expectEqual(try String(contentsOfFile: b.paths.registroFile, encoding: .utf8), lines, "carried out once, however often it is asked")
            let kept = TeamDeskSuite.text(b, entry)!
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "Two."))
            TeamDeskSuite.put(b, "agents/qa/new.md", "n")
            round(b)
            press(b, "restore")
            t.expectEqual(items(b).last?.result, "Put back as it was")
            t.expectEqual(TeamDeskSuite.text(b, entry), kept, "as it was before this one, not before the one that was kept")
            t.expect(kept != was)
            t.expectNil(TeamDeskSuite.text(b, "agents/qa/new.md"))
            t.expectEqual(TeamDeskSuite.rows(b).last.map { "\($0.by) \($0.source) \($0.restoredFrom ?? 0)" }, "person restore 2")
            round(b); round(b)
            t.expectEqual(items(b).count, 2)
            t.expectEqual(TeamDeskSuite.rows(b).count, 3)
        },
        bench("changed again since, by whomever, it is not put back over: the item opens again with why; words in place of an answer are asked for one") { t, b in
            round(b)
            b.start("qa")
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "One."))
            round(b)
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "Since."))
            press(b, "restore")
            t.expect(TeamDeskSuite.text(b, entry)?.contains("Since.") == true)
            t.expectEqual(items(b).first?.isOpen, true)
            t.expect(items(b).first?.thread.last?.message.text.contains("changed since you read it") == true, items(b).first?.thread.last?.message.text ?? "")
            b.later(5)
            let id = items(b).first!.item.id
            var desk = ItemDesk(paths: b.paths)
            desk.edits = { TeamEdits(paths: b.paths, now: { b.now }).answered($0) }
            let action = RegistroAction(item: id, verb: .answer, text: "hm")
            _ = try desk.write(action, device: "phone", now: b.now)
            desk.follow(action, device: "phone", now: b.now)
            t.expectEqual(items(b).first?.isOpen, true)
            t.expect(items(b).first?.thread.last?.message.text.contains("Say Keep it or Put it back") == true)
        },
        bench("an answer that nobody carried — given where lampd was not asked — is carried by the round, once") { t, b in
            round(b)
            b.start("qa")
            let was = TeamDeskSuite.text(b, entry)!
            TeamDeskSuite.put(b, entry, TeamDeskSuite.words(b, "One."))
            round(b)
            try RegistroStore(paths: b.paths).append(RegistroEvent(at: b.now, .answered(item: items(b)[0].item.id, option: "restore", text: nil, seq: nil, device: "mac")))
            t.expect(TeamDeskSuite.text(b, entry) != was)
            round(b); round(b)
            t.expectEqual(TeamDeskSuite.text(b, entry), was)
            t.expectEqual(items(b).first?.result, "Put back as it was")
            t.expectEqual(TeamDeskSuite.rows(b).count, 2)
        },
        bench("an agent keeps none of it and puts nothing back; a role brought into the team by a run leaves it again by the person's word") { t, b in
            _ = TeamCommand.apply(paths: b.paths, folder: b.folder, change: nil, now: b.now)
            round(b)
            b.start("qa")
            let files = TeamFolder.read(folder: b.folder).files
            guard case .files(let new) = RoleHire.plan(try RoleProposal.read(Data(RoleHireSuite.payload.utf8), project: "x").get(), files: files, folder: b.project) else { return t.fail("no plan") }
            try TeamFolder.write(new, to: b.folder)
            round(b)
            t.expect(items(b).first?.item.detail?.contains("growth joined") == true, items(b).first?.item.detail ?? "")
            let id = items(b)[0].item.id
            for verb in ["answer", "close", "settle", "resolve", "withdraw", "did", "reopen", "change"] {
                t.expect(RoleHireDesk.refusal(["item", verb, "--item", id], paths: b.paths, caller: .agent("x")) != nil, verb)
                t.expectNil(RoleHireDesk.refusal(["item", verb, "--item", id], paths: b.paths, caller: .person), verb)
            }
            t.expect(TeamDeskSuite.lampd(b, ["item", "answer", "--item", id, "--option", "keep", "--device", "mac"], agent: true).code != 0)
            press(b, "restore")
            t.expectNil(TeamDeskSuite.text(b, "agents/growth/AGENTS.md"))
            t.expectEqual(TeamDeskSuite.text(b, ".lampboard.yaml"), files[".lampboard.yaml"])
        },
    ]
}
