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
                // race <home> <event> <count>: the runs r0…, all seen running. Both processes pass a
                // barrier at each; then, in turn, both go at once, or one holds the file until
                // the other has come to it, and so wins.
                let began = Date()
                let store: Store
                do { store = try Store.open(p) } catch { say("error open after \(Date().timeIntervalSince(began)) s: \(error)"); return 1 }
                guard let event = RunState.Event(rawValue: args[2]) else { return 64 }
                // «hot» (p-hire): one process alone, as fast as it can, against the suite's own writes.
                let me = args[2], other = me == "stop" ? "exited" : "stop", hot = args.count >= 5
                func mark(_ what: String, _ i: Int) { _ = FileManager.default.createFile(atPath: "\(home)/\(what)-\(me)-\(i)", contents: nil) }
                func wait(_ what: String, _ i: Int) -> Bool {
                    for _ in 0..<600_000 {
                        if FileManager.default.fileExists(atPath: "\(home)/\(what)-\(other)-\(i)") { return true }
                        usleep(200)
                    }
                    return false
                }
                nonisolated(unsafe) var holds: Int?
                StoreFault.at = { point in
                    guard point == .begun, let i = holds else { return }
                    holds = nil
                    mark("in", i)
                    if !wait("asks", i) { say("odd \(i) nobody asked") }
                    usleep(1000)
                }
                if hot {
                    _ = FileManager.default.createFile(atPath: home + "/ready-" + me, contents: nil)
                    while !FileManager.default.fileExists(atPath: home + "/go") { usleep(200) }
                }
                for i in 0..<n(3) {
                    if !hot {
                        mark("at", i)
                        guard wait("at", i) else { say("odd \(i) alone"); return 1 }
                        if StoreChild.leads(i) == me { holds = i } else if StoreChild.leads(i) == other {
                            guard wait("in", i) else { say("odd \(i) not held"); return 1 }
                            mark("asks", i)
                        }
                    }
                    let asked = Date()
                    let out: MoveOutcome<Engine.Run>
                    do { out = try store.write { try $0.move(Engine.Run.self, "r\(i)#1", seen: .running, event: event, by: me) } } catch {
                        say("error write \(i) after \(Date().timeIntervalSince(asked)) s: \(error)"); return 1
                    }
                    switch out {
                    case .moved: say("won \(i)")
                    case .lost: say("lost \(i)")
                    default: say("odd \(i) \(out)")
                    }
                }
            case "decide":
                // decide <home> <item> [kill|pause] [fault] [nth]: a choice's effects, stopped at that point.
                let home = LampDPaths.current(environment: ["HOME": args[1], "LAMPBOARD_HOME": args[1]])
                if args.count > 4, let fault = StoreFault(rawValue: args[4]) {
                    var left = n(5)
                    let pause = args[3] == "pause"
                    StoreFault.at = { point in
                        guard point == fault else { return }
                        left -= 1
                        guard left == 0 else { return }
                        if !pause { kill(getpid(), SIGKILL) }
                        _ = FileManager.default.createFile(atPath: args[1] + "/paused", contents: nil)
                        while !FileManager.default.fileExists(atPath: args[1] + "/release") { usleep(2000) }
                    }
                }
                let done = try DecisionDesk(paths: home, environment: [:]).run(args[2], now: Date())
                say("ran \(done.map { $0.state.rawValue } ?? "nothing")")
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
            case "migrate-to":
                // migrate-to <home> <number> [fault]: the steps up to one, killed in the last of them.
                let steps = StoreMigrations.all.filter { $0.number <= n(2) }
                if args.count > 3, let fault = StoreFault(rawValue: args[3]) {
                    StoreFault.at = { if $0 == fault { kill(getpid(), SIGKILL) } }
                }
                _ = try Store.open(p, migrations: steps)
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
        // Not started, it says nothing, and is not waited for.
        if (try? process.run()) == nil { (process.standardOutput as? Pipe)?.fileHandleForWriting.closeFile() }
        return process
    }

    /// Who holds the file at a run of the race; nil when both go at once.
    static func leads(_ i: Int) -> String? { i % 3 == 0 ? nil : i % 3 == 1 ? "stop" : "exited" }

    /// Read until it has said this many lines: a written mark, and never a time.
    static func until(_ process: Process, says lines: Int) -> [String] {
        guard let handle = (process.standardOutput as? Pipe)?.fileHandleForReading else { return [] }
        var data = Data()
        while data.filter({ $0 == 10 }).count < lines {
            let more = handle.availableData
            guard !more.isEmpty else { break }
            data.append(more)
        }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    static func finish(_ process: Process) -> (said: [String], status: Int32, signalled: Bool) {
        let data = (process.standardOutput as? Pipe)?.fileHandleForReading.readDataToEndOfFile() ?? Data()
        guard process.processIdentifier > 0 else { return ([], -1, false) }
        process.waitUntilExit()
        return (String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init), process.terminationStatus,
                process.terminationReason == .uncaughtSignal)
    }
}
