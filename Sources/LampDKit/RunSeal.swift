import Crypto
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// A seal lampd puts on what only its person's verbs write: a grant, a message to a run
/// (D270, D271). HMAC-SHA256 with a key in lampd's own state folder, closed to others; a
/// row or a file written past the verb, without the key, is not taken. A fence, not a wall:
/// a program of the same account that is not confined can read the key (D232).
public struct RunSeal: Equatable, Sendable {
    static let version = "seal-v1"
    let file: String

    public init(paths: LampDPaths) { file = paths.stateDirectory + "/secrets/run-seal.key" }

    /// - Parameter create: a key is made only where something is first sealed, never where it is read.
    func key(create: Bool) -> SymmetricKey? {
        if let known = read() { return known }
        guard create else { return nil }
        let folder = (file as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard closed(folder, folder: true) else { return nil }
        let temporary = "\(file).\(getpid()).\(UInt32.random(in: 0...UInt32.max)).tmp"
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        defer { unlink(temporary) }
        let made = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
        let written = made.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) } == made.count
        close(fd)
        // Published whole, never in the place of one another process made first.
        guard written, link(temporary, file) == 0 || errno == EEXIST else { return nil }
        return read()
    }

    private func read() -> SymmetricKey? {
        guard closed((file as NSString).deletingLastPathComponent, folder: true), closed(file, folder: false),
              let data = FileManager.default.contents(atPath: file), data.count == 32 else { return nil }
        return SymmetricKey(data: data)
    }

    /// This account's, of its kind, and closed to others; nil-safe: anything else is no key.
    private func closed(_ path: String, folder: Bool) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == (folder ? S_IFDIR : S_IFREG), info.st_uid == getuid() else { return false }
        return info.st_mode & 0o077 == 0
    }

    /// The seal of `text` of a kind; nil when no key can be had.
    public func seal(_ kind: String, _ text: String) -> String? {
        guard let key = key(create: true) else { return nil }
        return Self.code(key, kind, text)
    }

    /// Whether `seal` is lampd's own for `text`, compared in the same time whatever it is.
    public func holds(_ kind: String, _ text: String, _ seal: String?) -> Bool {
        guard let seal, let key = key(create: false) else { return false }
        let expected = Array(Self.code(key, kind, text).utf8), actual = Array(seal.utf8)
        guard expected.count == actual.count else { return false }
        return zip(expected, actual).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static func code(_ key: SymmetricKey, _ kind: String, _ text: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data("\(version):\(kind):\(text)".utf8), using: key)
        return "\(version)." + mac.map { String(format: "%02x", $0) }.joined()
    }
}
