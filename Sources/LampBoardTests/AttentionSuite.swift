import Foundation
import LampBoardCore
import TestKit

/// The person's attention (A-A22, A-A23, A-A26): Paperclip's cases at dadbc495, 1:1.
enum AttentionSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    typealias Card = AttentionCard
    static let scott = Card.Audience.person("scott", reason: "instigator")
    static func card(_ source: Card.Source, _ key: String, audience: Card.Audience = scott, required: Bool = false, at: Double = 0) -> Card {
        var c = Card(id: "\(source.rawValue):\(key)", source: source, dedupKey: key, audience: audience, activityAt: t0 + at)
        c.required = required
        return c
    }
    static func hint(_ key: String, _ anchor: Bool) -> AttentionObligation.Hint { .init(key: key, anchor: anchor) }
    static func assign(_ cards: [Card], _ hints: [(Card, AttentionObligation.Hint)]) -> [String: Card] {
        Dictionary(uniqueKeysWithValues: AttentionObligation.assign(cards, hints: Dictionary(uniqueKeysWithValues: hints.map { ($0.0.dedupKey, $0.1) })).map { ($0.id, $0) })
    }
    static func ask(_ id: String, item: String = "i1", at: Double, kind: Engine.RequestKind = .requestConfirmation, to: String? = nil, governed: Bool = false, quality: Bool = false) -> RequestCollapse.Request {
        var r = RequestCollapse.Request(id: id, item: item, kind: kind, createdAt: t0 + at)
        r.addressee = to; r.governed = governed; r.quality = quality
        return r
    }

    static let T = "server/src/__tests__/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › "
    static let suite = TestSuite("Attention: one card for each obligation, the newest ask, the excerpt", [
        // theirs: server/src/__tests__/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › joins a pending approval with the in-review state of its task, led by the approval
        TestCase(":57 joins a pending approval with the in-review state of its task, led by the approval") { t in
            let dotta = Card.Audience.person("dotta", reason: "requester")
            let approval = card(.approval, "approval:a1", audience: dotta, required: true), review = card(.review, "review:i1", audience: .person("scott", reason: "assignee"), at: 3600)
            let out = assign([review, approval], [(approval, hint("approval:a1", true)), (review, hint("approval:a1", false))])
            for id in [approval.id, review.id] { t.expectEqual(out[id]?.obligationKey, "approval:a1"); t.expectEqual(out[id]?.obligationLeadId, approval.id); t.expectEqual(out[id]?.audience, dotta) }
        },
        // theirs: server/src/__tests__/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › joins a blocked task with the failed run that caused it, led by the run, placed with the task's person
        TestCase(":72 joins a blocked task with the failed run that caused it, led by the run, placed with the task's person") { t in
            let blocked = card(.blocker, "blocked-owner:t1:2026-10-30"), terminal = card(.blocker, "blocker:t1"), run = card(.failedRun, "run:r1", audience: .company, at: -3600)
            let out = assign([blocked, terminal, run], [(blocked, hint("blocked:t1", true)), (terminal, hint("blocked:t1", true)), (run, hint("blocked:t1", false))])
            for c in [blocked, terminal, run] { t.expectEqual(out[c.id]?.obligationLeadId, run.id); t.expectEqual(out[c.id]?.audience, scott) }
        },
        // theirs: server/src/__tests__/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › keeps a blocked obligation in Company when no person owns the blocked work
        TestCase(":89 keeps a blocked obligation in Company when no person owns the blocked work") { t in
            let blocked = card(.blocker, "blocker:t2", audience: .pool), run = card(.failedRun, "run:r2", audience: .company)
            let out = assign([blocked, run], [(blocked, hint("blocked:t2", true)), (run, hint("blocked:t2", false))])
            t.expectEqual(out[run.id]?.obligationLeadId, run.id); t.expectEqual(out[blocked.id]?.audience, .company)
        },
        // theirs: server/src/__tests__/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › leaves a required lead where escalation put it
        TestCase(":100 leaves a required lead where escalation put it") { t in
            let approval = card(.approval, "approval:a3", audience: .company, required: true), review = card(.review, "review:i3")
            let out = assign([approval, review], [(approval, hint("approval:a3", true)), (review, hint("approval:a3", false))])
            t.expectEqual(out[review.id]?.audience, .company)
        },
        // theirs: server/src/__tests__/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › leads a budget hard stop over its override approval and keeps the stop's placement (PAP-768)
        TestCase(":111 leads a budget hard stop over its override approval and keeps the stop's placement") { t in
            let owned = Card.Audience.person("scott", reason: "budget_owner")
            let stop = card(.budget, "budget:p1:hard", audience: owned), approval = card(.approval, "approval:b1", audience: .pool, required: true)
            let out = assign([approval, stop], [(approval, hint("approval:b1", true)), (stop, hint("approval:b1", true))])
            for c in [stop, approval] { t.expectEqual(out[c.id]?.obligationLeadId, stop.id); t.expectEqual(out[c.id]?.audience, owned) }
            let companyStop = card(.budget, "budget:p2:hard", audience: .company), owners = card(.approval, "approval:b2", audience: .person("dotta", reason: "escalation_owner"), required: true)
            let two = assign([companyStop, owners], [(companyStop, hint("approval:b2", true)), (owners, hint("approval:b2", true))])
            t.expectEqual(two[owners.id]?.obligationLeadId, companyStop.id); t.expectEqual(two[owners.id]?.audience, .company); t.expectEqual(two[companyStop.id]?.audience, .company)
        },
        // theirs: server/src/__tests__/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › forms no obligation without an anchor card, or for a card on its own
        TestCase(":140 forms no obligation without an anchor card, or for a card on its own") { t in
            let a = card(.failedRun, "run:ra", audience: .company), b = card(.failedRun, "run:rb", audience: .company), review = card(.review, "review:i4"), approval = card(.approval, "approval:a5", required: true)
            let out = assign([a, b, review, approval], [(a, hint("blocked:t4", false)), (b, hint("blocked:t4", false)), (review, hint("approval:a4", false)), (approval, hint("approval:a5", true))])
            for c in [a, b, review, approval] { t.expectNil(out[c.id]?.obligationKey); t.expectNil(out[c.id]?.obligationLeadId) }
            t.expectEqual(out[a.id]?.audience, .company)
        },
        // theirs: server/src/__tests__/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › keeps every card, joins each obligation under one lead, and counts it once
        // theirs: server/src/__tests__/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › splits the obligation again once the approval is answered
        TestCase(":277, :366 keeps every card, joins each under one lead and counts it once; splits again when the approval is answered") { t in
            let approval = card(.approval, "approval:a", required: true, at: 10), review = card(.review, "review:t", at: 20), solo = card(.decision, "decision:d", at: 5)
            let joined = AttentionObligation.assign([approval, review, solo], hints: ["approval:a": hint("approval:a", true), "review:t": hint("approval:a", false)])
            t.expectEqual(joined.count, 3, "every card kept")
            let shown = AttentionObligation.fold(AttentionObligation.together(joined.sorted(by: Card.before)))
            t.expectEqual(shown.cards.map(\.id), [approval.id, solo.id], "counted once, in the lead's place")
            let answered = AttentionObligation.assign([review, solo], hints: ["review:t": hint("approval:a", false)])
            t.expectEqual(AttentionObligation.fold(answered).cards.count, 2)
        },
        // theirs: ui/src/lib/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › folds evidence into its lead and keeps every other card
        // theirs: ui/src/lib/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › keeps evidence as its own card when its lead is not in the list
        TestCase("ui :37, :47 folds evidence into its lead and keeps every other card; evidence whose lead is not there stays a card") { t in
            var approval = card(.approval, "a1"); approval.obligationKey = "a1"; approval.obligationLeadId = approval.id
            var review = card(.review, "t1"); review.obligationKey = "a1"; review.obligationLeadId = approval.id
            let solo = card(.decision, "d1")
            let folded = AttentionObligation.fold([review, solo, approval])
            t.expectEqual(folded.cards.map(\.id), [solo.id, approval.id]); t.expectEqual(folded.evidence[approval.id], [review])
            t.expect(review.isEvidence && !approval.isEvidence && !solo.isEvidence)
            let alone = AttentionObligation.fold([review, solo])
            t.expectEqual(alone.cards.map(\.id), [review.id, solo.id]); t.expect(alone.evidence.isEmpty)
        },
        // theirs: server/src/__tests__/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › normalizes a personal hide of evidence to its obligation lead
        // theirs: server/src/__tests__/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › hides and restores the evidence with its lead
        TestCase(":330, :345 a hide of evidence is its lead's; hiding the lead hides them together") { t in
            var lead = card(.failedRun, "run:r"); lead.obligationLeadId = lead.id
            var ev = card(.blocker, "blocker:t"); ev.obligationLeadId = lead.id
            t.expectEqual(AttentionHide.target(ev), lead.id); t.expectEqual(AttentionHide.target(lead), lead.id)
            t.expectEqual(AttentionHide.shown([lead, ev], hidden: [lead.id]).count, 0); t.expectEqual(AttentionHide.shown([lead, ev], hidden: []).count, 2)
        },
        // theirs: ui/src/lib/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › names what each evidence card is to its lead
        TestCase("ui :99 names what each evidence card is to its lead") { t in
            let approval = card(.approval, "a1"), review = card(.review, "t1"), run = card(.failedRun, "run:r1"), blocked = card(.blocker, "blocker:t2"), owner = card(.blocker, "blocked-owner:t2")
            t.expectEqual(AttentionObligation.label(lead: approval, evidence: review), "Task waiting on this approval")
            t.expectEqual(AttentionObligation.label(lead: run, evidence: blocked), "Blocked by this run")
            t.expectEqual(AttentionObligation.label(lead: owner, evidence: blocked), "Blocked work")
            t.expectEqual(AttentionObligation.label(lead: run, evidence: card(.failedRun, "run:r2")), "Also failed")
            t.expectEqual(AttentionObligation.label(lead: card(.budget, "b"), evidence: card(.approval, "b1")), "Approval this answers")
            var r = review; r.identifier = "PAP-7"; r.title = "Ship the page"; r.whyNow = "Issue is in review with a linked pending approval."
            t.expect(AttentionObligation.text(r) == ("PAP-7 Ship the page", "Issue is in review with a linked pending approval."))
        },
        // theirs: ui/src/lib/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › finds a non-lead task in a shared window when the same task matches all filters
        // theirs: ui/src/lib/attention-obligations.test.ts › one card for each obligation (PAP-749 task 2d) › bounds project and search work for a large inbox with a shared quota window
        TestCase("ui :53, :70 a search finds a member through its lead; eight hundred cards fold in one pass") { t in
            var lead = card(.failedRun, "ONE-1"); lead.title = "Design"; lead.obligationLeadId = lead.id
            var other = card(.failedRun, "TWO-2"); other.title = "Launch"; other.obligationLeadId = lead.id
            let folded = AttentionObligation.fold([lead, other])
            t.expect(AttentionHide.matches(folded, lead, "launch")); t.expect(!AttentionHide.matches(folded, lead, "nothing"))
            let many = (0..<800).map { i -> Card in var c = card(.failedRun, "T-\(i)"); c.obligationLeadId = i < 400 ? "failed_run:T-0" : c.id; return c }
            t.expectEqual(AttentionObligation.fold(many).cards.count, 401)
        },

        // theirs: server/src/__tests__/attention-source-eligibility.test.ts › pending confirmation selection › replaces only an ordinary confirmation for the same recipient
        TestCase("A-A23 :14 replaces only an ordinary confirmation for the same recipient") { t in
            let rows = [ask("old", at: 0, to: "u1"), ask("new", at: 10, to: "u1"), ask("other", at: 5, to: "u2"), ask("q", at: 1, kind: .askUserQuestions, to: "u1")]
            t.expectEqual(RequestCollapse.pending(rows).map(\.id), ["new", "other", "q"])
        },
        // theirs: server/src/__tests__/attention-source-eligibility.test.ts › pending confirmation selection › keeps each pending %s gate independent of other requests
        TestCase("A-A23 :25 keeps each pending gate independent of other requests") { t in
            for (governed, quality) in [(true, false), (false, true)] {
                let rows = [ask("gate", at: 0, governed: governed, quality: quality), ask("newer", at: 10)]
                t.expectEqual(RequestCollapse.pending(rows).map(\.id), ["gate", "newer"])
                let settled = RequestCollapse.newestSettled([(ask("g2", at: 20, governed: governed, quality: quality), .accepted)])
                t.expectEqual(RequestCollapse.pending([ask("o", at: 5)], settled: settled).map(\.id), ["o"])
            }
        },
        // theirs: server/src/__tests__/attention-service-confirmations.test.ts › attention service: failed runs and confirmations › shows only the newest pending confirmation per issue and kind
        // theirs: server/src/__tests__/attention-service-confirmations.test.ts › attention service: failed runs and confirmations › does not resurface an older confirmation once the newest one is %s
        // theirs: server/src/__tests__/attention-service-confirmations.test.ts › attention service: failed runs and confirmations › shows a genuine re-ask created after the newest confirmation was settled
        TestCase("A-A23 :573, :637, :730 the newest only; once it is settled the older does not come back; a cancelled or failed one brings it; a re-ask after shows") { t in
            let older = ask("older", at: 0), check = ask("check", at: 1, kind: .requestCheckboxConfirmation)
            t.expectEqual(RequestCollapse.pending([older, ask("newer", at: 10), check]).map(\.id), ["newer", "check"])
            for state in [RequestState.accepted, .rejected, .expired, .answered] {
                t.expectEqual(RequestCollapse.pending([older], settled: RequestCollapse.newestSettled([(ask("newer", at: 10), state)])).map(\.id), [], state.rawValue)
            }
            for state in [RequestState.cancelled, .failed] {
                t.expectEqual(RequestCollapse.pending([older], settled: RequestCollapse.newestSettled([(ask("newer", at: 10), state)])).map(\.id), ["older"], state.rawValue)
            }
            t.expectEqual(RequestCollapse.pending([ask("reask", at: 30)], settled: RequestCollapse.newestSettled([(ask("newer", at: 10), .accepted)])).map(\.id), ["reask"])
        },
        // theirs: server/src/__tests__/attention-service-confirmations.test.ts › attention service: failed runs and confirmations › keeps a pending tool-action approval visible after a newer tool action is settled
        // theirs: server/src/__tests__/attention-service-confirmations.test.ts › attention service: failed runs and confirmations › does not let a settled %s hide an older ordinary confirmation
        // theirs: server/src/__tests__/attention-service-confirmations.test.ts › attention service: failed runs and confirmations › keeps a pending tool-action approval in the summary and task index after a newer ordinary confirmation is settled
        // theirs: server/src/__tests__/attention-service-confirmations.test.ts › attention service: failed runs and confirmations › does not let another recipient's settled confirmation hide this recipient's pending one
        // theirs: server/src/__tests__/attention-service-confirmations.test.ts › attention service: failed runs and confirmations › retains every independently bound quality approval alongside the newest ordinary confirmation
        TestCase("A-A23 :715, :745, :766, :786, :801 a governed gate and a quality review neither hide nor are hidden; another's answer hides nothing of mine") { t in
            let tool = ask("tool", at: 0, governed: true)
            t.expectEqual(RequestCollapse.pending([tool], settled: RequestCollapse.newestSettled([(ask("tool2", at: 10, governed: true), .accepted)])).map(\.id), ["tool"])
            t.expectEqual(RequestCollapse.pending([ask("o", at: 0)], settled: RequestCollapse.newestSettled([(ask("g", at: 5, governed: true), .accepted)])).map(\.id), ["o"])
            t.expectEqual(RequestCollapse.pending([tool], settled: RequestCollapse.newestSettled([(ask("n", at: 10), .accepted)])).map(\.id), ["tool"])
            t.expectEqual(RequestCollapse.pending([ask("mine", at: 0, to: "me")], settled: RequestCollapse.newestSettled([(ask("theirs", at: 10, to: "you"), .accepted)])).map(\.id), ["mine"])
            let quality = [ask("q1", at: 0, quality: true), ask("q2", at: 1, quality: true), ask("o", at: 2)]
            t.expectEqual(RequestCollapse.pending(quality).map(\.id), ["q1", "q2", "o"])
        },

        // theirs: server/src/__tests__/attention-excerpt.test.ts › attention card excerpts › keeps #, - and _ inside words and numbers
        TestCase("A-A26 :7 keeps #, - and _ inside words and numbers") { t in
            for s in ["Scott archived this card (#2).", "Obligation: approval + in-review task", "newcomer@needs-you-demo.test", "use snake_case_name and 3 * 4 = 12"] { t.expectEqual(AttentionExcerpt.strip(s), s) }
        },
        // theirs: server/src/__tests__/attention-excerpt.test.ts › attention card excerpts › still removes headings, quotes, bullets, rules, emphasis and code
        TestCase("A-A26 :14 still removes headings, quotes, bullets, rules, emphasis and code") { t in
            t.expectEqual(AttentionExcerpt.strip("## Plan\n- **Ship** the _new_ `thing`\n> quoted ~~old~~\n---\n* item two"), "Plan Ship the new thing quoted old item two")
            t.expectEqual(AttentionExcerpt.strip("See [the doc](https://example.test) ![shot](a.png)"), "See the doc")
            let cut = AttentionExcerpt.of(String(repeating: "word ", count: 60)) ?? ""
            t.expect(cut.hasSuffix("...") && cut.count <= 162, "theirs: 159 characters, trimmed, and three dots: \(cut.count)"); t.expectNil(AttentionExcerpt.of("```\ncode\n```"))
        },

        // theirs: server/src/services/attention-audience.test.ts › resolveAttentionAudience — project and budget owners (PAP-749 task 1d) › escalates a required card waiting 30 days to its project owner, then the default owner
        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards (PAP-749 task 2a) › moves an Unassigned card with no owner for 7 days to Company
        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention stale and change rules (PAP-749 task 2a) › escalates an old Unassigned card to Company and an old required card to the owner or Company
        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards (PAP-749 task 2a) › labels 30-day-old cards stale and escalates a stale approval without withdrawing it
        TestCase("A-A06 a required card thirty days unanswered goes to its owner, else to everyone; nobody's a week goes to everyone; stale, never gone") { t in
            let day = 86_400.0
            let director = Card.Audience.person("director", reason: "escalation_owner")
            let required = card(.approval, "a", required: true), pool = card(.review, "r", audience: .pool), plain = card(.review, "p")
            t.expectEqual(AttentionAge.audience(required, since: t0, escalation: director, now: t0 + 30 * day), director)
            t.expectEqual(AttentionAge.audience(required, since: t0, escalation: nil, now: t0 + 30 * day), .company)
            t.expectEqual(AttentionAge.audience(required, since: t0, escalation: director, now: t0 + 30 * day - 1), scott)
            t.expectEqual(AttentionAge.audience(pool, since: t0, escalation: director, now: t0 + 7 * day), .company)
            t.expectEqual(AttentionAge.audience(pool, since: t0, escalation: director, now: t0 + 7 * day - 1), .pool)
            t.expectEqual(AttentionAge.audience(plain, since: t0, escalation: director, now: t0 + 90 * day), scott, "an ordinary card is not moved")
            t.expectEqual(AttentionAge.stale(plain, since: t0, now: t0 + 30 * day), .aged); t.expectEqual(AttentionAge.stale(pool, since: t0, now: t0 + 7 * day), .unowned)
            t.expectEqual(AttentionAge.stale(plain, since: t0, itemClosed: true, now: t0), .itemClosed); t.expectNil(AttentionAge.stale(plain, since: t0, now: t0 + day))
            t.expectEqual(AttentionAge.stale(card(.decision, "d"), since: t0, expiresAt: t0 + 10 * day, now: t0 + 8 * day), .decisionExpiring)
            // theirs counts a decision's time from its creation, its age from its last important change.
            t.expectEqual(AttentionAge.stale(card(.decision, "d"), since: t0 + 7 * day, createdAt: t0, expiresAt: t0 + 10 * day, now: t0 + 8 * day), .decisionExpiring)
            t.expectNil(AttentionAge.stale(card(.decision, "d"), since: t0, createdAt: t0 + 5 * day, expiresAt: t0 + 10 * day, now: t0 + 8 * day))
        },

        // theirs: server/src/__tests__/inbox-agent-policy-routes.test.ts › inbox agent policy routes › returns the open default and lets users update their own policy
        // theirs: server/src/__tests__/inbox-archive-routes.test.ts › inbox archive routes › returns stable typed denials for unresolved, disabled, allowlist, and low-trust actors
        TestCase("A-A14, A-A32: an agent never puts away the person's cards: disabled as it comes, and no mode is written by anything") { t in
            t.expectEqual(InboxTidy.mode, .disabled, "theirs is open; here a person's Inbox is theirs alone (D368)")
            t.expectEqual(InboxTidy.ask(role: "lampmaster", cards: 1), .disabled)
            t.expectEqual(InboxTidy.ask(role: "qa", cards: 1, mode: .allowlist, allowed: ["lampmaster"]), .notAllowed)
            t.expectEqual(InboxTidy.ask(role: "lampmaster", cards: 51, mode: .open), .tooMany)
            // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › binds bulk archive acceptance to the exact signed, versioned manifest
            t.expectEqual(InboxTidy.stillTheSame(pinned: ["a": 1, "b": 3], now: ["a": 1, "b": 4]), ["b"], "one moved: nothing is archived, and it says which")
        },

        TestCase("A-A30: what went wrong, the newest first, a hundred a page, with why and what came of it; the cursor goes on where it stopped") { t in
            var runs = (0..<150).map { RunHistory.Run(id: "r\($0)", task: "t\($0 % 3)", state: .failed, at: t0 + Double($0)) }
            runs.append(.init(id: "q", task: "t9", state: .failed, errorFamily: "provider_quota", at: t0 + 0.5))
            runs.append(.init(id: "ok", task: "t1", state: .succeeded, at: t0 + 200))
            let first = RunHistory.page(runs, tasks: ["t2": "done"])
            t.expectEqual(first.lines.count, 100); t.expectEqual(first.lines.first?.run, "r149")
            t.expectEqual(first.lines.first { $0.task == "t1" }?.outcome, "Work resumed"); t.expectEqual(first.lines.first { $0.task == "t2" }?.outcome, "Task completed")
            t.expectEqual(first.lines.first { $0.task == "t0" }?.outcome, "Run recorded")
            let second = RunHistory.page(runs, before: first.next)
            t.expectEqual(second.lines.count, 51); t.expectNil(second.next); t.expectEqual(second.lines.first { $0.run == "q" }?.reason, "Provider usage limit"); t.expectEqual(second.lines.last?.run, "r0")
            t.expect(Set(first.lines.map(\.run)).isDisjoint(with: second.lines.map(\.run)), "nothing twice")
            t.expectEqual(RunHistory.page(runs, limit: 5000).lines.count, 100, "never more than a hundred")
        },

        TestCase("A-A22: a budget stop leads a failed run and an approval; evidence sits right after its lead, wherever the lead is") { t in
            let stop = card(.budget, "budget:p", at: -100), run = card(.failedRun, "run:r", at: 50), approval = card(.approval, "approval:x", required: true, at: 10)
            let out = AttentionObligation.assign([run, approval, stop], hints: ["run:r": hint("k", false), "approval:x": hint("k", true), "budget:p": hint("k", true)])
            t.expect(out.allSatisfy { $0.obligationLeadId == stop.id }, "\(out.map { $0.obligationLeadId ?? "-" })")
            let other = card(.decision, "d", at: 20)
            let ordered = AttentionObligation.together(([other] + out).sorted(by: Card.before))
            let leadAt = ordered.firstIndex { $0.id == stop.id } ?? 0
            let after = ordered.count >= leadAt + 3 ? Set(ordered[(leadAt + 1)...(leadAt + 2)].map(\.id)) : []
            t.expectEqual(after, [run.id, approval.id], "right after it: \(ordered.map(\.id))")
            t.expect(ordered.firstIndex { $0.id == other.id }! < leadAt, "the lead keeps its own place")
        },

        TestCase("A-A22 in the Inbox: a role's failed run leads the blocked work of that role; the lead says what comes with it, the other says its lead") { t in
            typealias R = RegistroSuite
            func lampd(_ id: String, _ key: String, role: String) -> RegistroEvent {
                R.ev(0, .created(R.item(id, .problem, role: role, via: ItemSource.executor, identity: key, author: "lampd")))
            }
            func obligations(_ events: [RegistroEvent]) -> [String: ItemObligation] {
                let inbox = RegistroInbox(state: RegistroState(events: events), context: .init(now: R.at(20), heartbeat: R.at(20)))
                let rows = RegistroInboxJSON.payload(inbox).rows + (RegistroInboxJSON.payload(inbox).more ?? [])
                return Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.facts?.obligation.map { (row.id, $0) } })
            }
            let run = lampd("run", "executor:failed:exit/dev", role: "dev"), held = lampd("held", "attention:blocker:w1", role: "dev")
            let both = obligations([run, held])
            t.expectEqual(both["run"]?.lead, "run"); t.expectEqual(both["held"]?.lead, "run")
            t.expectEqual(both["run"]?.evidence.map(\.id), ["held"]); t.expectEqual(both["run"]?.evidence.first?.label, "Blocked by this run")
            t.expectEqual(both["run"]?.evidence.first?.title, "held"); t.expectEqual(both["held"]?.evidence, [], "evidence carries no evidence")
            let json = String(decoding: (try? JSONEncoder().encode(RegistroInboxJSON.payload(RegistroInbox(state: RegistroState(events: [run, held]),
                context: .init(now: R.at(20), heartbeat: R.at(20)))))) ?? Data(), as: UTF8.self)
            t.expect(json.contains("\"obligation\"") && json.contains("Blocked by this run"), "on the wire")
            t.expectEqual(obligations([run, lampd("held", "attention:blocker:w1", role: "qa")]), [:], "another role's blocked work is its own")
            t.expectEqual(obligations([run]), [:], "a run alone is no obligation")
            let forged = R.ev(0, .created(R.item("held", .problem, role: "dev", identity: "attention:blocker:w1")))
            t.expectEqual(obligations([run, forged]), [:], "an agent's item that says it is lampd's joins nothing")
        },

        TestCase("A-A22 in the Inbox, the other two: a role's cap reached leads its failed run and its blocked work; an approval leads the review of the same task's work; another task's is its own") { t in
            typealias R = RegistroSuite
            func obligations(_ events: [RegistroEvent], tasks: [String: (kind: String, task: String?)] = [:]) -> [String: ItemObligation] {
                let context = RegistroInbox.Context(now: R.at(20), heartbeat: R.at(20), request: { entry in
                    tasks[entry.item.id].map { RequestFacts(kind: $0.kind, state: "pending", task: $0.task) } })
                let payload = RegistroInboxJSON.payload(RegistroInbox(state: RegistroState(events: events), context: context))
                return Dictionary(uniqueKeysWithValues: (payload.rows + (payload.more ?? [])).compactMap { row in row.facts?.obligation.map { (row.id, $0) } })
            }
            var cap = R.item("cap", .onlyYou, role: "dev", via: "budget",
                             options: [ItemOption(id: "raise:2", label: "Raise it"), ItemOption(id: "keep", label: "Keep it stopped")], author: "lampd", gesture: true)
            cap.waiting = .budget
            let run = R.ev(0, .created(R.item("run", .problem, role: "dev", via: ItemSource.executor, identity: "executor:failed:exit/dev", author: "lampd")))
            let held = R.ev(0, .created(R.item("held", .problem, role: "dev", via: ItemSource.executor, identity: "attention:blocker:w1", author: "lampd")))
            let budget = obligations([R.ev(0, .created(cap)), run, held])
            t.expectEqual(budget["cap"]?.lead, "cap", "the cap leads: rank 0")
            t.expectEqual(Set(budget["cap"]?.evidence.map(\.id) ?? []), ["run", "held"])
            t.expectEqual(budget["run"]?.lead, "cap"); t.expectEqual(budget["held"]?.lead, "cap")
            var other = cap
            other.id = "cap2"; other.owner = ItemOwner(project: "exit", role: "qa")
            t.expectEqual(obligations([R.ev(0, .created(other)), run])["run"]?.lead, nil, "another role's cap stops nothing of dev's")
            // An approval and the review of the same task: one card, the approval first.
            let approval = R.ev(0, .created(R.item("ok", .question, role: "dev"))), review = R.ev(1, .created(R.item("look", .question, role: "dev")))
            let asked: [String: (kind: String, task: String?)] = ["ok": ("request_confirmation", "t1"), "look": ("request_item_verdicts", "t1")]
            let pair = obligations([approval, review], tasks: asked)
            t.expectEqual(pair["ok"]?.lead, "ok"); t.expectEqual(pair["look"]?.lead, "ok")
            t.expectEqual(pair["ok"]?.evidence.first?.label, "Task waiting on this approval")
            t.expectEqual(obligations([approval, review], tasks: ["ok": ("request_confirmation", "t1"), "look": ("request_item_verdicts", "t2")]), [:], "another task's review")
            t.expectEqual(obligations([review], tasks: asked), [:], "a review alone: no anchor")
        },

        // A JavaScript regular expression with no `u` flag: `\w` is ASCII alone, and a string's length is in UTF-16 units.
        TestCase("A-A26 as theirs runs: an accented letter is no word character for the emphasis rule; the cut is in UTF-16 units") { t in
            t.expectEqual(AttentionExcerpt.strip("é*bold* done"), "ébold done", "theirs strips it: é is not \\w there")
            t.expectEqual(AttentionExcerpt.strip("snake_case_name"), "snake_case_name")
            let emoji = String(repeating: "x", count: 150) + String(repeating: "😀", count: 20)
            let cut = AttentionExcerpt.of(emoji) ?? ""
            // 150 units of x and 9 of the emoji (four and a half): theirs keeps the half, here it is U+FFFD, one unit too.
            t.expectEqual(cut.utf16.count, 159 + 3)
            t.expect(cut.hasPrefix(String(repeating: "x", count: 150)) && cut.hasSuffix("..."), cut)
            t.expect(cut.count < 162, "fewer than 162 seen: an emoji is two units")
        },
    ])
}
