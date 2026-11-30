import Foundation
@testable import LampBoardCore
import TestKit

/// T-L23, T-L21's words: what changed of a team, field by field, and in a line.
/// Paperclip's server/src/__tests__/agent-config-snapshot-patch.test.ts,
/// lifecycle.test.ts and ui/src/pages/agent-detail/agent-detail-helpers.test.ts.
enum TeamRevisionSuite {

    typealias V = TeamRevision
    static func role(_ slug: String, _ change: (inout TeamRole) -> Void = { _ in }) -> TeamRole {
        var r = TeamRole(slug: slug, name: slug.uppercased(), reportsTo: slug == "ceo" ? nil : "ceo", instructions: "x")
        change(&r)
        return r
    }
    static func team(_ roles: [TeamRole] = [role("ceo"), role("qa")], _ change: (inout TeamPackage) -> Void = { _ in }) -> TeamPackage {
        var p = TeamPackage(slug: "shop", name: "Shop", description: "d", summary: "s", manager: "ceo", roles: roles, mode: .org, director: "ceo", account: "default", budget: 5)
        change(&p)
        return p
    }
    static func said(_ old: TeamPackage, _ new: TeamPackage) -> [String] { V.changes(from: old, to: new).map { ($0.role ?? "-") + ": " + $0.fields.joined(separator: " ") } }

    /// Each field of a role, by what changes it.
    static let edits: [(V.Field, (inout TeamRole) -> Void)] = [
        (.name, { $0.name = "N" }), (.title, { $0.title = "T" }), (.reportsTo, { $0.reportsTo = "cto" }), (.skills, { $0.skills = ["seo"] }), (.instructions, { $0.instructions = "y" }),
        (.agent, { $0.settings.agent = .codex }), (.wake, { $0.settings.wake = .timer }), (.every, { $0.settings.every = 9 }), (.runs, { $0.settings.runs = .tmux }),
        (.permissions, { $0.settings.permissions = .skip }), (.tokens, { $0.settings.tokens = 9 }), (.host, { $0.settings.host = .mac }), (.check, { $0.settings.check = true }),
    ]

    static let suite = TestSuite("TeamRevision", [
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › records only the changed configuration fields for a legacy appearance
        TestCase("lifecycle.test.ts :1076 only the fields that changed are named, each of the thirteen by itself") { t in
            t.expectEqual(Set(edits.map(\.0)), Set(V.Field.allCases))
            for (field, edit) in edits { t.expectEqual(V.fields(from: role("qa"), to: role("qa", edit)), [field]) }
            t.expectEqual(V.fields(from: role("qa"), to: role("qa")), [])
            t.expectEqual(V.fields(from: role("qa"), to: role("qa") { $0.settings.host = .mac; $0.name = "N" }), [.name, .host], "in one order")
        },
        TestCase("a team's changes: the team's own, who joined, who left, who changed; none between two that are the same") { t in
            t.expectEqual(said(team(), team()), [])
            t.expectEqual(said(team(), team([role("ceo"), role("dev")])), ["dev: joined", "qa: left"])
            t.expectEqual(said(team(), team([role("ceo") { $0.name = "Boss" }, role("qa") { $0.settings.tokens = 3 }])), ["ceo: name", "qa: tokens"])
            for (word, edit) in [("name", { $0.name = "N" }), ("description", { $0.description = "N" }), ("summary", { $0.summary = "N" }), ("shape", { $0.mode = .flat }),
                                 ("manager", { $0.director = "qa" }), ("manager", { $0.manager = "qa" }), ("account", { $0.account = "work" }), ("budget", { $0.budget = nil })] as [(String, (inout TeamPackage) -> Void)] {
                t.expectEqual(said(team(), team([role("ceo"), role("qa")], edit)), ["-: \(word)"])
            }
            t.expectEqual(V.changes(from: nil, to: team()), [])
            t.expectEqual(V.changes(from: team(), to: nil), [])
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › invalidates only changed execution configuration during setup
        TestCase("lifecycle.test.ts :1040 what a run of a role is changes by its agent, how it runs, its permissions, its machine, whether it only checks, and the account; by nothing else") { t in
            for (field, edit) in edits {
                let mine: Set<V.Field> = [.agent, .runs, .permissions, .host, .check]
                t.expectEqual(V.executionChanged(from: team(), to: team([role("ceo"), role("qa", edit)])), mine.contains(field) ? ["qa"] : [], "\(field)")
            }
            t.expectEqual(V.executionChanged(from: team(), to: team([role("ceo"), role("qa"), role("dev")]) { $0.account = "work" }), ["ceo", "qa"], "the account is every role's; one that joins was not there")
            t.expectEqual(V.executionChanged(from: team(), to: team([role("ceo")])), [])
        },
        // theirs: ui/src/pages/agent-detail/agent-detail-helpers.test.ts › revisionSummary › names the changed parts of the configuration in plain words
        TestCase("agent-detail-helpers.test.ts :8 in plain words, the last after «and»") { t in
            func line(_ changes: [V.Change], _ files: [String] = []) -> String { V.summary(changes: changes, files: files, restored: false) }
            t.expectEqual(line([.init(role: "qa", fields: ["runs"])]), "Changed qa: how it runs")
            t.expectEqual(line([.init(role: "qa", fields: ["name", "title"])]), "Changed qa: name and title")
            t.expectEqual(line([.init(role: "qa", fields: ["name", "wake", "tokens"])]), "Changed qa: name, when it wakes and cap")
            t.expectEqual(line([.init(role: nil, fields: ["account"]), .init(role: "dev", fields: ["joined"]), .init(role: "qa", fields: ["left"])]), "Changed the team's account; dev joined; qa left")
            t.expectEqual(line([.init(role: "qa", fields: ["reportsTo", "every", "host"])]), "Changed qa: who it answers to, how often and machine")
            t.expectEqual(line([], ["agents/qa/notes.md"]), "Changed agents/qa/notes.md")
            t.expectEqual(line([], ["a", "b", "c"]), "Changed a, b and c")
        },
        // theirs: ui/src/pages/agent-detail/agent-detail-helpers.test.ts › revisionSummary › calls out restores and empty revisions
        TestCase("agent-detail-helpers.test.ts :16 a restore, and one with nothing in it, are said as what they are") { t in
            t.expectEqual(V.summary(changes: [.init(role: "qa", fields: ["name"])], files: ["x"], restored: true), "Restored an earlier version")
            t.expectEqual(V.summary(changes: [], files: [], restored: false), "Saved with no tracked changes")
        },
        TestCase("two texts: what is only in one and only in the other, the common beginning and end left out") { t in
            func d(_ a: String, _ b: String) -> String { let x = V.diff(a, b); return x.removed.joined(separator: "|") + " > " + x.added.joined(separator: "|") }
            t.expectEqual(d("a\nb\nc", "a\nx\nc"), "b > x")
            t.expectEqual(d("a", "a"), " > ")
            t.expectEqual(d("a\nb", "a\nb\nc"), " > c")
            t.expectEqual(d("a\nb\nc", "a\nc"), "b > ")
            t.expectEqual(d("a\na", "a"), "a > ", "the same line twice is two lines")
            t.expectEqual(d("", "x"), " > x".replacingOccurrences(of: " > x", with: " > x"))
            t.expectEqual(V.diff("", "x").removed, [""], "an empty file is one empty line")
        },
    ])
}
