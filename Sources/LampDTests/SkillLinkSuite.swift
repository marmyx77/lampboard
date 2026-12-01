import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// The skills on the Mac's link (parity mock 7): what is said, what is asked, by
/// the store and by the real `lampd mac-link`. No address is reached here.
enum SkillLinkSuite {

    static func link(_ p: LampDPaths) -> SkillLink { SkillLink(paths: p, asker: .person) }
    static func ask(_ p: LampDPaths, _ verb: SkillAsk.Verb, skill: String? = nil, version: Int? = nil, source: String? = nil, name: String? = nil, text: String? = nil,
                    role: String? = nil, mode: String? = nil, paths: [String]? = nil) -> SkillAnswer {
        link(p).act(SkillAsk(ask: "q", verb: verb, skill: skill, version: version, source: source, name: name, about: "About it", text: text, role: role, mode: mode, paths: paths))
    }

    static let suite = TestSuite("lampd: skills on the Mac's link", [

        TestCase("The ones that come with LampBoard are offered, one is added, and is not offered again; nothing is made by looking") { t in
            let p = TeamSuite.home()
            t.expect(link(p).wire().carried.contains { $0.slug == "task-planning" }, "offered")
            t.expect(!FileManager.default.fileExists(atPath: p.stateDirectory + "/skills"), "nothing was made")
            t.expectNil(ask(p, .add, source: "task-planning").why)
            let wire = link(p).wire()
            t.expectEqual(wire.skills.map(\.slug), ["task-planning"])
            t.expectEqual(wire.skills.first?.source, "carried")
            t.expectEqual(wire.skills.first?.available, true)
            t.expectEqual(wire.skills.first?.mine, false)
            t.expect(!wire.carried.contains { $0.slug == "task-planning" }, "kept")
            t.expectEqual(ask(p, .standing, skill: "task-planning").update, false)
        },
        TestCase("Looked at and not kept: what stops one is said, and nothing is on the shelf") { t in
            let p = TeamSuite.home()
            let fine = ask(p, .look, source: "task-planning")
            t.expectNil(fine.why)
            t.expectEqual(fine.slug, "task-planning")
            t.expectEqual(fine.findings?.contains { $0.stops }, false)
            t.expectEqual(link(p).wire().skills, [])
        },
        TestCase("Written here, read, edited against its version, renamed, copied; an edit against an old version is refused") { t in
            let p = TeamSuite.home()
            t.expectNil(ask(p, .new, name: "Price talk", text: "Say the price first.").why)
            t.expectEqual(link(p).wire().skills.first?.mine, true)
            t.expect(ask(p, .text, skill: "price-talk").text?.contains("Say the price first.") == true, "its text")
            t.expectNil(ask(p, .edit, skill: "price-talk", version: 1, text: "Say the price last.").why)
            t.expectEqual(link(p).wire().skills.first?.version, 2)
            t.expectNotNil(ask(p, .edit, skill: "price-talk", version: 1, text: "Mine.").why, "changed meanwhile")
            t.expect(ask(p, .text, skill: "price-talk").text?.contains("last") == true, "nothing of it was written")
            t.expect(ask(p, .text, skill: "price-talk", version: 1).text?.contains("first") == true, "an old version is there")
            t.expectNil(ask(p, .rename, skill: "price-talk", name: "Talk of prices").why)
            t.expectEqual(link(p).wire().skills.first?.slug, "talk-of-prices")
            t.expectNil(ask(p, .restore, skill: "talk-of-prices", version: 1).why)
            t.expect(ask(p, .text, skill: "talk-of-prices").text?.contains("Say the price first.") == true, "version 1's words, again")
            t.expectEqual(link(p).wire().skills.first?.version, 4, "restored as a new version: two edits and a rename were 2 and 3")
            t.expectNil(ask(p, .assign, skill: "talk-of-prices", role: "shop/writer", mode: "add").why)
            t.expectNil(ask(p, .pin, skill: "talk-of-prices", version: 2, role: "shop/writer").why)
            t.expectEqual(link(p).wire().skills.first?.pins, ["shop/writer": 2])
            t.expectEqual(link(p).wire().skills.first?.version(of: "shop/writer"), 2)
            t.expectNotNil(ask(p, .pin, skill: "talk-of-prices", version: 9, role: "shop/writer").why, "a version it never had")
            t.expectNil(ask(p, .pin, skill: "talk-of-prices", role: "shop/writer").why)
            t.expectNil(link(p).wire().skills.first?.pins, "follows the newest again")
            t.expectNil(ask(p, .assign, skill: "talk-of-prices", role: "shop/writer", mode: "remove").why)
            t.expectNil(ask(p, .fork, skill: "talk-of-prices").why)
            t.expectEqual(link(p).wire().skills.count, 2)
        },
        TestCase("Given to a role and taken from it; removed only when nobody has it") { t in
            let p = TeamSuite.home()
            _ = ask(p, .add, source: "task-planning")
            t.expectNil(ask(p, .assign, skill: "task-planning", role: "shop/writer", mode: "add").why)
            t.expectEqual(link(p).wire().skills.first?.usedBy, ["shop/writer"])
            t.expectNotNil(ask(p, .remove, skill: "task-planning").why)
            t.expectEqual(link(p).wire().skills.count, 1)
            t.expectNil(ask(p, .assign, skill: "task-planning", role: "shop/writer", mode: "remove").why)
            t.expectNil(ask(p, .remove, skill: "task-planning").why)
            t.expectEqual(link(p).wire().skills, [])
        },
        TestCase("Found in a project's folder, chosen, taken; a link to outside is left alone, and a name made up is refused") { t in
            let p = TeamSuite.home(), base = NSTemporaryDirectory() + "skill-link-\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: base) }
            for name in ["returns-policy", "photo-rules"] {
                try? FileManager.default.createDirectory(atPath: base + "/.claude/skills/" + name, withIntermediateDirectories: true)
                try? Data("---\nname: \(name)\ndescription: How.\n---\n\nDo it.\n".utf8).write(to: URL(fileURLWithPath: base + "/.claude/skills/\(name)/SKILL.md"))
            }
            try? FileManager.default.createSymbolicLink(atPath: base + "/.claude/skills/outside", withDestinationPath: "/etc")
            let found = ask(p, .scan, source: base)
            t.expectEqual(found.found?.map(\.folder).sorted(), [".claude/skills/photo-rules", ".claude/skills/returns-policy"])
            t.expectEqual(found.found?.map(\.state), ["new", "new"])
            t.expectNil(ask(p, .take, source: base, paths: [".claude/skills/photo-rules"]).why)
            t.expectEqual(link(p).wire().skills.map(\.slug), ["photo-rules"])
            t.expectNotNil(ask(p, .take, source: base, paths: [".claude/skills/outside"]).why)
            t.expectNotNil(ask(p, .take, source: base, paths: ["../../etc"]).why)
        },
        TestCase("What may read as an option, a path of the machine, a role with no name: refused before anything is run") { t in
            let p = TeamSuite.home()
            t.expectNotNil(ask(p, .add, source: "--conflict").why)
            for path in ["/etc", "../x", "~/x", "./x"] { t.expectEqual(ask(p, .add, source: path).why, "an address, or a skill that comes with LampBoard", path) }
            t.expectEqual(SkillLink(paths: p, asker: .agent).act(SkillAsk(verb: .new, name: "x")).why, "only the person does this from the Mac")
            t.expectNil(SkillLink(paths: p, asker: .agent).act(SkillAsk(verb: .list)).why)
            t.expectNotNil(ask(p, .rename, skill: "a", name: "--as").why)
            t.expectNotNil(ask(p, .assign, skill: "a", role: "shop/x", mode: "replace").why)
            t.expectNotNil(ask(p, .scan, source: "/tmp/../etc").why)
            t.expectNotNil(ask(p, .remove).why)
            t.expectEqual(ask(p, .try, skill: "a").why, "a try names its skill, and start, list, cancel, delete, again", "T-S14: a try says what of it")
            t.expect(!FileManager.default.fileExists(atPath: p.stateDirectory + "/skills"), "nothing was written")
        },
        TestCase("A shelf that cannot be read is said, and is not an empty one") { t in
            let p = TeamSuite.home()
            _ = ask(p, .add, source: "task-planning")
            try? Data("{".utf8).write(to: URL(fileURLWithPath: p.stateDirectory + "/skills/shelf.json"))
            t.expectNotNil(link(p).wire().broken)
        },
        TestCase("By the binary, with no login of the person's above it: it says the skills and their text, and writes nothing (D307)") { t in
            let home = F.home("skill-link").home
            defer { try? FileManager.default.removeItem(atPath: home) }
            _ = SkillLink(paths: LampDPaths(home: home, stateDirectory: home + "/.local/state/lampd", configDirectory: home + "/.config/lampd", runtimeDirectory: home + "/.local/state/lampd/run/lampd"),
                          asker: .person).act(SkillAsk(ask: "kept", verb: .add, source: "wireframe"))
            guard let wire = RoutineLinkSuite.Link(t, home: home) else { return }
            defer { wire.end() }
            t.expectEqual(wire.next { $0.skills != nil }?.skills?.skills.map(\.slug), ["wireframe"])
            wire.say(MacToNode(skill: SkillAsk(ask: "one", verb: .add, source: "task-planning"), at: Date()))
            t.expectEqual(wire.next { $0.skill?.ask == "one" }?.skill?.why, "only the person does this from the Mac")
            wire.say(MacToNode(skill: SkillAsk(ask: "two", verb: .text, skill: "wireframe"), at: Date()))
            t.expect(wire.next { $0.skill?.ask == "two" }?.skill?.text?.hasPrefix("---") == true, "its text")
            wire.say(MacToNode(skill: SkillAsk(ask: "three", verb: .list), at: Date()))
            t.expectNil(wire.next { $0.skill?.ask == "three" }?.skill?.why)
            t.expectEqual(wire.next { $0.skills != nil }?.skills?.skills.count, 1, "the whole, said again without a change")
        },
    ])
}
