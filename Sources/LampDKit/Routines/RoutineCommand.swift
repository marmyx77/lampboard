import Foundation
import LampBoardCore

/// `lampd routine`: what is done again and again, and when. Nothing starts by itself
/// while `routine clock` is off, and it is off until the person turns it on.
///
///   lampd routine new --project p --title t [--text t] [--role r] [--catch-up skip|each] [--variables -] [--env NAME]…
///       --variables -: a JSON list on standard input; {{names}} in the title and text are declared by themselves
///   lampd routine list [--project p] [--words w] [--state on|paused|draft|archived|not_fine]… [--json] | show --routine id
///   lampd routine update --routine id [--revision n] [--title t] … [--cron c --zone z | --no-schedule]   in one change
///   lampd routine revisions --routine id | restore-to --routine id --revision n
///   lampd routine schedule --routine id --cron "0 9 * * 1-5" --zone Europe/Rome [--label l]
///   lampd routine reschedule --trigger id --cron c [--label l] [--zone z]
///   lampd routine on|off --trigger id | put-away|bring-back --trigger id
///   lampd routine pause|resume|archive|restore --routine id | pause-all|resume-all [--project p] | duplicate --routine id
///   lampd routine run --routine id [--key k] [--var name=value]… [--role r] [--say words]    a run received now
///   lampd routine tick                                              what is due, claimed by hand
///   lampd routine clock [on|off]                                    whether anything starts by itself
///   lampd routine when --cron c --zone z [--count n]                the moments it would be, and nothing else
///   lampd routine hook --routine id --mode m [--label l] [--window s] [--live]   an address calls come in by; its key is shown once
///   lampd routine rehook|test|send-test|live|rotate --trigger id
///   lampd routine stand --routine id | standing --role p/r | report --routine id --outcome acted|nothing_needed [--note n]
///   lampd routine timer --role p/r | timers                      where a role's one clock is: lampd work timer
///   lampd routine offer --task t --title t --instructions i --every daily|weekdays|weekly|monthly [--day d] --time HH:MM [--message m]
///   lampd routine offers | accept --task t --zone z | decline --task t
public enum RoutineCommand {

    public typealias Output = TeamCommand.Output

    static let verbs: [LampDArguments.Verb] = [
        .init(path: ["routine", "new"], values: ["project", "title", "text", "role", "catch-up", "variables", "env"], repeated: ["env"], freeText: true,
              usage: "routine new --project p --title t [--text t] [--role r] [--catch-up skip|each] [--variables -] [--env NAME]…"),
        .init(path: ["routine", "list"], values: ["project", "words", "state"], repeated: ["state"], flags: ["json"], freeText: true, usage: "routine list [--project p] [--words w] [--state s]… [--json]"),
        .init(path: ["routine", "show"], values: ["routine"], usage: "routine show --routine id"),
        .init(path: ["routine", "schedule"], values: ["routine", "cron", "zone", "label"], freeText: true, usage: "routine schedule --routine id --cron c --zone z [--label l]"),
        .init(path: ["routine", "reschedule"], values: ["trigger", "cron", "zone", "label"], freeText: true, usage: "routine reschedule --trigger id --cron c [--label l] [--zone z]"),
        .init(path: ["routine", "on"], values: ["trigger"], usage: "routine on --trigger id"),
        .init(path: ["routine", "off"], values: ["trigger"], usage: "routine off --trigger id"),
        .init(path: ["routine", "pause"], values: ["routine"], usage: "routine pause --routine id"),
        .init(path: ["routine", "resume"], values: ["routine"], usage: "routine resume --routine id"),
        .init(path: ["routine", "archive"], values: ["routine"], usage: "routine archive --routine id"),
        .init(path: ["routine", "restore"], values: ["routine"], usage: "routine restore --routine id"),
        .init(path: ["routine", "run"], values: ["routine", "key", "var", "role", "say"], repeated: ["var"], freeText: true,
              usage: "routine run --routine id [--key k] [--var name=value]… [--role r] [--say words]   (a run received; nothing carries it out yet)"),
        .init(path: ["routine", "tick"], usage: "routine tick   (what is due, claimed by hand; nothing carries it out yet)"),
        .init(path: ["routine", "when"], values: ["cron", "zone", "count"], freeText: true, usage: "routine when --cron c --zone z [--count n]"),
    ] + more

    public static func run(_ arguments: [String], paths: LampDPaths, input: () -> Data, asker: RoutineAsker = .person, now: @escaping () -> Date = Date.init) -> Output {
        let g = SkillCommand.Given(arguments), verb = arguments.count > 1 ? arguments[1] : ""
        do {
            if verb == "when" { return try when(g, now()) }
            if let why = asker.refusal(arguments) { return Output(text: why, code: 1) }
            let desk = try RoutineDesk(paths: paths, now: now)
            switch verb {
            case "new": return try new(desk, g, input())
            case "list": return try list(desk, g)
            case "show": return try show(desk, try SkillCommand.need(g, "routine"))
            case "schedule":
                let t = try desk.schedule(try SkillCommand.need(g, "routine"), cron: try SkillCommand.need(g, "cron"), zone: try SkillCommand.need(g, "zone"), label: g.one("label"))
                return Output(text: "\(t.id) next \(stamp(t.nextAt))\n· \(try desk.switchState().isOn ? "the clock is on" : "the clock is off: lampd routine clock on")", code: 0)
            case "reschedule":
                let t = try desk.reschedule(try SkillCommand.need(g, "trigger"), cron: try SkillCommand.need(g, "cron"), label: g.one("label") ?? "", fallbackZone: g.one("zone") ?? "UTC")
                return Output(text: "\(t.id) next \(stamp(t.nextAt))", code: 0)
            case "on", "off":
                try desk.enable(try SkillCommand.need(g, "trigger"), verb == "on")
                return Output(text: verb, code: 0)
            case "pause", "resume", "archive", "restore":
                let row = try desk.move(try SkillCommand.need(g, "routine"), RoutineState.Event(rawValue: verb)!, by: "lampd routine")
                return Output(text: Self.line(row), code: 0)
            case "run": return try fire(desk, g)
            case "tick":
                // By hand as by the clock: with the switch off nothing is received and no trigger moves (D300).
                guard try desk.switchState().isOn else { return Output(text: "the clock is off: nothing is received and no trigger moves (lampd routine clock on, by the person)", code: 3) }
                let out = try desk.tick()
                let lines = out.received.map { "received \($0.id) of \($0.routine), due \(stamp($0.dueAt))" } + out.skipped.map { "skipped \($0.id): \($0.error ?? "stopped")" }
                    + out.broken.map { "✗ \($0)" } + out.lost.map { "taken by another \($0)" }
                return Output(text: lines.isEmpty ? "nothing is due" : (lines + (out.received.isEmpty ? [] : [waits(desk)])).joined(separator: "\n"),
                              code: out.broken.isEmpty ? 0 : 1)
            default: return try other(verb, desk, g, input: input, asker: asker) ?? Output(text: "no such verb", code: 2)
            }
        } catch let usage as SkillCommand.Usage {
            return Output(text: usage.text, code: 2)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    /// What becomes of a run received, on this machine, as it is now (R03).
    static func waits(_ desk: RoutineDesk) -> String {
        let config = LampDConfig.load(desk.paths.configFile).config
        if config.registro && config.executor { return "· the round carries them out: each is a wake of its role, in the teams lampd runs (\(config.teams.sorted().joined(separator: ", ")))" }
        return "· nothing carries runs out on this machine: they are received and wait (lampd config: registro and executor are off)"
    }

    static func stamp(_ date: Date?) -> String { date.map { EngineRowCodec.stamp($0) } ?? "never" }
    static func line(_ r: Engine.Routine) -> String { "\(r.id)  \(r.project)  \(r.state.rawValue)\(r.isDraft ? ", draft" : "")  \(r.title)" }

    static func when(_ g: SkillCommand.Given, _ at: Date) throws -> Output {
        let clock = try CronClock(Cron(try SkillCommand.need(g, "cron")), zone: try SkillCommand.need(g, "zone"))
        guard let count = Int(g.one("count") ?? "3"), (1...100).contains(count) else { throw SkillCommand.Usage(text: "--count is 1 to 100") }
        let ticks = try clock.next(count, after: at)
        return Output(text: ticks.isEmpty ? "never" : ticks.map { stamp($0) }.joined(separator: "\n"), code: 0)
    }

    static func new(_ desk: RoutineDesk, _ g: SkillCommand.Given, _ input: Data) throws -> Output {
        var declared: [RoutineVariable] = []
        if let said = g.one("variables") {
            guard said == "-", let list = try? JSONDecoder().decode([RoutineVariable].self, from: input) else { throw SkillCommand.Usage(text: "--variables - reads a JSON list on standard input") }
            declared = list
        }
        guard let catchUp = Schedule.CatchUp(rawValue: g.one("catch-up") ?? "skip") else { throw SkillCommand.Usage(text: "--catch-up is skip or each") }
        let r = try desk.create(project: try SkillCommand.need(g, "project"), title: try SkillCommand.need(g, "title"), text: g.one("text"), role: g.one("role"), catchUp: catchUp,
                                inputs: RoutineInputs(declared: declared, env: g.options["env"] ?? []), by: "lampd routine")
        return Output(text: line(r), code: 0)
    }

    static func list(_ desk: RoutineDesk, _ g: SkillCommand.Given) throws -> Output {
        let states = try (g.options["state"] ?? []).map { s in
            guard let state = RoutinePayload.Filter.State(rawValue: s) else { throw SkillCommand.Usage(text: "--state is on, paused, draft, archived or not_fine") }
            return state
        }
        let shown = try desk.shown(project: g.one("project"), filter: .init(words: g.one("words"), states: states))
        if g.options["json"] != nil { return try encoded(shown) }
        return Output(text: shown.routines.isEmpty ? "no routines" : shown.routines.map { "\($0.id)  \($0.project)  \($0.state)\($0.isDraft ? ", draft" : "")  \($0.title)" }.joined(separator: "\n"), code: 0)
    }

    static func encoded<T: Encodable>(_ value: T) throws -> Output {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return Output(text: String(decoding: try encoder.encode(value), as: UTF8.self), code: 0)
    }

    static func show(_ desk: RoutineDesk, _ id: String) throws -> Output { try encoded(try desk.page(id)) }

    static func fire(_ desk: RoutineDesk, _ g: SkillCommand.Given) throws -> Output {
        var given: [String: RoutineValue] = [:]
        for pair in g.options["var"] ?? [] {
            guard let equals = pair.firstIndex(of: "=") else { throw SkillCommand.Usage(text: "--var is name=value") }
            given[String(pair[..<equals])] = .text(String(pair[pair.index(after: equals)...]))
        }
        let run = try desk.fire(try SkillCommand.need(g, "routine"), key: g.one("key"), once: .init(given: given, role: g.one("role"), alsoSay: g.one("say")), by: "you")
        return Output(text: "\(run.id) \(run.state.rawValue): \(RoutineOrder(run.payload)?.title ?? "")\n\(waits(desk))", code: 0)
    }
}
