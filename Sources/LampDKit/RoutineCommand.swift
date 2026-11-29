import Foundation
import LampBoardCore

/// `lampd routine`: what is done again and again, and when. Nothing here starts
/// anything: a firing is a run received, shown by `runs`, and no timer looks.
///
///   lampd routine new --project p --title t [--text t] [--role r] [--catch-up skip|each] [--variables -] [--env NAME]…
///       --variables -: a JSON list on standard input; {{names}} in the title and text are declared by themselves
///   lampd routine list [--project p] | show --routine id
///   lampd routine schedule --routine id --cron "0 9 * * 1-5" --zone Europe/Rome [--label l]
///   lampd routine reschedule --trigger id --cron c [--label l] [--zone z]
///   lampd routine on|off --trigger id
///   lampd routine pause|resume|archive|restore --routine id
///   lampd routine run --routine id [--key k] [--var name=value]…    a run received now
///   lampd routine tick                                              what is due, claimed by hand: no timer does it
///   lampd routine when --cron c --zone z [--count n]                the moments it would be, and nothing else
public enum RoutineCommand {

    public typealias Output = TeamCommand.Output

    static let verbs: [LampDArguments.Verb] = [
        .init(path: ["routine", "new"], values: ["project", "title", "text", "role", "catch-up", "variables", "env"], repeated: ["env"], freeText: true,
              usage: "routine new --project p --title t [--text t] [--role r] [--catch-up skip|each] [--variables -] [--env NAME]…"),
        .init(path: ["routine", "list"], values: ["project"], usage: "routine list [--project p]"),
        .init(path: ["routine", "show"], values: ["routine"], usage: "routine show --routine id"),
        .init(path: ["routine", "schedule"], values: ["routine", "cron", "zone", "label"], freeText: true, usage: "routine schedule --routine id --cron c --zone z [--label l]"),
        .init(path: ["routine", "reschedule"], values: ["trigger", "cron", "zone", "label"], freeText: true, usage: "routine reschedule --trigger id --cron c [--label l] [--zone z]"),
        .init(path: ["routine", "on"], values: ["trigger"], usage: "routine on --trigger id"),
        .init(path: ["routine", "off"], values: ["trigger"], usage: "routine off --trigger id"),
        .init(path: ["routine", "pause"], values: ["routine"], usage: "routine pause --routine id"),
        .init(path: ["routine", "resume"], values: ["routine"], usage: "routine resume --routine id"),
        .init(path: ["routine", "archive"], values: ["routine"], usage: "routine archive --routine id"),
        .init(path: ["routine", "restore"], values: ["routine"], usage: "routine restore --routine id"),
        .init(path: ["routine", "run"], values: ["routine", "key", "var"], repeated: ["var"], freeText: true, usage: "routine run --routine id [--key k] [--var name=value]…   (a run received; nothing is started yet)"),
        .init(path: ["routine", "tick"], usage: "routine tick   (what is due, claimed by hand; nothing is started yet)"),
        .init(path: ["routine", "when"], values: ["cron", "zone", "count"], freeText: true, usage: "routine when --cron c --zone z [--count n]"),
    ]

    public static func run(_ arguments: [String], paths: LampDPaths, input: () -> Data, now: @escaping () -> Date = Date.init) -> Output {
        let g = SkillCommand.Given(arguments), verb = arguments.count > 1 ? arguments[1] : ""
        do {
            if verb == "when" { return try when(g, now()) }
            let desk = try RoutineDesk(paths: paths, now: now)
            switch verb {
            case "new": return try new(desk, g, input())
            case "list":
                let rows = try desk.list(project: g.one("project"))
                return Output(text: rows.isEmpty ? "no routines" : rows.map(Self.line).joined(separator: "\n"), code: 0)
            case "show": return try show(desk, try SkillCommand.need(g, "routine"))
            case "schedule":
                let t = try desk.schedule(try SkillCommand.need(g, "routine"), cron: try SkillCommand.need(g, "cron"), zone: try SkillCommand.need(g, "zone"), label: g.one("label"))
                return Output(text: "\(t.id) next \(stamp(t.nextAt))\n· no timer looks: lampd routine tick", code: 0)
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
                let out = try desk.tick()
                let lines = out.received.map { "received \($0.id) of \($0.routine), due \(stamp($0.dueAt))" } + out.skipped.map { "skipped \($0.id): \($0.error ?? "stopped")" }
                    + out.broken.map { "✗ \($0)" } + out.lost.map { "taken by another \($0)" }
                return Output(text: lines.isEmpty ? "nothing is due" : (lines + (out.received.isEmpty ? [] : ["· nothing is started: runs are received and wait"])).joined(separator: "\n"),
                              code: out.broken.isEmpty ? 0 : 1)
            default: return Output(text: "no such verb", code: 2)
            }
        } catch let usage as SkillCommand.Usage {
            return Output(text: usage.text, code: 2)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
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

    static func show(_ desk: RoutineDesk, _ id: String) throws -> Output {
        guard let r = try desk.routine(id) else { throw RoutineDesk.Problem("no routine \(id)") }
        struct Shown: Encodable {
            let routine: Engine.Routine, inputs: RoutineInputs, triggers: [Engine.RoutineTrigger], runs: [Engine.RoutineRun]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(Shown(routine: r, inputs: RoutineInputs(r.variables), triggers: try desk.triggers(id), runs: try desk.runs(id)))
        return Output(text: String(decoding: data, as: UTF8.self), code: 0)
    }

    static func fire(_ desk: RoutineDesk, _ g: SkillCommand.Given) throws -> Output {
        var given: [String: RoutineValue] = [:]
        for pair in g.options["var"] ?? [] {
            guard let equals = pair.firstIndex(of: "=") else { throw SkillCommand.Usage(text: "--var is name=value") }
            given[String(pair[..<equals])] = .text(String(pair[pair.index(after: equals)...]))
        }
        let run = try desk.fire(try SkillCommand.need(g, "routine"), key: g.one("key"), given: given, by: "lampd routine")
        return Output(text: "\(run.id) \(run.state.rawValue): \(RoutineOrder(run.payload)?.title ?? "")\n· nothing is started yet", code: 0)
    }
}
