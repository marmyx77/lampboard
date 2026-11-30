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
}
