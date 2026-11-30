import Foundation

extension StoreMigrations {
    /// Steps 27–29: lane C, checkout, sessions and wakes. Tables beside the contract's, keyed
    /// as its own: no column of `work`, `wakes` or `sessions` is added.
    static let checkout: [StoreMigration] = [
        StoreMigration(27, "what a piece of work waits for, and how it came to stand where it does", """
            CREATE TABLE workLinks (
                item TEXT NOT NULL, kind TEXT NOT NULL CHECK (kind IN ('blocked_by', 'child_of')), other TEXT NOT NULL,
                by TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY (item, kind, other), CHECK (item <> other)
            ) STRICT;
            CREATE INDEX workLinksOther ON workLinks (other, kind);
            CREATE TABLE workFacts (
                item TEXT PRIMARY KEY NOT NULL, assignment INTEGER NOT NULL, assignedBy TEXT, blockedAt TEXT, blockedBy TEXT,
                blockersEditedAt TEXT, doneAt TEXT, updatedAt TEXT NOT NULL
            ) STRICT;
            """),
    ]
}
