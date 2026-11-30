import Foundation
import LampBoardCore
import TestKit

/// Where skills come from and who has them (S07, S09, S11, S12 in part, F30 in part).
enum SkillsSuite {

    static func parse(_ raw: String) -> SkillSource? { try? SkillSource.parse(raw) }
    static func why(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch { return "\(error)" }
    }
    static func refused(_ raw: String) -> String? { why { _ = try SkillSource.parse(raw) } }
    static let library = ["lampboard": "lampboard/bundled/core/lampboard", "lampboard/bundled/core/lampboard": "lampboard/bundled/core/lampboard", "p/keep": "p/keep"]
    static func change(_ mode: String?, _ asked: [String], had: [String]) throws -> SkillRoster.Change {
        try SkillRoster.apply(mode, asked, to: had) { library[$0] }
    }
    static let core = "lampboard/bundled/core/lampboard"
    static let rows = [
        SkillRow(key: "agent-browser", name: "agent-browser", slug: "agent-browser", author: "LampBoard", tagline: "Drive a real browser",
                 description: "Inspect and interact with web pages", categories: ["automation", "web"]),
        SkillRow(key: "para-memory-files", name: "para-memory-files", slug: "para", author: "Alex", tagline: "PARA method memory", categories: ["memory"]),
    ]

    static let suite = TestSuite("Skills", [

        // MARK: server/src/__tests__/company-skills.test.ts (Paperclip, MIT)

        TestCase("company-skills :32 parses a skills.sh command without executing shell input") { t in
            t.expectEqual(parse("npx skills add https://github.com/vercel-labs/skills --skill find-skills"),
                          SkillSource(source: "https://github.com/vercel-labs/skills", skill: "find-skills", page: nil))
            t.expectEqual(parse("npx skills add example/shop --skill 'a b'; rm -rf /")?.source, "https://github.com/example/shop")
        },
        TestCase("company-skills :43 parses owner/repo/skill shorthand as skills.sh-managed") { t in
            t.expectEqual(parse("vercel-labs/skills/find-skills"), SkillSource(source: "https://github.com/vercel-labs/skills", skill: "find-skills",
                                                                             page: "https://skills.sh/vercel-labs/skills/find-skills"))
        },
        TestCase("company-skills :51 resolves skills.sh URL with org/repo/skill to GitHub repo and preserves original URL") { t in
            t.expectEqual(parse("https://skills.sh/google-labs-code/stitch-skills/design-md"),
                          SkillSource(source: "https://github.com/google-labs-code/stitch-skills", skill: "design-md",
                                      page: "https://skills.sh/google-labs-code/stitch-skills/design-md"))
        },
        TestCase("company-skills :61 resolves skills.sh URL with org/repo (no skill) to GitHub repo and preserves original URL") { t in
            t.expectEqual(parse("https://skills.sh/vercel-labs/skills"),
                          SkillSource(source: "https://github.com/vercel-labs/skills", skill: nil, page: "https://skills.sh/vercel-labs/skills"))
        },
        TestCase("company-skills :71 parses skills.sh commands whose requested skill differs from the folder name") { t in
            t.expectEqual(parse("npx skills add https://github.com/remotion-dev/skills --skill=remotion-best-practices"),
                          SkillSource(source: "https://github.com/remotion-dev/skills", skill: "remotion-best-practices", page: nil))
        },
        TestCase("company-skills :81 does not set the page for owner/repo shorthand") { t in
            t.expectEqual(parse("vercel-labs/skills"), SkillSource(source: "https://github.com/vercel-labs/skills", skill: nil, page: nil))
        },
        TestCase("company-skills :88 and routes :948 rejects secret-bearing remote URLs without echoing the secret") { t in
            for raw in ["https://github.com/acme/private-skill?token=secret#token=secret", "https://user:secret@github.com/a/b", "https://github.com/a/b#secret"] {
                t.expectEqual(refused(raw), "Remote skill source URLs cannot include credentials, query parameters, or fragments.", raw)
            }
        },
        TestCase("company-skills :101 and routes :964 rejects malformed remote URLs as validation errors") { t in
            t.expectEqual(refused("https://"), "Invalid remote skill source URL.")
            t.expectEqual(refused(" "), "Skill source is required.")
            t.expectEqual(refused("npx skills add "), "Skill source is required.")
            for raw in ["http://example.com/a/b", "ssh://example.com/a/b", "file:///etc/passwd"] { t.expectEqual(refused(raw), "Remote skill sources must use HTTPS", raw) }
        },
        TestCase("company-skills :107 canonicalizes clean GitHub URLs before persistence") { t in
            t.expectEqual(parse("https://www.github.com/Vercel-Labs/Agent-Browser/blob/main/skills/Upper/SKILL.MD"),
                          SkillSource(source: "https://github.com/vercel-labs/agent-browser/blob/main/skills/Upper/SKILL.MD", skill: nil, page: nil))
            t.expectEqual(parse("https://github.com/a/b.git")?.source, "https://github.com/a/b")
        },
        TestCase("company-skills :120 normalizes GitHub skill directories for blob imports and legacy metadata") { t in
            t.expectEqual(SkillSource.directory("retro/.", fallback: "retro"), "retro")
            t.expectEqual(SkillSource.directory("retro/SKILL.md", fallback: "retro"), "retro")
            t.expectEqual(SkillSource.directory("SKILL.md", fallback: "root-skill"), "")
            t.expectEqual(SkillSource.directory("", fallback: "fallback-skill"), "fallback-skill")
            t.expectEqual(SkillSource.directory(".", fallback: "x"), "", "company-skills-service :2530: '.' is the root")
        },
        TestCase("a machine of the local network is never a source, however its address is written; a path of dots neither") { t in
            // Written so that none of them is an address in a tracked file.
            let v4 = [[127, 0, 0, 1], [10, 1, 2, 3], [172, 16, 0, 1], [172, 31, 255, 255], [192, 168, 1, 1], [169, 254, 169, 254], [100, 64, 0, 1], [100, 65, 0, 1],
                      [100, 127, 255, 255], [0, 0, 0, 0], [192, 0, 0, 1], [192, 0, 2, 1], [198, 18, 0, 1], [198, 19, 255, 1], [198, 51, 100, 7], [203, 0, 113, 9],
                      [224, 0, 0, 1], [239, 1, 1, 1], [240, 0, 0, 1], [255, 255, 255, 255]]
            var bad = v4.map { $0.map(String.init).joined(separator: ".") }
            bad += ["0177.0.0.1", "012.1.2.3", "127.0.0.0x1", "0x7f.0.0.1", "0x7f000001", "2130706433", "017700000001", "127.1", "127.0.1", "0", "0x", "1.2.3.4.5", "256.1.1.1", "08.8.8.8", "1.2.3.0xg",
                    "127.0.0.1.", "[::1]", "[0:0:0:0:0:0:0:1]", "[::]", "[::127.0.0.1]", "[::ffff:127.0.0.1]", "[::ffff:7f00:1]", "[64:ff9b::7f00:1]", "[fe80::1]", "[fea0::1]", "[febf::1]",
                    "[fec0::1]", "[fc00::1]", "[fd00::1]", "[ff02::1]", "[2001:db8::1]", "[2001::1]", "[2002:7f00:1::]", "[3fff::1]", "[100::1]", "[1::2::3]", "[::1%25eth0]", "[12345::1]",
                    "localhost", "localhost.", "a.localhost", "localhost.localdomain", "nas.local", "db.internal", "printer", "nas.lan", "nas.home", "x.home.arpa", "nas.fritz.box", "fritz.box",
                    "mac.tail1234.ts.net", "a.corp", "a.test", "a.example", "a.invalid", "a.onion", "127.0.0.1.nip.io", "a.sslip.io", "lvh.me", "-a.com", "a-.com", "a..com", "a_b.com", "a.c", "a.com-",
                    "a." + String(repeating: "b", count: 64) + ".com"]
            for host in bad {
                let one = refused("https://\(host)/a/b"), other = why { _ = try RepositoryAddress.parse("https://\(host)/a/b") }
                t.expect(one == "Remote skill source URLs cannot name a machine of the local network." || one == "Invalid remote skill source URL.", "\(host): \(one ?? "taken")")
                t.expect(other == "A source URL cannot name a machine of the local network." || other == "Invalid GitHub URL", "\(host): \(other ?? "taken")")
                t.expect(!PublicHost.matches(host), host)
            }
            for good in ["github.com", "www.github.com", "gitlab.com.", "git.sr.ht", "a-b.co.uk", "xn--bcher-kva.com", "a.xn--p1ai", "github.box", "8.8.8.8", "172.32.0.1", "172.15.0.1", "100.128.0.1", "[2606:4700::1]",
                         "[::ffff:8.8.8.8]", "192.167.0.1", "223.255.255.1"] {
                t.expect(PublicHost.matches(good), good)
            }
            t.expectEqual(refused("https://github.com/a/../../b"), "Invalid remote skill source URL.")
            t.expectEqual(refused("https://github.com/a/%2e%2e/b"), "Invalid remote skill source URL.")
            t.expectEqual(refused("https://github.com/a/b%20c"), "Invalid remote skill source URL.")
            t.expectEqual(parse("../..")?.source, "../..", "not a repository")
            t.expectEqual(parse("a/b\n/c")?.source, "a/b\n/c", "a name with a line break is no repository's")
        },
        TestCase("an address is its bytes, whatever it looks like") { t in
            for (host, bytes) in [("8.8.8.8", [8, 8, 8, 8]), ("0x08.010.8.8", [8, 8, 8, 8]), ("127.1", [127, 0, 0, 1]), ("1.2.772", [1, 2, 3, 4]), ("16909060", [1, 2, 3, 4])] as [(String, [UInt8])] {
                t.expectEqual(HostBytes.read(host), bytes, host)
            }
            t.expectEqual(HostBytes.read("[2001:db8::a.b]"), [])
            t.expectEqual(HostBytes.read("::1")?.last, 1)
            t.expectEqual(HostBytes.read("1:2:3:4:5:6:1.2.3.4"), [0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 1, 2, 3, 4])
            t.expectNil(HostBytes.read("github.com"))
            t.expectNil(HostBytes.read("1password.com"))
            for nothing in ["1.2.3.4.5", "256.1.1.1", "1:2", "::g", "1::2::3"] { t.expectEqual(HostBytes.read(nothing), [], nothing) }
        },
        TestCase("what a person pastes: a port is kept, a gist and a raw file are no repository, a page's .git is dropped, the skill asked for is kept") { t in
            t.expectEqual(parse("https://git.example.org:8443/a/b")?.source, "https://git.example.org:8443/a/b")
            t.expectEqual(parse("HTTPS://GitHub.com/A/B")?.source, "https://github.com/a/b")
            t.expectEqual(parse("https://gist.github.com/Someone/0123")?.source, "https://gist.github.com/Someone/0123")
            t.expectEqual(parse("https://raw.githubusercontent.com/A/B/main/x")?.source, "https://raw.githubusercontent.com/A/B/main/x")
            t.expectEqual(parse("https://example.org/Docs/Skill.md")?.source, "https://example.org/Docs/Skill.md")
            t.expectEqual(parse("https://skills.sh/A/B.git")?.source, "https://github.com/a/b")
            t.expectEqual(parse("npx skills add https://skills.sh/a/b --skill c"), SkillSource(source: "https://github.com/a/b", skill: "c", page: "https://skills.sh/a/b"))
            t.expectEqual(refused("https://github.com/a/b?x=1"), "Remote skill source URLs cannot include credentials, query parameters, or fragments.")
        },
        TestCase("company-skills :127 :369 :166 by paths alone: a few roots, the ones named, and the root's own folders") { t in
            let paths = ["SKILL.md", "skills/a/SKILL.md", ".claude/skills/b/SKILL.md", "src/x/SKILL.md", "skills/a/deep/SKILL.md", "x/skills/c/SKILL.md", "skills/SKILL.md", "skills/d/NOTSKILL.md"]
            t.expectEqual(SkillScan.find(paths).map(\.folder), [".", ".claude/skills/b", "skills/a"])
            t.expectEqual(SkillScan.find(paths, named: ["src/x"]).map { "\($0.root) \($0.folder)" }, [". .", ".claude/skills .claude/skills/b", "skills skills/a", "src src/x"])
            let all = ["SKILL.md": Data(), "references/r": Data(), "src/s": Data(), "referencesx/y": Data()]
            t.expectEqual(SkillScan.files(.init(folder: ".", root: ".", isRoot: true), all).keys.sorted(), ["SKILL.md", "references/r"])
            t.expectEqual(SkillScan.files(.init(folder: "src", root: ".", isRoot: false), all).keys.sorted(), ["s"])
        },
        TestCase("a skill's folder never leaves its repository") { t in
            for (raw, wanted) in [("../SKILL.md", "fb"), ("..", "fb"), ("/a/../b", "b"), ("a/../../b", "fb"), ("a/../SKILL.md", ""), ("a\\..\\b/SKILL.md", "b"), ("/", ""), ("a/./b/", "a/b")] {
                t.expectEqual(SkillSource.directory(raw, fallback: "fb"), wanted, raw)
            }
        },

        // MARK: server/src/__tests__/company-portability.test.ts

        TestCase("company-portability :566 parses canonical GitHub import URLs with explicit ref and package path") { t in
            t.expectEqual(try? RepositoryAddress.parse("https://github.com/example/companies?ref=feature%2Fdemo&path=gstack"),
                          RepositoryAddress(host: "github.com", owner: "example", repository: "companies", ref: "feature/demo", folder: "gstack", entry: "gstack/TEAM.md"))
        },
        TestCase("company-portability :579 parses canonical GitHub import URLs with explicit entry") { t in
            t.expectEqual(try? RepositoryAddress.parse("https://github.com/example/companies?ref=abc123&entry=gstack%2FTEAM.md"),
                          RepositoryAddress(host: "github.com", owner: "example", repository: "companies", ref: "abc123", folder: "gstack", entry: "gstack/TEAM.md"))
            t.expectEqual(try? RepositoryAddress.parse("https://github.com/example/c.git/tree/v1/a/b"),
                          RepositoryAddress(host: "github.com", owner: "example", repository: "c", ref: "v1", folder: "a/b", entry: "a/b/TEAM.md"))
            t.expectEqual((try? RepositoryAddress.parse("https://github.com/example/c/blob/v1/a/TEAM.md"))?.folder, "a")
            for (raw, why) in [("http://github.com/a/b", "GitHub source URL must use HTTPS"), ("https://github.com/a", "Invalid GitHub URL"),
                               ("https://github.com/a/b/blob/main", "Invalid GitHub blob URL"), ("https://github.com/a/b?path=../x", "A source path leaves the repository."),
                               ("https://u:p@github.com/a/b", "A source URL cannot include credentials.")] {
                t.expectEqual(Self.why { _ = try RepositoryAddress.parse(raw) }, why, raw)
            }
        },

        // MARK: server/src/__tests__/agent-skills-routes.test.ts

        TestCase("agent-skills-routes :618 requires an explicit actionable merge mode") { t in
            for mode in [nil, "", "merge"] {
                let said = why { _ = try change(mode, ["lampboard"], had: []) } ?? ""
                t.expect(said.contains("\"add\", \"remove\", or \"replace\"") && said.contains("\"replace\" only to overwrite"), said)
            }
        },
        TestCase("agent-skills-routes :629 adds only named desired skills while preserving existing assignments") { t in
            t.expectEqual(try? change("add", ["lampboard", "lampboard"], had: ["p/keep"]).skills, ["p/keep", core])
        },
        TestCase("agent-skills-routes :655 removes only named desired skills while preserving other assignments") { t in
            t.expectEqual(try? change("remove", ["lampboard"], had: ["p/keep", core]).skills, ["p/keep"])
        },
        TestCase("agent-skills-routes :681 replaces the complete set only when explicitly requested") { t in
            t.expectEqual(try? change("replace", ["lampboard"], had: ["p/keep"]).skills, [core])
        },
        TestCase("agent-skills-routes :751 and company-skills-service :1802 keeps a stale key, says it, and refuses a new unknown one") { t in
            t.expectEqual(try? change("replace", ["lampboard", "stale/removed"], had: ["stale/removed"]),
                          SkillRoster.Change(skills: [core, "stale/removed"], missing: ["stale/removed"]))
            t.expectEqual(try? change("add", ["lampboard"], had: ["stale/removed"]).missing, ["stale/removed"])
            t.expectEqual(try? change("remove", ["stale/removed"], had: ["stale/removed"]).skills, [])
            t.expectEqual(why { _ = try change("add", ["nothing"], had: []) }, "\"nothing\" is no skill.")
            // Taking away what nobody knows takes nothing away, and is no mistake.
            t.expectEqual(try? change("remove", ["never-there"], had: ["p/keep"]).skills, ["p/keep"])
            t.expectEqual(try? change("remove", ["p/keep", "lampboard"], had: ["p/keep", "x/y", core]).skills, ["x/y"])
        },
        TestCase("agent-skills-routes :1326 :1384 :1406 a director's own skills, joined with those asked; nobody else's") { t in
            t.expectEqual(SkillRoster.initial(isDirector: true, asked: [], directorSkills: ["a", "b"]), ["a", "b"])
            t.expectEqual(SkillRoster.initial(isDirector: true, asked: ["b", "c"], directorSkills: ["a", "b"]), ["a", "b", "c"])
            t.expectEqual(SkillRoster.initial(isDirector: false, asked: ["c"], directorSkills: ["a", "b"]), ["c"])
        },

        // MARK: ui/src/lib/agent-skills-state.test.ts

        TestCase("agent-skills-state :10 :14 a selection is a set; a key added or removed is a difference") { t in
            t.expect(SkillDraft.same(["a", "b", "c"], ["c", "a", "b"]), "order")
            t.expect(!SkillDraft.same(["a", "b"], ["a"]) && !SkillDraft.same(["a"], ["a", "b"]), "keys")
        },
        TestCase("agent-skills-state :21 :33 :43 saved in another order, saved, and changed") { t in
            t.expect(!SkillDraft(draft: ["a", "stale", "b"], saved: ["a", "b", "stale"], loaded: true).shouldSave, "another order")
            t.expect(!SkillDraft(draft: ["a"], saved: ["a"], loaded: true).shouldSave, "the same")
            t.expect(SkillDraft(draft: ["a", "b"], saved: ["a"], loaded: true).shouldSave, "changed")
            t.expect(!SkillDraft(draft: ["a"], saved: []).shouldSave, "nothing is saved before anything was read")
        },
        TestCase("agent-skills-state :53 :64 a payload that just failed is held until it changes") { t in
            t.expect(!SkillDraft(draft: ["a", "stale"], saved: ["a"], failed: ["stale", "a"], loaded: true).shouldSave, "held")
            t.expect(SkillDraft(draft: ["a", "b"], saved: ["a"], failed: ["a", "stale"], loaded: true).shouldSave, "changed since")
        },
        TestCase("agent-skills-state :76 :94 :112 the first snapshot, one over unsaved edits, one after a save") { t in
            var out = SkillDraft().applying(["a", "b"])
            t.expectEqual(out.state, SkillDraft(draft: ["a", "b"], saved: ["a", "b"], loaded: true))
            t.expect(out.skipsSave, "reading is not a change")
            out = SkillDraft(draft: ["a", "mine"], saved: ["a"], loaded: true).applying(["a"])
            t.expectEqual(out.state, SkillDraft(draft: ["a", "mine"], saved: ["a"], loaded: true))
            t.expect(!out.skipsSave, "the edits are still to be saved")
            out = SkillDraft(draft: ["a", "mine"], saved: ["a", "mine"], loaded: true).applying(["a", "mine"])
            t.expect(out.skipsSave, "saved")
            // A failure is remembered over a snapshot; a draft in another order than what was saved is an edit that has not been saved.
            t.expectEqual(SkillDraft(draft: ["a", "x"], saved: ["a"], failed: ["a", "x"], loaded: true).applying(["a"]).state.failed, ["a", "x"])
            t.expectEqual(SkillDraft(draft: ["b", "a"], saved: ["a", "b"], loaded: true).applying(["c"]).state.draft, ["b", "a"])
        },
        TestCase("agent-skills-state :130 :141 :152 somebody else's skill is read only; ours in conflict is not") { t in
            t.expect(SkillRow(key: "x", name: "x", managed: false, external: true, origin: .userInstalled).isReadOnly(library: ["lampboard"]), "installed by hand")
            t.expect(!SkillRow(key: "lampboard", name: "l", managed: false, external: true, origin: .managed).isReadOnly(library: ["lampboard"]), "ours")
            t.expect(SkillRow(key: "old", name: "o", managed: false, external: true).isReadOnly(library: []), "an old snapshot")
            t.expect(!SkillRow(key: "new", name: "n").isReadOnly(library: []), "managed")
            t.expect(SkillRow(key: "x", name: "x", managed: true, external: false, origin: .unknown).isReadOnly(library: []), "nobody knows whose")
        },

        // MARK: ui/src/pages/agent-skills

        TestCase("agent-skill-filter :30 :36 joins every searchable field lowercased, the missing ones empty") { t in
            t.expectEqual(rows[0].haystack, "agent-browser agent-browser lampboard drive a real browser inspect and interact with web pages automation web")
            t.expectEqual(SkillRow(key: "x", name: "Solo").haystack, "solo     ")
        },
        TestCase("agent-skill-filter :46 :51 :58 :64 :69 empty, any field whatever its case, none, the order kept") { t in
            for empty in ["", "   "] { t.expectEqual(SkillRow.filter(rows, empty), rows) }
            for word in ["BROWSER", "automation", "web pages"] { t.expectEqual(SkillRow.filter(rows, word).map(\.key), ["agent-browser"], word) }
            t.expectEqual(SkillRow.filter(rows, "alex").map(\.key), ["para-memory-files"])
            t.expectEqual(SkillRow.filter(rows, "a").map(\.key), ["agent-browser", "para-memory-files"])
            t.expectEqual(SkillRow.filter(rows, "nonexistent"), [])
        },
        TestCase("agent-skill-source :9 :18 :27 :36 :45 a repository by its name, a path of the machine never shown") { t in
            t.expectEqual(SkillRow.sourceLabel(.github, label: "https://github.com/acme/review-skill/tree/main/skills/review"), "GitHub · acme/review-skill")
            t.expectEqual(SkillRow.sourceLabel(.github, label: nil, locator: "git@github.com:acme/x.git"), "GitHub · acme/x")
            t.expectEqual(SkillRow.sourceLabel(.github, label: "/srv/x/y"), "GitHub")
            t.expectEqual(SkillRow.sourceLabel(.skillsSh, label: "https://github.com/acme/skills"), "skills.sh · acme/skills")
            t.expectEqual(SkillRow.sourceLabel(.skillsSh, label: nil), "skills.sh")
            t.expectEqual(SkillRow.sourceLabel(.url, label: nil, locator: "https://example.org/x.md"), "example.org")
            t.expectEqual(SkillRow.sourceLabel(.url, label: nil), "URL")
            t.expectEqual(SkillRow.sourceLabel(.agentPackage, label: " "), "Catalog")
            t.expectEqual(SkillRow.sourceLabel(.localPath, label: "/srv/work/skills/private-review"), "Local folder")
            t.expectEqual(SkillRow.sourceLabel(.localPath, label: "Shop App / Engineering workspace"), "Shop App / Engineering workspace")
            t.expectEqual(SkillRow.sourceLabel(.catalog, label: "/srv/state/catalog/briefs--68f7"), "Catalog")
            t.expectEqual(SkillRow.sourceLabel(.catalog, label: "Bundled catalog"), "Bundled catalog")
        },
    ])
}
