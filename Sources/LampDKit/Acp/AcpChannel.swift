import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// JSON-RPC 2.0 over the bridge's pipes, a message a line (ACP's stdio transport): what is
/// asked of it, what it answers, what it asks and what it tells. One writer at a time; the
/// lines it reads are handed out on the thread that reads them, in their order.
final class AcpChannel: @unchecked Sendable {
    typealias Message = [String: Any]

    private let lock = NSLock()
    private let writing = NSLock()
    private let input: Int32
    private var next = 0
    private var waiting: [Int: (Message) -> Void] = [:]
    private var closed = false
    /// A request of the agent's, with its id to answer.
    var onRequest: ((Message) -> Void)?
    var onNotification: ((Message) -> Void)?
    /// Its output ended: whatever was waiting is answered with an error.
    var onClose: (() -> Void)?

    init(input: Int32) { self.input = input }

    static func encode(_ object: Message) -> Data? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return nil }
        return data + Data([0x0A])
    }

    /// - Returns: whether all of it was written.
    @discardableResult
    func send(_ object: Message) -> Bool {
        guard let data = Self.encode(object) else { return false }
        writing.lock()
        defer { writing.unlock() }
        return data.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let count = posixWrite(input, raw.baseAddress! + offset, raw.count - offset)
                if count < 0, errno == EINTR || errno == EAGAIN { continue }
                if count <= 0 { return false }
                offset += count
            }
            return true
        }
    }

    /// Asks, and is told the answer — a `result` or an `error` — on the reading thread.
    @discardableResult
    func request(_ method: String, _ params: Message, then: @escaping (Message) -> Void) -> Int {
        lock.lock()
        next += 1
        let id = next
        let isClosed = closed
        if !isClosed { waiting[id] = then }
        lock.unlock()
        if isClosed || !send(["jsonrpc": "2.0", "id": id, "method": method, "params": params]) {
            drop(id)?(Self.closedError)
        }
        return id
    }

    /// Asks and waits; nil when no answer came in time.
    func call(_ method: String, _ params: Message, timeout: TimeInterval) -> Message? {
        let done = DispatchSemaphore(value: 0)
        let box = Box()
        let id = request(method, params) { box.set($0); done.signal() }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            _ = drop(id)
            return nil
        }
        return box.get
    }

    func notify(_ method: String, _ params: Message) { send(["jsonrpc": "2.0", "method": method, "params": params]) }

    func answer(_ id: Any, result: Message) { send(["jsonrpc": "2.0", "id": id, "result": result]) }

    func answer(_ id: Any, code: Int, message: String) {
        send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    static let closedError: Message = ["error": ["code": -32099, "message": "the ACP agent's connection closed"]]

    private func drop(_ id: Int) -> ((Message) -> Void)? {
        lock.lock()
        defer { lock.unlock() }
        return waiting.removeValue(forKey: id)
    }

    /// One line of its output.
    func take(_ line: String) {
        guard let data = line.data(using: .utf8), let message = (try? JSONSerialization.jsonObject(with: data)) as? Message else { return }
        if message["method"] is String {
            if message["id"] != nil { onRequest?(message) } else { onNotification?(message) }
            return
        }
        guard let id = (message["id"] as? NSNumber)?.intValue, let then = drop(id) else { return }
        then(message)
    }

    /// Reads its output until it ends.
    func read(_ fd: Int32, lineLimit: Int) {
        var splitter = LineSplitter(limit: lineLimit)
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = buffer.withUnsafeMutableBytes { AcpIO.read(fd, $0.baseAddress!, $0.count) }
            if count < 0, errno == EINTR { continue }
            if count <= 0 { break }
            splitter.feed(buffer[0..<count]) { take($0) }
        }
        splitter.finish { take($0) }
        lock.lock()
        closed = true
        let left = waiting
        waiting = [:]
        lock.unlock()
        left.values.forEach { $0(Self.closedError) }
        onClose?()
    }

    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Message?
        func set(_ new: Message) { lock.lock(); value = new; lock.unlock() }
        var get: Message? { lock.lock(); defer { lock.unlock() }; return value }
    }
}

/// The C library's read, called the same here and there.
enum AcpIO {
    static func read(_ fd: Int32, _ buffer: UnsafeMutableRawPointer, _ count: Int) -> Int {
        #if canImport(Darwin)
        return Darwin.read(fd, buffer, count)
        #elseif canImport(Musl)
        return Musl.read(fd, buffer, count)
        #else
        return Glibc.read(fd, buffer, count)
        #endif
    }
}
