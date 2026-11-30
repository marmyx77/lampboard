import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A request about a thing at a version (A-I09), the thing that moved (A-I10), and the run
/// that is still at work (A-I28). Cases of Paperclip's `issue-thread-interactions-service`
/// (svc), `issue-thread-interaction-routes` (routes) and `issue-thread-interactions` (sh).
enum RequestTargetSuite {

    typealias Q = RequestCircuitSuite

    static func folder(_ lampd: RealLampD) -> String {
        let folder = lampd.home + "/shop"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        // The project's folder, registered as the person's devices register it.
        _ = try? ProjectsStore(paths: Q.desk(lampd).paths).attach(folder)
        return folder
    }
    static func write(_ text: String, _ path: String) { try? Data(text.utf8).write(to: URL(fileURLWithPath: path)) }
    static func confirm(_ target: String, prompt: String = "Approve the plan?", more: String = "") -> String {
        #"{"kind":"request_confirmation"\#(more),"payload":{"version":1,"prompt":"\#(prompt)","target":\#(target)}}"#
    }
    static func file(_ folder: String, _ path: String = "PLAN.md", more: String = "") -> String { #"{"type":"file","folder":"\#(folder)","path":"\#(path)"\#(more)}"# }
    static func sha(_ text: String) -> String { TargetReader.sha256(Data(text.utf8)) }
    static func git(_ folder: String, _ words: [String]) -> String {
        (try? Command.run("/usr/bin/env", ["git", "-C", folder, "-c", "user.name=x", "-c", "user.email=x@example.com"] + words, deadline: 20))?.output.trimmed ?? ""
    }
    static func bound(_ lampd: RealLampD, _ item: String) -> RequestBound? { RequestBound(Q.row(lampd, item)?.bound) }

    /// A run in a state, carrying nothing.
    static func run(_ lampd: RealLampD, _ id: String, _ state: RunState, folder: String = "/w/shop") {
        try? Q.store(lampd)?.write { tx in
            let now = Date(), spec = TaskSpec(id: id, adapter: .claude, folder: folder, instructions: "x")
            try tx.insert(Engine.Execution(id: id, item: nil, origin: "auto", status: "ready", spec: spec, createdAt: now, updatedAt: now))
            try tx.insert(Engine.Run(execution: id, n: 1, state: state, unit: "u", account: "a", at: now))
        }
    }
    static func run(_ lampd: RealLampD, _ id: String, to state: RunState) {
        try? Q.store(lampd)?.write { tx in _ = try tx.query("UPDATE runs SET state = '\(state.rawValue)' WHERE execution = '\(id)'") }
    }

    static let suite = TestSuite("lampd: a request and what it is about", [

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › accepts issue document targets for request_confirmation interactions
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › forwards plan-document confirmations to the interaction service for revision validation
        TestCase("sh :212 and routes :1836: bound to a file at the version lampd reads, its words and its kept bytes") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = folder(lampd)
            write("v1", folder + "/PLAN.md")
            t.expectEqual(Q.file(lampd, "p", confirm(file(folder, more: #","label":"Plan v2","revisionNumber":2,"href":"https://example.com/plan""#))).code, 0)
            let whole = bound(lampd, "p")?.whole
            t.expectEqual(whole?.target, ItemTarget(kind: .file, folder: folder, path: "PLAN.md", revision: sha("v1"), number: 2, label: "Plan v2", href: "https://example.com/plan"))
            t.expectEqual(whole?.isKept, true)
            let shown = Q.show(lampd, "p")["request"] as? [String: Any]
            t.expectEqual((((shown?["bound"] as? [[String: Any]])?.first)?["target"] as? [String: Any])?["sha256"] as? String, sha("v1"))
            t.expectEqual(Q.respond(lampd, "p", #"{"decision":"accept"}"#).code, 0, "nothing moved")
        },

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › accepts custom targets for request_confirmation interactions
        TestCase("sh :244: a thing named by its author, with an address the person's devices open; its version is as it says and is not looked at") { t in
            guard let lampd = RealLampD(t) else { return }
            for (n, href) in ["https://example.com/checklist", "http://example.com/checklist"].enumerated() {
                t.expectEqual(Q.file(lampd, "c\(n)", confirm(#"{"type":"custom","key":"external-checklist","revisionId":"checklist-v1","revisionNumber":1,"label":"Checklist v1","href":"\#(href)"}"#, more: #","parallel":true"#)).code, 0, href)
                t.expectEqual(bound(lampd, "c\(n)")?.whole?.target, ItemTarget(kind: .custom, key: "external-checklist", revision: "checklist-v1", number: 1, label: "Checklist v1", href: href))
                t.expectEqual(Q.respond(lampd, "c\(n)", #"{"decision":"accept"}"#).code, 0)
            }
            t.expectEqual(Q.file(lampd, "page", confirm(#"{"type":"artifact","url":"https://example.com/a","version":"7"}"#)).code, 0)
            // Theirs takes a path of its own pages and a fragment: no device of the person's opens one.
            for bad in [##"{"type":"custom","key":"k","href":"#document-plan"}"##, #"{"type":"custom"}"#, #"{"type":"artifact","url":"https://example.com/a"}"#, #"{"type":"file","folder":"rel","path":"x"}"#,
                        #"{"type":"file","folder":"/w","path":"../x"}"#, #"{"type":"file","folder":"/w","path":"x","sha256":"zz"}"#, #"{"type":"commit","folder":"/w","ref":"--upload-pack=x"}"#,
                        #"{"type":"commit","folder":"/w","ref":"a..b"}"#, #"{"type":"commit","folder":"/w","ref":"main","sha":"abc"}"#, #"{"type":"door","key":"k"}"#] {
                let out = Q.file(lampd, "bad", confirm(bad))
                t.expect(out.code == 1 && out.err.contains("target."), "\(bad): \(out.err)")
            }
            t.expectNil(Q.row(lampd, "bad"))
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › rejects creating a plan confirmation against a stale document revision and accepts the current one
        TestCase("svc :3944: a version read before another was written is refused when it is asked, and the current one is taken") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = folder(lampd)
            write("v2", folder + "/PLAN.md")
            let stale = Q.file(lampd, "p", confirm(file(folder, more: #","sha256":"\#(sha("v1"))""#)))
            t.expect(stale.code == 1 && stale.err.contains("read it again, then ask"), stale.err)
            t.expectNil(Q.row(lampd, "p"))
            t.expectNil(Q.state(lampd)["p"], "nothing is written")
            t.expectEqual(Q.file(lampd, "p", confirm(file(folder, more: #","sha256":"\#(sha("v2"))""#))).code, 0)
            for (path, words) in [("NOPE.md", "is not there"), ("link", "not a file inside its folder"), ("sub", "not a file inside its folder")] {
                if path == "link" { try? FileManager.default.createSymbolicLink(atPath: folder + "/link", withDestinationPath: "/etc/hostname") }
                if path == "sub" { try? FileManager.default.createDirectory(atPath: folder + "/sub", withIntermediateDirectories: true) }
                let out = Q.file(lampd, "x", confirm(file(folder, path)))
                t.expect(out.code == 1, "\(path): \(out.err)")
                if path != "sub" { t.expect(out.err.contains(words), "\(path): \(out.err)") }
            }
            t.expect(Q.file(lampd, "x", confirm(file("/no/such/folder"))).err.contains("is not there"), "its folder")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › expires request confirmations when the watched issue document revision changes
        TestCase("svc :3833: the file changes while the person reads: the yes is refused with both versions, it expires, its agent is told, and nothing is accepted") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = folder(lampd)
            for (id, response) in [("yes", #"{"decision":"accept"}"#), ("no", #"{"decision":"reject"}"#), ("junk", #"{"decision":"maybe"}"#)] {
                write("v1 of \(id)", folder + "/PLAN.md")
                t.expectEqual(Q.file(lampd, id, confirm(file(folder), prompt: "Approve \(id)?", more: #","parallel":true"#)).code, 0)
                write("v2 of \(id)", folder + "/PLAN.md")
                let out = Q.respond(lampd, id, response)
                t.expectEqual(out.code, 1)
                for words in ["PLAN.md changed since it was asked", String(sha("v1 of \(id)").prefix(12)), String(sha("v2 of \(id)").prefix(12))] { t.expect(out.err.contains(words), out.err) }
                t.expectEqual(Q.row(lampd, id)?.state, .expired)
                t.expectEqual(Q.row(lampd, id)?.resolvedBy, "lampd")
                let result = Q.result(lampd, id)
                t.expectEqual(result["outcome"] as? String, "stale_target")
                t.expectEqual((result["staleTarget"] as? [String: Any])?["sha256"] as? String, sha("v1 of \(id)"), "the old one is kept")
                t.expectEqual(bound(lampd, id)?.whole?.target.revision, sha("v2 of \(id)"), "and the one it is at")
                t.expectEqual(Q.state(lampd)[id]?.closed?.reason, .staleTarget)
                for _ in 0..<2 { t.expect(Q.respond(lampd, id, response).err.contains("expired already"), "and again") }
                t.expectEqual(lampd.run(["round"]).code, 0)
                let told = AnswerCourier.messages(Q.state(lampd), now: Date(), only: [id])
                t.expectEqual(told.count, 1, "its agent is told once, whatever is sent after")
                t.expect(told.first.map { AnswerCourier.note($0.word.message, in: $0.entry, paths: Q.desk(lampd).paths) }?.contains("read that thing again and ask anew") == true, "what it reads")
                t.expect(AnswerCourier.due(Q.state(lampd), now: Date(), only: [id]).isEmpty, "and it is no answer of theirs")
            }
            let row = ItemReach.inbox(paths: Q.desk(lampd).paths, state: Q.state(lampd), now: Date(), heartbeat: Date()).rows.first { $0.id == "yes" }
            t.expectEqual(row?.place?.view, "expired", "not Done")
        },

        TestCase("a file that is gone, one put back, and one that cannot be looked at") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = folder(lampd)
            for id in ["gone", "back", "lost"] {
                write(id, folder + "/\(id).md")
                t.expectEqual(Q.file(lampd, id, confirm(file(folder, "\(id).md"), prompt: "Approve \(id)?", more: #","parallel":true"#)).code, 0)
            }
            try? FileManager.default.removeItem(atPath: folder + "/gone.md")
            t.expect(Q.respond(lampd, "gone", #"{"decision":"accept"}"#).err.contains("is no more"), "gone")
            t.expectEqual(Q.row(lampd, "gone")?.state, .expired)
            write("another", folder + "/back.md")
            write("back", folder + "/back.md")
            t.expectEqual(Q.respond(lampd, "back", #"{"decision":"accept"}"#).code, 0, "the same bytes are the same version")
            try? FileManager.default.moveItem(atPath: folder, toPath: folder + "-away")
            t.expect(Q.respond(lampd, "lost", #"{"decision":"accept"}"#).err.contains("cannot be looked at now"), "its folder is away")
            t.expectEqual(Q.row(lampd, "lost")?.state, .pending, "neither the same nor another: nothing is decided")
            t.expectEqual(try? Q.desk(lampd).markMoved(Q.state(lampd)), [])
            write("a file where the folder was", folder)
            t.expectEqual(try? Q.desk(lampd).markMoved(Q.state(lampd)), [])
            t.expectEqual(Q.row(lampd, "lost")?.state, .pending)
            try? FileManager.default.removeItem(atPath: folder)
            try? FileManager.default.moveItem(atPath: folder + "-away", toPath: folder)
            t.expectEqual(Q.respond(lampd, "lost", #"{"decision":"accept"}"#).code, 0)
        },

        TestCase("a commit: one more pushed while the person reads, and the yes to the one before does not count") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = folder(lampd)
            guard FileManager.default.fileExists(atPath: "/usr/bin/git") else { return t.fail("git is needed") }
            _ = git(folder, ["init", "-q", "-b", "main"])
            _ = git(folder, ["commit", "-q", "--allow-empty", "-m", "one"])
            let one = git(folder, ["rev-parse", "HEAD"])
            let target = #"{"type":"commit","folder":"\#(folder)","ref":"main"}"#
            t.expectEqual(Q.file(lampd, "c", confirm(target, prompt: "Merge it?")).code, 0)
            t.expectEqual(bound(lampd, "c")?.whole?.target.revision, one)
            t.expect(Q.file(lampd, "n", confirm(#"{"type":"commit","folder":"\#(folder)","ref":"nope"}"#)).err.contains("is not there"), "no such branch")
            _ = git(folder, ["commit", "-q", "--allow-empty", "-m", "two"])
            let out = Q.respond(lampd, "c", #"{"decision":"accept"}"#)
            t.expect(out.code == 1 && out.err.contains("main changed since it was asked") && out.err.contains(String(one.prefix(12))), out.err)
            t.expectEqual(Q.row(lampd, "c")?.state, .expired)
            let plain = lampd.home + "/plain"
            try? FileManager.default.createDirectory(atPath: plain, withIntermediateDirectories: true)
            t.expect(Q.file(lampd, "x", confirm(#"{"type":"commit","folder":"\#(plain)","ref":"main"}"#)).err.contains("git cannot read"), "no repository is not «gone»")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › preserves resolved request_item_verdicts items when the watched issue document revision changes
        TestCase("svc :4066: verdicts given are kept when what they were about moves; a thing of its own that moved takes no verdict, the others do") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = folder(lampd)
            for name in ["api", "docs", "tests", "SPEC"] { write(name, folder + "/\(name).md") }
            func thing(_ id: String) -> String { #"{"id":"\#(id)","label":"\#(id)","target":\#(file(folder, id + ".md"))}"# }
            let list = #"{"kind":"request_item_verdicts","payload":{"version":1,"prompt":"Review.","target":\#(file(folder, "SPEC.md")),"items":[\#(["api", "docs", "tests"].map(thing).joined(separator: ","))]}}"#
            t.expectEqual(Q.file(lampd, "v", list).code, 0)
            t.expectEqual(bound(lampd, "v")?.rows.map(\.place), ["target", "items.api", "items.docs", "items.tests"])
            t.expectEqual(Q.respond(lampd, "v", #"{"verdicts":[{"id":"api","verdict":"approve"}]}"#).code, 0)
            write("changed", folder + "/docs.md")
            let out = Q.respond(lampd, "v", #"{"verdicts":[{"id":"docs","verdict":"approve"},{"id":"tests","verdict":"approve"}]}"#)
            t.expect(out.code == 1 && out.err.contains("docs: docs.md changed") && !out.err.contains("tests:"), out.err)
            t.expectEqual(Q.row(lampd, "v")?.state, .pending)
            t.expectEqual((Q.result(lampd, "v")["items"] as? [Any])?.count, 1, "nothing of that sheet")
            t.expectEqual(Q.respond(lampd, "v", #"{"verdicts":[{"id":"tests","verdict":"approve"}]}"#).code, 0, "the others are judged")
            write("another spec", folder + "/SPEC.md")
            let last = Q.respond(lampd, "v", #"{"verdicts":[{"id":"docs","verdict":"reject","reason":"No"}]}"#)
            t.expect(last.code == 1 && last.err.contains("SPEC.md changed"), last.err)
            let result = Q.result(lampd, "v")
            t.expectEqual((result["items"] as? [[String: Any]])?.map { "\($0["id"]!) \($0["verdict"]!)" }, ["api approve", "tests approve"])
            t.expectEqual([result["outcome"] as? String, "\(result["complete"] ?? "")"], ["stale_target", "\(false as NSNumber)"])
        },

        // theirs: server/src/services/native-runtime/native-confirmation-replay.test.ts › native accepted confirmation replay › does not let replaying acceptance bypass a revised plan target
        TestCase("replay :234: an answer sent again after the thing moved is no way round: it was answered, or it expired") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = folder(lampd)
            write("v1", folder + "/PLAN.md")
            t.expectEqual(Q.file(lampd, "p", confirm(file(folder))).code, 0)
            t.expectEqual(Q.respond(lampd, "p", #"{"decision":"accept"}"#).code, 0)
            write("v2", folder + "/PLAN.md")
            t.expect(Q.respond(lampd, "p", #"{"decision":"accept"}"#).out.contains("said already"), "of the version it was about")
            t.expectEqual(bound(lampd, "p")?.whole?.target.revision, sha("v1"), "what was approved is v1, and says so")
            t.expectEqual(Q.file(lampd, "p2", confirm(file(folder))).code, 0)
            t.expectEqual(Q.row(lampd, "p2")?.state, .pending, "v2 asks anew")
        },

        TestCase("the round says what moved and closes nothing: nobody is told, the question stays the person's, and one that cannot be looked at stops no other") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = folder(lampd)
            for name in ["a", "b", "c"] {
                write(name, folder + "/\(name).md")
                t.expectEqual(Q.file(lampd, name, confirm(file(folder, name + ".md"), prompt: "Approve \(name)?", more: #","parallel":true"#)).code, 0)
            }
            let looked = Q.Said()
            let desk = RequestDesk(paths: Q.desk(lampd).paths, reader: TargetReader { target in looked.add(target.path ?? ""); return target.path == "a.md" ? .cannotTell("busy") : TargetReader.read(target) })
            t.expectEqual(try? desk.markMoved(Q.state(lampd)), [])
            t.expectEqual(looked.all, [], "none is read")
            for name in ["a", "b"] { write(name + " changed", folder + "/\(name).md") }
            t.expectEqual(try? desk.markMoved(Q.state(lampd)), ["b"])
            t.expectEqual(looked.all, ["a.md", "b.md"])
            func changed(_ id: String) -> Bool? { bound(lampd, id)?.whole?.isChanged }
            t.expectEqual(["a", "b", "c"].map(changed), [false, true, false])
            t.expectEqual(lampd.run(["round"]).code, 0)
            t.expectEqual(["a", "b", "c"].map(changed), [true, true, false], "with nothing busy")
            t.expectEqual(["a", "b", "c"].map { Q.row(lampd, $0)?.state }, [.pending, .pending, .pending])
            t.expect(["a", "b", "c"].allSatisfy { Q.state(lampd)[$0]?.isOpen == true && Q.state(lampd)[$0]?.thread.isEmpty == true }, "nothing is closed, nothing is said")
            t.expectEqual(AnswerCourier.messages(Q.state(lampd), now: Date()).count, 0, "with no answer refused, nobody is told")
            guard case .array(let rows)? = RequestRoadsSuite.facts(RequestRoadsSuite.source(lampd), "b")?.bound, case .object(let first)? = rows.first else { return t.fail("no facts") }
            t.expectEqual(first["changed"], .bool(true), "the row says so before the tap")
            write("b", folder + "/b.md")
            t.expectEqual(try? desk.markMoved(Q.state(lampd)), ["b"])
            t.expectEqual(changed("b"), false, "put back as it was")
            // Put away by another road, and its row not settled yet: it is that road's.
            write("c changed", folder + "/c.md")
            try? RegistroStore(paths: desk.paths).append([RegistroEvent(at: Date(), .closed(item: "c", reason: .archived, by: "mac"))])
            t.expectEqual(try? desk.markMoved(Q.state(lampd)), [])
            t.expectEqual(changed("c"), false)
            t.expectEqual(Q.respond(lampd, "b", #"{"decision":"accept"}"#).code, 0, "a mark of a moment ago takes no answer away")
        },

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › exact document revision reads › returns the requested immutable revision for an authorized $name
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › exact document revision reads › denies a $name without current issue read access before looking up the revision
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › exact document revision reads › returns not found for a missing issue without asking for its document
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › exact document revision reads › returns not found when the revision does not belong to the requested issue and key
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › exact document revision reads › rejects $name before document lookup
        TestCase("routes :707, :727, :743, :749, :758: the exact version it was asked of, whatever the file is now; another item's, another version's and a malformed one refused") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = folder(lampd)
            write("The exact version that was reviewed.", folder + "/PLAN.md")
            t.expectEqual(Q.file(lampd, "p", confirm(file(folder))).code, 0)
            let was = sha("The exact version that was reviewed.")
            write("Something else.", folder + "/PLAN.md")
            func revision(_ words: [String]) -> RealLampD.Out { lampd.run(["item", "revision"] + words) }
            for words in [["--item", "p"], ["--item", "p", "--sha", was]] { t.expectEqual(revision(words).out, "The exact version that was reviewed.", "\(words)") }
            t.expectEqual(Q.respond(lampd, "p", #"{"decision":"accept"}"#).code, 1)
            t.expectEqual(Q.row(lampd, "p")?.state, .expired)
            t.expectEqual(revision(["--item", "p"]).out, "The exact version that was reviewed.", "expired, it is still the one it was asked of")
            for (words, sentence) in [(["--item", "nope"], "no such item"), (["--item", "p", "--sha", sha("other")], "was not asked of that version"),
                                      (["--item", "p", "--sha", "latest"], "sixty-four hexadecimal"), (["--item", "p", "--sha", was.uppercased()], "sixty-four hexadecimal")] {
                let out = revision(words)
                t.expect(out.code == 1 && out.err.contains(sentence) && out.out.isEmpty, "\(words): \(out.err)")
            }
            let call = "LAMPBOARD_RUN_PROJECT=blog \(lampd.binary) item revision --item p"
            let denied = RealLampD.run("/bin/bash", ["-c", call], home: lampd.home)
            t.expect(denied.code == 1 && denied.err.contains("another project") && denied.out.isEmpty, denied.err)
            let kept = Q.desk(lampd).paths.stateDirectory + "/targets/" + was
            t.expectEqual((try? FileManager.default.attributesOfItem(atPath: kept))?[.posixPermissions] as? Int, 0o600)
            write("Changed by hand.", kept)
            t.expect(revision(["--item", "p"]).err.contains("not kept"), "bytes that are not its own are not shown as it")
        },

        TestCase("a file too large to keep is bound and judged all the same, and says its bytes are not kept") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = folder(lampd)
            write(String(repeating: "x", count: TargetCopies.maxBytes + 1), folder + "/BIG.md")
            t.expectEqual(Q.file(lampd, "p", confirm(file(folder, "BIG.md"))).code, 0)
            t.expectEqual(bound(lampd, "p")?.whole?.isKept, false)
            t.expect(lampd.run(["item", "revision", "--item", "p"]).err.contains("not kept"), "said")
            t.expectEqual(Q.respond(lampd, "p", #"{"decision":"accept"}"#).code, 0)
        },

        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › returns the original card for an identical retry after a plan revision landed
        TestCase("plan-review :333: the same key after the file changed is the first card, not a conflict and not a second one") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = folder(lampd)
            write("v1", folder + "/PLAN.md")
            let ask = confirm(file(folder, more: #","sha256":"\#(sha("v1"))""#), more: #","idempotencyKey":"retry-key""#)
            t.expectEqual(Q.file(lampd, "p", ask).code, 0)
            write("v2", folder + "/PLAN.md")
            let again = Q.file(lampd, "p2", ask)
            t.expectEqual([again.out.trimmed, "\(again.code)"], ["p", "0"])
            t.expectEqual(bound(lampd, "p")?.whole?.target.revision, sha("v1"))
            t.expectNil(Q.row(lampd, "p2"))
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › projects %s readiness until its source workspace settles
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › refuses request_confirmation accept until the source run records a successful workspace_finalize
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › refuses request_confirmation accept while a workspace_finalize is running on a live source run
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › refuses request_checkbox_confirmation accept until the source run records a successful workspace_finalize
        TestCase("svc :4340, :4465, :4591, :4687: the run that asks is at work: a yes waits and says so, on the row too; it ends, and the same yes is taken") { t in
            guard let lampd = RealLampD(t) else { return }
            for (n, (request, yes)) in [(Q.confirm, #"{"decision":"accept"}"#), (Q.boxes, #"{"decision":"accept","selectedOptionIds":["w1"]}"#)].enumerated() {
                for state in [RunState.running, .stopping, .settling] {
                    let id = "t\(n)\(state.rawValue)"
                    run(lampd, id, state)
                    t.expectEqual(RequestTaskSuite.ask(lampd, id, request, of: id).code, 0)
                    let out = Q.respond(lampd, id, yes)
                    t.expect(out.code == 1 && out.err.contains("still at work"), "\(id): \(out.err)")
                    t.expectEqual(Q.row(lampd, id)?.state, .pending)
                    t.expectEqual((Q.show(lampd, id)["request"] as? [String: Any])?["preparing"] as? Bool, true)
                    t.expectEqual(RequestRoadsSuite.facts(RequestRoadsSuite.source(lampd), id)?.preparing, true, "the phone's row")
                    run(lampd, id, to: .succeeded)
                    t.expectEqual(RequestRoadsSuite.facts(RequestRoadsSuite.source(lampd), id)?.preparing, nil)
                    t.expectEqual(Q.respond(lampd, id, yes).code, 0, "with nothing to open again")
                    t.expectNil((Q.show(lampd, id)["request"] as? [String: Any])?["preparing"], "svc :4384: none on what is settled")
                }
            }
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › does not keep preparing after a %s finalize
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › keeps live %s decisions available while the workspace is active
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › allows request_confirmation accept when the source run finalized but a foreign run is mid-flight
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › allows request_confirmation accept when the source run's workspace_finalize failed
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › allows request_confirmation accept when a running workspace_finalize is stale (source run ended)
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › allows request_checkbox_confirmation accept when the source run finalized but a foreign run is mid-flight
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › allows accept of suggest_tasks even when no successful workspace_finalize has landed
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › allows accept when the issue has no execution workspace attached
        TestCase("svc :4374, :4407, :4430, :4523, :4561, :4649, :4765, :4815: a no, an answer, a verdict and work wait for nothing; nor does a yes to a run that ended, however, another's, or none's") { t in
            guard let lampd = RealLampD(t) else { return }
            run(lampd, "live", .running)
            for (id, request, response) in [("no", Q.confirm, #"{"decision":"reject","reason":"No"}"#), ("q", Q.question("q", "Which?"), #"{"answers":[{"questionId":"q","optionIds":["a"]}]}"#),
                                            ("v", Q.verdicts, #"{"verdicts":[{"id":"a","verdict":"approve"}]}"#), ("w", Q.tasks, #"{"decision":"accept"}"#)] {
                t.expectEqual(RequestTaskSuite.ask(lampd, id, request, of: "live").code, 0)
                t.expectEqual(Q.respond(lampd, id, response).code, 0, id)
            }
            t.expectNil((Q.show(lampd, "no")["request"] as? [String: Any])?["preparing"], "answered, with its run still at work")
            for state in [RunState.failed, .timedOut, .cancelled, .interrupted, .unknown, .succeeded, .queued, .launching] {
                run(lampd, "r\(state.rawValue)", state)
                t.expectEqual(RequestTaskSuite.ask(lampd, "c\(state.rawValue)", Q.confirm, of: "r\(state.rawValue)").code, 0)
                t.expectEqual(Q.respond(lampd, "c\(state.rawValue)", #"{"decision":"accept"}"#).code, 0, state.rawValue)
            }
            t.expectEqual(Q.file(lampd, "none", Q.confirm).code, 0)
            t.expectEqual(Q.respond(lampd, "none", #"{"decision":"accept"}"#).code, 0, "asked by no run, while another is at work")
            t.expectEqual(RequestTaskSuite.ask(lampd, "lost", Q.confirm.replacingOccurrences(of: "Publish", with: "Print"), of: "nowhere").code, 0)
            t.expectEqual(Q.respond(lampd, "lost", #"{"decision":"accept"}"#).code, 0, "a run that is not known")
        },
    ])
}
