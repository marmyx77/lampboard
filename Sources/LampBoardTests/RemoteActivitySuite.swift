import LampBoardCore
import Foundation
import TestKit

/// When a session on another machine last spoke.
///
/// Reported on 2.3.0, 17 October: five sessions on the always-on machine,
/// untouched for days, read "10h" on the Mac. Their transcripts had last spoken
/// between the 11th and the 15th, but Claude Code appends records with no
/// timestamp to every open session (`frame-link`, `custom-title`, `mode`…), so
/// each file's date was that morning's. The probe dated a session by the newest
/// file of its whole project folder, and the Mac adopted the rows with that date.
/// The same rule the Mac applies to its own transcripts (`TranscriptActivity`)
/// now dates them: the last timestamped record of the session's own tail.
enum RemoteActivitySuite {

    static let ownId = "22222222-2222-4222-8222-222222222222"
    static let neighbourId = "11111111-1111-4111-8111-111111111111"

    static let suite = TestSuite("When a session on another machine last spoke", [

        TestCase("A session's time is its own transcript's last spoken moment, not its project's newest file") { t in
            let spoke = "2025-10-01T08:00:00Z"
            let own = #"{"type":"assistant","timestamp":"\#(spoke)","message":{"role":"assistant"}}"#
                + "\n" + #"{"type":"frame-link"}"# + "\n" + #"{"type":"custom-title","customTitle":"x"}"#
            guard let session = probedSession(own: own) else { return t.fail("the probe did not run") }
            t.expectEqual(session.modifiedAt, ISO8601DateFormatter().date(from: spoke),
                          "a session's time is when it last spoke, not its project's newest file")
        },

        TestCase("With nothing timestamped in its tail, the session's own file dates it, never a neighbour's") { t in
            let fileDate = Date(timeIntervalSince1970: 1_759_400_000)
            guard let session = probedSession(own: #"{"type":"last-prompt"}"#, ownDate: fileDate,
                                              sessionFileDate: fileDate.addingTimeInterval(-3_600)) else {
                return t.fail("the probe did not run")
            }
            t.expectEqual(session.modifiedAt, fileDate,
                          "a session with no spoken moment is dated by its own file, never a neighbour's")
        },

        TestCase("A session in a git worktree finds its transcript by its id, and keeps its time") { t in
            let spoke = "2025-10-02T09:30:00Z"
            let own = #"{"type":"assistant","timestamp":"\#(spoke)","message":{"role":"assistant"}}"#
            guard let session = probedSession(own: own, ownFolder: "-home-dev-project--worktrees-feature") else {
                return t.fail("the probe did not run")
            }
            t.expectEqual(session.hasTranscript, true, "the transcript filed under the worktree is found")
            t.expectEqual(session.modifiedAt, ISO8601DateFormatter().date(from: spoke), "and its time read")
        },

        // D184: the move is read where the session runs, by the probe every
        // screen uses, and its `cwd` is left as it is for the transcript.
        TestCase("The probe reports where the person moved a session, and leaves its cwd alone") { t in
            let own = #"{"type":"assistant","timestamp":"2025-10-01T08:00:00Z","message":{"role":"assistant"}}"#
            guard let moved = probedSession(own: own, move: "/home/dev/other-project\n") else {
                return t.fail("the probe did not run")
            }
            t.expectEqual(moved.movedTo, "/home/dev/other-project", "the folder the move file names")
            t.expectEqual(moved.cwd, "/home/dev/project", "its own folder, where its transcript is")
            t.expectEqual(moved.hasTranscript, true, "and its transcript still found there")
            t.expectNil(probedSession(own: own)?.movedTo, "never moved: nothing")
            t.expectNil(probedSession(own: own, move: "other-project")?.movedTo, "a relative path is no folder")
        },

        // Items 93–94 of the 3.0.98 retest: a session running from a project's copy in the Trash was a project of its
        // own, named after the copy, and stayed after Remove. Where it was thrown from is read where it runs.
        TestCase("A session running from a folder in the Trash belongs to the folder it was thrown from") { t in
            let own = #"{"type":"assistant","timestamp":"2025-10-01T08:00:00Z","message":{"role":"assistant"}}"#
            guard let trashed = probedSession(own: own, trashed: "/home/dev/prova%2098") else { return t.fail("the probe did not run") }
            t.expectEqual(trashed.movedTo, "/home/dev/prova 98/sub", "the folder its .trashinfo names, below it as it ran")
            t.expect(trashed.cwd.hasSuffix("/.local/share/Trash/files/project.2/sub"), "its cwd left as it is, for its transcript: \(trashed.cwd)")
            t.expectNil(probedSession(own: own)?.movedTo, "a session in no Trash: nothing")
        },

        // Entry 112: its file still names the folder as it was at start; only the process has followed it into the Trash.
        TestCase("A session whose folder was thrown in the Trash while it ran belongs to the folder it was thrown from") { t in
            let home = FileManager.default.temporaryDirectory.appendingPathComponent("lbtest-thrown-\(UUID().uuidString)").path
            let fm = FileManager.default
            defer { try? fm.removeItem(atPath: home) }
            let copy = home + "/.local/share/Trash/files/gone.4"
            try? fm.createDirectory(atPath: copy, withIntermediateDirectories: true)
            try? fm.createDirectory(atPath: home + "/.local/share/Trash/info", withIntermediateDirectories: true)
            try? fm.createDirectory(atPath: home + "/.claude/sessions", withIntermediateDirectories: true)
            try? fm.createDirectory(atPath: home + "/bin", withIntermediateDirectories: true)
            _ = fm.createFile(atPath: home + "/.local/share/Trash/info/gone.4.trashinfo", contents: Data("[Trash Info]\nPath=/home/dev/prova102/gone\n".utf8))
            _ = fm.createFile(atPath: home + "/bin/tmux", contents: Data("#!/bin/sh\nexit 0\n".utf8), attributes: [.posixPermissions: 0o755])
            let running = Process()
            running.executableURL = URL(fileURLWithPath: "/bin/sleep")
            running.arguments = ["30"]
            running.currentDirectoryURL = URL(fileURLWithPath: copy)
            guard (try? running.run()) != nil else { return t.fail("no process to run in the Trash") }
            defer { running.terminate(); running.waitUntilExit() }
            let file = #"{"pid":\#(running.processIdentifier),"sessionId":"\#(ownId)","cwd":"/home/dev/prova102/gone","entrypoint":"cli","kind":"interactive","status":"idle"}"#
            _ = fm.createFile(atPath: home + "/.claude/sessions/\(running.processIdentifier).json", contents: Data(file.utf8))
            guard let output = runProbe(home: home),
                  let session = (try? RemoteSessionsDecoder.report(from: Data(output.utf8), host: "node", at: Date()))?.sessions.first
            else { return t.fail("the probe did not run") }
            if FileManager.default.fileExists(atPath: "/proc/self/cwd") {
                t.expectEqual(session.trashedFrom, "/home/dev/prova102/gone", "where the process runs, read from /proc")
            } else {
                t.expectNil(session.trashedFrom, "a machine with no /proc says nothing")
            }
            t.expectEqual(session.cwd, "/home/dev/prova102/gone", "its cwd left as its file names it, for its transcript")
        },

        TestCase("The rows of a machine put a session from the Trash under the project it was thrown from") { t in
            let object: [String: Any] = [
                "pid": 11, "sessionId": ownId, "cwd": "/home/dev/.local/share/Trash/files/prova98", "trashedFrom": "/home/dev/prova98",
                "activityEpoch": 1_760_000_000, "status": "busy", "kind": "interactive", "entrypoint": "cli",
                "contextTail": #"{"type":"assistant","timestamp":"2025-10-01T08:00:00Z","message":{"role":"assistant","model":"m","usage":{"input_tokens":1}}}"#,
            ]
            let data = (try? JSONSerialization.data(withJSONObject: ["sessions": [object]])) ?? Data()
            guard let report = try? RemoteSessionsDecoder.report(from: data, host: "node", at: Date()) else { return t.fail("not decoded") }
            let rows = V1ProbeSource.rows(from: report, identity: V1SourceIdentity(kind: .node, name: "node"), at: Date())
            t.expectEqual(rows.first?.session.path, "/home/dev/prova98", "the project's, not a project named after the copy")
        },

        TestCase("The decoder dates a session by the last timestamp of the tail it was sent") { t in
            func decoded(_ tail: String) -> LiveSession? {
                let object: [String: Any] = [
                    "pid": 11, "sessionId": ownId, "cwd": "/home/dev/project", "activityEpoch": 1_760_000_000,
                    "status": "idle", "contextTail": tail,
                ]
                let data = (try? JSONSerialization.data(withJSONObject: [object])) ?? Data()
                return (try? RemoteSessionsDecoder.decode(data, host: "node"))?.first
            }
            let tail = #"{"type":"assistant","timestamp":"2025-10-01T08:00:00Z"}"# + "\n" + #"{"type":"last-prompt","timestamp":null}"#
            t.expectEqual(decoded(tail)?.modifiedAt, ISO8601DateFormatter().date(from: "2025-10-01T08:00:00Z"),
                          "the tail's last spoken moment wins over the files' dates")
            t.expectEqual(decoded(#"{"type":"last-prompt"}"#)?.modifiedAt, Date(timeIntervalSince1970: 1_760_000_000),
                          "nothing timed in the tail: the files' date the probe sent")
        },
    ])

    /// The one session the probe reports from a home where its project holds
    /// two conversations: its own (`own`, in `ownFolder` when given, dated
    /// `ownDate` when given) and a neighbour's, written now. The probe runs for
    /// real, under `python3`, as it runs on the other machine.
    static func probedSession(own: String, ownFolder: String? = nil, ownDate: Date? = nil,
                              sessionFileDate: Date? = nil, move: String? = nil, trashed: String? = nil) -> LiveSession? {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("lbtest-activity-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: home) }
        // Thrown in the Trash from `trashed` (a file manager's way: the copy under files/, its .trashinfo under info/),
        // the session runs from the copy, below it.
        let cwd = trashed == nil ? "/home/dev/project" : "\(home)/.local/share/Trash/files/project.2/sub"
        let encoded = "-" + String(cwd.dropFirst().map { $0.isLetter || $0.isNumber ? $0 : "-" })
        let pid = ProcessInfo.processInfo.processIdentifier
        let fm = FileManager.default
        do {
            for folder in [".claude/sessions", ".claude/projects/\(encoded)", ".claude/projects/\(ownFolder ?? encoded)", "bin"] {
                try fm.createDirectory(atPath: "\(home)/\(folder)", withIntermediateDirectories: true)
            }
            let sessionFile = "\(home)/.claude/sessions/\(pid).json"
            try #"{"pid":\#(pid),"sessionId":"\#(ownId)","cwd":"\#(cwd)","entrypoint":"cli","kind":"interactive","status":"idle"}"#
                .write(toFile: sessionFile, atomically: true, encoding: .utf8)
            let ownPath = "\(home)/.claude/projects/\(ownFolder ?? encoded)/\(ownId).jsonl"
            try (own + "\n").write(toFile: ownPath, atomically: true, encoding: .utf8)
            let neighbour = #"{"type":"assistant","timestamp":"2026-10-16T08:00:00Z","message":{"role":"assistant"}}"#
            try (neighbour + "\n").write(toFile: "\(home)/.claude/projects/\(encoded)/\(neighbourId).jsonl",
                                         atomically: true, encoding: .utf8)
            if let ownDate { try fm.setAttributes([.modificationDate: ownDate], ofItemAtPath: ownPath) }
            if let sessionFileDate { try fm.setAttributes([.modificationDate: sessionFileDate], ofItemAtPath: sessionFile) }
            if let move {
                try fm.createDirectory(atPath: SessionMoves.directory(home: home), withIntermediateDirectories: true)
                try move.write(toFile: SessionMoves.directory(home: home) + "/" + ownId, atomically: true, encoding: .utf8)
            }
            if let trashed {
                try fm.createDirectory(atPath: "\(home)/.local/share/Trash/info", withIntermediateDirectories: true)
                try fm.createDirectory(atPath: "\(home)/.local/share/Trash/files/project.2/sub", withIntermediateDirectories: true)
                try "[Trash Info]\nPath=\(trashed)\nDeletionDate=2026-12-05T09:00:00\n"
                    .write(toFile: "\(home)/.local/share/Trash/info/project.2.trashinfo", atomically: true, encoding: .utf8)
            }
            try "#!/bin/sh\nexit 0\n".write(toFile: "\(home)/bin/tmux", atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: "\(home)/bin/tmux")
        } catch {
            return nil
        }
        guard let output = runProbe(home: home) else { return nil }
        return (try? RemoteSessionsDecoder.report(from: Data(output.utf8), host: "node", at: Date()))?.sessions.first
    }

    /// The probe piped to `python3`, as `RemoteSessionReader` pipes it over ssh,
    /// with `home` as its home.
    static func runProbe(home: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-"]
        process.environment = ["PATH": "\(home)/bin:/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin", "HOME": home]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        try? input.fileHandleForWriting.write(contentsOf: Data(RemoteProbeScript.script.utf8))
        try? input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}
