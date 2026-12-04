// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/run-scratch.ts at dadbc495. MIT, Copyright (c) 2025
// Paperclip AI. Changed: whose it is said by the store, the task and the run; the
// sweep's place is its caller's. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// A run's own temporary folder (E-E32): with a mark that says whose it is, taken
/// away when the run is over and nothing of it lives; what a run killed outright
/// left is taken away later. Nothing without the mark is ever touched.
public struct RunScratch: Equatable, Sendable {

    // theirs: server/src/services/run-scratch.ts#HeartbeatRunScratchMetadata at dadbc495
    public struct Mark: Codable, Equatable, Sendable {
        public var version = 1
        /// Whose store it is: two services on one machine share the folder of temporary files.
        public var instance: String
        public var run: String
        public var createdAt: Date

        public init(instance: String, run: String, createdAt: Date) {
            self.instance = instance
            self.run = run
            self.createdAt = createdAt
        }
    }

    public enum Cleanup: String, Sendable { case removed, missing, unmarked, notItsOwn = "not_its_own", alive }
    /// `unknown`: not this service's to say. Never removed.
    public enum RunState: Sendable { case ended, active, unknown }

    public static let markName = ".lampboard-run-scratch.json"
    static let prefix = "lampboard-run-"
    static let temporaryKeys = ["TMPDIR", "TEMP", "TMP"]
    public static let maxScan = 500
    public static let maxRemove = 100

    public let folder: String
    public let mark: Mark

    public init(folder: String, mark: Mark) {
        self.folder = folder
        self.mark = mark
    }

    // theirs: server/src/services/run-scratch.ts#sanitizePathSegment at dadbc495
    static func segment(_ text: String) -> String {
        var out = ""
        for c in text.lowercased() {
            let kept = c.isASCII && (c.isLetter || c.isNumber || c == "." || c == "_")
            if kept { out.append(c) } else if !out.hasSuffix("-") { out.append("-") }
        }
        out = String(out.drop { $0 == "-" }.prefix(40))
        while let last = out.last, last == "-" || last == "." { out.removeLast() }
        return out.isEmpty ? "run" : out
    }

    public static var root: String { (NSTemporaryDirectory() as NSString).standardizingPath }

    /// Where a run's own folder is made: in lampd's folder of runs, never in the folder of
    /// temporary files lampd inherited from whoever started it.
    public static func root(_ paths: LampDPaths) -> String { (paths.stateDirectory as NSString).standardizingPath + "/run-scratch" }

    // theirs: server/src/services/run-scratch.ts#prepareHeartbeatRunScratch at dadbc495
    public static func prepare(instance: String, run: String, root: String = root, now: Date) throws -> RunScratch {
        var template = Array("\(root)/\(prefix)\(segment(run))-XXXXXX".utf8CString)
        guard mkdtemp(&template) != nil else { throw RunSpawn.Failure(code: errno) }
        let folder = String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let mark = Mark(instance: instance, run: run, createdAt: now)
        guard FileManager.default.createFile(atPath: folder + "/" + markName, contents: try TaskContract.encoder.encode(mark), attributes: [.posixPermissions: 0o600]) else {
            rmdir(folder)
            throw RunSpawn.Failure(code: EIO)
        }
        return RunScratch(folder: folder, mark: mark)
    }

    /// What the run is told: a temporary folder somebody chose stays theirs.
    // theirs: server/src/services/run-scratch.ts#buildHeartbeatRunScratchEnv at dadbc495
    public func variables(over configured: [String: String]) -> [String: String] {
        var out = [RunVariables.scratch: folder]
        for key in Self.temporaryKeys where configured[key]?.trimmingCharacters(in: .whitespaces).isEmpty != false { out[key] = folder }
        return out
    }

    // theirs: server/src/services/run-scratch.ts#readMarker at dadbc495
    static func read(_ folder: String) -> Mark? {
        let path = folder + "/" + markName
        guard isPlain(path, S_IFREG), let data = FileManager.default.contents(atPath: path), let mark = try? TaskContract.decoder.decode(Mark.self, from: data), mark.version == 1 else { return nil }
        return mark
    }

    private static func isPlain(_ path: String, _ kind: mode_t) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == kind
    }

    // theirs: server/src/services/run-scratch.ts#cleanupHeartbeatRunScratch at dadbc495
    @discardableResult
    public func clean(root: String = root, alive: () -> Bool = { false }) -> Cleanup {
        let name = (folder as NSString).lastPathComponent
        guard (folder as NSString).deletingLastPathComponent == root, name.hasPrefix(Self.prefix) else { return .unmarked }
        guard Self.isPlain(folder, S_IFDIR) else { return .missing }
        guard let found = Self.read(folder) else { return .unmarked }
        guard found.instance == mark.instance, found.run == mark.run else { return .notItsOwn }
        if alive() { return .alive }
        return (try? FileManager.default.removeItem(atPath: folder)) == nil ? .missing : .removed
    }

    public struct Sweep: Equatable, Sendable {
        public var removed: [String] = []
        public var kept = 0
        public var truncated = false
    }

    /// What runs that ended left behind. `from` is where the last sweep stopped:
    /// what is always kept does not keep what comes after it out of sight.
    /// - Parameter run: that run's alone, whatever else there is.
    // theirs: server/src/services/run-scratch.ts#sweepOrphanedRunScratch at dadbc495
    public static func sweep(instance: String, run: String? = nil, root: String = root, from: inout Int, maxScan: Int = maxScan, maxRemove: Int = maxRemove,
                             state: (String) -> RunState) -> Sweep {
        var out = Sweep()
        let needle = run.map { prefix + segment($0) + "-" } ?? prefix
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter { $0.hasPrefix(needle) && isPlain(root + "/" + $0, S_IFDIR) }.sorted()
        guard !names.isEmpty else { return out }
        let start = run == nil ? from % names.count : 0
        for i in names.indices {
            if run == nil, i >= maxScan {
                out.truncated = true
                from = start + i
                return out
            }
            let folder = root + "/" + names[(start + i) % names.count]
            guard let mark = read(folder), mark.instance == instance, run == nil || mark.run == run, state(mark.run) == .ended else {
                out.kept += 1
                continue
            }
            guard out.removed.count < maxRemove else {
                out.truncated = true
                out.kept += 1
                continue
            }
            // Looked at again: never through a link put in its place.
            if isPlain(folder, S_IFDIR), (try? FileManager.default.removeItem(atPath: folder)) != nil { out.removed.append(folder) } else { out.kept += 1 }
        }
        from = 0
        return out
    }
}
