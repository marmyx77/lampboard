import Foundation
import LampBoardCore

/// A transient unit the executor asks systemd for: one run of one task.
public struct TransientUnit: Equatable, Sendable {
    public var name: String
    public var command: [String]
    public var directory: String
    public var environment: [String: String]
    /// systemd stops it past this, whatever the run does; 0 for never.
    public var maxSeconds: Int

    /// How long a unit asked to stop may take before what is left of it is killed.
    public static let stopSeconds: TimeInterval = 45
}

public enum LaunchOutcome: Equatable, Sendable {
    case launched
    case failed(String)
    /// The launcher did not answer in time: the unit may exist.
    case timedOut
}

/// Starts a unit. Injected, so that a test never reaches systemd.
public protocol UnitLauncher {
    func launch(_ unit: TransientUnit) -> LaunchOutcome
}

/// `systemd-run --user --unit lampboard-task-<id> --collect …` (D179): lampd
/// launches nothing itself; systemd runs the task, `--collect` takes the unit
/// away when it ends, and `Restart=no` keeps a failed run from coming back.
public struct SystemdRunLauncher: UnitLauncher {
    public var tool: String
    public var deadline: TimeInterval

    public static let defaultDeadline: TimeInterval = 30

    public init(tool: String, deadline: TimeInterval = defaultDeadline) {
        self.tool = tool
        self.deadline = deadline
    }

    /// Where `systemd-run` is: `LAMPD_SYSTEMD_RUN`, then the usual places.
    public static func locate(environment: [String: String]) -> String? {
        if let named = environment["LAMPD_SYSTEMD_RUN"], !named.isEmpty { return named }
        let dirs = ["/usr/bin", "/bin"] + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return dirs.map { $0 + "/systemd-run" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func arguments(_ unit: TransientUnit) -> [String] {
        var out = ["--user", "--unit", unit.name, "--collect", "--quiet",
                   "--description", "LampBoard task \(unit.name.dropFirst(TaskExecutor.unitPrefix.count))",
                   "--property=Restart=no", "--property=RuntimeMaxSec=\(unit.maxSeconds > 0 ? String(unit.maxSeconds) : "infinity")",
                   // A stop is asked of exec alone, which stops the run and writes its
                   // end; what is left when exec is gone goes at once, whatever it
                   // makes of SIGTERM.
                   "--property=KillMode=mixed", "--property=TimeoutStopSec=\(Int(TransientUnit.stopSeconds))",
                   "--working-directory=\(unit.directory)"]
        for key in unit.environment.keys.sorted() { out.append("--setenv=\(key)=\(unit.environment[key]!)") }
        return out + ["--"] + unit.command
    }

    public func launch(_ unit: TransientUnit) -> LaunchOutcome {
        do {
            let result = try Command.run(tool, Self.arguments(unit), deadline: deadline)
            if result.succeeded { return .launched }
            let said = result.output.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
            return .failed("systemd-run exited \(result.status)\(said.isEmpty ? "" : ": " + String(said.prefix(300)))")
        } catch Command.Failure.timedOut {
            return .timedOut
        } catch let failure as Command.Failure {
            return .failed(failure.explanation)
        } catch {
            return .failed("\(error)")
        }
    }
}
