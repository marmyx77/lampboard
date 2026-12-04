import Foundation
import LampBoardCore

/// An item written from the command line.
extension RegistroCommand {

    /// `lampd item new`: the item written, or why not.
    static func written(_ o: Options, now: Date, teams: TeamsConfig, state: RegistroState, format: ItemFormat.Mode,
                        language: String?, origin: String? = nil, filer: (String, String?) -> String?) -> Outcome {
        func need(_ name: String) -> String? { o.value(name) }
        func at(_ text: String?) -> Date? { text.flatMap { parseDate($0, now: now) } }
        guard let kindName = need("kind"), let kind = ItemKind(rawValue: kindName) else {
            return .failed("item new needs --kind (\(ItemKind.allCases.map(\.rawValue).joined(separator: ", ")))")
        }
        guard let project = need("project"), let title = need("title"), !title.isEmpty else {
            return .failed("item new needs --project and --title")
        }
        // An option written wrong is refused, never dropped: a question that
        // lost its options in silence reached the phone with nothing to tap
        // (28/11/2026, `yes:Yes` for `yes=Yes`).
        for pair in o.values("option-detail") where pair.split(separator: "=", maxSplits: 1).count != 2 {
            return .failed("--option-detail \"\(pair)\" is not id=words")
        }
        if let bad = o.values("option").first(where: { $0.split(separator: "=", maxSplits: 1).count != 2 }) {
            return .failed("--option \"\(bad)\" is not id=label")
        }
        var options = o.values("option").compactMap { pair -> ItemOption? in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? ItemOption(id: parts[0], label: parts[1]) : nil
        }
        for pair in o.values("option-detail") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard let i = options.firstIndex(where: { $0.id == parts[0] }) else { return .failed("--option-detail \(parts[0]) is not an --option") }
            options[i].detail = String(parts[1].prefix(200))
        }
        if let rec = need("recommended") {
            guard let i = options.firstIndex(where: { $0.id == rec }) else { return .failed("--recommended \(rec) is not an --option") }
            options[i].recommended = true
        }
        for id in o.values("only-you-option") {
            guard let i = options.firstIndex(where: { $0.id == id }) else { return .failed("--only-you-option \(id) is not an --option") }
            options[i].onlyYou = true
            if options[i].recommended { return .failed("an option only the person can take is never the default") }
        }
        var act: FrozenAct?
        if let json = need("act") {
            guard let decoded = try? JSONDecoder().decode(FrozenAct.self, from: Data(json.utf8)) else {
                return .failed("--act is not a frozen act: {\"parts\":[{\"type\":…,\"summary\":…,\"command\":…}],\"preconditions\":[…]}")
            }
            act = decoded
        }
        if need("deadline") != nil, at(need("deadline")) == nil { return .failed("--deadline: an ISO-8601 date or +<minutes>m") }
        for (name, limit) in [("why", 500), ("step", 2000), ("if-nothing", 500), ("link-title", 80)] {
            if o.values(name).contains(where: { $0.count > limit }) { return .failed("--\(name) is at most \(limit) characters") }
        }
        if let check = need("check"), let why = ItemCheck.refusal(check) { return .failed("--check: \(why)") }
        let urls = o.values("link"), titles = o.values("link-title")
        guard urls.count <= 3, titles.count <= max(1, urls.count) else { return .failed("at most 3 --link, each with one --link-title, in their order") }
        let links = urls.enumerated().compactMap { ItemLink($1, title: titles.indices.contains($0) ? titles[$0] : nil) }
        guard links.count == urls.count else { return .failed("--link is an https or http address") }
        let role = need("role")
        let session = need("session") ?? filer(project, role)
        let id = need("id") ?? makeId(project: project, now: now)
        var item = RegistroItem(
            id: id, kind: kind, title: title, detail: need("detail"),
            owner: ItemOwner(project: project, role: role, chain: session.map { [$0] } ?? []),
            account: need("account") ?? "default", author: need("author") ?? role ?? "agent",
            source: ItemSource(session: session, text: need("text") ?? title, via: need("via") ?? "lampd item"),
            // A project's keys are its own: «live-feed» in two projects is two
            // problems (review, finding 7).
            createdAt: now, identityKey: need("identity").map { "\(project):\($0)" },
            idempotencyKey: need("idempotency").map { "\(project):\($0)" },
            options: options, deadline: at(need("deadline")), act: act, seq: need("seq").flatMap(Int.init),
            waiting: need("waiting").flatMap(WaitingReason.init(rawValue:)),
            probeEvery: need("every").flatMap(TimeInterval.init), gesture: o.flag("gesture"), verified: o.flag("verified"),
            why: need("why"), step: need("step")?.trimmed.nilIfEmpty, check: need("check"), link: links.first, ifNothing: need("if-nothing"))
        item.links = links.count > 1 ? Array(links.dropFirst()) : nil
        item.origin = origin
        if let why = ItemReserved.refusal(item) { return .failed(why) }
        if let why = shape(&item, o, state: state) { return .failed(why) }
        if kind == .question, item.recommended != nil, item.deadline == nil {
            return .failed("a question with a proposal carries its deadline (--deadline)")
        }
        // An exhausted account says when it comes back, read from the
        // provider's own words (Paperclip's reset reader, ported).
        if kind == .quotaExhausted, let message = need("provider-message") {
            if let back = QuotaReset.parse(message, now: now, local: .current), back <= now {
                // A date already gone by: an old message, or an account the reset did not bring back.
                item.detail = "The reset the provider named has passed: the account needs looking at."
            } else if let back = QuotaReset.parse(message, now: now, local: .current) {
                item.detail = "Resumes at \(ISO8601DateFormatter().string(from: back))"
            } else {
                item.detail = "No reset in the provider's words: the account needs looking at."
            }
        }
        var revised: String?
        // A role proposal carries the role it proposes, and never a default (P13).
        if kind == .roleProposal {
            if let json = need("proposal") {
                let proposal: RoleProposal
                switch RoleProposal.read(Data(json.utf8), project: project) {
                case .success(let read): proposal = read
                case .failure(let problems): return .failed("--proposal: " + problems.lines.joined(separator: "; "))
                }
                let team = teams.projects[project]
                var routed = false
                if case .toDirector = RegistroRouting.admit(item, mode: team?.mode ?? .flat, director: team?.director) { routed = true }
                switch proposal.admission(project: project, routed: routed, in: state) {
                case .new: break
                case .same(let item): return .wrote([], echo: item)
                case .refused(let why): return .failed("--proposal: " + why)
                }
                item.proposal = proposal
                if item.steps == nil { item.steps = RoleProposal.steps }
                // Proposed again after the person asked for changes: what they said stays beside it.
                if let before = proposal.revises(project: project, by: role, in: state) {
                    item.prior = ItemPrior(item: before.item.id, text: before.answer ?? before.item.title, at: before.closed?.at ?? before.openedAt)
                    revised = before.item.id
                }
                item.identityKey = proposal.identity(project, routed: routed, in: state)
                // What the person reads of it, and what each answer does, are the proposal's own:
                // words of its writer's go before them, and no option of theirs.
                guard item.options.isEmpty else { return .failed("a role proposal has its own answers: no --option") }
                item.options = proposal.options
                item.detail = [item.detail, proposal.words].compactMap { $0 }.joined(separator: "\n\n")
            }
            if let why = RoleProposal.refusal(item) { return .failed(why) }
        }
        let team = teams.projects[project]
        switch RegistroRouting.admit(item, mode: team?.mode ?? .flat, director: team?.director) {
        case .accepted(let accepted): item = accepted
        case .toDirector(let blocked): item = blocked
        }
        let lacks = ItemFormat.lacks(item, form: o.flag("form"))
        if !lacks.isEmpty, format == .enforce {
            return .failed(([language.map { "not written. \($0)" } ?? "not written."] + lacks).joined(separator: "\n  "))
        }
        item.lacks = lacks.isEmpty ? nil : lacks
        // A decision already taken that says the same is put beside the question.
        if item.prior == nil, ItemAsk.of(item) == .decide,
           let best = ItemPriors.find(item.title + " " + (item.detail ?? ""), project: project, in: state, except: item.id).first, best.strong {
            item.prior = best.prior
        }
        let echo = item.kind == .blocked && kind != .blocked ? "\(item.id) (to the director)" : item.id
        var events = [RegistroEvent(at: now, .created(item))]
        if let revised { events.append(RegistroEvent(at: now, .resolved(item: revised, by: ItemActor.agentPrefix + item.author, result: "Proposed again, changed, as \(item.id)"))) }
        if let cause = need("cause") {
            guard state[cause]?.isOpen == true else { return .failed("--cause \(cause) is not an open item") }
            events.append(RegistroEvent(at: now, .joined(item: item.id, into: cause, by: ItemActor.agentPrefix + item.author)))
        }
        return .wrote(events, echo: echo)
    }

    /// The new Inbox's options read into the item; why one is wrong, or nil.
    static func shape(_ item: inout RegistroItem, _ o: Options, state: RegistroState) -> String? {
        var steps: [ItemStep] = []
        for json in o.values("do") {
            guard let step = try? JSONDecoder().decode(ItemStep.self, from: Data(json.utf8)) else {
                return #"--do is a step: {"text":…,"note":…,"command":…,"link":{"url":…,"title":…},"who":"person"|"agent"}"#
            }
            if let why = step.problem { return "--do: \(why)" }
            steps.append(step)
        }
        let slots = o.values("ask-file").map(\.trimmed)
        if steps.count > 20 { return "at most 20 --do" }
        if slots.count > ItemFile.maxPerMessage || slots.contains(where: { $0.isEmpty || $0.count > 120 }) {
            return "at most \(ItemFile.maxPerMessage) --ask-file, each named in 120 characters"
        }
        if let text = o.value("estimate") {
            guard let minutes = Int(text), (1...600).contains(minutes) else { return "--estimate is minutes, 1 to 600" }
            item.estimate = minutes
        }
        if let text = o.value("not-between") {
            guard let window = ItemWindow(text, zone: TimeZone.current.identifier) else { return "--not-between is HH:mm-HH:mm, and what it is in at most 40 characters" }
            item.notBetween = window
        }
        if let who = o.value("acts") {
            guard ItemActs.all.contains(who) else { return "--acts is \(ItemActs.all.joined(separator: " or ")): who acts on it" }
            item.acts = who
        }
        if let words = o.value("closes-when") {
            guard words.count <= 200 else { return "--closes-when is at most 200 characters" }
            item.closesWhen = words
        }
        if let name = o.value("rule") {
            if let why = ItemRule.problem(name) { return "--rule: \(why)" }
            item.rule = name
        }
        if let id = o.value("prior") {
            guard let entry = state[id] else { return "--prior \(id) is not an item" }
            item.prior = ItemPrior(item: id, text: entry.result ?? entry.answer ?? entry.item.title, at: entry.closed?.at ?? entry.openedAt)
        }
        let with = o.values("with")
        if with.count > RegistroInbox.relatedShown { return "at most \(RegistroInbox.relatedShown) --with" }
        var visit: [String: String] = [:]
        let others = with.map { word -> String in
            let parts = word.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return word }
            visit[parts[0]] = parts[1].trimmed
            return parts[0]
        }
        for id in others {
            guard let entry = state[id], entry.isOpen || entry.isPending else { return "--with \(id) is not an item still in the Inbox" }
        }
        guard visit.values.allSatisfy({ (1...40).contains($0.count) && !$0.contains(where: \.isNewline) }) else {
            return "--with <item>=<the visit>, like «to Vercel», in at most 40 characters"
        }
        item.related = others.isEmpty ? nil : others
        item.visit = visit.isEmpty ? nil : visit
        item.edition = 1
        item.suggested = o.value("suggest")
        item.steps = steps.isEmpty ? nil : steps
        item.slots = slots.isEmpty ? nil : slots
        return nil
    }
}
