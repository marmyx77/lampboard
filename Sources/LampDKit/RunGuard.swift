import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Who stops a run when whoever runs it is killed outright (`kill -9`, the
/// memory killer): a process beside it that holds the other end of a pipe. The
/// pipe's end with no word before it is that death; then the whole run is
/// stopped, what left its group too.
///
/// Not `PR_SET_PDEATHSIG`: Linux alone has it, it reaches the process and nothing
/// it started, it is forgotten by a set-id program, and it is the death of the
/// thread that started it. A unit's own `KillMode` does the same where there is one.
public enum RunGuard {

    /// The guard of one run, held by whoever runs it.
    final class Held {
        private let input: Int32
        private let child: RunSpawn
        private var open = true

        init(_ child: RunSpawn) {
            self.child = child
            input = child.input
            // It says nothing and is told one word.
            close(child.output)
            close(child.errors)
        }

        /// The run is over: the guard goes, and stops nobody.
        func dismiss() {
            guard open else { return }
            open = false
            _ = [done].withUnsafeBytes { posixWrite(input, $0.baseAddress!, 1) }
            close(input)
            let until = Date().addingTimeInterval(2)
            while child.reap() == nil, Date() < until { usleep(5_000) }
        }
    }

    static let done: UInt8 = 0x2E

    /// This program, as it is running: one put in its place meanwhile is another.
    public static var here: String {
        #if os(Linux)
        return "/proc/self/exe"
        #else
        return Bundle.main.executablePath ?? CommandLine.arguments[0]
        #endif
    }

    /// Starts one. It holds what this process holds of the run's lock, so that
    /// the run is dead for everybody only when nothing of it is left.
    static func start(_ tool: String, group: pid_t, mark: String, grace: TimeInterval) throws -> Held {
        Held(try RunSpawn.start(tool, ["task", "guard", "--group", "\(group)", "--mark", mark, "--grace", "\(grace)"], directory: "/",
                                environment: ["PATH": "/usr/bin:/bin"], keep: RunLock.heldDescriptors))
    }

    /// What `lampd task guard` does, until it is over.
    /// `task guard --group <n> --mark <word> [--grace s]`: false when it says too little to watch anything.
    public static func command(_ option: (String) -> String?) -> Bool {
        guard let group = option("group").flatMap(pid_t.init), group > 1, let mark = option("mark"), !mark.isEmpty else { return false }
        watch(group: group, mark: mark, grace: option("grace").flatMap(Double.init) ?? RunLimits().grace)
        return true
    }

    public static func watch(group: pid_t, mark: String, grace: TimeInterval, input: Int32 = 0) {
        for number in [SIGTERM, SIGINT, SIGHUP, SIGPIPE] { signal(number, SIG_IGN) }
        var word: UInt8 = 0
        var count = read(input, &word, 1)
        while count < 0, errno == EINTR { count = read(input, &word, 1) }
        if count == 1, word == done { return }
        // Its own leader may have been reaped by now, and its number another's.
        let table = RunProcessTable(group: group, mark: mark, proven: true)
        table.signal(SIGTERM)
        let until = Date().addingTimeInterval(max(0, grace))
        while !table.alive().isEmpty, Date() < until { usleep(50_000) }
        let last = Date().addingTimeInterval(3)
        while !table.alive().isEmpty, Date() < last {
            table.signal(SIGKILL)
            usleep(50_000)
        }
    }
}
