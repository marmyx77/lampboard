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
            for host in ["localhost", "127.0.0.1", "10.1.2.3", "172.16.0.1", "192.168.1.1", "169.254.169.254", "100.\(64).0.1", "0.0.0.0", "[::1]", "[fd00::1]",
                         "[::ffff:7f00:1]", "2130706433", "127.1", "nas.local", "db.internal", "printer"] {
                t.expectEqual(refused("https://\(host)/a/b"), "Remote skill source URLs cannot name a machine of the local network.", host)
                t.expectEqual(why { _ = try RepositoryAddress.parse("https://\(host)/a/b") }, "A source URL cannot name a machine of the local network.", host)
            }
            t.expectNotNil(parse("https://172.32.0.1/a/b"))
            t.expectEqual(refused("https://github.com/a/../../b"), "Invalid remote skill source URL.")
            t.expectEqual(parse("../..")?.source, "../..", "not a repository")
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
        },
        TestCase("agent-skills-state :130 :141 :152 somebody else's skill is read only; ours in conflict is not") { t in
            t.expect(SkillRow(key: "x", name: "x", managed: false, external: true, origin: .userInstalled).isReadOnly(library: ["lampboard"]), "installed by hand")
            t.expect(!SkillRow(key: "lampboard", name: "l", managed: false, external: true, origin: .managed).isReadOnly(library: ["lampboard"]), "ours")
            t.expect(SkillRow(key: "old", name: "o", managed: false, external: true).isReadOnly(library: []), "an old snapshot")
            t.expect(!SkillRow(key: "new", name: "n").isReadOnly(library: []), "managed")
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
            t.expectEqual(SkillRow.sourceLabel(.localPath, label: "/srv/work/skills/private-review"), "Local folder")
            t.expectEqual(SkillRow.sourceLabel(.localPath, label: "Shop App / Engineering workspace"), "Shop App / Engineering workspace")
            t.expectEqual(SkillRow.sourceLabel(.catalog, label: "/srv/state/catalog/briefs--68f7"), "Catalog")
            t.expectEqual(SkillRow.sourceLabel(.catalog, label: "Bundled catalog"), "Bundled catalog")
        },
    ])
}
