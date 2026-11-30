import Foundation

/// A thread of lampd's, with the stack a glibc thread gets by default.
///
/// lampd ships as one static binary built with the Static Linux SDK, whose C library
/// is musl: a thread it makes without a size gets 128 KB of stack. The phone's team
/// reads over a store with runs and costs went deeper than that on the service's
/// connection thread, and the whole service died of SIGSEGV with no line in its log
/// (the pk node, 30 November: SEGV_ACCERR inside that thread's own stack). Every
/// thread lampd starts asks for this size instead.
public enum LampDThread {
    /// What glibc gives a thread by default: 8 MB.
    public static let stackSize = 8 << 20

    public static func start(_ body: @escaping @Sendable () -> Void) {
        let thread = Thread(block: body)
        thread.stackSize = stackSize
        thread.start()
    }
}
