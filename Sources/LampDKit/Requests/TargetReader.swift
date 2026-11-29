#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import LampBoardCore

/// What a target is at now, read by `lampd` itself and never as an agent says (A-I09).
public struct TargetReader: Sendable {

    public enum Now: Sendable, Equatable {
        /// Its version.
        case at(String)
        /// It is no more.
        case gone
        /// It cannot be looked at: neither the same nor another.
        case cannotTell(String)
    }

    /// The largest file whose bytes are read.
    static let maxBytes = 64 * 1024 * 1024
    static let deadline: TimeInterval = 5

    let look: @Sendable (ItemTarget) -> Now
    public init(look: @escaping @Sendable (ItemTarget) -> Now = { TargetReader.read($0) }) { self.look = look }

    public static func read(_ target: ItemTarget) -> Now {
        guard let folder = target.folder else { return target.revision.map(Now.at) ?? .cannotTell("only its author knows its version") }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else { return .cannotTell("\(folder) is not there") }
        switch target.kind {
        case .file: return file(folder, target.path ?? "").map { .at(sha256($0)) } ?? fileState(folder, target.path ?? "")
        case .commit: return commit(folder, target.ref ?? "")
        case .artifact, .custom: return target.revision.map(Now.at) ?? .cannotTell("only its author knows its version")
        }
    }

    // MARK: a file

    /// A regular file inside its folder, links followed: nil when it is none, or too large.
    static func file(_ folder: String, _ path: String) -> Data? {
        guard let real = inside(folder, path), let size = size(real), size <= maxBytes else { return nil }
        return FileManager.default.contents(atPath: real)
    }

    private static func fileState(_ folder: String, _ path: String) -> Now {
        let whole = (folder as NSString).appendingPathComponent(path)
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: whole)) != nil || FileManager.default.fileExists(atPath: whole) else { return .gone }
        guard let real = inside(folder, path) else { return .cannotTell("\(path) is not a file inside its folder") }
        if let size = size(real), size > maxBytes { return .cannotTell("\(path) is over \(maxBytes / 1024 / 1024) MB") }
        return .cannotTell("\(path) cannot be read")
    }

    /// Where a path really is, when it stays inside.
    static func inside(_ folder: String, _ path: String) -> String? {
        guard FileRef.problem(path) == nil else { return nil }
        let root = URL(fileURLWithPath: folder).resolvingSymlinksInPath().path
        let real = URL(fileURLWithPath: (folder as NSString).appendingPathComponent(path)).resolvingSymlinksInPath().path
        return real.hasPrefix(root + "/") ? real : nil
    }

    private static func size(_ path: String) -> Int? {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: path), facts[.type] as? FileAttributeType == .typeRegular else { return nil }
        return (facts[.size] as? NSNumber)?.intValue
    }

    public static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    // MARK: a commit

    private static func commit(_ folder: String, _ ref: String) -> Now {
        let words = ["-C", folder, "rev-parse", "--verify", "--quiet", "--end-of-options", ref + "^{commit}"]
        guard let out = try? Command.run("/usr/bin/env", ["git"] + words, deadline: deadline) else { return .cannotTell("git does not answer in \(folder)") }
        let id = out.output.trimmed
        if out.succeeded, ItemTarget.isHex(id, 40) || ItemTarget.isHex(id, 64) { return .at(id) }
        // With «--quiet» a name that is none exits 1 and says nothing; the rest is git's own trouble.
        return out.status == 1 ? .gone : .cannotTell("git cannot read \(folder)")
    }
}

/// The bytes of a version that was put to the person, kept as they were (A-I09): by their
/// own sum, so that the same bytes are kept once and none can be changed unseen.
public struct TargetCopies: Sendable {
    /// Of one version; a larger one is bound and judged, and not kept.
    static let maxBytes = 2 * 1024 * 1024
    /// Of all.
    static let maxTotal = 200 * 1024 * 1024

    let folder: String
    public init(paths: LampDPaths) { folder = paths.stateDirectory + "/targets" }

    func path(_ sha: String) -> String { "\(folder)/\(sha)" }

    /// - Returns: whether it is kept.
    @discardableResult
    func keep(_ data: Data) throws -> Bool {
        guard data.count <= Self.maxBytes else { return false }
        let path = path(TargetReader.sha256(data))
        if FileManager.default.fileExists(atPath: path) { return true }
        guard total() + data.count <= Self.maxTotal else { return false }
        try LampDPaths.makeDirectory(folder)
        try AtomicFile.write(data, to: path)
        return true
    }

    /// The bytes of a version, if they are still its own.
    public func read(_ sha: String) -> Data? {
        guard ItemTarget.isHex(sha, 64), let data = FileManager.default.contents(atPath: path(sha)), TargetReader.sha256(data) == sha else { return nil }
        return data
    }

    private func total() -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).reduce(0) { sum, name in
            sum + (((try? FileManager.default.attributesOfItem(atPath: path(name)))?[.size] as? NSNumber)?.intValue ?? 0)
        }
    }
}
