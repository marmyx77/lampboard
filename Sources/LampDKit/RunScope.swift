import Foundation
import LampBoardCore

/// What a run started by the executor may say and read in the Registro (D239): its own
/// project's items, and what is addressed to its role. The person at a terminal, the Mac
/// and the phone carry no scope, and keep all of it.
///
/// The executor says it to the run's process, and the unit says it of every process in it;
/// a command that is none of an agent's is
/// refused whole, whatever the permission mode the run was given.
public struct RunScope: Sendable, Equatable {
    public static let projectVariable = "LAMPBOARD_RUN_PROJECT"
    public static let roleVariable = "LAMPBOARD_RUN_ROLE"
    public static let runVariable = "LAMPBOARD_RUN_ID"

    public var project: String
    public var role: String?
    /// Which run it is, `<task>#<n>`, when its unit says.
    public var run: String?

    public init(project: String, role: String? = nil, run: String? = nil) {
        self.project = project
        self.role = role
        self.run = run
    }

    public init?(environment: [String: String]) {
        guard let project = environment[Self.projectVariable], !project.isEmpty else { return nil }
        self.init(project: project, role: environment[Self.roleVariable]?.nilIfEmpty, run: environment[Self.runVariable]?.nilIfEmpty)
    }

    /// This process's, read as `Caller` reads who runs it: the unit of a run in the cgroup,
    /// whose task says whose it is; else what the executor told the run, in this process or
    /// in any above it, which a command that cleans or changes its own variables does not shed.
    /// - Parameters:
    ///   - above: the variables of the processes above, nearest first; asked only when needed.
    ///   - task: whose a task is; nil when it is not known here.
    public static func of(environment: [String: String], cgroup: String, above: () -> [[String: String]], task: (String) -> RunScope?) -> RunScope? {
        // A unit whose task is not known here is a run all the same: nothing is its own.
        if let id = unit(in: cgroup) { return task(id) ?? RunScope(project: "") }
        // The outermost that was told is the run's own program: what is below it may say anything.
        return above().reversed().lazy.compactMap { RunScope(environment: $0) }.first ?? RunScope(environment: environment)
    }

    public static func current(environment: [String: String], task: (String) -> RunScope?) -> RunScope? {
        let cgroup = (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? ""
        return of(environment: environment, cgroup: cgroup, above: { Self.above(ProcessInfo.processInfo.processIdentifier) }, task: task)
    }

    /// Why this process may not be the executor's own step of a task, or nil: the unit runs it,
    /// and what a run starts is inside that run.
    public static func execRefusal(task: String?, cgroup: String, above: [[String: String]]) -> String? {
        if let unit = unit(in: cgroup), unit != task { return "task exec is the unit's of \(task ?? "no task"): this is \(unit)'s" }
        if above.contains(where: { RunScope(environment: $0) != nil }) { return "task exec is the unit's, not a run's" }
        return nil
    }

    public static func execRefusal(task: String?) -> String? {
        execRefusal(task: task, cgroup: (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? "",
                    above: above(ProcessInfo.processInfo.processIdentifier))
    }

    /// The task whose unit a process is in.
    static func unit(in cgroup: String) -> String? {
        for part in cgroup.split(whereSeparator: { $0 == "/" || $0 == "\n" }) where part.hasPrefix(TaskExecutor.unitPrefix) && part.hasSuffix(".service") {
            return String(part.dropFirst(TaskExecutor.unitPrefix.count).dropLast(".service".count))
        }
        return nil
    }

    /// The variables of the programs above a process, from `/proc`; none where there is none.
    static func above(_ pid: Int32, read: (String) -> Data? = { FileManager.default.contents(atPath: $0) }) -> [[String: String]] {
        var out: [[String: String]] = [], current = pid
        for _ in 0..<64 {
            guard let stat = read("/proc/\(current)/stat").map({ String(decoding: $0, as: UTF8.self) }), let close = stat.lastIndex(of: ")"),
                  let parent = stat[stat.index(after: close)...].split(separator: " ").dropFirst().first.flatMap({ Int32($0) }), parent > 1 else { return out }
            var variables: [String: String] = [:]
            for pair in (read("/proc/\(parent)/environ") ?? Data()).split(separator: 0) {
                let text = String(decoding: pair, as: UTF8.self)
                guard let equals = text.firstIndex(of: "=") else { continue }
                variables[String(text[..<equals])] = String(text[text.index(after: equals)...])
            }
            out.append(variables)
            current = parent
        }
        return out
    }

    public var variables: [String: String?] { [Self.projectVariable: project, Self.roleVariable: role, Self.runVariable: run] }

    /// What an agent's commands must name: an item, a project, a product.
    /// What a run may call: the rest of `lampd` is the person's or the machine's, and a command
    /// added to it is refused here until it is put here.
    static let machine: Set<String> = ["guard", "skill", "version", "--version"]
    /// A role's own word on its standing checks, and its offer to repeat its task (R18,
    /// R19): whose they are, `RoutineAsker` reads from the run's unit.
    public static let routineVerbs: [String] = ["offer", "report", "standing"]
    /// A first task's own run's verbs of its interview (T-O04): the rest are the person's.
    /// Not `resolve`: the person's yes or no is never a run's. `close` only once the person said
    /// yes or no (`FirstTaskGate.mayClose`, Paperclip's onboardingFirstTaskCompletionAllowed).
    public static let interviewVerbs: [String] = ["ask", "plan", "propose", "close", "show", "state", "skill"]
    /// An ask-first action is asked by the run's own token, and read back by it (A-I30); approving it is the person's.
    static let actionVerbs: Set<String> = ["action ask", "action show"]
    static let byItem: Set<String> = ["say", "resolve", "withdraw", "note", "show", "revision", "deliver", "resubmit", "require", "monitor"]
    /// The person's cards an agent puts away under their policy, or proposes to (D420).
    static let tidy: Set<String> = ["tidy"]
    static let byProject: Set<String> = ["new", "probe", "list", "prior", "stats"]
    /// By an item or by a product of one.
    static let byProduct: Set<String> = ["product"]
    /// Another's request, of any project: whether it may is the request's own rule (A-I20).
    static let byRequest: Set<String> = ["reply"]
    /// A product bug a watchdog found: whether this run may file it is the watchdog's own rule.
    static let byWatchdog: Set<String> = ["bug"]
    /// The one list: what a run is refused, what its program may call without asking, and what
    /// docs/09 says are read from here.
    public static let itemVerbs: [String] = byItem.union(byProject).union(byProduct).union(byRequest).union(tidy).union(byWatchdog).sorted()

    /// Why this command is not the run's, or nil. Looks at nothing it does not have to.
    /// - Parameters:
    ///   - state: the Registro, read only for a command that names an item.
    ///   - product: a product's item, by the product's id.
    ///   - answerable: a request of another project this run may answer, by the request's rule.
    public func refusal(_ arguments: [String], state: () -> RegistroState, product: (String) -> String?, answerable: (String) -> Bool = { _ in false }) -> String? {
        guard let (verb, rest) = LampDArguments.find(arguments) else { return nil }
        let name = verb.path.joined(separator: " ")
        // Its own hooks run inside it, whoever it is.
        if let first = verb.path.first, Self.machine.contains(first) { return nil }
        // Whose work it is, `lampd work` reads from the processes above whoever asks (D332).
        if verb.path.first == "work" { return nil }
        if verb.path.first == "routine", verb.path.count == 2, Self.routineVerbs.contains(verb.path[1]) { return nil }
        // The role's own first task (T-O04): its questions, plan, proposals and the person's word
        // brought; `lampd interview` takes them only from the run of that very task.
        if verb.path.first == "interview", verb.path.count == 2, Self.interviewVerbs.contains(verb.path[1]) { return nil }
        // An ask-first action is asked by the run's own token, and read back by it (A-I30).
        if Self.actionVerbs.contains(name) { return nil }
        if project.isEmpty { return "this run is not known here: nothing of the Registro is its own" }
        guard verb.path.first == "item", !AgentCommands.notTheirs.contains(name) else {
            return "\(name) is not a run's: it is the person's, or the machine's"
        }
        let o = Options(rest), what = verb.path.dropFirst().first ?? ""
        // Words with a device are the person's, written in their name.
        if o.value("device") != nil { return "a device is the person's: \(name) takes none in a run" }
        if Self.byProduct.contains(what) {
            let item = o.value("item") ?? o.value("product").flatMap(product)
            return item.flatMap { refusal(item: $0, state()) }
        }
        if Self.byRequest.contains(what) { return nil }
        // Tidying (D420): its own project's cards, said by `TidyDesk`; the policy is read, and set by the person alone.
        if what == "tidy" { return tidyRefusal(verb.path.last ?? "", o, state) }
        // A product bug a watchdog found: whether this run may file it is the watchdog's own rule
        // (WatchdogCommand.bug: its run's wake is the watch of that work), as Paperclip's
        // resolveTaskWatchdogProductBugFollowUp asks the run's watchdog scope.
        if Self.byWatchdog.contains(what) { return nil }
        // The requests of every project it may answer: only those are listed.
        if what == "list", o.flag("answerable") { return nil }
        if Self.byProject.contains(what) { return refusal(project: o.value("project"), name, o, state) }
        if Self.byItem.contains(what) {
            // Read before it is answered: another project's request it may answer.
            if what == "show", let id = o.value("item"), answerable(id) { return nil }
            return o.value("item").flatMap { refusal(item: $0, state()) }
        }
        return "\(name) is not one a run uses"
    }

    private func tidyRefusal(_ verb: String, _ o: Options, _ state: () -> RegistroState) -> String? {
        switch verb {
        case "archive", "restore": return o.value("item").flatMap { refusal(item: $0, state()) }
        case "propose", "candidates": return o.value("project").flatMap { $0 == project ? nil : "this run is \(project)'s: \($0) is another project" }
        default: return nil
        }
    }

    private func refusal(project named: String?, _ name: String, _ o: Options, _ state: () -> RegistroState) -> String? {
        guard let named else { return "a run reads its own project's: say --project \(project)" }
        if named != project { return "this run is \(project)'s: \(named) is another project" }
        // Another sign of an item, and the visit it joins, are its project's too.
        for id in o.values("cause") + o.values("with") + o.values("prior") {
            if let why = refusal(item: id, state()) { return why }
        }
        return nil
    }

    /// One that is not there is the command's own to refuse.
    private func refusal(item id: String, _ state: RegistroState) -> String? {
        guard let entry = state[id] else { return nil }
        if entry.item.owner.project == project || addressed(entry) { return nil }
        return "this run is \(project)'s: \(id) is an item of another project"
    }

    /// Passed to this role when its owner was gone: `item gone` writes the director's name alone.
    static func isDirector(_ entry: RegistroState.Entry, project: String, role: String) -> Bool {
        entry.ownerGoneTo == "\(project)/\(role)" || (entry.item.owner.project == project && AssignedWork.same(entry.ownerGoneTo, role, in: project))
    }

    /// Given to its role, or passed to it when its owner was gone.
    private func addressed(_ entry: RegistroState.Entry) -> Bool {
        guard let role else { return false }
        return (entry.item.owner.project == project && AssignedWork.same(entry.givenTo, role, in: project)) || entry.givenTo == "\(project)/\(role)"
            || Self.isDirector(entry, project: project, role: role)
    }
}

extension RunScope {
    /// Whose a task is: its team's role, else its folder's project.
    public static func of(task id: String, paths: LampDPaths) -> RunScope? {
        let snapshot = TaskLedger(paths: paths).snapshot()
        guard let record = snapshot.tasks[id] else { return nil }
        let run = snapshot.lastRun(id).map { Engine.Run.id(id, $0.run) }
        return RunScope(project: record.team?.project ?? ProjectName.of(record.spec.folder), role: record.team?.role, run: run)
    }
}
