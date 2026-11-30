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
    /// All it asks, and its end, within five seconds (E-C8): a `task start` waits for no more.
    var timeout: TimeInterval = 3.5
    var shutdown: TimeInterval = 0.25
    /// What it may say in all before it is a flood, not an answer.
    static let floodLimit = 1 << 20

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
        private var received = 0

        func fail(_ why: String) {
            condition.lock()
            if failure == nil { failure = Failure(description: why) }
            condition.broadcast()
            condition.unlock()
        }

        func take(_ bytes: ArraySlice<UInt8>) {
            condition.lock()
            defer { condition.unlock() }
            guard failure == nil else { return }
            received += bytes.count
            if received > CodexQuotaProbe.floodLimit {
                failure = Failure(description: "codex app-server said more than the quota probe reads")
                condition.broadcast()
                return
            }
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
                // Its time is the clock's: a server that never stops talking wakes this, and still ends it.
                if Date() >= until || !condition.wait(until: until) { throw Failure(description: "codex app-server timed out on \(method)") }
            }
        }
    }

    func read() throws -> CodexQuota {
        let mark = UUID().uuidString, inbox = Inbox(), said = Tail(), over = Flag()
        let child: RunSpawn
        do {
            child = try RunSpawn.start(codex, Self.arguments, directory: "/", environment: environment.merging([RunEnvironment.mark: mark]) { $1 })
        } catch { throw Failure(description: "codex could not be started") }
        // What it starts and leaves is told to this process: an orphan comes back here, not to init.
        let lineage = Lineage(root: child.pid)
        defer {
            end(child, RunProcessTable(group: child.pid, mark: mark), lineage)
            lineage.done()
            over.set()
        }
        // Read off the main road, and no longer than this: whoever else holds a pipe is not waited for.
        Thread.detachNewThread {
            RunPipe.read(child.errors, until: { over.isSet }) { said.add($0) }
            said.close()
        }
        Thread.detachNewThread {
            RunPipe.read(child.output, until: { over.isSet }) { inbox.take($0) }
            inbox.fail(said.text(wait: 1).nilIfEmpty ?? "codex app-server closed unexpectedly")
        }
        func send(_ object: [String: Any]) {
            var line = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
            line.append(0x0A)
            // One that closed its input says so on its output.
            line.withUnsafeBytes { _ = write(child.input, $0.baseAddress, $0.count) }
        }
        // One time for all of it: whoever asks waits as long as this and no more.
        let until = Date().addingTimeInterval(timeout)
        lineage.look()
        send(["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "lampd", "version": "0.0.0"]]])
        _ = try inbox.wait(1, until: until, method: "initialize")
        send(["method": "initialized", "params": [:] as [String: Any]])
        send(["id": 2, "method": "account/rateLimits/read", "params": [:] as [String: Any]])
        send(["id": 3, "method": "account/read", "params": [:] as [String: Any]])
        let limits = try inbox.wait(2, until: until, method: "account/rateLimits/read")
        // Its plan is only words beside the figures.
        let account = (try? inbox.wait(3, until: until, method: "account/read")) ?? [:]
        return CodexQuota(limits, account: account)
    }

    /// Never left behind, nor what it started: asked, then killed — its group, its mark, and
    /// every process below it, in a session of its own or with no environment (verify3).
    private func end(_ child: RunSpawn, _ table: RunProcessTable, _ lineage: Lineage) {
        close(child.input)
        lineage.look()
        var reaped = child.reap() != nil
        for signal in [SIGTERM, SIGKILL] {
            lineage.look()
            if reaped, table.alive().isEmpty, lineage.alive.isEmpty { return }
            table.signal(signal)
            for pid in lineage.alive { kill(pid, signal) }
            let until = Date().addingTimeInterval(shutdown)
            repeat {
                if !reaped { reaped = child.reap() != nil }
                lineage.reapOrphans()
                if reaped, table.alive().isEmpty, lineage.alive.isEmpty { return }
                usleep(10_000)
            } while Date() < until
        }
        if !reaped { _ = child.reap() }
    }

    /// The processes below the app-server, kept as they are seen. While it is asked, this process
    /// is the subreaper of what it starts (Linux): a grandchild whose parent leaves comes back here.
    private final class Lineage: @unchecked Sendable {
        let root: pid_t
        private let lock = NSLock()
        private var seen: Set<pid_t> = []
        /// This process's own children before it: anything else that comes to it is the probe's.
        private let before: Set<pid_t>
        init(root: pid_t) {
            self.root = root
            Self.subreaper(true)
            before = RunProcessTable.descendants(of: [getpid()]).subtracting([root])
        }
        func look() {
            let mine = RunProcessTable.descendants(of: [getpid()]).subtracting(before).subtracting([root])
            let found = RunProcessTable.descendants(of: [root]).union(mine)
            lock.lock(); seen.formUnion(found); lock.unlock()
        }
        func done() { Self.subreaper(false) }

        /// prctl(PR_SET_CHILD_SUBREAPER): C's prctl takes any number of words, so Swift sees it by its address.
        static func subreaper(_ on: Bool) {
            #if os(Linux)
            typealias Prctl = @convention(c) (Int32, UInt, UInt, UInt, UInt) -> Int32
            guard let found = dlsym(nil, "prctl") else { return }
            _ = unsafeBitCast(found, to: Prctl.self)(36, on ? 1 : 0, 0, 0, 0)
            #endif
        }
        /// Seen once and still there; and what came back to this process after its parent left.
        var alive: [pid_t] {
            lock.lock(); defer { lock.unlock() }
            return seen.filter { kill($0, 0) == 0 && RunProcessTable.read("/proc/\($0)/stat")?.contains(") Z ") != true }
        }
        func reapOrphans() {
            lock.lock(); let known = seen; lock.unlock()
            for pid in known { _ = waitpid(pid, nil, WNOHANG) }
        }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() {
            lock.lock()
            value = true
            lock.unlock()
        }
        var isSet: Bool {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    /// The last of what it said wrong.
    private final class Tail: @unchecked Sendable {
        private let condition = NSCondition()
        private var bytes: [UInt8] = []
        private var closed = false
        func add(_ data: ArraySlice<UInt8>) {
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
