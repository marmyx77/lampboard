import Foundation
import LampBoardCore

/// `lampd work`: the pieces of work of a team, whose they are and in whose hands.
///
///   lampd work show [--project p] [--item id] [--json]   each piece of work, its role, the run that has it, what it waits for
///   lampd work take --item id [--expect state,…]         the item in this run's hands: exit 0 taken, 3 somebody else's (do not ask again)
///   lampd work release|review --item id                  given back to be done, or handed over to be looked at
///   lampd work verdict --item id --approve | --changes --note n | --back   the person's word on work in review (A-A18)
///   lampd work review-policy --item id --policy anyone|not_creator|human_only   who may give that word (A-I27)
///   lampd work block --item id --on id,…                 it waits for these, and this run lets it go
///   lampd work assign --item id --to role [--priority p] [--backlog]   given to a role: the person's, or its team's director's;
///                                                        a first task's run gives what it made to its own role (T-O14)
///   lampd work depends --item id --on id,…               what it waits for (none: nothing)
///   lampd work part --item id [--of id]                  part of another
///   lampd work messages --project p --role r | edit --id m --text t --version n | discard --id m | order --project p --role r --ids … | now --id m
///                                                        what you said to a role and no run has read yet
///   lampd work session --project p --role r [--item id] --fresh | --from-run id | --max-runs n …   the next run's session, and how long one goes on
///   lampd work timer --project p --role r --every <minutes> [--only-with-work] [--daily-runs n] [--daily-cents n] [--no-on-demand] | --off
///                                                        when a role looks by itself, and its caps of a UTC day
public enum WorkCommand {

    public typealias Output = TeamCommand.Output

    public static func main(_ arguments: [String], paths: LampDPaths, environment: [String: String] = ProcessInfo.processInfo.environment) -> Int32 {
        let said = run(Array(arguments.dropFirst()), paths: paths, caller: .current(environment: environment, paths: paths),
                       executor: { TaskExecutor.live(paths: paths, config: LampDConfig.load(paths.configFile).config, environment: environment) }, now: Date())
        FileHandle.standardOutput.write(Data((said.text + "\n").utf8))
        return said.code
    }

    static func run(_ args: [String], paths: LampDPaths, caller: WorkCaller, executor: () -> TaskExecutor? = { nil }, now: Date) -> Output {
        let verb = args.first ?? "", o = Options(Array(args.dropFirst()))
        do {
            if ["messages", "edit", "discard", "order", "now"].contains(verb) { return try messages(verb, paths, o, caller, executor: executor, now: now) }
            if verb == "session" { return try session(paths, o, caller, now: now) }
            if verb == "timer" { return try timer(paths, o, caller, now: now) }
            if verb == "show" { return try show(paths, project: o.value("project"), item: o.value("item"), json: o.flag("json")) }
            guard let item = o.value("item")?.trimmed.nilIfEmpty else { return Output(text: "work \(verb) needs --item", code: 2) }
            switch verb {
            case "take": return try take(paths, item, expect: o.value("expect"), caller, now: now)
            case "release": return try letGo(paths, item, .release, caller, now: now)
            case "review": return try letGo(paths, item, .review, caller, now: now)
            case "verdict": return try verdict(paths, item, o, caller, now: now)
            case "review-policy": return try reviewPolicy(paths, item, o, caller, now: now)
            case "block": return try block(paths, item, on: list(o.value("on")), caller, now: now)
            case "assign":
                guard let role = o.value("to")?.trimmed.nilIfEmpty else { return Output(text: "work assign needs --to", code: 2) }
                return try assign(paths, item, to: role, backlog: o.flag("backlog"), priority: o.value("priority"), caller, executor: executor, now: now)
            case "depends": return try change(paths, item, caller, .depends(item: item, on: list(o.value("on"))), now: now) { tx, state in
                try CheckoutDesk.depends(tx, item, on: list(o.value("on")), by: caller, state: state)
                let on = try tx.blockers(of: item)
                return on.isEmpty ? "\(item) waits for nothing" : "\(item) waits for \(on.joined(separator: ", "))"
            }
            case "part": return try change(paths, item, caller, .part(item: item, of: o.value("of")?.trimmed.nilIfEmpty), now: now) { tx, state in
                let parent = o.value("of")?.trimmed.nilIfEmpty
                try CheckoutDesk.part(tx, item, of: parent, by: caller, state: state)
                return parent.map { "\(item) is part of \($0)" } ?? "\(item) is part of nothing"
            }
            default: return Output(text: "lampd work show|take|release|review|verdict|review-policy|block|assign|depends|part|session|timer|messages|edit|discard|order|now", code: 2)
            }
        } catch let refused as CheckoutDesk.Refused {
            return Output(text: refused.description, code: 2)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    static func list(_ text: String?) -> [String] { (text ?? "").split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty } }

    // MARK: a run's own

    private static func runOnly(_ caller: WorkCaller) throws -> (id: String, scope: WakeDesk.Scope) {
        guard case .run(let id, let project, let role) = caller else { throw CheckoutDesk.Refused("only a role's run takes work in hand and lets it go") }
        return (id, .init(project: project, role: role))
    }

    static func take(_ paths: LampDPaths, _ item: String, expect: String?, _ caller: WorkCaller, now: Date) throws -> Output {
        let (id, scope) = try runOnly(caller)
        var expected = Checkout.expected
        if let expect {
            let named = list(expect).map(WorkState.init(rawValue:))
            guard !named.isEmpty, !named.contains(nil) else { throw CheckoutDesk.Refused("--expect is of \(WorkState.allCases.map(\.rawValue).joined(separator: ", "))") }
            expected = named.compactMap { $0 }
        }
        let state = RegistroStore(paths: paths).state()
        let paused = RoleGate(paths: paths).ask(scope.project, scope.role)
        let taken = try TaskLedger(paths: paths).transact(now: now) { tx -> CheckoutDesk.Taken in
            try CheckoutDesk.follow(tx, state)
            guard let run = try tx.get(Engine.Run.self, id) else { throw CheckoutDesk.Refused("no run \(id)") }
            return try CheckoutDesk.take(tx, item, run: run, role: scope, expected: expected, paused: paused.goes ? nil : paused.words, by: "work")
        }
        switch taken {
        case .taken(_, let from): return Output(text: "\(item) is in your hands" + (from.map { " (\($0) had it, and ended)" } ?? ""), code: 0)
        case .mine: return Output(text: "\(item) is in your hands already", code: 0)
        case .refused(let why): return Output(text: "\(why.code): \(why.words(item))", code: 3)
        }
    }

    static func letGo(_ paths: LampDPaths, _ item: String, _ event: WorkState.Event, _ caller: WorkCaller, now: Date) throws -> Output {
        let (id, scope) = try runOnly(caller)
        // In review only where somebody has the next step already (A-M07): Paperclip's gate comes
        // before the hand-over; work already in review is not asked again.
        let state = RegistroStore(paths: paths).state()
        if event == .review, let no = try Store.open(paths).read({ tx in
            try tx.get(Engine.Work.self, item)?.state == .inReview ? nil : try noReviewPath(tx, item, run: id, state: state)
        }) { return Output(text: no, code: 3) }
        let why = try TaskLedger(paths: paths).transact(now: now) { tx -> Checkout.Refusal? in
            let before = try tx.get(Engine.Work.self, item)?.state
            let why = try CheckoutDesk.letGo(tx, item, run: id, event: event, by: "work")
            // Who handed it over, for its review rule (A-I27).
            if why == nil, event == .review, before != .inReview { try WorkReviewDesk.handedOver(tx, item, by: "\(scope.project)/\(scope.role)") }
            return why
        }
        if let why { return Output(text: "\(why.code): \(why.words(item))", code: 3) }
        return Output(text: event == .review ? "\(item) is to be looked at" : "\(item) is let go", code: 0)
    }

    static func block(_ paths: LampDPaths, _ item: String, on others: [String], _ caller: WorkCaller, now: Date) throws -> Output {
        let (id, _) = try runOnly(caller)
        let state = RegistroStore(paths: paths).state()
        let why = try TaskLedger(paths: paths).transact(now: now) { tx -> Checkout.Refusal? in
            guard try tx.get(Engine.Work.self, item)?.run == id else { return try CheckoutDesk.letGo(tx, item, run: id, event: .block, by: caller.name) }
            if !others.isEmpty { try CheckoutDesk.depends(tx, item, on: try tx.blockers(of: item) + others, by: caller, state: state) }
            return try CheckoutDesk.block(tx, item, run: id, by: caller)
        }
        if let why { return Output(text: "\(why.code): \(why.words(item))", code: 3) }
        return Output(text: "\(item) waits" + (others.isEmpty ? "" : " for \(others.joined(separator: ", "))"), code: 0)
    }

    // MARK: the person's, and a director's in its team

    /// Who may say whose work is whose: the person, or the director of that team from its run;
    /// and, of the scope the person accepted, the run of a role's first task (T-O14).
    static func mayDirect(_ paths: LampDPaths, project: String, _ caller: WorkCaller, _ what: InterviewDesk.Direct? = nil) -> String? {
        switch caller {
        case .person: return nil
        case .agent(let why): return "whose work it is, the person says, or a team's director in its run (\(why))"
        case .run(let id, let of, let role):
            guard of == project else { return "\(role) of \(of) says nothing of another team's work" }
            if WakeDesk.isDirector(paths, .init(project: of, role: role)) { return nil }
            switch what.map({ InterviewDesk.admits(paths, run: id, project: of, role: role, $0) }) ?? .notFirst {
            case .admitted: return nil
            case .refused(let why): return why
            case .notFirst: return "\(role) is not the director of \(of)"
            }
        }
    }

    static func assign(_ paths: LampDPaths, _ item: String, to role: String, backlog: Bool, priority: String?, _ caller: WorkCaller, executor: () -> TaskExecutor?, now: Date) throws -> Output {
        let state = RegistroStore(paths: paths).state()
        guard let entry = state[item] else { throw CheckoutDesk.Refused("no such item: \(item)") }
        let project = entry.item.owner.project
        if let why = mayDirect(paths, project: project, caller, .assign(item: item, to: role)) { return Output(text: why, code: 2) }
        guard let team = TeamsConfig.load(paths.teamsFile).projects[project] else { throw CheckoutDesk.Refused("\(project) has no team") }
        guard team.director == role || team.roles?.contains(role) == true else { throw CheckoutDesk.Refused("\(project) has no role \(role)") }
        if case .no(let why) = RoleGate(paths: paths).ask(project, role), !RoleGate(paths: paths).mayWait(project, role) { throw CheckoutDesk.Refused(why) }
        let done = try TaskLedger(paths: paths).transact(now: now) { tx in
            try CheckoutDesk.follow(tx, state)
            let done = try CheckoutDesk.assign(tx, item, to: role, backlog: backlog, priority: priority, by: caller, state: state)
            if done.changed { try CheckoutDesk.wake(tx, done.row, by: caller, automatic: RetrySwitch.isOn(word: tx.setting(RetrySwitch.name))) }
            // A first task's child, given by its run to its own role, has a run of its own (T-O14).
            if done.changed, case .run(_, let of, let actor) = caller, actor == role, !WakeDesk.isDirector(paths, .init(project: of, role: actor)) {
                try InterviewDesk.childWoken(tx, done.row, by: caller.name)
            }
            // Given to a role whose conversation this machine knows: the courier carries it there (G3).
            if done.changed, team.director != role, ItemReach(paths: paths, state: state).conversation(project: project, role: role) != nil {
                try tx.post(RegistroEvent(at: now, .given(item: item, to: "\(project)/\(role)")))
            }
            return done
        }
        _ = try? Store.open(paths).flush([.registro])
        // Whoever still works on it as another's stops: two do not work on one thing (E-X5).
        if let from = done.from, from != role { stopOld(paths, project: project, role: from, item: item, executor: executor, by: caller, now: now) }
        return Output(text: done.changed ? "\(item) is \(role)'s" + (done.row.state == .backlog ? ", for later" : "") : "\(item) is \(role)'s already", code: 0)
    }

    /// The run of the one it was taken from, stopped as a reassignment's: in line, it is over already.
    static func stopOld(_ paths: LampDPaths, project: String, role: String, item: String, executor: () -> TaskExecutor?, by: WorkCaller, now: Date) {
        guard let run = (try? Store.open(paths).read({ tx in try tx.openRuns(project: project, role: role).first { run in
            try run.state.isLive && tx.get(Engine.Execution.self, run.execution)?.item == item
        } })) ?? nil, let executor = executor() else { return }
        _ = executor.stop(id: run.execution, .requested(by: by == .person ? .user : .agent, id: by.name, reason: "\(item) was given to another", at: now), patience: 2)
    }

    private static func change(_ paths: LampDPaths, _ item: String, _ caller: WorkCaller, _ what: InterviewDesk.Direct, now: Date,
                               _ body: (StoreTransaction, RegistroState) throws -> String) throws -> Output {
        let state = RegistroStore(paths: paths).state()
        guard let project = state[item]?.item.owner.project else { throw CheckoutDesk.Refused("no such item: \(item)") }
        if let why = mayDirect(paths, project: project, caller, what) { return Output(text: why, code: 2) }
        let said = try TaskLedger(paths: paths).transact(now: now) { tx in
            try CheckoutDesk.follow(tx, state)
            return try body(tx, state)
        }
        return Output(text: said, code: 0)
    }

    // MARK: show

    struct Wire: Encodable {
        let item: String, project: String, state: WorkState
        let role: String?, run: String?, since: String?, priority: String
        let waitsFor: [String], partOf: String?
        /// Who may give the verdict on it, and who handed it over (A-I27).
        let reviewPolicy: String, sentForReviewBy: String?
        /// Where it stands, said of one item alone.
        let summary: String?
    }

    static func show(_ paths: LampDPaths, project: String?, item: String?, json: Bool) throws -> Output {
        guard Store.exists(paths) else { return Output(text: json ? "[]" : "no work", code: json ? 0 : 3) }
        let rows = try Store.open(paths).read { tx in
            try tx.all(Engine.Work.self, where: "(? IS NULL OR project = ?) AND (? IS NULL OR item = ?)",
                       [project, project, item, item].map { $0.map { .text($0) } ?? .null }, order: "project, createdAt, item").map { row in
                Wire(item: row.item, project: row.project, state: row.state, role: row.role, run: row.run, since: row.lockedAt.map(EngineRowCodec.stamp),
                     priority: row.priority, waitsFor: try tx.unresolvedBlockers(of: row.item),
                     partOf: try tx.query("SELECT other FROM workLinks WHERE item = ? AND kind = 'child_of'", [.text(row.item)]).first?["other"]?.text,
                     reviewPolicy: try WorkReviewDesk.standing(tx, row.item).policy.rawValue, sentForReviewBy: try WorkReviewDesk.standing(tx, row.item).requester,
                     summary: item == nil ? nil : try tx.summary(row.item))
            }
        }
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return Output(text: String(decoding: try encoder.encode(rows), as: UTF8.self), code: 0)
        }
        guard !rows.isEmpty else { return Output(text: "no work", code: 3) }
        return Output(text: rows.map { r in
            "\(r.item)  \(r.state.rawValue)" + (r.role.map { "  \(r.project)/\($0)" } ?? "  nobody's") + (r.run.map { "  in the hands of \($0)" } ?? "")
                + (r.waitsFor.isEmpty ? "" : "  waits for \(r.waitsFor.joined(separator: ", "))") + (r.summary.map { "\n\n" + $0 } ?? "")
        }.joined(separator: "\n"), code: 0)
    }
}

extension WorkCommand {
    /// `lampd work verdict`: the person's word on a piece of work in review and what it made (A-A18, A-W02).
    static func verdict(_ paths: LampDPaths, _ item: String, _ o: Options, _ caller: WorkCaller, now: Date) throws -> Output {
        guard case .person = caller else { throw CheckoutDesk.Refused("only the person says what a review comes to, from their app or their own terminal; nothing was done") }
        let chosen = ReviewVerdict.Action.allCases.filter { o.flag($0.rawValue) }
        guard chosen.count == 1, let action = chosen.first else { return Output(text: "work verdict needs one of --approve, --changes, --back", code: 2) }
        do {
            return Output(text: try ReviewVerdict(paths: paths).decide(item, action, note: o.value("note"), by: "you", now: now), code: 0)
        } catch let refused as ReviewVerdict.Refused {
            return Output(text: refused.description, code: 2)
        }
    }
}
