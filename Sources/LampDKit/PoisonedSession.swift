// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/execute.ts at dadbc495, the poisoned
// session's file. MIT, Copyright (c) 2025 Paperclip AI. Changed: moved aside and
// never deleted, and only a plain file. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The transcript of a conversation the provider refuses for ever (E-E25): moved
/// out of where Claude Code would take it up again, and kept.
enum PoisonedSession {

    /// The name Claude Code gives a project's folder of conversations.
    static func folderName(_ directory: String) -> String {
        String(directory.map { $0.isASCII && ($0.isLetter || $0.isNumber) || $0 == "-" ? $0 : "-" })
    }

    // theirs: packages/adapters/claude-local/src/server/execute.ts#poisonedJsonlPath at dadbc495
    static func path(_ session: String, directory: String, config: String) -> String {
        "\(config)/projects/\(folderName(directory))/\(session).jsonl"
    }

    /// Where it was moved; nil when there is nothing to move, or it cannot be.
    static func setAside(_ session: String, directory: String, config: String, into trash: String, now: Date) -> String? {
        guard SessionId.resumable(session, adapter: .claude) != nil else { return nil }
        let real = URL(fileURLWithPath: directory).resolvingSymlinksInPath().path
        for folder in [directory, real] {
            let from = path(session, directory: folder, config: config)
            var info = stat()
            guard lstat(from, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
            let to = "\(trash)/\(session)-\(Int(now.timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).jsonl"
            guard (try? LampDPaths.makeDirectory(trash)) != nil, (try? FileManager.default.moveItem(atPath: from, toPath: to)) != nil else { return nil }
            return to
        }
        return nil
    }
}
