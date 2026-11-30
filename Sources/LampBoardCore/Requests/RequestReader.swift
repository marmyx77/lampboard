// Follows Paperclip's packages/shared/src/validators/issue.ts at dadbc495,
// `createIssueThreadInteractionSchema` and the payload schemas it joins. MIT, Copyright
// (c) 2025 Paperclip AI. See Ported/PAPERCLIP.md.
import Foundation

extension ItemRequest {

    // theirs: packages/shared/src/validators/issue.ts#createIssueThreadInteractionSchema at dadbc495
    /// A request read and checked: the value when nothing is wrong, and every problem.
    /// - Parameter strict: at its writing; read back, a field of a newer lampd is let be.
    public static func read(_ json: Engine.JSON, strict: Bool = true) -> (request: ItemRequest?, problems: [RequestProblem]) {
        var problems: [RequestProblem] = []
        guard let shape = RequestShape(json, "", strict: strict, into: &problems) else { return (nil, problems) }
        let kind = shape.choice("kind", Engine.RequestKind.self, needed: true)
        let title = shape.text("title", max: 240)
        let summary = shape.text("summary", max: 1000)
        let key = shape.text("idempotencyKey", max: 255, min: 1)
        let continuation = shape.choice("continuationPolicy", Engine.Continuation.self)
        let run = shape.text("sourceRun", max: 255, min: 1)
        let comment = shape.text("sourceComment", max: 255, min: 1)
        let subject = shape.text("subject", max: 255, min: 1)
        let parallel = shape.flag("parallel") ?? false
        // Who may answer it (A-I20): `resolver: person` of before is the person's, as `human_only` is.
        if let who = shape.text("resolver", max: 80), who != "person" { shape.fail("resolver", "is person; who else may answer is resolverPolicy") }
        let policy = shape.choice("resolverPolicy", ResolverPolicy.self)
        let addressee = shape.text("addressee", max: 160, min: 1)
        if let addressee, !ResolverPolicy.isAgentName(addressee) { shape.fail("addressee", "is <project>/<role>: one agent") }
        // Written by `item new --bundle`, never by a request of its own.
        let bundle = strict ? nil : shape.raw("bundle")
        let payload = kind.flatMap { kind in shape.object("payload") { Self.payload(kind, $0) } }
        if kind != nil, !shape.has("payload") { shape.fail("payload", "is needed") }
        _ = shape.raw("payload")
        shape.finish()
        problems += shape.problems
        guard problems.isEmpty, let payload, let kind, let body = shape.raw("payload") else { return (nil, problems) }
        return (ItemRequest(title: title?.nilIfEmpty, summary: summary?.nilIfEmpty, idempotencyKey: key,
                            continuation: continuation ?? kind.defaultContinuation, sourceRun: run, sourceComment: comment,
                            subject: subject, parallel: parallel, bundle: bundle, payload: payload, json: body,
                            resolverPolicy: policy, addressee: addressee), [])
    }

    static func payload(_ kind: Engine.RequestKind, _ shape: RequestShape) -> Payload? {
        if shape.whole("version", 1...1) == nil, !shape.has("version") { shape.fail("version", "is needed: 1") }
        if kind != .suggestTasks, kind != .decision { _ = shape.flag("supersedeOnUserComment") }
        switch kind {
        case .askUserQuestions: return questions(shape).map(Payload.questions)
        case .requestConfirmation: return confirmation(shape).map(Payload.confirmation)
        case .requestCheckboxConfirmation: return checkbox(shape).map(Payload.checkbox)
        case .requestItemVerdicts: return verdicts(shape).map(Payload.verdicts)
        case .suggestTasks: return Payload.tasks(tasks(shape))
        case .decision: return Decision.read(shape).map(Payload.decision)
        }
    }

    // MARK: the form

    // theirs: packages/shared/src/validators/issue.ts#paperclipQuestionSetPayloadSchema at dadbc495
    private static func questions(_ shape: RequestShape) -> QuestionSet? {
        if !shape.has("questionSet") { shape.fail("questionSet", "is needed") }
        return shape.object("questionSet") { set in
            if set.text("schema", max: 80, needed: true) != QuestionSet.schema, set.has("schema") { set.fail("schema", "is \(QuestionSet.schema)") }
            let title = set.text("title", max: 1000, verbatim: true, units: true)
            let description = set.text("description", max: 100_000, verbatim: true, units: true)
            let submit = set.text("submitLabel", max: 200, verbatim: true, units: true)
            let questions = set.objects("questions", 1...64) { q, _ in question(q) }
            set.unique("questions", questions.map(\.id), "question ids must be unique")
            return QuestionSet(title: title, description: description, submitLabel: submit, questions: questions)
        }
    }

    private static func question(_ q: RequestShape) -> QuestionSet.Question {
        let id = q.text("id", max: 160, min: 1, needed: true, verbatim: true, units: true) ?? ""
        let header = q.text("header", max: 1000, verbatim: true, units: true)
        let prompt = q.text("prompt", max: 4000, min: 1, needed: true, verbatim: true, units: true) ?? ""
        let help = q.text("helpText", max: 4000, verbatim: true, units: true)
        let required = q.flag("required")
        if !q.has("required") { q.fail("required", "is needed: true or false") }
        let mode = q.choice("answerMode", QuestionSet.Mode.self, needed: true)
        let initial = q.text("initialText", max: 100_000, verbatim: true)
        if initial != nil, let mode, mode != .text { q.fail("initialText", "only text questions can define initial text") }
        let options = q.objects("options", 0...128, needed: false) { o, _ in
            QuestionSet.Option(id: o.text("id", max: 160, min: 1, needed: true, verbatim: true, units: true) ?? "",
                               label: o.text("label", max: 1000, min: 1, needed: true, verbatim: true, units: true) ?? "",
                               description: o.text("description", max: 4000, verbatim: true, units: true), recommended: o.flag("recommended") ?? false)
        }
        q.unique("options", options.map(\.id), "option ids must be unique")
        if mode == .text, !options.isEmpty { q.fail("options", "text questions cannot define options") }
        if let mode, mode != .text, options.isEmpty, (q.raw("options") ?? .array([])) == .array([]) { q.fail("options", "select questions require options") }
        let custom = q.object("customAnswer") { c -> QuestionSet.Custom in
            if c.flag("enabled") != true { c.fail("enabled", "is true, or there is no customAnswer") }
            return QuestionSet.Custom(label: c.text("label", max: 1000, verbatim: true, units: true), placeholder: c.text("placeholder", max: 1000, verbatim: true, units: true))
        }
        if mode == .text, custom != nil { q.fail("customAnswer", "text questions cannot define customAnswer") }
        return QuestionSet.Question(id: id, header: header, prompt: prompt, help: help, required: required ?? true, mode: mode ?? .text,
                                    initialText: initial, options: options, custom: custom, validation: q.object("textValidation", validation))
    }

    private static func validation(_ v: RequestShape) -> QuestionSet.Validation {
        let out = QuestionSet.Validation(minLength: v.whole("minLength", 0...100_000), maxLength: v.whole("maxLength", 0...100_000),
                                         pattern: v.text("pattern", max: 1000, verbatim: true, units: true), input: v.choice("inputType", QuestionSet.Input.self),
                                         minimum: v.number("minimum"), maximum: v.number("maximum"))
        if let min = out.minLength, let max = out.maxLength, min > max { v.fail("minLength", "minLength cannot exceed maxLength") }
        if let min = out.minimum, let max = out.maximum, min > max { v.fail("minimum", "minimum cannot exceed maximum") }
        if let pattern = out.pattern, (try? NSRegularExpression(pattern: pattern)) == nil { v.fail("pattern", "pattern must be a valid regular expression") }
        return out
    }

    // MARK: yes or no

    /// A web address: the person opens it on the device they hold, where a path of the
    /// agent's machine, a fragment or another scheme opens nothing.
    static let hrefRule = "href must be an http(s) address"

    static func href(_ shape: RequestShape) -> String? {
        guard let text = shape.text("href", max: 2000, min: 1) else { return nil }
        guard let link = ItemLink(text) else { shape.fail("href", hrefRule); return nil }
        return link.url
    }

    private static func target(_ shape: RequestShape) -> ItemTarget? {
        shape.object("target") { ItemTarget.read($0) }
    }

    private static func review(_ shape: RequestShape) -> ReviewBinding? {
        shape.object(ReviewBinding.field) { ReviewBinding.read($0) }
    }

    private static func confirmation(_ shape: RequestShape) -> Confirmation? {
        Confirmation(prompt: shape.text("prompt", max: 1000, min: 1, needed: true) ?? "",
                     acceptLabel: shape.text("acceptLabel", max: 80, min: 1), rejectLabel: shape.text("rejectLabel", max: 80, min: 1),
                     rejectRequiresReason: shape.flag("rejectRequiresReason") ?? false,
                     rejectReasonLabel: shape.text("rejectReasonLabel", max: 160, min: 1),
                     allowDeclineReason: shape.flag("allowDeclineReason") ?? true,
                     declineReasonPlaceholder: shape.text("declineReasonPlaceholder", max: 240, min: 1),
                     details: shape.text("detailsMarkdown", max: 20_000, verbatim: true), href: href(shape),
                     hrefLabel: shape.text("hrefLabel", max: 80, min: 1), target: target(shape), review: review(shape))
    }

    // theirs: packages/shared/src/validators/issue.ts#requestCheckboxConfirmationPayloadSchema at dadbc495
    private static func checkbox(_ shape: RequestShape) -> CheckboxConfirmation? {
        guard let ask = confirmation(shape) else { return nil }
        if ask.review != nil { shape.fail(ReviewBinding.field, "a review is a yes or no, or a verdict each") }
        let options = shape.objects("options", 1...200) { o, _ in
            CheckboxConfirmation.Option(id: o.text("id", max: 120, min: 1, needed: true) ?? "", label: o.text("label", max: 120, min: 1, needed: true) ?? "",
                                        description: o.text("description", max: 500))
        }
        shape.unique("options", options.map(\.id), "Option ids must be unique within one checkbox confirmation")
        let defaults = shape.names("defaultSelectedOptionIds", 0...200, max: 120) ?? []
        shape.unique("defaultSelectedOptionIds", defaults, field: "", "defaultSelectedOptionIds must be unique")
        let ids = Set(options.map(\.id))
        for id in defaults where !ids.contains(id) { shape.fail("defaultSelectedOptionIds", "defaultSelectedOptionIds must reference existing option ids: \(id)") }
        let min = shape.whole("minSelected", 0...200) ?? 0
        let max = shape.whole("maxSelected", 0...200)
        bounds(shape, options: options.count, defaults: defaults.count, min: min, max: max)
        return CheckboxConfirmation(ask: ask, options: options, defaults: defaults, minSelected: min, maxSelected: max)
    }

    private static func bounds(_ shape: RequestShape, options: Int, defaults: Int, min: Int, max: Int?) {
        if min > options { shape.fail("minSelected", "minSelected cannot exceed the option count") }
        if defaults < min { shape.fail("defaultSelectedOptionIds", "defaultSelectedOptionIds must satisfy minSelected") }
        guard let max else { return }
        if max < min { shape.fail("maxSelected", "maxSelected must be greater than or equal to minSelected") }
        if max > options { shape.fail("maxSelected", "maxSelected cannot exceed the option count") }
        if defaults > max { shape.fail("defaultSelectedOptionIds", "defaultSelectedOptionIds cannot exceed maxSelected") }
    }

    // MARK: one verdict each

    // theirs: packages/shared/src/validators/issue.ts#requestItemVerdictsPayloadSchema at dadbc495
    private static func verdicts(_ shape: RequestShape) -> ItemVerdicts? {
        let things = shape.objects("items", 1...200) { o, _ in
            ItemVerdicts.Thing(id: o.text("id", max: 120, min: 1, needed: true) ?? "", label: o.text("label", max: 120, min: 1, needed: true) ?? "",
                               description: o.text("description", max: 500), preview: o.text("previewMarkdown", max: 20_000, verbatim: true), href: href(o), target: target(o), review: review(o))
        }
        shape.unique("items", things.map(\.id), "Item ids must be unique within one item verdict request")
        let verdicts = list(shape, "verdicts", 2...3) ?? [.approve, .reject]
        if !verdicts.contains(.approve) || !verdicts.contains(.reject) { shape.fail("verdicts", "verdicts must include approve and reject; defer is optional") }
        let reasonOn = list(shape, "requireReasonOn", 0...3) ?? [.reject]
        for verdict in reasonOn where !verdicts.contains(verdict) {
            shape.fail("requireReasonOn", "requireReasonOn must reference enabled verdicts: \(verdict.rawValue)")
        }
        return ItemVerdicts(prompt: shape.text("prompt", max: 1000, min: 1, needed: true) ?? "",
                            details: shape.text("detailsMarkdown", max: 20_000, verbatim: true), things: things, verdicts: verdicts, reasonOn: reasonOn,
                            reasonLabel: shape.text("reasonLabel", max: 160, min: 1), allowBulkApprove: shape.flag("allowBulkApprove") ?? true, target: target(shape))
    }

    private static func list(_ shape: RequestShape, _ name: String, _ count: ClosedRange<Int>) -> [ItemVerdicts.Verdict]? {
        guard shape.has(name) else { return nil }
        let names = shape.names(name, count, max: 20) ?? []
        shape.unique(name, names, field: "", "\(name) must be unique")
        return names.compactMap { text in
            let found = ItemVerdicts.Verdict(rawValue: text)
            if found == nil { shape.fail(name, "\(text) is not a verdict: approve, reject, defer") }
            return found
        }
    }

    // MARK: work

    private static func tasks(_ shape: RequestShape) -> SuggestedTasks {
        let drafts = shape.objects("tasks", 1...50) { o, _ in
            SuggestedTasks.Draft(key: o.text("clientKey", max: 120, min: 1, needed: true) ?? "", parent: o.text("parentClientKey", max: 120, min: 1),
                                 title: o.text("title", max: 240, min: 1, needed: true) ?? "", description: o.text("description", max: 20_000),
                                 role: o.text("role", max: 80, min: 1))
        }
        shape.unique("tasks", drafts.map(\.key), field: "clientKey", "clientKey must be unique within one request")
        let parents = Dictionary(drafts.map { ($0.key, $0.parent) }, uniquingKeysWith: { a, _ in a })
        for (index, draft) in drafts.enumerated() {
            guard let parent = draft.parent else { continue }
            if parents[parent] == nil { shape.fail("tasks[\(index)].parentClientKey", "\(parent) is not one of these tasks") }
            var seen: Set<String> = [draft.key], at: String? = parent
            while let key = at {
                if !seen.insert(key).inserted { shape.fail("tasks[\(index)].parentClientKey", "a task is its own ancestor"); break }
                at = parents[key] ?? nil
            }
        }
        return SuggestedTasks(drafts: drafts)
    }
}
