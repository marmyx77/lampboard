import AppKit
import Combine
import Foundation
import LampBoardCore

/// Recurring work in the Hub (mock 6): what each machine's `lampd` says of it,
/// what is asked of one and what came back, and what the pages hold meanwhile.
/// Nothing is shown as done that the machine has not answered.
@MainActor
final class HubRecurring: ObservableObject {

    /// The history of one, as it was last asked for.
    struct Past: Equatable {
        var runs: [RoutineRunWire] = []
        var changes: [RoutineChange]?
        var more = false
        var loading = true
        var why: String?
        var limit = 50
    }

    /// Something not done, said on the page, with what can be pressed.
    struct Refused {
        var ref: RecurringRef?
        var note: RecurringList.Note
        /// Somebody changed it meanwhile: theirs or mine.
        var conflict = false
        var retry: (@MainActor () -> Void)?
    }

    @Published private(set) var machines: [RecurringMachine] = []
    @Published private(set) var now = Date()
    @Published var look = RecurringList.Look()
    @Published var tab: RecurringPage.Tab = .now
    @Published var form: RecurringForm?
    /// «For this run only», open on one, with what was typed.
    @Published var running: RecurringRef?
    @Published var values: [String: String] = [:]
    /// Another role, and words beside its own, for that run alone.
    @Published var once: (role: String?, say: String) = (nil, "")
    /// A key made anew, shown until the page is left: nothing here keeps it.
    @Published var newKey: String?
    @Published var only: String?
    @Published var openChange: Int?
    @Published private(set) var past: [RecurringRef: Past] = [:]
    @Published var toast: RecToast?
    @Published var refused: Refused?
    /// What is being asked now: its buttons wait.
    @Published private(set) var asking: Set<String> = []
    /// The last run asked for joined the one that went.
    @Published var joined: RecurringRef?
    /// Waited long enough for a machine's first word.
    @Published private(set) var waited = false
    /// The ones «Pause all» paused, kept across launches: «Resume all» is theirs.
    @Published private(set) var pausedByAll: Set<RecurringRef>
    /// A run the person stopped, while its machine has not said what became of it (HubRecurringStop).
    @Published var stopping: Set<RecurringRef> = []
    var stopWaits: [String: RecurringRef] = [:]
    /// What was asked, for the tests' report.
    private(set) var asked: [(host: String, action: RoutineAction)] = []

    static let answerWithin: TimeInterval = 8
    private static let pausedKey = "recurring.pausedByAll"
    private let defaults: UserDefaults
    let send: (MacToNode, String) -> Bool
    private var wires: [String: RoutinesWire] = [:]
    private var healthy: Set<String> = []
    private var waiting: [String: @MainActor (RoutineAnswer) -> Void] = [:]
    private var cancellables: Set<AnyCancellable> = []
    private var toastEnd: DispatchWorkItem?

    init(wires: AnyPublisher<[String: RoutinesWire], Never>, answers: AnyPublisher<(host: String, answer: RoutineAnswer), Never>,
         healthy: AnyPublisher<Set<String>, Never>, stops: AnyPublisher<(host: String, answer: MacRunStopped), Never> = Empty().eraseToAnyPublisher(),
         defaults: UserDefaults = Preferences.sharedDefaults, send: @escaping (MacToNode, String) -> Bool) {
        self.send = send
        self.defaults = defaults
        pausedByAll = Set((defaults.stringArray(forKey: Self.pausedKey) ?? []).compactMap { line in
            let p = line.split(separator: "\t", maxSplits: 1).map(String.init)
            return p.count == 2 ? RecurringRef(host: p[0], id: p[1]) : nil
        })
        wires.receive(on: RunLoop.main).sink { [weak self] next in self?.wires = next; self?.settle() }.store(in: &cancellables)
        healthy.receive(on: RunLoop.main).sink { [weak self] next in self?.healthy = next; self?.settle() }.store(in: &cancellables)
        answers.receive(on: RunLoop.main).sink { [weak self] in self?.heard($0.answer) }.store(in: &cancellables)
        stops.receive(on: RunLoop.main).sink { [weak self] in self?.stopHeard($0.host, $0.answer) }.store(in: &cancellables)
    }

    // MARK: - Heard

    /// The machines that spoke of it, and the ones that may yet.
    private func settle() {
        let hosts = Set(wires.keys).union(waited ? [] : healthy).sorted()
        let next = hosts.map { RecurringMachine(host: $0, wire: wires[$0], reachable: healthy.contains($0)) }
        guard next != machines else { return }
        now = Date()
        machines = next
        // On again by anybody: no longer one «Resume all» is to resume.
        let on = pausedByAll.filter { ref in routine(ref).map { $0.state != .paused } ?? false }
        if !on.isEmpty { keep(pausedByAll.subtracting(on)) }
    }

    private func heard(_ answer: RoutineAnswer) {
        asking.remove(answer.ask)
        waiting.removeValue(forKey: answer.ask)?(answer)
    }

    /// The page is on screen: what was said a while ago turns stale as the clock goes.
    func look(at date: Date) { now = date }

    func appeared() {
        now = Date()
        guard !waited else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.waited = true
            self?.settle()
        }
    }

    // MARK: - Reading

    func machine(_ host: String) -> RecurringMachine? { machines.first { $0.host == host } }
    func routine(_ ref: RecurringRef) -> RoutineWire? { machine(ref.host)?.wire?.routines.first { $0.id == ref.id } }
    /// Worked out once for what it is made of, however often it is drawn.
    var list: RecurringList {
        if let known = listed, known.machines == machines, known.look == look, known.now == now, known.waited == waited { return known.list }
        let made = RecurringList.make(machines, look: look, now: now, here: .current, waited: waited)
        listed = (machines, look, now, waited, made)
        return made
    }
    private var listed: (machines: [RecurringMachine], look: RecurringList.Look, now: Date, waited: Bool, list: RecurringList)?
    func rows(_ project: String) -> [RecurringList.Row] { RecurringList.rows(machines, project: project, now: now) }
    func offers(_ project: String) -> [(host: String, offer: RoutineOffer)] {
        machines.flatMap { m in (m.wire?.offers ?? []).filter { $0.project == project }.map { (m.host, $0) } }
    }

    // MARK: - Asking

    /// Asks a machine and says what came back; a machine that says nothing is said too.
    func ask(_ host: String, _ action: RoutineAction, _ then: @escaping @MainActor (RoutineAnswer) -> Void) {
        asked.append((host, action))
        waiting[action.ask] = then
        guard send(MacToNode(routine: action, at: Date()), host) else {
            return heard(RoutineAnswer(ask: action.ask, why: "\(host) does not answer now. Nothing was changed."))
        }
        guard waiting[action.ask] != nil else { return }
        asking.insert(action.ask)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.answerWithin) { [weak self] in
            guard let self, self.waiting[action.ask] != nil else { return }
            self.heard(RoutineAnswer(ask: action.ask, why: "\(host) did not say whether it was done. Look at the page before trying again."))
        }
    }

    /// Asks, and says a refusal on the page of the one it is of.
    private func does(_ ref: RecurringRef, _ action: RoutineAction, title: String, done: @escaping @MainActor (RoutineAnswer) -> Void) {
        refused = nil
        ask(ref.host, action) { [weak self] answer in
            guard let why = answer.why else { return done(answer) }
            self?.refused = Refused(ref: ref, note: .init(tone: .bad, icon: .know, title: title, text: Self.sentence(why, ref.host)))
        }
    }

    /// The machine's words as a sentence; a machine's own name stays as it is written.
    static func sentence(_ why: String, _ host: String) -> String { why.hasPrefix(host) ? why : RecurringWords.upper(why) }

    private static func notDone(_ verb: RoutineAction.Verb) -> String {
        switch verb {
        case .pause: return "Not paused"
        case .resume: return "Not on"
        case .archive: return "Not put away"
        case .restore: return "Not brought back"
        case .stop: return "Not stopped"
        default: return "Not done"
        }
    }

    func perform(_ ref: RecurringRef, _ verb: RoutineAction.Verb) {
        // A run's Stop is the run's, not the routine's (HubRecurringStop).
        if verb == .stop { return stop(ref) }
        guard let r = routine(ref) else { return }
        does(ref, RoutineAction(verb: verb, routine: ref.id), title: Self.notDone(verb)) { [weak self] _ in
            guard let self else { return }
            switch verb {
            case .pause: self.say("Paused") { self.perform(ref, .resume) }
            case .resume:
                self.keep(self.pausedByAll.subtracting([ref]))
                self.say("On again. What was missed is not made up.")
            case .archive: self.say("\"\(r.title)\" put away") { self.bringBack(ref, as: r.state) }
            case .restore: self.say("Back, and paused")
            case .stop: self.say("Stopped")
            default: break
            }
        }
    }

    /// As it was: back, and on again only if it was on.
    private func bringBack(_ ref: RecurringRef, as state: RoutineWire.State) {
        does(ref, RoutineAction(verb: .restore, routine: ref.id), title: Self.notDone(.restore)) { [weak self] _ in
            if state == .active { self?.perform(ref, .resume) }
        }
    }

    /// «Try again»: the machine says the whole again.
    func readAgain() {
        for m in machines where m.reachable && m.wire?.broken != nil {
            ask(m.host, RoutineAction(verb: .list)) { [weak self] answer in if let why = answer.why { self?.say(why) } }
        }
    }

    func askRun(_ ref: RecurringRef) {
        running = running == ref ? nil : ref
        values = [:]
        once = (nil, "")
    }

    /// Run now, with what was said for this run only.
    func run(_ ref: RecurringRef) {
        guard let r = routine(ref), RecurringPage.ready(r, values) else { return }
        let given = values.filter { pair in !pair.value.isEmpty && r.variables.contains { $0.name == pair.key } }
        joined = nil
        let say = once.say.trimmingCharacters(in: .whitespacesAndNewlines)
        does(ref, RoutineAction(verb: .run, routine: ref.id, values: given.isEmpty ? nil : given, role: once.role, say: say.isEmpty ? nil : say), title: "Not started") { [weak self] answer in
            guard let self else { return }
            self.running = nil
            self.values = [:]
            switch answer.runs?.first?.state {
            case .joined?: self.joined = ref
            case .received?: self.say(self.machine(ref.host)?.wire?.carries == true ? "Received" : "Received. It waits: nothing carries it out yet.")
            default: break
            }
            if self.past[ref] != nil { self.history(ref) }
        }
    }

    func history(_ ref: RecurringRef, older: Bool = false) {
        var page = past[ref] ?? Past()
        if older { page.limit = min(500, page.limit + 50) }
        page.loading = true
        past[ref] = page
        ask(ref.host, RoutineAction(verb: .history, routine: ref.id, limit: page.limit)) { [weak self] answer in
            guard let self, var page = self.past[ref] else { return }
            page.loading = false
            page.why = answer.why
            page.runs = answer.runs ?? page.runs
            page.changes = answer.changes ?? page.changes
            page.more = answer.more ?? page.more
            self.past[ref] = page
        }
    }

    // MARK: - Saving

    /// Save: one to make, or what of it changed, each asked in its turn. What was
    /// kept and what was not is said.
    func save(_ host: String, _ done: @escaping @MainActor (RecurringRef) -> Void) {
        guard let form, form.problems(now: now).isEmpty else { return }
        let edits = machine(host)?.wire?.does(.edit) == true
        let actions = form.actions(edits: edits), of = form.of.map { RecurringRef(host: host, id: $0.id) }
        refused = nil
        guard !actions.isEmpty else {
            say("Saved, nothing to change was not written")
            if let of { done(of) }
            return
        }
        step(host, actions, of: of, kept: [], done)
    }

    private func step(_ host: String, _ left: [RoutineAction], of ref: RecurringRef?, kept: [String], _ done: @escaping @MainActor (RecurringRef) -> Void) {
        guard let action = left.first else {
            say("Saved")
            if let ref { done(ref) }
            return
        }
        ask(host, action) { [weak self] answer in
            guard let self else { return }
            let saved = ref ?? answer.routine.map { RecurringRef(host: host, id: $0) }
            guard let why = answer.why else {
                return self.step(host, Array(left.dropFirst()), of: saved, kept: kept + [RecurringForm.part(action.verb)], done)
            }
            let keptNow = kept + (answer.kept ?? []), missing = answer.missing ?? left.map { RecurringForm.part($0.verb) }
            self.unsaved(saved, why: why, kept: keptNow, missing: missing, whole: answer.kept == nil) { [weak self] in
                self?.step(host, left, of: saved, kept: kept, done)
            }
            if answer.kept != nil, let saved { done(saved) }
        }
    }

    /// Not saved, or not all of it, said on the page.
    private func unsaved(_ ref: RecurringRef?, why: String, kept: [String], missing: [String], whole: Bool, again: @escaping @MainActor () -> Void) {
        guard kept.isEmpty else {
            refused = Refused(ref: ref, note: RecurringForm.partly(kept: kept, missing: missing, why: why))
            if whole { refused?.retry = again }
            return
        }
        if RecurringForm.isConflict(why) {
            let note = RecurringList.Note(tone: .warn, icon: .know, title: "Changed while you were editing", text: "Nothing of yours is saved.")
            refused = Refused(ref: ref, note: note, conflict: true)
        } else {
            refused = Refused(ref: ref, note: RecurringList.Note(tone: .bad, icon: .know, title: "Not saved", text: ref.map { Self.sentence(why, $0.host) } ?? why))
        }
    }

    /// «Load that one»: the sheet again, from what the machine has.
    func loadAgain(_ ref: RecurringRef?) {
        refused = nil
        guard let ref, let r = routine(ref) else { return }
        form = RecurringForm(r, zone: TimeZone.current.identifier)
        say("Loaded the one that is there")
    }

    /// «Keep mine»: the same sheet, against what is there now.
    func keepMine(_ ref: RecurringRef, _ done: @escaping @MainActor (RecurringRef) -> Void) {
        guard let mine = form, let r = routine(ref) else { return }
        form = mine.against(r)
        save(ref.host, done)
    }

    // MARK: - Changes, calls from outside, offers

    /// Back to a change, as a new one; the keys it makes anew are shown once.
    func back(_ ref: RecurringRef, to revision: Int) {
        does(ref, RoutineAction(verb: .back, routine: ref.id, version: revision), title: "Not restored") { [weak self] answer in
            self?.newKey = answer.keys?.first
            self?.say("Restored as a new change")
            self?.history(ref)
        }
    }

    func call(_ ref: RecurringRef, _ verb: RoutineAction.Verb, _ hook: RoutineHook, trust: RoutineHook.Trust? = nil) {
        does(ref, RoutineAction(verb: verb, routine: ref.id, trigger: hook.trigger, trust: trust), title: "Not changed") { [weak self] answer in
            switch verb {
            case .key: self?.newKey = answer.keys?.first
            case .test: self?.say("Test mode: calls start nothing")
            case .live: self?.say("Live. The last real call is shown again.")
            case .call: self?.say("Test sent. Nothing started.")
            default: self?.say("Saved")
            }
        }
    }

    func offer(_ host: String, _ o: RoutineOffer, yes: Bool) {
        refused = nil
        ask(host, RoutineAction(verb: .offer, offer: o.id, yes: yes, zone: o.zone)) { [weak self] answer in
            if let why = answer.why { self?.say("Not done: \(why)") } else {
                self?.say(yes ? "Set: \(RecurringWords.schedule(o.cron).lowercased().replacingOccurrences(of: "monday", with: "Monday"))" : "Not offered again")
            }
        }
    }

    // MARK: - Pause all

    var allPaused: Bool { RecurringList.toPause(machines, now: now).isEmpty && !RecurringList.toResume(machines, paused: pausedByAll, now: now).isEmpty }

    /// The routine clock of a machine, turned by the person from here (D300: the Mac comes in
    /// by their login; the machine refuses anybody else).
    func clock(_ host: String, on: Bool) {
        ask(host, RoutineAction(verb: .clock, yes: on)) { [weak self] answer in
            guard let self else { return }
            self.say(answer.why.map { Self.sentence($0, host) } ?? (on ? "The clock is on: due times start by themselves" : "The clock is off: nothing starts by itself"))
        }
    }

    func pauseAll() {
        let refs = RecurringList.toPause(machines, now: now)
        each(refs, .pauseAll, one: .pause) { [weak self] done in
            guard let self else { return }
            self.keep(self.pausedByAll.union(done))
            self.say(done.count >= refs.count ? "All paused. Runs going now finish." : "\(done.count) of \(refs.count) paused: the others were not.") { self.resumeAll() }
        }
    }

    func resumeAll() {
        let refs = RecurringList.toResume(machines, paused: pausedByAll, now: now)
        each(refs, .resumeAll, one: .resume) { [weak self] done in
            guard let self else { return }
            self.keep(self.pausedByAll.subtracting(done))
            self.say(done.count >= refs.count ? "All resumed, the ones you had paused alone stay paused" : "\(done.count) of \(refs.count) resumed: the others were not.")
        }
    }

    /// Each machine does it at once, and remembers which; one that does not yet is asked one by one.
    private func each(_ refs: [RecurringRef], _ all: RoutineAction.Verb, one: RoutineAction.Verb, _ end: @escaping @MainActor ([RecurringRef]) -> Void) {
        var questions: [(String, RoutineAction, [RecurringRef])] = []
        for host in Set(refs.map(\.host)).sorted() {
            let mine = refs.filter { $0.host == host }
            if machine(host)?.wire?.does(all) == true { questions.append((host, RoutineAction(verb: all), mine)) } else {
                questions += mine.map { (host, RoutineAction(verb: one, routine: $0.id), [$0]) }
            }
        }
        var left = questions.count, done: [RecurringRef] = []
        for (host, action, asked) in questions {
            ask(host, action) { answer in
                if answer.why == nil { done += answer.moved.map { $0.map { RecurringRef(host: host, id: $0) } } ?? asked }
                left -= 1
                if left == 0 { end(done) }
            }
        }
    }

    private func keep(_ refs: Set<RecurringRef>) {
        pausedByAll = refs
        defaults.set(refs.map { $0.host + "\t" + $0.id }.sorted(), forKey: Self.pausedKey)
    }

    // MARK: - Said

    func say(_ text: String, undo: (@MainActor () -> Void)? = nil) {
        toastEnd?.cancel()
        let toast = RecToast(text: text, undo: undo)
        self.toast = toast
        let end = DispatchWorkItem { [weak self] in if self?.toast == toast { self?.toast = nil } }
        toastEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: end)
    }

    /// A page opened: nothing said of the last one stays.
    func opened(_ ref: RecurringRef?, tab: RecurringPage.Tab = .now) {
        self.tab = tab
        running = nil
        values = [:]
        only = nil
        openChange = nil
        refused = nil
        joined = nil
        newKey = nil
        once = (nil, "")
        form = ref.flatMap { routine($0) }.map { RecurringForm($0, zone: TimeZone.current.identifier) }
    }

    /// What it shows, for the tests.
    var report: [String: Any] {
        let l = list
        return [
            "shape": l.shape.rawValue, "notes": l.notes.map { "\($0.title) | \($0.text)" }, "more": l.more,
            "rows": l.sections.flatMap { s in s.rows.map { "\(s.project) | \($0.name) | \($0.sub) | \($0.next) | \($0.last)" + ($0.faded ? " | faded" : "") } },
            "asked": asked.map { "\($0.action.verb.rawValue) \($0.host)" + ($0.action.routine.map { " \($0)" } ?? "") },
            "toast": toast?.text ?? NSNull(), "refused": refused.map { "\($0.note.title) | \($0.note.text)" } ?? NSNull(), "tab": tab.rawValue,
            "problems": form?.problems(now: now) ?? [], "cron": form?.cron ?? NSNull(), "allPaused": allPaused,
            "stopping": stopping.map(\.id), "live": machines.flatMap { $0.wire?.routines.filter { $0.live != nil }.map(\.id) ?? [] },
            "clocks": RecurringList.clocks(machines).map { "\($0.host) | \($0.on ? "on" : "off") | \($0.words) | \($0.button)" + ($0.can ? "" : " | off here") },
            // Each call from outside as its Edit tab says it: the address, who can reach it, and the warning over one that needs nothing (R08).
            "hooks": machines.flatMap { m in (m.wire?.routines ?? []).compactMap { r in r.hook.map { h in
                [RecurringWords.callAddress(h.address, road: m.wire?.calls), RecurringWords.callReach(road: m.wire?.calls, machine: m.host)]
                    .joined(separator: " | ") + (h.trust == .nothing ? " | " + RecurringWords.anyoneCalls(road: m.wire?.calls) : "")
            } } },
        ]
    }
}
