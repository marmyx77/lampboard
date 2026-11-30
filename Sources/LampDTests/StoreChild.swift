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

/// This very binary run again as another process, for what one process cannot
/// prove: a `kill -9` in the middle of a write, two writers on one file, a disk
/// that fills. `LampDTests --store-child <verb> <home> …`.
enum StoreChild {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func paths(_ home: String) -> LampDPaths {
        LampDPaths(home: home, stateDirectory: home + "/state", configDirectory: home + "/config", runtimeDirectory: home + "/run")
    }

    static func spec(_ id: String) -> TaskSpec {
        TaskSpec(id: id, adapter: .command, folder: "/srv/shop", instructions: "Tidy \(id).", command: "/opt/adapter")
    }

    static func task(_ id: String) -> TaskRecord {
        TaskRecord(id: id, spec: spec(id), origin: .auto, team: .init(project: "shop", role: "ceo"), status: .ready, at: t0)
    }

    static func run(_ id: String, _ phase: TaskRunRecord.Phase = .started, n: Int = 1) -> TaskRunRecord {
        TaskRunRecord(task: id, run: n, unit: "lampboard-task-\(id)", phase: phase, at: t0, account: "command:adapter")
    }

    static func event(_ id: String) -> RegistroEvent { RegistroEvent(at: t0, .freeMessage(session: id)) }

    /// One transaction of four rows and three posted lines.
    static func write(_ store: Store, _ id: String) throws {
        try store.write { tx in
            try tx.write(task(id))
            try tx.write(run(id), by: "child")
            try tx.insert(Engine.Wake(id: id, project: "shop", role: "ceo", source: .automation, reason: "test", actorKind: "lampd", actor: "child", at: t0))
            try tx.post(event(id))
            try tx.post(String(decoding: try TaskLedger.encoder.encode(task(id)), as: UTF8.self), to: .tasks)
            try tx.post(String(decoding: try TaskLedger.encoder.encode(run(id)), as: UTF8.self), to: .taskRuns)
        }
        try store.flush()
    }

    static func say(_ text: String) {
        var bytes = Array((text + "\n").utf8)
        _ = posixWrite(1, &bytes, bytes.count)
    }

    static func main(_ args: [String]) -> Int32 {
        let home = args[1], p = paths(home)
        func n(_ i: Int) -> Int { Int(args[i]) ?? 0 }
        do {
            switch args[0] {
            case "write":
                // write <home> <prefix> <from> <count> [fault] [nth]
                if args.count > 5, let fault = StoreFault(rawValue: args[5]) {
                    var left = n(6)
                    StoreFault.at = { point in
                        guard point == fault else { return }
                        left -= 1
                        if left <= 0 { kill(getpid(), SIGKILL) }
                    }
                }
                let store = try Store.open(p)
                for i in n(3)..<(n(3) + n(4)) {
                    try write(store, "\(args[2])-\(i)")
                    say("done \(args[2])-\(i)")
                }
            case "race":
                // race <home> <event> <count>: the runs r0…, all seen running.
                let began = Date()
                let store: Store
                do { store = try Store.open(p) } catch { say("error open after \(Date().timeIntervalSince(began)) s: \(error)"); return 1 }
                guard let event = RunState.Event(rawValue: args[2]) else { return 64 }
                _ = FileManager.default.createFile(atPath: home + "/ready-" + args[2], contents: nil)
                while !FileManager.default.fileExists(atPath: home + "/go") { usleep(200) }
                // From the two ends, to meet in the middle: each wins its first, whatever the
                // machine's load, and the runs where they meet are raced for.
                let other = args[2] == "stop" ? "exited" : "stop", count = n(3)
                for (k, i) in (args[2] == "stop" ? Array(0..<count) : Array((0..<count).reversed())).enumerated() {
                    // Each at its own pace: neither has the file to itself. «hot»: as fast as it can.
                    if args.count < 5 { usleep(UInt32.random(in: 0...3000)) }
                    let asked = Date()
                    let out: MoveOutcome<Engine.Run>
                    do { out = try store.write { try $0.move(Engine.Run.self, "r\(i)#1", seen: .running, event: event, by: args[2]) } } catch {
                        say("error write \(k) after \(Date().timeIntervalSince(asked)) s: \(error)"); return 1
                    }
                    switch out {
                    case .moved: say("won \(i)")
                    case .lost: say("lost \(i)")
                    default: say("odd \(i) \(out)")
                    }
                    // A state, not a time: the other has made its first move too.
                    if k == 0, args.count < 5 {
                        _ = FileManager.default.createFile(atPath: home + "/moved-" + args[2], contents: nil)
                        let end = Date().addingTimeInterval(120)
                        while !FileManager.default.fileExists(atPath: home + "/moved-" + other), Date() < end { usleep(500) }
                    }
                }
            case "spend":
                // spend <home> <run> <largest line>: lines until its caps stop it; what it read.
                let largest = n(3)
                var fed = 0, k = 0
                let process = BudgetedProcess(BudgetAttackCircuitSuite.Feeder { line in
                    // Its first slice is taken: all of them begin together.
                    _ = FileManager.default.createFile(atPath: home + "/ready-" + args[2], contents: nil)
                    for _ in 0..<6000 where !FileManager.default.fileExists(atPath: home + "/go") { usleep(10_000) }
                    while k < 100_000 {
                        let size = Int.random(in: 1...largest)
                        fed += size; k += 1
                        if line(String(CostCircuit.spent("m-\(args[2])-\(k)", size).dropFirst("printf '%s\\n' '".count).dropLast())) { return }
                    }
                }, paths: p, run: args[2], windows: { _, _ in nil }, every: 3600, patience: 2)
                let out = try process.run(TaskInvocation(tool: "x", arguments: [], directory: "/", environment: [:], input: Data()), deadline: 0) { _ in false }
                if out.stdout.isEmpty, !out.stderr.isEmpty, k == 0 { say("refused \(out.stderr)") }
                say("fed \(fed) lines \(k)")
            case "full":
                // full <home> <prefix> <bytes>: this process may not write past them.
                var limit = rlimit(rlim_cur: rlim_t(n(3)), rlim_max: rlim_t(n(3)))
                signal(SIGXFSZ, SIG_IGN)
                #if canImport(Glibc)
                _ = setrlimit(__rlimit_resource_t(UInt32(RLIMIT_FSIZE.rawValue)), &limit)
                #else
                _ = setrlimit(RLIMIT_FSIZE, &limit)
                #endif
                fill(try Store.open(p), args[2])
            case "fill":
                // fill <home> <prefix>: until the disk is full.
                fill(try Store.open(p), args[2])
            case "import":
                // import <home> <nth>: killed at that line of the files of before.
                var left = n(2)
                StoreFault.at = { point in
                    guard point == .importHalf else { return }
                    left -= 1
                    if left == 0 { kill(getpid(), SIGKILL) }
                }
                try TaskLedger(paths: p).write()
            case "migrate":
                // migrate <home> [fault]: the contract and two steps more.
                if args.count > 2, let fault = StoreFault(rawValue: args[2]) {
                    StoreFault.at = { if $0 == fault { kill(getpid(), SIGKILL) } }
                }
                _ = try Store.open(p, migrations: StoreMigrations.all + StoreSuite.later)
                say("migrated")
            default:
                return try CostChild.run(args, p)
            }
            return 0
        } catch {
            say("error \(error)")
            return 1
        }
    }

    static func fill(_ store: Store, _ prefix: String) {
        for i in 0..<100_000 {
            do {
                try write(store, "\(prefix)-\(i)")
                say("done \(prefix)-\(i)")
            } catch let error as StoreError {
                say(error.isFull ? "full" : "error \(error)")
                return
            } catch {
                // The lines' file filled first: committed, and waiting in the outbox.
                say("lines \(error)")
                return
            }
        }
    }

    // MARK: from the suite

    /// Runs this binary as a child; what it said, and how it ended (128 + the signal).
    static func spawn(_ args: [String], start: (Process) -> Void = { _ in }) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0].hasPrefix("/") ? CommandLine.arguments[0]
            : FileManager.default.currentDirectoryPath + "/" + CommandLine.arguments[0])
        process.arguments = ["--store-child"] + args
        process.standardOutput = Pipe()
        process.standardError = FileHandle.nullDevice
        start(process)
        try? process.run()
        return process
    }

    static func finish(_ process: Process) -> (said: [String], status: Int32, signalled: Bool) {
        let data = (process.standardOutput as? Pipe)?.fileHandleForReading.readDataToEndOfFile() ?? Data()
        process.waitUntilExit()
        return (String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init), process.terminationStatus,
                process.terminationReason == .uncaughtSignal)
    }
}
