import Foundation
import LampBoardCore
import TestKit

/// The Skills pages and the ready-made teams (parity mock 7), what they say.
enum SkillsScreenSuite {

    static func skill(_ id: String, source: String = "carried", mine: Bool = false, available: Bool = true, used: [String] = [], versions: Int = 1, commit: String? = nil, locator: String? = nil) -> SkillWire {
        SkillWire(id: id, slug: id, name: id, description: "What \(id) does", source: source, locator: locator, commit: commit, mine: mine, available: available,
                  versions: (1...versions).map { .init(n: $0, why: "made", at: RecurringSuite.now) }, usedBy: used)
    }
    static func machine(_ skills: [SkillWire], reachable: Bool = true, at: Date = RecurringSuite.now, can: [String] = SkillAsk.Verb.allCases.map(\.rawValue), broken: String? = nil) -> SkillsMachine {
        SkillsMachine(host: "lab", wire: SkillsWire(at: at, can: can, skills: skills, broken: broken), reachable: reachable)
    }

    static let suite = TestSuite("Skills and ready-made teams", [

        TestCase("The list: what each does, who has it, its version or what is wrong with it; found by its words") { t in
            let m = machine([skill("task-planning", used: ["shop/director", "shop/cto"], versions: 3), skill("price-talk", source: "made", mine: true), skill("lost", available: false)])
            let rows = SkillsScreen.rows(m, query: "")
            t.expectEqual(rows[0].sub, "What task-planning does · used by director, cto")
            t.expectEqual(rows[0].version, "version 3")
            t.expectNil(rows[0].tag)
            t.expectEqual(rows[2].tag, "Not available")
            t.expectEqual(SkillsScreen.rows(m, query: " PRICE ").map(\.id), ["price-talk"])
            t.expectEqual(SkillsScreen.rows(m, query: "zzz"), [])
            t.expectEqual(SkillsScreen.rows(m, query: "task", known: ["task-planning": .update]).first?.tag, "Update")
            t.expectEqual(SkillsScreen.rows(m, query: "task", known: ["task-planning": .gone]).first?.tag, "Source is gone")
            t.expectEqual(SkillsScreen.roles(skill("a", used: ["shop/qa", "docs/qa"])), ["shop/qa", "docs/qa"])
            var pinned = skill("b", used: ["shop/qa", "shop/cto"], versions: 3)
            pinned.pins = ["shop/qa": 1]
            t.expectEqual([pinned.version(of: "shop/qa"), pinned.version(of: "shop/cto")], [1, 3])
            let old = #"{"id":"b","slug":"b","name":"b","description":"","source":"made","mine":true,"available":true,"versions":[],"usedBy":[],"codes":[]}"#
            t.expectNil(MacNodeLink.decode(SkillWire.self, old)?.pins, "a lampd that says no pins: none")
            t.expectNotNil(MacNodeLink.decode(SkillWire.self, old))
        },
        TestCase("Where it comes from, in words; a text that is not yours is changed in a copy") { t in
            t.expectEqual(SkillsScreen.from(skill("a")), "LampBoard")
            t.expectEqual(SkillsScreen.from(skill("a", source: "made", mine: true)), "you")
            t.expectEqual(SkillsScreen.from(skill("a", source: "git", commit: "4f2a9c", locator: "github.com/example/skills")), "github.com/example/skills, fixed at 4f2a")
            t.expectEqual(SkillsScreen.fixed(skill("a")), "It comes from LampBoard: make a copy of yours to change it")
            t.expectNil(SkillsScreen.fixed(skill("a", source: "fork", mine: true)))
        },
        TestCase("Unreachable, stale, broken are said; a verb its machine does not have says why") { t in
            t.expectEqual(SkillsScreen.notes(machine([]), now: RecurringSuite.now, here: RecurringSuite.rome), [])
            t.expectEqual(SkillsScreen.notes(machine([], reachable: false), now: RecurringSuite.now, here: RecurringSuite.rome).first?.title, "As of 09:27")
            t.expectEqual(SkillsScreen.notes(machine([], at: RecurringSuite.now.addingTimeInterval(-300)), now: RecurringSuite.now, here: RecurringSuite.rome).first?.text, "Changes wait until lab answers.")
            t.expectEqual(SkillsScreen.notes(machine([], broken: "x"), now: RecurringSuite.now, here: RecurringSuite.rome).first?.again, true)
            t.expectEqual(SkillsScreen.why(machine([], can: ["add"]), .pin, now: RecurringSuite.now), "lampd on lab does not do this yet")
            t.expectNil(SkillsScreen.why(machine([], can: ["add"]), .add, now: RecurringSuite.now))
            t.expectEqual(SkillsScreen.why(machine([], reachable: false), .add, now: RecurringSuite.now), "lab does not answer now")
        },
        TestCase("A look: what stops it cannot be added; nothing found is said, and is no list of green ticks it did not earn") { t in
            let stop = SkillAnswer.Finding(words: "Takes and runs a program from outside", place: "install.sh", stops: true)
            t.expectEqual(SkillsScreen.passes([stop]), false)
            t.expectEqual(SkillsScreen.checks([stop]), [.init(fine: false, words: "Takes and runs a program from outside", detail: "install.sh. It cannot be added.")])
            t.expectEqual(SkillsScreen.passes([.init(words: "Long", stops: false)]), true)
            t.expectEqual(SkillsScreen.checks([]), [.init(fine: true, words: "Nothing in it stops it")])
            t.expectEqual(SkillsScreen.chosen([.init(folder: "a/b", state: "new"), .init(folder: "a/c", state: "kept")]), ["a/b"])
            t.expectEqual(SkillsScreen.said(.init(folder: ".claude/skills/x", state: "new")), ".claude/skills")
        },
        TestCase("The question that may read as an option, or name a path of the machine, is no question") { t in
            t.expectNotNil(SkillAsk(verb: .add, source: "/etc").problem)
            t.expectNotNil(SkillAsk(verb: .add, source: "-x").problem)
            t.expectNotNil(SkillAsk(verb: .remove).problem)
            t.expectNotNil(SkillAsk(verb: .pin, skill: "a").problem, "a pin names its role")
            t.expectNotNil(SkillAsk(verb: .restore, skill: "a").problem, "and a restore its version")
            t.expectNotNil(SkillAsk(verb: .take, source: "/w/shop").problem)
            t.expectNil(SkillAsk(verb: .add, source: "owner/repo/skill").problem)
            t.expectNil(SkillAsk(verb: .list).problem)
        },

        // MARK: the teams

        TestCase("The five that come with LampBoard, in the page's order, each usable, with its kind, its roles and its trust") { t in
            let cards = TeamGallery.cards()
            t.expectEqual(cards.map(\.kind), ["Start here", "Software", "Product", "Content", "Communication"])
            for c in cards { t.expectEqual(c.problems, [], c.name) }
            t.expectEqual(cards[0].roles, 3)
            t.expectEqual(cards[0].recurring, 1)
            t.expectEqual(TeamGallery.said(cards[0].trust).text, "Only text")
            t.expectEqual(TeamGallery.find(cards, query: "wireframe", kind: nil).map(\.id), ["product-design"])
            t.expectEqual(TeamGallery.find(cards, query: "", kind: "Content").map(\.id), ["content-machine"])
            t.expectEqual(TeamGallery.find(cards, query: "zzz", kind: nil), [])
        },
        TestCase("One of the person's that cannot be used says all that is wrong, in one list, and has no plan") { t in
            let files = ["TEAM.md": "---\nname: Support desk\nschema: agentcompanies/v0\nmanager: agents/agent/AGENTS.md\n---\n\nX.\n",
                         "agents/agent/AGENTS.md": "---\nname: agent\nreportsTo: lead\nskills: [answer-kit]\n---\n\nAnswer.\n"]
            let card = TeamGallery.cards(own: [("support-desk", files)]).last
            t.expectEqual(card?.kind, "Mine")
            t.expectEqual(card?.name, "Support desk")
            t.expect((card?.problems.count ?? 0) >= 2, "\(card?.problems ?? [])")
            t.expectEqual(card.map { TeamGallery.plan($0, out: []) }, [])
            t.expectNil(card.flatMap { TeamGallery.draft($0, out: [], account: "default") })
        },
        TestCase("What one brings: the chart, its skills and where they come from, work that comes back, sections; its files, the entry first") { t in
            guard let exec = TeamGallery.cards().first else { return t.fail("no team") }
            let roles = TeamGallery.roles(exec)
            t.expectEqual(roles.map(\.name), ["CEO", "CTO", "QA"])
            t.expectEqual(roles.map(\.level), [0, 1, 2])
            t.expectEqual(roles.map(\.reports), ["reports to you", "reports to CEO", "reports to CTO"])
            let brings = TeamGallery.brings(exec)
            t.expectEqual(brings.first { $0.name == "First Review" }?.said, "Recurring, no time set: arrives paused")
            t.expectEqual(brings.first { $0.name == "task-planning" }?.said, "Skill, comes with LampBoard")
            t.expectEqual(brings.first { $0.name == "First Project" }?.kind, "section")
            t.expectEqual(TeamGallery.fileNames(exec).first, "TEAM.md")
            t.expect(TeamGallery.size(exec).hasSuffix("KB"), TeamGallery.size(exec))
        },
        TestCase("What is unticked is not written; those under it report to the person, and the team still checks") { t in
            guard let exec = TeamGallery.cards().first else { return t.fail("no team") }
            let plan = TeamGallery.plan(exec, out: ["cto"])
            t.expectEqual(plan.map(\.said), ["Joins", "Left out. Those under it will report to you", "Joins"])
            let draft = TeamGallery.draft(exec, out: ["cto"], account: "work")
            t.expectEqual(draft?.on.map(\.slug), ["ceo", "qa"])
            t.expectEqual(draft?.account, "work")
            t.expectNil(draft?.roles.first { $0.slug == "qa" }?.reportsTo)
            t.expectEqual(draft?.problems, [])
            t.expectEqual(TeamGallery.draft(exec, out: ["ceo"], account: "work")?.director, "cto", "the manager left out: the first that joins")
        },
    ])
}
