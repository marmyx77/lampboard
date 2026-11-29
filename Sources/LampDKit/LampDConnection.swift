import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// One `v1` connection: its service, and what is waiting to be written.
final class Connection: @unchecked Sendable {
    /// Past this much unwritten, the client is dropped: it comes back with
    /// `since` and loses nothing, and the service keeps no unbounded queue.
    static let maxQueued = 8 * 1024 * 1024

    let fd: Int32
    private var service: V1Service
    private let condition = NSCondition()
    private var queue: [[UInt8]] = []
    private var queued = 0
    private var ending = false
    private var writerDone = false

    init(fd: Int32, service: V1Service) {
        self.fd = fd
        self.service = service
    }

    var isClosed: Bool { condition.synchronized { service.isClosed } }

    func receive(_ bytes: [UInt8]) {
        condition.lock()
        let out = service.receive(bytes, at: Date())
        enqueue(out)
        if service.isClosed { ending = true }
        condition.broadcast()
        condition.unlock()
    }

    func poll() {
        condition.lock()
        guard !ending else { condition.unlock(); return }
        enqueue(service.poll(at: Date()))
        condition.broadcast()
        condition.unlock()
    }

    func close(reason: String) {
        condition.lock()
        enqueue(service.close(reason: reason))
        ending = true
        condition.broadcast()
        condition.unlock()
    }

    /// The reader saw the end: nothing more is written.
    func finish() {
        condition.lock()
        ending = true
        condition.broadcast()
        condition.unlock()
    }

    /// Under the lock.
    private func enqueue(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        for piece in V1Frame.pieces(bytes) {
            queue.append(piece)
            queued += piece.count
        }
        if queued > Self.maxQueued {
            queue = []
            queued = 0
            ending = true
            shutdown(fd, Int32(SHUT_RDWR))
        }
    }

    func writeLoop() {
        while true {
            condition.lock()
            while queue.isEmpty && !ending { condition.wait() }
            let pieces = queue
            queue = []
            queued = 0
            let end = ending
            condition.unlock()
            for piece in pieces where !UnixSocket.sendAll(fd, piece) {
                condition.synchronized { ending = true }
                break
            }
            if end && condition.synchronized({ queue.isEmpty }) { break }
        }
        shutdown(fd, Int32(SHUT_RDWR))
        condition.synchronized {
            writerDone = true
            condition.broadcast()
        }
    }

    func waitUntilWritten(before deadline: Date) {
        condition.lock()
        while !writerDone {
            if !condition.wait(until: deadline) { break }
        }
        condition.unlock()
    }
}

extension NSCondition {
    func synchronized<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
