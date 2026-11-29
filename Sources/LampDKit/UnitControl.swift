import Foundation
import LampBoardCore

/// What systemd says of a run's unit. «Not active» is proof that nothing of it
/// is alive (its control group goes with it); no answer is no proof.
public enum UnitState: Equatable, Sendable {
    case active(invocation: String?)
    case inactive
    case unknown
}

/// Looks at a unit and stops it. Injected, so that a test never reaches systemd.
public protocol UnitControl {
    func state(_ unit: String) -> UnitState
    /// Asks for the unit to be stopped and waits for systemd's answer. False when there was none.
    func stop(_ unit: String) -> Bool
    /// Asks for it and does not wait.
    func ask(_ unit: String) -> Bool
}

extension UnitControl {
    public func ask(_ unit: String) -> Bool { stop(unit) }
}

/// No systemd at hand: nothing can be proven.
public struct NoUnitControl: UnitControl {
    public init() {}
    public func state(_ unit: String) -> UnitState { .unknown }
    public func stop(_ unit: String) -> Bool { false }
}

public struct SystemctlControl: UnitControl {
    public var tool: String
    public var deadline: TimeInterval

    public init(tool: String, deadline: TimeInterval = TransientUnit.stopSeconds + 10) {
        self.tool = tool
        self.deadline = deadline
    }

    /// Where `systemctl` is: `LAMPD_SYSTEMCTL`, then the usual places.
    public static func locate(environment: [String: String]) -> String? {
        if let named = environment["LAMPD_SYSTEMCTL"], !named.isEmpty { return named }
        let dirs = ["/usr/bin", "/bin"] + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return dirs.map { $0 + "/systemctl" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public func state(_ unit: String) -> UnitState {
        guard let result = try? Command.run(tool, ["--user", "show", "--property=LoadState,ActiveState,InvocationID", unit], deadline: 10),
              result.succeeded else { return .unknown }
        return Self.read(result.output)
    }

    /// `LoadState=…`, `ActiveState=…`, `InvocationID=…`, in any order. A unit
    /// that was collected is `not-found` and `inactive`.
    public static func read(_ text: String) -> UnitState {
        var said: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "=") else { continue }
            said[String(line[..<equals])] = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        switch said["ActiveState"] {
        case "inactive", "failed": return .inactive
        case .some(let state) where !state.isEmpty:
            // active, activating, deactivating, reloading, maintenance: something of it may be alive.
            return .active(invocation: said["InvocationID"].flatMap { $0.isEmpty ? nil : $0 })
        default: return .unknown
        }
    }

    public func stop(_ unit: String) -> Bool {
        ((try? Command.run(tool, ["--user", "stop", unit], deadline: deadline))?.succeeded) ?? false
    }
}

extension SystemctlControl {
    public func ask(_ unit: String) -> Bool { ((try? Command.run(tool, ["--user", "stop", "--no-block", unit], deadline: 10))?.succeeded) ?? false }
}

/// This boot of the machine, in the kernel's words: a pid or a unit of another
/// boot is gone.
public enum BootId {
    public static func current() -> String? {
        (try? String(contentsOfFile: "/proc/sys/kernel/random/boot_id", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
