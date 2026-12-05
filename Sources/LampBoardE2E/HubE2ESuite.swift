import Foundation
import LampBoardCore
import TestKit

/// The Hub (D149, hub-terminale) on an instance of its own, with its interface:
/// a session in tmux opens in its own terminal at the centre, attached once and
/// kept while chosen again; a session LampBoard has no terminal into is read from
/// its transcript; closing leaves the sessions running. The tmux is a fake that
/// writes down every attach.
enum HubE2ESuite {

    static let working = "d1e2f3a4-1111-4aaa-8bbb-000000000001"
    static let resting = "d1e2f3a4-2222-4aaa-8bbb-000000000002"

    static func suite(binaryURL: URL, port: UInt16) -> TestSuite {
        let app = AppUnderTest(binaryURL: binaryURL, port: port)
        app.headless = false
        var sleepers: [Process] = []
        let bin = app.home.appendingPathComponent(".local/bin")
        app.beforeLaunch = { _ in
            try? FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            // An Inbox as a machine's lampd would send it (D191), read under the fake home.
            let give = #"[{"id":"site/director","name":"director","live":true},{"id":"site/builder","name":"builder","live":false}]"#
            func item(_ id: String, _ section: String, _ kind: String, _ title: String, _ more: String, facts: String, verbs: String) -> String {
                #"{"id":"\#(id)","section":"\#(section)","mark":"red","title":"\#(title)","project":"site","account":"personal","count":1,"time":"2030-01-01T00:00:00Z","maybeAnswered":false,"directorUnseen":false,"kind":"\#(kind)","via":"lampd item"\#(more),"facts":{"openedAt":"2030-01-01T00:00:00Z","owner":"site/director","ownerName":"director","hand":false,"give":\#(give),"session":{"id":"\#(working)","live":true},"verbs":[\#(verbs)]\#(facts)}}"#
            }
            let check = #","check":{"last":"2030-01-01T00:00:00Z","ok":false,"every":300,"good":0,"needed":2,"notYet":false},"timeline":[{"at":"2030-01-01T00:00:00Z","text":"Reported"},{"at":"2030-01-01T00:15:00Z","text":"Still failing after the wait: Broken","tone":"bad"}]"#
            let rows = [
                item("p1", "broken", "problem", "No data from the live feed", #","phase":"broken""#, facts: check, verbs: #""give""#),
                item("p2", "broken", "problem", "The billing sync is signed out", #","phase":"broken""#,
                     facts: check.replacingOccurrences(of: "Reported", with: "Seen") + #","why":"The login is yours.","step":"studio auth login","link":{"url":"https://example.com/billing","title":"the billing page"}"#,
                     verbs: #""did","snooze","give""#).replacingOccurrences(of: #""hand":false"#, with: #""hand":true"#),
                item("q1", "needsYou", "question", "Raise the preview cap to 150 $?",
                     #","options":[{"id":"keep","label":"Keep 60 $","recommended":true,"onlyYou":false},{"id":"raise","label":"Raise to 150 $","recommended":false,"onlyYou":true}]"#,
                     facts: "", verbs: #""answer","done","snooze","give""#),
                item("m1", "needsYou", "question", "Tidy the worktrees?", #","deadline":"2030-01-02T00:00:00Z""#,
                     facts: #","outcome":"to_check","act":{"kind":"destructive","hash":"sha:12345","parts":[{"kind":"reversible","text":"keep the cap"},{"kind":"destructive","text":"remove one"}],"preconditions":[],"splits":true,"runs":false}"#,
                     verbs: #""answer","done","snooze","split","run","give""#),
                item("f1", "fyi", "decided", "Decided: pause the old newsletter", "", facts: "", verbs: #""undo","clear""#),
                item("h1", "history", "question", "Send the weekly numbers?", #","closeReason":"answered""#,
                     facts: #","closedBy":"mac","answer":"Send them""#, verbs: ""),
            ]
            let inbox = #"{"headline":"2 need you · 2 broken","needsYou":2,"broken":2,"cantCheck":false,"heartbeat":"2030-01-01T00:00:00Z","checking":1,"pending":0,"can":["say","spoke"],"rows":[\#(rows.joined(separator: ","))]}"#
            try? FileManager.default.createDirectory(at: app.home.appendingPathComponent(".lampboard"), withIntermediateDirectories: true)
            try? inbox.write(to: app.home.appendingPathComponent(".lampboard/test-inbox.json"), atomically: true, encoding: .utf8)
            // The day's readings as a node's job leaves them (D4), in the Mac's own folder under the fake home.
            let readings = app.home.appendingPathComponent(TodayReadings.defaultFolder)
            try? FileManager.default.createDirectory(at: readings, withIntermediateDirectories: true)
            let day = #"[{"title":"Morning digest","kind":"digest","text":"The harbour reopens on Monday. Two cranes are back.\n\nA bridge closes for a week. Detours are signed.\n\nThe library extends its hours. Open until ten.","link":"https://example.com/digest"},{"title":"Weather","kind":"weather","text":"6° clear · 9° at most","link":null},{"title":"Broken","kind":"digest","text":1}]"#
            try? day.write(to: readings.appendingPathComponent(TodayReadings.fileName(for: Date(), timeZone: .current)),
                           atomically: true, encoding: .utf8)
            let tmux = """
            #!/bin/sh
            here="$(dirname "$0")"
            printf '%s\\n' "$*" >> "$here/tmux-calls.txt"
            [ "$1" = "-u" ] && shift
            case "$1" in
              list-panes) cat "$here/panes.txt" 2>/dev/null ;;
              attach-session) printf '\\033[?2004h'; stty raw -echo 2>/dev/null; exec dd bs=1 of="$here/typed.txt" 2>/dev/null ;;
              has-session) exit 1 ;;
              display-message) t="$4"; t="${t#=}"; printf '%s:0.0\\n' "${t%:}" ;;
            esac
            """
            try? tmux.write(to: bin.appendingPathComponent("tmux"), atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("tmux").path)
        }
        /// Every call the Hub made to tmux, one a line.
        func tmuxCalls() -> String {
            (try? String(contentsOf: bin.appendingPathComponent("tmux-calls.txt"), encoding: .utf8)) ?? ""
        }
        /// How many times the Hub attached to the tmux session.
        func attaches() -> Int {
            let calls = (try? String(contentsOf: bin.appendingPathComponent("tmux-calls.txt"), encoding: .utf8)) ?? ""
            return calls.split(separator: "\n").filter { $0.hasPrefix("attach-session") }.count
        }
        let domain = "com.lampboard.app.test.\(app.home.lastPathComponent)"

        func transcript(_ id: String) -> URL { app.home.appendingPathComponent(".claude/projects/e2e/\(id).jsonl") }

        func ready() -> Bool {
            if app.isRunning { return true }
            let defaults = UserDefaults(suiteName: domain)
            defaults?.removePersistentDomain(forName: domain)
            defaults?.set(true, forKey: "terminal.sessions")
            defaults?.synchronize()
            guard (try? app.start()) != nil else { return false }
            try? FileManager.default.createDirectory(at: transcript(working).deletingLastPathComponent(), withIntermediateDirectories: true)
            let lines = [
                #"{"type":"user","uuid":"u1","sessionId":"\#(working)","timestamp":"2026-10-10T10:00:00.000Z","message":{"role":"user","content":"Move the token check into a middleware."}}"#,
                #"{"type":"assistant","uuid":"a1","sessionId":"\#(working)","timestamp":"2026-10-10T10:00:05.000Z","message":{"role":"assistant","model":"claude-opus-5-5","content":[{"type":"text","text":"Moved, and the auth tests pass."}]}}"#,
                #"{"type":"user","uuid":"u2","sessionId":"\#(working)","timestamp":"2026-10-10T10:01:00.000Z","message":{"role":"user","content":"Now the integration tests."}}"#,
            ]
            try? (lines.joined(separator: "\n") + "\n").write(to: transcript(working), atomically: true, encoding: .utf8)
            let quiet = #"{"type":"user","uuid":"r1","sessionId":"\#(resting)","timestamp":"2026-10-10T09:00:00.000Z","message":{"role":"user","content":"Update the pricing page."}}"#
            try? (quiet + "\n").write(to: transcript(resting), atomically: true, encoding: .utf8)
            makeProject(project)
            for (id, folder) in [(working, project), (resting, "/tmp/lbhub-e2e/site")] {
                try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                let sleeper = Process()
                sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
                sleeper.arguments = ["900"]
                try? sleeper.run()
                sleepers.append(sleeper)
                app.writeLiveSession(sessionId: id, cwd: folder, entrypoint: "cli", pid: sleeper.processIdentifier)
                // The resting session sits in a tmux pane; the working one in no terminal LampBoard can reach.
                if id == resting {
                    try? "\(sleeper.processIdentifier)\tsite\t0\t0\n".write(to: bin.appendingPathComponent("panes.txt"), atomically: true, encoding: .utf8)
                }
                app.sendHook(HookPayloads.sessionStart(sessionId: id, cwd: folder)
                    .merging(["transcript_path": transcript(id).path]) { _, new in new }, entrypoint: "cli")
            }
            app.sendHook(HookPayloads.userPromptSubmit(sessionId: working, cwd: project)
                .merging(["transcript_path": transcript(working).path]) { _, new in new }, entrypoint: "cli")
            return wait(10) { (app.sessions()?.sessions.count ?? 0) >= 2 }
        }

        func files(_ wish: String) -> Int { app.raw(method: "POST", path: AppConfig.hubFilesPath, body: wish).status }

        func report() -> [String: Any] {
            let body = app.raw(method: "GET", path: AppConfig.hubPath).body
            return (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]
        }

        func open(_ id: String) -> Int {
            app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"\#(id)"}"#).status
        }

        func live() -> [[String: Any]] {
            let body = app.raw(method: "GET", path: AppConfig.livePath).body
            let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
            return object?["views"] as? [[String: Any]] ?? []
        }

        return TestSuite("E2E · the Hub", [


            TestCase("a session LampBoard has no terminal into is read from its transcript at the centre") { a in
                guard ready() else { return a.fail("the instance did not come up with its two sessions") }
                a.expectEqual(open(working), 204)
                let read = wait(8) { (report()["readerMessages"] as? Int ?? 0) >= 3 }
                let shown = report()
                a.expect(read, "three messages read: \(shown)")
                a.expectEqual(shown["centre"] as? String, "reading")
                a.expectEqual(shown["open"] as? Bool, true)
                a.expectEqual(shown["selected"] as? String, working)
                a.expectEqual(shown["status"] as? String, SessionStatus.working.rawValue)
                a.expectEqual(shown["sessionsShown"] as? Bool, true, "the sessions' column is there")
                a.expectEqual(shown["guide"] as? Bool, true, "the first time, the guide")
                a.expectEqual(files(#"{"guide":false}"#), 204)
                a.expectEqual(report()["guide"] as? Bool, false, "read: it goes, and stays gone")
            },

            TestCase("a session in tmux opens in its own terminal at the centre, attached once and kept while chosen again") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(open(resting), 204)
                // The panes are learnt every ten seconds.
                a.expect(wait(14) { report()["centre"] as? String == "terminal" }, "the terminal: \(report())")
                a.expectEqual(report()["target"] as? String, "tmux::site:0.0")
                a.expect(wait(4) { attaches() == 1 }, "one attach: \(attaches())")
                a.expectEqual(live().first?["inHub"] as? Bool, true, "the terminal is the Hub's: \(live())")
                a.expectEqual(open(working), 204)
                a.expect(wait(4) { report()["centre"] as? String == "reading" }, "the other is read")
                a.expectEqual(open(resting), 204)
                a.expect(wait(4) { report()["centre"] as? String == "terminal" }, "back")
                Thread.sleep(forTimeInterval: 1)
                a.expectEqual(attaches(), 1, "back on it, the same attach")
            },

            TestCase("a file dropped on the terminal is typed as its escaped path, a cited one as @path, as one paste") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(open(resting), 204)
                a.expect(wait(14) { report()["centre"] as? String == "terminal" }, "the terminal")
                func typed() -> String {
                    (try? String(contentsOf: bin.appendingPathComponent("typed.txt"), encoding: .utf8)) ?? ""
                }
                a.expect(wait(6) { files(#"{"drop":{"files":["/tmp/lb drop/shot (1).png"]}}"#) == 204 && !typed().isEmpty }, "dropped")
                a.expect(wait(4) { typed().contains(#"/tmp/lb\ drop/shot\ \(1\).png "#) }, "the path, escaped as Terminal does: \(typed())")
                a.expect(typed().contains("\u{1b}[200~"), "as a paste, so nothing runs before Enter: \(typed().debugDescription)")
                a.expectEqual(files(#"{"drop":{"text":"@src/a.swift"}}"#), 204)
                a.expect(wait(4) { typed().contains("@src/a.swift") }, "a file from the tree, cited: \(typed())")
                a.expect(!typed().contains("\r"), "no Enter: the person sends it")
            },

            TestCase("out to a window of its own and back, the same attach; closing the Hub ends it") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(open(resting), 204)
                a.expect(wait(14) { report()["centre"] as? String == "terminal" }, "the terminal")
                let before = attaches()
                a.expectEqual(files(#"{"popOut":true}"#), 204)
                a.expect(wait(4) { report()["centre"] as? String == "inWindow" }, "in a window: \(report())")
                a.expectEqual(live().first?["inHub"] as? Bool, false, "a window holds it: \(live())")
                a.expectEqual(files(#"{"bringBack":true}"#), 204)
                a.expect(wait(4) { report()["centre"] as? String == "terminal" }, "back: \(report())")
                a.expectEqual(live().first?["inHub"] as? Bool, true)
                a.expectEqual(attaches(), before, "never a second attach")
                a.expectEqual(files(#"{"close":true}"#), 204)
                a.expect(wait(4) { live().isEmpty }, "closed, no terminal left: \(live())")
                a.expectEqual(open(resting), 204)
                a.expect(wait(6) { report()["centre"] as? String == "terminal" && live().count == 1 }, "opened again: \(live())")
                // The attach is a process: its fake writes its call a moment after it starts.
                a.expect(wait(4) { attaches() == before + 1 }, "a new attach after closing: \(attaches()) for \(before + 1)")
            },

            TestCase("a project attached, and a session started there in tmux under the id LampBoard chose, shown at once") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(files(#"{"addProject":{"path":"\#(project)"}}"#), 204)
                a.expect((report()["projects"] as? [String] ?? []).contains("+atlas-api"), "attached: \(report()["projects"] ?? "none")")
                a.expectEqual(files(#"{"start":{"folder":"\#(project)"}}"#), 204)
                a.expect(wait(8) { (report()["pending"] as? [String])?.count == 1 && report()["centre"] as? String == "terminal" },
                         "its terminal at once: \(report())")
                let id = (report()["pending"] as? [String])?.first ?? "none"
                a.expectEqual(report()["heading"] as? String, "atlas-api")
                let calls = tmuxCalls()
                a.expect(calls.contains("new-session -d -s atlas-api -c \(project) "), "a new tmux session in the project: \(calls)")
                a.expect(calls.contains("claude --session-id \(id)"), "under the id LampBoard chose: \(calls)")
                a.expect(calls.contains("set-option -t =atlas-api: status off"), "the status line off")
                a.expect(wait(4) { tmuxCalls().contains("attach-session -t =atlas-api:0.0") }, "attached: \(tmuxCalls())")
            },

            TestCase("with no cards and no failed round, LampMaster's conversation opens from the Hub's own field, and from no row") { a in
                guard ready() else { return a.fail("no instance") }
                // On its own too, when a gate runs this case alone.
                a.expectEqual(open("inbox"), 204)
                a.expectEqual(report()["lampMasterBand"] as? Bool, false, "nothing of LampMaster's on screen")
                a.expectEqual(report()["askEntries"] as? [String], [], "the field at rest lists nothing")
                a.expectEqual(files(#"{"ask":{"text":""}}"#), 204)
                a.expect(wait(4) { report()["askEntries"] as? [String] == ["Talk to LampMaster"] }, "open and empty: \(report()["askEntries"] ?? "")")
                a.expectEqual(files(#"{"ask":{"text":"lampm"}}"#), 204)
                a.expect(wait(4) { (report()["askEntries"] as? [String])?.first == "Talk to LampMaster" }, "typed: \(report()["askEntries"] ?? "")")
                a.expectEqual(files(#"{"ask":{"text":"","choose":"talk"}}"#), 204)
                a.expect(wait(10) { report()["centre"] as? String == "lampMaster" && (report()["target"] as? String)?.hasPrefix("tmux") == true },
                         "its terminal at the centre: \(report()["centre"] ?? "") \(report()["target"] ?? "")")
                let id = report()["lampMasterSession"] as? String ?? "none"
                a.expect(tmuxCalls().contains("claude --session-id \(id)"), "started, its own session: \(tmuxCalls().suffix(400))")
                a.expectEqual(report()["askEntries"] as? [String], [], "the field closed")
            },

            TestCase("item 63: Escape closes the field's list, though the keys are not in the field") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(files(#"{"ask":{"text":"escape-sixty-three"}}"#), 204)
                a.expect(wait(4) { !(report()["askEntries"] as? [String] ?? []).isEmpty }, "listed: \(report()["askEntries"] ?? "")")
                a.expectEqual(files(#"{"key":{"code":53,"characters":"\u001b"}}"#), 204)
                a.expect(wait(4) { report()["askEntries"] as? [String] == [] }, "closed by Escape: \(report()["askEntries"] ?? "") escapes: \(report()["escapes"] ?? "none")")
            },

            TestCase("another agent starts in tmux as itself, and its row is open, named after it, while its session is (r5.3 §21)") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(files(#"{"start":{"folder":"\#(project)","agent":"opencode"}}"#), 204)
                var id = ""
                a.expect(wait(8) {
                    let calls = tmuxCalls()
                    id = (report()["pending"] as? [String] ?? []).first { calls.contains("@lampboard-session \($0)") } ?? ""
                    return !id.isEmpty
                }, "tagged with the id LampBoard chose: \(tmuxCalls())")
                let calls = tmuxCalls()
                a.expect(calls.contains("-ilc 'opencode || exec"), "opencode itself, in the person's shell: \(calls)")
                a.expect(calls.contains("@lampboard-agent opencode"), "the agent named in its tmux session")
                a.expect(!calls.contains("--session-id \(id)"), "no claude for it")
                // tmux holds it: its pane, as tmux would list it.
                let panes = bin.appendingPathComponent("panes.txt")
                let before = (try? String(contentsOf: panes, encoding: .utf8)) ?? ""
                let line = "opencode\t\(id)\t\t\(Int(Date().timeIntervalSince1970))\t0\t0\tatlas-api\t\(project)\n"
                try? (before + line).write(to: panes, atomically: true, encoding: .utf8)
                func row() -> SessionSnapshot? { app.sessions()?.sessions.first { $0.id == id } }
                a.expect(wait(30) { row()?.harness == "agent" }, "its row: \(app.sessions()?.sessions.map(\.id) ?? [])")
                a.expectEqual(row()?.entrypoint, "opencode", "named after its agent")
                a.expectEqual(row()?.status, "idle", "open, at rest: no state of opencode's was read")
                a.expectEqual((report()["targets"] as? [String: String])?[id]?.hasPrefix("tmux::"), true,
                              "its terminal is its tmux session: \(report()["targets"] ?? "none")")
                try? before.write(to: panes, atomically: true, encoding: .utf8)
                a.expect(wait(30) { row() == nil }, "closed: its tmux session gone, its row goes")
            },

            TestCase("a past conversation found in the field is taken up in the Hub, in its folder: no command to paste") { a in
                guard ready() else { return a.fail("no instance") }
                let closed = "d1e2f3a4-3333-4aaa-8bbb-000000000003"
                let lines = [
                    #"{"type":"user","uuid":"c1","sessionId":"\#(closed)","timestamp":"2026-10-10T08:00:00.000Z","cwd":"\#(project)","origin":{"kind":"human"},"message":{"role":"user","content":"Write the carbonara recipe card."}}"#,
                    #"{"type":"custom-title","customTitle":"Carbonara card"}"#,
                ]
                try? (lines.joined(separator: "\n") + "\n").write(to: transcript(closed), atomically: true, encoding: .utf8)
                func entries() -> [String] { report()["askEntries"] as? [String] ?? [] }
                // Indexed now, as `lampboard search` does, not at the next thirty-second pass; the words
                // typed once and left to settle: typed again they restart the search they wait for.
                _ = app.runCommand(["search", "carbonara"])
                a.expect(wait(60) {
                    _ = files(#"{"ask":{"text":"carbonara"}}"#)
                    return wait(3) { entries().contains { $0.hasPrefix("Carbonara card") } }
                }, "found: \(entries())")
                a.expectEqual(files(#"{"ask":{"text":"carbonara","choose":"found:\#(closed)"}}"#), 204)
                a.expect(wait(10) { tmuxCalls().contains("--resume \(closed)") }, "taken up in tmux: \(tmuxCalls().suffix(400))")
                a.expect(!((report()["answer"] as? String) ?? "").contains("paste in a terminal"), "no command to paste: \(report()["answer"] ?? "")")
                a.expectEqual(entries(), [], "the field closed")
            },

            TestCase("a conversation a process holds is not taken up again: one writer") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(files(#"{"resume":{"id":"\#(working)","folder":"\#(project)"}}"#), 204)
                a.expect(wait(4) { (report()["failure"] as? String)?.contains("open on this Mac") == true }, "refused: \(report()["failure"] ?? "none")")
                a.expect(!tmuxCalls().contains("--resume \(working)"), "nothing started")
            },

            TestCase("the project's tree and what git says of each file are beside the conversation") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(open(working), 204)
                a.expectEqual(files(#"{"files":true}"#), 204)
                a.expect(wait(6) { (report()["treeEntries"] as? [String] ?? []).contains("src/") }, "the tree: \(report()["treeEntries"] ?? "none")")
                let shown = report()
                a.expectEqual(shown["filesShown"] as? Bool, true)
                a.expectEqual(shown["projectRoot"] as? String, project)
                a.expect(wait(6) { (report()["git"] as? [String: String])?["src/a.swift"] == "M" }, "git: \(report()["git"] ?? "none")")
                a.expectEqual((report()["git"] as? [String: String])?["notes.txt"], "?")
            },

            TestCase("a Markdown file opens as a preview, and as code on asking") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(files(#"{"open":"README.md"}"#), 204)
                a.expect(wait(5) { (report()["openFileText"] as? String)?.contains("# Atlas") == true }, "\(report()["openFileText"] ?? "none")")
                a.expectEqual(report()["lastShown"] as? Bool, true, "opening a file shows the last column")
                a.expectEqual(report()["openFilePreview"] as? Bool, true)
                a.expectEqual(files(#"{"preview":false}"#), 204)
                a.expectEqual(report()["openFilePreview"] as? Bool, false)
            },

            TestCase("a README of 100 KB and a one-line file of 300 KB are drawn in their column, and the main thread stays free") { a in
                guard ready() else { return a.fail("no instance") }
                // 10 October 2026: a README held the main thread for tens of
                // seconds, then code showed numbers without text, then wrapped
                // text ran past the column. Each is a number here.
                let part = "## Part\n\nWords of a long document that goes on and on. **Bold** and `code`.\n\n- one\n- two\n\n```swift\nlet x = 1\n```\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n"
                try? String(repeating: part, count: 800).write(toFile: project + "/BIG.md", atomically: true, encoding: .utf8)
                try? ("[" + (0..<30_000).map { "{\"k\":\($0)}" }.joined(separator: ",") + "]").write(toFile: project + "/wide.json", atomically: true, encoding: .utf8)
                func drawn() -> [String: Any] { report()["viewer"] as? [String: Any] ?? [:] }
                func length(_ name: String) -> Int {
                    ((try? String(contentsOfFile: project + "/" + name, encoding: .utf8)) ?? "").utf16.count
                }
                // The file's own text in sight: the view of the file before stays
                // until this one is made, and would answer for it.
                func check(_ what: String, wraps: Bool, numbered: Bool, chars: Int? = nil) {
                    // A preview has no length of its own to wait for: the previous
                    // file's code view, still drawn, would answer for it at once.
                    // Its wrapping tells the two apart (the race seen on 28/11/2026).
                    a.expect(wait(20) {
                        let view = drawn()
                        return (view["glyphsInSight"] as? Int ?? 0) > 0 && (chars == nil || view["chars"] as? Int == chars)
                            && (chars != nil || view["wraps"] as? Bool == wraps)
                    }, "\(what): text in sight: \(drawn())")
                    let view = drawn()
                    a.expectEqual(view["inWindow"] as? Bool, true, "\(what): inside the window")
                    a.expectEqual(view["wraps"] as? Bool, wraps, "\(what): wrapping")
                    if wraps { a.expectEqual(view["textWidth"] as? Int, view["columnWidth"] as? Int, "\(what): as wide as its column") }
                    a.expect((((view["margin"] as? Int) ?? 0) > 20) == numbered, "\(what): the numbers' margin: \(view)")
                    a.expect((report()["mainLongestMs"] as? Int ?? 9999) < 500, "\(what): main thread held \(report()["mainLongestMs"] ?? "?") ms")
                }
                a.expectEqual(files(#"{"resetWatch":true}"#), 204)
                a.expectEqual(files(#"{"open":"BIG.md"}"#), 204)
                check("BIG.md as preview", wraps: true, numbered: false)
                a.expectEqual(files(#"{"preview":false}"#), 204)
                check("BIG.md as code", wraps: false, numbered: true, chars: length("BIG.md"))
                a.expectEqual(files(#"{"open":"wide.json"}"#), 204)
                check("one line of 300 KB", wraps: true, numbered: true, chars: length("wide.json"))
            },

            TestCase("closed and opened again on the same session, the Hub reads its conversation and asks git again") { a in
                guard ready() else { return a.fail("no instance") }
                // A review finding: the same session chosen again changed
                // nothing, so the conversation stayed empty and git unasked.
                a.expectEqual(files(#"{"close":true}"#), 204)
                a.expect(wait(4) { report()["open"] as? Bool == false }, "closed")
                try? "new\n".write(toFile: project + "/reopened.txt", atomically: true, encoding: .utf8)
                a.expectEqual(open(working), 204)
                a.expect(wait(6) { (report()["readerMessages"] as? Int ?? 0) > 0 }, "the conversation: \(report()["readerMessages"] ?? "none")")
                a.expect(wait(8) { (report()["git"] as? [String: String])?["reopened.txt"] == "?" }, "git asked again: \(report()["git"] ?? "none")")
                try? FileManager.default.removeItem(atPath: project + "/reopened.txt")
            },

            TestCase("a file through a link out of the project is not read") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(files(#"{"open":"out/hosts"}"#), 204)
                _ = wait(2) { report()["openFile"] as? String == "out/hosts" }
                let text = report()["openFileText"] as? String ?? ""
                a.expect(!text.contains("localhost"), "/etc/hosts must not be read: \(text.prefix(80))")
            },

            TestCase("a search finds the line, and the session's tools colour the files they touched") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(files(#"{"query":"let answer"}"#), 204)
                a.expect(wait(5) { (report()["searchHits"] as? [String] ?? []).contains("src/a.swift:1") }, "\(report()["searchHits"] ?? "none")")
                let tool = #"{"v":1,"kind":"tool","session":"\#(working)","id":"toolu_e2e_edit_1","tool":"Edit","detail":"\#(project)/src/a.swift","phase":"start"}"#
                a.expectEqual(app.raw(method: "POST", path: AppConfig.modPath, body: tool).status, 204)
                a.expect(wait(6) { (report()["marks"] as? [String: String])?["src/a.swift"] == "written" }, "\(report()["marks"] ?? "none")")
                a.expectEqual(files(#"{"query":""}"#), 204)
            },

            TestCase("the terminal is a shell in the project's folder") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(files(#"{"last":"terminal"}"#), 204)
                a.expect(wait(4) { report()["shellRunning"] as? Bool == true }, "\(report())")
                a.expectEqual(report()["lastColumn"] as? String, "terminal")
            },

            TestCase("the Inbox is the first row and opens as a page at the centre, every machine's as one (D191)") { a in
                guard ready() else { return a.fail("the instance did not come up with its two sessions") }
                let before = report()
                a.expectEqual(open("inbox"), 204)
                let shown = wait(8) { (report()["centre"] as? String) == "inbox" }
                let body = report()
                a.expect(shown, "the centre is the Inbox: \(body)")
                a.expectEqual(body["inboxRows"] as? Int, 6, "the test machine's items")
                a.expectEqual(body["inboxHeadline"] as? String, "2 need you · 2 broken")
                a.expectEqual(body["filesShown"] as? Bool, false, "the files step aside for the Inbox")
                // Back to a session: the columns as the person left them.
                a.expectEqual(open(working), 204)
                a.expect(wait(8) { (report()["centre"] as? String) != "inbox" }, "left the Inbox")
                let after = report()
                a.expectEqual(after["filesShown"] as? Bool, before["filesShown"] as? Bool, "the files column as before")
                a.expectEqual(after["lastShown"] as? Bool, before["lastShown"] as? Bool, "the last column as before")
            },
            TestCase("an item's page offers what moves it forward, and each button does it (28 November)") { a in
                guard ready() else { return a.fail("the instance did not come up with its two sessions") }
                a.expectEqual(open("inbox"), 204)
                a.expect(wait(8) { (report()["centre"] as? String) == "inbox" }, "the Inbox is at the centre")
                func page() -> [String: Any] { report()["inboxPage"] as? [String: Any] ?? [:] }
                func press(_ wish: String) -> Int { files(#"{"inbox":\#(wish)}"#) }
                func choose(_ id: String) -> [String: Any] { _ = press(#"{"choose":"test/\#(id)"}"#); return page() }
                func last() -> String { (page()["pressed"] as? [String])?.last ?? "" }
                func said() -> String { page()["sent"] as? String ?? "" }
                // The broken item somebody is on: nothing for the person, and said; its session, its agents.
                var body = choose("p1")
                a.expect((body["boxes"] as? [String])?.first?.contains("Nothing for you to do") == true, "\(body["boxes"] ?? "-")")
                a.expectEqual(body["conversation"] as? String, "Open conversation")
                a.expect((body["details"] as? [String] ?? []).contains { $0.hasPrefix("Timeline: ") && $0.contains("Still failing after the wait: Broken") }, "\(body["details"] ?? "-")")
                a.expect((body["details"] as? [String] ?? []).contains { $0.hasPrefix("Last check: ") }, "its live state")
                // The broken item that asks a hand: why, the step, the link, its own words.
                body = choose("p2")
                a.expectEqual(body["actions"] as? [String], ["Done, check it", "Not now…", "Let an agent do it…", "More"])
                a.expect((body["details"] as? [String] ?? []).contains("Why you: The login is yours."), "\(body["details"] ?? "-")")
                a.expectEqual((body["steps"] as? [String])?.first, "- Run this $ studio auth login")
                a.expectEqual(press(#"{"press":"copy.0"}"#), 204)
                a.expectEqual(page()["copied"] as? Int, 0)
                a.expectEqual(press(#"{"press":"link"}"#), 204)
                a.expectEqual((page()["went"] as? [String])?.last, "link https://example.com/billing")
                a.expectEqual(press(#"{"press":"did"}"#), 204)
                a.expectEqual(last(), "did p2")
                // Let an agent do it…: the choice opens, an agent is pressed, held, sent.
                a.expectEqual(press(#"{"press":"give"}"#), 204)
                a.expectEqual(page()["opened"] as? String, "give")
                a.expectEqual(page()["give"] as? [String], ["director", "builder"])
                a.expectEqual(press(#"{"press":"give.builder"}"#), 204)
                a.expect(page()["opened"] is NSNull, "the choice closes")
                a.expectEqual(press(#"{"press":"sendNow"}"#), 204)
                a.expectEqual(last(), "give p2 Please take this one. site/builder")
                // Refused by its machine, it is the person's again.
                a.expectEqual(press(#"{"refuse":{"item":"p2","why":"no conversation of builder is known"}}"#), 204)
                a.expect(wait(4) { said() == "Not sent: no conversation of builder is known." }, said())
                // A question: its proposal in words, an option only the person takes, a message.
                body = choose("q1")
                a.expectEqual(body["options"] as? [String], ["1 Keep 60 $ *", "2 Raise to 150 $ (Touch ID)"])
                a.expectEqual(press(#"{"press":"option.keep"}"#), 204)
                a.expectEqual(press(#"{"press":"cancel"}"#), 204)
                a.expectEqual(press(#"{"press":"option.raise"}"#), 204)
                a.expectEqual(press(#"{"press":"sendNow"}"#), 204)
                a.expectEqual(last(), "answer q1 raise", "confirmed, under a fake home")
                a.expectEqual(press(#"{"refuse":{"item":"q1","why":"it is closed already"}}"#), 204)
                a.expect(wait(4) { said() == "Not sent: it is closed already." }, said())
                a.expectEqual(page()["draft"] as? String, "Raise to 150 $", "refused words go back to the field")
                _ = press(#"{"write":""}"#)
                // An answer with too much in it is refused in words, not silently.
                _ = press(#"{"write":"\#(String(repeating: "x", count: 4001))","send":true}"#)
                a.expectEqual(said(), "Not sent: a message is at most 4000 characters.")
                _ = press(#"{"write":""}"#)
                // A refusal of the machine's about another item, by its name.
                _ = choose("p1")
                a.expectEqual(press(#"{"refuse":{"item":"q1","why":"it is closed already"}}"#), 204)
                a.expect(wait(4) { page()["notice"] as? String == "Not done on «Raise the preview cap to 150 $?»: it is closed already." }, "\(page()["notice"] ?? "-")")
                // A snooze; none on a deadline.
                _ = choose("p2")
                a.expectEqual(press(#"{"press":"snooze"}"#), 204)
                a.expectEqual(press(#"{"press":"snooze.Tomorrow 09:00"}"#), 204)
                a.expectEqual(last(), "snooze p2")
                // Told: Undo, Clear; done: how it left.
                a.expectEqual(press(#"{"view":"done"}"#), 204)
                body = choose("f1")
                a.expect((body["boxes"] as? [String])?.first?.contains("Undo, Clear, Next") == true, "\(body["boxes"] ?? "-")")
                a.expectEqual(press(#"{"press":"undo"}"#), 204)
                a.expectEqual(last(), "undo f1")
                a.expectEqual(press(#"{"press":"clear"}"#), 204)
                a.expectEqual(last(), "clear f1")
                body = choose("h1")
                a.expect((body["details"] as? [String] ?? []).contains { $0.hasPrefix("Closed: answered \"Send them\"") }, "\(body["details"] ?? "-")")
                // A split and a run, offered where they are possible.
                body = choose("m1")
                a.expectEqual(body["actions"] as? [String], ["Split: reversible parts keep the deadline", "Run it now", "More"])
                _ = press(#"{"press":"split"}"#)
                a.expectEqual(last(), "split m1")
                _ = press(#"{"press":"run"}"#)
                a.expectEqual(last(), "run m1")
            },

            TestCase("the Inbox's keys move, choose and write; the list holds its sections in order (28 November)") { a in
                guard ready() else { return a.fail("the instance did not come up with its two sessions") }
                a.expectEqual(open("inbox"), 204)
                a.expect(wait(8) { (report()["centre"] as? String) == "inbox" }, "the Inbox is at the centre")
                func page() -> [String: Any] { report()["inboxPage"] as? [String: Any] ?? [:] }
                func key(_ key: String) -> Int { files(#"{"inbox":{"key":"\#(key)"}}"#) }
                a.expectEqual(files(#"{"inbox":{"view":"todo","choose":"test/m1"}}"#), 204)
                a.expectEqual(page()["list"] as? [String], ["test/m1", "test/q1", "test/p2"], "the deadline first; what somebody is on waits")
                a.expectEqual(key("j"), 204)
                a.expectEqual(page()["chosen"] as? String, "test/q1")
                a.expectEqual(key("1"), 204)
                a.expect((page()["boxes"] as? [String])?.first?.hasPrefix("Sending to") == true, "\(page()["boxes"] ?? "-")")
                a.expectEqual(files(#"{"inbox":{"press":"cancel"}}"#), 204)
                let writing = page()["writing"] as? Int ?? 0
                a.expectEqual(key("r"), 204)
                a.expectEqual(page()["writing"] as? Int, writing + 1)
                a.expectEqual(key("j"), 204)
                a.expectEqual(key("d"), 204)
                a.expectEqual((page()["pressed"] as? [String])?.last, "did p2")
                a.expectEqual(key("h"), 204)
                a.expectEqual(page()["opened"] as? String, "snooze")
                a.expectEqual(key("k"), 204)
                a.expect(page()["opened"] is NSNull, "another item's page opens with nothing open")
                a.expectEqual(files(#"{"inbox":{"choose":"test/m1"}}"#), 204)
                a.expect(key("h") != 204, "a deadline is not put off")
            },

            TestCase("Open conversation on an item's page brings it to the centre, and back (28 November)") { a in
                guard ready() else { return a.fail("the instance did not come up with its two sessions") }
                a.expectEqual(open("inbox"), 204)
                a.expect(wait(8) { (report()["centre"] as? String) == "inbox" }, "the Inbox is at the centre")
                a.expectEqual(files(#"{"inbox":{"choose":"test/p1"}}"#), 204)
                a.expectEqual(files(#"{"inbox":{"press":"open"}}"#), 204)
                a.expect(wait(8) { (report()["selected"] as? String) == working }, "\(report()["selected"] ?? "-")")
                a.expect(wait(8) { (report()["centre"] as? String) == "reading" }, "its conversation, not the Inbox")
                a.expectEqual(report()["fromItem"] as? String, "test/p1")
                a.expectEqual(files(#"{"backToInbox":true}"#), 204)
                a.expect(wait(8) { (report()["centre"] as? String) == "inbox" }, "back")
                a.expectEqual((report()["inboxPage"] as? [String: Any])?["chosen"] as? String, "test/p1")
                a.expect(report()["fromItem"] is NSNull, "nothing over the Inbox")
            },

            TestCase("Today sits under the Inbox and opens as a page: the readings, the Inbox pointed at, never asked (D4)") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(open("today"), 204)
                let shown = wait(8) { (report()["centre"] as? String) == "today" }
                let body = report()
                a.expect(shown, "the centre is Today: \(body)")
                a.expectEqual(body["todayToRead"] as? Int, 3, "the digest's three paragraphs; the broken entry skipped")
                a.expectEqual(body["todayColumn"] as? String, "Digest · weather", "the row's line")
                let headline = body["todayHeadline"] as? String ?? ""
                a.expect(headline.hasSuffix("Three things to read; the Inbox has 2 to decide, 1 to do."), "what waits, pointed at: \(headline)")
                a.expectEqual(body["filesShown"] as? Bool, false, "the files step aside, as for the Inbox")
                a.expectEqual(open(working), 204)
                a.expect(wait(8) { (report()["centre"] as? String) != "today" }, "left Today")
            },
            TestCase("closing the instance leaves nothing behind") { a in
                app.stop()
                sleepers.forEach { $0.terminate() }
                UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
                a.expect(!app.isRunning, "stopped")
            },
        ])
    }

    static let project = "/tmp/lbhub-e2e/atlas-api"

    /// A project with git, a change, a new file, a Markdown file and a link out.
    private static func makeProject(_ root: String) {
        try? FileManager.default.removeItem(atPath: root)
        try? FileManager.default.createDirectory(atPath: root + "/src", withIntermediateDirectories: true)
        try? "let answer = 41\n".write(toFile: root + "/src/a.swift", atomically: true, encoding: .utf8)
        try? "# Atlas\n\nThe example API.\n".write(toFile: root + "/README.md", atomically: true, encoding: .utf8)
        try? FileManager.default.createSymbolicLink(atPath: root + "/out", withDestinationPath: "/etc")
        for args in [["init", "-q"], ["add", "src", "README.md"],
                     ["-c", "user.name=e2e", "-c", "user.email=e2e@example.com", "commit", "-q", "-m", "start"]] {
            let git = Process()
            git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            git.arguments = ["-C", root] + args
            git.standardOutput = FileHandle.nullDevice
            git.standardError = FileHandle.nullDevice
            try? git.run()
            git.waitUntilExit()
        }
        try? "let answer = 42\n".write(toFile: root + "/src/a.swift", atomically: true, encoding: .utf8)
        try? "a new file\n".write(toFile: root + "/notes.txt", atomically: true, encoding: .utf8)
    }

    private static func wait(_ seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }
}
