import Foundation
import LampBoardCore

/// The store as the service finds it when it starts, and as `doctor` says it.
/// A store that cannot be opened stops the engine — no task, no wake — and not
/// the lights: what the phone and the Mac read does not come from it.
public enum EngineHealth {

    /// Why the engine does nothing, or nil. Nothing is made where there is no store.
    public static func refusal(_ paths: LampDPaths) -> String? {
        guard Store.exists(paths) else { return nil }
        do {
            _ = try Store.open(paths)
            return nil
        } catch {
            return "\(error)"
        }
    }

    /// When the service starts: opened, read whole, and what was waiting to be
    /// written to its files written.
    static func start(_ paths: LampDPaths, executor: Bool) -> (problem: String?, said: String?) {
        guard executor || Store.exists(paths) else { return (nil, nil) }
        do {
            let store = try Store.open(paths)
            try store.check()
            let wrote = try store.flush()
            let steps = try store.appliedSteps().map(String.init).joined(separator: " ")
            return (nil, "the engine's store is whole (steps \(steps))" + (wrote > 0 ? ", \(wrote) waiting line\(wrote == 1 ? "" : "s") written" : ""))
        } catch {
            return ("\(error)", nil)
        }
    }

    public static func doctor(_ paths: LampDPaths) -> [LampDDoctor.Line] {
        guard Store.exists(paths) else { return [.init(verdict: .green, text: "the engine has no store yet: nothing has run")] }
        do {
            // It only looks: a step still to apply is the service's to apply.
            let store = try Store.open(paths, migrations: StoreMigrations.all, migrate: false)
            try store.check()
            let due = Set(StoreMigrations.all.map(\.number)).subtracting(try store.appliedSteps()).sorted()
            guard due.isEmpty else {
                return [.init(verdict: .yellow, text: "the engine's store waits for steps \(due.map(String.init).joined(separator: " ")): applied when lampd next writes to it")]
            }
            var out: [LampDDoctor.Line] = [.init(verdict: .green, text: "the engine's store is whole, steps \(try store.appliedSteps().map(String.init).joined(separator: " "))")]
            let waiting = try store.waiting()
            if waiting > 0 { out.append(.init(verdict: .yellow, text: "\(waiting) line\(waiting == 1 ? "" : "s") of the engine's wait to be written to their files")) }
            for file in try store.imports() where file.skipped > 0 {
                out.append(.init(verdict: .yellow, text: "\(file.skipped) line\(file.skipped == 1 ? "" : "s") of \(file.file) could not be read"))
            }
            return out
        } catch {
            return [.init(verdict: .red, text: "the engine does nothing: \(error)")]
        }
    }
}
