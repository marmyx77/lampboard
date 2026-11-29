import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Where the logs of the runs are: one file per attempt, the account's alone.
public struct RunLogFiles: Sendable {

    public static let keptDays = 30

    public let folder: String
    private let state: String

    public init(paths: LampDPaths) {
        state = paths.stateDirectory
        folder = paths.stateDirectory + "/task-logs"
    }

    /// `<execution>-<n>.ndjson`, and `<execution>-<n>.try2.ndjson` for what was taken up again.
    public func path(_ run: RunName, attempt: Int) -> String {
        "\(folder)/\(run.execution)-\(run.n)\(attempt > 1 ? ".try\(attempt)" : "").ndjson"
    }

    /// As the index has it.
    func relative(_ path: String) -> String { String(path.dropFirst(state.count + 1)) }

    /// The attempts there are files of, the first first.
    public func attempts(_ run: RunName) -> [Int] {
        var out: [Int] = []
        // A first that is gone does not hide a second.
        var missing = 0
        var attempt = 1
        while missing < 3 {
            if Self.exists(path(run, attempt: attempt)) {
                out.append(attempt)
                missing = 0
            } else { missing += 1 }
            attempt += 1
        }
        return out
    }

    static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    /// Opened to be read: the account's own file, never a link.
    static func openRead(_ path: String) -> Int32 { openFile(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) }

    static func openFile(_ path: String, _ flags: Int32, _ mode: mode_t = 0o600) -> Int32 {
        #if canImport(Glibc)
        return Glibc.open(path, flags, mode)
        #elseif canImport(Musl)
        return Musl.open(path, flags, mode)
        #else
        return Darwin.open(path, flags, mode)
        #endif
    }

    /// Whether somebody writes it now: its writer holds it, and lets it go when
    /// it closes it or dies.
    static func isHeld(_ fd: Int32) -> Bool {
        if flock(fd, LOCK_SH | LOCK_NB) == 0 {
            flock(fd, LOCK_UN)
            return false
        }
        return errno == EWOULDBLOCK
    }

    /// Logs written to the last more than thirty days ago, and not being
    /// written: gone. Their rows stay.
    @discardableResult
    public func sweep(now: Date) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.filter { $0.hasSuffix(".ndjson") }.sorted().filter { name in
            let path = folder + "/" + name
            var info = stat()
            guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return false }
            #if canImport(Darwin)
            let written = Double(info.st_mtimespec.tv_sec)
            #else
            let written = Double(info.st_mtim.tv_sec)
            #endif
            guard now.timeIntervalSince1970 - written > Double(Self.keptDays) * 86_400 else { return false }
            let fd = Self.openRead(path)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            guard !Self.isHeld(fd) else { return false }
            return unlink(path) == 0
        }
    }
}

/// `read(2)` at a place, whole unless the file ends.
func posixRead(_ fd: Int32, at offset: Int, _ count: Int) throws -> [UInt8] {
    var out = [UInt8](repeating: 0, count: max(0, count))
    var have = 0
    while have < count {
        let got = out.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + have, count - have, off_t(offset + have)) }
        if got < 0, errno == EINTR { continue }
        guard got >= 0 else { throw LampDError.io("could not read the log: \(String(cString: strerror(errno)))") }
        if got == 0 { break }
        have += got
    }
    return have == count ? out : Array(out.prefix(have))
}
