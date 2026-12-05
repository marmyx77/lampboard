import LampBoardCore
import Foundation
import TestKit

/// The Registro (ADR-69): the rules that keep the Inbox quiet without a cap,
/// each one a hole the review of 27/11 found in the plan (B1–B5, I1–I5).
enum RegistroSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    static func item(_ id: String, _ kind: ItemKind, project: String = "exit", role: String? = nil,
                     chain: [String] = ["s1"], via: String = "ask_person", identity: String? = nil,
                     idem: String? = nil, deadline: Date? = nil, act: FrozenAct? = nil, seq: Int? = nil,
                     options: [ItemOption] = [], every: TimeInterval? = nil, author: String = "agent",
                     created: Date = t0, gesture: Bool = false, verified: Bool = false) -> RegistroItem {
        RegistroItem(id: id, kind: kind, title: id, owner: ItemOwner(project: project, role: role, chain: chain),
                     account: "personal", author: author, source: ItemSource(text: id, via: via), createdAt: created,
                     identityKey: identity, idempotencyKey: idem, options: options, deadline: deadline, act: act,
                     seq: seq, probeEvery: every, gesture: gesture, verified: verified)
    }

    static func ev(_ minutes: Double, _ change: RegistroEvent.Change) -> RegistroEvent { RegistroEvent(at: at(minutes), change) }

    static func inbox(_ events: [RegistroEvent], now: Double, beat: Double? = nil, down: Set<String> = []) -> RegistroInbox {
        RegistroInbox(state: RegistroState(events: events),
                      context: .init(now: at(now), heartbeat: at(beat ?? now), directorsDown: down))
    }

    static let reversible = FrozenAct(parts: [ActPart(type: .setting, summary: "Keep the cap at 60 $")],
                                      preconditions: [ActPrecondition(id: "cap", summary: "the cap is still 60 $")])

    static func situation(now: Double, seq: Int? = nil, holds: Bool = true, enabled: Set<String> = ["exit"],
                          brake: Bool = true, stopped: Bool = false) -> RegistroDeadline.Situation {
        RegistroDeadline.Situation(now: at(now), enabledProjects: enabled, brakeReady: brake, stopped: stopped,
                                   seqNow: seq, precondition: { _ in holds })
    }

    static let suite = TestSuite("Registro", [

        // MARK: B1 — the frozen act and its class

        TestCase("B1: a bundle takes its worst part; removing a worktree makes it destructive") { t in
            let bundle = FrozenAct(parts: [
                ActPart(type: .revokeAccess, summary: "Revoke the colleagues' access to staging"),
                ActPart(type: .timer, summary: "Stop the timer", command: "systemctl --user stop sync.timer"),
                ActPart(type: .delete, summary: "Remove two worktrees", command: "git worktree remove --force wt-a"),
            ])
            t.expectEqual(bundle.actClass, .destructive)
            let (keep, rest) = bundle.split()
            t.expectEqual(keep?.parts.count, 2)
            t.expectEqual(keep?.actClass, .reversible)
            t.expectEqual(rest?.actClass, .destructive)
        },

        TestCase("B1: the class is the rule's, not the agent's label: a «setting» that deletes is destructive") { t in
            t.expectEqual(ActPart(type: .setting, summary: "tidy", command: "rm -rf build").actClass, .destructive)
            t.expectEqual(ActPart(type: .setting, summary: "tidy", command: "make clean").actClass, .unknown)
            t.expectEqual(ActPart(type: .timer, summary: "pause", command: "systemctl --user stop x.timer").actClass, .reversible)
            t.expectEqual(ActPart(type: .other, summary: "?").actClass, .unknown)
            t.expectEqual(ActPart(type: .localCommit, summary: "push", command: "git push origin main").actClass, .outward)
            t.expectEqual(ActPart(type: .crossAccount, summary: "copy to my artifact").actClass, .crossAccount)
            t.expect(ActClass.crossAccount.onlyYou && ActClass.outward.onlyYou && !ActClass.destructive.onlyYou, "ActClass.crossAccount.onlyYou && ActClass.outward.onlyYou && !ActClass.destructi")
        },

        TestCase("B1: the hash binds parts and preconditions; any change is another act") { t in
            let a = reversible
            var b = reversible
            b.preconditions = []
            t.expectEqual(a.hash.count, 64)
            t.expect(a.hash != b.hash, "a.hash != b.hash")
            t.expectEqual(a.hash, reversible.hash)
        },

        // MARK: Deadlines

        TestCase("Deadline: a reversible act runs only after it was seen, where switched on, with the checks") { t in
            let q = item("vercel", .question, deadline: at(60), act: reversible, seq: 4,
                         options: [ItemOption(id: "keep", label: "Keep 60 $", recommended: true)])
            var events = [ev(0, .created(q))]
            var state = RegistroState(events: events)
            // Never seen: the deadline has not fallen, whatever the clock says.
            t.expectNil(RegistroDeadline.decide(state["vercel"]!, situation(now: 120, seq: 4)))
            events.append(ev(0, .seen(item: "vercel", device: "mac")))
            state = RegistroState(events: events)
            t.expectNil(RegistroDeadline.decide(state["vercel"]!, situation(now: 59, seq: 4)))
            t.expectEqual(RegistroDeadline.decide(state["vercel"]!, situation(now: 61, seq: 4)), .executed)
            t.expectEqual(RegistroDeadline.decide(state["vercel"]!, situation(now: 61, seq: 5)), .toCheck)
            t.expectEqual(RegistroDeadline.decide(state["vercel"]!, situation(now: 61, seq: 4, holds: false)), .toCheck)
            t.expectEqual(RegistroDeadline.decide(state["vercel"]!, situation(now: 61, seq: 4, enabled: [])), .held)
            t.expectEqual(RegistroDeadline.decide(state["vercel"]!, situation(now: 61, seq: 4, brake: false)), .held)
            t.expectNil(RegistroDeadline.decide(state["vercel"]!, situation(now: 61, seq: 4, stopped: true)))
        },

        TestCase("Deadline: seen late, it falls the same span after the seeing") { t in
            let q = item("q", .question, deadline: at(30), act: reversible,
                         options: [ItemOption(id: "a", label: "A", recommended: true)])
            let state = RegistroState(events: [ev(0, .created(q)), ev(100, .seen(item: "q", device: "phone"))])
            t.expectEqual(RegistroDeadline.due(state["q"]!), at(130))
        },

        TestCase("Deadline: a destructive or outward act is held, never run") { t in
            let push = FrozenAct(parts: [ActPart(type: .pushShared, summary: "Post the clip")])
            let q = item("post", .question, deadline: at(10), act: push,
                         options: [ItemOption(id: "post", label: "Post tonight", recommended: true)])
            let state = RegistroState(events: [ev(0, .created(q)), ev(1, .seen(item: "post", device: "mac"))])
            t.expectEqual(RegistroDeadline.decide(state["post"]!, situation(now: 20)), .held)
            // Destructive and not a step of the person's: only the rule's class holds it.
            let wipe = FrozenAct(parts: [ActPart(type: .delete, summary: "Remove the old worktrees", command: "git worktree remove wt-a")],
                                 preconditions: [ActPrecondition(id: "c", summary: "clean", check: "true")])
            let d = item("wipe", .question, deadline: at(10), act: wipe, options: [ItemOption(id: "go", label: "Remove", recommended: true)])
            let wiping = RegistroState(events: [ev(0, .created(d)), ev(1, .seen(item: "wipe", device: "mac"))])
            t.expectEqual(RegistroDeadline.decide(wiping["wipe"]!, situation(now: 20)), .held, "destructive")
        },

        TestCase("Deadline: after STOP the passed ones come back together with a new deadline, none runs") { t in
            let q = item("q", .question, deadline: at(30), act: reversible)
            let state = RegistroState(events: [ev(0, .created(q))])
            let back = RegistroDeadline.afterStop(state, resumedAt: at(50))
            t.expectEqual(back["q"], at(110))
        },

        // MARK: B3 — a free message closes nothing

        TestCase("B3: a message in the conversation touches no declared question, and no act runs by itself after it") { t in
            let q = item("vercel", .question, deadline: at(60))
            let state = RegistroState(events: [ev(0, .created(q)), ev(5, .freeMessage(session: "s1"))])
            t.expect(state["vercel"]!.isOpen, "state['vercel']!.isOpen")
            t.expectEqual(inbox([ev(0, .created(q)), ev(5, .freeMessage(session: "s1"))], now: 6).rows.first?.facts?.thread, nil, "said nowhere")
            t.expectEqual(state["vercel"]!.messageAt, at(5), "kept, for the deadline's act")
            let answered = RegistroState(events: [ev(0, .created(q)),
                ev(6, .answered(item: "vercel", option: "keep", text: nil, seq: 4, device: "mac"))])
            t.expectEqual(answered["vercel"]!.closed?.reason, .answered)
        },

        // MARK: B4 — can't tell

        TestCase("B4: a probe that errs, or does not run, is Can't tell, shown in Broken; the beat says it") { t in
            let p = item("feed", .problem, identity: "feed", every: 600)
            let erred = inbox([ev(0, .created(p)), ev(20, .probe(identityKey: "feed", ok: nil))], now: 21)
            t.expectEqual(erred.section(.broken).first?.phase, .cantTell)
            let silent = inbox([ev(0, .created(p)), ev(5, .probe(identityKey: "feed", ok: false))], now: 40)
            t.expectEqual(silent.section(.broken).first?.phase, .cantTell)
            t.expect(inbox([], now: 30, beat: 10).cantCheck, "inbox([], now: 30, beat: 10).cantCheck")
            t.expect(!inbox([], now: 30, beat: 25).cantCheck, "!inbox([], now: 30, beat: 25).cantCheck")
        },

        // MARK: B5 — owners survive their sessions

        TestCase("B5: /clear relinks the items; an ended owner hands them on, they stay open") { t in
            let q = item("q", .question)
            let state = RegistroState(events: [ev(0, .created(q)), ev(1, .relinked(from: "s1", to: "s2")),
                                               ev(2, .freeMessage(session: "s2")),
                                               ev(3, .ownerGone(owner: "exit#s1", to: "you"))])
            t.expectEqual(state["q"]!.item.owner.chain, ["s1", "s2"])
            t.expectEqual(state["q"]!.messageAt, at(2), "the relinked conversation's message")
            t.expectEqual(state["q"]!.ownerGoneTo, "you")
            t.expect(state["q"]!.isOpen, "state['q']!.isOpen")
        },

        // MARK: problems as states

        TestCase("A failure that comes back inside the grace never shows and leaves no trace") { t in
            let p = item("feed", .problem, identity: "feed", every: 300)
            let events = [ev(0, .created(p)), ev(5, .probe(identityKey: "feed", ok: false)), ev(10, .probe(identityKey: "feed", ok: true))]
            let box = inbox(events, now: 11)
            t.expect(box.rows.isEmpty, "box.rows.isEmpty")
        },

        TestCase("Broken after the grace, Back on a pass, History after two passes; a relapse reopens the same item") { t in
            let p = item("feed", .problem, identity: "feed", every: 300)
            var events = [ev(0, .created(p)), ev(5, .probe(identityKey: "feed", ok: false)), ev(16, .probe(identityKey: "feed", ok: false))]
            t.expectEqual(inbox(events, now: 17).section(.broken).first?.phase, .broken)
            events.append(ev(20, .probe(identityKey: "feed", ok: true)))
            t.expectEqual(inbox(events, now: 21).section(.broken).first?.phase, .back)
            t.expectEqual(inbox(events, now: 21).brokenCount, 0)
            events.append(ev(25, .probe(identityKey: "feed", ok: true)))
            let closed = RegistroState(events: events)
            t.expectEqual(closed["feed"]!.closed?.reason, .recovered)
            t.expectEqual(inbox(events, now: 26).section(.history).count, 1)
            events.append(ev(600, .probe(identityKey: "feed", ok: false)))
            let reopened = RegistroState(events: events)
            t.expect(reopened["feed"]!.isOpen, "reopened['feed']!.isOpen")
            t.expectEqual(reopened["feed"]!.count, 2)
            t.expectEqual(reopened.all.count, 1)
        },

        // Red 7, the coordinator's decision: the box on 193e76cd had the card in the Registro after 10 s and
        // not in the Inbox after 15 minutes. Clearing a role's error is the person's act (role clear).
        // theirs: server/src/services/heartbeat (agent_error_alert, on the board at once) at dadbc495
        TestCase("Red 7: a role's error card is the person's at once, the director's window or not, as a liveness finding is; any other problem keeps the window") { t in
            func box(_ events: [RegistroEvent], now: Double) -> RegistroInbox {
                var context = RegistroInbox.Context(now: at(now), heartbeat: at(now))
                context.directors = ["exit/director"]
                return RegistroInbox(state: RegistroState(events: events), context: context)
            }
            let director = item("role-error-exit-director-1", .problem, role: "director", identity: "attention:role-error:exit/director")
            let worker = item("role-error-exit-analyst-1", .problem, role: "analyst", identity: "attention:role-error:exit/analyst")
            let other = item("feed", .problem, role: "director", identity: "feed", every: 300)
            let events = [ev(0, .created(director)), ev(0, .created(worker)), ev(0, .created(other)), ev(1, .probe(identityKey: "feed", ok: false, confirmed: true))]
            let soon = box(events, now: 2)
            t.expectEqual(Set(soon.section(.broken).map(\.id)), ["role-error-exit-director-1", "role-error-exit-analyst-1"], "\(soon.rows.map { "\($0.id) \($0.section)" })")
            t.expect(!soon.rows.contains { $0.id == "feed" }, "the director's other problem keeps its window")
        },

        TestCase("G6: in the Org chart, a problem meant for the director goes to its digest and reaches the person only when it stays broken past the director's window; with no director woken, at once") { t in
            func box(_ events: [RegistroEvent], now: Double, directors: Set<String> = ["exit/director"]) -> RegistroInbox {
                var context = RegistroInbox.Context(now: at(now), heartbeat: at(now))
                context.directors = directors
                return RegistroInbox(state: RegistroState(events: events), context: context)
            }
            var suggested = item("site", .problem, identity: "site", every: 300)
            suggested.suggested = "exit/director"
            let own = item("feed", .problem, role: "director", identity: "feed", every: 300)
            var analyst = item("crawl", .problem, identity: "crawl", every: 300)
            analyst.suggested = "exit/analyst"
            let events = [ev(0, .created(suggested)), ev(0, .created(own)), ev(0, .created(analyst)),
                          ev(1, .probe(identityKey: "site", ok: false, confirmed: true)), ev(1, .probe(identityKey: "feed", ok: false)),
                          ev(1, .probe(identityKey: "crawl", ok: false, confirmed: true)), ev(17, .probe(identityKey: "feed", ok: false))]
            let early = box(events, now: 20)
            t.expectEqual(early.section(.broken).map(\.id), ["crawl"], "the director's two are its own; the analyst's is the person's")
            t.expectEqual(early.headline, "1 broken")
            let digest = RegistroDigest.make(RegistroState(events: events), project: "exit", since: nil, now: at(20), director: "director")
            t.expect(digest.lines.contains { $0.contains("Broken: site") } && digest.lines.contains { $0.contains("Broken: feed") }, "\(digest.lines)")
            // Confirmed at 1: past the window at 31. Broken after the grace at 16: past it at 46.
            t.expectEqual(Set(box(events, now: 32).section(.broken).map(\.id)), ["crawl", "site"])
            t.expectEqual(Set(box(events, now: 47).section(.broken).map(\.id)), ["crawl", "site", "feed"])
            t.expectEqual(Set(box(events, now: 20, directors: []).section(.broken).map(\.id)), ["crawl", "site", "feed"], "no director woken: the person's at once")
            // Mended inside the window: never the person's, not even in History.
            let mended = events + [ev(10, .probe(identityKey: "site", ok: true)), ev(11, .probe(identityKey: "site", ok: true))]
            t.expectEqual(RegistroState(events: mended)["site"]?.closed?.reason, .recovered)
            t.expect(!box(mended, now: 50).rows.contains { $0.id == "site" }, "\(box(mended, now: 50).rows.map(\.id))")
            // Mended after the window: it reached the person, and its end is History.
            let late = events + [ev(40, .probe(identityKey: "site", ok: true)), ev(41, .probe(identityKey: "site", ok: true))]
            t.expectEqual(box(late, now: 50).section(.history).map(\.id), ["site"])
        },

        TestCase("I2: short drops that add up to more than 20% of two hours are Broken") { t in
            let p = item("meta", .problem, identity: "meta", every: 60)
            var events = [ev(0, .created(p))]
            var m = 0.0
            for _ in 0..<4 {
                events.append(ev(m + 1, .probe(identityKey: "meta", ok: false)))
                events.append(ev(m + 14, .probe(identityKey: "meta", ok: true)))
                m += 15
            }
            events.append(ev(m + 1, .probe(identityKey: "meta", ok: false)))
            t.expectEqual(inbox(events, now: m + 2).section(.broken).first?.phase, .broken)
        },

        TestCase("I3: a chronic problem does not fade: still red after three days") { t in
            let p = item("exit", .problem, identity: "exit", every: 6 * 3600)
            let events = [ev(0, .created(p)), ev(4000, .probe(identityKey: "exit", ok: false))]
            let row = inbox(events, now: 4100).section(.broken).first
            t.expectEqual(row?.phase, .broken)
            t.expectEqual(row?.mark, .red)
        },

        // MARK: dedupe, idempotency

        TestCase("The same request three times is one item with a counter; the same write twice is one write") { t in
            let a = item("a", .question, identity: "vercel-cap", idem: "w1")
            let b = item("b", .question, identity: "vercel-cap", idem: "w2")
            let c = item("c", .question, identity: "vercel-cap", idem: "w2")
            let state = RegistroState(events: [ev(0, .created(a)), ev(1, .created(b)), ev(2, .created(c))])
            t.expectEqual(state.all.count, 1)
            t.expectEqual(state["a"]!.count, 2)
        },

        // MARK: I4, I5 — what counts and when it shows

        TestCase("I4: a broken item with a deadline counts in Needs you") { t in
            let p = item("exit", .problem, identity: "exit", deadline: at(200), every: 600)
            let q = item("q", .question)
            let box = inbox([ev(0, .created(p)), ev(0, .created(q)), ev(20, .probe(identityKey: "exit", ok: false))], now: 21)
            t.expectEqual(box.needsYouCount, 2)
            t.expectEqual(box.headline, "2 need you · 1 broken")
        },

        TestCase("I5: a question the net found shows only after the agent had thirty minutes to ask properly") { t in
            let q = item("net", .question, via: "net")
            t.expect(inbox([ev(0, .created(q))], now: 20).rows.isEmpty, "inbox([ev(0, .created(q))], now: 20).rows.isEmpty")
            t.expectEqual(inbox([ev(0, .created(q))], now: 31).needsYouCount, 1)
            t.expect(inbox([ev(0, .created(q)), ev(10, .withdrawn(item: "net", by: "agent"))], now: 31).section(.needsYou).isEmpty, "inbox([ev(0, .created(q)), ev(10, .withdrawn(item: 'net', by: 'agent'))], now: 3")
        },

        TestCase("A role proposal unanswered for seven days becomes «Not now»") { t in
            let r = item("hire", .roleProposal)
            let state = RegistroState(events: [ev(0, .created(r))])
            t.expect(RegistroSweep.due(state, now: at(60)).isEmpty, "RegistroSweep.due(state, now: at(60)).isEmpty")
            let due = RegistroSweep.due(state, now: at(7 * 24 * 60))
            t.expectEqual(due.count, 1)
        },

        TestCase("Snoozed until a date: gone until then, back by itself") { t in
            let q = item("q", .question)
            let events = [ev(0, .created(q)), ev(1, .snoozed(item: "q", until: at(100)))]
            t.expect(inbox(events, now: 50).rows.isEmpty, "inbox(events, now: 50).rows.isEmpty")
            t.expectEqual(inbox(events, now: 101).needsYouCount, 1)
        },

        TestCase("Several machines' Inboxes make one: ids by machine, counts added, the oldest beat") { t in
            let a = RegistroInboxJSON.payload(inbox([ev(0, .created(item("q", .question, deadline: at(90))))], now: 1, beat: 1))
            let b = RegistroInboxJSON.payload(inbox([ev(0, .created(item("r", .question, deadline: at(30))))], now: 1, beat: -20))
            guard let merged = RegistroInboxJSON.merge(["node": a, "mac": b]) else { return t.fail("nothing merged") }
            t.expectEqual(merged.rows.map(\.id), ["mac/r", "node/q"], "by deadline, each with its machine")
            t.expectEqual(merged.needsYou, 2)
            t.expectEqual(merged.headline, "2 need you")
            t.expect(merged.cantCheck, "one machine's old beat makes the page say it can't check")
            t.expectNil(RegistroInboxJSON.merge([:]))
        },

        TestCase("A link that has not spoken since launch, or went quiet a moment ago, is connecting: only a minute of quiet says it can't check") { t in
            // Mac round, 04/12 (item 45): for under a minute after launch the Inbox said «lampd has not answered since 19:25».
            let launch = t0
            var link = LinkHearing(startedAt: launch)
            t.expectEqual(link.state(now: launch.addingTimeInterval(5)), .connecting, "launched, nothing heard yet")
            link.heard(true, at: launch.addingTimeInterval(8))
            t.expectEqual(link.state(now: launch.addingTimeInterval(9)), .heard)
            // The tunnel moves to its port: a few seconds of quiet.
            link.heard(false, at: launch.addingTimeInterval(20))
            t.expectEqual(link.state(now: launch.addingTimeInterval(21)), .heard, "a late reply is no lost link (items 80, 99)")
            t.expectEqual(link.state(now: launch.addingTimeInterval(20 + LinkHearing.blip + 1)), .connecting, "a moment of quiet is no «can't check»")
            link.heard(false, at: launch.addingTimeInterval(40))
            t.expectEqual(link.silentAt, launch.addingTimeInterval(80), "quiet since it first went quiet")
            t.expectEqual(link.state(now: launch.addingTimeInterval(79)), .connecting)
            t.expectEqual(link.state(now: launch.addingTimeInterval(81)), .silent, "past the minute: it can't check, and says since when")
            link.heard(true, at: launch.addingTimeInterval(90))
            t.expectEqual(link.state(now: launch.addingTimeInterval(91)), .heard)
            t.expectNil(link.silentAt)
            t.expectEqual(LinkHearing(startedAt: launch).state(now: launch.addingTimeInterval(LinkHearing.grace)), .silent, "never heard at all: silent after the minute")
        },

        TestCase("The Inbox travels on the Mac's link: an old Mac's line without it still reads") { t in
            let payload = RegistroInboxJSON.payload(inbox([ev(0, .created(item("q", .question)))], now: 1))
            let line = MacNodeLink.encode(NodeToMac(inbox: payload, at: t0)) ?? ""
            t.expectEqual(MacNodeLink.decode(NodeToMac.self, line)?.inbox, payload, "round trip")
            let old = #"{"serving":true,"journal":"j","seq":3,"at":"2027-01-15T08:00:00Z"}"#
            t.expectNil(MacNodeLink.decode(NodeToMac.self, old)?.inbox, "absent, not an error")
            t.expectEqual(MacNodeLink.decode(NodeToMac.self, old)?.serving, true)
        },

        TestCase("Review 28/11: a problem is not closed by a word; an answer to an older version does not go") { t in
            let p = item("feed", .problem, identity: "feed", every: 300)
            let words: [RegistroEvent.Change] = [.resolved(item: "feed", by: "agent"), .withdrawn(item: "feed", by: "agent"),
                                                 .closed(item: "feed", reason: .done, by: "agent"),
                                                 .answered(item: "feed", option: "ok", text: nil, seq: nil, device: "mac")]
            for word in words {
                t.expect(RegistroState(events: [ev(0, .created(p)), ev(1, word)])["feed"]!.isOpen, "\(word)")
            }
            let q = item("q", .question, seq: 9)
            let stale = RegistroState(events: [ev(0, .created(q)), ev(1, .answered(item: "q", option: "a", text: nil, seq: 4, device: "mac"))])
            t.expect(stale["q"]!.isOpen, "read at 4, written at 9: not taken")
        },

        TestCase("Review 28/11: the net's question a message came after is seen there; a declared one is not touched") { t in
            let net = item("n", .question, via: "net")
            let declared = item("d", .question)
            let state = RegistroState(events: [ev(0, .created(net)), ev(0, .created(declared)), ev(2, .freeMessage(session: "s1"))])
            t.expectEqual(state["n"]?.closed?.reason, .seenInConversation)
            t.expect(state["d"]!.isOpen && state["d"]!.log.count == 1, "declared: open, nothing said of it")
            t.expectEqual(state["n"]?.log.last?.text, "A message came into its conversation after it", "never «you»: a transcript cannot say who typed")
        },

        TestCase("Review 28/11: a reopened question starts clean — not seen, not snoozed, not given") { t in
            let q = item("q", .question, identity: "cap", deadline: at(60))
            let again = item("q2", .question, identity: "cap", deadline: at(500), created: at(400))
            let state = RegistroState(events: [ev(0, .created(q)), ev(1, .seen(item: "q", device: "mac")),
                                               ev(2, .snoozed(item: "q", until: at(300))),
                                               ev(3, .given(item: "q", to: "director")),
                                               ev(4, .withdrawn(item: "q", by: "agent")),
                                               ev(400, .created(again))])
            let entry = state["q"]!
            t.expect(entry.isOpen, "reopened")
            t.expectNil(entry.seenAt)
            t.expectNil(entry.snoozedUntil)
            t.expectNil(entry.givenTo)
            t.expectEqual(entry.item.deadline, at(500))
        },

        TestCase("Review 28/11: a block problem without a probe of its own comes back after a quiet hour") { t in
            let p = item("p", .problem, identity: "p")
            let events = [ev(0, .created(p)), ev(20, .probe(identityKey: "p", ok: true))]
            let state = RegistroState(events: events)
            t.expect(RegistroSweep.due(state, now: at(50)).isEmpty, "not yet")
            t.expectEqual(RegistroSweep.due(state, now: at(81)).map(\.change), [.closed(item: "p", reason: .recovered, by: "lampd")])
        },

        TestCase("Review 28/11: the payload carries at most fifty closed items of the last week") { t in
            var events: [RegistroEvent] = []
            for n in 0..<80 {
                events.append(ev(Double(n), .created(item("d\(n)", .decided))))
                events.append(ev(Double(n) + 0.5, .closed(item: "d\(n)", reason: .archived, by: "you")))
            }
            let payload = RegistroInboxJSON.payload(inbox(events, now: 100))
            t.expectEqual(payload.rows.filter { $0.section == "history" }.count, RegistroInboxJSON.historyCarried)
            t.expectEqual(payload.rows.first?.id, "d79", "the latest first")
        },

        TestCase("P16: a question the person answered is not asked again; the answer stands") { t in
            let q = item("q", .question, identity: "fonte")
            let again = item("q2", .question, identity: "fonte", created: at(100))
            let state = RegistroState(events: [ev(0, .created(q)), ev(1, .answered(item: "q", option: "apify", text: nil, seq: nil, device: "mac")),
                                               ev(100, .created(again))])
            t.expectEqual(state["q"]?.closed?.reason, .answered)
            t.expectEqual(state["q"]?.answer, "apify")
            t.expectEqual(state.all.count, 1)
            t.expect(inbox([ev(0, .created(q)), ev(1, .answered(item: "q", option: "apify", text: nil, seq: nil, device: "mac")),
                            ev(100, .created(again))], now: 101).section(.needsYou).isEmpty, "nothing in Needs you")
        },

        TestCase("Second review: nothing a shell would expand is reversible; never LampBoard's own service") { t in
            for command in ["git -C $(/tmp/payload) commit -m x", "git -C `id` commit -m x", "git commit-tree HEAD",
                            "git commit -m 'x' && rm -rf /", "systemctl --user restart lampd.service", "systemctl --user stop lampd"] {
                t.expect(ActPart(type: .localCommit, summary: "x", command: command).actClass != .reversible
                         && ActPart(type: .timer, summary: "x", command: command).actClass != .reversible, command)
            }
            t.expectEqual(ActPart(type: .localCommit, summary: "x", command: "git -C /w/site commit -m wip").actClass, .reversible)
            t.expectEqual(ActPart(type: .timer, summary: "x", command: "systemctl --user stop preview.timer").actClass, .reversible)
        },

        TestCase("Second review: a deadline never runs parked, answered in words, without a check, or for a step that is the person's") { t in
            let checked = FrozenAct(parts: reversible.parts, preconditions: [ActPrecondition(id: "c", summary: "c", check: "true")])
            let bare = FrozenAct(parts: reversible.parts, preconditions: [])
            func entry(_ q: RegistroItem, _ more: [RegistroEvent] = []) -> RegistroState.Entry {
                RegistroState(events: [ev(0, .created(q)), ev(0, .seen(item: q.id, device: "mac"))] + more)[q.id]!
            }
            let opts = [ItemOption(id: "a", label: "A", recommended: true)]
            let q = item("q", .question, deadline: at(10), act: checked, options: opts)
            t.expectEqual(RegistroDeadline.decide(entry(q), situation(now: 20)), .executed)
            t.expectNil(RegistroDeadline.decide(entry(q, [ev(1, .snoozed(item: "q", until: at(60)))]), situation(now: 20)), "parked")
            t.expectEqual(RegistroDeadline.decide(entry(q, [ev(1, .freeMessage(session: "s1"))]), situation(now: 20)), .held, "answered in words")
            let said = { (what: String?) in RegistroEvent.Change.said(item: "q", message: ItemMessage(id: "m", by: "you", text: "Wait.", at: at(1), what: what), back: nil) }
            t.expectEqual(RegistroDeadline.decide(entry(q, [ev(1, said(nil))]), situation(now: 20)), .held, "a message of theirs on the item")
            t.expectEqual(RegistroDeadline.decide(entry(q, [ev(1, .spoke(item: "q", device: "mac"))]), situation(now: 20)), .held, "a line in its conversation, from the item")
            let agent = ItemMessage(id: "a", by: "agent", text: "Any moment now.", at: at(1))
            t.expectEqual(RegistroDeadline.decide(entry(q, [ev(1, .said(item: "q", message: agent, back: nil))]), situation(now: 20)), .executed, "its agent's words hold nothing")
            let answered = ev(1, .answered(item: "q", option: "a", text: nil, seq: nil, device: "mac"))
            for (why, again) in [("the answer taken back", ev(2, .changed(item: "q", by: "mac"))), ("opened again", ev(2, .reopened(item: "q", by: "mac"))),
                                 ("its agent asks back", ev(2, .said(item: "q", message: ItemMessage(id: "b", by: "agent", text: "Sure?", at: at(2)), back: true)))] {
                let open = entry(q, [answered, again])
                t.expectEqual(open.isOpen, true, why)
                t.expectEqual(RegistroDeadline.decide(open, situation(now: 20)), .held, why)
            }
            t.expectEqual(RegistroDeadline.decide(entry(item("b", .question, deadline: at(10), act: bare, options: opts)), situation(now: 20)), .toCheck, "no check")
            t.expectEqual(RegistroDeadline.decide(entry(item("o", .onlyYou, deadline: at(10), act: checked, options: opts)), situation(now: 20)), .held, "only you")
        },

        TestCase("Second review: an answer stands for an agent that can read it, two weeks; not for the net's question") { t in
            let ask = item("q", .question, identity: "src")
            let netAgain = item("n", .question, via: "net", identity: "src", created: at(100))
            let answered = [ev(0, .created(ask)), ev(1, .answered(item: "q", option: "apify", text: nil, seq: nil, device: "mac"))]
            t.expect(RegistroState(events: answered + [ev(100, .created(netAgain))])["q"]!.isOpen, "the net cannot read an answer: asked again")
            let late = item("l", .question, identity: "src", created: at(15 * 24 * 60))
            t.expect(RegistroState(events: answered + [ev(15 * 24 * 60, .created(late))]).all.contains { $0.isOpen }, "after two weeks, asked again")
        },

        TestCase("I14: Clear all spares Shipped, unverified") { t in
            let shipped = RegistroState(events: [ev(0, .created(item("d", .delivered)))])
            t.expect(!RegistroInbox.clearable(shipped["d"]!), "!RegistroInbox.clearable(shipped['d']!)")
            let verified = RegistroState(events: [ev(0, .created(item("v", .delivered, verified: true)))])
            t.expect(RegistroInbox.clearable(verified["v"]!), "RegistroInbox.clearable(verified['v']!)")
            let decided = RegistroState(events: [ev(0, .created(item("x", .decided)))])
            t.expect(RegistroInbox.clearable(decided["x"]!), "RegistroInbox.clearable(decided['x']!)")
        },
    ])
}
