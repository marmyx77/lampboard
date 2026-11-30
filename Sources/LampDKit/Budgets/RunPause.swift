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

    private static var group: pid_t? { Thread.current.threadDictionary[key] as? pid_t }

    static func hold() { if let g = group, g > 0 { _ = killpg(g, SIGSTOP) } }
    static func release() { if let g = group, g > 0 { _ = killpg(g, SIGCONT) } }
}
