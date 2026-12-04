import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// A process started at the head of a group of its own, its three streams on
/// pipes. `posix_spawn` and `waitpid`, not `Process`: on Linux Foundation's
/// never learns of the end of a child whose own child holds the pipes, and it
/// gives no group to signal.
struct RunSpawn {
    let pid: pid_t
    let input: Int32
    let output: Int32
    let errors: Int32

    struct Failure: Error { let code: Int32 }

    private static func pipe() throws -> (read: Int32, write: Int32) {
        var ends: [Int32] = [0, 0]
        #if canImport(Darwin)
        let made = Darwin.pipe(&ends)
        #elseif canImport(Musl)
        let made = Musl.pipe(&ends)
        #else
        let made = Glibc.pipe(&ends)
        #endif
        guard made == 0 else { throw Failure(code: errno) }
        for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
        return (ends[0], ends[1])
    }

    /// Where a run's folder, opened once, is in its process: the first after the three.
    static let folderDescriptor: Int32 = 3

    /// - Parameters:
    ///   - directory: where it starts; nil, where this process is.
    ///   - folder: its folder, opened once (`RunFolder.open`): it starts there by the
    ///     descriptor, never by a path that can be changed between a look and the start.
    static func start(_ tool: String, _ arguments: [String], directory: String?, folder: Int32? = nil, environment: [String: String], keep: [Int32] = [],
                      ownGroup: Bool = true) throws -> RunSpawn {
        let input = try pipe(), output = try pipe(), errors = try pipe()
        var actions = fileActions()
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, input.read, 0)
        posix_spawn_file_actions_adddup2(&actions, output.write, 1)
        posix_spawn_file_actions_adddup2(&actions, errors.write, 2)
        // Every other descriptor is closed at its start.
        let kept = (folder.map { [$0] } ?? []) + keep
        for (i, fd) in kept.enumerated() { posix_spawn_file_actions_adddup2(&actions, fd, 3 + Int32(i)) }
        if folder != nil { posix_spawn_file_actions_addfchdir_np(&actions, folderDescriptor) } else if let directory { posix_spawn_file_actions_addchdir_np(&actions, directory) }
        var attributes = spawnAttributes()
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Its own group, unless it is a part of the run that starts it (the ACP engine's
        // bridge); the signals lampd ignores or holds are its own to have.
        var flags = (ownGroup ? Int32(POSIX_SPAWN_SETPGROUP) : 0) | Int32(POSIX_SPAWN_SETSIGDEF) | Int32(POSIX_SPAWN_SETSIGMASK)
        #if canImport(Darwin)
        flags |= Int32(POSIX_SPAWN_CLOEXEC_DEFAULT)
        #endif
        posix_spawnattr_setflags(&attributes, Int16(flags))
        posix_spawnattr_setpgroup(&attributes, 0)
        var defaults = sigset_t(), none = sigset_t()
        sigemptyset(&defaults)
        sigemptyset(&none)
        for number in [SIGHUP, SIGINT, SIGQUIT, SIGTERM, SIGPIPE] { sigaddset(&defaults, number) }
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &none)

        let argv = ([tool] + arguments).map { strdup($0) } + [nil]
        let env = environment.sorted { $0.key < $1.key }.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            env.forEach { free($0) }
        }
        var pid: pid_t = 0
        let failed = posix_spawn(&pid, tool, &actions, &attributes, argv, env)
        close(input.read)
        close(output.write)
        close(errors.write)
        guard failed == 0 else {
            close(input.write)
            close(output.read)
            close(errors.read)
            throw Failure(code: failed)
        }
        return RunSpawn(pid: pid, input: input.write, output: output.read, errors: errors.read)
    }

    #if canImport(Darwin)
    private static func fileActions() -> posix_spawn_file_actions_t? { nil }
    private static func spawnAttributes() -> posix_spawnattr_t? { nil }
    #else
    private static func fileActions() -> posix_spawn_file_actions_t { posix_spawn_file_actions_t() }
    private static func spawnAttributes() -> posix_spawnattr_t { posix_spawnattr_t() }
    #endif

    /// How it ended, once it has; reaped here and nowhere else.
    enum End: Equatable { case exited(Int32), signalled(Int32) }

    /// Whether it has ended, without reaping it: until it is, neither its number
    /// nor its group's is given to anybody else, so a signal to the group reaches
    /// nobody but the run.
    func hasEnded() -> Bool {
        var info = siginfo_t()
        info.si_signo = 0
        while true {
            if waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0 { return info.si_signo != 0 }
            // ECHILD: somebody else reaped it.
            if errno != EINTR { return true }
        }
    }

    /// Reaped once nothing more is signalled.
    func reap() -> End? {
        var status: Int32 = 0
        while true {
            let reaped = waitpid(pid, &status, WNOHANG)
            if reaped == pid { return status & 0x7f == 0 ? .exited((status >> 8) & 0xff) : .signalled(status & 0x7f) }
            if reaped < 0, errno == EINTR { continue }
            // Somebody else reaped it: how it ended is not known.
            return reaped < 0 ? .exited(-1) : nil
        }
    }
}

/// Reads one stream until its end, or until it is told to stop: whoever holds
/// the other end of a pipe decides nothing here.
enum RunPipe {
    static func read(_ fd: Int32, until stopped: () -> Bool, _ take: (ArraySlice<UInt8>) -> Void) {
        defer { close(fd) }
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            var watched = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&watched, 1, 100)
            if ready < 0, errno != EINTR { return }
            if ready <= 0 {
                if stopped() { return }
                continue
            }
            let count = posixRead(fd, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            if count <= 0 { return }
            take(buffer[0..<count])
        }
    }

    /// Writes what the process reads on its standard input, and closes it: a
    /// process that reads nothing holds nobody.
    static func write(_ fd: Int32, _ data: Data, until stopped: () -> Bool) {
        defer { close(fd) }
        _ = put(fd, data, until: stopped)
    }

    /// Writes what it reads at first, then what is said to it, until its last word
    /// with nothing said after it: then its input is closed, and it ends.
    static func write(_ fd: Int32, _ data: Data, then mailbox: RunMailbox, _ shared: LiveTaskProcess.Shared) {
        defer {
            _ = mailbox.close(force: true)
            close(fd)
        }
        func stopped() -> Bool { shared.isEnded || shared.wasAsked != nil }
        guard put(fd, data, until: stopped) else { return }
        while !stopped() {
            for mail in mailbox.next() {
                guard put(fd, mail.written, until: stopped) else { return }
            }
            // Its turn is over, and nothing written waits to be taken by it.
            if shared.sawResultAt != nil, mailbox.pending == 0, mailbox.close() { return }
            usleep(100_000)
        }
    }

    /// - Returns: whether all of it was written.
    private static func put(_ fd: Int32, _ data: Data, until stopped: () -> Bool) -> Bool {
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            var watched = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let ready = poll(&watched, 1, 100)
            if ready < 0, errno != EINTR { return false }
            if ready <= 0 {
                if stopped() { return false }
                continue
            }
            let count = bytes.withUnsafeBytes { posixWrite(fd, $0.baseAddress! + offset, bytes.count - offset) }
            if count < 0, errno == EINTR || errno == EAGAIN { continue }
            if count <= 0 { return false }
            offset += count
        }
        return true
    }
}

@inline(__always)
private func posixRead(_ fd: Int32, _ buffer: UnsafeMutableRawPointer, _ count: Int) -> Int { read(fd, buffer, count) }
