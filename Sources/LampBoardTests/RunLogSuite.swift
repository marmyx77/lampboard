import Foundation
@testable import LampBoardCore
import TestKit

/// A run's log, its records and its lines (E-E19): Paperclip's cases of
/// server/src/services/run-log-store.test.ts and
/// server/src/__tests__/heartbeat-run-log.test.ts at dadbc495, and ours.
enum RunLogSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000.123)

    static func decoded(_ record: RunLogRecord, limit: Int = RunLogRecord.maxBytes) -> RunLogRecord? {
        RunLogRecord.read(record.encoded(limit: limit).dropLast()[...])
    }

    static func cleaner(_ known: [String] = []) -> RunLogCleaner {
        let forms = RunLogCleaner.forms(known)
        return RunLogCleaner(known: forms) { SecretRedaction.text($0, known: forms) }
    }

    static func line(_ text: String, omitted: Int = 0, open: Bool = false) -> RunLogLines.Line { .init(bytes: Array(text.utf8), omitted: omitted, open: open) }

    static func clean(_ text: String, known: [String] = []) -> String {
        var one = cleaner(known)
        return one.text(line(text))
    }

    /// Fed in pieces of `size`; the lines, as text.
    static func lines(_ text: String, size: Int, limit: Int = RunLogRecord.maxLine) -> [RunLogLines.Line] {
        var splitter = RunLogLines(limit: limit)
        var out: [RunLogLines.Line] = []
        let bytes = Array(text.utf8)
        var at = 0
        while at < bytes.count {
            splitter.feed(bytes[at..<min(at + size, bytes.count)]) { out.append($0) }
            at += size
        }
        if let last = splitter.finish() { out.append(last) }
        return out
    }

    static let suite = TestSuite("Run log", [

        TestCase("A record is one line, and comes back as it was written") { t in
            for text in ["", "plain", "quote \" back \\ slash", "tab\tcr\rnl\nnul\u{0}bell\u{7}esc\u{1b}[31m", "è 日本 🏳️‍🌈 \u{2028} \u{85}", #"{"type":"x","n":"\u0000"}"#] {
                let record = RunLogRecord(seq: 7, at: t0, stream: .err, text: text)
                let bytes = record.encoded()
                t.expectEqual(bytes.filter { $0 == 0x0A }.count, 1, "one newline, the last byte: \(text.debugDescription)")
                t.expectEqual(bytes.last, 0x0A)
                t.expectEqual(decoded(record), record)
            }
            let all = RunLogRecord(seq: 1, at: t0, stream: .sys, text: "x", open: true, omitted: 3, lost: 2, end: true)
            t.expectEqual(decoded(all), all, "every field")
            t.expectEqual(String(decoding: RunLogRecord(seq: 1, at: t0, stream: .out, text: "a").encoded(), as: UTF8.self),
                          #"{"seq":1,"ts":"2027-01-15T08:00:00.123Z","stream":"out","chunk":"a"}"# + "\n", "nothing that is not said")
        },

        TestCase("What is no record is not read as one") { t in
            for text in ["", "{", "[]", "null", #"{"seq":0,"ts":"2027-01-15T08:00:00.123Z","stream":"out","chunk":"a"}"#,
                         #"{"seq":-1,"ts":"2027-01-15T08:00:00.123Z","stream":"out","chunk":"a"}"#, #"{"ts":"2027-01-15T08:00:00.123Z","stream":"out","chunk":"a"}"#,
                         #"{"seq":1,"ts":"2027-01-15","stream":"out","chunk":"a"}"#, #"{"seq":1,"ts":"2027-13-15T08:00:00.123Z","stream":"out","chunk":"a"}"#,
                         #"{"seq":1,"ts":"2027-01-15T08:00:00.123Z","stream":"nope","chunk":"a"}"#, #"{"seq":1,"ts":"2027-01-15T08:00:00.123Z","stream":"out"}"#,
                         #"{"seq":1,"ts":"2027-01-15T08:00:00.123Z","stream":"out","chunk":4}"#] {
                t.expectNil(RunLogRecord.read(Array(text.utf8)[...]), text)
            }
        },

        TestCase("A moment is written in 24 characters and read back to the millisecond") { t in
            for seconds: Double in [0, 1, 951_782_400.5, 1_709_164_799.999, 1_800_000_000.123, 4_102_444_799] {
                let text = RunLogStamp.text(Date(timeIntervalSince1970: seconds))
                t.expectEqual(text.count, 24, text)
                t.expect(abs((RunLogStamp.date(text)?.timeIntervalSince1970 ?? -1) - seconds) < 0.0006, "\(seconds) \(text)")
            }
            t.expectEqual(RunLogStamp.text(Date(timeIntervalSince1970: 951_782_400)), "2000-02-29T00:00:00.000Z")
            t.expectNil(RunLogStamp.date("2027-01-15T08:00:00Z"))
            t.expectNil(RunLogStamp.date("2027-01-15T25:00:00.000Z"))
        },

        TestCase("No record is longer than 8 MiB, whatever is in it; what is cut is counted and no character is cut in two") { t in
            t.expectEqual(RunLogRecord.maxBytes, 8_388_608)
            for (text, name) in [(String(repeating: "a", count: 9_000_000), "letters"), (String(repeating: "\u{1}", count: 2_000_000), "six bytes each"),
                                 (String(repeating: "\"", count: 5_000_000), "two bytes each"), (String(repeating: "🦊", count: 2_300_000), "four bytes each"),
                                 (String(repeating: "é\n", count: 2_500_000), "mixed")] {
                let record = RunLogRecord(seq: 999_999_999, at: t0, stream: .out, text: text, open: true, omitted: 5)
                let bytes = record.encoded()
                t.expect(bytes.count <= RunLogRecord.maxBytes, "\(name): \(bytes.count)")
                t.expect(bytes.count > RunLogRecord.maxBytes - 64, "and as much as there is room for, \(name): \(bytes.count)")
                let back = RunLogRecord.read(bytes.dropLast()[...])
                t.expect(back.map { text.hasPrefix($0.text) } == true, "\(name): its beginning")
                t.expectEqual((back?.text.utf8.count ?? 0) + (back?.omitted ?? 0), text.utf8.count + 5, "\(name): what is here and what is not")
            }
            let whole = RunLogRecord(seq: 1, at: t0, stream: .out, text: String(repeating: "a", count: 1000))
            t.expectEqual(whole.encoded(limit: whole.encoded().count).count, whole.encoded().count, "exactly the limit is whole")
            t.expectEqual(decoded(whole, limit: whole.encoded().count)?.omitted, 0)
            let one = decoded(whole, limit: whole.encoded().count - 1)
            t.expect((one?.omitted ?? 0) > 0, "one byte more is not")
            t.expectEqual((one?.omitted ?? 0) + (one?.text.count ?? 0), 1000)
        },

        TestCase("Lines are the process's, however it flushes: whole, with their ends, in order") { t in
            let text = "one\r\ntwo\n\nthree \u{2028} è\nlast"
            for size in [1, 2, 3, 7, 100] {
                t.expectEqual(lines(text, size: size).map { String(decoding: $0.bytes, as: UTF8.self) }, ["one", "two", "", "three \u{2028} è", "last"], "pieces of \(size)")
            }
            t.expectEqual(lines("a\rb\n", size: 1).map { String(decoding: $0.bytes, as: UTF8.self) }, ["a\rb"], "a return in the middle is the line's")
            t.expect(lines(text, size: 3).allSatisfy { !$0.open && $0.omitted == 0 }, "all ended, all whole")
        },

        TestCase("A line past the limit is kept to it, and the rest counted; the next is whole") { t in
            let long = String(repeating: "x", count: 250) + "\nnext\n" + String(repeating: "y", count: 101)
            for size in [1, 99, 100, 101, 400] {
                let out = lines(long, size: size, limit: 100)
                t.expectEqual(out.map(\.bytes.count), [100, 4, 100], "pieces of \(size)")
                t.expectEqual(out.map(\.omitted), [150, 0, 1])
            }
            let exact = lines(String(repeating: "x", count: 100) + "\n", size: 60, limit: 100)
            t.expectEqual(exact.map(\.omitted), [0], "exactly the limit is whole")
        },

        TestCase("An unended line is said as far as it goes, once for each time it grew, and never when it is long") { t in
            var splitter = RunLogLines()
            t.expectNil(splitter.unfinished())
            splitter.feed(Array("working 4".utf8)[...]) { _ in t.fail("not a line yet") }
            t.expectEqual(splitter.unfinished(), line("working 4", open: true))
            t.expectNil(splitter.unfinished(), "nothing new")
            splitter.feed(Array("0%".utf8)[...]) { _ in t.fail("not a line yet") }
            t.expectEqual(splitter.unfinished(), line("working 40%", open: true), "the whole of it again")
            var ended: [RunLogLines.Line] = []
            splitter.feed(Array(" done\nw".utf8)[...]) { ended.append($0) }
            t.expectEqual(ended, [line("working 40% done")])
            t.expectEqual(splitter.unfinished(), line("w", open: true), "the next one is a new one")
            var long = RunLogLines()
            long.feed(Array(repeating: 0x61, count: 64 * 1024)[...]) { _ in }
            t.expectNotNil(long.unfinished(), "64 KiB")
            long.feed([0x61]) { _ in }
            t.expectNil(long.unfinished(), "past it the line waits for its end")
        },

        TestCase("heartbeat-run-log.test.ts:5 — a picture is its size") { t in
            let data = String(repeating: "A", count: 4096)
            let said = clean(#"{"type":"user","message":{"content":[{"type":"image","source":{"type":"base64","data":"\#(data)"}}]}}"#)
            t.expect(!said.contains(data), "the picture")
            t.expect(said.contains("[omitted base64 image data: 4096 chars]"), said)
            t.expect(!said.contains("AAAA"), "nothing of it")
            t.expect((try? JSONSerialization.jsonObject(with: Data(said.utf8))) != nil, "still a record")
            let short = #"{"source":{"type":"base64","data":"QUJD"}}"#
            t.expectEqual(clean(short), short, "a short one is as it is")
            let two = #"[{"type":"base64","data":"\#(data)"},{"type":"base64","media_type":"image/png","data":"\#(data)B"}]"#
            t.expect(clean(two).contains("4096 chars") && clean(two).contains("4097 chars"), "each of two")
        },

        TestCase("heartbeat-run-log.test.ts:15 — an oversized line is cleaned, then cut, and the cut is said (ours: at 8 MiB, its beginning; theirs at 64 KiB, both ends)") { t in
            let text = String(repeating: "x", count: RunLogRecord.maxLine)
            var one = cleaner()
            let said = one.text(line(text, omitted: 4))
            t.expectEqual(said.utf8.count, RunLogRecord.maxLine - 4096, "what stood at the cut is not shown: it may be half a credential")
            let secret = "ghp_" + String(repeating: "a", count: 36)
            // A token that the limit cuts after ten characters: its pattern does not know it any more.
            let cut = String(repeating: "x ", count: 4000) + String(secret.prefix(10))
            t.expect(!one.text(line(cut, omitted: 30)).contains("ghp_"), "ten characters of it")
        },

        TestCase("heartbeat-run-log.test.ts:25 — credentials by their shape") { t in
            let text = ["Authorization: Bearer live-bearer-token-value", "export EXAMPLE_API_KEY='example-shell-secret'",
                        #"auth {"refresh_token":"refresh-token-fixture-secret"}"#, #"payload {"EXAMPLE_API_KEY":"example-json-secret"}"#,
                        "--example-api-key=example-flag-secret"].map { clean($0) }.joined(separator: "\n")
            t.expect(text.contains("***REDACTED***"), text)
            for secret in ["live-bearer-token-value", "example-shell-secret", "refresh-token-fixture-secret", "example-json-secret", "example-flag-secret"] {
                t.expect(!text.contains(secret), "\(secret): \(text)")
            }
        },

        TestCase("heartbeat-run-log.test.ts:46 — a long base64 command is kept, and does not stall") { t in
            let source = "export const limit = 65536;\nexport function keep(value: string) {\n  return value.slice(0, limit);\n}\n"
            let blob = String(Data(String(repeating: source, count: 1000).utf8).base64EncodedString().prefix(48 * 1024))
            let command = "printf '%s' '\(blob)' | base64 -d > src/keep.ts && echo '{\"GITHUB_TOKEN\":\"tool-call-secret\"}'"
            let record = String(decoding: try! JSONSerialization.data(withJSONObject: ["type": "assistant", "message": ["content": [["type": "tool_use", "input": ["command": command]]]]],
                                                                        options: [.withoutEscapingSlashes]), as: UTF8.self)
            let began = Date()
            let said = clean(record)
            t.expect(Date().timeIntervalSince(began) < 5, "\(Date().timeIntervalSince(began)) s")
            t.expect(said.contains(blob), "kept")
            t.expect(!said.contains("tool-call-secret"), "the token")
            t.expect(said.contains("***REDACTED***"), "and it says so")
        },

        TestCase("run-output.test.ts:479 — values the run was given, cut between two reads, and a short one left") { t in
            let secret = "sk_test_synthetic_local_0123456789"
            let text = "STRIPE_VALUE=\(secret)\nSHORT_PIN=pin42\nPLAIN_URL=https://plain.example.test/api\n"
            var one = cleaner([secret])
            for size in [1, 12, 40, 1000] {
                let said = lines(text, size: size).map { one.text($0) }
                t.expectEqual(said, ["STRIPE_VALUE=***REDACTED***", "SHORT_PIN=pin42", "PLAIN_URL=https://plain.example.test/api"], "pieces of \(size)")
            }
        },

        TestCase("A value with several lines is hidden on each of them") { t in
            let secret = "first-line-of-it\nsecond-line-of-it\nshort"
            t.expectEqual(clean("x second-line-of-it y", known: [secret]), "x ***REDACTED*** y")
            t.expectEqual(clean("x first-line-of-it y", known: [secret]), "x ***REDACTED*** y")
            t.expectEqual(clean("a short word", known: [secret]), "a short word", "a line of five letters is anybody's")
        },

        TestCase("A private key on lines of its own: none of it is kept, whatever is put before each line, and what comes after it is") { t in
            let body = (0..<4).map { i in String(repeating: "Mi\(i)Evg\(i)QBA/+", count: 5).prefix(64).description } + ["Qw=="]
            for prefix in ["", "  ", "app_1  | ", "   3\t", "> ", "2027-01-15T08:00:00Z "] {
                for kind in ["PRIVATE KEY", "RSA PRIVATE KEY", "OPENSSH PRIVATE KEY", "PGP PRIVATE KEY BLOCK", "ENCRYPTED PRIVATE KEY", "EC2 PRIVATE KEY"] {
                    var one = cleaner()
                    let text = ["before", "-----BEGIN \(kind)-----", "Proc-Type: 4,ENCRYPTED", ""] + body + ["-----END \(kind)-----", "after it"]
                    let said = text.map { one.text(line(prefix + $0)) }
                    for piece in body { t.expect(!said.contains { $0.contains(piece) }, "\(kind) with «\(prefix)»: \(said)") }
                    t.expectEqual(said.first, prefix + "before")
                    t.expectEqual(said.last, prefix + "after it", "\(kind)")
                    t.expectEqual(said.count, text.count, "a record each: no hole")
                }
            }
        },

        TestCase("A key on one line, escaped in a record, whole or cut short; a mention of one hides nothing else") { t in
            let pgp = #"{"type":"user","text":"-----BEGIN PGP PRIVATE KEY BLOCK-----\nlQOYBF\n-----END PGP PRIVATE KEY BLOCK-----","more":"kept"}"#
            t.expectEqual(clean(pgp), #"{"type":"user","text":"***REDACTED***","more":"kept"}"#)
            let cut = #"{"type":"user","text":"a -----BEGIN PGP PRIVATE KEY BLOCK-----\nlQOYBF\"abc","more":"kept"}"#
            t.expectEqual(clean(cut), #"{"type":"user","text":"a ***REDACTED***","more":"kept"}"#, "to the end of its text, the quote inside it passed over")
            var one = cleaner()
            _ = one.text(line(#"{"text":"the header is -----BEGIN RSA PRIVATE KEY-----"}"#))
            t.expectEqual(one.text(line(#"{"text":"next record"}"#)), #"{"text":"next record"}"#, "the next record is not a key's line")
            _ = one.text(line("it begins with -----BEGIN RSA PRIVATE KEY-----"))
            t.expectEqual(one.text(line("and this is a sentence of the log")), "and this is a sentence of the log", "a key that never came")
            var two = cleaner()
            _ = two.text(line("-----BEGIN PRIVATE KEY-----"))
            for _ in 0..<RunLogCleaner.maxKeyLines { _ = two.text(line("x")) }
            t.expectEqual(two.text(line("x")), "x", "a key has an end, even one that is not there")
        },

        TestCase("Two streams do not share a key: one's beginning hides nothing of the other") { t in
            var out = cleaner(), err = cleaner()
            _ = out.text(line("-----BEGIN PRIVATE KEY-----"))
            t.expectEqual(err.text(line("a warning")), "a warning")
            t.expectEqual(out.text(line("MIIabc")), "***REDACTED***")
        },

        TestCase("An unended line shows nothing that may be the beginning of a credential") { t in
            func open(_ text: String, known: [String] = []) -> String {
                var one = cleaner(known)
                return one.text(line(text, open: true))
            }
            t.expectEqual(open("token is ghp_abc"), "token is ", "its last word is not known yet")
            t.expectEqual(open("downloading 40% "), "downloading 40% ", "an ended word is")
            t.expectEqual(open("pass: correct horse ", known: ["correct horse battery"]), "pass: ", "nor what a value it was given begins with")
            t.expectEqual(open("pass: correct horse battery ", known: ["correct horse battery"]), "pass: ***REDACTED*** ")
            t.expectEqual(open("oneword"), "")
            var one = cleaner()
            _ = one.text(line("-----BEGIN PRIVATE KEY-----", open: true))
            t.expectEqual(one.text(line("free text")), "free text", "asking moves nothing: the line comes again")
        },

        TestCase("A process that flushes a secret in halves leaves neither half, in the snapshot nor in the line") { t in
            let secret = "hunter2-hunter2-hunter2"
            var splitter = RunLogLines(), one = cleaner([secret])
            var kept: [String] = []
            for half in ["password for x: hunter2-hun", "ter2-hunter2 ok", "\n"] {
                splitter.feed(Array(half.utf8)[...]) { kept.append(one.text($0)) }
                if let open = splitter.unfinished() { kept.append(one.text(open)) }
            }
            t.expect(!kept.joined().contains("hunter2"), "\(kept)")
            t.expectEqual(kept.last, "password for x: ***REDACTED*** ok")
        },
    ])
}
