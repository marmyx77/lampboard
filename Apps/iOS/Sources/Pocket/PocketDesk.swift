import Foundation
import LampBoardCore
import Observation

/// A page of these, and where it goes back to.
enum PocketPlace: Hashable, Sendable {
    case project(String)
    case role(String, in: String)
    /// What was spent; from a project's page, or from the column.
    case usage(from: String?)

    var project: String? {
        switch self {
        case .project(let name), .role(_, let name): return name
        case .usage(let from): return from
        }
    }
}

/// A sheet over a page.
enum PocketSheet: Hashable, Identifiable {
    case goal, number, work
    case cap(String)
    case log(run: String)
    case instructions(String), runs(String), changes(String)
    case ask(item: String)
    case routine(String)
    case gaps

    var id: Self { self }
}

struct PocketToast: Equatable {
    let id: Int
    let text: String
    /// What takes it back, when something does.
    let undo: Pocket.Verb?
}

/// The pages' own state: what was read, what is asked before a thing is done, what is
/// said after. Every press goes through `press`.
@MainActor
@Observable
final class PocketDesk {
    enum Face: Equatable { case asking, refused }

    struct Question: Equatable {
        let text: String
        let verb: Pocket.Verb
        let project: String
    }

    let source: any PocketSource
    private(set) var projects: [String: PocketProject] = [:]
    private(set) var usage: [Pocket.Period: PocketRead<Pocket.Usage>] = [:]
    /// Asked before a verb that loses something (c5).
    var question: Question?
    private(set) var face: Face?
    private(set) var toast: PocketToast?
    private(set) var doing = false
    @ObservationIgnored private var toasts = 0
    @ObservationIgnored private var fading: Task<Void, Never>?

    /// How long a word with «Undo» stays.
    static let toastStays: UInt64 = 7

    init(source: any PocketSource) {
        self.source = source
        source.changed = { [weak self] in self?.again() }
    }

    var heads: [PocketHead] { source.heads }
    func head(row: String) -> PocketHead? { source.heads.first { $0.row == row } }
    func project(_ name: String) -> PocketProject? { projects[name] }
    func role(_ slug: String, in project: String) -> Pocket.Role? { projects[project]?.team.value?.roles.first { $0.slug == slug } }

    func load(_ name: String) async {
        guard let found = await source.project(name) else { return }
        projects[name] = found
    }

    func load(_ period: Pocket.Period) async {
        if usage[period] == nil { usage[period] = .loading }
        usage[period] = await source.usage(period)
    }

    private func again() {
        let names = Array(projects.keys), periods = Array(usage.keys)
        Task {
            for name in names { await load(name) }
            for period in periods { await load(period) }
        }
    }

    // MARK: - What the person does

    /// A question first, the face first, then the thing itself, once.
    func press(_ verb: Pocket.Verb, words: String = "", in project: String) {
        guard !doing else { return }
        if case .pause(let slug) = verb, let text = Pocket.confirmation(verb, role: role(slug, in: project)) {
            question = Question(text: text, verb: verb, project: project)
            return
        }
        Task { await go(verb, words: words, in: project) }
    }

    func confirm() {
        guard let asked = question else { return }
        question = nil
        Task { await go(asked.verb, words: "", in: asked.project) }
    }

    func go(_ verb: Pocket.Verb, words: String, in project: String) async {
        guard !doing else { return }
        doing = true
        defer { doing = false }
        if verb.asksFace {
            face = .asking
            guard await source.face() else {
                face = .refused
                return
            }
            face = nil
        }
        // What the role was when it was pressed: what is said after is of that.
        let before = verb.role.flatMap { role($0, in: project) }
        do {
            try await source.act(verb, words: words, in: project)
            await load(project)
            say(PocketDesk.said(verb, role: before, goal: projects[project]?.goal), undo: PocketDesk.undo(verb))
        } catch {
            say("Not done: " + ((error as? PocketRefusal)?.words ?? error.localizedDescription))
        }
    }

    func save(_ draft: Pocket.GoalDraft, in project: String) async -> Bool {
        guard !doing, draft.problem == nil else { return false }
        doing = true
        defer { doing = false }
        // The goal is the person's: the face first, and refused nothing leaves.
        face = .asking
        guard await source.face() else {
            face = .refused
            return false
        }
        face = nil
        do {
            try await source.save(draft, revision: projects[project]?.goal?.revision ?? 0, in: project)
            await load(project)
            say("Saved. " + Pocket.readNext)
            return true
        } catch {
            say("Not saved: " + ((error as? PocketRefusal)?.words ?? error.localizedDescription))
            return false
        }
    }

    func closeFace() { if face == .refused { face = nil } }

    /// «Undo»: the verb that takes it back, with no undo of its own.
    func undo(in project: String) {
        guard let verb = toast?.undo else { return }
        hideToast()
        Task {
            guard !doing else { return }
            doing = true
            defer { doing = false }
            do {
                try await source.act(verb, words: "", in: project)
                await load(project)
            } catch {
                say("Not done: " + ((error as? PocketRefusal)?.words ?? error.localizedDescription))
            }
        }
    }

    func hideToast() {
        fading?.cancel()
        toast = nil
    }

    private func say(_ text: String, undo: Pocket.Verb? = nil) {
        guard !text.isEmpty else { return }
        toasts += 1
        let mine = PocketToast(id: toasts, text: text, undo: undo)
        toast = mine
        fading?.cancel()
        fading = Task { [weak self] in
            try? await Task.sleep(nanoseconds: PocketDesk.toastStays * 1_000_000_000)
            guard !Task.isCancelled, self?.toast == mine else { return }
            self?.toast = nil
        }
    }

    // MARK: - What is said after

    static func said(_ verb: Pocket.Verb, role: Pocket.Role?, goal: Pocket.Goal? = nil) -> String {
        switch verb {
        case .pause(let slug): return "\(slug) paused"
        case .resume: return role.map(Pocket.resumed) ?? ""
        case .pauseAll: return "All paused"
        case .resumeAll: return "All resumed, the ones you paused alone stay paused"
        case .wait, .notAProblem: return "Noted"
        case .clearError(let slug): return "\(slug) is resting"
        case .raise: return role.map(Pocket.raised) ?? "Saved"
        case .keepPaused(let slug): return "\(slug) stays paused. Not asked again."
        case .add: return "Added exactly as you read it"
        case .askForChanges: return "\(role?.proposal?.by ?? "Who proposed it") rewrites it and asks again"
        case .notAdded: return "Not added"
        case .takeOut: return "Out of line, To do again"
        case .reading: return goal?.state == .achieved ? "Reached" : "Saved"
        case .runRoutine: return "Started"
        case .signIn: return "The sign-in page is open on its machine"
        default: return ""
        }
    }

    static func undo(_ verb: Pocket.Verb) -> Pocket.Verb? {
        switch verb {
        case .pause(let slug): return .resume(slug)
        case .takeOut(let task): return .putBack(task: task)
        case .notAdded(let item): return .undoNotAdded(item: item)
        default: return nil
        }
    }
}

extension Pocket.Verb {
    /// The role it is about.
    var role: String? {
        switch self {
        case .pause(let slug), .resume(let slug), .runNow(let slug), .signIn(let slug), .testAgain(let slug), .clearError(let slug), .keepPaused(let slug): return slug
        case .raise(let slug, _): return slug
        case .add(let slug, _): return slug
        default: return nil
        }
    }
}
