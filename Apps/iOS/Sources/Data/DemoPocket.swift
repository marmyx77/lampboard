import Foundation
import LampBoardCore
import Observation

/// The demo's team, goal, caps and usage (mock 8): invented, in memory, on no
/// machine. It answers what the pages ask as a machine would, so every button does
/// something that is then read back.
@MainActor
@Observable
final class DemoPocket: PocketSource {
    @ObservationIgnored var changed: (() -> Void)?
    /// How it behaves, for the tests and the pictures (`-demo-project`): `empty`,
    /// `loading`, `error`, `stale`, `offline`, `many`, `noface`, `noend`, `quiet`.
    let how: Set<String>
    /// 1 as a person waits; more where the tests do not.
    private let speed: Double
    private let day: Date
    private let made = Date()

    private var roles: [String: Pocket.Role]
    private var order: [String]
    private var gone: [String: Pocket.Role] = [:]
    private var out: [String: (role: String, at: Int, line: Pocket.Line)] = [:]
    private var goals: [String: Pocket.Goal]
    private var routines: [Pocket.Routine]
    private var count = 0

    init(day: Date, how: Set<String> = [], speed: Double = 1) {
        self.day = day
        self.how = how
        self.speed = speed
        let seed = DemoPocketData.roles(day: day, how: how)
        order = seed.map(\.slug)
        roles = Dictionary(uniqueKeysWithValues: seed.map { ($0.slug, $0) })
        goals = how.contains("empty") ? [:] : DemoPocketData.goals
        routines = how.contains("empty") ? [] : DemoPocketData.routines
    }

    var now: Date { DemoPocketData.at(day, 9, 27).addingTimeInterval(Date().timeIntervalSince(made)) }
    private var clock: Pocket.Clock { Pocket.Clock() }

    var heads: [PocketHead] {
        DemoPocketData.rows.map { name, row in PocketHead(name: name, row: row, percent: goals[name].flatMap(Pocket.percent)) }
    }

    // MARK: - What is read

    private var machines: [Pocket.Machine] {
        let heard = DemoPocketData.at(day, 9, 24)
        let reach: Pocket.Machine.Reach = how.contains("offline") ? .away(at: heard) : how.contains("stale") ? .stale(at: heard) : .here
        return [Pocket.Machine(id: "lab", name: "lab", mark: "L", reach: reach), Pocket.Machine(id: "desk", name: "Desk Mac", mark: "D")]
    }

    func project(_ name: String) async -> PocketProject? {
        guard DemoPocketData.names.contains(name) else { return nil }
        var project = PocketProject(name: name, about: ["two machines", "account work@example.com"], machines: machines, goal: goals[name],
                                    team: .ready(PocketTeam(roles: [])), usage: .ready(DemoPocketData.card), routines: .ready(routines))
        if how.contains("loading") {
            project.team = .loading
            project.usage = .loading
        } else if how.contains("error") {
            project.team = .failed
        } else if how.contains("empty") {
            project.usage = .ready(DemoPocketData.nothing)
        } else if name == "shop" {
            let more = how.contains("many") ? (1...20).map { Pocket.Role("shop \($0)", boss: "director", machine: "lab") } : []
            project.team = .ready(PocketTeam(roles: order.compactMap { roles[$0] } + more))
        } else {
            project.team = .ready(PocketTeam(roles: [], conversations: DemoPocketData.conversations[name] ?? []))
        }
        return project
    }

    func usage(_ period: Pocket.Period) async -> PocketRead<Pocket.Usage> {
        if how.contains("loading") { return .loading }
        if how.contains("error") { return .failed }
        if how.contains("empty") { return .ready(DemoPocketData.nothing) }
        return .ready(DemoPocketData.usage(period, day: day, many: how.contains("many")))
    }

    func log(_ run: String, earlier: Bool) async -> PocketLog? {
        if how.contains("error") { return nil }
        return PocketLog(lines: (earlier ? DemoPocketData.earlier : []) + DemoPocketData.log, earlier: !earlier,
                         state: machines[0].lastHeard.map { "As of \(clock.hm($0))." } ?? "Live.")
    }

    func instructions(_ role: String, in project: String) async -> PocketFile? { DemoPocketData.instructions(role) }
    func runs(_ role: String, in project: String) async -> [PocketEntry]? { DemoPocketData.runs }
    func changes(_ role: String, in project: String) async -> [PocketEntry]? { DemoPocketData.changes }
    func history(_ routine: String, in project: String) async -> [PocketEntry]? { DemoPocketData.history }

    func face() async -> Bool {
        await wait(0.8)
        return !how.contains("noface")
    }

    // MARK: - What is done

    func act(_ verb: Pocket.Verb, words: String, in project: String) async throws {
        if verb.leaves, let role = verb.role.flatMap({ roles[$0] }), let machine = machines.first(where: { $0.id == role.machine }), machine.isAway {
            throw PocketRefusal(words: "\(machine.name) does not answer")
        }
        switch verb {
        case .pause(let slug): pause(slug, all: false)
        case .resume(let slug): edit(slug) { $0.holds.removeAll { $0 == .manual }; $0.pausedWithAll = false }
        case .pauseAll: order.filter { roles[$0].map(Pocket.mayPauseWithAll) == true }.forEach { pause($0, all: true) }
        case .resumeAll: order.filter { roles[$0]?.pausedWithAll == true }.forEach { slug in edit(slug) { $0.holds.removeAll { $0 == .manual }; $0.pausedWithAll = false } }
        case .runNow(let slug): start(slug, "Asked by you")
        case .stop(let task): stop(task)
        case .wait(let run), .notAProblem(let run):
            for slug in order where roles[slug]?.run?.id == run { edit(slug) { $0.run?.quiet = nil; $0.run?.critical = false } }
        case .signIn(let slug), .testAgain(let slug): test(slug)
        case .clearError(let slug): edit(slug) { $0.life = .ready }
        case .raise(let slug, let thousands):
            guard let cap = roles[slug]?.cap, case .ok(let limit) = Pocket.capEntry(String(thousands), cap) else { throw PocketRefusal(words: "it is not more than what is spent") }
            edit(slug) { $0.cap?.limit = limit; $0.cap?.reached = false; $0.cap?.incident = nil; $0.holds.removeAll { $0 == .cap } }
        case .keepPaused(let slug): edit(slug) { $0.cap?.incident = nil }
        case .add(let slug, _): edit(slug) { $0.life = .testing(passed: [], now: "getting ready") }; test(slug)
        case .notAdded(let item):
            for slug in order where roles[slug]?.proposal?.item == item {
                gone[item] = roles[slug]
                roles[slug] = nil
            }
        case .undoNotAdded(let item): if let role = gone.removeValue(forKey: item) { roles[role.slug] = role }
        case .takeOut(let task): takeOut(task)
        case .putBack(let task):
            if let was = out.removeValue(forKey: task) { edit(was.role) { $0.line.insert(was.line, at: min(was.at, $0.line.count)) } }
        case .reading(let value):
            guard var goal = goals[project] else { throw PocketRefusal(words: "there is no goal") }
            goal.current = value
            goal.state = Pocket.after(value, goal).state
            goal.readings.insert(.init(value, "Today \(clock.hm(now)), you"), at: 0)
            goal.revision += 1
            goals[project] = goal
        case .runRoutine, .askForChanges, .log, .conversation, .goal: break
        case .pauseRoutine(let id): for i in routines.indices where routines[i].id == id { routines[i].paused = true }
        case .resumeRoutine(let id): for i in routines.indices where routines[i].id == id { routines[i].paused = false }
        }
        changed?()
    }

    func save(_ draft: Pocket.GoalDraft, revision: Int, in project: String) async throws {
        if let problem = draft.problem { throw PocketRefusal(words: problem) }
        let was = goals[project]
        guard was?.revision ?? 0 == revision else { throw PocketRefusal(words: "the goal was changed meanwhile") }
        var goal = was ?? Pocket.Goal(text: "", current: 0, revision: 0)
        goal.text = draft.text.trimmed
        goal.measure = draft.measure.trimmed.nilIfEmpty
        goal.target = Double(draft.target.trimmed)
        goal.by = draft.by.nilIfEmpty
        goal.state = draft.state
        goal.owner = draft.owner.nilIfEmpty
        goal.revision += 1
        goals[project] = goal
        changed?()
    }

    private func edit(_ slug: String, _ change: (inout Pocket.Role) -> Void) {
        guard var role = roles[slug] else { return }
        change(&role)
        roles[slug] = role
    }

    private func pause(_ slug: String, all: Bool) {
        edit(slug) { role in
            if !role.holds.contains(.manual) { role.holds.append(.manual) }
            role.pausedWithAll = all
        }
        if let task = roles[slug]?.run?.task { stop(task) }
    }

    /// Stopped is said only when the run has ended, which takes a while.
    private func stop(_ task: String) {
        for slug in order where roles[slug]?.run?.task == task {
            edit(slug) { $0.run?.stopAsked = now; $0.run?.didNotEnd = false }
            Task {
                await wait(2.2)
                guard roles[slug]?.run?.task == task, roles[slug]?.run?.stopAsked != nil else { return }
                if how.contains("noend") {
                    edit(slug) { $0.run?.didNotEnd = true }
                } else {
                    edit(slug) { $0.ended = .init("Stopped by you at \(clock.hm(now))", run: $0.run?.id); $0.run = nil }
                }
                changed?()
            }
        }
    }

    private func start(_ slug: String, _ title: String) {
        count += 1
        edit(slug) { role in
            role.life = .ready
            role.ended = nil
            role.run = .init(id: "new\(count)#1", task: "new\(count)", title: title, started: now, live: "Starting")
        }
    }

    private func test(_ slug: String) {
        edit(slug) { $0.life = .testing(passed: ["Folder", "Program", "Account", "Model"], now: "says hello") }
        Task {
            await wait(2.5)
            guard case .testing? = roles[slug]?.life else { return }
            if let waits = roles[slug]?.line.first {
                edit(slug) { $0.line.removeFirst() }
                start(slug, waits.title)
            } else {
                edit(slug) { $0.life = .ready }
            }
            changed?()
        }
    }

    private func takeOut(_ task: String) {
        for slug in order {
            guard let at = roles[slug]?.line.firstIndex(where: { $0.task == task }), let line = roles[slug]?.line[at] else { continue }
            out[task] = (slug, at, line)
            edit(slug) { $0.line.remove(at: at) }
        }
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds / speed * 1_000_000_000)) }
}
