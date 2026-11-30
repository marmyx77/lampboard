import Foundation
import LampBoardCore
import TestKit

/// The five kinds of request: read, refused, answered (A-I01 to A-I07, A-I25). Cases of
/// Paperclip's `packages/shared/src/issue-thread-interactions.test.ts` (sh), the service's
/// (svc), `question-interaction-answers`, `question-validation-pattern`,
/// `question-response-delivery` and `item-verdict-links`, by line.
enum RequestSuite {

    static func json(_ text: String) -> Engine.JSON { (try? JSONDecoder().decode(Engine.JSON.self, from: Data(text.utf8))) ?? .null }
    static func read(_ text: String, strict: Bool = true) -> (request: ItemRequest?, problems: [RequestProblem]) { ItemRequest.read(json(text), strict: strict) }
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func form(_ questions: String, more: String = "") -> String {
        #"{"kind":"ask_user_questions","payload":{"version":1,"questionSet":{"schema":"lampboard.question_set.v1"\#(more),"questions":[\#(questions)]}}}"#
    }
    static func confirm(_ fields: String, _ more: String = "") -> String {
        #"{"kind":"request_confirmation"\#(more),"payload":{"version":1\#(fields)}}"#
    }
    static func boxes(_ fields: String) -> String { #"{"kind":"request_checkbox_confirmation","payload":{"version":1,"prompt":"Which files?"\#(fields)}}"# }
    static func verdicts(_ fields: String) -> String { #"{"kind":"request_item_verdicts","payload":{"version":1,"prompt":"Review these."\#(fields)}}"# }

    /// The problems of a text hold this sentence.
    static func refuses(_ t: Assertions, _ text: String, _ sentence: String) {
        let got = read(text)
        t.expect(got.request == nil && got.problems.contains { $0.description.contains(sentence) }, "«\(sentence)» not in \(got.problems)")
    }

    static func take(_ text: String, _ response: String, earlier: Engine.JSON? = nil) -> ItemRequest.Answered {
        guard let request = read(text).request else { return .refused(read(text).problems) }
        return request.take(json(response), by: "iphone", at: t0, earlier: earlier)
    }
    static func outcome(_ a: ItemRequest.Answered) -> RequestOutcome? { if case .taken(let o, _) = a { return o }; return nil }
    static func why(_ a: ItemRequest.Answered) -> String { if case .refused(let p) = a { return p.map(\.description).joined(separator: "\n") }; return "" }
    static func fields(_ j: Engine.JSON?) -> [String: Engine.JSON] { if case .object(let f)? = j { return f }; return [:] }

    static let mixed = form("""
    {"id":"repo","prompt":"Repository URL?","required":true,"answerMode":"text","textValidation":{"minLength":1}},
    {"id":"scope","prompt":"Review scope?","required":true,"answerMode":"single_select","options":[{"id":"all","label":"All changes","recommended":true},{"id":"selected","label":"Selected changes"}]},
    {"id":"hosting","prompt":"Preview hosting?","required":false,"answerMode":"multi_select","options":[{"id":"existing","label":"Existing host"},{"id":"new","label":"New host"}],"customAnswer":{"enabled":true}}
    """)
    static let boxed = boxes(#","options":[{"id":"file-a","label":"a.txt"},{"id":"file-b","label":"b.txt","description":"Generated build output"},{"id":"file-c","label":"c.txt"}],"defaultSelectedOptionIds":["file-a"],"maxSelected":2"#)
    static let three = verdicts(#","items":[{"id":"api","label":"API route"},{"id":"docs","label":"Docs"},{"id":"tests","label":"Tests"}]"#)

    static let suite = TestSuite("The agents' requests", reading + answering + words)

    // MARK: read

    static let reading: [TestCase] = [

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › derives every legacy question from a complete mixed canonical form
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › normalizes a canonical-only mixed question form at the HTTP boundary
        TestCase("sh :21 and routes :847: a mixed form is read whole: text, one, many, a written alternative") { t in
            guard let request = read(mixed).request, case .questions(let set) = request.payload else { return t.fail("\(read(mixed).problems)") }
            t.expectEqual(set.questions.map(\.id), ["repo", "scope", "hosting"])
            t.expectEqual(set.questions.map(\.mode), [.text, .single, .multi])
            t.expectEqual(set.questions.map(\.required), [true, true, false])
            t.expectEqual(set.questions.map { $0.custom != nil }, [false, false, true])
            t.expectEqual(set.questions[1].options.map(\.recommended), [true, false])
            t.expectEqual(set.questions[0].validation?.minLength, 1)
            t.expectEqual(request.continuation, .wakeAssignee)
        },

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › rejects canonical-only forms with invalid modes or missing questions
        TestCase("sh :41: no questions, a text question with options, no form at all: each refused, with where") { t in
            refuses(t, form(""), "payload.questionSet.questions: needs at least 1")
            refuses(t, form(#"{"id":"repo","prompt":"R?","required":true,"answerMode":"text","options":[{"id":"a","label":"A"}]}"#), "text questions cannot define options")
            refuses(t, #"{"kind":"ask_user_questions","payload":{"version":1}}"#, "payload.questionSet: is needed")
            refuses(t, form(#"{"id":"q","prompt":"Q?","required":true,"answerMode":"single_select"}"#), "select questions require options")
        },

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › preserves canonical display whitespace while deriving trimmed storage fields
        TestCase("sh :49: a label's and a prompt's spaces are kept as written, and shown trimmed") { t in
            let text = form(#"{"id":"scope","prompt":"  Review scope? \n","required":true,"answerMode":"single_select","options":[{"id":"all","label":" All changes "}]}"#)
            guard let request = read(text).request, case .questions(let set) = request.payload else { return t.fail("not read") }
            t.expectEqual(set.questions[0].prompt, "  Review scope? \n")
            t.expectEqual(set.questions[0].options[0].label, " All changes ")
            t.expectEqual(set.questions[0].options[0].name, "All changes")
            t.expectEqual(request.heading, "Review scope?")
            t.expectEqual(request.plainOptions.map(\.label), ["All changes"])
        },

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › rejects dual choice forms that disagree about written alternatives
        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › rejects creation of a form that hides required questions, while retaining historical readability
        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › rejects conflicting canonical %s at creation
        TestCase("sh :61, :354, :369: one form only; a second one beside it, partial or at odds, is refused whole") { t in
            // Theirs takes two forms and compares them. Here there is one: nothing can hide a required question.
            for extra in [#""questions":[{"id":"scope","prompt":"S?","required":true,"selectionMode":"single","options":[]}]"#, #""questions":[]"#] {
                let text = mixed.replacingOccurrences(of: #""payload":{"version":1,"#, with: #""payload":{"version":1,\#(extra),"#)
                refuses(t, text, "payload.questions: is not a field here")
                t.expect(read(text, strict: false).request != nil, "read back, what it does not know is let be")
            }
        },

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › defines canonical resolver policies and normalizes compatibility aliases
        // Changed on 30 November (D400): who else may answer is `resolverPolicy`, the three of theirs;
        // `resolver` of before is still only `person`, and their deprecated aliases are not taken.
        TestCase("sh :74 and the aliases: resolverPolicy is one of the three; resolver is person; any other is refused") { t in
            t.expect(read(confirm(#","prompt":"Proceed?""#, #","resolver":"person""#)).request != nil, "person")
            for policy in ResolverPolicy.allCases {
                t.expectEqual(read(confirm(#","prompt":"Proceed?""#, #","resolverPolicy":"\#(policy.rawValue)""#)).request?.resolverPolicy, policy)
            }
            for who in ["anyone", "not_creator", "board_or_agents", "ceo"] {
                refuses(t, confirm(#","prompt":"Proceed?""#, #","resolver":"\#(who)""#), "who else may answer is resolverPolicy")
            }
            for alias in ["board_or_agents", "board_only", "ceo"] {
                refuses(t, confirm(#","prompt":"Proceed?""#, #","resolverPolicy":"\#(alias)""#), "is one of anyone, not_creator, human_only")
            }
        },

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › retains canonical runner question sets without narrowing their public bounds
        TestCase("sh :316: a form keeps its bounds: sixty-four questions, a hundred and twenty-eight options, a hundred thousand characters") { t in
            func questions(_ n: Int) -> String { (0..<n).map { #"{"id":"q\#($0)","prompt":"Q?","required":false,"answerMode":"text"}"# }.joined(separator: ",") }
            t.expect(read(form(questions(64))).request != nil, "64")
            refuses(t, form(questions(65)), "takes at most 64")
            func options(_ n: Int) -> String { (0..<n).map { #"{"id":"o\#($0)","label":"L"}"# }.joined(separator: ",") }
            func one(_ n: Int) -> String { form(#"{"id":"q","prompt":"Q?","required":true,"answerMode":"single_select","options":[\#(options(n))]}"#) }
            t.expect(read(one(128)).request != nil, "128")
            refuses(t, one(129), "takes at most 128")
            func initial(_ n: Int, mode: String = "text") -> String { form(#"{"id":"q","prompt":"Q?","required":true,"answerMode":"\#(mode)","initialText":"\#(String(repeating: "è", count: n))"}"#) }
            t.expect(read(initial(100_000)).request != nil, "100 000 as the person counts them")
            refuses(t, initial(100_001), "longer than 100000")
            refuses(t, initial(3, mode: "single_select"), "only text questions can define initial text")
            refuses(t, form(#"{"id":"q","prompt":"A","required":true,"answerMode":"text"},{"id":"q","prompt":"B","required":true,"answerMode":"text"}"#), "question ids must be unique")
        },

        TestCase("a form's rules are checked when it is written: bounds the wrong way, a pattern that is none") { t in
            func rule(_ r: String) -> String { form(#"{"id":"q","prompt":"Q?","required":true,"answerMode":"text","textValidation":{\#(r)}}"#) }
            refuses(t, rule(#""minLength":4,"maxLength":3"#), "minLength cannot exceed maxLength")
            refuses(t, rule(#""minimum":4,"maximum":3"#), "minimum cannot exceed maximum")
            refuses(t, rule(#""pattern":"(""#), "pattern must be a valid regular expression")
            refuses(t, form(#"{"id":"q","prompt":"Q?","required":true,"answerMode":"text","customAnswer":{"enabled":true}}"#), "text questions cannot define customAnswer")
        },

        TestCase("every problem is told, each with its place, and a field nobody knows is one") { t in
            let text = #"{"kind":"request_confirmation","titel":"x","payload":{"version":2,"prompt":"","acceptLabel":7}}"#
            let places = read(text).problems.map(\.path)
            t.expectEqual(Set(places), ["titel", "payload.version", "payload.prompt", "payload.acceptLabel"])
            t.expectEqual(read("[]").problems.map(\.message), ["an object is needed"])
            refuses(t, #"{"kind":"telegram","payload":{}}"#, "kind: is one of ask_user_questions, request_confirmation")
        },

        TestCase("a length is what is on the page: marks on one letter count, as theirs do, and so does every unit") { t in
            let marks = "a" + String(repeating: "\u{301}", count: 300)
            refuses(t, confirm(#","prompt":"Go?""#, #","title":"\#(marks)""#), "title: is longer than 240")
            refuses(t, boxes(#","options":[{"id":"x","label":"\#(marks)"}]"#), "label: is longer than 120")
            refuses(t, boxes(#","options":[{"id":"x","label":"X"}],"defaultSelectedOptionIds":["\#(marks)"]"#), "is text of at most 120")
            // Zod's max counts code points: an emoji is one, outside the form (verifier three, zod 4.6.7).
            t.expect(read(boxes(#","options":[{"id":"x","label":"\#(String(repeating: "\u{1F600}", count: 120))"}]"#)).request != nil, "120 emoji are 120")
            refuses(t, boxes(#","options":[{"id":"x","label":"\#(String(repeating: "\u{1F600}", count: 121))"}]"#), "label: is longer than 120")
            t.expect(read(confirm(#","prompt":"Go?""#, #","title":"\#(String(repeating: "\u{1F44D}", count: 240))""#)).request != nil, "240 thumbs up, 480 units")
            refuses(t, confirm(#","prompt":"Go?""#, #","title":"\#(String(repeating: "\u{1F44D}", count: 241))""#), "title: is longer than 240")
            t.expect(read(confirm(#","prompt":"\#(String(repeating: "\u{1F44D}", count: 1000))""#)).request != nil, "a prompt of 1000")
            // The form's own fields are maxStringLength's: its units as well (text.ts).
            t.expect(read(form(#"{"id":"\#(String(repeating: "\u{1F600}", count: 80))","prompt":"P","required":true,"answerMode":"text"}"#)).request != nil, "a form's id, in the same units")
            refuses(t, form(#"{"id":"\#(String(repeating: "\u{1F600}", count: 81))","prompt":"P","required":true,"answerMode":"text"}"#), "id: is longer than 160")
            refuses(t, confirm(#","prompt":"Go?","detailsMarkdown":"\#(String(repeating: "\u{1F600}", count: 20_001))""#), "detailsMarkdown: is longer than 20000")
            t.expect(read(confirm(#","prompt":"Go?","detailsMarkdown":"\#(String(repeating: "\u{1F600}", count: 20_000))""#)).request != nil, "20000 emoji")
            for (space, kept) in [("\u{200B}", true), ("\u{0085}", true), ("\u{FEFF}", false)] {
                let got = read(confirm(#","prompt":"\#(space)Go?\#(space)""#)).request
                if case .confirmation(let ask)? = got?.payload { t.expectEqual(ask.prompt.unicodeScalars.first == space.unicodeScalars.first, kept, "\(space.unicodeScalars.first!.value)") } else { t.fail("not read") }
            }
            let bound = form(#"{"id":"v","prompt":"V?","required":true,"answerMode":"text","textValidation":{"maxLength":3}}"#)
            t.expect(why(take(bound, #"{"answers":[{"questionId":"v","otherText":"\#(marks)"}]}"#)).contains("takes at most 3"), "an answer too")
        },

        TestCase("null is no yes and no no; an id, a label or a question of spaces is none") { t in
            refuses(t, confirm(#","prompt":"Go?","rejectRequiresReason":null"#), "rejectRequiresReason: is true or false")
            refuses(t, boxes(#","options":[{"id":"x","label":"X"}],"allowDeclineReason":null"#), "allowDeclineReason: is true or false")
            for question in [#"{"id":"  ","prompt":"P","required":true,"answerMode":"text"}"#, #"{"id":"q","prompt":"  ","required":true,"answerMode":"text"}"#,
                             #"{"id":"q","prompt":"P","required":true,"answerMode":"single_select","options":[{"id":" ","label":"A"}]}"#,
                             #"{"id":"q","prompt":"P","required":true,"answerMode":"single_select","options":[{"id":"a","label":" "}]}"#] { refuses(t, form(question), "is empty") }
            refuses(t, boxes(#","options":[{"id":"x","label":"  "}]"#), "label: is empty")
        },

        TestCase("a written alternative is said to be there, and whether a question is needed is said") { t in
            let one = #""id":"q","prompt":"P","answerMode":"single_select","options":[{"id":"a","label":"A"}]"#
            refuses(t, form(#"{\#(one),"required":true,"customAnswer":{"enabled":false}}"#), "enabled: is true, or there is no customAnswer")
            refuses(t, form(#"{\#(one)}"#), "required: is needed")
        },

        TestCase("the fields every kind shares keep their limits") { t in
            func with(_ f: String) -> String { confirm(#","prompt":"P?""#, f) }
            func long(_ n: Int) -> String { String(repeating: "x", count: n) }
            t.expect(read(with(#","title":"\#(long(240))","summary":"\#(long(1000))","idempotencyKey":"\#(long(255))""#)).request != nil, "at the limit")
            refuses(t, with(#","title":"\#(long(241))""#), "title: is longer than 240")
            refuses(t, with(#","summary":"\#(long(1001))""#), "summary: is longer than 1000")
            refuses(t, with(#","idempotencyKey":"\#(long(256))""#), "idempotencyKey: is longer than 255")
            refuses(t, with(#","continuationPolicy":"wake_everyone""#), "continuationPolicy: is one of none, wake_assignee, wake_assignee_on_accept")
            t.expectEqual(read(with(#","continuationPolicy":"wake_assignee_on_accept""#)).request?.continuation, .wakeAssigneeOnAccept)
        },

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › parses request_confirmation payloads with default no-wake continuation
        TestCase("sh :103: a confirmation, whole, and with no wake of its own") { t in
            let text = confirm(#","prompt":"Apply this plan?","acceptLabel":"Apply","rejectLabel":"Revise","rejectRequiresReason":true,"rejectReasonLabel":"What needs to change?","declineReasonPlaceholder":"Optional","detailsMarkdown":"As it is.""#)
            guard let request = read(text).request, case .confirmation(let ask) = request.payload else { return t.fail("\(read(text).problems)") }
            t.expectEqual(request.continuation, Engine.Continuation.none)
            t.expectEqual([ask.prompt, ask.acceptLabel, ask.rejectLabel, ask.rejectReasonLabel], ["Apply this plan?", "Apply", "Revise", "What needs to change?"])
            t.expect(ask.rejectRequiresReason && ask.allowDeclineReason, "a reason is needed, and allowed")
            t.expect(request.plainOptions.isEmpty, "a no that needs a reason is not a button")
        },

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › rejects unsafe request_confirmation target hrefs
        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › rejects unsafe request_checkbox_confirmation target hrefs
        TestCase("sh :385 and :510: an address that a device of the person's does not open is refused") { t in
            // Theirs takes its own site's paths and fragments too: there is no such site here.
            for href in ["javascript:alert(1)", "data:text/html,hi", "//evil.example/path", "file:///tmp/x", "mailto:user@example.com",
                         "slack://channel?id=1", "vscode://file/tmp/x", "ftp://example.com/file", "/issues/1", "#plan"] {
                refuses(t, confirm(#","prompt":"P?","href":"\#(href)""#), "href must be an http(s) address")
                refuses(t, boxes(#","options":[{"id":"a","label":"A"}],"href":"\#(href)""#), "href must be an http(s) address")
                refuses(t, verdicts(#","items":[{"id":"a","label":"A","href":"\#(href)"}]"#), "href must be an http(s) address")
            }
            for href in ["https://example.com/checklist", "http://example.com/checklist"] {
                t.expect(read(confirm(#","prompt":"P?","href":"\#(href)""#)).request != nil, href)
            }
        },

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › parses request_checkbox_confirmation payloads with checkbox defaults
        TestCase("sh :423: checkboxes with their defaults") { t in
            let text = boxes(#","options":[{"id":"item-1","label":"Draft report"},{"id":"item-2","label":"Old screenshot","description":"Captured during QA."}],"defaultSelectedOptionIds":["item-2"],"minSelected":0,"maxSelected":2,"acceptLabel":"Archive selected""#)
            guard let request = read(text).request, case .checkbox(let box) = request.payload else { return t.fail("not read") }
            t.expectEqual(request.continuation, .wakeAssignee)
            t.expectEqual(box.defaults, ["item-2"])
            t.expectEqual([box.minSelected, box.maxSelected], [0, 2])
            t.expect(box.ask.allowDeclineReason, "allowed unless said")
        },

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › rejects invalid request_checkbox_confirmation option references and bounds
        TestCase("sh :459: options twice, a default that is none, bounds that cannot hold") { t in
            let two = #","options":[{"id":"item-1","label":"A"},{"id":"item-2","label":"B"}]"#
            refuses(t, boxes(#","options":[{"id":"item-1","label":"A"},{"id":"item-1","label":"B"}]"#), "Option ids must be unique within one checkbox confirmation")
            refuses(t, boxes(two + #","defaultSelectedOptionIds":["missing"]"#), "defaultSelectedOptionIds must reference existing option ids")
            refuses(t, boxes(two + #","defaultSelectedOptionIds":["item-1"],"minSelected":2"#), "defaultSelectedOptionIds must satisfy minSelected")
            refuses(t, boxes(two + #","minSelected":2,"maxSelected":1"#), "maxSelected must be greater than or equal to minSelected")
            refuses(t, boxes(two + #","maxSelected":3"#), "maxSelected cannot exceed the option count")
            refuses(t, boxes(two + #","defaultSelectedOptionIds":["item-1","item-2"],"maxSelected":1"#), "defaultSelectedOptionIds cannot exceed maxSelected")
            refuses(t, boxes(two + #","defaultSelectedOptionIds":["item-1","item-1"]"#), "defaultSelectedOptionIds must be unique")
            refuses(t, boxes(two + #","minSelected":3"#), "minSelected cannot exceed the option count")
            refuses(t, boxes(two + #","minSelected":0.5"#), "minSelected: is a whole number")
            refuses(t, boxes(two + #","minSelected":"1""#), "minSelected: is a whole number")
        },

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › parses request_item_verdicts payloads with defaults
        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › accepts request_item_verdicts defer when enabled explicitly
        TestCase("sh :550 and :574: verdicts with their defaults, and defer when it is enabled") { t in
            guard let request = read(three).request, case .verdicts(let list) = request.payload else { return t.fail("not read") }
            t.expectEqual(list.verdicts, [.approve, .reject])
            t.expectEqual(list.reasonOn, [.reject])
            t.expect(list.allowBulkApprove, "in bulk unless said")
            t.expectEqual(request.continuation, .wakeAssignee)
            let more = verdicts(#","items":[{"id":"api","label":"API"}],"verdicts":["approve","reject","defer"],"requireReasonOn":["reject","defer"]"#)
            guard case .verdicts(let with)? = read(more).request?.payload else { return t.fail("not read") }
            t.expectEqual(with.reasonOn, [.reject, .defer])
        },

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › rejects invalid request_item_verdicts item and reason references
        TestCase("sh :595: no things, a thing twice, two hundred and one, a reason on a verdict that is not there") { t in
            refuses(t, verdicts(#","items":[]"#), "needs at least 1")
            refuses(t, verdicts(#","items":[{"id":"api","label":"A"},{"id":"api","label":"B"}]"#), "Item ids must be unique within one item verdict request")
            func things(_ n: Int) -> String { (0..<n).map { #"{"id":"i\#($0)","label":"L"}"# }.joined(separator: ",") }
            t.expect(read(verdicts(#","items":[\#(things(200))]"#)).request != nil, "200")
            refuses(t, verdicts(#","items":[\#(things(201))]"#), "takes at most 200")
            refuses(t, verdicts(#","items":[{"id":"a","label":"A"}],"requireReasonOn":["defer"]"#), "requireReasonOn must reference enabled verdicts")
            refuses(t, verdicts(#","items":[{"id":"a","label":"A"}],"verdicts":["approve","defer"]"#), "verdicts must include approve and reject")
        },

        // theirs: ui/src/lib/item-verdict-links.test.ts › review output links › pins the exact document owner and revision ahead of a supplied display URL
        // theirs: ui/src/lib/item-verdict-links.test.ts › review output links › opens the immutable attachment in its owning task
        // theirs: ui/src/lib/item-verdict-links.test.ts › review output links › keeps safe legacy links and rejects unsafe custom URLs
        TestCase("item-verdict-links :6, :11, :15: a thing's link is a safe address of the person's, or nothing") { t in
            // Their two bound targets are their documents and attachments (A-I09); what is left of the rule is that nothing unsafe is opened.
            let text = verdicts(#","items":[{"id":"a","label":"A","href":"https://example.com/v2"},{"id":"b","label":"B"}]"#)
            guard case .verdicts(let list)? = read(text).request?.payload else { return t.fail("not read") }
            t.expectEqual(list.things.map(\.href), ["https://example.com/v2", nil])
            refuses(t, verdicts(#","items":[{"id":"legacy","label":"L","href":"javascript:alert(1)"}]"#), "items[0].href: href must be an http(s) address")
        },

        TestCase("proposed tasks: a tree with its parents there, no key twice and no task its own ancestor") { t in
            func tasks(_ list: String) -> String { #"{"kind":"suggest_tasks","payload":{"version":1,"tasks":[\#(list)]}}"# }
            t.expect(read(tasks(#"{"clientKey":"root","title":"R"},{"clientKey":"child","parentClientKey":"root","title":"C"}"#)).request != nil, "a tree")
            refuses(t, tasks(#"{"clientKey":"a","title":"A"},{"clientKey":"a","title":"B"}"#), "clientKey must be unique within one request")
            refuses(t, tasks(#"{"clientKey":"a","parentClientKey":"z","title":"A"}"#), "z is not one of these tasks")
            refuses(t, tasks(#"{"clientKey":"a","parentClientKey":"b","title":"A"},{"clientKey":"b","parentClientKey":"a","title":"B"}"#), "a task is its own ancestor")
            refuses(t, tasks(""), "needs at least 1")
        },
    ]

    // MARK: answered

    static let answering: [TestCase] = [

        // theirs: packages/shared/src/validators/approval.test.ts › approval validators › passes real line breaks through unchanged
        // theirs: packages/shared/src/validators/approval.test.ts › approval validators › accepts null and omitted optional decision notes
        // theirs: packages/shared/src/validators/approval.test.ts › approval validators › normalizes escaped line breaks in approval comments and decision notes
        TestCase("a note keeps its line breaks, and has those that came written out, unless it has its own; none is none") { t in
            func reason(_ written: String) -> Engine.JSON? { fields(outcome(take(confirm(#","prompt":"Go?""#), #"{"decision":"reject"\#(written)}"#))?.result)["reason"] }
            t.expectEqual(reason(#","reason":"Looks good\n\nApproved.""#), .string("Looks good\n\nApproved."))
            t.expectEqual(reason(#","reason":"Decision\\r\\nRevise.\\nMore\\rEnd""#), .string("Decision\nRevise.\nMore\nEnd"))
            t.expectEqual(reason(#","reason":"Own\nand C:\\new""#), .string("Own\nand C:\\new"))
            for none in ["", #","reason":null"#] { t.expectEqual(reason(none), nil, none) }
        },

        TestCase("sent back for changes: with what to change, once, and the same again is no harm; a yes or a no may still come; only a confirmation and a list") { t in
            for text in [confirm(#","prompt":"Go?""#), boxed] {
                t.expect(why(take(text, #"{"decision":"revise"}"#)).contains("say what to change"), text)
                let back = outcome(take(text, #"{"decision":"revise","reason":"Shorter"}"#))
                t.expectEqual([back?.event.map { "\($0)" } ?? "none", "\(back?.resolved ?? [])"], ["none", #"["revision_requested"]"#])
                t.expect(back?.words.hasPrefix("Changes asked, no yes and no no:") == true && back?.words.hasSuffix("Reason: Shorter") == true, back?.words ?? "")
                t.expectEqual(outcome(take(text, #"{"decision":"revise","reason":"Shorter"}"#, earlier: back?.result))?.resolved, [])
                t.expect(why(take(text, #"{"decision":"revise","reason":"Longer"}"#, earlier: back?.result)).contains("asked already"), "another")
                t.expectEqual(outcome(take(text, #"{"decision":"accept"}"#, earlier: back?.result))?.event, .accept)
                t.expectEqual(outcome(take(text, #"{"decision":"reject"}"#, earlier: back?.result))?.event, .reject)
            }
            let work = #"{"kind":"suggest_tasks","payload":{"version":1,"tasks":[{"clientKey":"a","title":"First"}]}}"#
            for text in [work, three] { t.expect(outcome(take(text, #"{"decision":"revise","reason":"x"}"#)) == nil, text) }
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › persists and answers a canonical-only mixed question form
        TestCase("svc :309: a mixed form answered: what is needed is needed, and all of it is one answer") { t in
            t.expect(why(take(mixed, #"{"answers":[{"questionId":"repo","otherText":"https://example.com/repo"}]}"#)).contains("Question scope requires an answer"), "scope is needed")
            let out = outcome(take(mixed, #"{"answers":[{"questionId":"repo","otherText":"https://example.com/repo"},{"questionId":"scope","optionIds":["all"]},{"questionId":"hosting","optionIds":["existing","new"]}]}"#))
            t.expectEqual(out?.event, .answer)
            t.expectEqual(fields(out?.result)["answers"], json(#"[{"questionId":"repo","optionIds":[],"otherText":"https://example.com/repo"},{"questionId":"scope","optionIds":["all"]},{"questionId":"hosting","optionIds":["existing","new"]}]"#))
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › rejects canonical text and custom answers that violate constraints before resolution
        TestCase("svc :339: a written answer that breaks its rule is refused with the reason, before anything is resolved") { t in
            func one(_ rule: String) -> String { form(#"{"id":"value","prompt":"Value?","required":true,"answerMode":"text","textValidation":{\#(rule)}}"#) }
            func said(_ rule: String, _ text: String) -> ItemRequest.Answered { take(one(rule), #"{"answers":[{"questionId":"value","optionIds":[],"otherText":"\#(text)"}]}"#) }
            for (rule, bad, good) in [(#""minLength":3,"maxLength":4"#, ["ab", "abcde"], "abcd"),
                                      (#""inputType":"integer","minimum":2,"maximum":4"#, ["no", "3.5", "1", "5"], "3"),
                                      (#""inputType":"number","minimum":2,"maximum":4"#, ["Infinity", "1.9", "4.1", "nan"], "2.5")] {
                for text in bad { t.expect(outcome(said(rule, text)) == nil, "\(rule) took \(text)") }
                t.expectEqual(outcome(said(rule, good))?.event, .answer, "\(rule) \(good)")
            }
            t.expect(why(said(#""inputType":"integer","minimum":2"#, "1")).contains("takes 2 or more"), "it says why")
            for rule in [#""minimum":2"#, #""inputType":"text","minimum":2"#] { t.expectEqual(outcome(said(rule, "1"))?.event, .answer, "a text is no number to bound: \(rule)") }
            for edge in ["2", "4"] { t.expectEqual(outcome(said(#""inputType":"integer","minimum":2,"maximum":4"#, edge))?.event, .answer, "the bound itself: \(edge)") }
            let custom = form(#"{"id":"scope","prompt":"Scope?","required":true,"answerMode":"single_select","options":[{"id":"all","label":"All"}],"customAnswer":{"enabled":true},"textValidation":{"minLength":3}}"#)
            t.expect(why(take(custom, #"{"answers":[{"questionId":"scope","otherText":"ab"}]}"#)).contains("at least 3"), "a written alternative too")
            t.expectEqual(outcome(take(custom, #"{"answers":[{"questionId":"scope","otherText":"abc"}]}"#))?.event, .answer)
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › accepts existing custom-answer IDs in compatible dual forms
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › keeps historical pending written-answer paths usable with their text constraints
        TestCase("svc :368 and :381: a written alternative is taken where the question has one, and its rule holds") { t in
            let custom = form(#"{"id":"scope","prompt":"Scope?","required":true,"answerMode":"single_select","options":[{"id":"all","label":"All"}],"customAnswer":{"enabled":true},"textValidation":{"minLength":3}}"#)
            let out = outcome(take(custom, #"{"answers":[{"questionId":"scope","optionIds":[],"otherText":"  Specific files "}]}"#))
            t.expectEqual(fields(out?.result)["answers"], json(#"[{"questionId":"scope","optionIds":[],"otherText":"Specific files"}]"#))
            let closed = form(#"{"id":"scope","prompt":"Scope?","required":true,"answerMode":"single_select","options":[{"id":"all","label":"All"}]}"#)
            t.expect(why(take(closed, #"{"answers":[{"questionId":"scope","otherText":"Other"}]}"#)).contains("takes no written answer"), "none was offered")
        },

        TestCase("a pattern is never run here: it is handed to where it can be stopped") { t in
            let text = form(#"{"id":"value","prompt":"V?","required":true,"answerMode":"text","textValidation":{"pattern":"^(a+)+$"}}"#)
            guard case .taken(_, let checks) = take(text, #"{"answers":[{"questionId":"value","otherText":"\#(String(repeating: "a", count: 99_000))!"}]}"#) else { return t.fail("refused") }
            t.expectEqual(checks.map(\.pattern), ["^(a+)+$"])
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › persists validated answers for ask_user_questions interactions
        // theirs: server/src/services/issue-thread-interactions.test.ts › issueThreadInteractionService › answerQuestions normalizes duplicate option ids and persists answered results
        TestCase("svc :1485 and service :241: ids folded and in order, text kept, what is not there refused, twice refused") { t in
            let two = form("""
            {"id":"scope","prompt":"Choose the scope","required":true,"answerMode":"single_select","options":[{"id":"phase-1","label":"Phase 1"},{"id":"phase-2","label":"Phase 2"}],"customAnswer":{"enabled":true}},
            {"id":"extras","prompt":"Optional extras","required":false,"answerMode":"multi_select","options":[{"id":"docs","label":"Docs"},{"id":"tests","label":"Tests"}],"customAnswer":{"enabled":true}}
            """)
            let out = outcome(take(two, #"{"answers":[{"questionId":"extras","optionIds":["tests","docs","tests"],"otherText":"  Pair with release notes  "},{"questionId":"scope","optionIds":[],"otherText":"Custom Phase 1"}]}"#))
            t.expectEqual(fields(out?.result)["answers"], json(#"[{"questionId":"scope","optionIds":[],"otherText":"Custom Phase 1"},{"questionId":"extras","optionIds":["docs","tests"],"otherText":"Pair with release notes"}]"#))
            for (response, sentence) in [(#"{"answers":[{"questionId":"nope","optionIds":[]}]}"#, "Unknown questionId: nope"),
                                         (#"{"answers":[{"questionId":"scope","optionIds":["phase-9"]}]}"#, "Unknown optionId for question scope: phase-9"),
                                         (#"{"answers":[{"questionId":"scope","optionIds":["phase-1","phase-2"]}]}"#, "Question scope only allows one answer"),
                                         (#"{"answers":[{"questionId":"scope","optionIds":["phase-1"]},{"questionId":"scope","optionIds":["phase-1"]}]}"#, "Duplicate answer for questionId: scope"),
                                         (#"{"answers":[]}"#, "Question scope requires an answer")] {
                t.expect(why(take(two, response)).contains(sentence), "\(sentence): \(why(take(two, response)))")
            }
        },

        TestCase("a text answer keeps its spaces and lines; one that is only spaces is no answer") { t in
            let code = form(#"{"id":"code","prompt":"Code?","required":true,"answerMode":"text"}"#)
            let out = outcome(take(code, #"{"answers":[{"questionId":"code","otherText":"  if x:\n    y\n"}]}"#))
            t.expectEqual(fields(out?.result)["answers"], json(#"[{"questionId":"code","optionIds":[],"otherText":"  if x:\n    y\n"}]"#))
            t.expect(why(take(code, #"{"answers":[{"questionId":"code","otherText":"   "}]}"#)).contains("requires an answer"), "spaces alone")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › accepts request_confirmation interactions without creating child issues
        TestCase("svc :2327: a yes, a no, and a no that needs its reason") { t in
            let plain = confirm(#","prompt":"Apply this plan?""#)
            t.expectEqual(outcome(take(plain, #"{"decision":"accept"}"#))?.result, json(#"{"version":1,"outcome":"accepted"}"#))
            t.expectEqual(outcome(take(plain, #"{"decision":"reject"}"#))?.event, .reject)
            let strict = confirm(#","prompt":"Decline only with a reason?","rejectRequiresReason":true"#)
            for response in [#"{"decision":"reject"}"#, #"{"decision":"reject","reason":"  "}"#] {
                t.expect(why(take(strict, response)).contains("a reason is needed to say no"), response)
            }
            t.expectEqual(outcome(take(strict, #"{"decision":"reject","reason":"Too soon"}"#))?.result, json(#"{"version":1,"outcome":"rejected","reason":"Too soon"}"#))
            t.expect(!why(take(plain, #"{"decision":"maybe"}"#)).isEmpty, "neither")
            t.expect(!why(take(plain, #"{}"#)).isEmpty, "nothing said is not a yes")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › accepts request_checkbox_confirmation interactions with selected option ids
        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › accepts empty checkbox selections and rejects duplicate selected option ids
        TestCase("svc :2641 and sh :540: the ids chosen in the form's order; none is a choice; none said is the defaults") { t in
            t.expectEqual(outcome(take(boxed, #"{"decision":"accept","selectedOptionIds":["file-c","file-a"]}"#))?.result,
                          json(#"{"version":1,"outcome":"accepted","selectedOptionIds":["file-a","file-c"]}"#))
            t.expectEqual(fields(outcome(take(boxed, #"{"decision":"accept","selectedOptionIds":[]}"#))?.result)["selectedOptionIds"], .array([]))
            t.expectEqual(fields(outcome(take(boxed, #"{"decision":"accept"}"#))?.result)["selectedOptionIds"], json(#"["file-a"]"#))
            t.expect(why(take(boxed, #"{"decision":"accept","selectedOptionIds":["file-a","file-a"]}"#)).contains("selectedOptionIds must be unique"), "twice")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › enforces request_checkbox_confirmation selected option references and bounds
        TestCase("svc :2694: too few, not there, too many") { t in
            let text = boxes(#","options":[{"id":"one","label":"One"},{"id":"two","label":"Two"},{"id":"three","label":"Three"}],"defaultSelectedOptionIds":["one"],"minSelected":1,"maxSelected":2"#)
            for (ids, sentence) in [("[]", "Select at least 1 checkbox confirmation option(s)"), (#"["missing"]"#, "Unknown checkbox confirmation optionId: missing"),
                                    (#"["one","two","three"]"#, "Select no more than 2 checkbox confirmation option(s)")] {
                t.expect(why(take(text, #"{"decision":"accept","selectedOptionIds":\#(ids)}"#)).contains(sentence), sentence)
            }
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › submits request_item_verdicts partially and completes when all items are resolved
        TestCase("svc :2828: verdicts in two sittings; the first of a thing stands; all of them is the answer") { t in
            let first = outcome(take(three, #"{"verdicts":[{"id":"docs","verdict":"reject","reason":"Missing examples"}]}"#))
            t.expectNil(first?.event)
            t.expectEqual(first?.resolved, ["docs"])
            t.expectEqual(fields(first?.result)["complete"], .bool(false))
            let again = outcome(take(three, #"{"verdicts":[{"id":"docs","verdict":"reject"}]}"#, earlier: first?.result))
            t.expectEqual(again?.resolved, [], "said again, with no reason, it is no harm")
            t.expectEqual(again?.result, first?.result)
            // Theirs lets a second verdict go by in silence. One person answers here, who would take
            // it for written: it is refused, whole, with what stands.
            for other in [#"{"id":"docs","verdict":"approve"}"#, #"{"id":"docs","verdict":"reject","reason":"Another"}"#, #"{"id":"api","verdict":"approve"},{"id":"docs","verdict":"approve"}"#] {
                t.expect(why(take(three, #"{"verdicts":[\#(other)]}"#, earlier: first?.result)).contains("docs is judged already: reject"), other)
            }
            t.expectEqual(outcome(take(three, #"{"verdicts":[{"id":"docs","verdict":"reject","reason":"Missing examples"}]}"#, earlier: first?.result))?.resolved, [], "the very same")
            let done = outcome(take(three, #"{"verdicts":[{"id":"tests","verdict":"reject","reason":"No route coverage"},{"id":"api","verdict":"approve"}]}"#, earlier: first?.result))
            t.expectEqual(done?.event, .answer)
            t.expectEqual(done?.resolved, ["tests", "api"])
            let rows: [String] = { if case .array(let items)? = fields(done?.result)["items"] { return items.map { "\(fields($0)["id"]!) \(fields($0)["verdict"]!)" } }; return [] }()
            t.expectEqual(rows, [(#"string("api") string("approve")"#), (#"string("docs") string("reject")"#), (#"string("tests") string("reject")"#)], "in the list's order")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › enforces request_item_verdicts ids, enabled verdicts, and required reasons
        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › rejects duplicate request_item_verdicts submit ids
        TestCase("svc :2955 and sh :648: a thing that is not there, a verdict not enabled, no reason, the same thing twice") { t in
            for (v, sentence) in [(#"{"id":"missing","verdict":"approve"}"#, "Unknown item verdict id: missing"), (#"{"id":"api","verdict":"defer"}"#, "Verdict defer is not enabled"),
                                  (#"{"id":"docs","verdict":"reject"}"#, "A reason is required when verdict is reject"),
                                  (#"{"id":"api","verdict":"approve"},{"id":"api","verdict":"reject","reason":"No"}"#, "verdict item ids must be unique")] {
                t.expect(why(take(three, #"{"verdicts":[\#(v)]}"#)).contains(sentence), "\(sentence): \(why(take(three, #"{"verdicts":[\#(v)]}"#)))")
            }
        },

        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › accepts run-attributed agent item verdict results and rejects missing runs
        TestCase("sh :192: a verdict says who gave it: a device of the person's, and when") { t in
            let out = outcome(take(three, #"{"verdicts":[{"id":"api","verdict":"approve"}]}"#))
            guard case .array(let items)? = fields(out?.result)["items"] else { return t.fail("no items") }
            t.expectEqual(fields(items.first)["by"], .string("iphone"))
            t.expectEqual(fields(items.first)["at"], .string("2027-01-15T08:00:00Z"))
        },

        TestCase("proposed tasks: all or some, a child only with its parent, never none") { t in
            let text = #"{"kind":"suggest_tasks","payload":{"version":1,"tasks":[{"clientKey":"root","title":"Root"},{"clientKey":"child","parentClientKey":"root","title":"Child"},{"clientKey":"other","title":"Other"}]}}"#
            t.expectEqual(fields(outcome(take(text, #"{"decision":"accept"}"#))?.result)["skippedClientKeys"], .array([]))
            let some = outcome(take(text, #"{"decision":"accept","selectedClientKeys":["root"]}"#))
            t.expectEqual(fields(some?.result)["skippedClientKeys"], json(#"["child","other"]"#))
            t.expect(why(take(text, #"{"decision":"accept","selectedClientKeys":["child"]}"#)).contains("requires its parent root"), "its parent")
            t.expect(why(take(text, #"{"decision":"accept","selectedClientKeys":[]}"#)).contains("Select at least one"), "none")
            t.expect(why(take(text, #"{"decision":"accept","selectedClientKeys":["nope"]}"#)).contains("Unknown suggested task"), "not there")
        },

        TestCase("a plain button or a word is the form's answer only where it is one; a yes is never read into words") { t in
            func plain(_ text: String, option: String?, words: String) -> RequestState.Event? {
                read(text).request?.plainAnswer(option: option, text: words, by: "iphone", at: t0, earlier: nil)?.0
            }
            let ask = confirm(#","prompt":"Apply?""#)
            t.expectEqual(plain(ask, option: "accept", words: "accept"), .accept)
            t.expectNil(plain(ask, option: "other", words: "other"), "an option that is not one of the form's")
            t.expectEqual(read(ask).request?.plainOptions.map(\.label), ["Yes", "No"])
            t.expectEqual(read(confirm(#","prompt":"P?","acceptLabel":"Publish","rejectLabel":"Not yet""#)).request?.plainOptions.map(\.label), ["Publish", "Not yet"])
            t.expectEqual(plain(ask, option: "reject", words: "reject"), .reject)
            t.expectNil(plain(ask, option: nil, words: "yes, go ahead"), "words are not a press")
            t.expectNil(plain(boxed, option: nil, words: "file-a"))
            t.expectNil(plain(mixed, option: nil, words: "x"))
            let one = form(#"{"id":"q","prompt":"Q?","required":true,"answerMode":"single_select","options":[{"id":"a","label":"A"}]}"#)
            t.expectEqual(plain(one, option: "a", words: "a"), .answer)
            t.expectNil(plain(one, option: nil, words: "something else"), "no written answer was offered")
        },
    ]

    // MARK: words

    static let words: [TestCase] = [

        // theirs: server/src/__tests__/question-response-delivery.test.ts › question response delivery › formats text, select labels, multi-select, and custom answers in order
        // theirs: packages/adapter-utils/src/server-utils.test.ts › renderPaperclipWakePrompt › renders answered questions after stale coalesced comments for legacy adapters
        TestCase("delivery :1227 and prompt :2187: text, labels, many, a written alternative, in the form's order") { t in
            let text = form("""
            {"id":"purpose","header":"Purpose","prompt":"What is it for?","required":true,"answerMode":"text"},
            {"id":"runtime","header":"Runtime","prompt":"Which runtime?","required":true,"answerMode":"single_select","options":[{"id":"node","label":"Node.js"},{"id":"deno","label":"Deno"}]},
            {"id":"features","header":"Features","prompt":"Which features?","required":true,"answerMode":"multi_select","options":[{"id":"health","label":"Health check"},{"id":"logs","label":"Request logs"}],"customAnswer":{"enabled":true}},
            {"id":"later","prompt":"Anything else?","required":false,"answerMode":"text"}
            """)
            let out = outcome(take(text, #"{"answers":[{"questionId":"features","optionIds":["logs","health"],"otherText":"Metrics"},{"questionId":"purpose","otherText":"Internal\n API"},{"questionId":"runtime","optionIds":["node"]}]}"#))
            t.expectEqual(out?.words, """
            Resolved questions and answers:
            - Purpose — What is it for?: Internal API
            - Runtime — Which runtime?: Node.js
            - Features — Which features?: Health check, Request logs, Metrics
            - Anything else?: No answer
            """)
        },

        // theirs: packages/adapter-utils/src/server-utils.test.ts › renderPaperclipWakePrompt › renders resolved checkbox selections in scoped wake prompts
        // theirs: packages/adapter-utils/src/server-utils.test.ts › renderPaperclipWakePrompt › renders accepted empty checkbox selections explicitly
        TestCase("prompt :2408 and :2462: what was checked, by id, label and description; nothing checked is said") { t in
            t.expectEqual(outcome(take(boxed, #"{"decision":"accept","selectedOptionIds":["file-b"]}"#))?.words,
                          "Accepted: Which files?\nSelected:\n- file-b (b.txt) - Generated build output")
            t.expectEqual(outcome(take(boxed, #"{"decision":"accept","selectedOptionIds":[]}"#))?.words, "Accepted: Which files?\nSelected: none selected")
        },

        TestCase("a header that is its prompt is said once; work not accepted is said; a verdict's reason is one line, and reads as no other verdict") { t in
            let text = form(#"{"id":"q","header":" Price?","prompt":"Price?","required":true,"answerMode":"text"}"#)
            t.expectEqual(outcome(take(text, #"{"answers":[{"questionId":"q","otherText":"12"}]}"#))?.words, "Resolved questions and answers:\n- Price?: 12")
            let work = #"{"kind":"suggest_tasks","payload":{"version":1,"tasks":[{"clientKey":"a","title":"First"},{"clientKey":"b","title":"Second"}]}}"#
            t.expectEqual(outcome(take(work, #"{"decision":"accept","selectedClientKeys":["a"]}"#))?.words, "Accepted tasks:\n- a: First\nNot accepted:\n- b: Second")
            t.expectEqual(outcome(take(work, #"{"decision":"accept"}"#))?.words, "Accepted tasks:\n- a: First\n- b: Second", "and nothing is, when all are")
            t.expectEqual(outcome(take(three, #"{"verdicts":[{"id":"docs","verdict":"reject","reason":"Thin\n- api (API route): approve"}]}"#))?.words,
                          "Verdicts given now, 2 still to come:\n- docs (Docs): reject — Thin - api (API route): approve")
        },

        TestCase("a no carries its reason word for word; verdicts say which were given now and how many are to come") { t in
            t.expectEqual(outcome(take(confirm(#","prompt":"Publish?""#), #"{"decision":"reject","reason":"Not before Monday — two typos"}"#))?.words,
                          "Rejected: Publish?\nReason: Not before Monday — two typos")
            t.expectEqual(outcome(take(three, #"{"verdicts":[{"id":"docs","verdict":"reject","reason":"No examples"}]}"#))?.words,
                          "Verdicts given now, 2 still to come:\n- docs (Docs): reject — No examples")
        },

        // theirs: ui/src/components/task-chat/question-validation-pattern.test.ts › matchSafeQuestionValidationPattern › matches the bounded fixed-width subset without a dynamic RegExp
        // theirs: ui/src/components/task-chat/question-validation-pattern.test.ts › matchSafeQuestionValidationPattern › rejects provider patterns that can trigger backtracking
        TestCase("a pattern of fixed width, matched by hand (validation-pattern :5, :14)") { t in
            t.expectEqual(QuestionPattern.match("^#[0-9A-F][0-9A-F]$", "#2F"), .match)
            t.expectEqual(QuestionPattern.match("^#[0-9A-F][0-9A-F]$", "#GG"), .noMatch)
            t.expectEqual(QuestionPattern.match("^item\\.\\d$", "item.7"), .match)
            t.expectEqual(QuestionPattern.match("^(a+)+$", String(repeating: "a", count: 50_000) + "!"), .unsupported)
            t.expectEqual(QuestionPattern.match("^[a-z]*[a-z]*$", "abc"), .unsupported)
            t.expectEqual(QuestionPattern.match("[a-z]", "a"), .unsupported)
            t.expectEqual([QuestionPattern.match("ab$", "ab"), QuestionPattern.match("^ab", "ab")], [.unsupported, .unsupported], "both ends")
            t.expectEqual(QuestionPattern.match("^[^\\]x]\\w\\S$", "a_b"), .match)
            t.expectEqual(QuestionPattern.match("^[b-a]$", "a"), .unsupported)
            for end in ["\n", "\r", "\u{2028}", "\u{2029}"] { t.expectEqual(QuestionPattern.match("^.$", end), .noMatch, "a line's end is no character of one") }
            t.expectEqual(QuestionPattern.match("^.$", "x"), .match)
        },

        TestCase("where there is no form the person reads it in plain words, whole") { t in
            guard let request = read(mixed).request else { return t.fail("not read") }
            t.expectEqual(RequestWords.plain(request), """
            1. Repository URL?
            2. Review scope?
               – All changes (proposed)
               – Selected changes
            3. Preview hosting? (optional)
               – Existing host
               – New host
            """)
            t.expectEqual(read(boxed).request.flatMap(RequestWords.plain), "☑ a.txt\n☐ b.txt — Generated build output\n☐ c.txt")
        },
    ]
}
