import Foundation
import LampBoardCore

/// The rest of `lampd routine`: changes, calls from outside, standing checks, timers, offers.
extension RoutineCommand {

    static let more: [LampDArguments.Verb] = [
        .init(path: ["routine", "update"], values: ["routine", "revision", "title", "text", "role", "catch-up", "busy", "gate", "scope", "variables", "env", "cron", "zone", "label"],
              repeated: ["env"], flags: ["no-schedule"], freeText: true, usage: "routine update --routine id [--revision n] [--title t] [--text t] [--role r|none] [--cron c --zone z | --no-schedule] …"),
        .init(path: ["routine", "revisions"], values: ["routine"], usage: "routine revisions --routine id"),
        .init(path: ["routine", "restore-to"], values: ["routine", "revision"], usage: "routine restore-to --routine id --revision n"),
        .init(path: ["routine", "put-away"], values: ["trigger"], usage: "routine put-away --trigger id"),
        .init(path: ["routine", "bring-back"], values: ["trigger"], usage: "routine bring-back --trigger id"),
        .init(path: ["routine", "pause-all"], values: ["project"], usage: "routine pause-all [--project p]"),
        .init(path: ["routine", "resume-all"], values: ["project"], usage: "routine resume-all [--project p]"),
        .init(path: ["routine", "duplicate"], values: ["routine"], usage: "routine duplicate --routine id"),
        .init(path: ["routine", "clock"], words: 0...1, usage: "routine clock [on|off]"),
        .init(path: ["routine", "hook"], values: ["routine", "mode", "label", "window"], flags: ["live"], freeText: true,
              usage: "routine hook --routine id --mode bearer|app_webhook|hmac_sha256|github_hmac|fireflies_hmac|none [--label l] [--window s] [--live]"),
        .init(path: ["routine", "rehook"], values: ["trigger", "mode", "window"], usage: "routine rehook --trigger id [--mode m] [--window s]"),
        .init(path: ["routine", "test"], values: ["trigger"], usage: "routine test --trigger id"),
        .init(path: ["routine", "send-test"], values: ["trigger"], usage: "routine send-test --trigger id"),
        .init(path: ["routine", "live"], values: ["trigger"], usage: "routine live --trigger id"),
        .init(path: ["routine", "rotate"], values: ["trigger"], usage: "routine rotate --trigger id"),
        .init(path: ["routine", "stand"], values: ["routine", "label"], freeText: true, usage: "routine stand --routine id [--label l]"),
        .init(path: ["routine", "standing"], values: ["role"], usage: "routine standing --role p/r"),
        .init(path: ["routine", "report"], values: ["routine", "outcome", "note"], freeText: true, usage: "routine report --routine id --outcome acted|nothing_needed [--note n]"),
        .init(path: ["routine", "timer"], values: ["role", "set"], usage: "routine timer --role p/r [--set -]"),
        .init(path: ["routine", "timers"], usage: "routine timers"),
        .init(path: ["routine", "offer"], values: ["task", "title", "instructions", "every", "day", "time", "message"], freeText: true,
              usage: "routine offer --task t --title t --instructions i --every daily|weekdays|weekly|monthly [--day d] --time HH:MM [--message m]"),
        .init(path: ["routine", "offers"], values: ["project"], usage: "routine offers [--project p]"),
        .init(path: ["routine", "accept"], values: ["task", "zone"], usage: "routine accept --task t --zone z"),
        .init(path: ["routine", "decline"], values: ["task"], usage: "routine decline --task t"),
    ]

    static func other(_ verb: String, _ desk: RoutineDesk, _ g: SkillCommand.Given, input: () -> Data, asker: RoutineAsker) throws -> Output? {
        switch verb {
        case "update": return try update(desk, g, input, asker)
        case "revisions":
            let page = try desk.page(try SkillCommand.need(g, "routine"))
            return Output(text: page.revisions.map { r in (["\(r.n)  \(stamp(r.at))  \(r.by)  \(r.summary)"] + r.changes.map { "   \($0)" }).joined(separator: "\n") }.joined(separator: "\n"), code: 0)
        case "restore-to":
            guard let n = Int(try SkillCommand.need(g, "revision")) else { throw SkillCommand.Usage(text: "--revision is a number") }
            let out = try desk.restore(try SkillCommand.need(g, "routine"), to: n, asker: asker)
            return Output(text: (["\(out.routine.id) at revision \(out.revision), as it was at \(n)"] + out.keys.map(key)).joined(separator: "\n"), code: 0)
        case "put-away", "bring-back": return Output(text: "\(try desk.archive(try SkillCommand.need(g, "trigger"), verb == "put-away", by: asker.name).id) \(verb == "put-away" ? "put away" : "back")", code: 0)
        case "pause-all", "resume-all":
            let rows = try desk.pauseAll(project: g.one("project"), verb == "pause-all", by: asker.name)
            return Output(text: rows.isEmpty ? "nothing to \(verb == "pause-all" ? "pause" : "resume")" : rows.map(line).joined(separator: "\n"), code: 0)
        case "duplicate": return Output(text: line(try desk.duplicate(try SkillCommand.need(g, "routine"), by: asker.name)), code: 0)
        case "clock": return try clock(desk, g, asker)
        case "hook", "rehook", "test", "live", "rotate", "send-test": return try call(verb, desk, g, asker)
        case "stand": return Output(text: "\(try desk.stand(try SkillCommand.need(g, "routine"), label: g.one("label"), by: asker.name).id): its role does it at each wake, and says what came of it", code: 0)
        case "standing", "report": return try standing(verb, desk, g, asker)
        case "timer", "timers": return try timer(verb, desk, g, input, asker)
        case "offer", "offers", "accept", "decline": return try offer(verb, desk, g, asker)
        default: return nil
        }
    }

    static func key(_ k: NewKey) -> String { "· address /r/\(k.publicId)" + (k.key.isEmpty ? "\n· no key: anybody who has the address may call it" : "\n· key \(k.key)\n· shown once: keep it now") }

    private static func clock(_ desk: RoutineDesk, _ g: SkillCommand.Given, _ asker: RoutineAsker) throws -> Output {
        if let word = g.words.first {
            guard ["on", "off"].contains(word) else { throw SkillCommand.Usage(text: "routine clock [on|off]") }
            try desk.turn(word == "on", by: asker)
        }
        let s = try desk.switchState()
        return Output(text: (s.isOn ? "on: what is due is received" : "off: nothing starts by itself") + (s.at.map { ", since \(stamp($0)) by \(s.by ?? "")" } ?? "") + (s.isOn ? "\n\(waits(desk))" : ""), code: 0)
    }

    private static func update(_ desk: RoutineDesk, _ g: SkillCommand.Given, _ input: () -> Data, _ asker: RoutineAsker) throws -> Output {
        var c = RoutineDesk.Change()
        c.title = g.one("title")
        if let text = g.one("text") { c.text = .some(text.isEmpty ? nil : text) }
        if let role = g.one("role") { c.role = .some(role == "none" ? nil : role) }
        func pick<E: RawRepresentable & CaseIterable>(_ name: String, _ type: E.Type) throws -> E? where E.RawValue == String {
            guard let raw = g.one(name) else { return nil }
            guard let value = E(rawValue: raw) else { throw SkillCommand.Usage(text: "--\(name) is one of \(E.allCases.map(\.rawValue).joined(separator: ", "))") }
            return value
        }
        c.catchUp = try pick("catch-up", Schedule.CatchUp.self)
        c.concurrency = try pick("busy", Engine.Routine.Concurrency.self)
        c.gate = try pick("gate", Engine.Routine.ActivityGate.self)
        c.scope = try pick("scope", RoutineActivity.Scope.self)
        if let env = g.options["env"] { c.env = env.filter { !$0.isEmpty } }
        if g.one("variables") == "-" {
            guard let list = try? JSONDecoder().decode([RoutineVariable].self, from: input()) else { throw SkillCommand.Usage(text: "--variables - reads a JSON list on standard input") }
            c.declared = list
        }
        if g.options["no-schedule"] != nil { c.schedule = .some(nil) } else if let cron = g.one("cron") { c.schedule = .some(Schedule(cron: cron, zone: g.one("zone") ?? "", label: g.one("label"))) }
        let out = try desk.update(try SkillCommand.need(g, "routine"), base: g.one("revision").flatMap(Int.init), c, asker: asker)
        return Output(text: (["\(line(out.routine)), revision \(out.revision)"] + (out.lines.isEmpty ? ["· nothing changed"] : out.lines) + (out.undo.map { ["· back: \($0)"] } ?? [])).joined(separator: "\n"), code: 0)
    }

    private static func call(_ verb: String, _ desk: RoutineDesk, _ g: SkillCommand.Given, _ asker: RoutineAsker) throws -> Output {
        func mode() throws -> WebhookAuth.Mode? {
            guard let raw = g.one("mode") else { return nil }
            guard let m = WebhookAuth.Mode(rawValue: raw) else { throw SkillCommand.Usage(text: "--mode is one of \(WebhookAuth.Mode.allCases.map(\.rawValue).joined(separator: ", "))") }
            return m
        }
        let window = try g.one("window").map { raw -> Int in
            guard let n = Int(raw) else { throw SkillCommand.Usage(text: "--window is seconds") }
            return n
        }
        switch verb {
        case "hook":
            guard let mode = try mode() else { throw SkillCommand.Usage(text: "--mode is needed") }
            let made = try desk.hook(try SkillCommand.need(g, "routine"), mode: mode, label: g.one("label"), window: window ?? WebhookAuth.window, testing: g.options["live"] == nil, asker: asker)
            return Output(text: "\(made.trigger.id)\(g.options["live"] == nil ? ", in test: nothing runs until lampd routine live" : "")\n\(key(made.key))", code: 0)
        case "rehook":
            try desk.rehook(try SkillCommand.need(g, "trigger"), mode: try mode(), window: window, asker: asker)
            return Output(text: "changed", code: 0)
        case "send-test": return Output(text: try desk.sendTest(try SkillCommand.need(g, "trigger"), asker: asker).body, code: 0)
        case "rotate": return Output(text: "the key there was is refused from now\n" + key(try desk.rotate(try SkillCommand.need(g, "trigger"), by: asker.name)), code: 0)
        default: return Output(text: try desk.test(try SkillCommand.need(g, "trigger"), verb == "test", by: asker.name).summary, code: 0)
        }
    }

    private static func role(_ g: SkillCommand.Given) throws -> (String, String) {
        let parts = try SkillCommand.need(g, "role").split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { throw SkillCommand.Usage(text: "--role is <project>/<role>") }
        return (parts[0], parts[1])
    }

    private static func standing(_ verb: String, _ desk: RoutineDesk, _ g: SkillCommand.Given, _ asker: RoutineAsker) throws -> Output {
        if verb == "standing" {
            let (project, name) = try role(g)
            return Output(text: StandingCheck.guidance(try desk.standing(project: project, role: name), stamp: { stamp($0) }) ?? "no standing checks", code: 0)
        }
        guard let outcome = StandingCheck.Outcome(rawValue: try SkillCommand.need(g, "outcome")) else { throw SkillCommand.Usage(text: "--outcome is acted or nothing_needed") }
        let run = try desk.report(try SkillCommand.need(g, "routine"), outcome, note: g.one("note"), asker: asker)
        return Output(text: "\(run.id) \(outcome.rawValue)", code: 0)
    }

    private static func timer(_ verb: String, _ desk: RoutineDesk, _ g: SkillCommand.Given, _ input: () -> Data, _ asker: RoutineAsker) throws -> Output {
        if verb == "timers" {
            let rows = try desk.timers().map { t in
                "\(t.project)/\(t.role)  " + (t.policy.map { $0.enabled && $0.every > 0 ? "every \($0.every) s" : "off" } ?? "cannot be read: it never wakes")
            }
            return Output(text: rows.isEmpty ? "no role wakes by itself" : rows.joined(separator: "\n"), code: 0)
        }
        let (project, name) = try role(g)
        guard let set = g.one("set") else { return try encoded(try desk.timers().first { $0.project == project && $0.role == name }?.policy ?? RoleTimer()) }
        guard set == "-", let json = try? JSONDecoder().decode(Engine.JSON.self, from: input()), let policy = RoleTimer.read(json) else { throw RoutineDesk.Problem("standard input is no timer of a role") }
        try desk.setTimer(project, name, policy, asker: asker)
        let carried = LampDConfig.load(desk.paths.configFile).config
        let said = !(try desk.switchState().isOn) ? "the clock is off: lampd routine clock on"
            : carried.registro && carried.executor && carried.teams.contains(project) ? "the round wakes it when it is due, with its standing checks"
            : "nothing wakes \(project)'s roles on this machine: lampd config registro, executor and teams"
        return Output(text: "kept; " + said, code: 0)
    }

    private static func offer(_ verb: String, _ desk: RoutineDesk, _ g: SkillCommand.Given, _ asker: RoutineAsker) throws -> Output {
        if verb == "offers" { return try encoded(try desk.offers(project: g.one("project"), ended: { desk.task($0)?.end == .done })) }
        let id = try SkillCommand.need(g, "task")
        if verb == "decline" {
            try desk.decline(id, asker: asker)
            return Output(text: "declined: it is not offered again", code: 0)
        }
        guard let task = desk.task(id) else { throw RoutineDesk.Problem("no task \(id) of a role") }
        if verb == "accept" { return Output(text: line(try desk.accept(task, zone: try SkillCommand.need(g, "zone"), asker: asker)), code: 0) }
        guard let every = RoutineCadence.Frequency(rawValue: try SkillCommand.need(g, "every")) else { throw SkillCommand.Usage(text: "--every is daily, weekdays, weekly or monthly") }
        let day = g.one("day")
        let cadence = try RoutineCadence(every, dayOfWeek: day.flatMap(RoutineCadence.Day.init), dayOfMonth: every == .monthly ? day.flatMap(Int.init) : nil, time: try SkillCommand.need(g, "time"))
        try desk.offer(task, .init(title: try SkillCommand.need(g, "title"), instructions: try SkillCommand.need(g, "instructions"), message: g.one("message"), cadence: cadence), asker: asker)
        return Output(text: "offered: \(cadence.words). The person accepts or declines; you are not woken by it", code: 0)
    }
}
