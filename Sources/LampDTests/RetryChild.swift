import Foundation
import LampBoardCore
@testable import LampDKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// This binary as another process that asks for a retry, or looks: `LampDTests
/// --retry-child retry|look <home> <now> <fault> <nth> [key]`.
enum RetryChild {

    /// Counts what it was asked for, in a file every process of a check shares.
    struct Counting: UnitLauncher {
        let home: String
        func launch(_ unit: TransientUnit) -> LaunchOutcome {
            try? Store.append(Data("\(unit.name) \(unit.command.last ?? "?")\n".utf8), to: home + "/units.log")
            return .launched
        }
    }
    struct Gone: UnitControl {
        func state(_ unit: String) -> UnitState { .inactive }
        func stop(_ unit: String) -> Bool { true }
    }

    static func launched(_ p: LampDPaths) -> [String] {
        ((try? String(contentsOfFile: p.home + "/units.log", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    static func executor(_ p: LampDPaths) -> TaskExecutor {
        var ex = TaskExecutor(paths: p, launcher: Counting(home: p.home), selfPath: "/opt/lampd", windows: { _ in .none })
        ex.control = Gone()
        ex.bootId = "boot-1"
        ex.dice = { 0.5 }
        if FileManager.default.fileExists(atPath: p.home + "/brakes") { ex.brakes = Set(RetrySwitch.Brake.allCases) }
        return ex
    }

    static func main(_ args: [String]) -> Int32 {
        guard args.count > 4 else { return 64 }
        let p = StoreChild.paths(args[1])
        let now = Date(timeIntervalSince1970: Double(args[2]) ?? 0)
        WorkChild.arm(args[3], nth: Int(args[4]) ?? 1)
        switch args[0] {
        case "retry":
            let done = executor(p).retry(.init(execution: "t1", observed: "t1#1", key: args.count > 5 ? args[5] : nil), now: now)
            return done.exitCode
        case "park":
            // park <home> <now> <fault> <nth> <n>: a window at its end, read a second either side of a boundary.
            var ex = executor(p)
            let n = Int(args[5]) ?? 0
            // All begin together, and each holds its key while the others choose theirs.
            let until = Date().addingTimeInterval(30)
            while !FileManager.default.fileExists(atPath: p.home + "/go"), Date() < until { usleep(10_000) }
            TaskExecutor.afterQuotaKey = { usleep(1_000_000) }
            let reset = now.addingTimeInterval(n % 2 == 0 ? 140 : 160)
            ex.windows = { _ in .read(session: .init(percent: 91, resetsAt: reset), week: nil) }
            _ = ex.start(TaskSpec(id: "p\(n)", adapter: .command, folder: p.home, instructions: "x", command: "/bin/true"), origin: .person, now: now)
            return 0
        case "look":
            executor(p).dispatchDue(now: now, enabled: [])
            return 0
        default: return 64
        }
    }

    static func spawn(_ args: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["--retry-child"] + args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        return process
    }
}
