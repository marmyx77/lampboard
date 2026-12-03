import Foundation
import LampBoardCore
import TestKit

/// A machine's goals as the Mac's goal card shows them (T-G05): the parent on the card,
/// the goals under one in «What works on it», the tree, the linked projects, the form's numbers.
enum GoalTreeSuite {
    static let then = Date(timeIntervalSince1970: 0)

    static func goal(_ text: String, current: Double? = nil, target: Double? = nil, status: ProjectGoal.Status = .active, parent: String? = nil) -> ProjectGoal {
        ProjectGoal(text: text, measure: target == nil ? nil : "orders a week", target: target, current: current, status: status, updatedAt: then, parent: parent)
    }

    /// shop above cafe above kiosk; docs alone; a team with no goal yet.
    static let machine: [GoalAnswer.Project] = [
        .init(name: "shop", goal: goal("Open the second shop", current: 143, target: 200)),
        .init(name: "kiosk", goal: goal("A kiosk at the station", status: .planned, parent: "cafe")),
        .init(name: "cafe", goal: goal("Coffee with every order", current: 30, target: 40, parent: "shop")),
        .init(name: "docs", goal: goal("No question answered twice", status: .achieved)),
        .init(name: "events"),
    ]

    static let suite = TestSuite("A machine's goals on the Mac's goal card", [
        TestCase("T-G05 the card says the goal's parent after it is saved: by when, who, under whose goal") { t in
            let saved = ProjectGoal(text: "Coffee with every order", by: "2027-03-31", status: .planned, owner: "qa", updatedAt: then, revision: 2, parent: "shop")
            t.expectEqual(GoalSave.card(saved).foot, "by 31 March · qa looks after it · under shop's goal")
            var alone = saved
            alone.parent = nil
            t.expectEqual(GoalSave.card(alone).foot, "by 31 March · qa looks after it", "no parent: nothing said")
        },
        // theirs: ui/src/pages/GoalDetail.tsx › childGoals = allGoals.filter(g => g.parentId === goalId)
        TestCase("T-G05 a parent's «What works on it» lists the goals right under it, not those further down") { t in
            t.expectEqual(GoalTree.under("shop", in: machine), [GoalSave.Work("Coffee with every order", "cafe's goal, 75%")])
            t.expectEqual(GoalTree.under("cafe", in: machine), [GoalSave.Work("A kiosk at the station", "kiosk's goal, planned")])
            t.expectEqual(GoalTree.under("docs", in: machine), [], "nothing under it: the mock's «Nothing yet»")
        },
        // theirs: ui/src/components/GoalTree.tsx › GoalNode, each child at depth + 1
        TestCase("T-G05 the tree: every goal of the machine under its parent, the roots by name, the one shown marked") { t in
            let tree = GoalTree.nodes(machine, here: "cafe")
            t.expectEqual(tree.map(\.project), ["docs", "shop", "cafe", "kiosk"], "a project with no goal is not in it")
            t.expectEqual(tree.map(\.depth), [0, 0, 1, 2])
            t.expectEqual(tree.map(\.here), [false, false, true, false])
            t.expectEqual(tree.map(\.state), ["Reached", "Going", "Going", "Planned"])
            t.expectEqual(tree.map(\.percent), [nil, "72%", "75%", nil])
            t.expectEqual(tree.dropFirst().first?.text, "Open the second shop")
            // A parent gone, or a circle written by hand: still each goal once.
            let odd: [GoalAnswer.Project] = [.init(name: "a", goal: goal("A", parent: "b")), .init(name: "b", goal: goal("B", parent: "a")),
                                             .init(name: "c", goal: goal("C", parent: "gone"))]
            t.expectEqual(GoalTree.nodes(odd, here: "a").map(\.project).sorted(), ["a", "b", "c"])
        },
        // theirs: ui/src/pages/GoalDetail.tsx › linkedProjects
        TestCase("T-G05 the projects linked to a goal: the one that keeps it, then those whose goals are under it, at any depth") { t in
            t.expectEqual(GoalTree.linked("shop", in: machine), [
                GoalTree.Linked(project: "shop", percent: "72%", why: "keeps this goal"),
                GoalTree.Linked(project: "cafe", percent: "75%", why: "its goal is under this one"),
                GoalTree.Linked(project: "kiosk", percent: nil, why: "its goal is under cafe's"),
            ])
            t.expectEqual(GoalTree.linked("docs", in: machine).map(\.project), ["docs"])
        },
        // As Paperclip's live updates drop the goal list on a goal's change, every goal page read again.
        TestCase("T-G05 cafe put under shop: every goal card of that machine reads again, shop's with them; not another machine's") { t in
            let box = "box.example.com", other = "other.example.com"
            let set = GoalAsk(.set, project: "cafe", edit: .init(parent: "shop"))
            let took = GoalChanges().after(set, GoalAnswer(id: set.id, ok: true), host: box)
            t.expectEqual(took.count(host: box), 1, "shop's open card sees the machine's goals moved and reads them again")
            t.expectEqual(took.count(host: other), 0, "another machine's cards do not read again")
            t.expectEqual(took.after(set, GoalAnswer(id: set.id, ok: false, words: "changed meanwhile"), host: box).count(host: box), 1, "a set refused changes nothing")
            t.expectEqual(took.after(set, nil, host: box).count(host: box), 1, "nor one not answered")
            let list = GoalAsk(.list)
            t.expectEqual(took.after(list, GoalAnswer(id: list.id, ok: true), host: box).count(host: box), 1, "a read changes nothing")
            t.expect(GoalChanges.look < 4, "a change made elsewhere is on an open card before the 4 s the tester waited")
            var under = machine
            under[2].goal?.parent = nil
            t.expectEqual(GoalTree.under("shop", in: under), [], "before: «Nothing yet»")
            t.expectEqual(GoalTree.under("shop", in: machine).map(\.title), ["Coffee with every order"], "read again: cafe under shop")
        },
        TestCase("T-G05 the form shows a whole number without «.0»") { t in
            t.expectEqual(GoalSave.field(143), "143")
            t.expectEqual(GoalSave.field(200.0), "200")
            t.expectEqual(GoalSave.field(24.5), "24.5")
            t.expectEqual(GoalSave.field(nil), "")
        },
    ])
}
