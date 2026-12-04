import Foundation
import LampBoardCore
import LampDKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

// lampd: LampBoard's service on a Linux machine (ADR-65 of the node's register,
// §2.1 of the mobile plan). In this first form it reads Claude Code's files
// with the Core's rules and serves them to the phone over `v1`; it binds no
// network port and takes no hook (W3, "in the shade").
//
//   lampd serve                       the service (systemd --user)
//   lampd v1-stdio --device <id> [--role read|action]
//                                     the command a read key is forced to run
//   lampd devices add --name <name> --read '<key>' --action '<key>' [--id <id>]
//                     [--from <network,…>] [--command <path>]
//   lampd devices list
//   lampd devices revoke <id>
//   lampd status                      what the running service says of itself
//   lampd doctor                      everything lampd depends on, read only
//   lampd usage [--cached]            this machine's allowance, asked once (or as last kept)
//   lampd name [<name>]               the machine's name on the phones, shown or set
//   lampd look                        asks the service to look at the files now
//   lampd compare                     the service's lamps against the phone's look, now
//   lampd replay <flow.jsonl>         recorded hooks, reduced as the tee will
//   lampd mac-link                    what the Mac's tunnel runs here: beats up, the Mac's lines down (W5)
//   lampd routes                      the hooks' port's route table, as JSON
//   lampd rows                        the rows the service serves now, as JSON
//   lampd release                     the hooks' port back to the Mac, until the file it leaves is removed
//   lampd projects list | attach -- <folder> | detach -- <folder>
//                                     the projects kept in the list (JSON, as the phone reads it)
//   lampd move [--session <id>] -- <folder> | --back
//                                     a session moved to another project by the person (D184)
//   lampd item <verb> …               the Registro: new, show, list, digest, probe, answer, seen, resolve, withdraw,
//                                     snooze, give, gone, close, message, relink, note, say, tick, wake, reopen, change,
//                                     settle, retry, join, attach, file, done, prior, stats, respond, skip, dismiss, revision, deliver, resubmit, review (ADR-69, docs/10)
//   lampd language [system|<tag>]     the language agents write to the person in
//   lampd inbox [--json]              the Inbox as it stands now
//   lampd today [--json]              the Today page: the day's readings, the Inbox's news, the sessions (D4)
//   lampd collect [--since 6h]        the net over this machine's transcripts, since the last run
//   lampd handoff --session <id>      the note a fresh session starts from (24 KB at most)
//   lampd tokens --session <id>       what a conversation cost, one message counted once
//   lampd rotation --session <id> [--cwd dir] [--instructions fp]   rotate to a fresh session? (§9)
//   lampd task run --spec <file.json> a task run headless, by Claude Code or a command; the result as the executor's contract
//                                     (exit 0 pass, 1 fail, 3 can't tell)
//   lampd task start --spec <file.json> [--auto]   the same task as a transient systemd unit, its row written first
//                                     (exit 0 launched, 3 held by a cap or queued, 1 refused or failed)
//   lampd task resume --id <task>     a deferred, suspended or cut-short task started again, on its last session
//   lampd task stop --id <task>       its run stopped: written first, done only when its process is gone
//   lampd task list                   the tasks and their last runs
//   lampd task live [--id <task>] [--json]   the runs going: what each does, how long it has written nothing
//   lampd task log --id <task> [--run n] [--follow] [--show tools|errors] [--find words] [--json | --raw]   a run's log (30 days)
//   lampd task quiet --id <task> --wait <minutes> | --fine   the person's word on a run that writes nothing
//   lampd costs [--by role|model|…]   what was spent, and what is missing of the figure
//   lampd budget list | set | raise | keep | close | log   the caps: changed by the person alone
//   lampd round                       one Registro round now, with it, where `executor` is on, the wakes of the teams named in `teams`
//   lampd skill [--reference tasks|teams|commands|examples] | path | list | hook   the agents' manual (D236)
//   lampd team check <folder>         a team folder's format: TEAM.md, agents/<role>/AGENTS.md, .lampboard.yaml
//   lampd team wake --project p [--trigger t] [--role r]   a director's wake: run, skip or hold, and why (§9)
//   lampd team done --project p [--role r] [--failed] [--progress|--no-progress]   the run it let go ended
//   lampd team log --project p [--role r]                   the wakes skipped and held, with their reasons
//   lampd team apply --folder f [--files -]                 a team from the Hub written, checked, put in teams.json
//   lampd team live                                         every team as it runs, as JSON (what the Mac draws)
//   lampd team files --folder f                             a team's files, as JSON (where «Change team…» starts)
//   lampd role test --project p [--role r] [--no-hello] [--json]   a role's environment tested: its folder, its agent's program
//                                     and version, how it signs in, then the agent asked to say hello (that spends; --no-hello
//                                     does not). Exit 0 pass, 3 to look at, 1 failed. No credential file is opened
//   lampd role list --project p [--json] | pause|resume|terminate|retry --project p --role r   a role's life (D230): the person's
//                                     to ask, never an agent's. Pause stops its run; resume lifts your pause alone; exit 3 while a
//                                     process of it is still there
//   lampd role chart --project p [--role r] [--json]   the team as a tree, or who one role answers to
//   lampd role files|read|write|remove --project p --role r [--path f]   a role's files: read by anybody, changed by the person
//   lampd role approve|reject --project p --role r   your answer to the proposal of that role: a yes writes it, tests it, and
//                                     only then it is ready (the test starts its agent once and spends)
//   lampd role may --project p --role r --propose on|off   whether a role may propose another: the person's to say
//   lampd role template [--name coder|qa|security|ux] [--as <name>] [--project p]   the words a new role starts from
//   lampd goal show|set --project p [--text t] [--measure m --target n --current n] [--by day] [--status s] [--owner r]
//                                     a project's one goal, the person's to set; an agent may say --current
//   lampd guard                       Claude Code's PreToolUse hook: the steps only the person takes, STOP
//   lampd stop | resume               STOP: every new step held; on resume the passed deadlines come back
//                                     (a turn already running is not interrupted)
//   lampd catalog check|list|show|file <folder>              a folder of teams and skills, read and judged
//   lampd skill audit <folder>                               a skill's files before anything is kept
//   lampd skill list|show|file|add|update|reset|remove|new|edit|rename|fork|scan|assign   the skills kept here (SkillCommand)
//   lampd routine new|list|show|schedule|reschedule|on|off|pause|resume|archive|restore|run|tick|when   received, never started (D229)
//   lampd team inputs|export|install|chat                    what a team needs, takes with it, brings in (TeamFolderCommand)
//   lampd stop | resume --project p   the same for one team: its wakes, its tasks' resumes, its deadlines and its guard;
//                                     the others go on, and a turn already running is not interrupted
//   lampd away on|off                 the person is away: destructive commands wait (D116)
//   lampd agents [--runs [--json]] | test --spec f | allow | disallow   the agents a session here can run (JSON); the executor's; a spec tried; what you let a role be run by
//   lampd version

signal(SIGPIPE, SIG_IGN)
setvbuf(stdout, nil, _IOLBF, 0)

let version = LampDVersion.current
let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "task", arguments.dropFirst().first == "exec" { RunSignals.shared.listen() } // a run's stop may come before its first line
let environment = ProcessInfo.processInfo.environment
let paths = LampDPaths.current(environment: environment)
// The machine's engine as the service runs with it, also for a lampd started over ssh (J6).
ClaudeEngine.fallback = MachineEngine.resolve(environment: environment, paths: paths)
/// Where this binary is, on Linux; the words it was started with elsewhere.
let selfPath = (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")) ?? CommandLine.arguments[0]
let (config, configProblem) = LampDConfig.load(paths.configFile)

func fail(_ message: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data("lampd: \(message)\n".utf8))
    exit(code)
}

func said(_ output: TeamCommand.Output) -> Never {
    if output.code != 0 { fail(output.text, code: output.code) }
    print(output.text)
    exit(0)
}

func option(_ name: String, in list: [String] = arguments) -> String? {
    guard let index = list.firstIndex(of: "--\(name)"), index + 1 < list.count else { return nil }
    return list[index + 1]
}

func usage() -> Never {
    print("""
    usage: lampd serve | v1-stdio --device <id> [--role read|action] | devices add|list|revoke |
           status | doctor | usage | look | replay <flow.jsonl> | projects | folders | places | answers | move | name [<name>] |
           mac-link | routes | rows | release | item | interview | work | inbox | today | collect | handoff | tokens | rotation | task run|start|resume|stop|list|live|log|quiet | skill | round | team | role | goal | catalog | routine | guard | stop | resume | away |
           agents | version
    """)
    exit(2)
}

// Before any verb: `--help`, and what the verb does not know, print its usage
// and touch nothing (`lampd stop --help` had turned the global STOP on).
if ["help", "--help", "-h", nil].contains(arguments.first) { usage() }
if case .refused(let why, let code) = LampDArguments.check(arguments) {
    FileHandle.standardError.write(Data("lampd: \(why)\n".utf8))
    exit(code)
}
// A first task's run, by its unit or, cut from its parents' cgroup, proved by them or its token (G2).
if let why = InterviewDesk.refusal(arguments, task: RoutineAsker.currentTask() ?? RunScope.proved(environment: environment, paths: paths)?.run.map { String($0.split(separator: "#").first ?? "") },
                                   paths: paths) { fail(why, code: 1) }

// Inside a run the executor started: its own project's items, and nothing of the person's.
// `task exec` is the unit's own command, not the run's.
if arguments.prefix(2) == ["task", "exec"], let why = RunScope.execRefusal(task: option("id")) { fail(why, code: 1) }
let bound = arguments.prefix(2) == ["task", "exec"] ? nil : RunScope.current(arguments, environment: environment, paths: paths)
// A watchdog's run reopens work of the tree it watches (E-M6): before the rules that keep `item reopen` the person's.
if arguments.prefix(2) == ["item", "reopen"], let scope = bound?.scope, let run = scope.run, let watching = WatchdogScope.watched(run: run, paths: paths) {
    let r = WatchdogCommand.reopen(paths: paths, item: option("item"), why: option("why"), run: run, role: scope.role.map { TaskRecord.TeamRef(project: scope.project, role: $0) },
                                   watching: watching, now: Date())
    print(r.text); exit(r.code)
}
if let bound, let why = bound.scope?.refusal(arguments, state: { RegistroStore(paths: paths).state() }, product: { try? ProductDesk(paths: paths).item(of: $0) }, answerable: { RequestDesk(paths: paths).mayAnswer($0, by: bound.scope) })
    ?? bound.refusal ?? WatchdogScope.refusal(arguments, run: bound.scope?.run, paths: paths) { fail(why, code: 1) }
if let why = PersonOnly.gate(arguments, caller: { .current(environment: environment) }) { fail(why, code: 1) }
proveRuns()
// Agents putting away the person's cards, and the person's word on it (D420).
if let tidied = TidyCommand.output(arguments, paths: paths, who: { .init(actor: RoleAssignDesk.current(paths: paths, environment: environment, scope: bound?.scope), asker: RequestAsker.current(environment: environment, scope: bound?.scope), scope: bound?.scope, session: Caller.session(environment: environment)) }, input: { FileHandle.standardInput.readDataToEndOfFile() }) { said(tidied) }
if let rules = AgentRulesCommand.output(arguments, paths: paths, caller: { Caller.current(environment: environment) }) ?? RetriesCommand.output(arguments, paths: paths) ?? WatchdogCommand.output(arguments, paths: paths)
    ?? WorkspaceCommand.output(arguments, paths: paths, caller: { Caller.current(environment: environment) }) { said(rules) }

switch arguments.first {
case "serve":
    if let problem = configProblem { FileHandle.standardError.write(Data("lampd: \(problem)\n".utf8)) }
    MachineEngine.record(environment: environment, paths: paths)
    let hookPort: UInt16?
    switch HookPortOverride.port(environment: environment, paths: paths) {
    case .success(let port): hookPort = port
    case .failure(let error): fail("\(error)")
    }
    let service = LampDService(paths: paths, config: config, version: version, log: LampDLog(file: nil),
                               testHooks: environment["LAMPD_TEST_HOOKS"] == "1", hookPortOverride: hookPort)
    exit(service.run())

case "mac-link":
    macLinkVerb()

case "item", "voce":
    refuseWhatACheckerMayNot()
    if arguments.dropFirst().first == "digest" {
        // For whatever wakes a director: what changed of class since the last
        // digest, and its fingerprint. Exit 3 when there is nothing new — the
        // same fingerprint as --last, or nothing at all: no model is called.
        guard let project = option("project") else { fail("item digest needs --project") }
        let since = option("since").flatMap { RegistroCommand.parseDate($0, now: Date()) }
        let digest = RegistroDigest.make(RegistroStore(paths: paths).state(), project: project, since: since, now: Date(),
                                         director: TeamsConfig.load(paths.teamsFile).projects[project]?.director)
        if digest.isEmpty || option("last") == digest.fingerprint { exit(3) }
        print("fingerprint \(digest.fingerprint)")
        print(digest.lines.joined(separator: "\n"))
        exit(0)
    }
    if arguments.dropFirst().first == "bug" { let r = WatchdogCommand.bug(paths: paths, from: option("from"), title: option("title"), detail: option("detail"), evidence: WatchdogCommand.evidence(arguments), role: bound?.scope.flatMap { s in s.role.map { TaskRecord.TeamRef(project: s.project, role: $0) } } ?? MonitorCommand.role(paths: paths, cgroup: (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? ""), watching: WatchdogScope.watched(run: bound?.scope?.run, paths: paths), now: Date()); print(r.text); exit(r.code) }
    if arguments.dropFirst().first == "monitor" { let r = MonitorCommand.run(paths: paths, option: { option($0) }, clear: arguments.contains("--clear"), person: Caller.current(environment: environment) == .person, role: MonitorCommand.role(paths: paths, cgroup: (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? ""), now: Date()); print(r.text); exit(r.code) }
    if let replied = RequestReplyCommand.output(arguments, paths: paths, scope: bound?.scope, input: { FileHandle.standardInput.readDataToEndOfFile() }) { said(replied) }
    if arguments.dropFirst().first == "list" {
        // For the director and the agents: the items of a project, a kind, open only.
        let kind = option("kind").flatMap(ItemKind.init(rawValue:))
        if option("kind") != nil, kind == nil { fail("item list: --kind is one of \(ItemKind.allCases.map(\.rawValue).joined(separator: ", "))") }
        print(RegistroCommand.listJSON(RegistroStore(paths: paths).state(), project: option("project"), kind: kind,
                                       openOnly: arguments.contains("--open")))
        exit(0)
    }
    if let done = ItemFilesCommand.run(arguments, paths: paths) ?? ProductCommand.files(arguments, paths: paths, environment: environment) {
        FileHandle.standardOutput.write(done.output)
        if let problem = done.problem { fail(problem, code: 1) }
        exit(0)
    }
    if arguments.dropFirst().first == "show" {
        // For the agent that asked: where its item stands, and the answer.
        let store = RegistroStore(paths: paths)
        let state = store.state()
        guard let id = option("item"), let entry = state[id] else { fail("no such item", code: 1) }
        let route = ItemReach(paths: paths, state: state).route(entry)
        print(RegistroCommand.showJSON(entry, route: route, request: RequestDesk(paths: paths).shown(entry),
                                        products: ((try? ProductDesk(paths: paths).list(item: id)) ?? []).map(ProductCommand.plain)))
        // Read by the conversation it was going to: nothing else carries it.
        if let event = RegistroCommand.read(entry, by: environment["CLAUDE_CODE_SESSION_ID"], route: route, now: Date()) { try? store.append(event) }
        exit(0)
    }
    if arguments.dropFirst().first == "product" {
        switch ProductCommand.run(Array(arguments.dropFirst(2)), desk: ProductDesk(paths: paths), run: bound?.scope?.run, now: Date()) {
        case .success(let text): print(text)
        case .failure(let error): fail("\(error)", code: 1)
        }
        exit(0)
    }
    if arguments.dropFirst().first == "stats" {
        switch RegistroCommand.stats(Array(arguments.dropFirst(2)), events: RegistroStore(paths: paths).load().events, now: Date()) {
        case .success(let text): print(text)
        case .failure(let error): fail("\(error)")
        }
        exit(0)
    }
    if arguments.dropFirst().first == "done" {
        let query = DoneQuery(query: option("search"), by: option("by"), project: option("project"), before: option("before"),
                              limit: option("limit").flatMap(Int.init), view: option("view"), outcome: option("outcome"), agent: option("agent"),
                              source: option("source"), since: option("since").flatMap { RegistroCommand.parseDate($0, now: Date()) })
        if let why = query.problem { fail(why) }
        let encoder = V1Codec.encoder()
        if let data = try? encoder.encode(ItemReach.done(paths: paths, query, now: Date())) { print(String(decoding: data, as: UTF8.self)) }
        exit(0)
    }
    if arguments.dropFirst().first == "prior" {
        // What was already decided, before asking: one line each, best first.
        guard let project = option("project") else { fail("item prior needs --project") }
        let words = arguments.dropFirst(2).filter { !$0.hasPrefix("--") && $0 != project }.joined(separator: " ")
        let state = RegistroStore(paths: paths).state()
        for found in ItemPriors.find(words, project: project, in: state) {
            print("\(found.prior.item)  \(ISO8601DateFormatter().string(from: found.prior.at))  \(found.prior.text)")
        }
        exit(0)
    }
    // A cap's card is the person's alone: its answer raises the cap. Said first, as the most
    // particular of the refusals that follow.
    if let id = option("item"), BudgetCommand.isBudget(id), !["show", "list"].contains(arguments.dropFirst().first ?? ""),
       let why = PersonOnly.refusal(.current(environment: environment), to: "answer for a cap") { fail(why, code: 1) }
    // What answers, settles or does in the person's name is not an agent's, inside a run or out (A-D07).
    if let why = PersonVerbs.refusal(arguments, caller: { Caller.current(environment: environment) }) { fail(why, code: 1) }
    // Whose a run is, read once: what its token is bound to (D267), else what it was told (D239).
    let asker = RequestAsker.current(environment: environment, scope: bound?.scope)
    // What it signs as is its own: said before whose items it may touch, as the more particular.
    if RequestAsker.signing.contains(arguments.dropFirst().first ?? ""),
       let why = asker.refusal(session: option("session"), role: option("role"), author: option("author") ?? option("by")) { fail(why, code: 1) }
    // A role proposal is not an agent's to answer, nor a role's to write that may not (D232).
    let actor = RoleAssignDesk.current(paths: paths, environment: environment, scope: bound?.scope)
    if let why = RoleHireDesk.refusal(arguments, paths: paths, caller: .current(environment: environment), actor: actor, session: Caller.session(environment: environment)) { fail(why, code: 1) }
    // Another's item, or work for another role: what the person allows it (D272).
    if let why = RoleAssignDesk(paths: paths).refusal(arguments, by: actor) { fail(why, code: 1) }
    // The person's verbs, and a device's word, through their door (D267).
    if let why = PersonOnly.item(arguments, caller: { .current(environment: environment) }, door: { Caller.currentDoor() }) {
        // The iPhone reads what this prints, and nothing of the other stream.
        if arguments.contains(NodeAction.device) { print(why) }
        fail(why, code: 1)
    }
    let mine = environment["CLAUDE_CODE_SESSION_ID"].flatMap { V1Validation.isSessionId($0) ? $0 : nil }
    if let answer = RequestCommand.answer(Array(arguments.dropFirst()), desk: ItemDesk(paths: paths), caller: Caller.current(environment: environment), now: Date(),
                                          input: { FileHandle.standardInput.readDataToEndOfFile() }) {
        switch answer {
        case .failure(let error): fail("\(error)", code: 1)
        case .success(let said):
            print(said)
            // The answer goes to the agent that asked, if its session runs here.
            if let item = option("item") { AnswerCourier(paths: paths).run(now: Date(), only: [item]) }
            exit(0)
        }
    }
    // An agent's word, whether or not it says which conversation it is of.
    let inSession = mine != nil || actor.isAgent
    if let (action, device) = RegistroCommand.action(Array(arguments.dropFirst()), inSession: inSession) {
        // What the person does from a phone or a terminal, carried out here and now.
        var desk = ItemDesk(paths: paths)
        desk.actor = actor
        let now = Date()
        // The iPhone reads what this prints, and nothing of the other stream.
        func refuse(_ why: String) -> Never {
            if device == NodeAction.device { print(why) }
            fail(why, code: 1)
        }
        do { if let refused = try desk.take(action, device: device, now: now) { refuse(refused.why) } } catch { refuse("\(error)") }
        for event in desk.follow(action, device: device, now: now) {
            if case .delivery(_, _, .failed, let detail?) = event.change { FileHandle.standardError.write(Data("lampd: \(detail)\n".utf8)) }
        }
        _ = try? RequestDesk(paths: paths).reconcile(RegistroStore(paths: paths).state(), now: now)
        if let entry = RegistroStore(paths: paths).state()[action.item] {
            print(RegistroCommand.said(action.verb, entry))
            // Given to a role that cannot work on it now: why it waits, in plain words (T-C12).
            if action.verb == .give, case .waits(let words, _)? = RoleAssignDesk(paths: paths).given(entry) { print(words) }
        }
        exit(0)
    }
    let teams = TeamsConfig.load(paths.teamsFile)
    let store = RegistroStore(paths: paths)
    let filer: (String, String?) -> String? = { project, role in
        mine.flatMap { ItemReach(paths: paths, state: store.state()).filer(session: $0, project: project, role: role) }
    }
    var words = Array(arguments.dropFirst())
    // A run's item is its role's, said or not.
    if words.first == "new" || words.first?.hasPrefix("--") == true, option("role") == nil, let role = asker.scope?.role { words += ["--role", role] }
    // A run's word on an item is its role's, whoever owns the item, whatever the verb that says it:
    // a comment, a resolve, a withdraw, a close (A-M08, red 13; E-M3, the fold reads who closed it).
    if let verb = words.first, RegistroCommand.signed.contains(verb), option("by") == nil, let role = asker.scope?.role { words += ["--by", role] }
    var asked: ItemRequest?
    // The run that has a piece of work says it is done; another's is refused (Paperclip's assignee, by its run).
    var hold: WorkCloser.Hold?
    if words.first == "resolve", let id = option("item") {
        switch WorkCloser.verdict(id, scope: RunScope.proved(environment: environment, paths: paths), paths: paths) {
        case .holder(let held): hold = held
        case .refused(let why): fail("\(id): \(why)", code: 1)
        case .unknown: break
        }
    }
    let origin = PersonsYes.origin(of: words, environment: environment, paths: paths)
    func made(_ words: [String]) -> RegistroCommand.Outcome {
        RegistroCommand.voce(words, now: Date(), teams: teams, inSession: inSession, state: store.state(),
                             format: LampDConfig.load(paths.configFile).config.itemFormat, language: LanguageFile.sentence(paths), hold: hold,
                             byPerson: !inSession && Caller.current(environment: environment) == .person, origin: origin, filer: filer)
    }
    if arguments.dropFirst().first == "new", option("bundle") != nil {
        switch BundleCommand.run(words, desk: RequestDesk(paths: paths), asker: asker, now: Date(), input: { FileHandle.standardInput.readDataToEndOfFile() }, item: made) {
        case .failure(let error): fail("\(error)", code: 1)
        case .success(let ids): ids.forEach { print($0) }
        }
        exit(0)
    }
    if option("request") != nil {
        switch RequestCommand.read(words, input: { FileHandle.standardInput.readDataToEndOfFile() }) {
        case .failure(let error): fail("\(error)", code: 1)
        case .success(let read):
            (asked, words) = (read.request, read.words)
            // From inside a run, the run it is.
            if let run = asker.scope?.run { asked?.sourceRun = run }
        }
    }
    switch made(words) {
    case .failed(let message): fail(message)
    case .wrote(let events, var echo):
        // Another question under a key already used is refused, never dropped in silence.
        if let why = RegistroCommand.dropped(events, in: store.state()) { fail(why, code: 1) }
        // An action on an item that is not there is an error, not a quiet «done».
        if let missing = RegistroCommand.missingItem(events, in: store.state()) { fail("no such item: \(missing)", code: 1) }
        if case .created(let item)? = events.first?.change,
           let why = (try? RequestDesk(paths: paths).staleContext(item.kind, request: asked?.kind, by: asker, now: Date())) ?? nil { fail("not written: \(why)", code: 1) }
        if let asked, case .created(let item)? = events.first?.change {
            // The request and its item in one write; the same key twice is one.
            switch Result(catching: { try RequestDesk(paths: paths).file(asked, item: item, events: events, by: asker, now: Date()) }) {
            case .failure(let error): fail("not written: \(error)", code: 1)
            case .success(.refused(let why)): fail("not written: \(why)", code: 1)
            case .success(.again(let id)):
                print(id)
                exit(0)
            case .success(.written(let replaced)):
                for id in replaced { FileHandle.standardError.write(Data("lampd: it takes the place of \(id)\n".utf8)) }
                // Addressed to an agent, it went to that agent and not to the director (A-I21).
                if let to = asked.addressee { echo = echo.replacingOccurrences(of: " (to the director)", with: " (to \(to))") }
            }
        } else {
            do { try store.append(events) } catch { fail("\(error)", code: 1) }
        }
        // A write that merged into an existing item answers with that item's id,
        // so that «item show» finds it.
        let state = store.state()
        if let why = RegistroCommand.dropped(events, in: state) { fail(why, code: 1) }
        print(RegistroCommand.storedId(events, echo: echo, in: state))
        // Taught where it is read: what the item lacks, and the language to write in.
        if case .created(let item)? = events.first?.change {
            let said = (item.lacks ?? []).map { "lampd: \($0)" } + (LanguageFile.sentence(paths).map { ["lampd: \($0)"] } ?? [])
            if !said.isEmpty { FileHandle.standardError.write(Data((said.joined(separator: "\n") + "\n").utf8)) }
        }
        // Asked again and already answered: the agent has just read the answer.
        if case .created(let item)? = events.first?.change, mine != nil,
           let entry = state.all.last(where: { $0.item.identityKey != nil && $0.item.identityKey == item.identityKey }),
           RegistroState.answerStands(entry, again: item, at: item.createdAt),
           let event = RegistroCommand.read(entry, by: mine, route: ItemReach(paths: paths, state: state).route(entry), now: Date()) {
            try? store.append(event)
        }
        _ = try? RequestDesk(paths: paths).reconcile(store.state(), now: Date())
        if hold != nil || words.first == "resolve" { WorkCloser.follow(paths: paths, now: Date()) }
        // Said by a run on an item: the run's own word, kept on it (theirs: a run-authored comment counts, A-M08).
        if words.first == "say", let run = asker.scope?.run, let item = option("item") { TaskExecutor.saidBy(paths: paths, run: run, item: item, now: Date()) }
    }

case "language":
    if let value = arguments.dropFirst().first {
        do {
            guard try LanguageFile.set(value, paths: paths, now: Date()) else { fail("not a language: system, or a tag like it or en-GB") }
        } catch { fail("\(error)", code: 1) }
    }
    print(LanguageFile.chosen(paths) ?? ItemLanguage.system)

case "collect":
    // The net over this machine's transcripts: what is new since the last run.
    let store = RegistroStore(paths: paths)
    let collector = RegistroCollect(paths: paths)
    var open: [String: [(key: String, title: String)]] = [:]
    let state = store.state()
    for entry in state.all where entry.isOpen && entry.item.kind == .problem {
        if let key = entry.item.identityKey { open[entry.item.owner.project, default: []].append((key, entry.item.title)) }
    }
    let since = option("since").flatMap { RegistroCommand.parseDate("+" + $0, now: Date(timeIntervalSince1970: 0)) }
        .map { $0.timeIntervalSince1970 } ?? 6 * 3600
    let (events, memory) = collector.scan(now: Date(), maxAge: since, open: open, asked: { state.asked(by: $0, at: $1) }, memory: collector.loadMemory())
    do {
        try store.append(events)
        try collector.save(memory)
    } catch { fail("\(error)", code: 1) }
    print("\(events.count) event\(events.count == 1 ? "" : "s") from the transcripts")

case "handoff":
    // The note a rotated session starts from: deterministic, at most 24 KB.
    guard let session = option("session"), V1Validation.isSessionId(session) else { fail("handoff needs --session <id>") }
    guard let note = RegistroCollect(paths: paths).handoff(session: session) else { fail("no transcript for \(session)", code: 1) }
    print(note)

case "tokens":
    // What a conversation cost: four counters apart, one message counted once.
    guard let session = option("session"), V1Validation.isSessionId(session) else { fail("tokens needs --session <id>") }
    let since = option("since").flatMap { RegistroCommand.parseDate($0, now: Date()) }
    guard let t = RegistroCollect(paths: paths).tokens(session: session, since: since) else { fail("no transcript for \(session)", code: 1) }
    print(#"{"calls":\#(t.calls),"sidechainCalls":\#(t.sidechainCalls),"input":\#(t.input),"cacheWrite":\#(t.cacheWrite),"cacheRead":\#(t.cacheRead),"output":\#(t.output),"contextPerCall":\#(t.contextPerCall)}"#)

case "rotation":
    // Whether a long session should give way to a fresh one (§9). lampd launches
    // nothing (D179): the waker reads this, starts the fresh session from
    // `lampd handoff`, and relinks the items with `lampd item relink`.
    guard let session = option("session"), V1Validation.isSessionId(session) else { fail("rotation needs --session <id>") }
    let collect = RegistroCollect(paths: paths)
    guard let t = collect.tokens(session: session, since: nil) else { fail("no transcript for \(session)", code: 1) }
    // A folder whose CLAUDE.md and AGENTS.md are gone has changed its
    // instructions too: "none" is a fingerprint, not an unknown.
    let now = option("cwd").map { RegistroCollect.instructionsFingerprint($0) ?? "none" }
    let reason = SessionRotation.decide(t, now: Date(), instructionsAtStart: option("instructions"), instructionsNow: now)
    // Counted only when the note carries the conversation: its framing alone is no note.
    let note = reason == nil ? nil : collect.handoff(session: session)
    let noteBytes = note.map { SessionHandoff.hasHistory($0) ? $0.utf8.count : 0 } ?? 0
    print(#"{"rotate":\#(reason.map { "\"\($0.rawValue)\"" } ?? "null"),"lastContext":\#(t.lastContext),"betweenTurns":\#(t.betweenTurns),"handoffBytes":\#(noteBytes),"instructions":\#(now.map { "\"\($0)\"" } ?? "null")}"#)
    // A rotation without its note is no rotation: say so, so the waker keeps the session.
    if reason != nil && noteBytes == 0 { exit(4) }

case "inbox":
    // The badge's figures, and no item's words (A-A34).
    if arguments.contains("--counts") { let out = InboxCountsCommand.run(paths: paths, json: arguments.contains("--json")); print(out.text); exit(out.code) }
    let store = RegistroStore(paths: paths)
    let state = store.state()
    let beat = (try? FileManager.default.attributesOfItem(atPath: paths.rowsFile)[.modificationDate]) as? Date
    let inbox = ItemReach.inbox(paths: paths, state: state, now: Date(), heartbeat: beat)
    if arguments.contains("--json") {
        print(RegistroInboxJSON.encode(inbox))
    } else {
        print(RegistroCommand.inboxText(inbox))
    }

case "today":
    // The Today page (D4) as this machine has it: its readings, its Inbox, and
    // its sessions when the service answers. `--json`: the readings as they travel.
    let now = Date()
    if arguments.contains("--json") {
        print(TodayJSON.encode(NodeToday.payload(folder: NodeToday.folder(paths: paths, config: config), at: now)))
        exit(0)
    }
    let rows = LampDStatus.ask(paths.socket, line: "rows", timeout: 5)
        .flatMap { try? V1Codec.decoder().decode([V1Row].self, from: Data($0.utf8)) } ?? []
    let page = NodeToday.page(paths: paths, config: config, rows: rows, at: now)
    print(NodeToday.text(page.today, skipped: page.skipped))

case "grant":
    let output = GrantCommand(paths: paths, caller: Caller.current(environment: environment)).run(arguments, option: { option($0) }, home: environment["HOME"] ?? paths.home)
    if output.code != 0 { fail(output.text, code: output.code) }; print(output.text)
case "task":
    taskVerb()

case "pattern":
    // A child of lampd's own (`PatternChild`): stopped when its time is up.
    guard let failed = PatternChild.child(FileHandle.standardInput.readDataToEndOfFile()) else { exit(1) }
    print(failed)

case "work": exit(WorkCommand.main(arguments, paths: paths))
case "folder":
    if let why = PersonVerbs.refusal(arguments, caller: { Caller.current(environment: environment) }) { fail(why, code: 1) }
    exit(FolderCommand.main(arguments, paths: paths, environment: environment))

case "costs", "budget":
    let said = CostsVerb.run(arguments, paths: paths, environment: environment)
    if said.code == 0 { print(said.text) } else { fail(said.text, code: said.code) }

case "round":
    // One round of the Registro now: what the service does every two minutes.
    do {
        let events = try RegistroRound(paths: paths).run(now: Date())
        print("\(events.count) event\(events.count == 1 ? "" : "s")")
    } catch { fail("\(error)", code: 1) }
case "interview":
    // A run proved by its parents or, cut from them, by its own token in its own unit (G2).
    let provedRun = RunScope.proved(environment: environment, paths: paths)
    let interviewAsker = provedRun.flatMap { run in run.role.map { RoutineAsker.role(project: run.project, role: $0) } } ?? .current(paths: paths)
    let output = InterviewCommand.run(arguments, paths: paths, input: { FileHandle.standardInput.readDataToEndOfFile() }, asker: interviewAsker,
                                      task: provedRun?.run.map { String($0.split(separator: "#").first ?? "") } ?? RoutineAsker.currentTask(),
                                      launch: InterviewDesk.launch({ TaskExecutor.live(paths: paths, config: config, environment: environment) }))
    if output.code == 2 { fail(output.text) }
    print(output.text)
    exit(output.code)
case "action":
    let output = AskFirstCommand.run(arguments, paths: paths, input: { FileHandle.standardInput.readDataToEndOfFile() }, environment: environment)
    if output.code == 2 { fail(output.text) }
    print(output.text)
    exit(output.code)
case "routine":
    let output = RoutineCommand.run(arguments, paths: paths, input: { FileHandle.standardInput.readDataToEndOfFile() }, asker: .current(paths: paths))
    if output.code == 2 { fail(output.text) }
    print(output.text)
    exit(output.code)
case "catalog", "skill":
    // The agents' manual, as this binary has it (D236): any agent's to read.
    if arguments.first == "skill", ManualCommand.asks(arguments) {
        let words = arguments.dropFirst().filter { !$0.hasPrefix("--") && $0 != option("reference") }
        switch ManualCommand.run(AgentSkill(paths: paths), words: Array(words), reference: option("reference")) {
        case .success(let text): print(text)
        case .failure(let error): fail("\(error)", code: 1)
        }
        exit(0)
    }
    if let why = RoutineAsker.current(paths: paths).refusal(arguments) { fail(why, code: 1) }
    let output = arguments.first == "catalog" || (arguments.count > 1 && arguments[1] == "audit") ? CatalogCommand.run(arguments)
        : SkillCommand.run(arguments, paths: paths, input: { FileHandle.standardInput.readDataToEndOfFile() })
    if output.code == 2 { fail(output.text) }
    print(output.text)
    exit(output.code)
case "team":
    teamVerb()

case "role":
    let (output, data) = RoleVerb.run(arguments, paths: paths, environment: environment)
    if let data { FileHandle.standardOutput.write(data); exit(0) }
    if output.code == 2 { fail(output.text) }
    print(output.text)
    exit(output.code)

case "ask": // A team page's ask from a phone, one JSON object on standard input (mock 8).
    let asked = TeamAskDesk.run(input: FileHandle.standardInput.readDataToEndOfFile(), paths: paths, environment: environment); print(asked.text); exit(asked.code)

case "goal":
    let output = GoalCommand.run(arguments, paths: paths, caller: .current(environment: environment), now: Date())
    if output.code == 2 { fail(output.text) }
    print(output.text)
    exit(output.code)

case "guard":
    // Never in the way by accident: an input it cannot read lets the call go.
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let call = OnlyYouGuard.parseHookInput(input) else { exit(0) }
    let switches = RegistroSwitches(paths: paths)
    // The global STOP, or the STOP of the project the call is made in.
    let situation = OnlyYouGuard.Situation(stopped: switches.stopped(cwd: call.cwd), away: switches.away,
                                           settings: switches.guardSettings(cwd: call.cwd))
    if let out = OnlyYouGuard.hookOutput(OnlyYouGuard.check(tool: call.tool, command: call.command, path: call.path, situation)) {
        print(out)
    }
    exit(0)

case "stop":
    if let project = option("project") { said(TeamCommand.stop(paths: paths, project: project, now: Date())) }
    do { try RegistroSwitches(paths: paths).setStopped(true) } catch { fail("\(error)", code: 1) }
    print("STOP is on: every new step is held; a turn already running is not interrupted. lampd resume to go on.")

case "resume":
    if let project = option("project") { said(TeamCommand.resume(paths: paths, project: project, now: Date())) }
    let store = RegistroStore(paths: paths)
    do {
        // The new deadlines first, then STOP off: no round may find a passed
        // deadline in between (review, low).
        let now = Date()
        let back = RegistroDeadline.afterStop(store.state(), resumedAt: now)
        try store.append(back.sorted { $0.key < $1.key }.map { RegistroEvent(at: now, .rescheduled(item: $0.key, deadline: $0.value)) })
        try RegistroSwitches(paths: paths).setStopped(false)
        print("resumed: \(back.count) passed deadline\(back.count == 1 ? "" : "s") back with a new one")
    } catch { fail("\(error)", code: 1) }

case "away":
    guard ["on", "off"].contains(arguments.dropFirst().first) else { fail("away on|off") }
    let on = arguments[1] == "on"
    do { try RegistroSwitches(paths: paths).setAway(on) } catch { fail("\(error)", code: 1) }
    print(on ? "away: destructive commands wait for you" : "back")

case "rows":
    guard let answer = LampDStatus.ask(paths.socket, line: "rows", timeout: 10) else { fail("the service does not answer on \(paths.socket)", code: 1) }
    print(answer)

case "routes":
    print((try? HookRoutes.json()) ?? "[]")

case "release":
    // The service lets the port go and leaves the file that keeps it the Mac's;
    // the socket and its retry timer stop, when systemd is there.
    try? LampDPaths.makeDirectory(paths.stateDirectory)
    _ = FileManager.default.createFile(atPath: paths.releasedFile, contents: Data(), attributes: [.posixPermissions: 0o600])
    let answered = LampDStatus.ask(paths.socket, line: "release", timeout: 5) != nil
    if let systemctl = ["/usr/bin/systemctl", "/bin/systemctl"].first(where: FileManager.default.isExecutableFile) {
        _ = try? Command.run(systemctl, ["--user", "stop", "lampd-socket-retry.timer", "lampd.socket"], deadline: 10)
    }
    print(answered ? "the hooks' port is released: the Mac's tunnel takes it back by itself"
                   : "the service did not answer; \(paths.releasedFile) keeps the port the Mac's at its next start")
    print("to take it again: rm \(paths.releasedFile) && systemctl --user start lampd-socket-retry.timer")

case "v1-stdio":
    guard let device = option("device"), V1Validation.isSessionId(device) else { fail("v1-stdio needs --device <id>") }
    let role = option("role").flatMap(V1Role.init(rawValue:)) ?? .read
    // An action key's command is sshd's to run, for the person's phone: not an agent's.
    if role == .action, let why = PersonOnly.refusal(.current(environment: environment), to: "act as a device") { fail(why, code: 1) }
    exit(LampDStdio.run(paths: paths, config: config, version: version, device: device, role: role,
                        asked: environment["SSH_ORIGINAL_COMMAND"] ?? ""))

case "devices":
    devicesVerb()

case "status":
    guard let answer = LampDStatus.ask(paths.socket, line: "status", timeout: 10) else {
        print("{\"running\":false,\"socket\":\"\(paths.socket)\"}")
        exit(1)
    }
    print(answer)

case "name":
    // The machine's name on the phone: shown, or set (the service takes it at
    // its next start; `systemctl --user restart lampd`).
    if arguments.count < 2 {
        print(config.name)
        exit(0)
    }
    do {
        let name = try LampDConfig.setName(arguments.dropFirst().joined(separator: " "), at: paths.configFile)
        print("this machine is now «\(name)» for the phones; restart the service: systemctl --user restart lampd")
    } catch {
        fail("\(error)", code: 2)
    }

case "look":
    guard let answer = LampDStatus.ask(paths.socket, line: "look", timeout: 25) else { fail("the service does not answer", code: 1) }
    print(answer)
    exit(answer.hasPrefix("ok") ? 0 : 1)

case "doctor":
    let lines = LampDDoctor.run(paths: paths, config: config, configProblem: configProblem)
    for line in lines {
        let mark = line.verdict == .green ? "✓" : line.verdict == .yellow ? "⚠" : "✗"
        print("\(mark) \(line.text)")
    }
    exit(lines.contains { $0.verdict == .red } ? 1 : 0)

case "usage":
    if arguments.contains("--cached") {
        // What the service's refresher last wrote ("allowance": true in the configuration).
        guard let data = FileManager.default.contents(atPath: paths.allowanceFile),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            fail("no reading kept: the service asks only with \"allowance\": true in \(paths.configFile)", code: 1)
        }
        print("read at \(object["at"] as? String ?? "?")")
        for line in object["lines"] as? [String] ?? [] { print(line) }
        exit(0)
    }
    let reading = LampDUsage.read(paths: paths, name: config.name)
    for line in LampDUsage.lines(reading) { print(line) }
    exit(reading.reports.isEmpty ? 1 : 0)

case "replay":
    guard arguments.count >= 2, let text = try? String(contentsOfFile: arguments[1], encoding: .utf8) else {
        fail("replay <flow.jsonl>")
    }
    do {
        let steps = HookReplay.replay(try HookReplay.events(in: text), workspace: option("workspace") ?? "/tmp/lampd-replay",
                                      start: Date(timeIntervalSince1970: 1_800_000_000))
        let data = try JSONEncoder.sorted.encode(steps)
        print(String(decoding: data, as: UTF8.self))
    } catch {
        fail("\(error)", code: 1)
    }

case "compare":
    // One rule for the files, on this machine, now: the service's rows against
    // the phone's own reading of the same files (V1ProbeSource), session by
    // session. Ids cut to eight characters; nothing of a conversation printed.
    guard LampDStatus.ask(paths.socket, line: "look", timeout: 25)?.hasPrefix("ok") == true else {
        fail("the service does not answer: nothing to compare", code: 1)
    }
    let look = LocalProbe(paths: paths).look()
    guard let reading = look.reading else { fail("the look failed: \(look.problem ?? "?")", code: 1) }
    let probe = V1ProbeSource(identity: config.identity, startedAt: Date(), journal: "compare")
    probe.absorb(reading, at: look.at)
    guard let served = LampDCompare.served(socket: paths.socket) else { fail("the service sent no state", code: 1) }
    let lines = LampDCompare.table(probe: probe.snapshot(at: Date()).rows ?? [], served: served)
    for line in lines.rows { print(line) }
    print(lines.summary)
    exit(lines.same ? 0 : 1)

case "folders":
    let listed = FoldersCommand.run(arguments, paths: paths, caller: .current(environment: environment))
    if listed.code == 1 { fail(listed.text, code: 1) }
    print(listed.text)
    exit(listed.code)

case "projects":
    // What a device asks with its action key (W3): the list, as JSON, after
    // every change. The folder comes after `--`, so a name that starts with a
    // dash is a folder and never an option.
    let store = ProjectsStore(paths: paths)
    let rest = Array(arguments.dropFirst())
    let folder = rest.firstIndex(of: "--").flatMap { $0 + 1 < rest.count ? rest[$0 + 1] : nil }
    // Which folders are projects is where an agent's runs may be (D370): the person's to say.
    if rest.first != "list", case .agent(let how) = Caller.current(environment: environment) {
        fail("which folders are projects is the person's to say (\(how))", code: 1)
    }
    do {
        switch rest.first {
        case "list": break
        case "attach":
            guard let folder else { fail("projects attach -- <folder>") }
            _ = try store.attach(folder)
        case "detach":
            guard let folder else { fail("projects detach -- <folder>") }
            _ = try store.detach(folder)
        default: fail("projects list | attach -- <folder> | detach -- <folder>")
        }
    } catch {
        fail("\(error)", code: 1)
    }
    print(String(decoding: ProjectList.encode(store.list()), as: UTF8.self))

case "move":
    // The person moves a session to another project (D184): the one this runs
    // in, or the one `--session` names. A `cd` never moves it (D183); this does,
    // for every screen at its next look. The folder comes after `--`.
    let rest = Array(arguments.dropFirst())
    let command = SessionMoveCommand(paths: paths)
    let named = option("session", in: rest)
    guard let found = named.map({ command.session(id: $0) }) ?? command.own() else {
        fail(named.map { SessionMoveCommand.Failure.noSuchSession($0).description }
             ?? SessionMoveCommand.Failure.notInASession.description, code: 1)
    }
    let folder = rest.firstIndex(of: "--").flatMap { $0 + 1 < rest.count ? rest[$0 + 1] : nil }
    do {
        if rest.contains("--back") {
            try command.back(found)
            print("\(found.sessionId.prefix(8)) is back in \(found.started)")
        } else if let folder {
            let target = try command.move(found, to: folder, base: FileManager.default.currentDirectoryPath)
            print(target == found.started ? "\(found.sessionId.prefix(8)) is back in \(target)"
                                           : "\(found.sessionId.prefix(8)) moved to \(target)")
        } else {
            fail("move [--session <id>] -- <folder> | move [--session <id>] --back")
        }
    } catch {
        fail("\(error)", code: 1)
    }
    // The phone sees it at once; the Mac at its next look at this machine.
    _ = LampDStatus.ask(paths.socket, line: "look", timeout: 25)

case "agents":
    agentsVerb()

case "version", "--version":
    print("lampd \(version)")

default:
    usage()
}

extension JSONEncoder {
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return encoder
    }
}
