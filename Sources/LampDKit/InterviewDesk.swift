import Foundation
import LampBoardCore

/// A project's first task: its plan, its proposals, and what the person said (O03,
/// O05–O07). The decisions are in lampd's state: an agent cannot write one for the
/// person, only bring the message in which they wrote it.
public struct InterviewDesk {

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public var description: String
        init(_ text: String) { description = text }
    }

    public struct Interview: Equatable, Sendable {
        public var task: String
        public var project: String
        public var role: String
        public var mode: FirstTaskBrief.Mode
        public var plan: String?
        public var closedAt: Date?
    }

    let paths: LampDPaths
    let store: Store
    let now: () -> Date

    public init(paths: LampDPaths, now: @escaping () -> Date = Date.init) throws {
        (self.paths, self.now) = (paths, now)
        store = try Store.open(paths, now: now)
    }

    // MARK: reading

    static func interview(_ row: [String: SQLValue]) -> Interview? {
        guard let task = row["task"]?.text, let project = row["project"]?.text, let role = row["role"]?.text, let mode = row["mode"]?.text.flatMap(FirstTaskBrief.Mode.init) else { return nil }
        return Interview(task: task, project: project, role: role, mode: mode, plan: row["plan"]?.text, closedAt: RoutineDesk.date(row["closedAt"]))
    }

    public func interview(_ task: String) throws -> Interview? { try store.read { try $0.query("SELECT * FROM interviews WHERE task = ?", [.text(task)]).first.flatMap(Self.interview) } }

    public func proposals(_ task: String) throws -> [FirstTaskProposal] {
        try store.read { tx in
            try tx.query("SELECT body FROM interviewProposals WHERE task = ? ORDER BY n", [.text(task)]).compactMap { row in
                row["body"]?.text.flatMap { try? EngineRowCodec.decoder.decode(FirstTaskProposal.self, from: Data($0.utf8)) }
            }
        }
    }

    public func context(_ task: String) throws -> FirstTaskGate.Context? {
        guard let interview = try interview(task) else { return nil }
        let entries = RegistroStore(paths: paths).state().all
        var messages: [String: FirstTaskGate.Message] = [:]
        for entry in entries { for m in entry.thread.map(\.message) {
            // Their words, or their answer: not one taken back, nor one to what it asked before.
            messages[m.id] = .init(id: m.id, task: entry.item.id, isPersons: m.by == "you" && [nil, "answer"].contains(m.what), text: m.text, at: m.at)
        } }
        let known = messages, ledger = TaskLedger(paths: paths).snapshot().tasks
        let tasks = Set(ledger.keys), paths = paths
        // A run woken about the first task serves it as its own run does (T-O14).
        return FirstTaskGate.Context(task: task, plan: interview.plan.map(FirstTaskGate.hash), proposals: try proposals(task), message: { known[$0] },
                                     taskOfRun: { run in run == task ? run : Self.served(by: run, paths: paths)?.task ?? (tasks.contains(run) ? run : nil) })
    }

    // MARK: writing

    /// The person opens it, with how one task is proposed: fixed from here on.
    public func open(task: String, project: String, role: String, mode: FirstTaskBrief.Mode, asker: RoutineAsker) throws -> Interview {
        guard asker.isPerson else { throw Problem("only the person opens an interview") }
        guard TeamAction.isName(project), TeamAction.isName(role), !task.isEmpty, task.count <= 200 else { throw Problem("an interview is of a task, a project and a role") }
        try store.write { tx in
            guard try tx.query("SELECT 1 FROM interviews WHERE task = ?", [.text(task)]).isEmpty else { throw Problem("\(task) is an interview already") }
            _ = try tx.query("INSERT INTO interviews (task, project, role, mode, createdAt) VALUES (?, ?, ?, ?, ?)", [.text(task), .text(project), .text(role), .text(mode.rawValue), .text(EngineRowCodec.stamp(tx.at))])
        }
        return Interview(task: task, project: project, role: role, mode: mode)
    }

    func mine(_ task: String, _ asker: RoutineAsker) throws -> Interview {
        guard let i = try interview(task) else { throw Problem("\(task) is no interview") }
        guard asker == .role(project: i.project, role: i.role) else { throw Problem("only the role whose first task it is does this") }
        guard i.closedAt == nil else { throw Problem("the interview is closed") }
        return i
    }

    /// The plan's words, saved: a yes to the words before is none to these.
    public func plan(_ task: String, _ text: String, asker: RoutineAsker) throws -> String {
        _ = try mine(task, asker)
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words.utf8.count <= 100_000 else { throw Problem("a plan is its words") }
        try store.write { _ = try $0.query("UPDATE interviews SET plan = ? WHERE task = ?", [.text(words), .text(task)]) }
        return FirstTaskGate.hash(words)
    }

    public struct Draft: Sendable {
        public var kind: FirstTaskProposal.Kind
        public var title: String
        public var text: String
        public var options: [FirstTaskProposal.Option]
        public var max: Int?
        /// The same again is the same proposal.
        public var key: String?
        public init(kind: FirstTaskProposal.Kind, title: String, text: String, options: [FirstTaskProposal.Option] = [], max: Int? = nil, key: String? = nil) {
            (self.kind, self.title, self.text, self.options, self.max, self.key) = (kind, title, text, options, max, key)
        }
    }

    public func propose(_ task: String, _ d: Draft, asker: RoutineAsker, run: String? = nil) throws -> FirstTaskProposal {
        let i = try mine(task, asker)
        guard !d.title.isEmpty, !d.text.isEmpty else { throw Problem("a proposal has its title and its words") }
        let ids = d.options.map(\.id)
        if d.kind == .checkbox {
            guard i.plan != nil else { throw Problem("save the plan first: a checkbox proposal is of its words") }
            guard !ids.isEmpty, Set(ids).count == ids.count, ids.allSatisfy({ !$0.isEmpty }) else { throw Problem("a checkbox proposal has its options, each with an id of its own") }
        } else if !ids.isEmpty { throw Problem("a confirmation has no options") }
        let hash = d.kind == .checkbox ? i.plan.map(FirstTaskGate.hash) : nil
        return try store.write { tx in
            if let key = d.key, let had = try tx.query("SELECT body FROM interviewProposals WHERE task = ? AND key = ?", [.text(task), .text(key)]).first?["body"]?.text {
                return try EngineRowCodec.decoder.decode(FirstTaskProposal.self, from: Data(had.utf8))
            }
            let n = (try tx.query("SELECT max(n) AS n FROM interviewProposals WHERE task = ?", [.text(task)]).first?["n"]?.int ?? 0) + 1
            let made = FirstTaskProposal(n: n, kind: d.kind, title: d.title, text: d.text, options: d.options, max: d.max, plan: hash, run: run, by: asker.name, at: tx.at)
            _ = try tx.query("INSERT INTO interviewProposals (task, n, key, body, version, updatedAt) VALUES (?, ?, ?, ?, 1, ?)",
                             [.text(task), .int(Int64(n)), RoutineDesk.text(d.key), .text(RoutineDesk.json(made)), .text(EngineRowCodec.stamp(tx.at))])
            return made
        }
    }

    /// The person's own hand, or a run bringing the message they wrote.
    public func decide(_ task: String, _ n: Int, _ outcome: FirstTaskProposal.Outcome, selected: [String] = [], reason: String? = nil, message: String? = nil, run: String? = nil, asker: RoutineAsker) throws -> FirstTaskProposal {
        guard let i = try interview(task), var p = try proposals(task).first(where: { $0.n == n }) else { throw Problem("no proposal \(n) on \(task)") }
        let by: FirstTaskProposal.By
        if asker.isPerson { by = .person } else {
            guard asker == .role(project: i.project, role: i.role), let message, let run else { throw Problem("an agent brings the message in which the person said it") }
            by = .agent(run: run, message: message)
        }
        let decision = FirstTaskProposal.Decision(outcome, by: by, selected: selected, reason: reason)
        if let had = p.decision {
            guard had.outcome == outcome, had.selected == selected else { throw Problem("it was \(had.outcome.rawValue) already") }
            return p
        }
        p.decision = decision
        if outcome == .accepted, p.kind == .checkbox, p.approved.isEmpty { throw Problem("say which of its options: \(p.options.map(\.id).joined(separator: ", "))") }
        if !asker.isPerson, let c = try context(task) {
            var trial = c
            trial.proposals = [p]
            trial.plan = p.plan
            guard FirstTaskGate.decision(trial) == outcome else { throw Problem("that is no message of the person's, on this task, after it was asked") }
        }
        let saved = try save(task, p)
        try woken(i, saved)
        return saved
    }

    // theirs: server/src/services/decision-wakeup.ts#createDecisionWakeOriginAgent at dadbc495
    /// What the person decided wakes the role whose first task it is, with the decision: its
    /// next run carries the accepted scope out, or stops (T-O14). Once a proposal.
    func woken(_ i: Interview, _ p: FirstTaskProposal) throws {
        guard let d = p.decision else { return }
        let chosen = p.approved.map(\.label).joined(separator: ", ")
        let text = d.outcome == .accepted ? yesWords(i, p, chosen: chosen)
            : "The person refused proposal \(p.n), «\(Untrusted.line(p.title))»" + (d.reason.map { ": \(Untrusted.line($0))" } ?? "") + ". Make nothing of it; revise it only as they asked."
        let wake = WakeDesk.make(.init(project: i.project, role: i.role), .interactionResolved, source: .onDemand, item: i.task,
                                 payload: .object(["text": .string(text), "decision": .string(d.outcome.rawValue), "proposal": .string(String(p.n))]),
                                 by: .person, "you", key: "interview-decision:\(i.task):\(p.n)", at: now())
        _ = try TaskLedger(paths: paths).transact(now: now()) { try WakeDesk.request($0, wake) }
    }

    /// Put away without an answer: it can still be accepted.
    public func dismiss(_ task: String, _ n: Int, asker: RoutineAsker) throws {
        guard asker.isPerson, var p = try proposals(task).first(where: { $0.n == n }) else { throw Problem("only the person puts a proposal away") }
        p.dismissedAt = now()
        _ = try save(task, p)
    }

    private func save(_ task: String, _ p: FirstTaskProposal) throws -> FirstTaskProposal {
        try store.write { tx in
            _ = try tx.query("UPDATE interviewProposals SET body = ?, version = version + 1, updatedAt = ? WHERE task = ? AND n = ?", [.text(RoutineDesk.json(p)), .text(EngineRowCodec.stamp(tx.at)), .text(task), .int(Int64(p.n))])
        }
        return p
    }

    public func close(_ task: String, asker: RoutineAsker) throws {
        guard let c = try context(task), let i = try interview(task) else { throw Problem("\(task) is no interview") }
        guard asker.isPerson || (asker == .role(project: i.project, role: i.role) && FirstTaskGate.mayClose(c)) else { throw Problem("it closes when the person said yes, or no") }
        try store.write { _ = try $0.query("UPDATE interviews SET closedAt = ? WHERE task = ? AND closedAt IS NULL", [.text(EngineRowCodec.stamp($0.at)), .text(task)]) }
    }

    // MARK: the skill

    /// The first-task skill its brief names, where a run's bundle takes it from: the run
    /// of an interview's task is given it (T-O04); nil for any other task.
    public static func skill(paths: LampDPaths, task: String) -> RunBundle.Skill? {
        guard Store.exists(paths), let desk = try? InterviewDesk(paths: paths), let found = try? desk.interview(task), found.task == task else { return nil }
        let folder = paths.stateDirectory + "/skills-builtin/" + FirstTaskSkill.name, file = folder + "/SKILL.md"
        let text = Data(FirstTaskSkill.markdown.utf8)
        if FileManager.default.contents(atPath: file) != text {
            do {
                try LampDPaths.makeDirectory(folder)
                try AtomicFile.write(text, to: file, mode: 0o644)
            } catch { return nil }
        }
        return RunBundle.Skill(name: FirstTaskSkill.name, folder: folder)
    }

    // MARK: the gate

    /// What a run makes, that a first task may not before its yes: work, a hire, a
    /// deliverable, recurring work, a skill (T-O05). Asking the person is not making.
    static let makes: Set<String> = ["task run", "task start", "team wake", "team apply", "team install", "routine new", "routine offer", "routine duplicate",
                                     "skill add", "skill new", "skill fork", "item new", "item give", "item split", "item run", "item deliver", "item product",
                                     "item require", "work assign", "work part", "work depends", "work take", "role draft", "role duplicate", "role write", "role approve"]

    /// Whether these words make something; `item new --kind question` only asks the person.
    static func isMaking(_ arguments: [String]) -> Bool {
        guard arguments.count > 1, makes.contains("\(arguments[0]) \(arguments[1])") else { return false }
        if arguments[0] == "item", arguments[1] == "new", let i = arguments.firstIndex(of: "--kind"), i + 1 < arguments.count {
            return arguments[i + 1] != ItemKind.question.rawValue
        }
        return true
    }

    /// What `work depends --on` names: what the item would wait for.
    static func blockers(_ arguments: [String]) -> [String] {
        guard arguments.prefix(2) == ["work", "depends"], let i = arguments.firstIndex(of: "--on"), i + 1 < arguments.count else { return [] }
        return arguments[i + 1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Why a run of a first task may not do this yet, or nil. Another task of the same
    /// role is not held. A child made to wait for its first task is refused even after
    /// the yes: the first task waits for the child (T-O14).
    /// - Parameter task: the run's execution: the first task's own, or one woken about it (`served`).
    public static func refusal(_ arguments: [String], task run: String?, paths: LampDPaths) -> String? {
        guard let run, isMaking(arguments), Store.exists(paths),
              let desk = try? InterviewDesk(paths: paths), let interview = served(by: run, paths: paths) else { return nil }
        let task = interview.task, waits = blockers(arguments)
        guard interview.closedAt == nil else { return FirstTaskGate.dependency(of: task, waitsFor: waits) }
        guard let context = try? desk.context(task) else { return nil }
        return FirstTaskGate.creation(context, waitsFor: waits)
    }
}
