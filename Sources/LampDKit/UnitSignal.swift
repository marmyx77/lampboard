import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The unit's own SIGTERM: a Stop, or the machine going down. It is not obeyed but
/// noted, so that the process lives to write how its run ended. A handler, not
/// «ignore»: what it spawns would inherit that, and not be stopped.
public enum UnitSignal {
    nonisolated(unsafe) private static var flag: sig_atomic_t = 0
    public static var heard: Bool { flag != 0 }
    public static func listen() { signal(SIGTERM) { _ in UnitSignal.flag = 1 } }
}
