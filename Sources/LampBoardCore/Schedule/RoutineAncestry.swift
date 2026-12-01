// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/task-creation-provenance.ts (`readTaskCreationProvenance`) at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: over a routine's runs, the engine's runs that
// asked for them and the work those runs did; a walk of one line, not of a graph. See Ported/PAPERCLIP.md.
import Foundation

/// Who caused a routine's run (T-R24): the run of a role that called it, the routine that made
/// the work that role was doing, and so on up to a person, a clock or a caller from outside.
/// Known only when every link is there: one missing, met twice, or past the bounds is unknown.
public enum RoutineAncestry {

    // theirs: task-creation-provenance.ts MAX_DEPTH and MAX_QUERIES at dadbc495
    public static let maxDepth = 16
    public static let maxReads = 32

    /// What the store says of one routine run.
    public struct Fired: Equatable, Sendable {
        public var routine: String
        public var title: String
        /// The engine's run that asked for it, as its token said.
        public var causedBy: String?
        /// `schedule`, `manual`, `api`, `webhook`, `standing`.
        public var source: String
        public var by: String
        public init(routine: String, title: String, causedBy: String?, source: String, by: String) {
            (self.routine, self.title, self.causedBy, self.source, self.by) = (routine, title, causedBy, source, by)
        }
    }

    /// What the store says of an engine's run.
    public struct Ran: Equatable, Sendable {
        public var project: String?
        public var role: String?
        /// The work it did, when it did one piece.
        public var item: String?
        public init(project: String?, role: String?, item: String?) { (self.project, self.role, self.item) = (project, role, item) }
    }

    /// The reads it may make; one that throws leaves the chain unknown, never shorter.
    public struct Reads {
        public var fired: (String) throws -> Fired?
        public var ran: (String) throws -> Ran?
        /// The routine run that made a piece of work.
        public var madeBy: (String) throws -> String?
        public init(fired: @escaping (String) throws -> Fired?, ran: @escaping (String) throws -> Ran?, madeBy: @escaping (String) throws -> String?) {
            (self.fired, self.ran, self.madeBy) = (fired, ran, madeBy)
        }
    }

    public struct Step: Codable, Equatable, Sendable {
        public var routineRun: String
        public var routine: String
        public var title: String
        /// The run that asked for it, and whose it is.
        public var run: String?
        public var who: String?
    }

    public struct Chain: Codable, Equatable, Sendable {
        /// Every link was there, to the first cause.
        public var known: Bool
        /// The routine run itself first, then each that made the work of the one before's caller.
        public var steps: [Step]
        /// The routines on the way, sorted (theirs: `routineIds`).
        public var routines: [String]
        /// The first cause, when known: the person, a clock, a caller from outside.
        public var root: String?
    }

    // theirs: task-creation-provenance.ts#readTaskCreationProvenance at dadbc495
    public static func of(_ routineRun: String, _ reads: Reads) -> Chain {
        var count = 0
        // nil: past the bounds, or the store could not say.
        func read<T>(_ f: () throws -> T?) -> T?? {
            guard count < maxReads else { return .none }
            count += 1
            do { return .some(try f()) } catch { return .none }
        }
        var steps: [Step] = [], seen: Set<String> = [], current = routineRun, known = false, root: String?
        while true {
            guard steps.count < maxDepth, seen.insert(current).inserted else { break }
            guard case .some(let found) = read({ try reads.fired(current) }), let fired = found else { break }
            var step = Step(routineRun: current, routine: fired.routine, title: fired.title, run: fired.causedBy, who: nil)
            guard let caller = fired.causedBy else {
                steps.append(step)
                // An agent's ask with no run token said is nobody's for sure (theirs: `source === "api"`).
                if fired.source != "api" { known = true; root = rootWords(fired) }
                break
            }
            guard case .some(let r) = read({ try reads.ran(caller) }), let ran = r else { steps.append(step); break }
            let who = [ran.project, ran.role].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "/")
            step.who = who.isEmpty ? nil : who
            steps.append(step)
            guard let item = ran.item else { known = true; root = "\(step.who ?? "a run")'s own work"; break }
            guard case .some(let m) = read({ try reads.madeBy(item) }) else { break }
            guard let next = m else { known = true; root = "\(step.who ?? "a run")'s work, not a routine's"; break }
            current = next
        }
        return Chain(known: known, steps: steps, routines: Array(Set(steps.map(\.routine))).sorted(), root: known ? root : nil)
    }

    static func rootWords(_ fired: Fired) -> String {
        switch fired.source {
        case "schedule": return "its schedule"
        case "webhook": return "a call from outside"
        case "standing": return "its role's wake"
        default: return fired.by == "you" || fired.by.isEmpty ? "you" : fired.by
        }
    }

    /// The line under a run on its routine's page; nil when no run asked for it.
    public static func words(_ chain: Chain) -> String? {
        guard let first = chain.steps.first, let run = first.run else { return nil }
        var out = "Caused by \(first.who.map { "\($0)'s run" } ?? "the run") \(run)"
        for step in chain.steps.dropFirst() {
            out += ", working on what «\(step.title)» made"
            if let run = step.run { out += " for \(step.who.map { "\($0)'s run" } ?? "the run") \(run)" }
        }
        out += chain.known ? (chain.root.map { "; first cause: \($0)" } ?? "") : "; before that, unknown"
        return out
    }
}
