import Foundation
import LampBoardCore
import TestKit

/// P7, the Inbox's routing (A-A07, A-U05, A-A26, A-U11, A-U17, A-U19): Paperclip's cases at
/// dadbc495 where they exist, with the person in the board's place and roles as principals.
enum InboxRoutingSuite {

    typealias R = RegistroSuite
    static let snapshot = ResolverPolicy.Snapshot(requested: .anyone, effective: .anyone, provenance: .inherited)

    static func rows(_ events: [RegistroEvent], now: Double = 1, _ edit: (inout RegistroInbox.Context) -> Void = { _ in }) -> [RegistroInboxJSON.RowPayload] {
        var context = RegistroInbox.Context(now: R.at(now), heartbeat: R.at(now))
        edit(&context)
        let payload = RegistroInboxJSON.payload(RegistroInbox(state: RegistroState(events: events), context: context))
        return payload.rows + (payload.more ?? [])
    }

    /// A picture as its machine keeps it: named by what it holds.
    @Sendable static func file(_ n: Int) -> ItemFile {
        ItemFile(id: String(repeating: "\(n)", count: 32) + ".png", name: String(repeating: "\(n)", count: 32) + ".png", type: "image/png", bytes: 10)
    }

    static let suite = TestSuite("The Inbox's routing (P7)", [
        // theirs: server/src/services/attention-audience.test.ts › resolveAttentionAudience — precedence › an explicit addressee beats every chain signal
        // theirs: server/src/services/attention-audience.test.ts › resolveAttentionAudience — precedence › the conversation user beats a reviewer, assignee, and instigator
        // theirs: server/src/services/attention-audience.test.ts › resolveAttentionAudience — precedence › a reviewer beats the assignee and the instigator
        // theirs: server/src/services/attention-audience.test.ts › resolveAttentionAudience — precedence › the assignee beats the instigator
        // theirs: server/src/services/attention-audience.test.ts › resolveAttentionAudience — default decision owner (PAP-749 task 1d-lite, step 5) › falls back to Unassigned when no default decision owner is set
        // theirs: server/src/services/attention-audience.test.ts › resolveAttentionAudience — audience steps (PAP-749 plan §1, Rule 2) › sends company-operations alerts to the Company view
        // theirs: packages/shared/src/attention-audience.test.ts › attention audience reason text › has no line for an unaddressed card
        TestCase("A-A07 the first match: addressee, requester, owner, chat, reviewer, assignee, instigator, project owner, the machine's owner; a machine alert stays with it, a budget stop also goes to its owner") { t in
            typealias A = ItemAudience
            var input = A.Input(), work = A.Work()
            work.projectOwner = .role("shop/director")
            t.expectEqual(A.resolve(input, work).reason, .projectOwner)
            work.instigator = .person
            t.expectEqual(A.resolve(input, work).reason, .instigator)
            work.assignee = .role("shop/qa")
            t.expectEqual(A.resolve(input, work), A.Audience(.role("shop/qa"), .assignee))
            input.reviewer = .person
            t.expectEqual(A.resolve(input, work).reason, .reviewer)
            work.conversation = .person
            t.expectEqual(A.resolve(input, work).reason, .conversation)
            input.owner = .person
            t.expectEqual(A.resolve(input, work).reason, .assignee)
            input.requestedBy = .person
            t.expectEqual(A.resolve(input, work).reason, .requester)
            input.addressee = .role("shop/qa")
            t.expectEqual(A.resolve(input, work), A.Audience(.role("shop/qa"), .addressee), "an explicit addressee wins")
            t.expectEqual(A.resolve(A.Input(), nil).reason, .escalationOwner, "nobody's: the machine's decision owner, the person")
            var none = A.Machine()
            none.defaultDecisionOwner = nil
            t.expectEqual(A.resolve(A.Input(), nil, none).who, .pool)
            var alert = A.Input()
            alert.companyScoped = true
            t.expectEqual(A.resolve(alert, work).who, .company)
            alert.escalatesToBudgetOwner = true
            t.expectEqual(A.resolve(alert, work), A.Audience(.person, .budgetOwner, alsoInCompany: true))
            t.expectEqual(A.Reason.allCases.filter { $0.text == nil }, [.none], "every reason but none has its line")
        },
        TestCase("A-A07 on the Registro's items: given to the person, a review, a role's question under a director, an item of the person's own chat; the why line says it") { t in
            let given = [R.ev(0, .created(R.item("g", .question, role: "qa"))), R.ev(0.5, .given(item: "g", to: "you"))]
            let review = [R.ev(0, .created(R.item("v", .delivered, role: "qa")))]
            let role = [R.ev(0, .created(R.item("q", .question, role: "qa")))]
            let chat = [R.ev(0, .created(R.item("c", .question)))]
            let all = rows(given + review + role + chat) { $0.directors = ["exit/director"] }
            func row(_ id: String) -> RegistroInboxJSON.RowPayload? { all.first { $0.id == id } }
            t.expectEqual(row("g")?.facts?.whyYou, "addressee")
            t.expectEqual(row("v")?.facts?.whyYou, "reviewer")
            t.expectEqual(row("q")?.facts?.whyYou, "project_owner")
            t.expectEqual(row("q")?.facts?.audience, "exit/director", "its director first")
            t.expectEqual(row("c")?.facts?.whyYou, "conversation")
            t.expectEqual(row("c").flatMap(InboxClose.why), "You started this chat.")
            t.expectEqual(row("g").flatMap(InboxClose.why), "You took it.")
        },
        // theirs: ui/src/lib/interaction-audience.test.ts › describeInteractionAudience › reads an omitted policy as open company attention
        // theirs: ui/src/lib/interaction-audience.test.ts › describeInteractionAudience › does not present an open card as board-required
        // theirs: ui/src/lib/interaction-audience.test.ts › describeInteractionAudience › names the excluded creator for an explicit not_creator restriction
        // theirs: ui/src/lib/interaction-audience.test.ts › describeInteractionAudience › falls back to a generic creator phrase when the creator label is unknown
        // theirs: ui/src/lib/interaction-audience.test.ts › describeInteractionAudience › keeps human-only ownership copy explicit
        // theirs: ui/src/lib/interaction-audience.test.ts › describeInteractionAudience › keeps addressee ownership copy when a named agent owns the card
        // theirs: ui/src/lib/interaction-audience.test.ts › describeInteractionAudience › explains a governed-action clamp
        // theirs: ui/src/lib/interaction-audience.test.ts › describeInteractionAudience › explains a company cap using both audience labels
        // theirs: ui/src/lib/interaction-audience.test.ts › glanceable audience copy › names the excluded creator
        TestCase("A-U05 who may answer, never guessed: open, not the asker, only the person, addressed, and a narrowing nobody asked for") { t in
            let open = AudienceWords.said(snapshot)
            t.expect(open.isOpen && open.label == "Anyone", "\(open)")
            t.expectEqual(open.summary, "Anyone can answer it: you, or any agent, the one that asked too.")
            t.expect(!open.summary.lowercased().contains("only"), "an open card is not the person's alone")
            let notMaker = AudienceWords.said(.init(requested: .notCreator, effective: .notCreator), creator: "engineer")
            t.expectEqual(notMaker.summary, "Anyone but engineer can answer it: you, or another agent.")
            t.expectEqual(notMaker.short, "Anyone but engineer can answer")
            t.expectNil(notMaker.note, "asked for: nothing more to say")
            t.expectEqual(AudienceWords.said(.init(requested: .notCreator, effective: .notCreator)).summary,
                          "Anyone but the agent that asked can answer it: you, or another agent.")
            let person = AudienceWords.said(.init(requested: .humanOnly, effective: .humanOnly))
            t.expect(person.label == "Only you" && !person.isOpen)
            t.expectEqual(person.summary, "Only you can answer it: no agent can.")
            let addressed = AudienceWords.said(snapshot, addressee: "shop/release")
            t.expect(addressed.label == "Addressed" && !addressed.isOpen)
            t.expectEqual(addressed.summary, "Only shop/release or you can answer it.")
            t.expectEqual(AudienceWords.said(.init(requested: .humanOnly, effective: .humanOnly), addressee: "shop/release").summary,
                          "Addressed to shop/release. Only you can answer it: no agent can.")
            let capped = AudienceWords.said(.init(requested: .anyone, effective: .notCreator, source: .cap), creator: "qa")
            t.expectEqual(capped.note, "The project narrowed it from Anyone to Anyone except who asked.")
            t.expect(AudienceWords.said(.init(requested: .anyone, effective: .humanOnly, source: .governed)).note?.contains("your own leave") == true)
        },
        // theirs: ui/src/lib/interaction-audience.test.ts › describeAttentionResolverAudience › stays silent rather than guessing a policy client-side
        TestCase("A-U05 on the row and the page: a pending request's rule travels with it and is said") { t in
            let events = [R.ev(0, .created(R.item("q", .question, role: "qa")))]
            let said = AudienceWords.said(.init(requested: .notCreator, effective: .notCreator), creator: "qa")
            let row = rows(events) { $0.request = { _ in RequestFacts(kind: "ask_user_questions", state: "pending", mayAnswer: said) } }.first
            t.expectEqual(row.flatMap(InboxClose.mayAnswer), "Anyone but qa can answer it: you, or another agent.")
            let list = InboxList(rows: row.map { [$0] } ?? [], looking: .init(), now: R.at(1))
            t.expect(row.map { list.line($0).under.contains("Anyone but qa can answer") } == true, row.map { list.line($0).under } ?? "")
            let done = rows(events) { $0.request = { _ in RequestFacts(kind: "ask_user_questions", state: "answered", mayAnswer: said) } }.first
            t.expectNil(done.flatMap(InboxClose.mayAnswer), "said while it waits")
        },
        // theirs: server/src/__tests__/attention-excerpt.test.ts › attention card excerpts › keeps #, - and _ inside words and numbers
        // theirs: server/src/__tests__/attention-excerpt.test.ts › attention card excerpts › still removes headings, quotes, bullets, rules, emphasis and code
        TestCase("A-A26 the card's detail: its excerpt on the row, markdown away, snake_case kept; its pictures counted; a title said twice is said once") { t in
            var item = R.item("d", .question)
            item.detail = "## Plan\n**in-review** (#2) snake_case and `code` and [a link](https://example.com)"
            let row = rows([R.ev(0, .created(item))]) { $0.files = { _ in [ItemFile(id: "a.png", name: "front.png", type: "image/png", bytes: 1), ItemFile(id: "b.jpg", name: "back.JPG", type: "image/jpeg", bytes: 1)] } }.first
            t.expectEqual(row?.facts?.excerpt, "Plan in-review (#2) snake_case and code and a link")
            t.expectEqual(row?.facts?.images, ["front.png", "back.JPG"])
            let list = InboxList(rows: row.map { [$0] } ?? [], looking: .init(), now: R.at(1))
            t.expectEqual(row.map { list.line($0).excerpt }, "Plan in-review (#2) snake_case and code and a link")
            t.expect(row.map { list.line($0).under.contains("2 pictures") } == true)
            // Its page draws the words as the agent wrote them, markdown and all; a plain sentence stays plain.
            t.expect(row.map { InboxItem.isMarkdown($0.detail ?? "") } == true)
            t.expect(!InboxItem.isMarkdown("Two drafts, 12 and 9 names."))
            t.expect(!InboxItem.isMarkdown("use snake_case_name and 3 * 4 = 12 (#2)"))
            t.expect(InboxItem.isMarkdown("- one\n- two"))
            var same = R.item("s", .question)
            same.detail = "s"
            let plain = rows([R.ev(0, .created(same))]).first
            t.expectNil(plain.map { InboxList(rows: [$0], looking: .init(), now: R.at(1)).line($0).excerpt } ?? nil)
        },
        // The 3.0.99 retest (97): a review asked as verdicts showed the terminal's instructions on its row.
        TestCase("97: a request's row says its own words, never the terminal's instructions written for the agent") { t in
            var item = R.item("rv", .question)
            item.detail = "· CIAO.md (project root, one line: ciao)\n\nNo app draws this yet: answer it in a terminal, with «…» filled in, or say it in words.\n"
                + "One verdict each: approve, reject: lampd item respond --item 'rv' --response '{}'"
            let row = rows([R.ev(0, .created(item))]).first
            t.expectEqual(row?.facts?.excerpt, "CIAO.md (project root, one line: ciao)")
            var bare = R.item("rw", .question)
            bare.detail = "No app draws this yet: answer it in a terminal.\nlampd item respond --item 'rw'"
            t.expectNil(rows([R.ev(0, .created(bare))]).first?.facts?.excerpt, "nothing of its own to say")
        },
        // theirs: server/src/services/attention.ts#issueImageMap at dadbc495 (the issue's attachments whose type is image/*, oldest first, at most DETAIL_IMAGE_LIMIT)
        TestCase("A-A26 the pictures on a card are the ones kept on its machine, at most three, named as their message named them; names only asked of the person are none") { t in
            var item = R.item("d", .question)
            item.slots = ["front.png", "notes.txt", "back.JPG"]
            let asked = rows([R.ev(0, .created(item))]).first
            t.expectNil(asked?.facts?.pictures, "asked of the person, not attached")
            t.expectNil(asked?.facts?.images)
            t.expect(asked.map { !InboxList(rows: [$0], looking: .init(), now: R.at(1)).line($0).under.contains("picture") } == true,
                     asked.map { InboxList(rows: [$0], looking: .init(), now: R.at(1)).line($0).under } ?? "")
            let said = ItemMessage(id: "m", by: "you", text: "", at: R.at(1), device: "mac", files: [ItemFile(id: file(2).id, name: "counter.png", type: "image/png", bytes: 10)], what: "files")
            let events = [R.ev(0, .created(R.item("d", .question))), R.ev(1, .said(item: "d", message: said, back: nil))]
            let kept = rows(events) { $0.files = { _ in [file(1), file(2), file(3), file(4)] } }.first
            t.expectEqual(kept?.facts?.pictures?.map(\.id), [file(1).id, file(2).id, file(3).id])
            t.expectEqual(kept?.facts?.pictures?.map(\.name), [file(1).name, "counter.png", file(3).name])
            t.expectEqual(kept?.facts?.images, [file(1).name, "counter.png", file(3).name])
            t.expectEqual(kept?.facts?.pictureCount, 4)
            t.expect(kept.map { InboxList(rows: [$0], looking: .init(), now: R.at(2)).line($0).under.contains("4 pictures") } == true,
                     kept.map { InboxList(rows: [$0], looking: .init(), now: R.at(2)).line($0).under } ?? "")
            let two = rows(events) { $0.files = { _ in [file(1), file(2)] } }.first
            t.expectNil(two?.facts?.pictureCount, "said only past what is drawn")
            t.expect(two.map { InboxList(rows: [$0], looking: .init(), now: R.at(2)).line($0).under.contains("2 pictures") } == true)
            // A machine that says nothing of its files: the conversation's own pictures.
            let thread = rows(events).first
            t.expectEqual(thread?.facts?.pictures?.map(\.name), ["counter.png"])
        },
        TestCase("A-U11 one group a task while any of what it asks is open, «N left», gone with the last; receipts a day old are faint, not gone") { t in
            func row(_ id: String, task: String?) -> RegistroInboxJSON.RowPayload {
                var row = rows([R.ev(0, .created(R.item(id, .question)))]).first!
                row.facts?.task = task
                return row
            }
            var view = InboxView()
            view.grouping = .task
            let desk = InboxGroups(now: R.at(1), calendar: .current)
            let three = desk.groups([row("a", task: "t1"), row("b", task: "t1"), row("c", task: nil), row("d", task: "t2")], view)
            t.expectEqual(three.map(\.title), ["Task t1 · 2 left", "Task t2 · 1 left", "About no task"])
            let one = desk.groups([row("b", task: "t1"), row("c", task: nil)], view)
            t.expectEqual(one.map(\.title), ["Task t1 · 1 left", "About no task"])
            t.expectEqual(desk.groups([row("c", task: nil)], view).map(\.title), ["About no task"], "gone with the last")
            t.expectEqual(InboxView.Grouping.task.label, "Task")
        },
        TestCase("A-U17 a late, older read of a machine never takes the place of a newer one; one with no sequence is an older lampd's, taken") { t in
            let asked = R.ev(0, .created(R.item("q", .question)))
            let older = RegistroInboxJSON.payload(RegistroInbox(state: RegistroState(events: [asked]), context: .init(now: R.at(1), heartbeat: R.at(1))))
            let answered = RegistroInboxJSON.payload(RegistroInbox(state: RegistroState(events: [asked, R.ev(1, .answered(item: "q", option: nil, text: "yes", seq: nil, device: "mac", version: nil))]),
                                                                    context: .init(now: R.at(2), heartbeat: R.at(2))))
            t.expectEqual(older.seq, 1); t.expectEqual(answered.seq, 2)
            t.expect(RegistroInboxJSON.newer(answered, than: older))
            t.expect(!RegistroInboxJSON.newer(older, than: answered), "the answered row does not come back")
            t.expect(RegistroInboxJSON.newer(answered, than: answered), "the same read again is taken")
            var legacy = older
            legacy.seq = nil
            t.expect(RegistroInboxJSON.newer(legacy, than: answered) && RegistroInboxJSON.newer(older, than: nil))
        },
        // After doc/TOASTS.md: personal involvement only, never the one on screen.
        TestCase("A-U19 told of what is addressed to the person, new, once; not on the first look, not the one on screen, not a role's question") { t in
            func row(_ id: String, _ why: String?) -> RegistroInboxJSON.RowPayload {
                var row = rows([R.ev(0, .created(R.item(id, .question)))]).first!
                row.facts?.whyYou = why
                return row
            }
            var toasts = InboxToasts()
            t.expectEqual(toasts.arrived([row("a", "addressee")], onScreen: nil).map(\.id), [], "the first look is not news")
            let next = [row("a", "addressee"), row("b", "addressee"), row("c", "escalation_owner"), row("d", "reviewer"), row("e", "assignee")]
            t.expectEqual(toasts.arrived(next, onScreen: "e").map(\.id), ["b", "d"])
            t.expectEqual(toasts.arrived(next, onScreen: nil).map(\.id), [], "once")
            t.expectEqual(toasts.arrived([row("a", "addressee")], onScreen: nil).map(\.id), [])
            t.expectEqual(toasts.arrived([row("a", "addressee"), row("b", "addressee")], onScreen: nil).map(\.id), ["b"], "back in To do: news again")
        },
    ])
}
