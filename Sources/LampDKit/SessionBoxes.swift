import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Claude Code's message boxes on this machine: `<pid>.json` under the
/// sessions folder names the socket, `<pid>.<hex>.key` beside it the key. A box
/// is used only when its process is running and is the one the file was
/// written for (its start time in `/proc`), and the file, the key and the
/// socket are the user's own, never a link — the terms `PeerSender` keeps on
/// the Mac and `RemotePeerScripts` over ssh.
public struct SessionBoxes: Sendable {

    public struct Box: Equatable, Sendable {
        public let socketPath: String
        public let token: String
        /// Its conversation is at work.
        public var busy = false
    }

    /// Why a box did not take the message, in a few words.
    struct Refusal: Error { let reason: String }

    public let directory: String
    public init(directory: String) { self.directory = directory }

    public func find(_ session: String) -> Box? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return nil }
        for name in names where name.hasSuffix(".json") {
            guard let data = readOwn(name, private: false),
                  let address = PeerBox.address(fromSessionFile: data), address.sessionId == session,
                  name == "\(address.pid).json", Self.isLive(pid: address.pid, procStart: address.procStart),
                  let keyName = PeerBox.keyFileName(pid: address.pid, in: names),
                  let key = readOwn(keyName, private: true),
                  let token = PeerBox.token(fromKeyFile: key, procStart: address.procStart),
                  Self.isOwnSocket(address.socketPath) else { continue }
            return Box(socketPath: address.socketPath, token: token, busy: address.busy)
        }
        return nil
    }

    /// Running, and started when the file says: Linux's start time in clock
    /// ticks, field 22 of `/proc/<pid>/stat`, as Claude Code writes it there.
    static func isLive(pid: Int, procStart: String?) -> Bool {
        guard pid > 0, kill(pid_t(pid), 0) == 0, let procStart, let started = startTime(pid: pid) else { return false }
        return started == procStart
    }

    public static func startTime(pid: Int) -> String? {
        guard let stat = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8),
              let close = stat.lastIndex(of: ")") else { return nil }
        let fields = stat[stat.index(after: close)...].split(separator: " ")
        return fields.count > 19 ? String(fields[19]) : nil
    }

    /// A process of this pid is there: said from the file's name, before the file is read.
    static func exists(_ pid: Int) -> Bool { pid > 0 && kill(pid_t(pid), 0) == 0 }

    func readOwn(_ name: String, private: Bool) -> Data? {
        let path = directory + "/" + name
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid(),
              !`private` || info.st_mode & 0o077 == 0, info.st_size <= 65_536 else { return nil }
        return FileManager.default.contents(atPath: path)
    }

    static func isOwnSocket(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFSOCK && info.st_uid == getuid()
    }

    /// Writes the two lines, closes its half and waits a moment for the box to
    /// close its own. The box says nothing back (measured): written whole is
    /// taken, and saying otherwise then would make a second one.
    static func write(_ wire: Data, to path: String, timeout: TimeInterval = 3) -> Result<Void, Refusal> {
        guard let fd = UnixSocket.connect(path) else { return .failure(Refusal(reason: String(cString: strerror(errno)))) }
        defer { close(fd) }
        var limit = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        guard UnixSocket.sendAll(fd, Array(wire)) else { return .failure(Refusal(reason: "the box closed before the message was written")) }
        _ = shutdown(fd, Int32(SHUT_WR))
        let end = Date().addingTimeInterval(timeout)
        while Date() < end, UnixSocket.readable(fd, timeout: end.timeIntervalSinceNow) {
            guard UnixSocket.readSome(fd) != nil else { break }
        }
        return .success(())
    }
}
