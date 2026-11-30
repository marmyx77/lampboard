import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// A run's folder opened once, through no link, and known by what the kernel calls it: the spawn
/// goes into that open folder (`fchdir`), never into a name read again (E-K1, E-K2). Two looks
/// that read a path at two moments can each be shown another folder.
public enum FolderGate {

    /// The folder at `real`, every component opened without following a link; nil when one is a
    /// link or not a folder. The caller closes it.
    public static func open(_ real: String) -> Int32? {
        guard real.hasPrefix("/") else { return nil }
        #if os(Linux)
        // O_PATH, which Glibc does not name to Swift: a folder held, nothing of it read.
        let flags = Int32(0o10000000) | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        #else
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        #endif
        var fd = Glibc_open("/", flags)
        guard fd >= 0 else { return nil }
        for part in real.split(separator: "/", omittingEmptySubsequences: true) {
            guard part != "..", part != "." else { close(fd); return nil }
            let next = openat(fd, String(part), flags)
            close(fd)
            guard next >= 0 else { return nil }
            fd = next
        }
        return fd
    }

    /// The device and inode of an open folder.
    public static func identity(_ fd: Int32) -> (UInt64?, UInt64?) {
        var info = stat()
        guard fstat(fd, &info) == 0 else { return (nil, nil) }
        return (UInt64(info.st_dev), UInt64(info.st_ino))
    }

    /// The folder a run was given, opened, and refused when it is not the same one now: the fd
    /// the spawn goes into, or why not. The caller closes it.
    public static func open(_ given: FolderGuard.Given) -> Result<Int32, FolderRefusal> {
        guard let fd = open(given.real) else { return .failure(FolderRefusal(.moved, "\(given.path) is not where it was, or a link stands in its way")) }
        let (device, inode) = identity(fd)
        guard let wantDevice = given.device, let wantInode = given.inode else { return .success(fd) }
        guard device == wantDevice, inode == wantInode else {
            close(fd)
            return .failure(FolderRefusal(.moved, "\(given.path) is another folder than the one it was given"))
        }
        return .success(fd)
    }

    private static func Glibc_open(_ path: String, _ flags: Int32) -> Int32 { path.withCString { openat(AT_FDCWD, $0, flags) } }
}
