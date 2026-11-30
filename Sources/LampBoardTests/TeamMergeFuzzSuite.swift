@testable import LampBoardCore
import Foundation
import TestKit

/// A thousand teams written by hand in every way the format allows — blank lines and
/// comments inside and between blocks, at the margin and at depth, two indents, tabs,
/// CRLF, block scalars, anchors, flow lists — then changed by the sheets: roles off,
/// renamed, moved, added, their settings, the manager, the shape, the account and the
/// budget. The oracle reads the files before and after, as the engine does (D224).
enum TeamMergeFuzzSuite {

    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func int(_ n: Int) -> Int { Int(next() % UInt64(max(n, 1))) }
        mutating func chance(_ p: Double) -> Bool { Double(next() % 10_000) < p * 10_000 }
        mutating func pick<T>(_ a: [T]) -> T { a[int(a.count)] }
    }

    static let slugs = ["lead", "qa", "writer", "coder", "ops"]

    /// A team's files, written as a person might.
    static func team(_ d: inout Dice) -> [String: String] {
        let k = 2 + d.int(4), roles = Array(slugs.prefix(k)), org = d.chance(0.6)
        let r = d.pick([2, 4]), s = r + d.pick([2, 4])
        func pad(_ n: Int) -> String { String(repeating: " ", count: n) }
        func junk(_ inside: Bool) -> [String] {
            guard d.chance(inside ? 0.35 : 0.5) else { return [] }
            return (0..<(1 + d.int(2))).map { _ in d.pick(["", "# by hand", pad(r) + "# by hand", pad(s) + "# deep", "   ", "\t", "#\ttab"]) }
        }
        var bosses: [String: String] = [:]
        for (i, slug) in roles.enumerated() where org && i > 0 { bosses[slug] = roles[d.int(i)] }
        // The sidecar.
        var blocks: [[String]] = []
        for slug in roles.shuffled(using: &d) {
            var set: [String] = []
            if d.chance(0.3) { set.append("agent: " + d.pick(["claude", "opencode", "codex", "antigravity"])) }
            if d.chance(0.35) { set += ["wake: timer", "every: \(d.pick([10, 60, 120, 1440]))"] } else if d.chance(0.2) { set.append("wake: task") }
            if d.chance(0.3) { set.append("runs: " + d.pick(["task", "tmux"])) }
            if d.chance(0.5) { set.append("permissions: " + d.pick(["deny", "skip"])) }
            if d.chance(0.4) { set.append("tokens: \(d.pick([5, 400_000, 900_000_000]))") }
            if d.chance(0.15) { set.append("host: " + d.pick(["node", "mac"])) }
            if set.isEmpty, d.chance(0.5) { continue }
            if set.isEmpty { blocks.append([pad(r) + slug + ": {}"]); continue }
            var block = [pad(r) + slug + ":"]
            for line in set.shuffled(using: &d) { block += junk(true) + [pad(s) + line] }
            blocks.append(block)
        }
        var top: [[String]] = [["schema: lampboard/v1"], ["mode: " + (org ? "org" : "flat")], ["account: " + d.pick(["default", "studio"])]]
        if org { top.append(["director: lead"]) }
        if d.chance(0.5) { top.append(["budget: \(d.pick([1000, 3_000_000]))"]) }
        top.shuffle(using: &d)
        if !blocks.isEmpty {
            var rolesBlock = ["roles:"]
            for block in blocks { rolesBlock += junk(false) + block }
            top.insert(rolesBlock, at: d.int(top.count + 1))
        }
        var sidecar = junk(false)
        for part in top { sidecar += part + junk(false) }
        // TEAM.md, with keys of its own.
        let manager = roles[0], others = roles.dropFirst().map { "agents/\($0)/AGENTS.md" }
        var head: [[String]] = [["name: Shop"], ["description: \"The shop's team\""], ["schema: agentcompanies/v1"], ["slug: shop"], ["manager: agents/\(manager)/AGENTS.md"]]
        if !others.isEmpty {
            if d.chance(0.3) { head.append(["includes: [" + others.joined(separator: ", ") + "]"]) } else {
                let at = d.pick(["", "  "])
                head.append(["includes:"] + others.map { at + "- " + $0 })
            }
        }
        if d.chance(0.5) { head.append(["notes: |", "  one", "", "  manager: two"]) }
        if d.chance(0.4) { head.append(["meta: &m shared", "again: *m"]) }
        if d.chance(0.4) { head.append(["tags:", "  - retail"]) }
        if d.chance(0.3) { head.append(["#\tby hand"]) }
        head.shuffle(using: &d)
        var files = ["TEAM.md": (["---"] + head.flatMap { $0 } + ["---", "", "# Shop", ""]).joined(separator: "\n"),
                     ".lampboard.yaml": sidecar.joined(separator: "\n") + (d.chance(0.8) ? "\n" : "")]
        for slug in roles {
            var h: [[String]] = [["name: \(slug.capitalized)"], ["reportsTo: \(bosses[slug] ?? "null")"]]
            if d.chance(0.3) { h.append(["owner: alex"]) }
            if d.chance(0.3) { h.append(["skills:", "  - till"]) }
            if d.chance(0.3) { h.append(["# mine"]) }
            files["agents/\(slug)/AGENTS.md"] = (["---"] + h.shuffled(using: &d).flatMap { $0 } + ["---", "", "You are \(slug).", ""]).joined(separator: "\n")
        }
        if d.chance(0.15) { files = files.mapValues { $0.replacingOccurrences(of: "\n", with: "\r\n") } }
        return files
    }

    static let suite = TestSuite("Team merge, a thousand teams", [

        TestCase("1000 teams changed by the sheets read back as the sheet says, and nobody else's settings move (D224)") { t in
            var d = Dice(state: 0x5EED_2026_1129)
            var counts: [String: Int] = [:], refused = 0, fails = 0
            for n in 0..<1000 {
                let files = team(&d)
                guard let before = TeamFormat.check(files: files, folder: "shop").team else {
                    fails += 1
                    if fails < 4 { t.fail("team \(n) does not read: \(TeamFormat.check(files: files, folder: "shop").problems)\n\(files[".lampboard.yaml"] ?? "")") }
                    continue
                }
                var draft = TeamDraft(before, files: files)
                var edited: Set<String> = []
                let ops = d.chance(0.1) ? 0 : 1 + d.int(3)
                for _ in 0..<ops {
                    let op = d.pick(["off", "rename", "move", "settings", "add", "director", "shape", "account", "budget", "reorder"])
                    let on = draft.roles.indices.filter { draft.roles[$0].on }
                    switch op {
                    case "off":
                        let can = on.filter { draft.roles[$0].slug != draft.manager }
                        guard let i = can.isEmpty ? nil : d.pick(can) else { continue }
                        draft.roles[i].on = false
                    case "rename":
                        let i = d.pick(on)
                        draft.roles[i].name = "Renamed \(n)"
                    case "move":
                        guard draft.mode == .org, on.count > 2 else { continue }
                        let i = d.pick(on.filter { draft.roles[$0].slug != draft.manager })
                        draft.roles[i].reportsTo = draft.manager
                    case "settings":
                        let i = d.pick(on)
                        draft.roles[i].settings.permissions = draft.roles[i].settings.permissions == .skip ? .deny : .skip
                        if d.chance(0.5) { draft.roles[i].settings.tokens = d.pick([nil, 7, 123_456]) }
                        edited.insert(draft.roles[i].slug)
                    case "add":
                        if let slug = draft.addRole(name: "New \(d.int(9))") { edited.insert(slug) }
                    case "director":
                        guard draft.mode == .org, on.count > 1 else { continue }
                        draft.director = draft.roles[d.pick(on.filter { draft.roles[$0].slug != draft.manager })].slug
                    case "shape":
                        draft.mode = draft.mode == .org ? .flat : .org
                        if draft.mode == .org { draft.director = draft.manager }
                    case "account": draft.account = "other"
                    case "budget": draft.budget = d.pick([nil, 99])
                    default:
                        if draft.roles.count > 2 { draft.roles.insert(draft.roles.remove(at: draft.roles.count - 1), at: 1) }
                    }
                    counts[op, default: 0] += 1
                }
                guard draft.problems.filter({ !$0.hasPrefix("Saved this way") }).isEmpty else { counts["skipped, not a team"] = (counts["skipped, not a team"] ?? 0) + 1; continue }
                let out = draft.files(slug: "shop"), intended = draft.package(slug: "shop")
                if draft.refusal(slug: "shop") != nil { refused += 1 }
                guard let after = TeamFormat.check(files: out, folder: "shop").team else {
                    fails += 1
                    if fails < 4 { t.fail("team \(n): \(TeamFormat.check(files: out, folder: "shop").problems)\nbefore:\n\(files[".lampboard.yaml"] ?? "")\nafter:\n\(out[".lampboard.yaml"] ?? "")") }
                    continue
                }
                var wrong: [String] = []
                for role in intended.roles {
                    guard let back = after.role(role.slug) else { wrong.append("\(role.slug) gone"); continue }
                    // Nobody edited it: it reads as before. Edited or new: as the sheet says.
                    let want = edited.contains(role.slug) ? role.settings : before.role(role.slug)?.settings ?? role.settings
                    if back.settings != want { wrong.append("\(role.slug) settings \(back.settings) not \(want)") }
                    if back.reportsTo != role.reportsTo { wrong.append("\(role.slug) reports to \(back.reportsTo ?? "nobody")") }
                    if back.name != role.name { wrong.append("\(role.slug) name") }
                }
                if Set(after.roles.map(\.slug)) != Set(intended.roles.map(\.slug)) { wrong.append("roles \(after.roles.map(\.slug))") }
                if after.mode != intended.mode || after.director != intended.director || after.manager != intended.manager { wrong.append("shape") }
                if after.account != intended.account || after.budget != intended.budget { wrong.append("account or budget") }
                // The includes say the roles under the manager, the old manager among them.
                let included = Frontmatter.parse(out["TEAM.md"] ?? "").fields["includes"]?.texts.map(Set.init) ?? []
                let want = Set(intended.roles.map(\.slug).filter { $0 != intended.manager }.map { "agents/\($0)/AGENTS.md" })
                if !(included.isEmpty && want.isEmpty), included != want, Frontmatter.parse(files["TEAM.md"] ?? "").fields["includes"] != nil {
                    wrong.append("includes \(included.sorted()) not \(want.sorted())")
                }
                if ops == 0 { for (path, text) in files where out[path] != text { wrong.append("\(path) changed with nothing edited") } }
                if !wrong.isEmpty {
                    fails += 1
                    if fails < 4 { t.fail("team \(n): \(wrong.joined(separator: "; "))\nbefore:\n\(files[".lampboard.yaml"] ?? "")\nafter:\n\(out[".lampboard.yaml"] ?? "")") }
                }
            }
            print("    1000 teams: \(counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")); refused by the wall \(refused); wrong \(fails)")
            t.expectEqual(fails, 0, "teams read back otherwise")
            t.expectEqual(refused, 0, "the wall refuses only what the merge got wrong")
            t.expectNil(counts["skipped, not a team"], "every change made a team: none was left out of the reading")
        },
    ])
}
