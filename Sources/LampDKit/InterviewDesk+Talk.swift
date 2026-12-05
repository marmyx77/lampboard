import Foundation
import LampBoardCore

/// The conversation of a first task, as the person has it (O03–O07, mock 7): it is
/// started, its questions answered or skipped, its proposal chosen, changed, refused
/// or put away. Every verb here is the person's but `ask`, which is the role's.
extension InterviewDesk {

    /// What starts the chief's run of its first task; the line it says. lampd gives the
    /// executor's; nothing here starts a run.
    public typealias Launch = (TaskSpec, TaskRecord.TeamRef) -> String

    /// The executor's start, for the first task's own run: it carries its first task as its piece of
    /// work, whose session every later run about it takes up (E-S1, T-O14); nil executor, it waits.
    public static func launch(_ executor: @escaping () -> TaskExecutor?, now: @escaping () -> Date = Date.init) -> Launch {
        { spec, team in executor()?.start(spec, origin: .person, team: team, item: spec.id, now: now()).line ?? InterviewCommand.waits(spec, team) }
    }

    /// The first task made: its conversation in the Registro, its interview, and its run asked of `launch`.
    public func start(project: String, role: String?, way: InterviewWire.Way, words: String?, asker: RoutineAsker, launch: Launch) throws -> (wire: InterviewWire, line: String) {
        guard asker.isPerson else { throw Problem("only the person starts a project's first task") }
        guard let team = TeamsConfig.load(paths.teamsFile).projects[project], let folder = team.folder else { throw Problem("\(project) has no team in teams.json") }
        guard let chief = role ?? team.primaryRole, chief == team.director || team.roles?.contains(chief) == true else { throw Problem("\(role ?? "nobody") is no role of \(project)") }
        // The role's own agent and engine, as a wake of it is given (TeamSpec): never one it is not; nothing is made when it cannot run.
        let agent: AgentDescriptor
        switch TeamSpec.agent(team, role: chief, registry: AgentFolders.load(paths).registry) {
        case .success(let found): agent = found
        case .failure(let why): throw Problem(why.message)
        }
        let said = words?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if way == .task { guard !said.isEmpty, said.utf8.count <= 20_000 else { throw Problem("write the task") } }
        // A second try is the first conversation still open: never a second first task (J7).
        if let open = try openInterview(project: project) {
            if !said.isEmpty { try say(open.task, said, asker: asker) }
            return (try wire(open.task), "\(project)'s first task is open already: \(open.task)")
        }
        let task = "first-\(project)-\(UUID().uuidString.lowercased().prefix(8))"
        _ = try open(task: task, project: project, role: chief, mode: .plan, asker: asker)
        try store.write { _ = try $0.query("UPDATE interviews SET way = ?, words = ? WHERE task = ?", [.text(way.rawValue), RoutineDesk.text(said.isEmpty ? nil : said), .text(task)]) }
        let brief = FirstTaskBrief.text(.plan) + "\n\n" + (way == .task ? "The person's first task, in their words:\n\n" + said : "Ask the person your three or four questions first, in one go: lampd interview ask.")
        let item = RegistroItem(id: task, kind: .question, title: "First task of \(project)", detail: brief, owner: ItemOwner(project: project, role: chief), account: team.account ?? "default",
                                author: "you", source: ItemSource(text: way == .task ? said : "Ask me a few questions", via: "lampd interview start"), createdAt: now())
        try RegistroStore(paths: paths).append(RegistroEvent(at: now(), .created(item)))
        try assigned(task, project: project, role: chief)
        let spec = TeamSpec.make(team, agent: agent, id: task, folder: folder, instructions: brief, session: nil, wake: nil)
        return (try wire(task), launch(spec, .init(project: project, role: chief)))
    }

    /// The first task is its role's piece of work from the start, given by the person and with no
    /// wake of its own: its run is started here. So the person's word on it wakes its role as on any
    /// work (E-W2), what it waits for ending wakes it (E-W16), and its runs keep one session (E-S1).
    // theirs: server/src/routes/issues.ts at dadbc495 (the onboarding first task is assigned, and queues no assignment wake)
    private func assigned(_ task: String, project: String, role: String) throws {
        let state = RegistroStore(paths: paths).state()
        _ = try TaskLedger(paths: paths).transact(now: now()) { tx in try CheckoutDesk.assign(tx, task, to: role, by: .person, state: state) }
    }

    /// The role's questions, in one go; asked again, the last ones are those.
    public func ask(_ task: String, _ questions: [InterviewWire.Question], asker: RoutineAsker) throws {
        _ = try mine(task, asker)
        let ids = questions.map(\.id)
        guard (1...6).contains(questions.count), Set(ids).count == ids.count, questions.allSatisfy({ !$0.id.isEmpty && !$0.text.isEmpty && (2...6).contains($0.options.count) }) else {
            throw Problem("one to six questions, each with an id of its own, its words and two to six options\n" + InterviewInput.questionsTakes)
        }
        guard try proposals(task).isEmpty else { throw Problem("it proposed already: the questions came before") }
        try store.write { tx in
            let n = (try tx.query("SELECT max(n) AS n FROM interviewQuestions WHERE task = ?", [.text(task)]).first?["n"]?.int ?? 0) + 1
            _ = try tx.query("INSERT INTO interviewQuestions (task, n, body, askedAt) VALUES (?, ?, ?, ?)", [.text(task), .int(Int64(n)), .text(RoutineDesk.json(questions)), .text(EngineRowCodec.stamp(tx.at))])
        }
    }

    /// The last questions asked, their answers, and whether they were skipped.
    func asked(_ task: String) throws -> (questions: [InterviewWire.Question], answers: [String: Int]?, skipped: Bool, n: Int)? {
        try store.read { tx in
            guard let row = try tx.query("SELECT * FROM interviewQuestions WHERE task = ? ORDER BY n DESC LIMIT 1", [.text(task)]).first, let body = row["body"]?.text, let n = row["n"]?.int else { return nil }
            let questions = (try? EngineRowCodec.decoder.decode([InterviewWire.Question].self, from: Data(body.utf8))) ?? []
            let answers = row["answers"]?.text.flatMap { try? EngineRowCodec.decoder.decode([String: Int].self, from: Data($0.utf8)) }
            return (questions, answers, row["skipped"]?.int == 1, Int(n))
        }
    }

    private func person(_ task: String, _ asker: RoutineAsker) throws -> Interview {
        guard asker.isPerson else { throw Problem("only the person does this") }
        guard let i = try interview(task) else { throw Problem("\(task) is no interview") }
        guard i.closedAt == nil else { throw Problem("the interview is closed") }
        return i
    }

    /// All of them, one option each: what the role reads is a message of the person's on the task.
    public func answer(_ task: String, _ answers: [String: Int], asker: RoutineAsker) throws {
        _ = try person(task, asker)
        guard let open = try asked(task), open.answers == nil, !open.skipped else { throw Problem("no questions wait for an answer") }
        for q in open.questions {
            guard let i = answers[q.id], q.options.indices.contains(i) else { throw Problem("answer every question with one of its options: \(q.id)") }
        }
        guard Set(answers.keys) == Set(open.questions.map(\.id)) else { throw Problem("those are not the questions asked") }
        try store.write { _ = try $0.query("UPDATE interviewQuestions SET answers = ?, answeredAt = ? WHERE task = ? AND n = ?", [.text(RoutineDesk.json(answers)), .text(EngineRowCodec.stamp($0.at)), .text(task), .int(Int64(open.n))]) }
        try said(task, InterviewWire.answerText(open.questions, answers), what: "answer")
    }

    public func skip(_ task: String, asker: RoutineAsker) throws {
        _ = try person(task, asker)
        guard let open = try asked(task), open.answers == nil, !open.skipped else { throw Problem("no questions wait for an answer") }
        try store.write { _ = try $0.query("UPDATE interviewQuestions SET skipped = 1, answeredAt = ? WHERE task = ? AND n = ?", [.text(EngineRowCodec.stamp($0.at)), .text(task), .int(Int64(open.n))]) }
        try said(task, InterviewWire.skippedWords, what: "answer")
    }

    public func say(_ task: String, _ words: String, asker: RoutineAsker) throws {
        _ = try person(task, asker)
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 20_000 else { throw Problem("say something") }
        try said(task, text, what: nil)
    }

    /// The person's words on the task, as the gate reads them.
    private func said(_ task: String, _ text: String, what: String?) throws {
        let message = ItemMessage(id: "m-" + UUID().uuidString.lowercased().prefix(12), by: "you", text: text, at: now(), what: what)
        try RegistroStore(paths: paths).append(RegistroEvent(at: now(), .said(item: task, message: message, back: nil)))
        // Their word on the first task wakes its role, as a comment on a piece of work does (E-W2 issue_commented):
        // under the key the look's own derivation writes, so that one word is one wake.
        guard let i = try interview(task), i.closedAt == nil else { return }
        let wake = WakeDesk.make(.init(project: i.project, role: i.role), .commented, source: .onDemand, item: task,
                                 payload: .object(["message": .string(message.id), "text": .string(text)]), by: .person, "you", key: "commented:\(task):\(message.id)", at: now())
        _ = try TaskLedger(paths: paths).transact(now: now()) { try WakeDesk.request($0, wake) }
    }

    /// A yes, a no, a change or later is for the latest proposal: a yes to another is none.
    private func latest(_ task: String, _ version: Int) throws -> FirstTaskProposal {
        guard let p = try proposals(task).last else { throw Problem("nothing is proposed yet") }
        guard p.n == version else { throw Problem("the proposal is version \(p.n) now: answer that one") }
        return p
    }

    public func choose(_ task: String, version: Int, rows: [String], asker: RoutineAsker) throws -> FirstTaskProposal {
        _ = try person(task, asker)
        let p = try latest(task, version)
        if p.kind == .confirmation, !rows.isEmpty { throw Problem("a confirmation is said yes to whole") }
        return try decide(task, p.n, .accepted, selected: rows, asker: asker)
    }

    public func change(_ task: String, version: Int, words: String, asker: RoutineAsker) throws {
        _ = try person(task, asker)
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 20_000 else { throw Problem("say what to change") }
        _ = try decide(task, try latest(task, version).n, .rejected, reason: text, asker: asker)
        try said(task, "Change it: " + text, what: nil)
    }

    public func no(_ task: String, version: Int, asker: RoutineAsker) throws {
        _ = try person(task, asker)
        _ = try decide(task, try latest(task, version).n, .rejected, asker: asker)
    }

    public func later(_ task: String, version: Int, asker: RoutineAsker) throws {
        _ = try person(task, asker)
        try dismiss(task, try latest(task, version).n, asker: asker)
    }

    /// As a screen shows it.
    public func wire(_ task: String) throws -> InterviewWire {
        guard let i = try interview(task) else { throw Problem("\(task) is no interview") }
        let extra = try store.read { try $0.query("SELECT way, words FROM interviews WHERE task = ?", [.text(task)]).first }
        let open = try asked(task), all = try proposals(task), latest = all.last
        let registro = RegistroStore(paths: paths).state()
        // Its first task done, by its role or the person: what was said yes to is made, closed or not.
        let done = latest?.decision?.outcome == .accepted && registro[task].map { !$0.isOpen && !$0.isPending } == true
        let stage = InterviewWire.stage(closed: i.closedAt != nil, asked: open != nil, answered: open.map { $0.answers != nil || $0.skipped } ?? false, latest: latest, done: done)
        var out = InterviewWire(task: task, project: i.project, role: i.role, way: extra?["way"]?.text.flatMap(InterviewWire.Way.init), words: extra?["words"]?.text, stage: stage,
                             questions: open?.questions ?? [], answers: open?.answers ?? [:], skipped: open?.skipped ?? false, version: latest?.n, title: latest?.title, text: latest?.text,
                             rows: latest?.options.map { InterviewWire.Row(id: $0.id, name: $0.label, about: $0.detail, kind: $0.kind) } ?? [], chosen: latest?.decision?.selected ?? [],
                             hold: i.closedAt == nil ? hold(i) : nil)
        if i.closedAt == nil { out.run = run(i, held: out.hold != nil) }
        if stage == .made { (out.made, out.folder) = made(task, project: i.project, registro) }
        if stage == .making { out.inReview = try inReview(task, registro) }
        return out
    }

    /// The first task, or work that comes from it, handed over for the person's look (item 111): the
    /// card stops saying «Creating» once what it made waits for them.
    private func inReview(_ task: String, _ registro: RegistroState) throws -> Bool {
        let ids = Set([task] + registro.all.filter { $0.item.origin == task }.map(\.item.id))
        return try store.read { tx in try ids.contains { try tx.get(Engine.Work.self, $0)?.state == .inReview } }
    }

    /// What the first task and the work under it handed over as files, and the project's folder they are in.
    private func made(_ task: String, project: String, _ registro: RegistroState) -> ([InterviewWire.Made], String?) {
        let reviews = ReviewFacts.read(paths)
        let ids = [task] + registro.all.filter { $0.item.id != task && ($0.item.origin == task || reviews[$0.item.id]?.fromYou == task) }.map(\.item.id)
        let made = ids.flatMap { reviews[$0]?.products ?? [] }.map { product in
            InterviewWire.Made(title: product.title, file: product.folder.flatMap { folder in product.path.map { (folder as NSString).appendingPathComponent($0) } } ?? product.file)
        }
        return (made, TeamsConfig.load(paths.teamsFile).projects[project]?.folder)
    }

    /// What a screen sent, done as the person's: lampd asks who sent it first (D307).
    public func apply(_ a: InterviewAction, asker: RoutineAsker, launch: Launch) throws -> InterviewWire {
        if a.verb == .start {
            return try start(project: a.project ?? "", role: a.role, way: a.way ?? .ask, words: a.words, asker: asker, launch: launch).wire
        }
        guard let task = a.task else { throw Problem("which interview") }
        func version() throws -> Int {
            guard let v = a.version else { throw Problem("which version of the proposal") }
            return v
        }
        switch a.verb {
        case .start: break
        case .answer: try answer(task, a.answers ?? [:], asker: asker)
        case .skip: try skip(task, asker: asker)
        case .say: try say(task, a.words ?? "", asker: asker)
        case .choose: _ = try choose(task, version: try version(), rows: a.rows ?? [], asker: asker)
        case .change: try change(task, version: try version(), words: a.words ?? "", asker: asker)
        case .no: try no(task, version: try version(), asker: asker)
        case .later: try later(task, version: try version(), asker: asker)
        case .account: _ = try account(task, name: a.words ?? "", asker: asker)
        // Its retry is lampd's executor's: the Mac's link asks it (`InterviewLink`).
        case .retry: throw Problem("lampd task retry --id \(task)")
        }
        return try wire(task)
    }
}
