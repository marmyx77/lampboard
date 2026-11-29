#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

enum RunLogHash {
    /// A file's SHA-256, read a piece at a time; nil when it cannot be read.
    static func file(_ path: String) -> String? {
        let fd = RunLogFiles.openRead(path)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var hash = SHA256()
        var at = 0
        while true {
            guard let bytes = try? posixRead(fd, at: at, 1 << 20) else { return nil }
            if bytes.isEmpty { return hash.finalize().map { String(format: "%02x", $0) }.joined() }
            hash.update(data: bytes)
            at += bytes.count
        }
    }
}
