import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// A run's temporary folder (E-E32): Paperclip's cases,
/// server/src/services/run-scratch.test.ts at dadbc495.
enum RunScratchSuite {

    static func root() -> String {
        let path = (NSTemporaryDirectory() as NSString).standardizingPath + "/sweep-test-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    static func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    /// A folder a run left.
    static func leave(_ root: String, _ run: String, instance: String = "me", at: Date = Date()) -> String {
        ((try? RunScratch.prepare(instance: instance, run: run, root: root, now: at)) ?? RunScratch(folder: "/none", mark: .init(instance: "", run: "", createdAt: at))).folder
    }

    static func states(_ known: [String: RunScratch.RunState]) -> (String) -> RunScratch.RunState { { known[$0] ?? .unknown } }

    static let suite = TestSuite("lampd: a run's temporary folder", [

        TestCase("E-E32: its own is taken away, and nothing else is") { t in
            let root = root()
            defer { try? FileManager.default.removeItem(atPath: root) }
            func made(_ run: String) -> RunScratch { try! RunScratch.prepare(instance: "me", run: run, root: root, now: Date()) }
            // theirs: server/src/services/run-scratch.test.ts › heartbeat run scratch cleanup › removes only a marked run-owned scratch directory
            let own = made("T-1#1")
            _ = FileManager.default.createFile(atPath: own.folder + "/cache.txt", contents: Data("cache".utf8))
            t.expectEqual(own.clean(root: root), .removed)
            t.expect(!exists(own.folder), "gone")
            t.expectEqual(own.clean(root: root), .missing)
            // theirs: server/src/services/run-scratch.test.ts › heartbeat run scratch cleanup › preserves paperclip-named directories without the ownership marker
            let bare = root + "/lampboard-run-unmarked-x"
            try? FileManager.default.createDirectory(atPath: bare, withIntermediateDirectories: true)
            t.expectEqual(RunScratch(folder: bare, mark: own.mark).clean(root: root), .unmarked)
            t.expect(exists(bare), "stays")
            // theirs: server/src/services/run-scratch.test.ts › heartbeat run scratch cleanup › preserves marked scratch when the marker owner does not match the run
            let other = made("T-2#1")
            t.expectEqual(RunScratch(folder: other.folder, mark: .init(instance: "me", run: "T-3#1", createdAt: Date())).clean(root: root), .notItsOwn)
            t.expectEqual(RunScratch(folder: other.folder, mark: .init(instance: "another", run: "T-2#1", createdAt: Date())).clean(root: root), .notItsOwn)
            t.expect(exists(other.folder), "stays")
            // theirs: server/src/services/run-scratch.test.ts › heartbeat run scratch cleanup › skips cleanup while the run process group is still alive
            t.expectEqual(other.clean(root: root, alive: { true }), .alive)
            t.expect(exists(other.folder), "stays")
            // Nothing outside the folder of temporary files, whatever its mark.
            let deep = root + "/in"
            try? FileManager.default.createDirectory(atPath: deep, withIntermediateDirectories: true)
            let away = try! RunScratch.prepare(instance: "me", run: "T-4#1", root: deep, now: Date())
            t.expectEqual(away.clean(root: root), .unmarked)
            t.expect(exists(away.folder), "stays")
            let mode = (try? FileManager.default.attributesOfItem(atPath: own.folder.isEmpty ? "" : other.folder))?[.posixPermissions] as? Int
            t.expectEqual(mode, 0o700, "nobody else's to read")
        },

        TestCase("E-E32: a temporary folder somebody chose stays theirs") { t in
            // theirs: server/src/services/run-scratch.test.ts › heartbeat run scratch cleanup › builds explicit scratch env without clobbering configured temp dirs
            let s = RunScratch(folder: "/tmp/lampboard-run-x", mark: .init(instance: "me", run: "x", createdAt: Date()))
            t.expectEqual(s.variables(over: ["TMPDIR": "/custom/tmp", "TEMP": " "]), ["LAMPBOARD_RUN_SCRATCH": s.folder, "TEMP": s.folder, "TMP": s.folder])
        },

        TestCase("E-E32: what a run killed outright left is taken away; the active, the unmarked and another service's stay") { t in
            let root = root()
            defer { try? FileManager.default.removeItem(atPath: root) }
            // theirs: server/src/services/run-scratch.test.ts › orphaned run scratch sweep › removes leftover attempt dirs of a terminal run, keeps active and unmarked dirs
            let a = leave(root, "done#1"), b = leave(root, "done#1"), live = leave(root, "live#1")
            for other in ["lampboard-run-x-nomark", "other-x"] { try? FileManager.default.createDirectory(atPath: root + "/" + other, withIntermediateDirectories: true) }
            var from = 0
            let swept = RunScratch.sweep(instance: "me", root: root, from: &from, state: states(["done#1": .ended, "live#1": .active]))
            t.expectEqual(swept.removed.sorted(), [a, b].sorted())
            t.expect(!exists(a) && !exists(b) && exists(live) && exists(root + "/lampboard-run-x-nomark") && exists(root + "/other-x"), "\(swept)")
            // theirs: server/src/services/run-scratch.test.ts › orphaned run scratch sweep › keeps dirs whose run this instance cannot see, however old
            let foreign = leave(root, "elsewhere#1", at: Date() - 48 * 3600), theirs = leave(root, "done#1", instance: "another")
            _ = RunScratch.sweep(instance: "me", root: root, from: &from, state: states(["done#1": .ended]))
            t.expect(exists(foreign) && exists(theirs), "kept, however old, and whatever this one knows of a run of that name")
            // theirs: server/src/services/run-scratch.test.ts › orphaned run scratch sweep › limits a per-run sweep to that run
            let one = leave(root, "a#1"), two = leave(root, "b#1"), near = leave(root, "a#12")
            let known = states(["a#1": .ended, "b#1": .ended, "a#12": .ended])
            _ = RunScratch.sweep(instance: "me", run: "a#1", root: root, from: &from, state: known)
            t.expect(!exists(one) && exists(two) && exists(near), "that run's alone")
            let twin = leave(root, "A#1")
            _ = RunScratch.sweep(instance: "me", run: "a#1", root: root, from: &from, state: { _ in .ended })
            t.expect(exists(twin), "not one whose folder is named the same")
            // theirs: server/src/services/run-scratch.test.ts › orphaned run scratch sweep › finds a run's dirs for a per-run sweep regardless of unrelated entries
            for i in 0..<4 { _ = leave(root, "c\(i)#1") }
            _ = RunScratch.sweep(instance: "me", run: "b#1", root: root, from: &from, maxScan: 1, state: known)
            t.expect(!exists(two), "found past the others")
        },

        TestCase("E-E32: a sweep is bounded, hides nothing for ever, and follows no link") { t in
            let root = root()
            defer { try? FileManager.default.removeItem(atPath: root) }
            // theirs: server/src/services/run-scratch.test.ts › orphaned run scratch sweep › reaches orphans past the scan limit on repeated sweeps
            let kept = [leave(root, "keep1#1"), leave(root, "keep2#1")], orphan = leave(root, "zz#1")
            let known = states(["keep1#1": .active, "keep2#1": .active, "zz#1": .ended])
            var from = 0, n = 0
            while n < 3, exists(orphan) {
                _ = RunScratch.sweep(instance: "me", root: root, from: &from, maxScan: 2, state: known)
                n += 1
            }
            t.expect(!exists(orphan) && kept.allSatisfy(exists), "after \(n)")
            // theirs: server/src/services/run-scratch.test.ts › orphaned run scratch sweep › does not follow symlinks and bounds removals per sweep
            let outside = Self.root()
            defer { try? FileManager.default.removeItem(atPath: outside) }
            let target = leave(outside, "t#1")
            try? FileManager.default.createSymbolicLink(atPath: root + "/lampboard-run-link", withDestinationPath: target)
            let inner = leave(root, "link#1")
            try? FileManager.default.removeItem(atPath: inner + "/.lampboard-run-scratch.json")
            try? FileManager.default.createSymbolicLink(atPath: inner + "/.lampboard-run-scratch.json", withDestinationPath: target + "/.lampboard-run-scratch.json")
            let many = [leave(root, "t#1"), leave(root, "t#1"), leave(root, "t#1")]
            try? FileManager.default.createSymbolicLink(atPath: many[0] + "/out", withDestinationPath: outside)
            let ended = states(["t#1": .ended, "link#1": .ended])
            let swept = RunScratch.sweep(instance: "me", root: root, from: &from, maxRemove: 2, state: ended)
            t.expectEqual(swept.removed.count, 2)
            t.expect(swept.truncated, "said")
            t.expectEqual(many.filter(exists).count, 1)
            _ = RunScratch.sweep(instance: "me", root: root, from: &from, state: ended)
            t.expect(exists(target) && exists(outside) && exists(inner), "through no link, of a folder or of a mark")
        },
    ])
}
