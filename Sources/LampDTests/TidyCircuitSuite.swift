import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Agents putting away the person's cards over the real `lampd` (D420, A-A14, A-A32): under the
/// person's policy, with who and why, back when it changes; a proposal of up to fifty, all of the
/// person's choice or none. Cases of Paperclip's `inbox-archive-routes.test.ts`,
/// `inbox-agent-policy-routes.test.ts` and `decisions-service.test.ts`.
enum TidyCircuitSuite {

    typealias Q = RequestCircuitSuite

    /// The director of shop is the conversation `Q.agent`; `Q.other` is a conversation of no role.
    static let teams = #"{"shop":{"mode":"org","director":"ceo","directorSession":"\#(Q.agent)","roles":["ceo","qa"]},"blog":{"mode":"flat","roles":["ed"]}}"#

    static func home(_ t: Assertions, cards: [String] = ["c1", "c2", "c3"]) -> RealLampD? {
        guard let lampd = RealLampD(t) else { return nil }
        writeTeams(lampd, teams)
        for id in cards { card(lampd, id) }
        return lampd
    }

    static func writeTeams(_ lampd: RealLampD, _ text: String) {
        let file = Q.desk(lampd).paths.teamsFile
        try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: file, contents: Data(text.utf8))
    }

    static func card(_ lampd: RealLampD, _ id: String, project: String = "shop") {
        lampd.run(["item", "new", "--project", project, "--kind", "question", "--title", "Card \(id)?", "--id", id, "--option", "y=Yes", "--option", "n=No"])
    }

    static func paths(_ lampd: RealLampD) -> LampDPaths { Q.desk(lampd).paths }
    static func tidy(_ lampd: RealLampD, _ words: [String], session: String? = Q.agent, input: String = "") -> RealLampD.Out {
        lampd.run(["item", "tidy"] + words, session: session, input: input)
    }
    static func shown(_ lampd: RealLampD) -> [String] {
        let json = (try? JSONSerialization.jsonObject(with: Data(lampd.run(["inbox", "--json"]).out.utf8))) as? [String: Any] ?? [:]
        return (((json["rows"] as? [[String: Any]]) ?? []) + ((json["more"] as? [[String: Any]]) ?? [])).compactMap { $0["id"] as? String }
    }
    static func archived(_ lampd: RealLampD) -> [String] {
        let json = (try? JSONSerialization.jsonObject(with: Data(lampd.run(["item", "done", "--view", "archived"]).out.utf8))) as? [String: Any]
        return (json?["rows"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }.sorted()
    }
    static func cards(_ ids: [(String, String)], ticked: [String: Bool] = [:]) -> String {
        #"{"cards":["# + ids.map { #"{"item":"\#($0.0)","reason":"\#($0.1)""# + (ticked[$0.0].map { #","ticked":\#($0)"# } ?? "") + "}" }.joined(separator: ",") + "]}"
    }
    /// As a run of shop's ceo, told as the executor tells its run.
    static let run = [RunScope.projectVariable: "shop", RunScope.roleVariable: "ceo", RunScope.runVariable: "t1#1"]
    static func propose(_ lampd: RealLampD, _ ids: [(String, String)], ticked: [String: Bool] = [:], session: String = Q.agent) -> RealLampD.Out {
        RealLampD.run(lampd.binary, ["item", "tidy", "propose", "--project", "shop", "--cards", "-"], home: lampd.home, session: session, input: cards(ids, ticked: ticked), extra: run)
    }
    static func choose(_ lampd: RealLampD, _ id: String, _ option: String = InboxTidy.archiveOption, leftOut: String = "") -> RealLampD.Out {
        Q.respond(lampd, id, #"{"optionId":"\#(option)","inputs":{"keep":"\#(leftOut)"}}"#)
    }
    static func away(_ lampd: RealLampD, _ id: String) -> ItemArchive? { Q.state(lampd)[id]?.archive }

    static let suite = TestSuite("lampd: agents put away the person's cards (D420)", byHand + policy + proposals)

    static let byHand: [TestCase] = [

        // theirs: server/src/__tests__/inbox-archive-routes.test.ts › inbox archive routes › archives for the responsible user with agent/run attribution and resurfaces after new activity
        // theirs: server/src/__tests__/inbox-archive-routes.test.ts › inbox archive routes › lists active archives for the signed-in person and keeps them in All tasks
        // theirs: server/src/__tests__/inbox-archive-routes.test.ts › inbox archive routes › keeps the newest archive time and matching attribution (offset: %s)
        TestCase("open as it comes: a role puts a card away with why; it leaves the Inbox, is Archived with who and why, and comes back on new activity with no name on it") { t in
            guard let lampd = home(t) else { return }
            t.expect(tidy(lampd, ["policy"], session: nil).out.contains(#""mode":"open""#), "open as it comes, as theirs")
            let out = tidy(lampd, ["archive", "--item", "c1", "--reason", "Fixed in the last run"])
            t.expect(out.code == 0, out.err)
            t.expect(!shown(lampd).contains("c1"), "\(shown(lampd))")
            t.expectEqual(archived(lampd), ["c1"])
            let put = away(lampd, "c1")
            t.expectEqual([put?.by, put?.why, put?.how], ["agent:shop/ceo", "Fixed in the last run", "open"])
            t.expect(Q.state(lampd)["c1"]?.log.contains { $0.text == "Archived by shop/ceo: Fixed in the last run" } == true, "\(Q.state(lampd)["c1"]?.log.map(\.text) ?? [])")
            let page = lampd.run(["item", "done", "--view", "archived"]).out
            t.expect(page.contains(#""archivedBy":"agent:shop\/ceo""#) || page.contains(#""archivedBy":"agent:shop/ceo""#), page)
            t.expect(page.contains(#""archivedWhy":"Fixed in the last run""#), "the person sees why")
            t.expect(Q.state(lampd)["c1"]?.isOpen == true, "put away is not decided")
            t.expect(lampd.run(["item", "archive", "--item", "c1", "--device", "mac"]).code != 0, "put away already: the first stands")
            t.expectEqual(away(lampd, "c1")?.by, "agent:shop/ceo", "with its own name")
            // New activity: its agent writes to the person.
            t.expect(lampd.run(["item", "say", "--item", "c1", "--text", "It broke again"], session: Q.agent).code == 0, "said")
            t.expect(shown(lampd).contains("c1"), "back by itself")
            t.expectNil(away(lampd, "c1"), "and no agent's name stays on it")
        },

        // theirs: server/src/__tests__/inbox-archive-routes.test.ts › inbox archive routes › returns stable typed denials for unresolved, disabled, allowlist, and low-trust actors
        // theirs: server/src/__tests__/inbox-archive-routes.test.ts › inbox archive routes › preserves board idempotency and returns the resolved user
        // theirs: server/src/__tests__/inbox-archive-routes.test.ts › inbox archive routes › honors the target user's allowlist for explicit archive and unarchive
        TestCase("typed denials: disabled, an allowlist without it, a conversation of no role in an allowlist; with it named, it goes; kept and closed cards are not an agent's") { t in
            guard let lampd = home(t, cards: ["c1", "c2", "c3", "c4"]) else { return }
            func archive(_ id: String, session: String = Q.agent) -> RealLampD.Out { tidy(lampd, ["archive", "--item", id, "--reason", "Done"], session: session) }
            t.expect(tidy(lampd, ["policy", "--mode", "disabled"], session: nil).code == 0, "the person's word")
            let off = archive("c1")
            t.expect(off.code == 1 && off.err.contains("inbox_management_disabled"), off.err)
            _ = tidy(lampd, ["policy", "--mode", "allowlist"], session: nil)
            let none = archive("c1")
            t.expect(none.code == 1 && none.err.contains("inbox_agent_not_allowed"), none.err)
            _ = tidy(lampd, ["policy", "--mode", "allowlist", "--allow", "shop/ceo"], session: nil)
            t.expect(archive("c1").code == 0, "named, it goes")
            t.expect(tidy(lampd, ["restore", "--item", "c1"], session: Q.other).err.contains("inbox_agent_not_allowed"), "nor brought back by one not named")
            t.expect(tidy(lampd, ["restore", "--item", "c1"]).code == 0 && archive("c1").code == 0, "back and away again by the one named")
            let stranger = archive("c2", session: Q.other)
            t.expect(stranger.code == 1 && stranger.err.contains("inbox_agent_not_allowed"), "a conversation of no role: \(stranger.err)")
            _ = tidy(lampd, ["policy", "--mode", "open"], session: nil)
            t.expect(archive("c2", session: Q.other).code == 0, "open: a conversation of the account too")
            t.expectEqual(away(lampd, "c2")?.by, "agent:a conversation")
            t.expect(lampd.run(["item", "keep", "--item", "c3", "--device", "mac"]).code == 0, "kept by the person")
            let kept = archive("c3")
            t.expect(kept.code == 1 && kept.err.contains("inbox_card_kept_by_person"), kept.err)
            t.expect(lampd.run(["item", "settle", "--item", "c4", "--device", "mac"]).code == 0, "closed")
            let closed = archive("c4")
            t.expect(closed.code == 1 && closed.err.contains("inbox_card_not_open"), closed.err)
            let twice = archive("c1")
            t.expect(twice.code == 1 && twice.err.contains("inbox_card_already_archived"), twice.err)
            t.expect(tidy(lampd, ["archive", "--item", "c3"]).code != 0, "with no reason, nothing")
            t.expect(tidy(lampd, ["archive", "--item", "c2", "--reason", "x"], session: nil).err.contains("is an agent's"), "the person has their own archive")
            t.expect(tidy(lampd, ["restore", "--item", "c1"]).code == 0, "an agent brings back what it may put away")
            t.expect(Q.state(lampd)["c1"]?.log.contains { $0.text == "Brought back by shop/ceo" } == true, "and is named")
        },

        // theirs: server/src/__tests__/inbox-archive-routes.test.ts › inbox archive routes › silently archives an issue for the board user who moves it to done
        // theirs: server/src/__tests__/inbox-archive-routes.test.ts › inbox archive routes › does not archive a responsible user's inbox when an agent moves an issue to done
        TestCase("done on the person's word leaves their Inbox as theirs; done by an agent stays in their sight, Without you, and nothing is archived for them") { t in
            guard let lampd = home(t, cards: ["w1"]) else { return }
            lampd.run(["item", "new", "--project", "shop", "--kind", "question", "--title", "Ship it?", "--id", "w2", "--session", Q.agent, "--option", "y=Yes"])
            t.expect(lampd.run(["item", "settle", "--item", "w1", "--device", "mac"]).code == 0, "the person completes it")
            t.expect(lampd.run(["item", "say", "--item", "w2", "--text", "Ship it when it is ready", "--device", "mac"]).code == 0, "the person writes to it")
            let resolved = lampd.run(["item", "resolve", "--item", "w2", "--result", "Shipped"], session: Q.agent)
            t.expect(resolved.code == 0, "its agent completes it: \(resolved.err)")
            let state = Q.state(lampd)
            t.expect(state["w1"]?.isOpen == false && state["w2"]?.isOpen == false, "both done")
            func done(_ by: String) -> [String] {
                let json = (try? JSONSerialization.jsonObject(with: Data(lampd.run(["item", "done", "--by", by]).out.utf8))) as? [String: Any]
                return (json?["rows"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            }
            t.expectEqual(done("you"), ["w1"], "the person's own")
            t.expectEqual(done("others"), ["w2"], "the agent's stays where the person sees what was done without them")
            t.expectNil(state["w2"]?.archive, "nothing archived for the person")
            t.expectEqual(archived(lampd), [])
        },
    ]

    static let policy: [TestCase] = [

        // theirs: server/src/__tests__/inbox-agent-policy-routes.test.ts › inbox agent policy routes › returns the open default and lets users update their own policy
        // theirs: server/src/__tests__/inbox-agent-policy-routes.test.ts › inbox agent policy routes › rejects allowlist agents from another company
        TestCase("the policy is the person's: an agent that sets it is refused and nothing changes; a role that is no role here is refused; the Mac's line is kept, and refused from an agent") { t in
            guard let lampd = home(t) else { return }
            let agent = tidy(lampd, ["policy", "--mode", "disabled"])
            t.expect(agent.code == 1 && agent.err.contains("only the person may say whether agents may put their cards away"), agent.err)
            t.expectEqual(TidyDesk(paths: paths(lampd)).policy(), .standard, "nothing was changed")
            let odd = tidy(lampd, ["policy", "--mode", "allowlist", "--allow", "shop/ghost"], session: nil)
            t.expect(odd.code == 1 && odd.err.contains("inbox_agent_policy_invalid_agents"), odd.err)
            t.expectEqual(TidyDesk(paths: paths(lampd)).policy(), .standard)
            // theirs: › rejects agent IDs outside allowlist mode
            t.expect(tidy(lampd, ["policy", "--mode", "disabled", "--allow", "shop/ceo"], session: nil).code == 0, "kept")
            t.expectEqual(TidyDesk(paths: paths(lampd)).policy(), InboxTidy.Policy(mode: .disabled), "no names outside an allowlist")
            // The Mac's line: the person's, by the Mac's own road.
            let line = MacNodeLink.encode(MacToNode(tidy: InboxTidy.Policy(mode: .allowlist, allowed: ["shop/qa"]), at: Date())) ?? ""
            let client = MacLinkClient(paths: paths(lampd)) { _ in true }
            client.caller = { .agent("run by claude") }
            client.take(line)
            t.expectEqual(TidyDesk(paths: paths(lampd)).policy().mode, .disabled, "an agent's Mac link sets nothing")
            client.caller = { .person }
            client.take(line)
            t.expectEqual(TidyDesk(paths: paths(lampd)).policy(), InboxTidy.Policy(mode: .allowlist, allowed: ["shop/qa"]))
            let payload = ItemReach.payload(paths: paths(lampd), state: Q.state(lampd), now: Date(), heartbeat: nil)
            t.expectEqual(payload.tidy, InboxTidy.Policy(mode: .allowlist, allowed: ["shop/qa"]), "the Mac reads it back")
            t.expectEqual(payload.tidyRoles, ["blog/ed", "shop/ceo", "shop/qa"])
        },

        TestCase("a run puts away its own project's cards only, and proposes for its own project only") { t in
            guard let lampd = home(t) else { return }
            card(lampd, "b1", project: "blog")
            let desk = TidyDesk(paths: paths(lampd)), run = RunScope(project: "shop", role: "qa", run: "t1#1")
            t.expectEqual(try? desk.archive("b1", why: "x", agent: .role("shop/qa"), scope: run, now: Date()), .refused(InboxTidy.Denial.another.line))
            t.expectEqual(try? desk.archive("c1", why: "x", agent: .role("shop/qa"), scope: run, now: Date()), .done("c1 put away: it comes back when it changes, and the person sees who put it away and why"))
            t.expectEqual(away(lampd, "c1")?.run, "t1#1", "the run is named")
            t.expect(run.refusal(["item", "tidy", "archive", "--item", "b1", "--reason", "x"], state: { Q.state(lampd) }, product: { _ in nil }) != nil, "the scope says so first")
            t.expectNil(run.refusal(["item", "tidy", "archive", "--item", "c2", "--reason", "x"], state: { Q.state(lampd) }, product: { _ in nil }))
            t.expect(run.refusal(["item", "tidy", "propose", "--project", "blog", "--cards", "-"], state: { Q.state(lampd) }, product: { _ in nil }) != nil, "another project")
            t.expect(AgentCommands.allowed.contains("Bash(lampd item tidy:*)"), "a run may call it without asking: the policy decides")
        },
    ]

    static let proposals: [TestCase] = [

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › binds bulk archive acceptance to the exact signed, versioned manifest
        TestCase("a proposal: one card that pins each; accepted, exactly the ticked set goes, each saying whose proposal and why; the rest stays") { t in
            guard let lampd = home(t, cards: ["c1", "c2", "c3", "c4"]) else { return }
            let out = propose(lampd, [("c1", "Its task is closed"), ("c2", "Nothing for 60 days"), ("c3", "Fixed")])
            t.expect(out.code == 0, out.err)
            let id = out.out.split(separator: "\n").first.map(String.init) ?? ""
            let shots = ItemSnapshot.read(DecisionCircuitSuite.row(lampd, id)?.snapshots ?? .null)
            t.expectEqual(Set(shots.keys), ["c1", "c2", "c3"])
            t.expect(shots.values.allSatisfy { $0.print != nil && $0.activity != nil }, "each pinned")
            t.expectEqual(DecisionCircuitSuite.row(lampd, id)?.role, "ceo")
            let chosen = choose(lampd, id, leftOut: "c2")
            t.expect(chosen.code == 0, chosen.err)
            t.expectEqual(archived(lampd), ["c1", "c3"])
            t.expectNil(away(lampd, "c2"), "left out by the person")
            t.expectNil(away(lampd, "c4"), "never proposed")
            t.expectEqual([away(lampd, "c1")?.by, away(lampd, "c1")?.how, away(lampd, "c1")?.why], ["iphone", "proposal shop/ceo", "Its task is closed"])
            t.expectEqual(Q.result(lampd, id)["execution"] as? String, "succeeded")
            t.expect(Q.state(lampd)["c1"]?.log.contains { $0.text == "Archived by iphone on shop/ceo's proposal: Its task is closed" } == true,
                     "\(Q.state(lampd)["c1"]?.log.map(\.text) ?? [])")
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › delivers a recovered archive failure without inherited pending metadata: %s
        TestCase("one card moved before the choice: the card says so, nothing is put away, archive_proposal_stale names it, and its agent is told") { t in
            guard let lampd = home(t) else { return }
            let id = propose(lampd, [("c1", "Old"), ("c2", "Old")]).out.split(separator: "\n").first.map(String.init) ?? ""
            t.expect(lampd.run(["item", "say", "--item", "c2", "--text", "Something new"], session: Q.agent).code == 0, "it moves")
            t.expectEqual((try? DecisionDesk(paths: paths(lampd), environment: [:]).changed())?[id], ["c2"], "the card can say it before the press")
            _ = choose(lampd, id)
            t.expectEqual(archived(lampd), [], "nothing")
            let run = DecisionCircuitSuite.runs(lampd, id).first
            t.expectEqual(run?.error, "archive_proposal_stale")
            t.expect(Q.result(lampd, id)["execution"] as? String == "failed", "\(Q.result(lampd, id))")
            let told = Q.state(lampd)[id].flatMap { AnswerCourier.message($0) } ?? ""
            t.expect(told.contains("archive_proposal_stale") && told.contains("c2"), told)
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › serializes concurrent archive completion before reporting its outcome
        TestCase("chosen from two devices at once: one choice, each card put away once, the others told it was said already") { t in
            guard let lampd = home(t) else { return }
            let id = propose(lampd, [("c1", "Old"), ("c2", "Old")]).out.split(separator: "\n").first.map(String.init) ?? ""
            let said = Q.Said()
            DispatchQueue.concurrentPerform(iterations: 4) { _ in let out = choose(lampd, id); said.add("\(out.code) \(out.out)\(out.err)") }
            t.expectEqual(said.all.filter { !$0.contains("said already") && !$0.contains("answered already") }.count, 1, "the same answer again is said already: \(said.all)")
            t.expectEqual(archived(lampd), ["c1", "c2"])
            let tidied = RegistroStore(paths: paths(lampd)).load().events.filter { if case .tidied = $0.change { return true }; return false }
            t.expectEqual(tidied.count, 2, "each once")
            t.expectEqual(DecisionCircuitSuite.runs(lampd, id).count, 1, "one effect, done once")
        },

        TestCase("limits: none, more than fifty, another project's card, a closed one; the person may leave out only cards that were proposed") { t in
            guard let lampd = home(t, cards: ["c1", "c2"]) else { return }
            card(lampd, "b1", project: "blog")
            let empty = propose(lampd, [])
            t.expect(empty.code == 1 && empty.err.contains("archive_proposal_empty"), empty.err)
            let many = propose(lampd, (0...50).map { ("x\($0)", "Old") })
            t.expect(many.code == 1 && many.err.contains("archive_proposal_too_large"), many.err)
            let blog = propose(lampd, [("b1", "Old")])
            t.expect(blog.code == 1 && blog.err.contains("inbox_card_of_another_project"), blog.err)
            _ = lampd.run(["item", "settle", "--item", "c2", "--device", "mac"])
            let closed = propose(lampd, [("c2", "Old")])
            t.expect(closed.code == 1 && closed.err.contains("inbox_card_not_open"), closed.err)
            let id = propose(lampd, [("c1", "Old")]).out.split(separator: "\n").first.map(String.init) ?? ""
            _ = choose(lampd, id, leftOut: "c9")
            t.expectEqual(DecisionCircuitSuite.runs(lampd, id).first?.error, "archive_selection_not_offered")
            t.expectEqual(archived(lampd), [], "nothing")
        },

        // theirs: .agents/skills/garden-inbox/scripts/garden-inbox.test.mjs › unselected candidates start unchecked and are labelled as previously declined
        TestCase("left out before, it starts left out; «None of them» leaves every card out of the next one") { t in
            guard let lampd = home(t, cards: ["c1", "c2", "c3"]) else { return }
            let first = propose(lampd, [("c1", "Old"), ("c2", "Old")]).out.split(separator: "\n").first.map(String.init) ?? ""
            _ = choose(lampd, first, leftOut: "c2")
            t.expectEqual(archived(lampd), ["c1"])
            let second = propose(lampd, [("c2", "Old"), ("c3", "Old")])
            t.expect(second.out.contains("1 starting left out"), second.out)
            let id = second.out.split(separator: "\n").first.map(String.init) ?? ""
            _ = choose(lampd, id, InboxTidy.keepOption)
            t.expectEqual(TidyDesk(paths: paths(lampd)).declined(project: "shop"), ["c2", "c3"])
            t.expectEqual(archived(lampd), ["c1"], "none of them")
        },

        // Ours (A-A14): theirs reads the proposer's authority again in archiveReviewedManifest (archive_proposal_authority_changed) and has no case of it.
        TestCase("authority read again at the press: its proposer is no role any more, and nothing is put away") { t in
            guard let lampd = home(t) else { return }
            let id = propose(lampd, [("c1", "Old")]).out.split(separator: "\n").first.map(String.init) ?? ""
            writeTeams(lampd, #"{"shop":{"mode":"org","director":"qa","roles":["qa"]}}"#)
            _ = choose(lampd, id)
            t.expectEqual(DecisionCircuitSuite.runs(lampd, id).first?.error, "deny_decision_intersection")
            t.expectEqual(archived(lampd), [])
        },

        // theirs: .agents/skills/garden-inbox/scripts/garden-inbox.test.mjs › classifies each archive and keep condition into one bucket
        TestCase("the scan: its task closed is A, quiet for sixty days is B, quiet with work waiting on it is C, kept or recent is D") { t in
            guard let lampd = home(t, cards: ["closed", "quiet", "held", "kept"]) else { return }
            let spec = { (id: String) in TaskSpec(id: id, adapter: .claude, folder: "/work/shop", instructions: "Build it.") }
            let tasks = [TaskRecord(id: "t1", spec: spec("t1"), origin: .person, status: .done, waitingOn: ["closed"], at: Date()),
                         TaskRecord(id: "t2", spec: spec("t2"), origin: .person, status: .deferred, waitingOn: ["held"], at: Date())]
            t.expect((try? TaskLedger(paths: paths(lampd)).write(tasks: tasks, runs: [])) != nil, "written")
            _ = lampd.run(["item", "keep", "--item", "kept", "--device", "mac"])
            let later = Date().addingTimeInterval(70 * 86_400)
            let scan = Dictionary(uniqueKeysWithValues: TidyDesk(paths: paths(lampd)).candidates(project: "shop", staleDays: 60, now: later).map { ($0.item, $0) })
            t.expectEqual(scan.mapValues(\.bucket.rawValue), ["closed": "A", "quiet": "B", "held": "C", "kept": "D"])
            t.expectEqual(scan.filter { $0.value.ticked }.keys.sorted(), ["closed", "quiet"], "C and D never start ticked")
            let now = TidyDesk(paths: paths(lampd)).candidates(project: "shop", staleDays: 60, now: Date())
            t.expectEqual(now.first { $0.item == "quiet" }?.reason.code, "recent_activity")
            let printed = tidy(lampd, ["candidates", "--project", "shop"])
            t.expect(printed.code == 0 && printed.out.contains(#""task_closed""#), printed.out + printed.err)
        },
    ]
}
