import Foundation

/// The machine's recurring work as it travels to the Mac (`NodeToMac.routines`):
/// what its engine holds, and nothing the engine does not do. A field a machine
/// does not send is something its `lampd` does not know yet.
public struct RoutinesWire: Codable, Equatable, Sendable {
    /// When it was read.
    public var at: Date
    /// What this `lampd` does when it is asked (`RoutineAction.Verb`, and the
    /// parts of one, `run.role`). What is not here is drawn off, with why.
    public var can: [String]
    /// Whether something looks at the times: false, nothing starts by itself.
    public var timer: Bool
    /// Whether a run received is carried out: false, it is kept and waits.
    public var carries: Bool
    public var routines: [RoutineWire]
    /// How many more there are than fit a line.
    public var left: Int
    /// The projects STOP holds: their times pass and are written as skipped.
    public var stopped: [String]
    /// Work that was done once and is offered to come back.
    public var offers: [RoutineOffer]
    /// The store could not be read, and why.
    public var broken: String?
    /// Where calls from outside are heard, `host:port`, when the person opened the
    /// road (R08); nil, only this machine can call a routine.
    public var calls: String?

    public init(at: Date, can: [String] = [], timer: Bool = false, carries: Bool = false, routines: [RoutineWire] = [], left: Int = 0,
                stopped: [String] = [], offers: [RoutineOffer] = [], broken: String? = nil) {
        self.at = at; self.can = can; self.timer = timer; self.carries = carries; self.routines = routines; self.left = left
        self.stopped = stopped; self.offers = offers; self.broken = broken
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = try c.decode(Date.self, forKey: .at)
        can = try c.decodeIfPresent([String].self, forKey: .can) ?? []
        timer = try c.decodeIfPresent(Bool.self, forKey: .timer) ?? false
        carries = try c.decodeIfPresent(Bool.self, forKey: .carries) ?? false
        routines = try c.decodeIfPresent([RoutineWire].self, forKey: .routines) ?? []
        left = try c.decodeIfPresent(Int.self, forKey: .left) ?? 0
        stopped = try c.decodeIfPresent([String].self, forKey: .stopped) ?? []
        offers = try c.decodeIfPresent([RoutineOffer].self, forKey: .offers) ?? []
        broken = try c.decodeIfPresent(String.self, forKey: .broken)
        calls = try c.decodeIfPresent(String.self, forKey: .calls)
    }

    public func does(_ verb: RoutineAction.Verb) -> Bool { can.contains(verb.rawValue) }
}

/// One routine, as the Mac shows it.
public struct RoutineWire: Codable, Equatable, Sendable, Identifiable {
    public enum State: String, Codable, Sendable { case active, paused, archived }
    /// What happens when the last one still goes (T-R05).
    public enum Busy: String, Codable, Sendable, CaseIterable { case join, skip, another }
    /// Only if something changed (T-R06).
    public enum Gate: String, Codable, Sendable, CaseIterable { case always, project, anywhere }

    public var id: String
    public var project: String
    public var title: String
    public var text: String?
    public var role: String?
    public var state: State
    public var catchUp: Schedule.CatchUp
    public var busy: Busy
    public var gate: Gate
    public var variables: [RoutineVariable]
    public var env: [String]
    /// What an edit is against: the routine's revision.
    public var version: Int
    public var triggers: [RoutineTriggerWire]
    public var last: RoutineRunWire?
    /// The run that goes now, its item made and its role woken.
    public var live: RoutineRunWire?
    public var hook: RoutineHook?
    /// Done at each wake of its role, with no clock (T-R18).
    public var standing: Bool
    /// Why it cannot be given to its role now (T-R16).
    public var refused: String?

    public init(id: String, project: String, title: String, text: String? = nil, role: String? = nil, state: State = .active,
                catchUp: Schedule.CatchUp = .skip, busy: Busy = .join, gate: Gate = .always, variables: [RoutineVariable] = [],
                env: [String] = [], version: Int = 1, triggers: [RoutineTriggerWire] = [], last: RoutineRunWire? = nil,
                live: RoutineRunWire? = nil, hook: RoutineHook? = nil, standing: Bool = false, refused: String? = nil) {
        self.id = id; self.project = project; self.title = title; self.text = text; self.role = role; self.state = state
        self.catchUp = catchUp; self.busy = busy; self.gate = gate; self.variables = variables; self.env = env; self.version = version
        self.triggers = triggers; self.last = last; self.live = live; self.hook = hook; self.standing = standing; self.refused = refused
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), project: try c.decode(String.self, forKey: .project),
                  title: try c.decode(String.self, forKey: .title), text: try c.decodeIfPresent(String.self, forKey: .text),
                  role: try c.decodeIfPresent(String.self, forKey: .role), state: try c.decode(State.self, forKey: .state),
                  catchUp: try c.decodeIfPresent(Schedule.CatchUp.self, forKey: .catchUp) ?? .skip,
                  busy: try c.decodeIfPresent(Busy.self, forKey: .busy) ?? .join, gate: try c.decodeIfPresent(Gate.self, forKey: .gate) ?? .always,
                  variables: try c.decodeIfPresent([RoutineVariable].self, forKey: .variables) ?? [],
                  env: try c.decodeIfPresent([String].self, forKey: .env) ?? [], version: try c.decodeIfPresent(Int.self, forKey: .version) ?? 1,
                  triggers: try c.decodeIfPresent([RoutineTriggerWire].self, forKey: .triggers) ?? [],
                  last: try c.decodeIfPresent(RoutineRunWire.self, forKey: .last), live: try c.decodeIfPresent(RoutineRunWire.self, forKey: .live),
                  hook: try c.decodeIfPresent(RoutineHook.self, forKey: .hook), standing: try c.decodeIfPresent(Bool.self, forKey: .standing) ?? false,
                  refused: try c.decodeIfPresent(String.self, forKey: .refused))
    }

    /// Without a role it is a draft, whatever its state.
    public var isDraft: Bool { role == nil }
    /// Its own time, if it has one.
    public var schedule: RoutineTriggerWire? { triggers.first { $0.kind == "schedule" } }
}

public struct RoutineTriggerWire: Codable, Equatable, Sendable {
    public var id: String
    public var kind: String
    public var on: Bool
    public var cron: String?
    public var zone: String?
    public var next: Date?

    public init(id: String, kind: String = "schedule", on: Bool = true, cron: String? = nil, zone: String? = nil, next: Date? = nil) {
        self.id = id; self.kind = kind; self.on = on; self.cron = cron; self.zone = zone; self.next = next
    }
}

/// One firing, as the history says it.
public struct RoutineRunWire: Codable, Equatable, Sendable {
    /// What became of it: the engine's own states, and the ones its other roads add.
    public enum State: String, Codable, Sendable {
        case received, joined, skipped, running, finished, failed, refused, test, notStarted, nothingNeeded, acted, silent
    }
    public var id: String
    public var state: State
    /// When it was due, else when it came.
    public var at: Date
    public var ended: Date?
    /// Why, or what came of it.
    public var why: String?
    /// Who asked for it, when no clock did.
    public var by: String?
    public var values: [String: String]
    public var item: String?
    /// It failed, and its task went on and passed then (T-R30).
    public var passed: Date?
    /// Who caused it, up the chain, in words (T-R24): a Mac that predates it reads none.
    public var cause: String?

    public init(id: String, state: State, at: Date, ended: Date? = nil, why: String? = nil, by: String? = nil,
                values: [String: String] = [:], item: String? = nil, passed: Date? = nil, cause: String? = nil) {
        self.id = id; self.state = state; self.at = at; self.ended = ended; self.why = why; self.by = by; self.values = values; self.item = item; self.passed = passed
        self.cause = cause
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), state: try c.decode(State.self, forKey: .state), at: try c.decode(Date.self, forKey: .at),
                  ended: try c.decodeIfPresent(Date.self, forKey: .ended), why: try c.decodeIfPresent(String.self, forKey: .why),
                  by: try c.decodeIfPresent(String.self, forKey: .by), values: try c.decodeIfPresent([String: String].self, forKey: .values) ?? [:],
                  item: try c.decodeIfPresent(String.self, forKey: .item), passed: try c.decodeIfPresent(Date.self, forKey: .passed),
                  cause: try c.decodeIfPresent(String.self, forKey: .cause))
    }
}

/// Calls from outside (T-R08): the address, who is trusted, whether it is a test.
public struct RoutineHook: Codable, Equatable, Sendable {
    public enum Trust: String, Codable, Sendable, CaseIterable { case key, signature, github, fireflies, nothing }
    /// Its trigger, which a key, a test and another way of trusting are asked of.
    public var trigger: String
    public var address: String
    public var trust: Trust
    public var test: Bool
    public var lastCall: Date?
    public var refused: Int
    /// The last call received in test mode, its values.
    public var received: Date?
    public var body: String?

    public init(trigger: String = "", address: String, trust: Trust = .signature, test: Bool = false, lastCall: Date? = nil, refused: Int = 0,
                received: Date? = nil, body: String? = nil) {
        self.trigger = trigger; self.address = address; self.trust = trust; self.test = test; self.lastCall = lastCall; self.refused = refused
        self.received = received; self.body = body
    }
}

/// Finished work its agent offers to repeat (T-R19), once.
public struct RoutineOffer: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var project: String
    public var role: String
    public var title: String
    public var cron: String
    public var zone: String
    public init(id: String, project: String, role: String, title: String, cron: String, zone: String) {
        self.id = id; self.project = project; self.role = role; self.title = title; self.cron = cron; self.zone = zone
    }
}

/// One change of a routine (T-R12).
public struct RoutineChange: Codable, Equatable, Sendable {
    public var revision: Int
    public var what: String
    public var by: String
    public var at: Date
    /// Its lines, each with `+ ` or `- ` before it.
    public var lines: [String]
    public init(revision: Int, what: String, by: String, at: Date, lines: [String]) {
        self.revision = revision; self.what = what; self.by = by; self.at = at; self.lines = lines
    }
}

/// What the person asks of a machine's recurring work from the Mac. It travels
/// as `MacToNode.routine`; `lampd` does it as `lampd routine` would, with no
/// right more, and answers with the same `ask`.
public struct RoutineAction: Codable, Equatable, Sendable {
    public enum Verb: String, Codable, Sendable, CaseIterable {
        case list, history, create, reschedule, pause, resume, archive, restore, run
        case edit, back, key, test, live, trust, offer, pauseAll, resumeAll
        // Asked by the screens; a machine whose `lampd` does not do one says so in `RoutinesWire.can`.
        case stop, call
        /// The routine clock of a machine, on (`yes`) or off: the person's word (D300).
        case clock
    }
    /// The question's own name: its answer carries it.
    public var ask: String
    public var verb: Verb
    public var routine: String?
    public var draft: RoutineDraftWire?
    public var trigger: String?
    public var cron: String?
    /// The trigger's next moment as it was seen: a time that fired meanwhile is read again.
    public var seen: Date?
    public var values: [String: String]?
    public var limit: Int?
    /// The revision an edit is against, or the one it goes back to.
    public var version: Int?
    /// Who does it, for this run only, and what else it is told (T-R17).
    public var role: String?
    public var say: String?
    public var trust: RoutineHook.Trust?
    /// An offer's task, and whether it is taken.
    public var offer: String?
    public var yes: Bool?
    public var zone: String?

    public init(ask: String = UUID().uuidString, verb: Verb, routine: String? = nil, draft: RoutineDraftWire? = nil, trigger: String? = nil,
                cron: String? = nil, seen: Date? = nil, values: [String: String]? = nil, limit: Int? = nil,
                version: Int? = nil, role: String? = nil, say: String? = nil, trust: RoutineHook.Trust? = nil, offer: String? = nil, yes: Bool? = nil, zone: String? = nil) {
        self.ask = ask; self.verb = verb; self.routine = routine; self.draft = draft; self.trigger = trigger; self.cron = cron
        self.seen = seen; self.values = values; self.limit = limit; self.version = version
        self.role = role; self.say = say; self.trust = trust; self.offer = offer; self.yes = yes; self.zone = zone
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case ask, verb, routine, draft, trigger, cron, seen, values, limit, version, role, say, trust, offer, yes, zone }
    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// A field this does not know may narrow what is asked: without knowing it, nothing is done.
    public init(from decoder: Decoder) throws {
        let known = Set(CodingKeys.allCases.map(\.rawValue))
        if let odd = try decoder.container(keyedBy: AnyKey.self).allKeys.first(where: { !known.contains($0.stringValue) }) {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "a routine action does not know \(odd.stringValue)"))
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(ask: try c.decode(String.self, forKey: .ask), verb: try c.decode(Verb.self, forKey: .verb),
                  routine: try c.decodeIfPresent(String.self, forKey: .routine), draft: try c.decodeIfPresent(RoutineDraftWire.self, forKey: .draft),
                  trigger: try c.decodeIfPresent(String.self, forKey: .trigger), cron: try c.decodeIfPresent(String.self, forKey: .cron),
                  seen: try c.decodeIfPresent(Date.self, forKey: .seen), values: try c.decodeIfPresent([String: String].self, forKey: .values),
                  limit: try c.decodeIfPresent(Int.self, forKey: .limit), version: try c.decodeIfPresent(Int.self, forKey: .version),
                  role: try c.decodeIfPresent(String.self, forKey: .role), say: try c.decodeIfPresent(String.self, forKey: .say),
                  trust: try c.decodeIfPresent(RoutineHook.Trust.self, forKey: .trust), offer: try c.decodeIfPresent(String.self, forKey: .offer),
                  yes: try c.decodeIfPresent(Bool.self, forKey: .yes), zone: try c.decodeIfPresent(String.self, forKey: .zone))
    }

    /// Why it cannot be taken, or nil.
    public var problem: String? {
        if ask.isEmpty || ask.utf8.count > 64 { return "a routine action has a name of its own" }
        if let routine, !RoutineID.isOne(routine, "routine") { return "not a routine's id" }
        if let trigger, !RoutineID.isOne(trigger, "trigger") { return "not a trigger's id" }
        if let limit, !(1...500).contains(limit) { return "a history is one to five hundred lines" }
        switch verb {
        case .create:
            guard let draft else { return "nothing to make" }
            return TeamAction.isName(draft.project) ? nil : "a routine names its project by its folder's name"
        case .reschedule: return trigger == nil || cron == nil ? "a time names its trigger and its expression" : nil
        case .list, .pauseAll, .resumeAll: return nil
        case .clock: return yes == nil ? "the clock is turned on or off" : nil
        case .offer: return offer == nil || yes == nil ? "an offer names its task, and is taken or not" : nil
        case .key, .test, .live, .call: return trigger == nil ? "a call from outside is named by its trigger" : nil
        case .trust: return trigger == nil || trust == nil ? "a call from outside is trusted by something" : nil
        case .edit: return routine == nil || draft == nil || version == nil ? "an edit names its routine, what it was and what it becomes" : nil
        case .back: return routine == nil || version == nil ? "going back names the change" : nil
        default: return routine == nil ? "a routine action names its routine" : nil
        }
    }
}

/// A routine to be made: as the form holds it.
public struct RoutineDraftWire: Codable, Equatable, Sendable {
    public var project: String
    public var title: String
    public var text: String
    public var role: String?
    public var catchUp: Schedule.CatchUp
    public var variables: [RoutineVariable]
    public var env: [String]
    public var cron: String?
    public var zone: String?
    public var busy: RoutineWire.Busy
    public var gate: RoutineWire.Gate

    public init(project: String, title: String, text: String = "", role: String? = nil, catchUp: Schedule.CatchUp = .skip,
                variables: [RoutineVariable] = [], env: [String] = [], cron: String? = nil, zone: String? = nil, busy: RoutineWire.Busy = .join, gate: RoutineWire.Gate = .always) {
        self.project = project; self.title = title; self.text = text; self.role = role; self.catchUp = catchUp
        self.variables = variables; self.env = env; self.cron = cron; self.zone = zone
        self.busy = busy; self.gate = gate
    }
}

/// What came of an action, or the history it asked for.
public struct RoutineAnswer: Codable, Equatable, Sendable {
    public var ask: String
    /// Why not, in words for the person; nil when it was done.
    public var why: String?
    public var routine: String?
    /// Done in part: what is kept and what is not.
    public var kept: [String]?
    public var missing: [String]?
    public var runs: [RoutineRunWire]?
    /// There are older ones.
    public var more: Bool?
    public var changes: [RoutineChange]?
    /// A key made anew: shown once, kept by nobody here.
    public var keys: [String]?
    /// Which were paused, or put on again, all at once.
    public var moved: [String]?

    public init(ask: String, why: String? = nil, routine: String? = nil, kept: [String]? = nil, missing: [String]? = nil,
                runs: [RoutineRunWire]? = nil, more: Bool? = nil, changes: [RoutineChange]? = nil) {
        self.ask = ask; self.why = why; self.routine = routine; self.kept = kept; self.missing = missing
        self.runs = runs; self.more = more; self.changes = changes
    }
}
