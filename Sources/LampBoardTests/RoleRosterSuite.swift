import Foundation
@testable import LampBoardCore
import TestKit

/// T-L28, T-L29, T-H07, T-H09's words, T-C18: the roles as a list has them, what may be
/// done with each, a copy's name, and to whom an item is given first. Paperclip's
/// ui/src/lib/agent-order.test.ts, duplicate-agent-payload.test.ts,
/// agent-roster-filters.test.ts, assignees.test.ts and
/// packages/shared/src/validators/approval.test.ts.
enum RoleRosterSuite {

    typealias R = RoleRoster
    static func m(_ slug: String, _ name: String, to boss: String? = nil) -> RoleChain.Member { .init(slug: slug, name: name, reportsTo: boss) }
    static func slugs(_ members: [RoleChain.Member]) -> [String] { members.map(\.slug) }
    static let board = [m("board", "Board"), m("ceo", "CEO"), m("ada", "Ada")]

    static let suite = TestSuite("RoleRoster", ordered + copied + offered + badges + filtered + names + gives)

    static let ordered: [TestCase] = [
        // theirs: ui/src/lib/agent-order.test.ts › sortAgentsByDefaultSidebarOrder › surfaces the CEO ahead of alphabetically-earlier root agents when leadershipFirst is on
        TestCase("agent-order.test.ts :14 the CEO before those whose names come first") { t in t.expectEqual(slugs(R.order(board)), ["ceo", "ada", "board"]) },
        // theirs: ui/src/lib/agent-order.test.ts › sortAgentsByDefaultSidebarOrder › keeps plain alphabetical order unless leadership-first is requested
        TestCase("agent-order.test.ts :25 by name alone when it is asked so") { t in t.expectEqual(slugs(R.order(board, leadershipFirst: false)), ["ada", "board", "ceo"]) },
        // theirs: ui/src/lib/agent-order.test.ts › sortAgentsByDefaultSidebarOrder › ranks leadership roles before non-leadership, then alphabetically
        TestCase("agent-order.test.ts :35 the leads in their rank, then the others by name, whatever its case") { t in
            t.expectEqual(slugs(R.order([m("eng", "Zoe"), m("cmo", "Mira"), m("ceo", "Sam"), m("cto", "Tom"), m("cfo", "Ugo"), m("qa", "Amy"), m("dev", "bob")])), ["ceo", "cto", "cfo", "cmo", "qa", "dev", "eng"])
        },
        // theirs: ui/src/lib/agent-order.test.ts › sortAgentsByDefaultSidebarOrder › keeps reports nested under their leader while ordering siblings by role
        TestCase("agent-order.test.ts :48 those below after who leads them, level by level, the leads first among them") { t in
            t.expectEqual(slugs(R.order([m("ceo", "Sam"), m("eng", "Zoe", to: "ceo"), m("cto", "Tom", to: "ceo")])), ["ceo", "cto", "eng"])
            t.expectEqual(slugs(R.order([m("qa", "Q", to: "cto"), m("cto", "T", to: "ceo"), m("ceo", "S"), m("x", "X")])), ["ceo", "x", "cto", "qa"], "a level at a time")
        },
        // theirs: ui/src/lib/agent-order.test.ts › sortAgentsByDefaultSidebarOrder › respects an explicit stored order over the role-priority default
        TestCase("agent-order.test.ts :59 an order the person gave comes first; a name that is gone, or twice in it, is not there; the rest follow") { t in
            t.expectEqual(slugs(R.order([m("ceo", "Sam"), m("board", "Board")], stored: ["board", "ceo"])), ["board", "ceo"])
            t.expectEqual(slugs(R.order(board, stored: ["gone", "board", "board"])), ["board", "ceo", "ada"])
            t.expectEqual(slugs(R.order(board, stored: [])), ["ceo", "ada", "board"])
        },
        TestCase("nobody is left out: one whose manager is gone stands at the top, and a loop after the others") { t in
            t.expectEqual(slugs(R.order([m("a", "A", to: "gone"), m("b", "B")])), ["a", "b"])
            t.expectEqual(slugs(R.order([m("a", "A", to: "b"), m("b", "B", to: "a"), m("c", "C"), m("d", "D", to: "d")])), ["c", "a", "b", "d"])
        },
    ]

    static let copied: [TestCase] = [
        // theirs: ui/src/lib/duplicate-agent-payload.test.ts › duplicate agent payload › suffixes duplicate names
        TestCase("duplicate-agent-payload.test.ts :55 a copy's name") { t in
            t.expectEqual(R.copyName("Senior Product Engineer"), "Senior Product Engineer Copy")
            t.expectEqual(R.copyName("   "), "Role Copy")
            t.expectEqual(R.copyName(" Ada "), "Ada Copy")
        },
        // theirs: ui/src/lib/duplicate-agent-payload.test.ts › duplicate agent payload › copies agent fields while removing original instruction paths
        // theirs: ui/src/lib/duplicate-agent-payload.test.ts › duplicate agent payload › omits the source persona so central creation makes a fresh assignment
        TestCase("duplicate-agent-payload.test.ts :50, :60 a copy has the words and the settings, and neither the name nor the folder; taken, its name has a number") { t in
            var settings = RoleSettings()
            settings.agent = .codex; settings.wake = .timer; settings.every = 30; settings.runs = .tmux; settings.permissions = .skip; settings.tokens = 7; settings.host = .mac
            let role = TeamRole(slug: "growth", name: "Growth", title: "Head", reportsTo: "cto", skills: ["seo"], instructions: "Follow up.", settings: settings)
            let copy = R.copy(role, of: "shop", taken: ["growth"])
            t.expectEqual(copy.teamRole, TeamRole(slug: "growth-copy", name: "Growth Copy", title: "Head", reportsTo: "cto", skills: ["seo"], instructions: "Follow up.", settings: settings))
            t.expectEqual(copy.why, "A copy of Growth.")
            t.expectEqual(copy.from, [])
            t.expectEqual(R.copy(role, of: "shop", taken: ["growth", "growth-copy", "growth-copy-2"]).role, "growth-copy-3")
            t.expectEqual(R.copy(role, of: "shop", taken: ["growth", "growth-copy", "growth-copy-2"]).name, "Growth Copy 3")
            var plain = role
            plain.settings.tokens = nil
            t.expectEqual(R.copy(plain, of: "shop", taken: []).tokens, RoleNames.copyTokens, "a role says a cap")
            t.expectEqual(copy.problems(), [])
        },
    ]

    static func actions(_ state: RoleLifecycle.State, holds: [RoleHold] = [], error: String? = nil, gate: String? = nil) -> [String] {
        R.actions(state: state, holds: holds, error: error, gate: gate).map { $0.action.rawValue + ($0.why.map { " (\($0))" } ?? "") + ($0.confirms ? "?" : "") }
    }

    static let offered: [TestCase] = [
        TestCase("what may be done with a role is what its life has: one that stands, paused, stopping, held, being done, over") { t in
            t.expectEqual(actions(.ready), ["open", "run", "pause", "duplicate", "change", "terminate?"])
            t.expectEqual(actions(.ready, gate: "Paused: STOP"), ["open", "run (Paused: STOP)", "pause", "duplicate", "change", "terminate?"])
            t.expectEqual(actions(.paused, holds: [.manual], gate: "g"), ["open", "run (g)", "resume", "duplicate", "change", "terminate?"])
            t.expectEqual(actions(.paused, holds: [.budget], gate: "g"), ["open", "run (g)", "resume (Paused: its budget)", "duplicate", "change", "terminate?"], "the person's resume lifts no cap")
            t.expectEqual(actions(.paused, holds: [.budget, .manual], gate: "g")[2], "resume", "theirs to lift")
            t.expectEqual(actions(.paused, gate: "g")[2], "resume")
            t.expectEqual(actions(.pausing, holds: [.manual], gate: "g"), ["open", "run (g)", "resume (it is still stopping)", "retry (it is being done)", "duplicate", "change", "terminate?"])
            t.expectEqual(actions(.pausing, holds: [.manual], error: "e", gate: "g")[3], "retry")
            t.expectEqual(actions(.resuming, gate: "g"), ["open", "run (g)", "retry (it is being done)", "duplicate", "change", "terminate?"])
            t.expectEqual(actions(.verifying, error: "e", gate: "g"), ["open", "run (g)", "pause", "retry", "duplicate", "change", "terminate?"])
            t.expectEqual(actions(.preparing, gate: "g")[3], "retry (it is being done)")
            t.expectEqual(actions(.pendingApproval), ["open"])
            for state in [RoleLifecycle.State.terminating, .cleaningUp] {
                t.expectEqual(actions(state), ["open", "retry (it is ending)"])
                t.expectEqual(actions(state, error: "e"), ["open", "retry"])
            }
            for state in [RoleLifecycle.State.terminated, .rejected] { t.expectEqual(actions(state), ["purge?"]) }
        },
    ]

    static let badges: [TestCase] = [
        // theirs: ui/src/components/AgentLifecycleStatus.tsx#AgentLifecycleStatus at dadbc495
        TestCase("a badge a phase: what is being done, or why it failed and what Retry does; a role that stands has none") { t in
            func b(_ s: RoleLifecycle.State, _ holds: [RoleHold] = [], error: String? = nil, waiting: String? = nil) -> RoleBadge? { .of(s, holds: holds, error: error, waiting: waiting) }
            t.expectNil(b(.ready))
            let going: [(RoleLifecycle.State, String, String)] = [(.preparing, "Preparing", "Preparing failed"), (.verifying, "Testing", "Its test failed"), (.pausing, "Pausing", "Pausing failed"),
                                                                  (.resuming, "Resuming", "Resuming failed"), (.terminating, "Ending", "Ending failed"), (.cleaningUp, "Ending", "Ending failed")]
            for (state, label, failed) in going {
                t.expectEqual(b(state)?.label, label)
                t.expectEqual(b(state)?.tone, .working)
                t.expectEqual(b(state)?.busy, true)
                t.expectNil(b(state)?.retry)
                t.expect(b(state)?.detail?.isEmpty == false)
                t.expectEqual(b(state, waiting: "a run is still stopping")?.detail, "a run is still stopping")
                let no = b(state, error: "Why.")
                t.expectEqual(no, RoleBadge(label: failed, detail: "Why.", tone: .failed, busy: false,
                                            retry: state == .verifying ? "Retry now tests it again: it spends." : "It is tried again by itself; Retry now tries at once."))
            }
            t.expectEqual(Set(going.map(\.0)), Set(RoleState.pending), "every phase there is")
            t.expectEqual(b(.paused, [.manual, .budget]), RoleBadge(label: "Paused: you + its budget", detail: "Resume it to go on. Raise its cap, or wait for the next window.", tone: .still, busy: false, retry: nil))
            t.expectEqual(b(.ready, [.stop])?.label, "Paused: STOP")
            t.expectEqual(b(.ready, [.stop])?.detail, "STOP is on: resume everything first.")
            t.expectEqual(b(.ready, [.projectStop])?.detail, "The project is stopped: resume it first.")
            t.expectEqual(b(.paused)?.label, "Paused")
            t.expectNil(b(.paused)?.detail)
            t.expectEqual(b(.pendingApproval)?.label, "Waits for your yes")
            t.expectEqual(b(.pendingApproval)?.tone, .still)
            t.expectEqual(b(.terminated)?.label, "Ended")
            t.expectEqual(b(.rejected)?.label, "Not added")
            t.expectEqual(b(.terminated)?.tone, .over)
        },
    ]

    static func f(_ slug: String, _ status: RoleLifecycle.Status = .idle, _ agent: RoleSettings.Agent = .claude, _ account: String = "default", _ host: RoleSettings.Host = .node) -> R.Filtered {
        .init(slug: slug, status: status, agent: agent, account: account, host: host)
    }

    static let filtered: [TestCase] = [
        // theirs: ui/src/lib/agent-roster-filters.test.ts › agent roster filters › intersects all four filters using connection identity even when names are equal
        TestCase("agent-roster-filters.test.ts :14 all four together, each of them enough to leave one out; an empty one asks nothing") { t in
            let roles = [f("match"), f("other-account", .idle, .claude, "work"), f("other-host", .idle, .claude, "default", .mac), f("other-status", .paused), f("other-agent", .idle, .codex)]
            let (of, choices) = R.index(roles)
            let want: [R.FilterField: String] = [.agent: "claude", .status: "idle", .account: "default", .host: "node"]
            t.expectEqual(roles.map(\.slug).filter { R.matches(of[$0], want) }, ["match"])
            for field in R.FilterField.allCases {
                t.expectEqual(roles.map(\.slug).filter { R.matches(of[$0], want.filter { $0.key != field }) }.count, 2, "without \(field)")
            }
            t.expectEqual(roles.map(\.slug).filter { R.matches(of[$0], [:]) }.count, 5)
            t.expect(R.matches(of["match"], [.agent: ""]))
            t.expect(!R.matches(nil, [.agent: "claude"]))
            t.expectEqual(choices[.account]?.map(\.label), ["default", "work"])
            t.expectEqual(choices[.agent], [.init("claude", "Claude Code"), .init("codex", "Codex")])
            t.expectEqual(choices[.host]?.map(\.label), ["On the Mac", "On this machine"])
            t.expectEqual(choices[.status], [.init("idle", "Idle"), .init("paused", "Paused")])
        },
        // theirs: ui/src/lib/agent-roster-filters.test.ts › agent roster filters › represents defaults, pending setup, external agents, responsible defaults and pools as displayed
        TestCase("agent-roster-filters.test.ts :34 one that is over or waits for a yes is in no list, and gives no choice") { t in
            let (of, choices) = R.index([f("a"), f("gone", .terminated, .opencode), f("asked", .pendingApproval, .antigravity)])
            t.expectEqual(of.keys.sorted(), ["a"])
            t.expectEqual(choices[.agent]?.map(\.value), ["claude"])
            t.expectEqual(choices[.status]?.map(\.value), ["idle"])
        },
        // theirs: ui/src/lib/agent-roster-filters.test.ts › agent roster filters › indexes hundreds of connection names once for a large roster
        TestCase("agent-roster-filters.test.ts :53 a thousand roles are one look") { t in
            let (of, choices) = R.index((0..<1000).map { f("r\($0)", .idle, .claude, "a\($0 % 500)") })
            t.expectEqual(of.count, 1000)
            t.expectEqual(choices[.account]?.count, 500)
        },
    ]

    static let names: [TestCase] = [
        // theirs: server/src/lib/agent-records.ts#deduplicateAgentName, hasAgentShortnameCollision at dadbc495
        TestCase("a name that is taken has the first free number after it, from 2; one that is over leaves its own free; names that make the same folder collide") { t in
            func free(_ name: String, _ taken: Set<String>) -> String { let f = RoleNames.free(name, taken: taken); return f.name + " " + f.slug }
            t.expectEqual(free("QA", []), "QA qa")
            t.expectEqual(free("QA", ["qa"]), "QA 2 qa-2")
            t.expectEqual(free("QA", ["qa", "qa-2", "qa-3"]), "QA 4 qa-4")
            t.expectEqual(free("QA", ["qa", "qa-3"]), "QA 2 qa-2")
            t.expectEqual(free("Q.A!", ["q-a"]), "Q.A! 2 q-a-2")
            t.expectEqual(free("Été", ["ete"]), "Été 2 ete-2")
            t.expect(RoleNames.collides("Head of QA", taken: ["head-of-qa"]))
            t.expect(!RoleNames.collides("QA", taken: ["qa-2"]))
            t.expect(!RoleNames.collides("…", taken: [""]), "a name with no letter collides with nothing")
            let many = Set(["x"] + (2...140).map { "x-\($0)" })
            t.expectEqual(free("X", many), "X 141 x-141", "past the hundredth too")
        },
        // theirs: packages/shared/src/validators/approval.test.ts › approval validators › passes real line breaks through unchanged
        TestCase("approval.test.ts :9 words with a real break are as they are, a written one in them too") { t in
            t.expectEqual(LineBreaks.read("Looks good\n\nApproved."), "Looks good\n\nApproved.")
            t.expectEqual(LineBreaks.read("a\nb\\nc"), "a\nb\\nc")
            t.expectEqual(LineBreaks.read("a\rb\\nc"), "a\rb\\nc")
            t.expectEqual(LineBreaks.read("a\r\nb\\nc"), "a\r\nb\\nc")
        },
        // theirs: packages/shared/src/validators/approval.test.ts › approval validators › accepts null and omitted optional decision notes
        TestCase("approval.test.ts :16 no words are no words") { t in t.expectEqual(LineBreaks.read(""), "") },
        // theirs: packages/shared/src/validators/approval.test.ts › approval validators › normalizes escaped line breaks in approval comments and decision notes
        TestCase("approval.test.ts :23 written breaks on one line are breaks") { t in
            t.expectEqual(LineBreaks.read("Looks good\\n\\nApproved."), "Looks good\n\nApproved.")
            t.expectEqual(LineBreaks.read("Decision\\r\\nRevise."), "Decision\nRevise.")
            t.expectEqual(LineBreaks.read("a\\rb"), "a\nb")
        },
    ]

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func entry(_ owner: String?, suggested: String? = nil, _ changes: [RegistroEvent.Change] = []) -> RegistroState.Entry {
        var item = RegistroItem(id: "i", kind: .question, title: "t", owner: ItemOwner(project: "shop", role: owner), account: "a", author: "x", source: ItemSource(text: "x", via: "t"), createdAt: t0)
        item.suggested = suggested
        var state = RegistroState(events: [RegistroEvent(at: t0, .created(item))])
        for (n, change) in changes.enumerated() { state.apply(RegistroEvent(at: t0.addingTimeInterval(Double(n + 1)), change)) }
        return state["i"]!
    }
    static func said(_ id: String, _ name: String?, by: String = "agent") -> RegistroEvent.Change {
        .said(item: "i", message: ItemMessage(id: id, by: by, name: name, text: "x", at: t0), back: nil)
    }

    static let gives: [TestCase] = [
        // theirs: ui/src/lib/assignees.test.ts › assignee selection helpers › encodes and parses agent assignees
        // theirs: ui/src/lib/assignees.test.ts › assignee selection helpers › encodes and parses current-user assignees
        // theirs: ui/src/lib/assignees.test.ts › assignee selection helpers › treats an empty selection as no assignee
        // theirs: ui/src/lib/assignees.test.ts › assignee selection helpers › keeps backward compatibility for raw agent ids in saved drafts
        TestCase("assignees.test.ts :13, :23, :37, :44 who an item goes to, written and read back; nobody; a bare role is one of its project") { t in
            for one in [GiveSuggestion.role("shop/qa"), .conversation("shop#abc"), .person] { t.expectEqual(GiveSuggestion(one.text, project: "blog"), one) }
            t.expectEqual(GiveSuggestion("qa", project: "shop"), .role("shop/qa"))
            t.expectEqual(GiveSuggestion(" you ", project: "shop"), .person)
            for text in ["", "  ", "a/b/c", "/qa", "shop/", "#x", "shop#"] { t.expectNil(GiveSuggestion(text, project: "shop"), text) }
        },
        // theirs: ui/src/lib/assignees.test.ts › assignee selection helpers › formats current and board user labels consistently
        // theirs: ui/src/lib/assignees.test.ts › assignee selection helpers › formats actual user labels without current-user substitution
        TestCase("assignees.test.ts :51, :57 as the person reads it") { t in
            t.expectEqual(GiveSuggestion.person.label, "You")
            t.expectEqual(GiveSuggestion.role("shop/qa").label, "qa")
            t.expectEqual(GiveSuggestion.conversation("shop#0123456789").label, "conversation 01234567")
        },
        // theirs: ui/src/lib/assignees.test.ts › assignee selection helpers › suggests the last non-me commenter without changing the actual assignee encoding
        // theirs: ui/src/lib/assignees.test.ts › assignee selection helpers › leaves the recipient empty instead of defaulting to the current human
        // theirs: ui/src/lib/assignees.test.ts › assignee selection helpers › skips the current agent when choosing a suggested commenter assignee
        TestCase("assignees.test.ts :63, :76, :86 the last role that wrote in it, not the person and not who has it; none, nobody") { t in
            t.expectEqual(GiveSuggestion.of(entry(nil, [said("1", "qa"), said("2", nil, by: "you")])), .role("shop/qa"))
            t.expectEqual(GiveSuggestion.of(entry(nil, [said("1", "qa"), said("2", "dev")])), .role("shop/dev"))
            t.expectEqual(GiveSuggestion.of(entry(nil, [said("1", "qa"), said("2", "dev")]), current: "shop/dev"), .role("shop/qa"))
            t.expectNil(GiveSuggestion.of(entry(nil)))
            t.expectNil(GiveSuggestion.of(entry(nil, [said("1", "A person's words")])), "a name that is no role's is nobody")
        },
        // theirs: ui/src/lib/assignees.test.ts › assignment history suggestions › uses the latest assigning actor in either history order, ahead of commenters
        // theirs: ui/src/lib/assignees.test.ts › assignment history suggestions › includes the agent that created a task assigned to the human
        // theirs: ui/src/lib/assignees.test.ts › assignment history suggestions › keeps the existing commenter fallback and other task defaults
        // theirs: ui/src/lib/assignees.test.ts › uses a REST %s receipt assigned to the current human
        TestCase("assignees.test.ts :113, :133, :137, :159 the role that handed it to the person, before who wrote in it; given on, the last that wrote; one it suggests before all") { t in
            t.expectEqual(GiveSuggestion.of(entry("ceo", [said("1", "qa")])), .role("shop/ceo"))
            t.expectEqual(GiveSuggestion.of(entry("ceo", [.given(item: "i", to: "you"), said("1", "qa")])), .role("shop/ceo"), "handed back, it is the person's again")
            t.expectEqual(GiveSuggestion.of(entry("ceo", [.given(item: "i", to: "shop/dev"), said("1", "qa")]), current: "shop/dev"), .role("shop/qa"))
            t.expectEqual(GiveSuggestion.of(entry("ceo", [.given(item: "i", to: "shop/dev")]), current: "shop/dev"), .role("shop/ceo"))
            t.expectEqual(GiveSuggestion.of(entry("ceo", suggested: "blog/copy", [said("1", "qa")])), .role("blog/copy"))
            t.expectEqual(GiveSuggestion.of(entry("ceo", suggested: "copy")), .role("shop/copy"))
        },
        // theirs: ui/src/lib/assignees.test.ts › assignment history suggestions › ignores other recipients, human actors, non-assignment events and unchanged fields
        // theirs: ui/src/lib/assignees.test.ts › prefers a newer native reassignment over a REST assignment and ignores native no-ops
        TestCase("assignees.test.ts :120, :145 who has it now is not suggested, by whichever of the ways; what the person said is not a role's") { t in
            t.expectNil(GiveSuggestion.of(entry("ceo"), current: "shop/ceo"))
            t.expectEqual(GiveSuggestion.of(entry("ceo", suggested: "ceo", [said("1", "qa")]), current: "shop/ceo"), .role("shop/qa"))
            t.expectNil(GiveSuggestion.of(entry(nil, [said("1", "qa", by: "you")])))
        },
    ]
}
