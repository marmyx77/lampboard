// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// server/src/services/process-loss-diagnostics.ts (`buildProcessLossDiagnostic`,
// `readProcessLossDiagnostic`), server/src/services/server-replacement-interruption.ts
// `isServerReplacementInterruption`, server/src/services/recovery/owner-gone-attestation.ts
// (a confirmation bound to the record's version). MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the machine's boot in place of a server's; a run's row in place of any kind of
// record. See Ported/PAPERCLIP.md.
import Foundation

/// What is known of a run whose process is gone (E-R10): said as seen, never as a guess of why.
public struct ProcessLoss: Codable, Sendable, Equatable {

    public enum Check: String, Codable, Sendable, CaseIterable {
        case notObservedAlive = "not_observed_alive"
        case notChecked = "not_checked"
        case noIdentifiers = "no_identifiers"
    }

    public static let maxAge: TimeInterval = 7 * 86_400

    public var pidRecorded: Bool
    public var groupRecorded: Bool
    public var localCheck: Check
    public var retryEligible: Bool
    public var runPredatesObserver: Bool?
    /// The machine was started again since: its end is not its own fault.
    public var controllerReplaced: Bool?
    public var lastOutputAge: TimeInterval?
    public var observerUptime: TimeInterval?

    static func age(_ now: Date, _ then: Date?) -> TimeInterval? {
        guard let then else { return nil }
        let elapsed = now.timeIntervalSince(then)
        return elapsed.isFinite && elapsed >= 0 && elapsed <= maxAge ? elapsed : nil
    }

    // theirs: server/src/services/process-loss-diagnostics.ts#buildProcessLossDiagnostic at dadbc495
    public init(startedAt: Date?, lastOutputAt: Date?, pid: Int?, group: Int?, now: Date, observerStartedAt: Date?, checked: Bool, retryEligible: Bool, controllerReplaced: Bool? = nil) {
        pidRecorded = (pid ?? 0) != 0
        groupRecorded = (group ?? 0) != 0
        localCheck = !pidRecorded && !groupRecorded ? .noIdentifiers : checked ? .notObservedAlive : .notChecked
        self.retryEligible = retryEligible
        self.controllerReplaced = controllerReplaced
        let observer = observerStartedAt.flatMap { $0.timeIntervalSince1970.isFinite && $0 <= now ? $0 : nil }
        if let observer, let startedAt, startedAt <= now { runPredatesObserver = startedAt < observer }
        lastOutputAge = Self.age(now, lastOutputAt)
        observerUptime = Self.age(now, observer)
    }

    /// What was kept, read as anybody could have written it: closed labels, truths and ages.
    // theirs: server/src/services/process-loss-diagnostics.ts#readProcessLossDiagnostic at dadbc495
    public static func read(_ value: Engine.JSON?) -> [String: Engine.JSON] {
        guard case .object(let fields)? = value else { return [:] }
        var out: [String: Engine.JSON] = [:]
        for key in ["pidRecorded", "groupRecorded", "retryEligible", "runPredatesObserver", "controllerReplaced"] {
            if case .bool(let truth)? = fields[key] { out[key] = .bool(truth) }
        }
        if case .string(let word)? = fields["localCheck"], Check(rawValue: word) != nil { out["localCheck"] = .string(word) }
        for key in ["lastOutputAge", "observerUptime"] {
            if case .number(let n)? = fields[key], n.isFinite, n >= 0, n <= maxAge { out[key] = .number(n) }
        }
        return out
    }

    public var json: Engine.JSON {
        var out: [String: Engine.JSON] = ["pidRecorded": .bool(pidRecorded), "groupRecorded": .bool(groupRecorded), "localCheck": .string(localCheck.rawValue), "retryEligible": .bool(retryEligible)]
        if let runPredatesObserver { out["runPredatesObserver"] = .bool(runPredatesObserver) }
        if let controllerReplaced { out["controllerReplaced"] = .bool(controllerReplaced) }
        if let lastOutputAge { out["lastOutputAge"] = .number(lastOutputAge) }
        if let observerUptime { out["observerUptime"] = .number(observerUptime) }
        return .object(out)
    }

    /// A run that ended only because its machine did: no try of its own is spent (E-R12).
    // theirs: server/src/services/server-replacement-interruption.ts#isServerReplacementInterruption at dadbc495
    public static func endedByRestart(state: RunState, code: String?, diagnostic: [String: Engine.JSON], runBoot: String?, boot: String?) -> Bool {
        if state == .interrupted { return true }
        guard state == .failed, code == "process_lost" else { return false }
        if case .bool(let replaced)? = diagnostic["controllerReplaced"] { return replaced }
        if let runBoot, let boot { return runBoot != boot }
        if case .bool(true)? = diagnostic["runPredatesObserver"] { return true }
        return false
    }
}

/// The question asked of the person about a run nobody can prove (E-R25): once for a version
/// of the row. An answer to another version says nothing of this one.
public struct OwnerQuestion: Equatable, Sendable {
    public var run: String
    public var version: Int
    public init(run: String, version: Int) { self.run = run; self.version = version }

    public static let stopped = "stopped"
    public static let working = "working"
    public var key: String { "recovery:owner:\(run)@\(version)" }

    public enum Answer: Equatable, Sendable { case confirmed, stillWorking, stale, notNeeded, refusedAlive }

    // theirs: server/src/services/recovery/owner-gone-attestation.ts#confirmOwnerGone at dadbc495
    /// - Parameters:
    ///   - version: the row's now; nil when it has ended by another road.
    ///   - alive: something of the run is seen on this machine.
    public func answer(_ option: String, version now: Int?, alive: Bool) -> Answer {
        guard let now else { return .notNeeded }
        guard now == version else { return .stale }
        guard option == Self.stopped else { return .stillWorking }
        return alive ? .refusedAlive : .confirmed
    }
}
