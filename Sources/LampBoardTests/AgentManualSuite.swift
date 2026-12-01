import Foundation
import LampBoardCore
import TestKit

/// The agents' manual (D236). Cases of Paperclip's `paperclip-skill-utils.test.ts`,
/// `server-utils.test.ts` and `agent-skill-contract.test.ts`, by line, on our text.
enum AgentManualSuite {

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func flat(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    static func files() -> [AgentManual.File] { AgentManual.files(commands: "lampd item new") }
    static func file(_ path: String) -> String { files().first { $0.path == path }?.text ?? "" }

    /// The JSON objects that begin a line with a kind, each to where its braces close.
    static func examples(_ text: String) -> [String] {
        var out: [String] = [], open = "", depth = 0
        for line in text.components(separatedBy: "\n") where !open.isEmpty || line.hasPrefix("{\"kind\":") {
            open += line
            depth += line.filter { $0 == "{" }.count - line.filter { $0 == "}" }.count
            if depth == 0 { out.append(open); open = "" }
        }
        return out
    }

    static let suite = TestSuite("The agents' manual", [

        TestCase("the binary carries docs/09 word for word: python3 Scripts/embed-skill.py") { t in
            let onDisk = try? String(contentsOf: root.appendingPathComponent("docs/09-registro-for-agents.md"), encoding: .utf8)
            t.expectEqual(onDisk, AgentManual.text + "\n")
        },

        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › documents artifact uploads in the installed Paperclip skill
        TestCase("skill-utils :267: what was made is documented, and no verb that is not there is promised") { t in
            let text = flat(AgentManual.section("What you made") ?? "")
            t.expect(text.contains("--kind ready_to_try --link"), text)
            t.expect(text.contains("is not something the person can open"), text)
            t.expect(text.contains("Say what you did not check"), text)
            t.expect(!text.contains("upload"), "there is no upload")
        },

        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › tells agents to batch independent human-input questions into one card
        TestCase("skill-utils :297: independent questions are asked together; a dependent one waits") { t in
            let text = flat(AgentManual.section("Which item") ?? "")
            for words in ["are asked together, not one a turn", "A question that depends on an earlier answer waits",
                          "When the person asks for one question at a time, ask only the next unanswered one", "insist"] {
                t.expect(text.contains(words), words)
            }
        },

        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › honors only the current scoped runtime claim without removing legacy disposition
        TestCase("skill-utils :311: a refusal is final, and work is yours by being told, not by a status") { t in
            let text = flat(AgentManual.contract)
            for words in ["A refusal is an answer: never retry one", "Nothing wakes you because you wrote", "Do the work in this run"] {
                t.expect(text.contains(words), words)
            }
        },

        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › documents governed agent interaction resolution invariants
        TestCase("skill-utils :532: only the person answers; an agent settles only after their word") { t in
            let text = flat(AgentManual.section("Which item") ?? "")
            t.expect(text.contains("Only the person answers an item"), text)
            t.expect(text.contains("not the one that asked, not the director"), text)
            t.expect(text.contains("only when the person's word is the last on it"), text)
        },

        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › uses the authoritative PATCH response to confirm monitor scheduling
        TestCase("skill-utils :548: a watch is one that is written, with its cadence; none is claimed otherwise") { t in
            let text = flat(AgentManual.section("Watching") ?? "")
            t.expect(text.contains("true only when a check with a cadence is written"), text)
            t.expect(text.contains("«nobody is watching it»"), text)
            t.expect(text.contains("Never a watch on work that is done"), text)
        },

        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › requires issue-update writes to be verified, not inferred
        TestCase("skill-utils :558: writes are verified, not inferred") { t in
            let text = flat(AgentManual.section("After a write") ?? "")
            for words in ["Verify writes — never infer them.", "Anything else: **not** written", "Never pipe a write through `head` or `tail`",
                          "twice at most, with the same `--idempotency`", "The same words again are refused again"] {
                t.expect(text.contains(words), words)
            }
        },

        TestCase("every kind of item is in the manual's table, and nothing that is not one") { t in
            let table = AgentManual.section("Which item") ?? ""
            for kind in ItemKind.allCases where kind != .quotaExhausted { t.expect(table.contains("`\(kind.rawValue)`"), kind.rawValue) }
            let named = table.split(separator: "\n").filter { $0.hasPrefix("|") }.compactMap { row in
                row.split(separator: "|").dropFirst().first?.trimmingCharacters(in: CharacterSet(charactersIn: " `"))
            }.filter { $0 != "--kind" && !$0.hasPrefix("---") }
            t.expectEqual(named.filter { ItemKind(rawValue: $0) == nil }, [])
        },

        TestCase("each request in the manual is one the reader takes: every kind, whole") { t in
            var kinds: Set<Engine.RequestKind> = []
            for text in examples(AgentManual.section("A request: the answer in a shape") ?? "") {
                let read = RequestSuite.read(text)
                t.expect(read.request != nil, "\(text.prefix(60)): \(read.problems)")
                if let kind = read.request?.kind { kinds.insert(kind) }
            }
            t.expectEqual(kinds, Set(Engine.RequestKind.allCases))
        },

        TestCase("the contract is twelve lines, and short enough to go in every fresh run") { t in
            let lines = AgentManual.contract.split(separator: "\n").filter { $0.first?.isNumber == true }
            t.expectEqual(lines.count, 12)
            t.expect(AgentManual.contract.utf8.count < 1800, "\(AgentManual.contract.utf8.count) bytes")
            t.expect(AgentManual.contract.contains("STOP"), "the stop is in it")
        },

        TestCase("the skill is the manual cut in files: nothing lost, references on demand, headed as a skill") { t in
            let skill = file("SKILL.md")
            t.expect(skill.hasPrefix("---\nname: lampboard\ndescription: >\n"), String(skill.prefix(80)))
            t.expectEqual(files().map(\.path), ["SKILL.md", "references/tasks.md", "references/teams.md", "references/tidy.md", "references/commands.md", "references/examples.md"])
            let all = files().map(\.text).joined()
            for line in AgentManual.text.split(separator: "\n") where !all.contains(line) { t.fail("lost: \(line)") }
            for name in ["commands", "examples", "tasks", "teams", "tidy"] {
                t.expect(skill.contains("`references/\(name).md`"), name)
                t.expect(file("references/\(name).md").count > 100 || name == "commands", "\(name) is empty")
            }
            t.expect(!skill.contains("## Running a task"), "read when it is needed")
            t.expect(skill.split(separator: "\n").count < 500, "\(skill.split(separator: "\n").count) lines")
        },

        TestCase("a version is the words: the same twice is one, one word more is another, in any order of files") { t in
            let a = files()
            t.expectEqual(AgentManual.version(a), AgentManual.version(a.reversed()))
            var b = a
            b[0].text += "x"
            t.expect(AgentManual.version(a) != AgentManual.version(b), "a word more")
            t.expect(AgentManual.version(a) != AgentManual.version(AgentManual.files(commands: "lampd item other")), "another binary's commands")
        },

        // theirs: packages/adapter-utils/src/server-utils.test.ts › legacy adapter skill selection › keeps the operational skill selected without a stored preference
        // theirs: server/src/__tests__/claude-local-skill-sync.test.ts › claude local skill sync › keeps the operational Paperclip skill configured when no explicit selection exists
        TestCase("server-utils :161: the operational skill with no choice stored; claude-local-skill-sync :31") { t in
            t.expectEqual(SkillSelection.desired(nil, available: ["lampboard", "reviewer"]), ["lampboard"])
            let entries = SkillSelection.snapshot(nil, available: ["lampboard", "reviewer"])
            t.expectEqual(entries.map { "\($0.key) \($0.state.rawValue)" }, ["lampboard configured", "reviewer available"])
        },

        // theirs: packages/adapter-utils/src/server-utils.test.ts › legacy adapter skill selection › keeps the operational skill selected after an explicit empty replacement
        TestCase("server-utils :170: the operational skill after an explicit empty choice") { t in
            t.expectEqual(SkillSelection.desired([], available: ["lampboard", "reviewer"]), ["lampboard"])
        },

        // theirs: packages/adapter-utils/src/server-utils.test.ts › legacy adapter skill selection › does not force optional skills or synthesize a missing operational entry
        TestCase("server-utils :179: an optional skill is not forced, and a missing operational one is not made up") { t in
            t.expectEqual(SkillSelection.desired(["reviewer"], available: ["lampboard", "reviewer"]), ["lampboard", "reviewer"])
            t.expectEqual(SkillSelection.desired(["reviewer"], available: ["reviewer"]), ["reviewer"])
        },

        // theirs: packages/adapter-utils/src/server-utils.test.ts › adapter skill snapshots › reports runtime-mounted adapters as configured or missing without install state
        TestCase("server-utils :466: mounted or missing is said, with no install state") { t in
            let entries = SkillSelection.snapshot(["lampboard", "missing-skill"], available: ["lampboard", "ascii-heart"])
            t.expectEqual(entries.map { "\($0.key) \($0.state.rawValue) \($0.origin?.rawValue ?? "-") \($0.desired)" },
                          ["ascii-heart available lampboard false", "lampboard configured lampboard true", "missing-skill missing unknown true"])
        },

        // theirs: server/src/__tests__/claude-local-skill-sync.test.ts › claude local skill sync › shows host-level user-installed Claude skills as read-only external entries
        TestCase("claude-local-skill-sync :82: a skill the person installed is read-only, and says where it is") { t in
            let entries = SkillSelection.snapshot(nil, available: ["lampboard"], host: ["crack-python", "lampboard"], hostLocation: "~/.claude/skills")
            let host = entries.first { $0.key == "crack-python" }
            t.expectEqual(host?.state, .external)
            t.expectEqual(host?.readOnly, true)
            t.expectEqual(host?.location, "~/.claude/skills")
            t.expectEqual(entries.count, 2, "one that is also ours is ours")
        },

        // theirs: server/src/__tests__/agent-skill-contract.test.ts › agent skill contract › accepts optional provenance metadata on skill entries
        // theirs: server/src/__tests__/agent-skill-contract.test.ts › agent skill contract › remains backward compatible with snapshots that omit provenance metadata
        TestCase("agent-skill-contract :8 and :27: an entry's provenance is optional, read with it and without") { t in
            let full = #"{"key":"crack-python","desired":false,"state":"external","origin":"user_installed","location":"~/.claude/skills","readOnly":true,"detail":"x"}"#
            let bare = #"{"key":"lampboard","desired":true,"state":"configured"}"#
            let a = try? JSONDecoder().decode(SkillSelection.Entry.self, from: Data(full.utf8))
            t.expectEqual(a?.origin, .userInstalled)
            t.expectEqual(a?.readOnly, true)
            let b = try? JSONDecoder().decode(SkillSelection.Entry.self, from: Data(bare.utf8))
            t.expectEqual(b?.state, .configured)
            t.expectNil(b?.origin)
        },
    ])
}
