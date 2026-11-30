@testable import LampBoardCore
import Foundation
import TestKit

/// The third verifier's probe of 2.6.3, kept: inputs the author did not try, each edited by
/// the sheet, judged by an oracle that reads the written files back and compares them
/// with what the draft says.
enum VerifyProbeSuite {

    static func agent(_ slug: String, _ name: String, _ boss: String?, extra: String = "") -> String {
        "---\nname: \(name)\nslug: \(slug)\n\(extra)reportsTo: \(boss ?? "null")\n---\n\nYou do \(slug).\n"
    }

    static func entry(_ slugs: [String], name: String = "Shop", description: String = "The shop", tail: String = "\n") -> String {
        let inc = slugs.dropFirst().map { "  - agents/\($0)/AGENTS.md" }.joined(separator: "\n")
        return "---\nname: \(name)\ndescription: \(description)\nschema: agentcompanies/v1\nslug: shop\nmanager: agents/\(slugs[0])/AGENTS.md\nincludes:\n\(inc)\n---\n\nWe sell.\(tail)"
    }

    /// slugs[0] is the manager; org: everyone reports to it.
    static func team(_ slugs: [String], sidecar: String, org: Bool = true, names: [String: String] = [:],
                     extras: [String: String] = [:], entryText: String? = nil) -> [String: String] {
        var f = [TeamFormat.entry: entryText ?? entry(slugs), TeamFormat.sidecar: sidecar]
        for s in slugs {
            f["agents/\(s)/AGENTS.md"] = agent(s, names[s] ?? s.capitalized, org && s != slugs[0] ? slugs[0] : nil, extra: extras[s] ?? "")
        }
        return f
    }

    typealias Edit = (name: String, apply: (inout TeamDraft) -> Bool)

    static func off(_ slug: String) -> Edit {
        ("\(slug) off", { d in guard let i = d.roles.firstIndex(where: { $0.slug == slug }) else { return false }; d.roles[i].on = false; return true })
    }
    static func cap(_ slug: String, _ n: Int) -> Edit {
        ("\(slug) cap \(n)", { d in guard let i = d.roles.firstIndex(where: { $0.slug == slug }) else { return false }; d.roles[i].settings.tokens = n; return true })
    }
    static func perms(_ slug: String, _ p: RoleSettings.Permissions) -> Edit {
        ("\(slug) perms \(p)", { d in guard let i = d.roles.firstIndex(where: { $0.slug == slug }) else { return false }; d.roles[i].settings.permissions = p; return true })
    }
    static let add: Edit = ("add Growth (opencode, 300k)", { d in
        guard let s = d.addRole(name: "Growth") else { return false }
        let i = d.roles.firstIndex { $0.slug == s }!
        d.roles[i].settings.agent = .opencode; d.roles[i].settings.tokens = 300_000; return true
    })
    static let handover: Edit = ("lead off, qa manages", { d in
        guard let i = d.roles.firstIndex(where: { $0.slug == "lead" }), d.roles.contains(where: { $0.slug == "qa" }) else { return false }
        d.roles[i].on = false; if d.mode == .org { d.director = "qa" }; return true
    })
    static let flat: Edit = ("to flat", { d in d.mode = .flat; d.director = nil; return true })

    struct Outcome { var verdict: String; var detail: String }

    /// Reads the files, edits, writes, reads back. The verdict:
    /// OK, REFUSED-RIGHTLY, FALSE-REFUSE, SILENT-WRONG, INPUT-UNREADABLE, CHECK-BLOCKS.
    static func probe(_ files: [String: String], _ edit: Edit) -> Outcome {
        let first = TeamFormat.check(files: files, folder: "shop")
        guard let before = first.team else { return Outcome(verdict: "INPUT-UNREADABLE", detail: first.problems.map(\.description).joined(separator: " | ")) }
        var d = TeamDraft(before, files: files)
        guard edit.apply(&d) else { return Outcome(verdict: "EDIT-N/A", detail: "") }
        let want = d.package(slug: "shop")
        let out = d.files(slug: "shop")
        let back = TeamFormat.check(files: out, folder: "shop")
        let refusal = d.refusal(slug: "shop")
        let problems = d.problems
        var wrong: [String] = []
        if let got = back.team {
            if got.mode != want.mode { wrong.append("mode") }
            if got.director != want.director { wrong.append("director") }
            if got.manager != want.manager { wrong.append("manager") }
            if got.budget != want.budget { wrong.append("budget") }
            if got.account != want.account { wrong.append("account") }
            if Set(got.roles.map(\.slug)) != Set(want.roles.map(\.slug)) { wrong.append("roles \(got.roles.map(\.slug))") }
            for r in want.roles {
                guard let g = got.role(r.slug) else { continue }
                if g.settings != r.settings { wrong.append("\(r.slug).settings want \(r.settings) got \(g.settings)") }
                if g.reportsTo != r.reportsTo { wrong.append("\(r.slug).reportsTo \(r.reportsTo ?? "nil")→\(g.reportsTo ?? "nil")") }
                if g.name != r.name || g.title != r.title { wrong.append("\(r.slug).name/title") }
            }
            // Roles nobody edited keep their settings from the original read.
        } else {
            wrong.append("written files do not read: " + back.problems.map(\.description).joined(separator: " | "))
        }
        let sc = (out[TeamFormat.sidecar] ?? "<none>").debugDescription
        let detail = "refusal=\(refusal ?? "nil") problems=\(problems) wrong=\(wrong) sidecar=\(sc)"
        switch (wrong.isEmpty, refusal != nil, problems.isEmpty) {
        case (true, false, true): return Outcome(verdict: "OK", detail: "")
        case (true, true, _): return Outcome(verdict: "FALSE-REFUSE", detail: detail)
        case (true, false, false): return Outcome(verdict: "FALSE-BLOCK(check)", detail: detail)
        case (false, true, _): return Outcome(verdict: "REFUSED-RIGHTLY", detail: detail)
        case (false, false, false): return Outcome(verdict: "CHECK-BLOCKS", detail: detail)
        case (false, false, true): return Outcome(verdict: "SILENT-WRONG", detail: detail)
        }
    }

    static let std3 = ["lead", "qa", "writer"]
    static let edits: [Edit] = [off("qa"), off("writer"), off("lead"), cap("writer", 4242), perms("lead", .skip), perms("qa", .skip), add, flat, handover]

    static var cases: [(String, [String: String])] {
        var c: [(String, [String: String])] = []
        // 1. Repro, my own: 4-space indent, the role above is writer, a blank line then host and skip.
        c.append(("repro: 4-space, blank line in qa, writer above", team(["lead", "writer", "qa"], sidecar:
            "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n    writer:\n        runs: tmux\n    qa:\n        agent: codex\n\n        host: mac\n        permissions: skip\n        tokens: 777\n")))
        c.append(("repro: margin comment in qa (2-space)", team(std3, sidecar:
            "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  lead:\n    tokens: 1000\n  qa:\n    wake: timer\n    every: 60\n# unattended on purpose\n    permissions: skip\n    tokens: 777\n  writer:\n    runs: tmux\n")))
        // 2. Flow maps.
        c.append(("flow map for a role", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  qa: {permissions: skip, tokens: 777}\n  writer:\n    runs: tmux\n")))
        c.append(("flow map for roles", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles: {qa: {permissions: skip}}\n")))
        c.append(("empty flow map for a role", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  lead:\n    tokens: 5\n  qa: {}\n  writer:\n    permissions: skip\n")))
        // 3. Quoted keys.
        c.append(("double-quoted role key", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  \"qa\":\n    permissions: skip\n")))
        c.append(("quoted top-level key", team(std3, sidecar: "schema: lampboard/v1\n'mode': org\ndirector: lead\naccount: default\n")))
        c.append(("quoted values", team(std3, sidecar: "schema: \"lampboard/v1\"\nmode: 'org'\ndirector: \"lead\"\naccount: 'default'\nroles:\n  qa:\n    permissions: \"skip\"\n    tokens: 777\n  writer:\n    runs: 'tmux'\n")))
        // 4. Colons in values.
        c.append(("colons in names, titles, description", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  qa:\n    permissions: skip\n  writer:\n    tokens: 9\n",
                    names: ["qa": "\"QA: nights\""], extras: ["qa": "title: 'Tester: level 2'\nurl: http://x.example.com:80/a\n"],
                    entryText: entry(std3, description: "Ship: fast, and well"))))
        // 5. --- separators.
        c.append(("--- at the top of the sidecar", team(std3, sidecar: "---\nschema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  qa:\n    permissions: skip\n  writer:\n    tokens: 9\n")))
        c.append(("--- and ... around the sidecar", team(std3, sidecar: "---\nschema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  qa:\n    permissions: skip\n  writer:\n    tokens: 9\n...\n")))
        c.append(("--- between two roles", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  qa:\n    tokens: 5\n---\n  writer:\n    permissions: skip\n")))
        // 6. Roles named like top-level keys or settings.
        c.append(("roles named roles, mode, account, tokens", team(["lead", "roles", "mode", "account", "tokens"], sidecar:
            "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  roles:\n    permissions: skip\n\n  mode:\n    tokens: 9\n  account:\n    runs: tmux\n# margin\n  tokens:\n    host: mac\n")))
        // 7. Unicode.
        c.append(("unicode names", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  qa:\n    # Prüfung — nachts 🌙\n    permissions: skip\n\n  writer:\n    tokens: 9\n",
                    names: ["lead": "Ünïcødé Lead 🚀", "qa": "\"Prüfer 🧪\"", "writer": "書き手"], entryText: entry(std3, name: "Läden ✨", description: "Ein Laden — 店"))))
        // 8. # inside strings.
        c.append(("# inside strings", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  # \"qa: not a key\"\n  qa:\n    permissions: skip\n#   writer: not a key either\n  writer:\n    tokens: 9\n",
                    names: ["qa": "\"QA #1\""], extras: ["qa": "title: 'night # shift'\n"], entryText: entry(std3, description: "\"a # b\""))))
        c.append(("trailing comment on roles:", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles: # per role\n  qa:\n    permissions: skip\n")))
        c.append(("trailing comment on a setting", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  qa:\n    permissions: skip # on purpose\n")))
        // 9. Indent changes mid-file.
        c.append(("roles at 4 then a role at 2", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n    lead:\n        tokens: 5\n  qa:\n    permissions: skip\n")))
        c.append(("settings at 4, 6 and 3 per role", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  lead:\n    tokens: 5\n  qa:\n      permissions: skip\n      tokens: 777\n  writer:\n   runs: tmux\n   host: mac\n")))
        c.append(("a setting outdented inside a role", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  qa:\n      tokens: 777\n    permissions: skip\n  writer:\n    runs: tmux\n")))
        c.append(("whole sidecar indented by 2", team(std3, sidecar: "  schema: lampboard/v1\n  mode: org\n  director: lead\n  account: default\n  roles:\n    qa:\n      permissions: skip\n    writer:\n      tokens: 9\n")))
        // 10. No trailing newline.
        c.append(("no trailing newline, qa last", team(["lead", "writer", "qa"], sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  writer:\n    tokens: 9\n  qa:\n\n    permissions: skip")))
        c.append(("no trailing newline anywhere", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  qa:\n    permissions: skip\n  writer:\n    tokens: 9",
                    entryText: entry(std3, tail: ""))))
        // 11. Empty roles.
        c.append(("roles: {}", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles: {}\n")))
        c.append(("roles: with only a comment", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  # none yet\n")))
        c.append(("no roles key, comment at end", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\n# roles later\n")))
        // 12. Mixed and 4-space.
        c.append(("4-space throughout, comments at 4 and 0", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n    lead:\n        tokens: 5\n    # qa below\n    qa:\n        wake: timer\n\n# keep\n        every: 120\n        permissions: skip\n    writer:\n        runs: tmux\n")))
        // 13. Consult role, the sheet changes its permissions.
        c.append(("consult role", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  qa:\n    agent: consult\n  writer:\n    tokens: 9\n")))
        // 14. Duplicate role keys (invalid YAML the reader takes).
        c.append(("duplicate role key", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  qa:\n    permissions: skip\n  lead:\n    tokens: 5\n  qa:\n    tokens: 9\n")))
        // 15. TEAM.md includes with a blank and a margin comment, at depth 0.
        c.append(("includes at depth 0 with gaps", team(std3, sidecar: "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: default\nroles:\n  qa:\n    permissions: skip\n",
                    entryText: "---\nname: Shop\ndescription: The shop\nschema: agentcompanies/v1\nslug: shop\nmanager: agents/lead/AGENTS.md\nincludes:\n- agents/qa/AGENTS.md\n\n# the writer\n- agents/writer/AGENTS.md\n---\n\nWe sell.\n")))
        // 16. Flat team, a margin comment that ends the file inside lead's block.
        c.append(("flat, margin comment before the last line", team(std3, sidecar: "schema: lampboard/v1\nmode: flat\naccount: default\nroles:\n  lead:\n    tokens: 5\n#\n    permissions: skip\n  qa:\n    runs: tmux\n", org: false)))
        // 17. CRLF with a margin comment.
        c.append(("CRLF, margin comment", team(std3, sidecar: "schema: lampboard/v1\r\nmode: org\r\ndirector: lead\r\naccount: default\r\nroles:\r\n  lead:\r\n    tokens: 5\r\n  qa:\r\n# x\r\n    permissions: skip\r\n  writer:\r\n    runs: tmux\r\n")))
        return c
    }

    static let suite = TestSuite("Verify probe", [
        TestCase("Probe matrix") { t in
            var tally: [String: Int] = [:]
            for (name, files) in cases {
                for edit in edits {
                    let o = probe(files, edit)
                    tally[o.verdict, default: 0] += 1
                    if o.verdict == "EDIT-N/A" { continue }
                    if o.verdict == "OK" { continue }
                    print("[\(o.verdict)] \(name) × \(edit.name)")
                    if o.verdict != "INPUT-UNREADABLE" || edit.name == "qa off" { print("    \(o.detail)") }
                    t.expect(o.verdict != "SILENT-WRONG" && o.verdict != "FALSE-REFUSE", "\(name) × \(edit.name): \(o.verdict)")
                }
            }
            print("TALLY \(tally.sorted { $0.key < $1.key })")
        },
    ])
}
