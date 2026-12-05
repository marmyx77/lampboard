import Foundation
@testable import LampBoardCore
import TestKit

/// Row 41 of the Mac round of 4 December 2026: Claude Code's trust stops at a repository.
extension MoveHereSuite {
    static let repository = TestSuite("Move to LampBoard: a repository is trusted on its own", [
        TestCase("A git repository is its own: a trusted folder above it does not cover it (Claude Code 2.1.336, measured 04/12)") { t in
            // Real use, 4 December 2026 (row 41): lampd's team folder prova-squadra is a repository under a trusted
            // ~/Development, and `claude --resume` there stopped on «Do you trust this folder?».
            let root = NSTemporaryDirectory() + "trust-\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: root) }
            for folder in ["/dev/repo/.git", "/dev/repo/inner", "/dev/plain/inner"] {
                try? FileManager.default.createDirectory(atPath: root + folder, withIntermediateDirectories: true)
            }
            let above = config([root + "/dev": true])
            t.expect(!MoveHere.isTrusted(folder: root + "/dev/repo", config: above), "a repository under a trusted folder asks")
            t.expect(!MoveHere.isTrusted(folder: root + "/dev/repo/inner", config: above), "and so does a folder inside it")
            t.expect(MoveHere.isTrusted(folder: root + "/dev/plain/inner", config: above), "a folder in no repository is covered from above")
            let own = config([root + "/dev/repo": true])
            t.expect(MoveHere.isTrusted(folder: root + "/dev/repo", config: own), "the repository trusted itself")
            t.expect(MoveHere.isTrusted(folder: root + "/dev/repo/inner", config: own), "covers what is inside it")
        },
    ])
}
