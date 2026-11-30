import Foundation
import CSysCalls
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The system's read(2), whichever C library this is built with.
private func systemRead(_ fd: Int32, _ buffer: UnsafeMutableRawPointer, _ count: Int) -> Int {
    #if canImport(Glibc)
    return Glibc.read(fd, buffer, count)
    #elseif canImport(Musl)
    return Musl.read(fd, buffer, count)
    #else
    return Darwin.read(fd, buffer, count)
    #endif
}

/// A file of `/proc`, read only when the kernel's proc filesystem holds it (verify7: a /proc of
/// tmpfs mounted in a user namespace of the asker's own said what it liked). A file of another
/// filesystem, a tmpfs or one bound over it, is nothing; so is one that cannot be opened.
public enum ProcFile {
    /// `PROC_SUPER_MAGIC`, `NSFS_MAGIC`.
    static let proc = 0x9fa0
    static let nsfs = 0x6e73_6673

    /// The filesystem an open file is on; a seam for the cases, which cannot mount a /proc of their own.
    nonisolated(unsafe) static var filesystem: (Int32) -> Int? = { fd in
        let type = lb_filesystem_type(fd)
        return type < 0 ? nil : Int(type)
    }

    /// Its bytes, when it is the kernel's.
    public static func read(_ path: String) -> Data? {
        #if os(Linux)
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard filesystem(fd) == proc else { return nil }
        var out = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = systemRead(fd, &buffer, buffer.count)
            if n < 0 { return nil }
            if n == 0 { return out }
            out.append(contentsOf: buffer[0..<n])
            if out.count > 8 << 20 { return nil }
        }
        #else
        return nil
        #endif
    }

    static func text(_ path: String) -> String? { read(path).map { String(decoding: $0, as: UTF8.self) } }

    /// A namespace's link, when the kernel's: the namespace file it opens is on nsfs.
    static func namespace(_ path: String) -> String? {
        #if os(Linux)
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard filesystem(fd) == nsfs else { return nil }
        return try? FileManager.default.destinationOfSymbolicLink(atPath: path)
        #else
        return nil
        #endif
    }

    /// A process's `stat`, when its own first word is that pid: a file bound over another's says another.
    static func stat(_ pid: Int32, read: (String) -> Data? = ProcFile.read) -> String? {
        guard let text = read("/proc/\(pid)/stat").map({ String(decoding: $0, as: UTF8.self) }),
              text.split(separator: " ", maxSplits: 1).first.flatMap({ Int32($0) }) == pid else { return nil }
        return text
    }
}
