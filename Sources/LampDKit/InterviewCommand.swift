import Foundation
import LampBoardCore

/// `lampd interview`: a project's first task, from its brief to the person's yes.
///
///   lampd interview open --task t --project p --role r [--plan]      the person's; its brief is printed
///   lampd interview skill                                            the skill a first task follows
///   lampd interview plan --task t --text -                           its words, saved
///   lampd interview propose --task t --kind confirmation|checkbox --title t --text w [--option id=label]… [--key k]
///   lampd interview resolve --task t --proposal n --accept|--reject [--option id]… [--reason r] [--message id]
///   lampd interview dismiss --task t --proposal n | close --task t | show --task t
///   lampd interview start --project p [--role r] --way ask|task [--words -]   the person's: the chief's first task, made
///   lampd interview ask --task t --questions -        the role's questions on standard input: InterviewInput.questionsShape
///   lampd interview answer --task t --answers -       {"id": option index} (InterviewInput.answersShape) | skip --task t
///   lampd interview say --task t --words -            the person's words on it: its role is woken for them, as by item say
///   lampd interview choose|change|no|later --task t --version n [--row id]… [--words -]
///   lampd interview state --task t                    as a screen shows it
public enum InterviewCommand {

    public typealias Output = TeamCommand.Output

    static let verbs: [LampDArguments.Verb] = [
        .init(path: ["interview", "open"], values: ["task", "project", "role"], flags: ["plan"], usage: "interview open --task t --project p --role r [--plan]"),
        .init(path: ["interview", "skill"], usage: "interview skill"),
        .init(path: ["interview", "plan"], values: ["task", "text"], usage: "interview plan --task t --text -   (the plan's words on standard input, plain text: goal, scope, steps, team, what done means)"),
        .init(path: ["interview", "propose"], values: ["task", "kind", "title", "text", "option", "key", "max"], repeated: ["option"], freeText: true,
              usage: "interview propose --task t --kind confirmation|checkbox --title t --text w [--option id=label]… [--max n] [--key k]"),
        .init(path: ["interview", "resolve"], values: ["task", "proposal", "option", "reason", "message"], repeated: ["option"], flags: ["accept", "reject"], freeText: true,
              usage: "interview resolve --task t --proposal n --accept|--reject [--option id]… [--reason r] [--message id]"),
        .init(path: ["interview", "dismiss"], values: ["task", "proposal"], usage: "interview dismiss --task t --proposal n"),
        .init(path: ["interview", "close"], values: ["task"], usage: "interview close --task t"),
        .init(path: ["interview", "show"], values: ["task"], usage: "interview show --task t"),
        .init(path: ["interview", "start"], values: ["project", "role", "way", "words"], usage: "interview start --project p [--role r] --way ask|task [--words -]"),
        .init(path: ["interview", "ask"], values: ["task", "questions"], usage: "interview ask --task t --questions -   (the questions as JSON on standard input)\n" + InterviewInput.questionsTakes),
        .init(path: ["interview", "answer"], values: ["task", "answers"], usage: "interview answer --task t --answers -   (the person's: each question's chosen option as JSON on standard input)\n" + InterviewInput.answersTakes),
        .init(path: ["interview", "skip"], values: ["task"], usage: "interview skip --task t"),
        .init(path: ["interview", "say"], values: ["task", "words"], usage: "interview say --task t --words -   (the person's words on standard input, plain text)"),
        .init(path: ["interview", "choose"], values: ["task", "version", "row"], repeated: ["row"], usage: "interview choose --task t --version n [--row id]…"),
        .init(path: ["interview", "change"], values: ["task", "version", "words"], usage: "interview change --task t --version n --words -   (the person's words on standard input, plain text)"),
        .init(path: ["interview", "no"], values: ["task", "version"], usage: "interview no --task t --version n"),
        .init(path: ["interview", "later"], values: ["task", "version"], usage: "interview later --task t --version n"),
        .init(path: ["interview", "state"], values: ["task"], usage: "interview state --task t"),
    ]

    /// What says the chief's run waits, where lampd gives no executor.
    public static let waits: InterviewDesk.Launch = { spec, _ in "its run waits: lampd task start, with the spec of \(spec.id)" }

    public static func run(_ arguments: [String], paths: LampDPaths, input: () -> Data, asker: RoutineAsker, task run: String? = nil, now: @escaping () -> Date = Date.init,
                           launch: @escaping InterviewDesk.Launch = waits) -> Output {
        let g = SkillCommand.Given(arguments), verb = arguments.count > 1 ? arguments[1] : ""
        do {
            if verb == "skill" { return Output(text: FirstTaskSkill.markdown, code: 0) }
            let desk = try InterviewDesk(paths: paths, now: now)
            if verb == "start" { return try start(desk, g, input, asker, launch) }
            let task = try SkillCommand.need(g, "task")
            // A role's word on an interview comes from a run of that very first task: its own, or one
            // woken about it (the person's yes, their word on it); no run of another task (T-O14).
            if case .role = asker, let run, run != task, InterviewDesk.served(by: run, paths: paths)?.task != task {
                throw InterviewDesk.Problem("only the run of \(task) does this: it is that first task's own")
            }
            if let done = try talk(verb, desk, g, task, input, asker) { return done }
            switch verb {
            case "open":
                let mode: FirstTaskBrief.Mode = g.options["plan"] == nil ? .confirmation : .plan
                _ = try desk.open(task: task, project: try SkillCommand.need(g, "project"), role: try SkillCommand.need(g, "role"), mode: mode, asker: asker)
                return Output(text: FirstTaskBrief.text(mode), code: 0)
            case "plan":
                guard g.one("text") == "-" else { throw SkillCommand.Usage(text: "--text takes only -, the standard input") }
                return Output(text: "saved \(try desk.plan(task, String(decoding: input(), as: UTF8.self), asker: asker))", code: 0)
            case "propose": return try propose(desk, g, task, asker, run)
            case "resolve": return try resolve(desk, g, task, asker, run)
            case "dismiss":
                try desk.dismiss(task, try number(g), asker: asker)
                return Output(text: "put away", code: 0)
            case "close":
                try desk.close(task, asker: asker)
                return Output(text: "closed", code: 0)
            case "show": return try show(desk, task)
            default: return Output(text: "no such verb", code: 2)
            }
        } catch let usage as SkillCommand.Usage {
            return Output(text: usage.text, code: 2)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    private static func start(_ desk: InterviewDesk, _ g: SkillCommand.Given, _ input: () -> Data, _ asker: RoutineAsker, _ launch: @escaping InterviewDesk.Launch) throws -> Output {
        // Who asks, before a byte of what it sends is read (verifier three).
        guard asker.isPerson else { throw InterviewDesk.Problem("only the person starts a project's first task") }
        guard let way = InterviewWire.Way(rawValue: try SkillCommand.need(g, "way")) else { throw SkillCommand.Usage(text: "--way is ask or task") }
        let words = try g.one("words").map { raw -> String in
            guard raw == "-" else { throw SkillCommand.Usage(text: "--words takes only -, the standard input") }
            return String(decoding: input(), as: UTF8.self)
        }
        let made = try desk.start(project: try SkillCommand.need(g, "project"), role: g.one("role"), way: way, words: words, asker: asker, launch: launch)
        return Output(text: "\(made.wire.task): the first task of \(made.wire.project), with \(made.wire.role)\n\(made.line)", code: 0)
    }

    static let persons: Set<String> = ["answer", "skip", "say", "choose", "change", "no", "later"]

    /// The conversation's verbs; nil for the others.
    private static func talk(_ verb: String, _ desk: InterviewDesk, _ g: SkillCommand.Given, _ task: String, _ input: () -> Data, _ asker: RoutineAsker) throws -> Output? {
        func stdin<T>(_ name: String, _ read: (Data) throws -> T) throws -> T {
            guard g.one(name) == "-" else { throw SkillCommand.Usage(text: "--\(name) takes only -, the standard input\n" + (name == "questions" ? InterviewInput.questionsTakes : InterviewInput.answersTakes)) }
            do { return try read(input()) } catch let refused as InterviewInput.Refusal { throw SkillCommand.Usage(text: refused.description) }
        }
        func words() throws -> String {
            guard g.one("words") == "-" else { throw SkillCommand.Usage(text: "--words takes only -, the standard input") }
            return String(decoding: input(), as: UTF8.self)
        }
        func version() throws -> Int {
            guard let n = Int(try SkillCommand.need(g, "version")) else { throw SkillCommand.Usage(text: "--version is a number") }
            return n
        }
        // Who asks, before a byte of what it sends is read (verifier three).
        if verb == "ask" { _ = try desk.mine(task, asker) } else if persons.contains(verb), !asker.isPerson { throw InterviewDesk.Problem("only the person does this") }
        switch verb {
        case "ask": try desk.ask(task, try stdin("questions", InterviewInput.questions), asker: asker)
        case "answer": try desk.answer(task, try stdin("answers", InterviewInput.answers), asker: asker)
        case "skip": try desk.skip(task, asker: asker)
        case "say": try desk.say(task, try words(), asker: asker)
        case "choose": _ = try desk.choose(task, version: try version(), rows: g.options["row"] ?? [], asker: asker)
        case "change": try desk.change(task, version: try version(), words: try words(), asker: asker)
        case "no": try desk.no(task, version: try version(), asker: asker)
        case "later": try desk.later(task, version: try version(), asker: asker)
        case "state": return try RoutineCommand.encoded(try desk.wire(task))
        default: return nil
        }
        return Output(text: try desk.wire(task).stage.rawValue, code: 0)
    }

    private static func number(_ g: SkillCommand.Given) throws -> Int {
        guard let n = Int(try SkillCommand.need(g, "proposal")) else { throw SkillCommand.Usage(text: "--proposal is a number") }
        return n
    }

    private static func propose(_ desk: InterviewDesk, _ g: SkillCommand.Given, _ task: String, _ asker: RoutineAsker, _ run: String?) throws -> Output {
        guard let kind = FirstTaskProposal.Kind(rawValue: try SkillCommand.need(g, "kind")) else { throw SkillCommand.Usage(text: "--kind is confirmation or checkbox") }
        let options = try (g.options["option"] ?? []).map { raw -> FirstTaskProposal.Option in
            guard let equals = raw.firstIndex(of: "="), equals != raw.startIndex else { throw SkillCommand.Usage(text: "--option is id=label") }
            return .init(id: String(raw[..<equals]), label: String(raw[raw.index(after: equals)...]))
        }
        let p = try desk.propose(task, .init(kind: kind, title: try SkillCommand.need(g, "title"), text: try SkillCommand.need(g, "text"), options: options, max: g.one("max").flatMap(Int.init), key: g.one("key")), asker: asker, run: run)
        return Output(text: "proposal \(p.n), waiting for the person", code: 0)
    }

    private static func resolve(_ desk: InterviewDesk, _ g: SkillCommand.Given, _ task: String, _ asker: RoutineAsker, _ run: String?) throws -> Output {
        let accept = g.options["accept"] != nil
        guard accept != (g.options["reject"] != nil) else { throw SkillCommand.Usage(text: "--accept or --reject") }
        let p = try desk.decide(task, try number(g), accept ? .accepted : .rejected, selected: g.options["option"] ?? [], reason: g.one("reason"), message: g.one("message"), run: run, asker: asker)
        return Output(text: "proposal \(p.n) \(p.decision?.outcome.rawValue ?? "")", code: 0)
    }

    private struct Shown: Encodable {
        var task: String, project: String, role: String, mode: String, plan: String?, planHash: String?, decision: String?, closed: Bool
        var proposals: [FirstTaskProposal], approved: [FirstTaskProposal.Option]?
    }

    private static func show(_ desk: InterviewDesk, _ task: String) throws -> Output {
        guard let i = try desk.interview(task), let c = try desk.context(task) else { throw InterviewDesk.Problem("\(task) is no interview") }
        return try RoutineCommand.encoded(Shown(task: task, project: i.project, role: i.role, mode: i.mode.rawValue, plan: i.plan, planHash: c.plan, decision: FirstTaskGate.decision(c)?.rawValue, closed: i.closedAt != nil,
                                                proposals: c.proposals, approved: FirstTaskGate.approvedPlan(c)?.options))
    }
}
