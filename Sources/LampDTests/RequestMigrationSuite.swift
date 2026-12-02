import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The steps of the store this lane adds (60 to 69), on a store of before them with rows in it:
/// killed at every point of each, finished by the next start, with every row as it was.
enum RequestMigrationSuite {

    static let mine = StoreMigrations.all.filter { (60...69).contains($0.number) }.map(\.number)
    static func upTo(_ number: Int) -> [StoreMigration] { StoreMigrations.all.filter { $0.number <= number } }

    /// A store as a `lampd` before these steps left it.
    static func old(_ p: LampDPaths) throws {
        let store = try Store.open(p, migrations: upTo(59))
        try store.write { tx in
            let at = "2026-01-01T00:00:00.000Z"
            for (n, state) in ["pending", "accepted", "expired"].enumerated() {
                try tx.query("INSERT INTO requests (item, project, kind, schemaVersion, payload, state, continuation, resolver, version, createdAt, updatedAt) VALUES (?, 'shop', 'request_confirmation', 1, ?, ?, 'none', 'person', 1, ?, ?)",
                             [.text("r\(n)"), .text(#"{"kind":"request_confirmation","payload":{"version":1,"prompt":"Go \#(n)?"}}"#), .text(state), .text(at), .text(at)])
            }
            for (id, item, type, primary) in [("p1", "a", "branch", 1), ("p2", "a", "commit", 0), ("p3", "b", "commit", 1), ("p4", "b", "branch", 0)] {
                try tx.query("INSERT INTO products (id, item, project, type, provider, title, state, isPrimary, health, version, createdAt, updatedAt) VALUES (?, ?, 'shop', ?, 'agent', 'T', 'active', ?, 'unknown', 1, ?, ?)",
                             [.text(id), .text(item), .text(type), .int(Int64(primary)), .text(at), .text(at)])
            }
        }
    }

    static func rows(_ store: Store) throws -> [String] {
        try store.read { tx in
            try tx.query("SELECT item, state, payload FROM requests ORDER BY item").map { "\($0["item"]?.text ?? "") \($0["state"]?.text ?? "") \($0["payload"]?.text ?? "")" }
                + tx.query("SELECT id, item, type, isPrimary FROM products ORDER BY id").map { "\($0["id"]?.text ?? "") \($0["item"]?.text ?? "") \($0["type"]?.text ?? "") \($0["isPrimary"]?.int ?? -1)" }
        }
    }

    static let suite = TestSuite("lampd: this lane's steps of the store", [

        TestCase("killed in the middle of each step: applied whole or not at all, the copy made first, finished by the next start, every row as it was") { t in
            t.expectEqual(mine, [60, 61, 62, 63, 64, 65, 66, 67, 68, 69], "the steps there are: one more is one more here")
            for number in mine {
                for point in [StoreFault.migrationBackedUp, .migrationApplied, .migrationBeforeCommit, .migrationCommitted] {
                    let name = "\(number) at \(point.rawValue)"
                    StoreSuite.with(t) { p in
                        try old(p)
                        // Every step before it, so that the kill lands in this one.
                        let before = try rows(try Store.open(p, migrations: upTo(number - 1)))
                        let out = StoreChild.finish(StoreChild.spawn(["migrate-to", p.home, "\(number)", point.rawValue]))
                        t.expect(out.signalled && out.status == SIGKILL, "\(name): killed, \(out)")
                        let raw = try SQLiteConnection(path: Store.file(p), create: false)
                        let applied = try raw.run("SELECT number FROM migrations ORDER BY number").compactMap { $0["number"]?.int }
                        t.expectEqual(applied.contains(number), point == .migrationCommitted, "\(name): the step and its name go together")
                        t.expectEqual(try there(number, raw), point == .migrationCommitted, "\(name): whole or not at all")
                        let copies = try FileManager.default.contentsOfDirectory(atPath: Store.backups(p)).filter { $0.hasSuffix(".db") }
                        t.expect(!copies.isEmpty, "\(name): the copy was made first")
                        t.expectEqual(StoreChild.finish(StoreChild.spawn(["migrate-to", p.home, "\(number)"])).said, ["migrated"], "\(name): finished by the next start")
                        let after = try Store.open(p)
                        try after.check()
                        t.expectEqual(try after.appliedSteps(), StoreMigrations.all.map(\.number), name)
                        t.expectEqual(try rows(after), before, "\(name): every row as it was")
                        t.expectEqual(try after.read { try $0.all(Engine.Request.self, order: "item") }.map(\.bound), [nil, nil, nil], "\(name): read by this lampd")
                    }
                }
            }
        },

        TestCase("after them: two primaries of two types on one item, and not two of one; a decision has its request; an old row is answered") { t in
            StoreSuite.with(t) { p in
                try old(p)
                let store = try Store.open(p)
                try store.write { try $0.query("UPDATE products SET isPrimary = 1 WHERE id = 'p2'") }
                t.expectEqual(try? store.write { try $0.query("UPDATE products SET type = 'branch' WHERE id = 'p2'") }.count, nil, "two of one type")
                t.expectEqual(try? store.write { tx in _ = try tx.query("INSERT INTO decisions (item, project, state, snapshots, signature, expiresAt, version, createdAt, updatedAt) VALUES ('none', 'shop', 'open', '{}', '', '', 1, '', '')"); return 1 }, nil, "with no request")
                t.expectEqual(try store.read { try $0.get(Engine.Request.self, "r0") }.flatMap { RequestDesk.request($0)?.heading }, "Go 0?")
            }
        },

        TestCase("a lampd of before these steps does not open a store that has them") { t in
            StoreSuite.with(t) { p in
                try old(p)
                _ = try Store.open(p)
                t.expect((try? Store.open(p, migrations: upTo(59))) == nil, "a step it does not know")
            }
        },
    ])

    /// What a step leaves, seen in the file.
    static func there(_ number: Int, _ raw: SQLiteConnection) throws -> Bool {
        switch number {
        case 60: return try raw.run("SELECT sql FROM sqlite_schema WHERE name = 'productsPrimary'").first?["sql"]?.text?.contains("type") == true
        case 61: return try raw.run("SELECT name FROM pragma_table_info('requests')").contains { $0["name"]?.text == "bound" }
        case 62: return try !raw.run("SELECT 1 FROM sqlite_schema WHERE name IN ('decisions', 'decisionEffects', 'itemLinks')").isEmpty
        case 63: return try !raw.run("SELECT 1 FROM sqlite_schema WHERE name = 'planRuns'").isEmpty
        case 66: return try raw.run("SELECT name FROM pragma_table_info('decisions')").contains { $0["name"]?.text == "proof" }
        case 65: return try !raw.run("SELECT 1 FROM sqlite_schema WHERE name IN ('requiredReviews', 'reviewCards', 'requestAliases')").isEmpty
        case 67: return try !raw.run("SELECT 1 FROM sqlite_schema WHERE name = 'workReviews'").isEmpty
        case 68: return try !raw.run("SELECT 1 FROM sqlite_schema WHERE name = 'madeStars'").isEmpty
        case 69: return try !raw.run("SELECT 1 FROM sqlite_schema WHERE name = 'productStars'").isEmpty
        default: return try !raw.run("SELECT 1 FROM sqlite_schema WHERE name IN ('reviews', 'reviewRevisions', 'reviewNotes')").isEmpty
        }
    }
}
