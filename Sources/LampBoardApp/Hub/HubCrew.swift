import Combine
import Foundation
import LampBoardCore

/// The team pages' link to the machines (D290): what is asked goes down the Mac
/// link, the answer comes back with the ask's id. What a page shows is kept with
/// the moment it was heard, so that a machine that went quiet is said to be old and
/// never passed for now.
@MainActor
final class HubCrew: ObservableObject {

    struct Key: Hashable { let host: String, project: String, role: String? }

    /// What each page last heard, and when.
    @Published private(set) var teams: [Key: CrewTeam] = [:]
    @Published private(set) var pages: [Key: CrewRolePage] = [:]
    /// Why a page cannot be read; the last reading stays under it.
    @Published private(set) var problems: [Key: String] = [:]
    /// What was just done, at the page's foot, with its way back.
    @Published private(set) var toast: (text: String, undo: (() -> Void)?)?
    /// An act refused, or not sent: said on the page it was pressed on.
    @Published var refused: String?

    /// How long an answer is waited for; a test of a role, and a Stop, take longer.
    static let patience: TimeInterval = 8
    static let longPatience: TimeInterval = 120
    /// Past this with nothing heard, what is shown is said to be old.
    static let staleAfter: TimeInterval = 90

    private let send: (MacToNode, String) -> Bool
    private var waiting: [String: CheckedContinuation<CrewAnswer?, Never>] = [:]
    private var watch: AnyCancellable?
    private var toastTask: Task<Void, Never>?
    var isConnected: (String) -> Bool = { _ in false }

    init(answers: AnyPublisher<CrewAnswer, Never>, send: @escaping (MacToNode, String) -> Bool) {
        self.send = send
        watch = answers.receive(on: RunLoop.main).sink { [weak self] answer in self?.take(answer) }
    }

    private func take(_ answer: CrewAnswer) { waiting.removeValue(forKey: answer.id)?.resume(returning: answer) }

    /// Nil when nothing went, or nothing came back in time.
    func ask(_ ask: CrewAsk, host: String, patience: TimeInterval? = nil) async -> CrewAnswer? {
        let long: Set<CrewAsk.Verb> = [.test, .draft, .add, .stop, .pause, .terminate, .retry]
        let limit = patience ?? (long.contains(ask.verb) ? Self.longPatience : Self.patience)
        return await withCheckedContinuation { continuation in
            waiting[ask.id] = continuation
            guard send(MacToNode(crew: ask, at: Date()), host) else {
                waiting.removeValue(forKey: ask.id)?.resume(returning: nil)
                return
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(limit))
                self?.waiting.removeValue(forKey: ask.id)?.resume(returning: nil)
            }
        }
    }

    // MARK: reading

    func reload(team project: String, host: String) async {
        let key = Key(host: host, project: project, role: nil)
        let answer = await ask(.init(.team, project: project), host: host)
        if let team = answer?.team { if teams[key] != team { teams[key] = team }; problems[key] = nil } else { problems[key] = why(answer, host) }
    }

    func reload(role: String, project: String, host: String) async {
        let key = Key(host: host, project: project, role: role)
        let answer = await ask(.init(.role, project: project, role: role), host: host)
        if let page = answer?.role { if pages[key] != page { pages[key] = page }; problems[key] = nil } else { problems[key] = why(answer, host) }
    }

    private func why(_ answer: CrewAnswer?, _ host: String) -> String {
        answer?.words ?? (isConnected(host) ? "\(host)'s lampd did not answer: it may be older than this LampBoard." : "\(host) does not answer.")
    }

    // MARK: doing

    /// Done, and read again; not done, said why. Nothing is shown as done before the machine says so.
    @discardableResult
    func act(_ ask: CrewAsk, host: String, said: String? = nil, undo: (() -> Void)? = nil) async -> CrewAnswer? {
        refused = nil
        let answer = await self.ask(ask, host: host)
        if answer?.ok == true {
            if let said { show(said, undo: undo) }
        } else {
            refused = answer?.words ?? "Not done: \(why(nil, host))"
        }
        if let role = ask.role { await reload(role: role, project: ask.project, host: host) }
        await reload(team: ask.project, host: host)
        return answer
    }

    func show(_ text: String, undo: (() -> Void)? = nil) {
        toast = (text, undo)
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(7))
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    func undo() {
        let back = toast?.undo
        toast = nil
        back?()
    }

    func closeToast() { toast = nil }

    /// What the tests and the pictures draw without a `lampd` (fake home only).
    func preset(teams: [Key: CrewTeam], pages: [Key: CrewRolePage], problems: [Key: String] = [:]) {
        guard AppConfig.isUsingHomeOverride else { return }
        self.teams = teams
        self.pages = pages
        self.problems = problems
    }
}
