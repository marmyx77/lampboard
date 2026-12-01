import Combine
import Foundation
import LampBoardCore

/// The skills in the Hub (parity mock 7): what each machine keeps, what is asked
/// of it and what came back. Nothing is shown as done that it has not answered.
@MainActor
final class HubSkills: ObservableObject {
    enum Adding: String { case cat, link, scan }
    enum Tab: String, CaseIterable {
        case text, who, versions, tryIt
        var title: String {
            switch self {
            case .text: return "Text"
            case .who: return "Who has it"
            case .versions: return "Versions"
            case .tryIt: return "Try it"
            }
        }
    }

    @Published private(set) var machines: [SkillsMachine] = []
    @Published private(set) var now = Date()
    @Published var query = ""
    @Published var adding: Adding?
    @Published var address = ""
    @Published var looked: SkillAnswer?
    @Published var found: [SkillAnswer.Found]?
    @Published var chosen: Set<String> = []
    @Published var tab: Tab = .text
    @Published var text = ""
    @Published private(set) var saved = ""
    @Published var renaming: String?
    @Published private(set) var known: [String: SkillsScreen.Standing] = [:]
    @Published private(set) var asking: Set<String> = []
    @Published var refused: RecurringList.Note?
    /// A save was refused because somebody changed it: theirs or mine.
    @Published var conflict = false
    /// «Saved as you tick», or why not: not retried by itself.
    @Published var notSaved: String?
    @Published var toast: RecToast?
    /// Try it (T-S14): what to give it, as which role, on which version; its tries as the machine said them.
    @Published var tryInput = ""
    @Published var tryRole = ""
    @Published var tryVersion = 0
    @Published var trials: [SkillTrial] = []
    /// The skill whose tries are shown, on its machine: a late answer of another is not shown.
    var trialsOf: (host: String, id: String)?
    private(set) var asked: [(host: String, ask: SkillAsk)] = []

    private var wires: [String: SkillsWire] = [:]
    private var healthy: Set<String> = []
    private var waiting: [String: @MainActor (SkillAnswer) -> Void] = [:]
    private let send: (MacToNode, String) -> Bool
    private var cancellables: Set<AnyCancellable> = []
    private var toastEnd: DispatchWorkItem?
    /// An address takes the time it takes; the rest is at once.
    static func within(_ verb: SkillAsk.Verb) -> TimeInterval { [.look, .add, .update, .reset, .standing].contains(verb) ? 60 : verb == .try ? 30 : 8 }

    init(wires: AnyPublisher<[String: SkillsWire], Never>, answers: AnyPublisher<(host: String, answer: SkillAnswer), Never>,
         healthy: AnyPublisher<Set<String>, Never>, send: @escaping (MacToNode, String) -> Bool) {
        self.send = send
        wires.receive(on: RunLoop.main).sink { [weak self] in self?.wires = $0; self?.settle() }.store(in: &cancellables)
        healthy.receive(on: RunLoop.main).sink { [weak self] in self?.healthy = $0; self?.settle() }.store(in: &cancellables)
        answers.receive(on: RunLoop.main).sink { [weak self] in self?.heard($0.answer) }.store(in: &cancellables)
    }

    private func settle() {
        let next = wires.keys.sorted().map { SkillsMachine(host: $0, wire: wires[$0], reachable: healthy.contains($0)) }
        guard next != machines else { return }
        now = Date()
        machines = next
    }
    private func heard(_ answer: SkillAnswer) {
        asking.remove(answer.ask)
        waiting.removeValue(forKey: answer.ask)?(answer)
    }
    func look(at date: Date) { now = date }
    func machine(_ host: String) -> SkillsMachine? { machines.first { $0.host == host } }
    func skill(_ host: String, _ id: String) -> SkillWire? { machine(host)?.wire?.skills.first { $0.id == id } }

    func ask(_ host: String, _ a: SkillAsk, _ then: @escaping @MainActor (SkillAnswer) -> Void) {
        asked.append((host, a))
        waiting[a.ask] = then
        guard send(MacToNode(skill: a, at: Date()), host) else { return heard(SkillAnswer(ask: a.ask, why: "\(host) does not answer now. Nothing was changed.")) }
        guard waiting[a.ask] != nil else { return }
        asking.insert(a.ask)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.within(a.verb)) { [weak self] in
            guard let self, self.waiting[a.ask] != nil else { return }
            self.heard(SkillAnswer(ask: a.ask, why: "\(host) did not say whether it was done. Look at the list before trying again."))
        }
    }

    /// Asked, and a refusal said on the page.
    func does(_ host: String, _ a: SkillAsk, _ title: String, done: @escaping @MainActor (SkillAnswer) -> Void = { _ in }) {
        refused = nil
        ask(host, a) { [weak self] answer in
            guard let why = answer.why else { return done(answer) }
            self?.refused = .init(tone: .bad, icon: .know, title: title, text: why)
        }
    }

    // MARK: a page

    func opened(list: Bool) {
        refused = nil
        conflict = false
        notSaved = nil
        renaming = nil
        if list { adding = nil; looked = nil; found = nil; address = "" }
    }

    /// One skill's page: its text, and what its origin has now when that asks nothing of the network.
    func open(_ host: String, _ id: String, tab: Tab = .text) {
        opened(list: false)
        self.tab = tab
        text = ""
        saved = ""
        trials = []
        trialsOf = (host, id)
        tryVersion = skill(host, id)?.version ?? 0
        read(host, id)
        if let s = skill(host, id), ["carried", "folder", "zip"].contains(s.source) { stand(host, id) }
        if tab == .tryIt { listTrials(host, id) }
    }

    func read(_ host: String, _ id: String) {
        conflict = false
        does(host, SkillAsk(verb: .text, skill: id), "Its text could not be read") { [weak self] answer in
            self?.text = answer.text ?? ""
            self?.saved = answer.text ?? ""
        }
    }

    func stand(_ host: String, _ id: String) {
        ask(host, SkillAsk(verb: .standing, skill: id)) { [weak self] answer in
            guard answer.why == nil else { return }
            self?.known[id] = answer.gone == true ? .gone : answer.update == true ? .update : .fine
        }
    }

    func save(_ host: String, _ s: SkillWire) {
        conflict = false
        refused = nil
        ask(host, SkillAsk(verb: .edit, skill: s.id, version: s.version, text: text)) { [weak self] answer in
            guard let self else { return }
            if let why = answer.why {
                self.conflict = why.contains("version")
                self.refused = self.conflict ? .init(tone: .warn, icon: .know, title: "Changed while you were editing", text: "Yours is not saved.")
                    : .init(tone: .bad, icon: .know, title: "Not saved", text: why)
            } else {
                self.saved = self.text
                self.say("Saved as a new version")
            }
        }
    }

    /// One a role has is taken from it first; the machine refuses it too.
    func delete(_ host: String, _ s: SkillWire, _ gone: @escaping @MainActor () -> Void) {
        guard s.usedBy.isEmpty else {
            refused = .init(tone: .warn, icon: .know, title: "Still used by \(SkillsScreen.roles(s).joined(separator: ", "))", text: "Take it from them first, then it can go.")
            return
        }
        does(host, SkillAsk(verb: .remove, skill: s.id), "Not deleted") { [weak self] _ in
            self?.say("Deleted")
            gone()
        }
    }

    /// An old version written again as a new one; what was there stays a version.
    func restore(_ host: String, _ s: SkillWire, _ n: Int) {
        does(host, SkillAsk(verb: .restore, skill: s.id, version: n), "Not restored") { [weak self] _ in
            self?.read(host, s.id)
            self?.say("Version \(n) restored as a new one")
        }
    }

    /// A role kept on one version, or following the newest again (nil).
    func pin(_ host: String, _ s: SkillWire, role: String, to n: Int?) {
        does(host, SkillAsk(verb: .pin, skill: s.id, version: n, role: role), "Not kept") { [weak self] _ in
            self?.say(n.map { "\(role.split(separator: "/").last ?? "") stays on version \($0)" } ?? "\(role.split(separator: "/").last ?? "") follows the newest")
        }
    }

    /// Saved as it is ticked; a failure is said and not tried again by itself.
    func assign(_ host: String, _ s: SkillWire, role: String, on: Bool) {
        notSaved = nil
        ask(host, SkillAsk(verb: .assign, skill: s.id, role: role, mode: on ? "add" : "remove")) { [weak self] answer in
            if let why = answer.why { self?.notSaved = "Not saved: \(why) Change it again to retry." }
        }
    }

    func say(_ text: String) {
        toastEnd?.cancel()
        let toast = RecToast(text: text)
        self.toast = toast
        let end = DispatchWorkItem { [weak self] in if self?.toast == toast { self?.toast = nil } }
        toastEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: end)
    }

    var report: [String: Any] {
        ["skills": machines.flatMap { m in SkillsScreen.rows(m, query: query, known: known).map { "\(m.host) | \($0.name) | \($0.sub) | \($0.tag ?? $0.version)" } },
         "asked": asked.map { "\($0.ask.verb.rawValue) \($0.ask.skill ?? $0.ask.source ?? $0.ask.name ?? "")" }, "text": text,
         "refused": refused.map { "\($0.title) | \($0.text)" } ?? NSNull(), "toast": toast?.text ?? NSNull(), "found": found?.map(\.folder) ?? [],
         "looked": looked.map { SkillsScreen.checks($0.findings ?? []).map { "\($0.fine ? "+" : "!") \($0.words)" } } ?? [], "notSaved": notSaved ?? NSNull(), "conflict": conflict]
    }
}

/// The pages of teams and skills (parity mock 7).
enum HubCraftPage: Equatable {
    case skills(String, HubProjectRef?)
    case skill(String, String, HubProjectRef?)
    case gallery(HubProjectRef?)
    case team(String, HubProjectRef?)
    case plan(String, HubProjectRef?)

    var word: String {
        switch self {
        case .skills(let host, _): return "skills:\(host)"
        case .skill(_, let id, _): return "skill:\(id)"
        case .gallery: return "gallery"
        case .team(let id, _): return "team:\(id)"
        case .plan(let id, _): return "plan:\(id)"
        }
    }
}

/// Under a fake home, a machine «test» whose skills are a file (`.lampboard/test-skills.json`).
@MainActor
final class HubSkillsTestMachine {
    static let shared = HubSkillsTestMachine()
    let wire = CurrentValueSubject<SkillsWire?, Never>(nil)
    let healthy = CurrentValueSubject<Set<String>, Never>([])
    let answers = PassthroughSubject<(host: String, answer: SkillAnswer), Never>()
    var refuses: String?
    private var texts: [String: String] = [:]

    func load() {
        guard AppConfig.isUsingHomeOverride, let data = try? Data(contentsOf: AppConfig.homeDirectory.appendingPathComponent(".lampboard/test-skills.json")),
              let read = MacNodeLink.decode(SkillsWire.self, String(decoding: data, as: UTF8.self)) else { return }
        wire.value = read
        healthy.value = ["test"]
    }

    func send(_ a: SkillAsk) -> Bool {
        guard wire.value != nil, healthy.value.contains("test") else { return false }
        var out = SkillAnswer(ask: a.ask)
        if let why = a.problem ?? refuses { out.why = why } else { act(a, &out) }
        refuses = nil
        let answer = out
        DispatchQueue.main.async { [weak self] in self?.answers.send(("test", answer)) }
        return true
    }

    private func act(_ a: SkillAsk, _ out: inout SkillAnswer) {
        guard wire.value?.does(a.verb) == true else { out.why = "lampd on this machine does not do this yet"; return }
        func change(_ body: (inout SkillWire) -> Void) { wire.value?.skills = (wire.value?.skills ?? []).map { var s = $0; if s.id == a.skill { body(&s) }; return s } }
        switch a.verb {
        case .text: out.text = texts[a.skill ?? ""] ?? "---\nname: \(a.skill ?? "")\n---\n\n1. Open a branch, one change at a time.\n2. Run the checks before asking.\n3. Ask qa, wait for the answer.\n"
        case .standing: out.update = a.skill == "issue-triage"; out.gone = a.skill == "seo-notes"
        case .look:
            out.slug = "seo"; out.commit = "4f2a91"
            out.findings = a.source?.contains("bad") == true ? [.init(words: "Takes and runs a program from outside", place: "install.sh", stops: true)] : []
        case .add:
            let slug = (a.source ?? "").split(separator: "/").last.map(String.init) ?? "seo"
            wire.value?.skills.append(SkillWire(id: slug, slug: slug, name: slug, description: "Added now", source: "carried", versions: [.init(n: 1, why: "added", at: Date())]))
            wire.value?.carried.removeAll { $0.slug == slug }
        case .new:
            let slug = TeamFormat.slugify(a.name ?? "new")
            wire.value?.skills.append(SkillWire(id: slug, slug: slug, name: slug, description: a.about ?? "", source: "made", mine: true, versions: [.init(n: 1, why: "made", at: Date())]))
        case .edit: texts[a.skill ?? ""] = a.text; change { $0.versions.append(.init(n: $0.version + 1, why: "edited", at: Date())) }
        case .rename: change { $0.slug = TeamFormat.slugify(a.name ?? ""); $0.name = a.name ?? "" }
        case .fork:
            if let s = wire.value?.skills.first(where: { $0.id == a.skill }) {
                wire.value?.skills.append(SkillWire(id: s.id + "-copy", slug: s.slug + "-copy", name: s.name, description: s.description, source: "fork", mine: true, versions: [.init(n: 1, why: "copied", at: Date())]))
            }
        case .remove:
            if wire.value?.skills.first(where: { $0.id == a.skill })?.usedBy.isEmpty == false { out.why = "a role has it: take it from it first" } else { wire.value?.skills.removeAll { $0.id == a.skill } }
        case .update: change { $0.versions.append(.init(n: $0.version + 1, why: "updated", at: Date())) }
        case .scan: out.found = [.init(folder: ".claude/skills/returns-policy", state: "new"), .init(folder: ".claude/skills/photo-rules", state: "new"), .init(folder: ".claude/skills/old-prices", state: "kept")]
        case .take: for p in a.paths ?? [] { let n = (p as NSString).lastPathComponent; wire.value?.skills.append(SkillWire(id: n, slug: n, name: n, description: "From the folder", source: "folder", versions: [.init(n: 1, why: "added", at: Date())])) }
        case .assign: change { s in s.usedBy = a.mode == "add" ? s.usedBy + [a.role ?? ""] : s.usedBy.filter { $0 != a.role } }
        case .restore: texts[a.skill ?? ""] = "restored"; change { $0.versions.append(.init(n: $0.version + 1, why: "restored", at: Date())) }
        case .pin: change { s in var p = s.pins ?? [:]; p[a.role ?? ""] = a.version; s.pins = p.isEmpty ? nil : p }
        case .list, .reset, .try: break
        }
        wire.value?.at = Date()
    }
}

extension HubSkills {
    static func make(wires: AnyPublisher<[String: SkillsWire], Never>, answers: AnyPublisher<(host: String, answer: SkillAnswer), Never>,
                     healthy: AnyPublisher<Set<String>, Never>, send: @escaping (MacToNode, String) -> Bool) -> HubSkills {
        guard AppConfig.isUsingHomeOverride else { return HubSkills(wires: wires, answers: answers, healthy: healthy, send: send) }
        let test = HubSkillsTestMachine.shared
        test.load()
        return HubSkills(wires: wires.combineLatest(test.wire).map { mine, fixed in fixed.map { mine.merging(["test": $0]) { a, _ in a } } ?? mine }.eraseToAnyPublisher(),
                         answers: answers.merge(with: test.answers).eraseToAnyPublisher(),
                         healthy: healthy.combineLatest(test.healthy).map { $0.union($1) }.eraseToAnyPublisher()) { message, host in
            if host == "test" { return message.skill.map(test.send) ?? false }
            return send(message, host)
        }
    }

    /// A test's hand: `{"page": "skills"|"gallery"|"team"|"plan"|"skill", "id", "root"}`, `{"adding"}`, `{"address"}`,
    /// `{"look"}`, `{"tab"}`, `{"text"}`, `{"ask": {verb, skill, name, role, mode, paths, source}}`, `{"save": id}`, `{"offline"}`, `{"refuse"}`,
    /// `{"host"}` (the tests' own machine), `{"try": {skill, input, role, version, press}}`.
    func applyTest(_ wish: [String: Any], open: @escaping (HubTeamPage) -> Void) -> Bool {
        let test = HubSkillsTestMachine.shared
        let ref = (wish["root"] as? String).map { HubProjectRef(root: $0, host: nil) }
        if let offline = wish["offline"] as? Bool { test.healthy.value = offline ? [] : ["test"] }
        if let why = wish["refuse"] as? String { test.refuses = why }
        if let q = wish["query"] as? String { query = q }
        // A machine of the tests' own (`HubTestNode`) by its name; else the in-app one.
        let host = (wish["host"] as? String).flatMap { HubTestNode.isTestHost($0) ? $0 : nil } ?? "test"
        if let page = wish["page"] as? String {
            let id = wish["id"] as? String ?? ""
            switch page {
            case "skills": opened(list: true); open(.craft(.skills(host, ref)))
            case "skill": self.open(host, id, tab: (wish["tab"] as? String).flatMap(Tab.init(rawValue:)) ?? .text); open(.craft(.skill(host, id, ref)))
            case "gallery": open(.craft(.gallery(ref)))
            case "team": open(.craft(.team(id, ref)))
            default: open(.craft(.plan(id, ref)))
            }
        }
        if let a = wish["adding"] as? String { adding = Adding(rawValue: a) }
        if let a = wish["address"] as? String { address = a }
        if wish["look"] as? Bool == true { look("test") }
        if wish["scan"] as? Bool == true, let ref { scan("test", ref.root) }
        if let t = (wish["tab"] as? String).flatMap(Tab.init(rawValue:)) { tab = t }
        if let t = wish["text"] as? String { text = t }
        if let id = wish["save"] as? String, let s = skill("test", id) { save("test", s) }
        if let o = wish["pin"] as? [String: Any], let s = skill("test", o["skill"] as? String ?? "") { pin("test", s, role: o["role"] as? String ?? "", to: o["version"] as? Int) }
        if let o = wish["restore"] as? [String: Any], let s = skill("test", o["skill"] as? String ?? "") { restore("test", s, o["version"] as? Int ?? 1) }
        if let id = wish["delete"] as? String, let s = skill("test", id) { delete("test", s) {} }
        if let o = wish["assign"] as? [String: Any], let s = skill("test", o["skill"] as? String ?? "") { assign("test", s, role: o["role"] as? String ?? "", on: o["on"] as? Bool ?? true) }
        // Try it, as the person fills it in and presses it (T-S14).
        if let o = wish["try"] as? [String: Any], let s = skill(host, o["skill"] as? String ?? "") {
            tryInput = o["input"] as? String ?? tryInput
            tryRole = o["role"] as? String ?? tryRole
            tryVersion = o["version"] as? Int ?? tryVersion
            if o["press"] as? Bool ?? true { tryIt(host, s) }
        }
        if let o = wish["ask"] as? [String: Any], let verb = (o["verb"] as? String).flatMap(SkillAsk.Verb.init(rawValue:)) {
            does("test", SkillAsk(verb: verb, skill: o["skill"] as? String, source: o["source"] as? String, name: o["name"] as? String, paths: o["paths"] as? [String]), "Not done")
        }
        return true
    }

    func look(_ host: String) {
        looked = nil
        does(host, SkillAsk(verb: .look, source: address), "It could not be looked at") { [weak self] in self?.looked = $0 }
    }
    func scan(_ host: String, _ folder: String) {
        found = nil
        does(host, SkillAsk(verb: .scan, source: folder), "The folder could not be looked in") { [weak self] answer in
            self?.found = answer.found ?? []
            self?.chosen = SkillsScreen.chosen(answer.found ?? [])
        }
    }
}
