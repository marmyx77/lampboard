import AppKit
import Combine
import Foundation
import LampBoardCore

/// Under a fake home, a machine «test» whose recurring work is a file
/// (`.lampboard/test-routines.json`), for the tests and the pictures. It answers
/// as `lampd` would and starts nothing; what the real one does is proven against
/// the real one (`RoutineLinkSuite`).
@MainActor
final class HubRecurringTestMachine {
    static let host = "test"
    static let shared = HubRecurringTestMachine()

    struct File: Codable {
        var wire: RoutinesWire
        var runs: [String: [RoutineRunWire]]?
        var changes: [String: [RoutineChange]]?
    }

    let wire = CurrentValueSubject<RoutinesWire?, Never>(nil)
    let healthy = CurrentValueSubject<Set<String>, Never>([])
    let answers = PassthroughSubject<(host: String, answer: RoutineAnswer), Never>()
    let stops = PassthroughSubject<(host: String, answer: MacRunStopped), Never>()
    /// What the next Stop comes to: `stopped`, `stopping`, `never`, `nothing`, `refused`.
    var stopAs = "stopped"
    private var file: File?
    /// Says no to the next question, with these words; says nothing at all.
    var refuses: String?
    var silent = false
    private var made = 0
    private var byAll: Set<String> = []

    func load() {
        guard AppConfig.isUsingHomeOverride,
              let data = try? Data(contentsOf: AppConfig.homeDirectory.appendingPathComponent(".lampboard/test-routines.json")) else { return }
        take(data)
        healthy.value = [Self.host]
    }

    @discardableResult
    func take(_ data: Data) -> Bool {
        guard let text = String(data: data, encoding: .utf8), let read = MacNodeLink.decode(File.self, text) else { return false }
        file = read
        wire.value = read.wire
        return true
    }

    func send(_ action: RoutineAction) -> Bool {
        guard healthy.value.contains(Self.host), wire.value != nil else { return false }
        if silent { return true }
        var answer = RoutineAnswer(ask: action.ask, routine: action.routine)
        if let why = action.problem ?? refuses { answer.why = why } else { act(action, &answer) }
        refuses = nil
        let out = answer
        DispatchQueue.main.async { [weak self] in self?.answers.send((Self.host, out)) }
        return true
    }

    /// A Stop as `lampd` answers it (D334): only the run that goes, and said back.
    func stop(_ stop: MacRunStop) -> Bool {
        guard healthy.value.contains(Self.host), wire.value != nil else { return false }
        if silent { return true }
        let outcome = refuses != nil ? "refused" : stopAs
        let words = refuses ?? (outcome == "stopped" ? "stopped \(stop.task): nothing of it is alive" : outcome == "stopping" ? "asked \(stop.task) to stop: not proven yet" : "no run of \(stop.task) is open")
        refuses = nil
        if outcome == "stopped" || outcome == "never" {
            let id = wire.value?.routines.first { $0.live?.item == stop.task }?.id
            change(id ?? "-") { r in
                guard var run = r.live else { return }
                run.state = .skipped; run.ended = Date(); run.why = "Stopped by you"
                r.live = nil; r.last = run
            }
        }
        let out = MacRunStopped(task: stop.task, outcome: outcome, words: words)
        DispatchQueue.main.async { [weak self] in self?.stops.send((Self.host, out)) }
        return true
    }

    private func act(_ a: RoutineAction, _ answer: inout RoutineAnswer) {
        guard wire.value?.does(a.verb) == true else { answer.why = "lampd on this machine does not do this yet"; return }
        switch a.verb {
        case .history:
            answer.runs = file?.runs?[a.routine ?? ""] ?? []
            answer.changes = file?.changes?[a.routine ?? ""]
            answer.more = (answer.runs?.count ?? 0) >= 50
        case .create:
            guard let d = a.draft else { return }
            made += 1
            let id = "routine-00000000-0000-4000-9000-" + String(format: "%012d", made)
            answer.routine = id
            wire.value?.routines.append(RoutineWire(id: id, project: d.project, title: d.title, text: d.text, role: d.role, state: .paused, catchUp: d.catchUp, variables: d.variables,
                                                    env: d.env, triggers: d.cron.map { [RoutineTriggerWire(id: id.replacingOccurrences(of: "routine", with: "trigger"), cron: $0, zone: d.zone)] } ?? []))
        case .reschedule: change { r in r.triggers = r.triggers.map { var t = $0; if t.id == a.trigger { t.cron = a.cron }; return t } }
        case .pause: change(a.routine) { $0.state = .paused }
        case .resume: change(a.routine) { $0.state = .active }
        case .archive: change(a.routine) { $0.state = .archived }
        case .restore: change(a.routine) { $0.state = .paused }
        case .run:
            let run = RoutineRunWire(id: "run-\(a.ask)", state: .received, at: Date(), by: "hand", values: a.values ?? [:])
            answer.runs = [run]
            change(a.routine) { $0.last = run }
        case .list: wire.value?.at = Date()
        case .edit:
            guard let d = a.draft else { return }
            change(a.routine) { r in
                (r.title, r.text, r.role, r.catchUp, r.busy, r.gate, r.variables, r.env, r.version) = (d.title, d.text, d.role, d.catchUp, d.busy, d.gate, d.variables, d.env, r.version + 1)
                r.triggers = r.triggers.map { var t = $0; t.cron = d.cron ?? t.cron; return t }
            }
        case .back: change(a.routine) { $0.version += 1 }
        case .key: answer.keys = ["made-up-key"]
        case .test, .live: change(a.routine) { $0.hook?.test = a.verb == .test; $0.hook?.received = nil }
        case .trust: change(a.routine) { $0.hook?.trust = a.trust ?? .signature }
        case .offer: wire.value?.offers.removeAll { $0.id == a.offer }
        case .pauseAll:
            answer.moved = wire.value?.routines.filter { $0.state == .active && !$0.isDraft }.map(\.id)
            answer.moved?.forEach { change($0) { $0.state = .paused } }
            byAll = Set(answer.moved ?? [])
        case .resumeAll:
            answer.moved = wire.value?.routines.filter { $0.state == .paused && byAll.contains($0.id) }.map(\.id)
            answer.moved?.forEach { change($0) { $0.state = .active } }
            byAll = []
        case .call: change(a.routine) { $0.hook?.received = Date(); $0.hook?.body = "test = true" }
        case .stop: answer.why = "lampd on this machine does not do this yet"
        case .clock: wire.value?.timer = a.yes == true
        }
    }

    private func change(_ id: String? = nil, _ body: (inout RoutineWire) -> Void) {
        guard var next = wire.value else { return }
        next.routines = next.routines.map { r in
            guard id == nil || r.id == id else { return r }
            var r = r
            body(&r)
            return r
        }
        next.at = Date()
        wire.value = next
    }
}

extension HubRecurring {
    /// The machines', and the tests' own under a fake home.
    static func make(wires: AnyPublisher<[String: RoutinesWire], Never>, answers: AnyPublisher<(host: String, answer: RoutineAnswer), Never>,
                     healthy: AnyPublisher<Set<String>, Never>, stops: AnyPublisher<(host: String, answer: MacRunStopped), Never>,
                     send: @escaping (MacToNode, String) -> Bool) -> HubRecurring {
        guard AppConfig.isUsingHomeOverride else { return HubRecurring(wires: wires, answers: answers, healthy: healthy, stops: stops, send: send) }
        let test = HubRecurringTestMachine.shared
        test.load()
        return HubRecurring(
            wires: wires.combineLatest(test.wire).map { mine, fixed in fixed.map { mine.merging([HubRecurringTestMachine.host: $0]) { a, _ in a } } ?? mine }.eraseToAnyPublisher(),
            answers: answers.merge(with: test.answers).eraseToAnyPublisher(),
            healthy: healthy.combineLatest(test.healthy).map { $0.union($1) }.eraseToAnyPublisher(),
            stops: stops.merge(with: test.stops).eraseToAnyPublisher()) { message, host in
                if host == HubRecurringTestMachine.host { return message.stop.map(test.stop) ?? message.routine.map(test.send) ?? false }
                return send(message, host)
            }
    }

    /// A test's hand: `{"page": "list"|"new"|id, "tab", "look": {"query","filter","project"}, "press": "pause"|…,
    /// "values": {…}, "run": true, "form": {…}, "save": true, "all": true, "undo": true}`; and its machine:
    /// `{"payload": {…}, "offline": bool, "refuse": words, "silent": bool, "age": seconds}`.
    func applyTest(_ wish: [String: Any], open: @escaping (HubTeamPage) -> Void) -> Bool {
        let test = HubRecurringTestMachine.shared
        if let size = wish["size"] as? [Double], size.count == 2 { Self.window?.setContentSize(NSSize(width: size[0], height: size[1])) }
        if let name = wish["picture"] as? String, !Self.draw(name) { return false }
        if let payload = wish["payload"], let data = try? JSONSerialization.data(withJSONObject: payload), !test.take(data) { return false }
        if let offline = wish["offline"] as? Bool { test.healthy.value = offline ? [] : [HubRecurringTestMachine.host] }
        if let why = wish["refuse"] as? String { test.refuses = why }
        if let silent = wish["silent"] as? Bool { test.silent = silent }
        if let outcome = wish["stopAs"] as? String { test.stopAs = outcome }
        if let age = wish["age"] as? Double, var wire = test.wire.value { wire.at = Date().addingTimeInterval(-age); test.wire.value = wire }
        if let tab = (wish["tab"] as? String).flatMap(RecurringPage.Tab.init(rawValue:)) { self.tab = tab }
        if let page = wish["page"] as? String {
            let ref = RecurringRef(host: HubRecurringTestMachine.host, id: page)
            switch page {
            case "list": open(.recurring)
            case "new": open(.newRoutine)
            default:
                opened(ref, tab: (wish["tab"] as? String).flatMap(RecurringPage.Tab.init(rawValue:)) ?? .now)
                open(.routine(ref))
            }
        }
        if let l = wish["look"] as? [String: String] {
            look = .init(query: l["query"] ?? "", project: l["project"], filter: l["filter"].flatMap(RecurringList.Filter.init(rawValue:)) ?? .all)
        }
        if let f = wish["form"] as? [String: String] {
            if let v = f["name"] { form?.name = v }
            if let v = f["text"] { form?.text = v }
            if let v = f["role"] { form?.role = v }
            if let v = f["at"] { form?.at = v }
            if let v = f["own"] { form?.own = v }
            if let v = f["repeat"].flatMap(RecurringForm.Repeat.init(rawValue:)) { form?.repeats = v }
        }
        if let values = wish["values"] as? [String: String] { self.values = values }
        if let ref = wish["routine"] as? String {
            let ref = RecurringRef(host: HubRecurringTestMachine.host, id: ref)
            if let verb = (wish["press"] as? String).flatMap(RoutineAction.Verb.init(rawValue:)) { perform(ref, verb) }
            if wish["askRun"] as? Bool == true { askRun(ref) }
            if wish["run"] as? Bool == true { run(ref) }
            if let revision = wish["back"] as? Int { back(ref, to: revision) }
            if let verb = (wish["call"] as? String).flatMap(RoutineAction.Verb.init(rawValue:)), let hook = routine(ref)?.hook { call(ref, verb, hook) }
            if let revision = wish["see"] as? Int { openChange = revision }
        }
        if wish["save"] as? Bool == true { save(HubRecurringTestMachine.host) { open(.routine($0)) } }
        if wish["all"] as? Bool == true { allPaused ? resumeAll() : pauseAll() }
        if let on = wish["clock"] as? Bool { clock(HubRecurringTestMachine.host, on: on) }
        if wish["undo"] as? Bool == true { toast?.undo?() }
        if let only = wish["only"] as? String { self.only = only.isEmpty ? nil : only }
        if wish["toast"] as? Bool == false { toast = nil }
        return true
    }

    /// The Hub as it is drawn, in a picture beside the fake home's own files: a
    /// screen nobody may record, or that is locked, is no matter.
    private static var window: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue == HubWindowController.windowId } }

    private static func draw(_ name: String) -> Bool {
        guard TeamAction.isName(name), let window, let view = window.contentView else { return false }
        // Twice the points, whatever the screen is.
        let size = view.bounds.size
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return false }
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: AppConfig.homeDirectory.appendingPathComponent(".lampboard/" + name))) != nil
    }
}
