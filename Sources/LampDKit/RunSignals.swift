import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// A stop asked of this process (SIGTERM, SIGINT, SIGHUP): kept from the very
/// start of it, so that one that comes between the claim of a run and its first
/// process is not lost, and the run's row is not left «started» for ever.
public final class RunSignals: @unchecked Sendable {

    public static let shared = RunSignals()
    static let numbers = [SIGTERM, SIGINT, SIGHUP]

    private let lock = NSLock()
    private var first: Int32?
    private var sources: [DispatchSourceSignal] = []

    public init() {}

    /// The first one asked, if any.
    public var asked: Int32? {
        lock.lock()
        defer { lock.unlock() }
        return first
    }

    public func ask(_ number: Int32) {
        lock.lock()
        defer { lock.unlock() }
        if first == nil { first = number }
    }

    /// From here on a stop is kept and not obeyed at once.
    public func listen() {
        lock.lock()
        defer { lock.unlock() }
        guard sources.isEmpty else { return }
        let queue = DispatchQueue(label: "lampd.run-signals", qos: .userInteractive)
        sources = Self.numbers.map { number in
            let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
            source.setEventHandler { [weak self] in self?.ask(number) }
            source.resume()
            signal(number, SIG_IGN)
            return source
        }
    }
}
