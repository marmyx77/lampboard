import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Held by the process that runs a run, from before its claim to after its row
/// says it ended: the kernel lets it go when that process dies, however it dies.
/// So a run that says «started» and whose lock is free is dead, and that is proof.
final class RunLock {
    private let fd: Int32

    /// The descriptors this process holds, for the guard of its run to hold too.
    private static let holding = Holding()
    private final class Holding: @unchecked Sendable {
        private let lock = NSLock()
        private var fds: Set<Int32> = []
        func change(_ body: (inout Set<Int32>) -> Void) { lock.lock(); body(&fds); lock.unlock() }
        var all: [Int32] { lock.lock(); defer { lock.unlock() }; return fds.sorted() }
    }

    static var heldDescriptors: [Int32] { holding.all }

    private init(fd: Int32) {
        self.fd = fd
        Self.holding.change { $0.insert(fd) }
    }

    private func shut() {
        Self.holding.change { $0.remove(fd) }
        close(fd)
    }

    static func path(_ paths: LampDPaths, _ task: String, _ run: Int) -> String { "\(paths.stateDirectory)/task-usage/\(task)-\(run).lock" }

    enum Taken {
        case held(RunLock)
        /// Somebody runs it.
        case busy
        /// It cannot be made here (a folder nobody may write): the run goes on
        /// without, and dead it is given up by its time.
        case none
    }

    static func take(_ paths: LampDPaths, _ task: String, _ run: Int) -> Taken {
        try? LampDPaths.makeDirectory(paths.stateDirectory + "/task-usage")
        let fd = open(path(paths, task, run), O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return .none }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return .busy
        }
        return .held(RunLock(fd: fd))
    }

    /// Whether whoever ran it is gone: the file is there and nobody holds it.
    /// Nil when there is no file: an older `lampd` ran it, or nobody yet.
    static func isFree(_ paths: LampDPaths, _ task: String, _ run: Int) -> Bool? {
        let fd = open(path(paths, task, run), O_RDWR | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        return flock(fd, LOCK_EX | LOCK_NB) == 0
    }

    static func forget(_ paths: LampDPaths, _ task: String, _ run: Int) { unlink(path(paths, task, run)) }

    /// Not this process's to run: what says that another died stays.
    func letGo() { shut() }

    /// The run's row has its end.
    func release(_ paths: LampDPaths, _ task: String, _ run: Int) {
        unlink(Self.path(paths, task, run))
        shut()
    }

}
