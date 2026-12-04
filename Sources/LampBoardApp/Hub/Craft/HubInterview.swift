import Combine
import Foundation
import LampBoardCore

/// A project's first conversation in the Hub (mock 7, D308): what its machine says
/// of it, read again while the page is open, and what the person does there.
@MainActor
final class HubInterview: ObservableObject {
    @Published private(set) var wire: InterviewWire?
    @Published private(set) var host: String?
    @Published var picked: Set<String> = []
    @Published var answers: [String: Int] = [:]
    @Published var words = ""
    @Published var changing = false
    @Published var changeWords = ""
    /// The account the held run goes on with, when its own has no credit left (J7).
    @Published var account = "default"
    @Published private(set) var why: String?
    @Published private(set) var asking = false
    /// The person's own lines, as they were sent, kept by their conversation (J2): another
    /// project's never show here. The conversation's words are the role's, in its run.
    @Published private(set) var lines = InterviewLines()
    var said: [InterviewLines.Line] { wire.map { lines.of(project: $0.project, task: $0.task) } ?? [] }
    private(set) var asked: [String] = []

    private let send: (MacToNode, String) -> Bool
    private var waiting: [String: @MainActor (InterviewAnswer) -> Void] = [:]
    private var cancellables: Set<AnyCancellable> = []
    private var timer: AnyCancellable?
    static let within: TimeInterval = 10

    init(answers: AnyPublisher<(host: String, answer: InterviewAnswer), Never>, send: @escaping (MacToNode, String) -> Bool) {
        self.send = send
        answers.receive(on: RunLoop.main).sink { [weak self] in self?.heard($0.answer) }.store(in: &cancellables)
    }

    private func heard(_ a: InterviewAnswer) {
        guard let then = waiting.removeValue(forKey: a.ask) else { return }
        asking = !waiting.isEmpty
        then(a)
    }

    private func ask(_ host: String, _ ask: InterviewAsk, _ then: @escaping @MainActor (InterviewAnswer) -> Void) {
        asked.append(ask.action.map { $0.verb.rawValue } ?? "state")
        waiting[ask.ask] = then
        guard send(MacToNode(interview: ask, at: Date()), host) else { return heard(InterviewAnswer(ask: ask.ask, why: "\(host) does not answer now. Nothing was sent.")) }
        asking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.within) { [weak self] in
            if self?.waiting[ask.ask] != nil { self?.heard(InterviewAnswer(ask: ask.ask, why: "\(host) did not say whether it was done. Look again before trying again.")) }
        }
    }

    /// The first task made, and its page opened on what came back.
    func start(_ host: String, project: String, way: InterviewWire.Way, words: String?, _ opened: @escaping @MainActor (String) -> Void) {
        why = nil
        ask(host, InterviewAsk(action: InterviewAction(verb: .start, project: project, way: way, words: words))) { [weak self] answer in
            guard let self else { return }
            guard let wire = answer.wire else { self.why = answer.why ?? "Not started."; return }
            self.show(host, wire)
            if let words, way == .task { self.lines.add(words, at: Date(), project: wire.project, task: wire.task) }
            opened(wire.task)
        }
    }

    /// Opened on one: read now and while it is on screen.
    func open(_ host: String, _ task: String) {
        if wire?.task != task { (wire, picked, answers, words) = (nil, [], [:], "") }
        self.host = host
        read(host, task)
        timer = Timer.publish(every: 4, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            guard let self, self.waiting.isEmpty else { return }
            self.read(host, task)
        }
    }

    func close() { timer = nil }

    func read(_ host: String, _ task: String) {
        ask(host, InterviewAsk(task: task)) { [weak self] answer in
            if let wire = answer.wire { self?.show(host, wire) } else { self?.why = answer.why }
        }
    }

    private func show(_ host: String, _ next: InterviewWire) {
        // A new proposal starts with all of it ticked, as the role made it.
        if next.version != wire?.version { picked = Set(next.rows.map(\.id)) }
        self.host = host
        wire = next
    }

    /// What the person does; what came back is the page.
    func act(_ verb: InterviewAction.Verb) {
        guard let host, let w = wire else { return }
        var a = InterviewAction(verb: verb, task: w.task)
        switch verb {
        case .answer: a.answers = answers
        case .say: a.words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        case .change: (a.words, a.version) = (changeWords.trimmingCharacters(in: .whitespacesAndNewlines), w.version)
        case .choose: (a.version, a.rows) = (w.version, w.rows.map(\.id).filter(picked.contains))
        case .no, .later: a.version = w.version
        case .account: a.words = account
        case .skip, .start, .retry: break
        }
        why = nil
        ask(host, InterviewAsk(action: a)) { [weak self] answer in
            guard let self else { return }
            guard let wire = answer.wire else { self.why = answer.why ?? "Not sent."; return }
            if verb == .say { self.lines.add(self.words, at: Date(), project: w.project, task: w.task); self.words = "" }
            if verb == .change { self.lines.add(self.changeWords, at: Date(), project: w.project, task: w.task); self.changeWords = ""; self.changing = false }
            self.show(host, wire)
        }
    }

    var report: [String: Any] {
        ["stage": wire?.stage.rawValue ?? NSNull(), "version": wire?.version ?? NSNull(), "rows": wire?.rows.map(\.name) ?? [], "picked": picked.sorted(),
         "why": why ?? NSNull(), "asked": asked, "said": said.map(\.text), "answered": wire?.answered ?? NSNull(),
         "card": wire.map { $0.madeCard.title } ?? NSNull(), "made": wire?.madeFiles.map(\.path) ?? []]
    }
}

/// Under a fake home, a machine «test» whose first conversation is played as its
/// role would: questions, then a proposal, then another when asked to change.
@MainActor
final class HubInterviewTestMachine {
    static let shared = HubInterviewTestMachine()
    let answers = PassthroughSubject<(host: String, answer: InterviewAnswer), Never>()
    var refuses: String?
    private var wire: InterviewWire?

    static func proposal(_ n: Int) -> [InterviewWire.Row] {
        [.init(id: "r1", name: "Chief", about: "keeps the plan, asks you", kind: "role"), .init(id: "r2", name: "Coder", about: "builds the order page", kind: "role"),
         n > 1 ? .init(id: "r3", name: "Baker's desk", about: "answers the three bakeries", kind: "role") : .init(id: "r4", name: "Tester", about: "tries every allergen", kind: "role"),
         .init(id: "t1", name: "Order page, first version", about: "Coder, starts when Chief says", kind: "task"), .init(id: "k1", name: "Every Monday: what sold", about: "Chief", kind: "recurring")]
    }

    func send(_ ask: InterviewAsk) -> Bool {
        var out = InterviewAnswer(ask: ask.ask)
        if let why = ask.problem ?? refuses { out.why = why } else if let a = ask.action { play(a, &out) } else { out.wire = wire }
        refuses = nil
        let answer = out
        DispatchQueue.main.async { [weak self] in self?.answers.send(("test", answer)) }
        return true
    }

    private func play(_ a: InterviewAction, _ out: inout InterviewAnswer) {
        switch a.verb {
        case .start:
            wire = InterviewWire(task: "first-\(a.project ?? "")-0001", project: a.project ?? "", role: "chief", way: a.way, words: a.words, stage: a.way == .task ? .proposal : .questions,
                                 questions: [.init(id: "q1", text: "Who sells today?", options: ["The shops, by phone", "Nobody yet"]),
                                             .init(id: "q2", text: "What must never happen?", options: ["A wrong allergen", "A late delivery", "Both"]),
                                             .init(id: "q3", text: "How much do you want to see?", options: ["Only decisions", "A note a day"])],
                                 answers: [:], skipped: false, version: a.way == .task ? 1 : nil, title: "Proposal", text: "An order page for three bakeries, safe on allergens.",
                                 rows: a.way == .task ? Self.proposal(1) : [], chosen: [])
        case .answer, .skip:
            guard var w = wire else { return }
            (w.answers, w.skipped, w.stage, w.version, w.rows) = (a.answers ?? [:], a.verb == .skip, .proposal, 1, Self.proposal(1))
            wire = w
        case .say: if wire?.stage == .proposal || wire?.stage == .aside { next() }
        case .change: next()
        case .later: wire?.stage = .aside
        case .account:
            wire?.hold = nil
            wire?.run = InterviewRun(phase: .reading)
        case .retry: wire?.run = InterviewRun(phase: .reading)
        case .no: wire?.stage = .refused
        case .choose:
            guard a.version == wire?.version else { out.why = "the proposal is version \(wire?.version ?? 0) now: answer that one"; return }
            wire?.stage = .making
            wire?.chosen = a.rows ?? []
        }
        out.wire = wire
    }

    private func next() {
        let n = (wire?.version ?? 0) + 1
        wire?.version = n
        wire?.rows = Self.proposal(n)
        wire?.stage = .proposal
    }
}

extension HubInterview {
    static func make(answers: AnyPublisher<(host: String, answer: InterviewAnswer), Never>, send: @escaping (MacToNode, String) -> Bool) -> HubInterview {
        guard AppConfig.isUsingHomeOverride else { return HubInterview(answers: answers, send: send) }
        let test = HubInterviewTestMachine.shared
        return HubInterview(answers: answers.merge(with: test.answers).eraseToAnyPublisher()) { message, host in
            if host == "test" { return message.interview.map(test.send) ?? false }
            return send(message, host)
        }
    }

    /// A test's hand: `{"start": {"project", "way", "words"}}`, `{"answers": {...}}`, `{"press": verb}`, `{"words"}`, `{"change"}`, `{"untick"}`, `{"refuse"}`.
    func applyTest(_ wish: [String: Any], open: @escaping (HubTeamPage) -> Void) -> Bool {
        if let why = wish["refuse"] as? String { HubInterviewTestMachine.shared.refuses = why }
        if let s = wish["start"] as? [String: String] {
            start("test", project: s["project"] ?? "bakery", way: InterviewWire.Way(rawValue: s["way"] ?? "ask") ?? .ask, words: s["words"]) { task in open(.interview("test", task)) }
        }
        if let a = wish["answers"] as? [String: Int] { answers = a }
        if let w = wish["words"] as? String { words = w }
        if let w = wish["change"] as? String { changeWords = w }
        if let r = wish["untick"] as? String { picked.remove(r) }
        if let v = (wish["press"] as? String).flatMap(InterviewAction.Verb.init(rawValue:)) { act(v) }
        return true
    }
}
