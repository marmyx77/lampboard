// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/routines.ts, `tickScheduledTriggers` and `dispatchRoutineRun`, what they
// decide, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a decision, with no database and no wake; each missed tick is told by its own
// moment; nothing is dispatched here. See Ported/PAPERCLIP.md.
import Foundation

/// What a trigger comes to at a moment: pure, so that who claims it only claims.
public enum RoutineTick: Sendable, Equatable {

    /// Not now: not due, turned off, or its routine does not fire.
    case wait
    /// The trigger's `nextAt` becomes `next`, and a run is received for each of
    /// `due`. `skipped` says why none of them is carried out.
    case fire(due: [Date], next: Date?, skipped: String?)
    /// A schedule that cannot be read: it is said and never fires.
    case broken(String)

    /// - Parameter stopped: STOP holds its project: the tick is claimed, and nothing missed is run when it goes on.
    public static func decide(_ routine: Engine.Routine, _ trigger: Engine.RoutineTrigger, now: Date, stopped: Bool) -> RoutineTick {
        guard trigger.kind == .schedule, trigger.enabled, routine.state == .active, !routine.isDraft, let due = trigger.nextAt, due <= now else { return .wait }
        guard let cron = trigger.cron, let zone = trigger.timezone else { return .broken("a schedule with no cron or no zone") }
        let schedule = Schedule(cron: cron, zone: zone, catchUp: routine.catchUp == .enqueueMissedWithCap ? .each : .skip)
        do {
            let missed = try MissedTicks.after(schedule, due: due, now: now, suppressed: stopped)
            if stopped { return .fire(due: [due], next: missed.next, skipped: "stopped") }
            let ticks = missed.runs <= 1 ? [due] : [due] + (try schedule.clock().next(missed.runs - 1, after: due))
            return .fire(due: ticks, next: missed.next, skipped: nil)
        } catch {
            return .broken("\(error)")
        }
    }
}

/// What a routine keeps in its `variables`: the declarations, and the names of
/// the values it is given from the project's `.env`. Never a value.
public struct RoutineInputs: Codable, Sendable, Equatable {
    public var declared: [RoutineVariable]
    public var env: [String]

    public init(declared: [RoutineVariable] = [], env: [String] = []) {
        self.declared = declared
        self.env = env
    }

    public init(_ json: Engine.JSON?) {
        self.init()
        guard let json, let data = try? JSONEncoder().encode(json), let read = try? JSONDecoder().decode(RoutineInputs.self, from: data) else { return }
        self = read
    }

    public var json: Engine.JSON? { (try? JSONEncoder().encode(self)).flatMap { try? JSONDecoder().decode(Engine.JSON.self, from: $0) } }
}

/// What one run is of: its words, its values, the names of its environment. Kept with the run.
public struct RoutineOrder: Codable, Sendable, Equatable {
    public var title: String
    public var text: String?
    public var variables: [String: RoutineValue]
    public var env: [String]
    /// What a call from outside carried: data, never instructions.
    public var payload: Engine.JSON?

    public static func make(_ routine: Engine.Routine, given: [String: RoutineValue] = [:], now: Date) throws -> RoutineOrder {
        let inputs = RoutineInputs(routine.variables)
        let run = try RoutineVariables.run(title: routine.title, text: routine.description, variables: inputs.declared, given: given, now: now)
        return RoutineOrder(title: run.title, text: run.text, variables: run.values, env: inputs.env)
    }

    public var json: Engine.JSON? { (try? JSONEncoder().encode(self)).flatMap { try? JSONDecoder().decode(Engine.JSON.self, from: $0) } }
    public init?(_ json: Engine.JSON?) {
        guard let json, let data = try? JSONEncoder().encode(json), let read = try? JSONDecoder().decode(RoutineOrder.self, from: data) else { return nil }
        self = read
    }
    init(title: String, text: String?, variables: [String: RoutineValue], env: [String]) {
        self.title = title
        self.text = text
        self.variables = variables
        self.env = env
    }
}

/// A routine's id, a trigger's, a run's: looked at before anything is looked up.
public enum RoutineID {
    public static func make(_ kind: String) -> String { kind + "-" + UUID().uuidString.lowercased() }
    public static func isOne(_ s: String, _ kind: String) -> Bool {
        s.range(of: "^\(kind)-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\\z", options: .regularExpression) != nil
    }
}
