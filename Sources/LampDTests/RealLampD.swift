import Foundation
import LampBoardCore
import TestKit

/// The real `lampd`, under a home of its own that is removed after: what an agent
/// types, with the process, the files and the exit code as they are.
final class RealLampD {
    let home: String
    let binary: String

    struct Out {
        var code: Int32
        var out: String
        var err: String
    }

    /// Nil, and the case failed, when there is no binary to run.
    init?(_ t: Assertions) {
        let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("LampD").path
        binary = ProcessInfo.processInfo.environment["LAMPD_BIN"] ?? here
        home = NSTemporaryDirectory() + "lampd-real-\(UUID().uuidString)"
        guard FileManager.default.isExecutableFile(atPath: binary) else {
            t.fail("no lampd to run at \(binary): build the LampD product")
            return nil
        }
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(atPath: home) }

    /// Runs it to its end; code -1 when it was still running after twenty seconds.
    @discardableResult
    func run(_ args: [String], session: String? = nil, input: String = "", cwd: String? = nil) -> Out {
        Self.run(binary, args, home: home, session: session, input: input, cwd: cwd)
    }

    /// - Parameter extra: more of its environment, as a run is told it (D420's proposals).
    static func run(_ tool: String, _ args: [String], home: String, path: String = "/usr/bin:/bin", session: String? = nil,
                    input: String = "", cwd: String? = nil, extra: [String: String] = [:]) -> Out {
        let process = Process(), out = Pipe(), err = Pipe(), stdin = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        var environment = ["HOME": home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": home, "PATH": path]
        environment["CLAUDE_CODE_SESSION_ID"] = session
        environment.merge(extra) { _, new in new }
        process.environment = environment
        process.standardInput = stdin
        process.standardOutput = out
        process.standardError = err
        if let cwd { process.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        guard (try? process.run()) != nil else { return Out(code: -1, out: "", err: "did not start") }
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try? stdin.fileHandleForWriting.close()
        // Read while it runs: a pipe may hold as little as a page.
        let read = DispatchGroup(), box = Box()
        for (pipe, key) in [(out, 0), (err, 1)] {
            DispatchQueue.global().async(group: read) {
                box.put(key, pipe.fileHandleForReading.readDataToEndOfFile())
                // Two a call, over hundreds of calls, is every descriptor a process may have.
                try? pipe.fileHandleForReading.close()
            }
        }
        let end = Date().addingTimeInterval(20)
        while process.isRunning, Date() < end { Thread.sleep(forTimeInterval: 0.01) }
        if process.isRunning { process.terminate(); process.waitUntilExit(); return Out(code: -1, out: "", err: "still running") }
        read.wait()
        return Out(code: process.terminationStatus, out: box.text(0), err: box.text(1))
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var data: [Int: Data] = [:]
        func put(_ key: Int, _ value: Data) { lock.lock(); data[key] = value; lock.unlock() }
        func text(_ key: Int) -> String { lock.lock(); defer { lock.unlock() }; return String(decoding: data[key] ?? Data(), as: UTF8.self) }
    }
}
