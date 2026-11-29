import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Where `lampd` says what it did: standard error for the service (systemd
/// keeps it in the journal), a file in its state folder for the forced command,
/// whose standard error would go to the phone.
public struct LampDLog: Sendable {
    public let file: String?

    public init(file: String?) { self.file = file }

    public func write(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = "\(stamp) lampd[\(getpid())]: \(line)\n"
        guard let file else {
            FileHandle.standardError.write(Data(text.utf8))
            return
        }
        // Kept small: a forced command runs on every connection of every phone.
        if let size = (try? FileManager.default.attributesOfItem(atPath: file))?[.size] as? Int, size > 1_048_576 {
            try? FileManager.default.removeItem(atPath: file + ".1")
            try? FileManager.default.moveItem(atPath: file, toPath: file + ".1")
        }
        if !FileManager.default.fileExists(atPath: file) {
            _ = FileManager.default.createFile(atPath: file, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = FileHandle(forWritingAtPath: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(text.utf8))
    }
}
