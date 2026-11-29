import Foundation
@testable import LampBoardCore
import TestKit

/// A run's log read a page at a time (E-E19), and what a page shows: Paperclip's
/// cases of run-log-store.test.ts and claude-local-adapter.test.ts at dadbc495,
/// and ours.
enum RunLogPageSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func record(_ seq: Int, _ text: String, _ stream: RunStream = .out, open: Bool = false, lost: Int = 0, end: Bool = false) -> [UInt8] {
        RunLogRecord(seq: seq, at: t0 + Double(seq), stream: stream, text: text, open: open, lost: lost, end: end).encoded()
    }

    static func log(_ count: Int, from: Int = 1, _ text: (Int) -> String = { "line \($0)" }) -> [UInt8] {
        (from..<(from + count)).flatMap { record($0, text($0)) }
    }

    /// Reads counted, and never past the size that was said.
    final class File {
        var bytes: [UInt8]
        var reads = 0
        var read = 0
        init(_ bytes: [UInt8]) { self.bytes = bytes }

        func page(_ query: RunLogQuery, size: Int? = nil, scan: Int = RunLogPager.scanLimit) -> RunLogPager.Part {
            let size = size ?? bytes.count
            let pager = RunLogPager(size: size, scanLimit: scan) { [self] offset, count in
                reads += 1
                guard offset < size else { return [] }
                let out = Array(bytes[offset..<min(size, offset + count)])
                read += out.count
                return out
            }
            return (try? pager.page(query)) ?? RunLogPager.Part()
        }
    }

    static func ask(from: Int? = nil, before: Int? = nil, limit: Int? = nil, show: RunLogQuery.Show? = nil, find: String? = nil) -> RunLogQuery {
        RunLogQuery(run: "t#1", from: from, before: before, limit: limit, show: show, find: find)
    }

    static func texts(_ part: RunLogPager.Part) -> [String] { part.entries.map(\.text) }

    static func stream(_ object: [String: Any]) -> String { RunErrorCorpus.json(object) }

    static func entries(_ object: [String: Any]) -> [RunLogEntry] {
        RunLogEntry.entries(RunLogRecord(seq: 1, at: t0, stream: .out, text: stream(object)))
    }

    static let suite = TestSuite("Run log pages", [

        TestCase("run-log-store.test.ts:421 — a reader that is caught up gets nothing and the same place; past the end too") { t in
            let file = File(log(3))
            let whole = file.page(ask(from: 0))
            t.expectEqual(texts(whole), ["line 1", "line 2", "line 3"])
            t.expectEqual(whole.next, file.bytes.count)
            t.expect(!whole.more && !whole.earlier, "all of it")
            for place in [whole.next, whole.next + 50] {
                let again = file.page(ask(from: place))
                t.expectEqual(texts(again), [])
                t.expectEqual(again.next, whole.next)
                t.expect(!again.more, "nothing more")
            }
            let empty = File([]).page(ask())
            t.expectEqual(empty.next, 0)
            t.expectEqual(texts(empty), [])
            t.expectNil(empty.lastAt)
        },

        TestCase("run-log-store.test.ts:432 — pages of a place, whole records each; one asked from the middle of a record begins at its beginning") { t in
            let file = File(log(10))
            var place = 0
            var seen: [String] = []
            while true {
                let part = file.page(ask(from: place, limit: 3))
                seen += texts(part)
                t.expect(part.entries.count <= 3, "three at most")
                guard part.more else { break }
                t.expect(part.next > place, "it goes on")
                place = part.next
            }
            t.expectEqual(seen, (1...10).map { "line \($0)" })
            let second = record(1, "line 1").count
            for place in [second - 1, second, second + 1, second + record(2, "line 2").count - 1] {
                let part = file.page(ask(from: place, limit: 1))
                t.expectEqual(texts(part), [place < second ? "line 1" : "line 2"], "asked at \(place)")
                t.expectEqual(part.start, place < second ? 0 : second)
                t.expectEqual(part.gaps, [], "and the one before it was the one before it")
            }
        },

        TestCase("The end of a log, and what comes before it, until its beginning") { t in
            let file = File(log(500))
            var part = file.page(ask())
            t.expectEqual(part.entries.count, 200, "what is not asked is 200")
            t.expectEqual(part.entries.first?.seq, 301)
            t.expectEqual(part.next, file.bytes.count)
            t.expect(part.earlier && !part.more, "the end")
            var all = part.entries.map(\.seq)
            while part.earlier {
                part = file.page(ask(before: part.start, limit: 150))
                t.expect(part.more, "something comes after it")
                all = part.entries.map(\.seq) + all
            }
            t.expectEqual(all, Array(1...500))
            t.expectEqual(file.page(ask(limit: 1)).entries.map(\.seq), [500])
            t.expectEqual(file.page(ask(before: 0)).entries.count, 0)
        },

        TestCase("run-log-store.test.ts:112 — a long last record is read whole from a compact tail") { t in
            let long = String(repeating: "é", count: 700_000)
            let file = File(log(5) + record(6, long) + record(7, "short"))
            let part = file.page(ask(limit: 2))
            t.expectEqual(part.entries.map(\.seq), [6, 7])
            t.expectEqual(part.entries.first?.text.count, 4000, "a page carries the beginning of it")
            t.expectEqual(part.entries.first?.cut, 696_000, "and how much it does not")
            t.expectEqual(file.page(ask(from: part.start, limit: 1)).entries.map(\.seq), [6], "the same from the other side")
            t.expectEqual(file.page(ask(from: part.start, limit: 1)).gaps, [])
        },

        TestCase("A record that is being written is not there; once it is whole it is, once") { t in
            let whole = log(4)
            let start = log(3).count
            for cut in start..<whole.count {
                let file = File(Array(whole[..<cut]))
                let part = file.page(ask(from: 0))
                t.expectEqual(part.entries.map(\.seq), [1, 2, 3], "\(cut - start) bytes of the fourth")
                t.expectEqual(part.next, start)
                t.expectEqual(part.rest, cut - start)
                t.expectEqual(file.page(ask()).entries.map(\.seq), [1, 2, 3], "from the end too")
                file.bytes = whole
                t.expectEqual(file.page(ask(from: part.next)).entries.map(\.seq), [4])
            }
        },

        TestCase("What is written while it is read is the next page's") { t in
            let file = File(log(10))
            let size = log(4).count + 5
            let part = file.page(ask(from: 0), size: size)
            t.expectEqual(part.entries.map(\.seq), [1, 2, 3, 4])
            t.expectEqual(file.page(ask(from: part.next)).entries.map(\.seq), Array(5...10))
        },

        TestCase("A hole in the numbers is said, at the beginning, in the middle and across two pages; a number twice is too") { t in
            let holed = File(log(2, from: 3) + log(2, from: 8))
            t.expectEqual(holed.page(ask(from: 0)).gaps, [.init(after: 0, before: 3), .init(after: 4, before: 8)])
            t.expectEqual(holed.page(ask()).gaps, [.init(after: 0, before: 3), .init(after: 4, before: 8)], "from the end")
            let first = holed.page(ask(from: 0, limit: 2))
            t.expectEqual(first.gaps, [.init(after: 0, before: 3)])
            t.expectEqual(holed.page(ask(from: first.next)).gaps, [.init(after: 4, before: 8)], "the page begins after it")
            t.expectEqual(holed.page(ask(limit: 2)).gaps, [.init(after: 4, before: 8)], "and so does the last")
            t.expectEqual(File(log(3) + log(1, from: 3)).page(ask(from: 0)).gaps, [.init(after: 3, before: 3)])
            t.expectEqual(File(log(2) + log(1, from: 4)).page(ask(from: 0)).gaps, [.init(after: 2, before: 4)], "one is enough")
            t.expectEqual(File(log(1, from: 2)).page(ask(from: 0)).gaps, [.init(after: 0, before: 2)], "the first")
            t.expectEqual(File(log(5)).page(ask(from: 0)).gaps, [])
        },

        TestCase("A line that cannot be read is said with its size, and what is around it is read") { t in
            for damage in ["{\"seq\":4,\"ts\":\"2027", "\u{0}\u{0}\u{0}", "", "[1,2]"] {
                let bytes = Array(damage.utf8) + [0x0A]
                let file = File(log(3) + bytes + log(2, from: 5))
                for part in [file.page(ask(from: 0)), file.page(ask())] {
                    t.expectEqual(part.entries.map(\.seq), [1, 2, 3, 5, 6], damage)
                    t.expectEqual(part.damaged, [.init(after: 3, at: t0 + 3, bytes: bytes.count)], damage)
                    t.expectEqual(part.gaps, [], "the one that is missing is that one")
                }
            }
            let more = File(log(3) + Array("x\n".utf8) + log(1, from: 7))
            t.expectEqual(more.page(ask(from: 0)).gaps, [.init(after: 3, before: 7)], "three are missing and one is damaged")
            t.expectEqual(File(log(3) + Array("x\n".utf8) + log(1, from: 6)).page(ask(from: 0)).gaps, [.init(after: 3, before: 6)], "two, and one damaged")
            let end = File(log(3) + Array("x\n".utf8))
            t.expectEqual(end.page(ask()).lastAt, t0 + 3, "the last moment there is")
            t.expectEqual(end.page(ask()).damaged.count, 1)
        },

        TestCase("A line no record can be is passed over without being held") { t in
            let monster = [UInt8](repeating: 0x61, count: 9_000_000)
            let file = File(log(2) + monster + [0x0A] + log(2, from: 4))
            var seqs: [Int] = [], damaged: [Int] = [], place = 0, more = true
            while more {
                let part = file.page(ask(from: place))
                seqs += part.entries.map(\.seq)
                damaged += part.damaged.map(\.bytes)
                t.expectEqual(part.gaps, [], "the one that is missing is that one")
                more = part.more
                place = part.next
            }
            t.expectEqual(seqs, [1, 2, 4, 5])
            t.expectEqual(damaged, [9_000_001])
            seqs = []
            damaged = []
            place = file.bytes.count
            while place > 0 {
                let part = file.page(ask(before: place))
                seqs = part.entries.map(\.seq) + seqs
                damaged += part.damaged.map(\.bytes)
                place = part.start
            }
            t.expectEqual(seqs, [1, 2, 4, 5], "backwards")
            t.expectEqual(damaged, [9_000_001])
        },

        TestCase("An end that was written is an end; one with something after it is not") { t in
            let end = record(4, "", .sys, end: true)
            let file = File(log(3) + end)
            let part = file.page(ask())
            t.expect(part.closed, "closed")
            t.expectEqual(part.entries.map(\.seq), [1, 2, 3], "and it is nothing to read")
            t.expectEqual(part.gaps, [])
            t.expect(!File(log(3)).page(ask()).closed, "not yet")
            t.expect(!File(log(3) + end + [0x7B]).page(ask()).closed, "somebody wrote after it")
            t.expect(!File(log(3) + end + record(5, "x")).page(ask()).closed, "a whole record after it")
        },

        TestCase("An unended line is said apart, by stream, while it is the stream's last word") { t in
            let file = File(log(2) + record(3, "downloading 4", .err, open: true) + record(4, "says ", .out, open: true))
            t.expectEqual(file.page(ask()).entries.map(\.seq), [1, 2])
            t.expectEqual(file.page(ask()).unfinished.map(\.text), ["downloading 4", "says "])
            t.expect(file.page(ask()).unfinished.allSatisfy { $0.open == true }, "open")
            t.expectEqual(file.page(ask(from: file.bytes.count)).unfinished.count, 2, "asked with nothing new, it is still so")
            file.bytes += record(5, "says it", .out)
            t.expectEqual(file.page(ask()).unfinished.map(\.text), ["downloading 4"], "the stream went on")
            t.expectEqual(file.page(ask()).entries.map(\.text), ["line 1", "line 2", "says it"])
            t.expectEqual(file.page(ask(from: 0, limit: 1)).unfinished, [], "a page that does not reach the end says nothing of it")
            t.expectEqual(file.page(ask()).gaps, [], "they have their numbers")
        },

        TestCase("Tools, errors, words: a page of what is asked, and a place to go on from when there is none") { t in
            let tool = stream(["type": "assistant", "message": ["content": [["type": "tool_use", "id": "a", "name": "Edit", "input": ["file_path": "test/Rètry.swift", "new_string": "secret body"]]]]])
            let bad = stream(["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "a", "is_error": true, "content": "1 failed"]]]])
            let file = File(record(1, "hello") + record(2, tool) + record(3, bad) + record(4, "a warning", .err) + record(5, "bye"))
            t.expectEqual(file.page(ask(show: .all)).entries.count, 5)
            t.expectEqual(file.page(ask(show: .tools)).entries.map(\.text), ["test/Rètry.swift"])
            t.expectEqual(file.page(ask(show: .tools)).entries.map(\.tool), ["Edit"])
            t.expectEqual(file.page(ask(show: .errors)).entries.map(\.text), ["1 failed", "a warning"])
            t.expectEqual(file.page(ask(find: "FAILED")).entries.map(\.seq), [3], "in any case")
            t.expectEqual(file.page(ask(find: "retry")).entries.map(\.seq), [2], "with any accent")
            t.expectEqual(file.page(ask(find: "edit")).entries.map(\.seq), [2], "the tool's name")
            t.expectEqual(file.page(ask(find: "secret body")).entries.map(\.seq), [], "what is not shown is not found")
            t.expectEqual(file.page(ask(show: .tools, find: "failed")).entries, [], "both")
            let none = file.page(ask(from: 0, find: "nothing"))
            t.expectEqual(none.next, file.bytes.count, "read to the end")
            t.expectEqual(file.page(ask(find: "")).entries.count, 5, "no words is all")
            let deep = File(record(1, String(repeating: "x", count: 100_000) + "needle"))
            t.expectEqual(deep.page(ask(find: "needle")).entries.map(\.seq), [1], "past what is shown")
            t.expectEqual(deep.page(ask(find: "needle")).entries.first?.cut, 96_006)
        },

        TestCase("A search through a long log is answered in pieces, none of it read twice; a rare word is found") { t in
            let file = File(log(20_000) { $0 == 13_000 ? "the needle" : "line \($0) " + String(repeating: "x", count: 100) })
            var place = 0, asked = 0
            var found: [Int] = []
            while true {
                let part = file.page(ask(from: place, find: "needle"), scan: 200_000)
                asked += 1
                found += part.entries.map(\.seq)
                t.expectEqual(part.gaps, [], "page \(asked)")
                guard part.more else { break }
                place = part.next
            }
            t.expectEqual(found, [13_000])
            t.expect((10...30).contains(asked), "\(asked) pages of \(file.bytes.count) bytes")
            t.expect(file.read < file.bytes.count * 4, "\(file.read) read of \(file.bytes.count)")
            file.read = 0
            var before: Int?
            found = []
            repeat {
                let part = file.page(ask(before: before ?? file.bytes.count, find: "needle"), scan: 200_000)
                found += part.entries.map(\.seq)
                before = part.start
            } while before! > 0
            t.expectEqual(found, [13_000], "backwards too")
            t.expect(file.read < file.bytes.count * 4, "\(file.read) read of \(file.bytes.count), backwards")
        },

        TestCase("A page is bounded by its entries and by their size, and never holds nothing for ever") { t in
            let heavy = File(log(500) { "\($0) " + String(repeating: "y", count: 3900) })
            let part = heavy.page(ask(from: 0, limit: 500))
            t.expect(part.entries.reduce(0) { $0 + $1.text.utf8.count } <= RunLogPager.textLimit, "256 KiB")
            t.expect(part.entries.count > 50, "\(part.entries.count)")
            t.expect(part.more, "and more")
            let blocks = (0..<30).map { ["type": "text", "text": "block \($0)"] }
            let many = File(record(1, stream(["type": "assistant", "message": ["content": blocks]])) + record(2, "after"))
            t.expectEqual(many.page(ask(from: 0, limit: 10)).entries.count, 30, "a record is never cut in two")
            t.expectEqual(many.page(ask(from: 0, limit: 10)).more, true)
            t.expectEqual(many.page(ask(from: 0, limit: 10)).entries.map(\.part), Array(0..<30))
            let hundreds = File(record(1, stream(["type": "assistant", "message": ["content": (0..<1000).map { ["type": "text", "text": "b\($0)"] }]])))
            t.expectEqual(hundreds.page(ask()).entries.count, 201)
            t.expectEqual(hundreds.page(ask()).entries.last?.text, "800 more parts of this record are in the log")
        },

        TestCase("A query is refused before anything is read: a run's name becomes a file's") { t in
            for bad in ["", "t", "t#", "#1", "t#0", "t#-1", "t#1#2", "../x#1", "a/b#1", "t#1/../..", ".t#1", "t\u{0}#1", "t#01234567890", "è#1", "-t#1", "t #1", String(repeating: "a", count: 81) + "#1"] {
                t.expectNil(RunName(bad), bad)
                t.expectNotNil(RunLogQuery(run: bad).problem, bad)
            }
            for good in ["t#1", "T.a_b-9#12", String(repeating: "a", count: 80) + "#999999999"] { t.expectEqual(RunName(good)?.text, good) }
            t.expectNil(ask(from: 0).problem)
            t.expectNotNil(ask(from: 1, before: 2).problem)
            t.expectNotNil(ask(from: -1).problem)
            t.expectNotNil(ask(before: -1).problem)
            for limit in [0, -1, 501] { t.expectNotNil(ask(limit: limit).problem, "\(limit)") }
            t.expectNil(ask(limit: 500).problem)
            t.expectNotNil(ask(find: String(repeating: "a", count: 201)).problem)
            t.expectNotNil(RunLogQuery(run: "t#1", attempt: 0).problem)
        },

        TestCase("claude-local-adapter.test.ts:53 — words, thinking, tools and what they gave back are entries") { t in
            let start = entries(["type": "system", "subtype": "init", "model": "claude-sonnet-4-6", "session_id": "claude-session-1"])
            t.expectEqual(start.map(\.kind), [.start])
            t.expectEqual(start.first?.text, "Claude started (model claude-sonnet-4-6)")
            let said = entries(["type": "assistant", "message": ["content": [["type": "text", "text": "I will inspect the repo."],
                                                                            ["type": "thinking", "thinking": "Checking the adapter wiring"],
                                                                            ["type": "tool_use", "id": "tool_1", "name": "bash", "input": ["command": "ls -1"]]]]])
            t.expectEqual(said.map(\.kind), [.say, .thinking, .tool])
            t.expectEqual(said.map(\.text), ["I will inspect the repo.", "Checking the adapter wiring", "ls -1"])
            t.expectEqual(said.map(\.tool), [nil, nil, "bash"])
            t.expectEqual(said.map(\.part), [0, 1, 2])
            let back = entries(["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "tool_1", "content": [["type": "text", "text": "AGENTS.md\nREADME.md"]], "is_error": false]]]])
            t.expectEqual(back.map(\.kind), [.output])
            t.expectEqual(back.first?.text, "AGENTS.md\nREADME.md")
        },

        TestCase("claude-local-adapter.test.ts:130 — the result is the last entry; what is an error is one") { t in
            t.expectEqual(entries(["type": "result", "subtype": "success", "result": "Done"]).map(\.kind), [.result])
            t.expectEqual(entries(["type": "result", "subtype": "success", "result": "Done"]).first?.text, "Done")
            t.expectEqual(entries(["type": "result", "subtype": "success", "is_error": true, "result": "x"]).map(\.kind), [.error])
            let max = entries(["type": "result", "subtype": "error_max_turns", "errors": ["too many", ["message": "turns"]]])
            t.expectEqual(max.map(\.kind), [.error])
            t.expectEqual(max.first?.text, "too many\nturns")
            t.expectEqual(entries(["type": "result", "subtype": "error_during_execution"]).first?.text, "error_during_execution")
            let refused = entries(["type": "assistant", "isApiErrorMessage": true, "message": ["content": [["type": "text", "text": "Not logged in"]]]])
            t.expectEqual(refused.map(\.kind), [.error], "what Claude Code says in the agent's place")
            t.expectEqual(entries(["type": "user", "message": ["content": [["type": "tool_result", "is_error": true, "content": "boom"]]]]).map(\.kind), [.error])
        },

        TestCase("What nobody reads is nothing; what is not known is the line; a tool's content is never its words") { t in
            for type in ["rate_limit_event", "stream_event", "keep_alive"] { t.expectEqual(entries(["type": type, "x": 1]), [], type) }
            t.expectEqual(entries(["type": "system", "subtype": "status"]), [])
            t.expectEqual(entries(["type": "something_new", "a": 1]).map(\.kind), [.out])
            t.expectEqual(entries(["type": "assistant", "message": ["content": [["type": "new_block"]]]]).map(\.kind), [.out])
            t.expectEqual(entries(["type": "user", "message": ["content": "do it"]]).map(\.kind), [.given])
            func tool(_ input: Any) -> String? { entries(["type": "assistant", "message": ["content": [["type": "tool_use", "name": "Write", "input": input]]]]).first?.text }
            t.expectEqual(tool(["file_path": "a.txt", "content": "the body"]), "a.txt")
            t.expectEqual(tool(["content": "the body"]), "")
            t.expectEqual(tool(["command": "a\n  b\t c"]), "a b c")
            t.expectEqual(tool(["command": " ", "file_path": "x"]), "x")
            t.expectEqual(RunLogEntry.entries(RunLogRecord(seq: 1, at: t0, stream: .out, text: "{not json")).map(\.kind), [.out])
            t.expectEqual(RunLogEntry.entries(RunLogRecord(seq: 1, at: t0, stream: .err, text: "warn")).map(\.kind), [.stderr])
            t.expectEqual(RunLogEntry.entries(RunLogRecord(seq: 1, at: t0, stream: .sys, text: "3 lines could not be written here", lost: 3)).map(\.kind), [.error])
            t.expectEqual(RunLogEntry.entries(RunLogRecord(seq: 1, at: t0, stream: .sys, text: "Started claude")).map(\.kind), [.note])
            t.expectEqual(RunLogEntry.entries(RunLogRecord(seq: 1, at: t0, stream: .out, text: "x", omitted: 9)).map(\.text), ["x", "9 bytes of this line were too many to keep"])
        },

        TestCase("Pages and runs travel over v1, and what a newer lampd says is read by an older app") { t in
            let page = RunLogPage(run: "t#1", attempt: 1, state: .cut, entries: [.init(seq: 1, at: t0, kind: .tool, text: "a", tool: "Edit", cut: 3)],
                                  unfinished: [.init(seq: 2, at: t0, kind: .out, text: "b", open: true)], start: 1, next: 2, earlier: true, more: true,
                                  gaps: [.init(after: 1, before: 3)], damaged: [.init(after: 2, at: t0, bytes: 4)], torn: 5, lastAt: t0, asOf: t0, keptDays: 30,
                                  tries: [.init(run: "t#1", attempt: 1, state: "running", log: .live, startedAt: t0, endedAt: nil)])
            let row = RunRow(run: "t#1", project: "shop", role: "coder", item: "i", account: "a", state: "running", attempt: 2, tries: 2, startedAt: t0,
                             live: RunLive(run: "t#1", updatedAt: t0), quiet: RunSilence.Summary(level: .suspicious, seconds: 301))
            for reply in [V1Reply.runLog(page), .runs(RunsPayload(asOf: t0, runs: [row]))] {
                let bytes = try? V1Codec.encode(V1ServerMessage(re: 4, reply))
                t.expectEqual(bytes.flatMap { try? V1Codec.decodeReply($0) }, V1ServerMessage(re: 4, reply), reply.type)
                t.expect(V1Reply.types.contains(reply.type), reply.type)
            }
            for request in [V1Request.runs(RunsQuery()), .runs(RunsQuery(run: "t#1")), .runLog(ask(from: 3, limit: 2, show: .errors, find: "x")),
                            .runQuiet(RunQuiet(run: "t#1", decision: .snooze, until: t0))] {
                let bytes = (try? V1Codec.encode(V1ClientMessage(id: 9, request))) ?? []
                t.expectEqual(try? V1Codec.decodeRequest(bytes).get(), V1ClientMessage(id: 9, request), request.op)
            }
            // A newer lampd's words, read by this build.
            let newer = #"{"type":"runlog","re":4,"run":"t#1","attempt":1,"state":"frozen","entries":[{"seq":1,"at":"2027-01-15T08:00:00Z","kind":"hologram","text":"x"}],"unfinished":[],"start":0,"next":1,"earlier":false,"more":false,"gaps":[],"damaged":[],"torn":0,"asOf":"2027-01-15T08:00:00Z","keptDays":30,"tries":[],"later":true}"#
            if case .known(let message) = V1Codec.readReply(Array(newer.utf8)), case .runLog(let read) = message.reply {
                t.expectEqual(read.state, .unknown)
                t.expectEqual(read.entries.map(\.kind), [.note])
            } else { t.fail("a page of a newer lampd is read") }
            // And an app that predates all this passes it over, and goes on.
            if case .newer(.kind(let kind)) = V1Codec.readReply(Array(#"{"type":"runlog2","re":1}"#.utf8)) { t.expectEqual(kind, "runlog2") } else { t.fail("passed over") }
        },
    ])
}
