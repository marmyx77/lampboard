// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/agent-instructions.ts and agent-instruction-files.ts at
// dadbc495 (the bundle's paths, what is junk, what is binary) and
// ui/src/pages/agent-detail/instruction-file-date.ts. MIT, Copyright (c) 2025
// Paperclip AI. Changed: one root, the role's folder in its team; no roots elsewhere
// and no prompt fields of old. See Ported/PAPERCLIP.md.
import Foundation

/// The files of a role (T-I01): its `AGENTS.md` and what sits beside it in
/// `agents/<role>/`. The pure part: which paths are its files.
public enum RoleBundle {

    public static let entry = "AGENTS.md"
    public static let maxBytes = TeamFormat.maxFileBytes
    static let junkFiles: Set<String> = [".DS_Store", "Thumbs.db", "Desktop.ini"]
    static let junkFolders: Set<String> = [".git", ".nox", ".pytest_cache", ".ruff_cache", ".tox", ".venv", "__pycache__", "node_modules", "venv"]
    /// Names LampBoard keeps for itself.
    static let reserved = ".lampboard"

    public struct File: Codable, Equatable, Sendable {
        /// Relative to the role's folder.
        public var path: String
        public var size: Int
        /// Said only when it was seen: a file's own modification date.
        public var updatedAt: Date?
        /// Only when this program made the file.
        public var createdAt: Date?
        public var binary: Bool
        public var isEntry: Bool { path == RoleBundle.entry }
        public init(path: String, size: Int, updatedAt: Date? = nil, createdAt: Date? = nil, binary: Bool) {
            self.path = path
            self.size = size
            self.updatedAt = updatedAt
            self.createdAt = createdAt
            self.binary = binary
        }
        enum CodingKeys: String, CodingKey { case path, size, updatedAt, createdAt, binary }
    }

    // theirs: server/src/services/agent-instructions.ts#normalizeRelativeFilePath at dadbc495
    /// Why a path is not one of the role's files; nil when it can be.
    public static func problem(_ path: String) -> String? {
        // By scalar, as the disk reads it: a mark that combines with a «/» hides it from a Character.
        let scalars = path.unicodeScalars
        let parts = parts(path)
        if path.isEmpty || path.utf8.count > 512 { return "a file has a path" }
        if scalars.first == "/" || path.range(of: "^[A-Za-z]:", options: .regularExpression) != nil || scalars.contains(where: { $0 == "\\" || $0.value < 32 || $0.value == 127 }) {
            return "\(path.debugDescription) is not a path inside the role's folder"
        }
        if parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) { return "\(path) is not a path inside the role's folder" }
        if parts[0].lowercased().hasPrefix(reserved) { return "\(path) is LampBoard's own" }
        if isJunk(path) { return "\(path) is not a file a role keeps" }
        return nil
    }

    static func parts(_ path: String) -> [String] { path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).map { String($0) } }

    /// The folders on the way to a path.
    public static func folders(_ path: String) -> [String] { parts(path).dropLast() }

    /// A name a disk that does not tell cases apart takes for the role's own entry.
    public static func isEntryTwin(_ path: String) -> Bool { path != entry && path.lowercased() == entry.lowercased() }

    // theirs: server/src/services/agent-instructions.ts#shouldIgnoreInstructionsEntry at dadbc495
    public static func isJunk(_ path: String) -> Bool {
        let parts = parts(path).filter { !$0.isEmpty }
        guard let name = parts.last else { return true }
        return parts.contains(where: junkFolders.contains) || junkFiles.contains(name) || name.hasPrefix("._")
            || [".pyc", ".pyo"].contains { name.hasSuffix($0) }
    }

    /// Text is UTF-8 without a NUL.
    public static func isBinary(_ data: Data) -> Bool { data.prefix(8192).contains(0) || String(data: data, encoding: .utf8) == nil }

    // theirs: ui/src/pages/agent-detail/instruction-file-date.ts#instructionFileDateLabel at dadbc495
    /// «Last updated …», «Date created …», or that it is not known: a date nobody
    /// recorded is not made up.
    public static func dateLabel(_ file: File?, format: (Date) -> String) -> String {
        if let at = file?.updatedAt { return "Last updated \(format(at))" }
        if let at = file?.createdAt { return "Date created \(format(at))" }
        return "Date unavailable"
    }
}
