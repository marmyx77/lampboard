import Foundation

/// A role's page on a phone: its heads, its buttons, what it is at, what it costs.
extension Pocket {

    public struct Note: Equatable, Sendable {
        public enum Kind: String, Sendable { case bad, plain }
        public var kind: Kind
        public var title: String
        public var text: String
        public var buttons: [Button]
    }

    public struct RunCard: Equatable, Sendable {
        public var bad: Bool
        public var title: String
        public var minutes: String?
        public var live: String?
        public var text: String?
        public var buttons: [Button]
    }

    public struct CapCard: Equatable, Sendable {
        /// What was spent, or nil when it is not known: no bar is drawn.
        public var spent: String?
        public var of: String
        /// 0…1.
        public var bar: Double?
        public var heat: Heat
        public var buttons: [Button]
    }

    /// A line of a proposed role's charter.
    public struct Fact: Equatable, Sendable {
        public var name: String
        public var value: String
    }

    public struct QueueRow: Equatable, Sendable {
        public var title: String
        public var why: String
        public var out: Button?
    }

    /// Reads beside the page: what opens a sheet.
    public struct Sheet: Equatable, Sendable {
        public enum Kind: String, Sendable { case instructions, runs, changes }
        public var kind: Kind
        public var title: String
        public var text: String
    }

    public struct RolePage: Equatable, Sendable {
        public var said: Said
        public var machine: String
        public var heard: String?
        public var banner: Banner?
        public var buttons: [Button]
        public var holds: [Hold]
        public var holdsNote: String?
        public var why: String?
        public var charter: [Fact]
        public var run: RunCard?
        public var notes: [Note]
        public var cap: CapCard?
        public var line: [QueueRow]
        public var sheets: [Sheet]
    }

    /// - Parameter cannot: why a verb has no road to this machine, when it has none.
    public static func page(_ role: Role, machines: [Machine], now: Date, clock: Clock = Clock(), cannot: (Verb) -> String? = { _ in nil }) -> RolePage {
        let machine = machines.first { $0.id == role.machine }
        func off(_ verb: Verb) -> String? { Pocket.off(verb, machine) ?? cannot(verb) }
        func button(_ title: String, _ verb: Verb, _ look: Button.Look = .plain, why: String? = nil) -> Button { Button(title, verb, look, off: off(verb) ?? why) }

        var page = RolePage(said: said(role), machine: machine?.name ?? role.machine, heard: machine?.lastHeard.map { "last heard " + clock.hm($0) },
                            banner: banner(machine.map { [$0] } ?? [], now: now, clock: clock), buttons: [], holds: holds(role), holdsNote: nil, why: nil,
                            charter: [], run: nil, notes: [], cap: nil, line: [], sheets: [])
        if role.holds.count > 1 { page.holdsNote = "It runs again when none is left. Resume takes away only yours." }

        if let proposal = role.proposal {
            page.why = proposal.why
            page.charter = charter(proposal, machine: page.machine)
            page.buttons = [button("Add it", .add(role.slug, item: proposal.item), .primary),
                            button("Ask for changes", .askForChanges(item: proposal.item)), button("No", .notAdded(item: proposal.item))]
            return page
        }
        if role.life != .leaving {
            page.buttons.append(role.holds.contains(.manual) ? button("Resume", .resume(role.slug), .primary) : button("Pause", .pause(role.slug)))
        }
        if let session = role.session { page.buttons.append(button("Conversation", .conversation(session))) }
        page.buttons.append(button("Run now", .runNow(role.slug), .ghost, why: noRun(role)))
        page.run = runCard(role, now: now, off: off)
        page.notes = notes(role, clock: clock, off: off)
        page.cap = role.cap.map { capCard(role, $0, off: off) }
        page.line = role.line.map { line in QueueRow(title: line.title, why: line.why, out: line.task.map { button("Take out", .takeOut(task: $0), .ghost) }) }
        page.sheets = sheets(role, now: now, clock: clock)
        return page
    }

    static func charter(_ p: Proposal, machine: String) -> [Fact] {
        [Fact(name: "Does", value: p.does)] + (p.reportsTo.map { [Fact(name: "Reports to", value: $0)] } ?? [])
            + [Fact(name: "Agent", value: "\(p.agent), on \(machine)"), Fact(name: "Wakes", value: p.wakes)]
            + (p.cap.map { [Fact(name: "Cap", value: "\(tokens($0)) a week")] } ?? [])
    }

    static func runCard(_ role: Role, now: Date, off: (Verb) -> String?) -> RunCard? {
        guard let run = role.run else {
            guard let ended = role.ended else { return nil }
            return RunCard(bad: false, title: ended.title, text: "Not started again by itself.",
                           buttons: [Button("Run it again", .runNow(role.slug), off: off(.runNow(role.slug)) ?? noRun(role))]
                               + (ended.run.map { [Button("Log", .log(run: $0), .ghost)] } ?? []))
        }
        let log = Button("Log", .log(run: run.id))
        let stop = Verb.stop(task: run.task)
        if run.stopAsked != nil {
            return run.didNotEnd
                ? RunCard(bad: true, title: "It did not end", text: "The process is still there, so it is not called stopped.",
                          buttons: [Button("Stop again", stop, .danger, off: off(stop)), log])
                : RunCard(bad: false, title: "Stopping…", text: "Called stopped only when the process has ended.", buttons: [log])
        }
        let quiet = quietMinutes(run)
        var buttons = [Button("Stop", stop, .danger, off: off(stop)), log]
        if quiet != nil {
            buttons += [Button("Wait 30 min", .wait(run: run.id), off: off(.wait(run: run.id))),
                        Button("Not a problem", .notAProblem(run: run.id), .ghost, off: off(.notAProblem(run: run.id)))]
        }
        return RunCard(bad: run.critical && quiet != nil, title: run.title, minutes: run.started.map { "\(max(0, Int(now.timeIntervalSince($0) / 60))) min" },
                       live: run.live, text: quiet.map { "Nothing written for \($0) min." }, buttons: buttons)
    }

    static func notes(_ role: Role, clock: Clock, off: (Verb) -> String?) -> [Note] {
        switch role.life {
        case .failed(let failure):
            var buttons: [Button] = []
            if failure.signIn { buttons.append(Button("Open the sign-in page", .signIn(role.slug), .primary, off: off(.signIn(role.slug)))) }
            buttons.append(Button("Test again", .testAgain(role.slug), off: off(.testAgain(role.slug))))
            return [Note(kind: .bad, title: "Its test failed: \(failure.title)", text: "Work for it waits and starts when the test passes.", buttons: buttons)]
        case .stopped(let runs, let why, let again):
            return [Note(kind: .bad, title: "Stopped after \(runs) bad run\(runs == 1 ? "" : "s")", text: why + (again.map { " Tries again at \(clock.hm($0))." } ?? ""),
                         buttons: [Button("Try now", .runNow(role.slug), .primary, off: off(.runNow(role.slug)) ?? holds(role).first.map(words)),
                                   Button("Clear the error", .clearError(role.slug), off: off(.clearError(role.slug)))])]
        case .testing(let passed, let now):
            let done = passed.isEmpty ? "" : list(passed) + " passed. "
            return [Note(kind: .plain, title: "Being tested", text: (done + (now.map { "\($0.prefix(1).uppercased() + $0.dropFirst()): now." } ?? "")).trimmed, buttons: [])]
        default: return []
        }
    }

    /// «Folder, program, account and model».
    static func list(_ words: [String]) -> String {
        let said = words.enumerated().map { $0.offset == 0 ? $0.element : $0.element.lowercased() }
        guard said.count > 1 else { return said.first ?? "" }
        return said.dropLast().joined(separator: ", ") + " and " + said[said.count - 1]
    }

    static func capCard(_ role: Role, _ cap: Cap, off: (Verb) -> String?) -> CapCard {
        let held = role.holds.contains(.cap)
        let raise = Verb.raise(role.slug, thousands: suggested(cap))
        var buttons = [Button(held ? "Raise and resume" : "Change the cap", raise, held ? .primary : .plain, off: off(raise))]
        // Only an open question can be answered «keep».
        if held, cap.incident != nil { buttons.append(Button("Keep paused", .keepPaused(role.slug), off: off(.keepPaused(role.slug)))) }
        return CapCard(spent: cap.spent.map(tokens), of: "of \(tokens(cap.limit)) tokens this week", bar: cap.spent.flatMap { cap.limit > 0 ? min(1, Double($0) / Double(cap.limit)) : nil },
                       heat: heat(cap) ?? .plain, buttons: buttons)
    }

    static func sheets(_ role: Role, now: Date, clock: Clock) -> [Sheet] {
        let files: String
        switch role.files {
        case nil: files = "to read"
        case 1?: files = "AGENTS.md, to read"
        case let n?: files = "AGENTS.md and \(max(0, n - 1)) more, to read"
        }
        return [Sheet(kind: .instructions, title: "Instructions", text: files),
                Sheet(kind: .runs, title: "Last runs", text: "finished, stopped, cut short"),
                Sheet(kind: .changes, title: "Changes", text: role.changed.map { "last one " + clock.past($0, now: now) } ?? "none yet")]
    }

    // MARK: the cap's sheet

    /// Half as much again, to the next hundred thousand.
    public static func suggested(_ cap: Cap) -> Int { (cap.limit * 3 + 199) / 200 * 100 }

    public enum CapEntry: Equatable, Sendable {
        case ok(Int)
        case refused(String)
    }

    /// What the person wrote in it: more than what is spent, and a whole number.
    public static func capEntry(_ text: String, _ cap: Cap) -> CapEntry {
        let words = text.trimmed
        let wanted: Int
        if words.isEmpty {
            wanted = suggested(cap)
        } else {
            guard words.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(words), value > 0, value <= 10_000_000 else { return .refused("A number.") }
            wanted = value
        }
        guard let spent = cap.spent else { return .ok(wanted) }
        return wanted > spent ? .ok(wanted) : .refused("More than what is spent, \(tokens(spent)).")
    }

    /// What is said once it is raised: a role held by something else is not said to run.
    public static func raised(_ role: Role) -> String {
        let left = holds(role).filter { $0 != .cap }
        guard role.holds.contains(.cap) else { return "Saved" }
        return left.isEmpty ? "Raised, \(role.slug) runs again" : left == [.manual] ? "Raised. Still paused by you" : "Raised. Still held: " + left.map { words($0).lowercasedFirst }.joined(separator: ", ")
    }

    /// What is said when the person takes their own pause away.
    public static func resumed(_ role: Role) -> String {
        let left = holds(role).filter { $0 != .manual }
        return left.isEmpty ? "\(role.slug) runs again" : "Yours is off. Still held: " + left.map { words($0).lowercasedFirst }.joined(separator: ", ")
    }
}

private extension String {
    /// «STOP is on» keeps its capitals.
    var lowercasedFirst: String { dropFirst().first?.isUppercase == true ? self : prefix(1).lowercased() + dropFirst() }
}
