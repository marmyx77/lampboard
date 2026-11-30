import Foundation
import LampBoardCore
import TestKit

/// E-M6, D380–D383: a role that only checks. It is said in the sidecar (`check: true`), never
/// heads the team nor has anybody under it, takes no work from an agent, is woken by no timer,
/// and survives a restore as it is now.
enum CheckRoleSuite {

    static let team = TeamsSuite.files("core-exec-team")
    static func with(_ qa: String, _ edit: (inout [String: String]) -> Void = { _ in }) -> [String: String] {
        var files = team
        files[".lampboard.yaml"] = files[".lampboard.yaml"]!.replacingOccurrences(of: "  qa:\n    tokens: 600000\n", with: "  qa:\n    tokens: 600000\n" + qa)
        edit(&files)
        return files
    }
    static func check(_ files: [String: String]) -> TeamCheck { TeamFormat.check(files: files, folder: "core-exec-team") }

    static let suite = TestSuite("A role that only checks", [
        TestCase("check: true is read, written back the same, and told apart from a role that works") { t in
            let read = check(with("    check: true\n"))
            t.expectEqual(read.problems, [])
            t.expectEqual(read.team?.role("qa")?.settings.check, true)
            t.expectEqual(read.team?.role("cto")?.settings.check, false)
            t.expect(TeamWriter.sidecar(read.team!).contains("  qa:\n    check: true\n") || TeamWriter.sidecar(read.team!).contains("    check: true"), TeamWriter.sidecar(read.team!))
            t.expectEqual(TeamFormat.check(files: TeamWriter.files(read.team!).merging(team.filter { !$0.key.hasPrefix("agents/") && $0.key != "TEAM.md" && $0.key != ".lampboard.yaml" }) { a, _ in a }, folder: "core-exec-team").team?.role("qa")?.settings.check, true)
            t.expectEqual(check(with("    check: false\n")).team?.role("qa")?.settings.check, false)
            t.expect(check(with("    check: yes please\n")).problems.contains { $0.message.contains("check is true or false") }, "\(check(with("    check: yes please\n")).problems)")
            let before = check(team).team!, after = read.team!
            t.expectEqual(TeamRevision.fields(from: before.role("qa")!, to: after.role("qa")!), [.check])
            t.expect(TeamRevision.Field.check.changesExecution)
        },
        TestCase("D380 the director, the chart's head, and a role others report to cannot only check") { t in
            func problems(_ role: String) -> [String] {
                var files = team
                files[".lampboard.yaml"] = files[".lampboard.yaml"]!.replacingOccurrences(of: "  \(role):\n", with: "  \(role):\n    check: true\n")
                return check(files).problems.map(\.message)
            }
            t.expect(problems("ceo").contains { $0.contains("the director gives work: it cannot only check") }, "\(problems("ceo"))")
            t.expect(problems("cto").contains { $0.contains("qa reports to it") }, "\(problems("cto"))")
            t.expectEqual(problems("qa"), [])
        },
        TestCase("D382 a role that only checks wakes on no timer; nothing gives it work in the team's files") { t in
            t.expect(check(with("    check: true\n    wake: timer\n    every: 60\n")).problems.contains { $0.message.contains("only checks: it is woken by the person, or by a wake asked of it, never by a timer") })
            let task = with("    check: true\n") { $0["projects/first-project/tasks/review/TASK.md"] = "---\nname: Review\nassignee: qa\nproject: first-project\n---\n\nLook.\n" }
            t.expect(check(task).problems.contains { $0.message.contains("qa only checks: it is given no work") }, "\(check(task).problems)")
        },
        TestCase("D380 an agent gives no work to a role that only checks; the person may; the chain is the chain") { t in
            typealias A = RoleAssignment
            let members = [RoleChain.Member(slug: "ceo"), .init(slug: "cto", reportsTo: "ceo"), .init(slug: "qa", reportsTo: "cto", check: true)]
            func ask(_ actor: A.Actor) -> String? { A.refusal(.init(actor: actor, project: "shop", role: "qa", members: members, mode: .org, scope: .project)) }
            t.expectEqual(ask(.agent(role: "shop/cto")), "qa only checks: an agent gives it no work. The person may ask it to look at something.")
            t.expectEqual(ask(.agent(role: nil)), "qa only checks: an agent gives it no work. The person may ask it to look at something.")
            t.expectNil(ask(.person))
            t.expectNil(A.refusal(.init(actor: .agent(role: "shop/cto"), project: "shop", role: "qa", members: members.map { var m = $0; m.check = false; return m }, mode: .org, scope: .project)))
        },
        TestCase("D383 a restore makes no role that only checks a role that works, nor back") { t in
            func read(_ sidecar: String) -> TeamPackage? { TeamFormat.check(files: team.merging([".lampboard.yaml": sidecar]) { $1 }, folder: "core-exec-team").team }
            let checking = check(with("    check: true\n")).team!, working = check(team).team!
            let kept = try? TeamLimits.kept(of: checking, in: TeamWriter.sidecar(working), read: read)
            t.expectEqual(kept.flatMap(read)?.role("qa")?.settings.check, true)
            let back = try? TeamLimits.kept(of: working, in: TeamWriter.sidecar(checking), read: read)
            t.expectEqual(back.flatMap(read)?.role("qa")?.settings.check, false)
        },
    ])
}
