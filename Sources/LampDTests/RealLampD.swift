import Foundation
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
        let process = Process(), out = Pipe(), err = Pipe(), stdin = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = args
        var environment = ["HOME": home, "LAMPBOARD_HOME": home, "PATH": "/usr/bin:/bin"]
        environment["CLAUDE_CODE_SESSION_ID"] = session
        process.environment = environment
        process.standardInput = stdin
        process.standardOutput = out
        process.standardError = err
        if let cwd { process.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        guard (try? process.run()) != nil else { return Out(code: -1, out: "", err: "did not start") }
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try? stdin.fileHandleForWriting.close()
        let end = Date().addingTimeInterval(20)
        while process.isRunning, Date() < end { Thread.sleep(forTimeInterval: 0.01) }
        if process.isRunning { process.terminate(); process.waitUntilExit(); return Out(code: -1, out: "", err: "still running") }
        func text(_ pipe: Pipe) -> String { String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }
        return Out(code: process.terminationStatus, out: text(out), err: text(err))
    }
}
