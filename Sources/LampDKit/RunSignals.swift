import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The first stop asked of this process: one word, written by a signal handler,
/// which may do nothing else.
nonisolated(unsafe) private let heard: UnsafeMutablePointer<Int32> = {
    let word = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
    word.initialize(to: 0)
    return word
}()

/// A stop asked of this process (SIGTERM, SIGINT, SIGHUP): kept from the very
/// start of it, so that one that comes between the claim of a run and its first
/// process is not lost, and the run's row is not left «started» for ever.
///
/// A handler, not a dispatch source: a source is registered later, on a thread of
/// its own, and a signal ignored meanwhile is discarded by the kernel.
public final class RunSignals: @unchecked Sendable {

    public static let shared = RunSignals(process: true)
    static let numbers = [SIGTERM, SIGINT, SIGHUP]

    private let lock = NSLock()
    private var first: Int32?
    private let process: Bool

    public convenience init() { self.init(process: false) }

    private init(process: Bool) { self.process = process }

    /// The first one asked, if any.
    public var asked: Int32? {
        if process, heard.pointee != 0 { return heard.pointee }
        lock.lock()
        defer { lock.unlock() }
        return first
    }

    public func ask(_ number: Int32) {
        lock.lock()
        defer { lock.unlock() }
        if first == nil { first = number }
    }

    /// From here on a stop of this process is kept and not obeyed at once.
    public func listen() {
        // Made before any handler may touch it.
        _ = heard.pointee
        for number in Self.numbers { signal(number) { if heard.pointee == 0 { heard.pointee = $0 } } }
    }
}
