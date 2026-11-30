// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/decision-signing.ts at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the key is in lampd's own state folder. See Ported/PAPERCLIP.md.
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// What a decision does and what it was about, signed when it is proposed and verified before
/// anything of it is done: a line changed by hand in the file is refused (A-D04).
public struct DecisionSigning: Sendable {

    static let version = "decision-spec-v1"
    static let minimum = 32
    public static let variable = "LAMPBOARD_DECISION_KEY"

    let file: String
    let environment: [String: String]

    public init(paths: LampDPaths, environment: [String: String] = ProcessInfo.processInfo.environment) {
        file = paths.stateDirectory + "/secrets/decision-signing.key"
        self.environment = environment
    }

    // theirs: server/src/services/decision-signing.ts#resolveDecisionSigningSecret at dadbc495
    /// - Parameter create: a key is made only where a decision is first signed, never where one is verified.
    func secret(create: Bool) throws -> String {
        if let given = environment[Self.variable]?.trimmed, !given.isEmpty {
            guard given.count >= Self.minimum else { throw LampDError.invalid("\(Self.variable) must be at least \(Self.minimum) characters") }
            return given
        }
        if let known = try read() { return known }
        guard create else { throw LampDError.invalid("the key decisions are signed with is not there") }
        return try make()
    }

    /// Nil when there is none; a file of another account's, a link or an open one is refused or closed.
    private func read() throws -> String? {
        guard try exists(file) else { return nil }
        try close((file as NSString).deletingLastPathComponent, isFolder: true)
        try close(file, isFolder: false)
        let text = String(decoding: FileManager.default.contents(atPath: file) ?? Data(), as: UTF8.self).trimmed
        guard text.count >= Self.minimum else { throw LampDError.invalid("the key at \(file) is shorter than \(Self.minimum) characters") }
        return text
    }

    private func exists(_ path: String) throws -> Bool {
        var info = stat()
        if lstat(path, &info) == 0 { return true }
        guard errno == ENOENT || errno == ENOTDIR else { throw LampDError.io("\(path): \(String(cString: strerror(errno)))") }
        return false
    }

    private func close(_ path: String, isFolder: Bool) throws {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == (isFolder ? S_IFDIR : S_IFREG) else { throw LampDError.invalid("\(path) must be a \(isFolder ? "folder" : "regular file")") }
        guard info.st_uid == getuid() else { throw LampDError.invalid("\(path) must be this account's") }
        guard info.st_mode & 0o077 != 0 else { return }
        guard chmod(path, isFolder ? 0o700 : 0o600) == 0 else { throw LampDError.invalid("\(path) must be closed to others") }
    }

    /// Published whole, by a link that never takes the place of one another process made first.
    private func make() throws -> String {
        let folder = (file as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try close(folder, isFolder: true)
        let made = Data((0..<32).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        let temporary = "\(file).\(getpid()).\(UInt32.random(in: 0...UInt32.max)).tmp"
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw LampDError.io("could not write \(temporary)") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { unlink(temporary) }
        try handle.write(contentsOf: Data(made.utf8))
        try handle.synchronize()
        try handle.close()
        if link(temporary, file) == 0 { return made }
        guard errno == EEXIST, let other = try read() else { throw LampDError.io("could not make \(file)") }
        return other
    }

    // theirs: server/src/services/decision-signing.ts#signDecisionSpec at dadbc495
    public func sign(_ value: Engine.JSON, create: Bool = true) throws -> String {
        let key = SymmetricKey(data: Data(try secret(create: create).utf8))
        let code = HMAC<SHA256>.authenticationCode(for: Data("\(Self.version):\(try RequestDesk.text(value))".utf8), using: key)
        return "\(Self.version)." + code.map { String(format: "%02x", $0) }.joined()
    }

    // theirs: server/src/services/decision-signing.ts#verifyDecisionSpec at dadbc495
    /// Compared in the same time whatever it is.
    public func verify(_ value: Engine.JSON, _ signature: String) throws -> Bool {
        let expected = Array(try sign(value, create: false).utf8), actual = Array(signature.utf8)
        guard expected.count == actual.count else { return false }
        return zip(expected, actual).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// What is signed of a decision.
    static func spec(_ item: String, payload: Engine.JSON, snapshots: Engine.JSON, origin: [String?], expiresAt: Date) -> Engine.JSON {
        .object(["decision": .string(item), "payload": payload, "snapshots": snapshots, "origin": .array(origin.map { $0.map(Engine.JSON.string) ?? .null }),
                 "expiresAt": .string(EngineRowCodec.stamp(expiresAt))])
    }
}
