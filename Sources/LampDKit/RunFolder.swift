import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// A run's folder, opened once and by no link at any step, so that what starts in it is what was
/// looked at, however the names change meanwhile (verifier three: a swap every half millisecond
/// between the folder and a link to ~/.ssh). Part D's `FolderGate.open` takes its place, with the
/// device and inode checked against what was given.
enum RunFolder {
    private static func openRoot() -> Int32 {
        #if canImport(Glibc)
        return Glibc.open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        #elseif canImport(Musl)
        return Musl.open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        #else
        return Darwin.open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        #endif
    }

    /// The folder's descriptor, or nil when a step is a link, is not a folder, or is not there.
    static func open(_ path: String) -> Int32? {
        guard path.hasPrefix("/") else { return nil }
        var fd = openRoot()
        guard fd >= 0 else { return nil }
        // The path as it was given: Foundation's standardizing follows links, which is the race again.
        var parts: [Substring] = []
        for part in path.split(separator: "/") where !part.isEmpty && part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        for part in parts {
            let next = openat(fd, String(part), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(fd)
            guard next >= 0 else { return nil }
            fd = next
        }
        return fd
    }

    // MARK: opened once, by the last look (E-C1 with E-K1, the folder-race seam)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var held: [String: Int32] = [:]

    /// The folder the executor opened and looked at, for the spawn to start in by its descriptor.
    static func hold(_ fd: Int32, at path: String) {
        lock.lock(); defer { lock.unlock() }
        if let old = held.updateValue(fd, forKey: path), old != fd { close(old) }
    }

    /// The descriptor held for this path, taken: the spawn closes it.
    static func take(_ path: String) -> Int32? {
        lock.lock(); defer { lock.unlock() }
        return held.removeValue(forKey: path)
    }

    /// What the spawn did not take, closed.
    static func drop(_ path: String) { if let fd = take(path) { close(fd) } }

    /// The name the kernel gives an open folder now, whatever happened to the names it was reached by.
    static func name(of fd: Int32) -> String? {
        #if canImport(Darwin)
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buffer) != -1 else { return nil }
        return String(cString: buffer)
        #else
        return try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/fd/\(fd)")
        #endif
    }
}
