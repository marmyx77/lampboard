import Foundation
import LampBoardCore

/// Who is told a run's bytes as they are read, before the next read: a tap that
/// is slow slows the process (E-E16), and nothing piles up.
public protocol RunOutputTap: AnyObject, Sendable {
    /// It will be told: what it is not told did not happen.
    func attached()
    /// The process is there.
    func began(_ invocation: TaskInvocation, pid: pid_t)
    func took(_ stream: RunStream, _ bytes: ArraySlice<UInt8>)
    /// Nothing more comes from the stream.
    func ended(_ stream: RunStream)
}

/// A process whose output can be told to somebody else too.
public protocol TappedTaskProcess: TaskProcess {
    var tap: RunOutputTap? { get set }
}

/// A process that changes what another is started with: what is told to it is told inside.
protocol WrappingTaskProcess: TaskProcess {
    var inner: TaskProcess { get set }
}

extension TaskProcess {
    /// The same process, told to `tap` too, when it can be.
    func tapped(by tap: RunOutputTap?) -> TaskProcess {
        if var outer = self as? WrappingTaskProcess {
            outer.inner = outer.inner.tapped(by: tap)
            return outer
        }
        guard let tap, var process = self as? TappedTaskProcess else { return self }
        process.tap = tap
        tap.attached()
        return process
    }
}
