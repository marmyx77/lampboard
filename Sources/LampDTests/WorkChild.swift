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

/// This binary as another process, for a run that is killed: `LampDTests --work-child
/// look|exec <home> …`. Its units are processes of their own, with a file each for
/// systemd; its agent writes down what it was given to read when it answers.
enum WorkChild {

    /// Gone, or a zombie nobody has read.
    static func dead(_ pid: Int) -> Bool {
        guard let text = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8), let close = text.lastIndex(of: ")") else { return true }
        return text[text.index(after: close)...].split(separator: " ").first == "Z"
    }

    static func paths(_ home: String) -> LampDPaths { StoreChild.paths(home) }
    static func units(_ home: String) -> String { home + "/units" }

    /// systemd, as files: a unit is alive while its process is.
    struct Control: UnitControl {
        let home: String
        func state(_ unit: String) -> UnitState {
            guard let text = try? String(contentsOfFile: units(home) + "/" + unit, encoding: .utf8) else { return .inactive }
            let parts = text.split(separator: " ")
            guard parts.count == 2, let pid = Int(parts[0]) else { return .inactive }
            return SessionBoxes.startTime(pid: pid) == String(parts[1]) && !WorkChild.dead(pid) ? .active(invocation: nil) : .inactive
        }
        func stop(_ unit: String) -> Bool { false }
    }

    /// A unit started as a process of this binary, detached; `fault` is where it is killed.
    struct Launcher: UnitLauncher {
        let home: String
        let fault: String
        let now: Double
        func launch(_ unit: TransientUnit) -> LaunchOutcome {
            guard let id = unit.command.firstIndex(of: "--id").map({ unit.command[$0 + 1] }), let n = unit.command.last else { return .failed("no id") }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            process.arguments = ["--work-child", "exec", home, id, n, "\(now)", fault, unit.name]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return .failed("no process") }
            // As systemd knows it from the first moment.
            let pid = Int(process.processIdentifier)
            let mark = "\(pid) \(SessionBoxes.startTime(pid: pid) ?? "?")"
            try? AtomicFile.write(Data(mark.utf8), to: units(home) + "/" + unit.name)
            return .launched
        }
    }

    /// The agent: what it was given to read, kept when it answers.
    struct Agent: TaskProcess {
        let home: String
        let run: String
        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            let spec = try TaskContract.decoder.decode(TaskSpec.self, from: invocation.input)
            let items = spec.instructions.components(separatedBy: "\n").filter { $0.hasPrefix("- ") && !$0.hasPrefix("- for") && !$0.hasPrefix("- only") }
                .compactMap { $0.dropFirst(2).split(separator: " ").first.map(String.init) }
            try? Store.append(Data("\(run) \(items.joined(separator: ","))\n".utf8), to: home + "/read.log")
            // A race of its own: while it works, nobody else of its role, nor of its items, may (`WorkCrashSuite`).
            if FileManager.default.fileExists(atPath: home + "/slow") { WorkChild.hold(home: home, run: run, keys: ["role"] + items.map { "item-" + $0 }) }
            return TaskProcessOutput(status: 0, stdout: ExecutorSuite.answer(spec.id, text: items.isEmpty ? "Seen." : items.map { "NOTE \($0): seen" }.joined(separator: "\n")) + "\n", stderr: "")
        }
    }

    /// Each key held for the time a real run takes; one already held is two at once, and is written down.
    static func hold(home: String, run: String, keys: [String]) {
        var mine: [String] = []
        for key in keys {
            let path = home + "/busy-" + key
            let fd = open(path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
            if fd < 0 { try? Store.append(Data("\(run) \(key)\n".utf8), to: home + "/overlap.log") } else { close(fd); mine.append(path) }
        }
        // Long enough that the next round's looks come while it works.
        usleep(1_500_000)
        for path in mine { unlink(path) }
    }

    static func arm(_ point: String, nth: Int = 1) {
        var left = nth
        func reached() { left -= 1; if left <= 0 { kill(getpid(), SIGKILL) } }
        if let fault = WorkFault(rawValue: point) { WorkFault.at = { if $0 == fault { reached() } } }
        if let fault = RecoveryFault(rawValue: point) { RecoveryFault.at = { if $0 == fault { reached() } } }
        if let fault = StoreFault(rawValue: point) { StoreFault.at = { if $0 == fault { reached() } } }
    }

    static func executor(_ p: LampDPaths, _ launcher: UnitLauncher) -> TaskExecutor {
        var ex = TaskExecutor(paths: p, launcher: launcher, selfPath: "/opt/lampd", windows: { _ in .none })
        ex.control = Control(home: p.home)
        ex.bootId = "boot-1"
        // The brakes a check says are there (`WorkCrashSuite`, with the switch on).
        if FileManager.default.fileExists(atPath: p.home + "/brakes") { ex.brakes = Set(RetrySwitch.Brake.allCases); RecoveryDesk.allowance = RecoverySuite.hourly }
        return ex
    }

    static func main(_ args: [String]) -> Int32 {
        let p = paths(args[1])
        switch args[0] {
        case "look":
            // look <home> <now> <item|-> <fault> <nth> <fault of the unit>
            let now = Date(timeIntervalSince1970: Double(args[2]) ?? 0)
            arm(args[4], nth: Int(args[5]) ?? 1)
            if args[3] != "-" {
                WorkFault.reach(.cause)
                WorkF.item(p, args[3], at: now)
            }
            let waker = TeamWaker(paths: p, executor: executor(p, Launcher(home: p.home, fault: args[6], now: (Double(args[2]) ?? 0) + 5)))
            waker.start(now: now, enabled: ["shop"], teams: TeamsConfig.load(p.teamsFile), stopped: false)
            return 0
        case "exec":
            // exec <home> <id> <n> <now> <fault> <unit>
            // Alive as a unit before anything: the launcher writes the same.
            let mark = "\(getpid()) \(SessionBoxes.startTime(pid: Int(getpid())) ?? "?")"
            try? AtomicFile.write(Data(mark.utf8), to: units(p.home) + "/" + args[6])
            arm(args[5])
            let ex = executor(p, NoLauncher())
            _ = ex.exec(id: args[2], run: Int(args[3]) ?? 0, process: Agent(home: p.home, run: "\(args[2])#\(args[3])"), claude: nil, home: p.home,
                        now: { Date(timeIntervalSince1970: Double(args[4]) ?? 0) })
            return 0
        case "op":
            // op <home> <now> <what> <fault> <nth> [args…]: one write of a person's or a run's, killed where it says; held at the gate when there is one.
            while FileManager.default.fileExists(atPath: p.home + "/gate") { usleep(500) }
            let now = Date(timeIntervalSince1970: Double(args[2]) ?? 0)
            arm(args[4], nth: Int(args[5]) ?? 1)
            let rest = Array(args.dropFirst(6))
            var code: Int32 = 0
            switch args[3] {
            case "person": code = WorkCommand.run(rest, paths: p, caller: .person, now: now).code
            case "run": code = WorkCommand.run(Array(rest.dropFirst()), paths: p, caller: .run(id: rest[0], project: "shop", role: "qa"), now: now).code
            case "timers": _ = try? Store.open(p, now: { now }).write { try WakeRound.timers($0, teams: TeamsConfig.load(p.teamsFile), enabled: ["shop"]) }
            case "causes":
                let state = RegistroStore(paths: p).state()
                _ = try? TaskLedger(paths: p).transact(now: now) { try WakeRound.causes($0, state, teams: TeamsConfig.load(p.teamsFile), enabled: ["shop"], automatic: true) }
            default: return 64
            }
            try? Store.append(Data("\(code)\n".utf8), to: p.home + "/op.log")
            return code
        case "take":
            // take <home> <now> <item> <run>: one of many that ask at once.
            while !FileManager.default.fileExists(atPath: p.home + "/go") { usleep(500) }
            let parts = args[4].split(separator: "#")
            guard let run = (try? Store.open(p).read { try $0.get(Engine.Run.self, args[4]) }) ?? nil, parts.count == 2 else { return 70 }
            let said = WorkCommand.run(["take", "--item", args[3]], paths: p, caller: .run(id: run.id, project: run.project ?? "", role: run.role ?? ""),
                                       now: Date(timeIntervalSince1970: Double(args[2]) ?? 0))
            try? Store.append(Data("\(run.id) \(said.code)\n".utf8), to: p.home + "/took.log")
            return said.code
        case "courier":
            // courier <home> <now> <fault>
            arm(args[3])
            _ = AnswerCourier(paths: p).run(now: Date(timeIntervalSince1970: Double(args[2]) ?? 0))
            return 0
        default:
            return 64
        }
    }

    static func spawn(_ args: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["--work-child"] + args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        return process
    }
}
