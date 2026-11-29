import Foundation

extension StoreMigrations {
    /// Steps 60–69: lane 6, requests and products.
    static let requests: [StoreMigration] = [
        // One primary a type on an item (A-W03), where the contract had one an item.
        StoreMigration(60, "one primary product a type", """
        DROP INDEX productsPrimary;
        CREATE UNIQUE INDEX productsPrimary ON products(item, type) WHERE isPrimary = 1;
        """),
        // What a request is about, at the version it was asked of (A-I09).
        StoreMigration(61, "what a request is bound to", "ALTER TABLE requests ADD COLUMN bound TEXT"),
    ]
}
