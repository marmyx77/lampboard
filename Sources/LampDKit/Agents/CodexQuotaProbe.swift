// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/server/quota.ts at dadbc495 (`CodexRpcClient`,
// `fetchCodexRpcQuota`). MIT, Copyright (c) 2025 Paperclip AI. Changed: one thread
// that waits; no fallback to the web, which wants the sign-in's token read.
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

// theirs: packages/adapters/codex-local/src/server/quota.ts#CodexRpcClient at dadbc495
// theirs: packages/adapters/codex-local/src/server/quota.ts#fetchCodexRpcQuota at dadbc495
/// Codex's windows asked of `codex app-server` (E-C8): the account is read, no turn is
/// started, no file of the sign-in's is opened here.
struct CodexQuotaProbe {
    let codex: String
    /// What the app-server is given: the account's home in it.
    let environment: [String: String]
    var timeout: TimeInterval = 6
    var shutdown: TimeInterval = 0.25

    static let arguments = ["-s", "read-only", "-a", "on-request", "app-server"]

    struct Failure: Error, Equatable, CustomStringConvertible {
        let description: String
        /// The sign-in itself, when that is what it says.
        var refresh: CodexFailure.RefreshFailure? { CodexFailure.refresh(description) }
    }

    /// What came back so far, from the thread that reads.
    private final class Inbox: @unchecked Sendable {
        private let condition = NSCondition()
        private var replies: [Int: CodexQuota.Reply] = [:]
        private var failure: Failure?
        private var pending: [UInt8] = []

        func fail(_ why: String) {
            condition.lock()
            if failure == nil { failure = Failure(description: why) }
            condition.broadcast()
            condition.unlock()
        }

        func take(_ bytes: Data) {
            condition.lock()
            defer { condition.unlock() }
            guard failure == nil else { return }
            pending += bytes
            while let end = pending.firstIndex(of: 0x0A) {
                guard end <= CodexQuota.frameLimit else { break }
                if let reply = CodexQuota.reply(String(decoding: pending[..<end], as: UTF8.self)) {
                    switch reply {
                    case .result(let id, _), .error(let id, _): replies[id] = reply
                    }
                }
                pending.removeSubrange(...end)
            }
            if pending.count > CodexQuota.frameLimit { failure = Failure(description: "codex app-server response exceeded the quota probe limit") }
            condition.broadcast()
        }

        func wait(_ id: Int, until: Date, method: String) throws -> [String: Engine.JSON] {
            condition.lock()
            defer { condition.unlock() }
            while true {
                switch replies[id] {
                case .result(_, let value)?: return value
                case .error(_, let why)?: throw Failure(description: why)
                case nil: break
                }
                if let failure { throw failure }
                if !condition.wait(until: until) { throw Failure(description: "codex app-server timed out on \(method)") }
            }
        }
    }

    func read() throws -> CodexQuota {
        let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe(), inbox = Inbox()
        process.executableURL = URL(fileURLWithPath: codex)
        process.arguments = Self.arguments
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch { throw Failure(description: "codex could not be started") }
        defer { end(process, input) }
        // Read off the main road: a process that says too much is not held up, and is not kept.
        let said = Tail()
        Thread.detachNewThread { Self.drain(errors.fileHandleForReading, said.add) ; said.close() }
        Thread.detachNewThread {
            Self.drain(output.fileHandleForReading, inbox.take)
            inbox.fail(said.text(wait: 1).nilIfEmpty ?? "codex app-server closed unexpectedly")
        }
        func send(_ object: [String: Any]) {
            var line = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
            line.append(0x0A)
            // One that closed its input says so on its output.
            let fd = input.fileHandleForWriting.fileDescriptor
            line.withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }
        }
        send(["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "lampd", "version": "0.0.0"]]])
        _ = try inbox.wait(1, until: Date().addingTimeInterval(timeout), method: "initialize")
        send(["method": "initialized", "params": [:] as [String: Any]])
        send(["id": 2, "method": "account/rateLimits/read", "params": [:] as [String: Any]])
        send(["id": 3, "method": "account/read", "params": [:] as [String: Any]])
        let until = Date().addingTimeInterval(timeout)
        let limits = try inbox.wait(2, until: until, method: "account/rateLimits/read")
        // Its plan is only words beside the figures.
        let account = (try? inbox.wait(3, until: until, method: "account/read")) ?? [:]
        return CodexQuota(limits, account: account)
    }

    /// Never left behind: asked, then killed.
    private func end(_ process: Process, _ input: Pipe) {
        try? input.fileHandleForWriting.close()
        for signal in [SIGTERM, SIGKILL] {
            guard process.isRunning else { return }
            kill(process.processIdentifier, signal)
            let until = Date().addingTimeInterval(shutdown)
            while process.isRunning, Date() < until { usleep(10_000) }
        }
    }

    private static func drain(_ handle: FileHandle, _ take: (Data) -> Void) {
        while true {
            let data = handle.availableData
            if data.isEmpty { return }
            take(data)
        }
    }

    /// The last of what it said wrong.
    private final class Tail: @unchecked Sendable {
        private let condition = NSCondition()
        private var bytes: [UInt8] = []
        private var closed = false
        func add(_ data: Data) {
            condition.lock()
            bytes = Array((bytes + data).suffix(CodexQuota.errorLimit))
            condition.unlock()
        }
        func close() {
            condition.lock()
            closed = true
            condition.broadcast()
            condition.unlock()
        }
        func text(wait seconds: TimeInterval) -> String {
            let until = Date().addingTimeInterval(seconds)
            condition.lock()
            defer { condition.unlock() }
            while !closed, condition.wait(until: until) {}
            return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
