import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// The run whose lines this thread reads, frozen and let go by its budget: while the store is
/// asked for another slice, and from the line that stops it to its end, it prints nothing more,
/// whatever the machine's load (D258).
enum RunPause {
    static let key = "lampd.run.group"

    /// What the reader thread names: the run's process group, or, for a run whose processes
    /// are not all in one group (a confined run), whoever signals them all.
    final class Signaller { let send: (Int32) -> Void; init(_ send: @escaping (Int32) -> Void) { self.send = send } }

    private static func send(_ number: Int32) {
        let named = Thread.current.threadDictionary[key]
        if let signaller = named as? Signaller { return signaller.send(number) }
        if let g = named as? pid_t, g > 0 { _ = killpg(g, number) }
    }

    static func hold() { send(SIGSTOP) }
    static func release() { send(SIGCONT) }
}
