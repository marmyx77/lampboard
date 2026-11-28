import Foundation
import LampBoardCore

/// The minimal executor (§13 step 6, P9): at a deadline it runs a frozen act,
/// and only that, part by part, after the rules said it may (`RegistroDeadline`).
/// Each precondition is checked again by its own command first; a part that
/// fails stops the rest. Nothing else of the plan's executor is here: no
/// agents, no adapters — the commands the act froze when it was asked.
///
/// Off unless the person turned it on (`executor` in the configuration) and
/// named the projects (`deadlines`): until then a deadline only records «held».
public enum ActRunner {

    public static let partDeadline: TimeInterval = 120

    public enum Outcome: Equatable, Sendable {
        case ran
        /// A part failed or could not run: the item goes «to check».
        case failed(String)
    }

    /// Whether a precondition holds now: its command exits 0. Without one, or
    /// when it cannot run, nil — and the act does not run.
    public static func holds(_ pre: ActPrecondition) -> Bool? {
        guard let check = pre.check else { return nil }
        guard let result = try? Command.run("/bin/sh", ["-c", check], deadline: 30) else { return nil }
        return result.status == 0
    }

    public static func run(_ act: FrozenAct) -> Outcome {
        for part in act.parts {
            guard let command = part.command else { continue }
            let directory = part.cwd.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil }
            if part.cwd != nil, directory == nil { return .failed("\(part.summary): its folder is not absolute") }
            do {
                let result = try Command.run("/bin/sh", ["-c", command], deadline: partDeadline, directory: directory)
                guard result.status == 0 else { return .failed("\(part.summary): exit \(result.status)") }
            } catch {
                return .failed("\(part.summary): \(error)")
            }
        }
        return .ran
    }
}
