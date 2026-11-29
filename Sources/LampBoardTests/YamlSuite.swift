import Foundation
import LampBoardCore
import TestKit

/// The headers' YAML (F13): read without losing a letter, written so that it is
/// read back the same, and never a stack of its own.
enum YamlSuite {

    typealias Y = Frontmatter.Value
    static func yaml(_ lines: [String]) -> [String: Y] { Frontmatter.yaml(lines.joined(separator: "\n")) }
    static func doc(_ lines: [String]) -> Frontmatter.Document { Frontmatter.parse(lines.joined(separator: "\n")) }
    static func back(_ value: [String: Y]) -> [String: Y] { Frontmatter.yaml(YamlWriter.text(.map(value))) }

    static let suite = TestSuite("YAML", [

        // MARK: packages/skills-catalog/src/frontmatter.test.ts (Paperclip, MIT)

        TestCase("skills-catalog frontmatter :5 supports YAML block scalars used by SKILL.md descriptions") { t in
            let d = doc(["---", "name: Catalog Skill", "description: >", "  First line", "  second line", "---", "", "Body"])
            t.expectEqual(d.fields["description"], .string("First line second line\n"))
            t.expectEqual(d.body, "Body")
        },
        TestCase("skills-catalog frontmatter :20 supports block-scalar chomping variants") { t in
            let d = doc(["---", "name: Catalog Skill", "description: >-", "  First line", "  second line", "---", "", "Body"])
            t.expectEqual(d.fields["description"], .string("First line second line"))
        },

        // MARK: server/src/__tests__/company-skills.test.ts

        TestCase("company-skills :211 parses inline object array items in skill frontmatter metadata") { t in
            let d = doc(["---", "name: Inline Metadata Skill", "metadata:", "  sources:", "    - kind: github-dir",
                         "      repo: example/shop", "      path: skills/shop", "---", "", "# Inline"])
            t.expectEqual(d.fields["metadata"], .map(["sources": .list([.map([
                "kind": .string("github-dir"), "repo": .string("example/shop"), "path": .string("skills/shop")])])]))
        },
        TestCase("company-skills :250 parses folded and literal block scalar descriptions in skill frontmatter") { t in
            let folded = doc(["---", "name: F", "description: >", "  Use when you need website engagement data - sessions,",
                              "  pageviews, and conversions.", "", "---", "", "# F", ""])
            t.expectEqual(folded.fields["description"]?.text, "Use when you need website engagement data - sessions, pageviews, and conversions.")
            let literal = doc(["---", "name: L", "description: |", "  First line.", "  Second line.", "", "metadata:", "  clipNote: |",
                               "    Keep this line.", "    And this one.", "", "  stripNote: |-", "    Strip this line.", "    And this one.",
                               "---", "", "# L", ""])
            t.expectEqual(literal.fields["description"]?.text, "First line.\nSecond line.")
            t.expectEqual(literal.fields["metadata"], .map(["clipNote": .string("Keep this line.\nAnd this one.\n"),
                                                           "stripNote": .string("Strip this line.\nAnd this one.")]))
            let strip = doc(["---", "name: S", "description: >-", "  Strip this folded description", "  without a trailing newline.", "---"])
            t.expectEqual(strip.fields["description"], .string("Strip this folded description without a trailing newline."))
        },
        TestCase("company-skills :342 parses YAML block-scalar chomping variants from SKILL.md frontmatter") { t in
            t.expectEqual(yaml(["d: >-", "  First line", "  second line"])["d"], .string("First line second line"))
            t.expectEqual(yaml(["d: |+", "  one", "", "", "e: 1"]), ["d": .string("one\n\n\n"), "e": .number(1)])
            t.expectEqual(yaml(["d: |2-", "    set in", "  not"])["d"], .string("  set in\nnot"))
            t.expectEqual(yaml(["d: >", "  a", "  b", "", "  c", "    code", "  d"])["d"], .string("a b\nc\n  code\nd\n"))
            t.expectEqual(yaml(["d: |", "  # not a comment", "  key: not a key", "e: 1"]),
                          ["d": .string("# not a comment\nkey: not a key\n"), "e": .number(1)])
        },

        // MARK: server/src/__tests__/company-portability.test.ts

        TestCase("company-portability :543 renders high-volume YAML blocks without overflowing the call stack") { t in
            let lines = YamlWriter.lines(.map(["tasks": .list((0..<130_000).map { .string("issue-\($0)") })]), indent: 0)
            t.expectEqual(lines.first, "tasks:")
            t.expectEqual(lines[1], "  - \"issue-0\"")
            t.expectEqual(lines.last, "  - \"issue-129999\"")
        },
        TestCase("company-portability :553 renders high-volume frontmatter arrays without overflowing the call stack") { t in
            let fields: [String: Y] = ["tasks": .list((0..<130_000).map { .string("issue-\($0)") })]
            let text = YamlWriter.header(fields)
            let lines = text.split(separator: "\n")
            t.expectEqual(lines[0], "---")
            t.expectEqual(lines[1], "tasks:")
            t.expectEqual(lines[2], "  - \"issue-0\"")
            t.expectEqual(lines[130_001], "  - \"issue-129999\"")
            t.expectEqual(lines[130_002], "---")
            t.expect(Frontmatter.parse(text).fields == fields, "and is read back whole")
        },

        // MARK: what it lost

        TestCase("an accent, an emoji and a control character written as escapes are themselves") { t in
            t.expectEqual(yaml([#"a: "caf\u00e9""#])["a"], .string("café"))
            t.expectEqual(yaml([#"a: "\ud83d\ude80 \U0001F680 \x41""#])["a"], .string("🚀 🚀 A"))
            t.expectEqual(yaml([#"a: "\r\b\f\t\n\/\\\"""#])["a"], .string("\r\u{8}\u{C}\t\n/\\\""))
            // An escape that is none is not silently half of one: the text stays as it is written.
            for bad in [#""\q""#, #""\u12""#, #""\ud83d x""#, #""open"#] { t.expectEqual(yaml(["a: \(bad)"])["a"], .string(bad)) }
        },
        TestCase("flow lists and maps, one inside the other, JSON's too") { t in
            t.expectEqual(yaml([#"a: {kind: plain, n: 3, list: [x, "y, z"], none: null}"#])["a"],
                          .map(["kind": .string("plain"), "n": .number(3), "list": .list([.string("x"), .string("y, z")]), "none": .null]))
            t.expectEqual(yaml([#"a: [{"b": [1, true]}, 'it''s']"#])["a"], .list([.map(["b": .list([.number(1), .bool(true)])]), .string("it's")]))
            t.expectEqual(yaml(["a: [x,", "  y]", "b: 1"]), ["a": .list([.string("x"), .string("y")]), "b": .number(1)])
            for bad in ["[x", "{a: }}", "[a] b"] { t.expectEqual(yaml(["a: \(bad)"])["a"], .string(bad), bad) }
        },
        TestCase("a link in a list is a text, a key is a word before `: `, a quoted key is its text") { t in
            t.expectEqual(yaml(["includes:", "  - https://example.com/x", "  - path: a/b", "  - - 1", "    - 2"])["includes"],
                          .list([.string("https://example.com/x"), .map(["path": .string("a/b")]), .list([.number(1), .number(2)])]))
            t.expectEqual(yaml([#""my: key": 1"#, "url: https://example.com:80/x", "tight:y"]),
                          ["my: key": .number(1), "url": .string("https://example.com:80/x"), "tight": .string("y")])
        },
        TestCase("a plain text goes on over indented lines; a number that would lose a digit stays a text") { t in
            t.expectEqual(yaml(["description: One line", "  and the next", "name: x"]),
                          ["description": .string("One line and the next"), "name": .string("x")])
            t.expectEqual(yaml(["a: \"one", "  two\"", "b: 1"]), ["a": .string("one two"), "b": .number(1)])
            t.expectEqual(yaml(["a: 0039", "b: 12345678901234567890", "c: -1.25", "d: 1.2.3"]),
                          ["a": .string("0039"), "b": .string("12345678901234567890"), "c": .number(-1.25), "d": .string("1.2.3")])
        },
        TestCase("a byte order mark is not a missing header") { t in
            t.expectEqual(Frontmatter.parse("\u{FEFF}---\r\nname: x\r\n---\r\nbody").fields["name"], .string("x"))
        },
        TestCase("a document as deep as it likes, in blocks or in brackets, costs no stack") { t in
            func depth(_ value: Y?) -> Int {
                var n = 0
                var at = value
                while case .some(let here) = at {
                    if case .map(let m) = here { at = m["a"] } else if case .list(let l) = here { at = l.first } else { break }
                    n += 1
                }
                return n
            }
            // Each is read down to the limit, and what is deeper is not.
            let blocks = (0..<3000).map { String(repeating: " ", count: $0) + "a:" }
            t.expectEqual(depth(.map(yaml(blocks))), 64)
            t.expectEqual(depth(.map(Frontmatter.yaml("a:\n  " + String(repeating: "- ", count: 20_000) + "x"))), 64)
            let brackets = { (n: Int) in String(repeating: "[", count: n) + "1" + String(repeating: "]", count: n) }
            t.expectEqual(depth(yaml(["a: " + brackets(64)])["a"]), 64)
            t.expectEqual(yaml(["a: " + brackets(65)])["a"], .string(brackets(65)))
            t.expectEqual(yaml(["a: " + brackets(20_000)])["a"], .string(brackets(20_000)))
        },
        TestCase("what is written is read back the same: every text, nested, in order") { t in
            let hard = ["", " ", "null", "true", "~", "1", "007", "- x", "a: b", "# c", "\"q\"", "it's", "[x", "{y", "|", ">-", "café 🚀",
                        "line\nbreak", "cr\rlf\r\n", "tab\t", "\u{0}\u{7}\u{85}\u{2028}\u{FEFF}", "back\\slash", "---", "é\u{301}"]
            for s in hard { t.expectEqual(back(["k": .string(s)]), ["k": .string(s)], s.debugDescription) }
            let value: [String: Y] = [
                "a": .list([.string("x"), .list([.number(1), .list([])]), .map(["b": .null, "c": .map([:])]), .map(["deep": .list([.map(["d": .bool(false)])])])]),
                "n": .number(-2.5), "odd key: #": .string("v"),
            ]
            t.expectEqual(back(value), value)
            t.expectEqual(YamlWriter.text(.map(["b": .number(1), "a": .number(2), "z": .number(3)]), first: ["z"]), "z: 3\na: 2\nb: 1\n")
        },
        TestCase("a team's name with a line break of any kind, an accent and a quote is written and read back") { t in
            for name in ["Café \"Uno\"", "One\nTwo", "Back\\slash", "Tab\there"] {
                let team = TeamPackage(slug: "t", name: name, description: "d", summary: "", manager: "lead",
                                       roles: [TeamRole(slug: "lead", name: name, instructions: "Work.")],
                                       mode: .flat, director: nil, account: "default")
                t.expectEqual(TeamFormat.check(files: TeamWriter.files(team)).team?.name, name)
                t.expectEqual(TeamFormat.check(files: TeamWriter.files(team)).team?.roles.first?.name, name)
            }
        },
    ])
}
