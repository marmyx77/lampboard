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
        StoreMigration(28, "what a session was begun with, what the person asks of the next, and where a piece of work stands", """
            CREATE TABLE runConfigs (run TEXT PRIMARY KEY NOT NULL, adapter TEXT NOT NULL, folder TEXT NOT NULL, parts TEXT NOT NULL) STRICT;
            CREATE TABLE sessionAsks (scope TEXT PRIMARY KEY NOT NULL, run TEXT, by TEXT NOT NULL, at TEXT NOT NULL) STRICT;
            CREATE TABLE sessionPolicies (role TEXT PRIMARY KEY NOT NULL, policy TEXT NOT NULL, by TEXT NOT NULL, at TEXT NOT NULL) STRICT;
            CREATE TABLE workSummaries (
                item TEXT PRIMARY KEY NOT NULL, body TEXT NOT NULL, run TEXT NOT NULL, revision INTEGER NOT NULL, updatedAt TEXT NOT NULL
            ) STRICT;
            """),
        StoreMigration(29, "the roles' clocks, and the order of what the person said", """
            CREATE TABLE roleTimers (
                role TEXT PRIMARY KEY NOT NULL, policy TEXT NOT NULL, lastAt TEXT, by TEXT NOT NULL, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
            ) STRICT;
            CREATE TABLE wakeOrder (wake TEXT PRIMARY KEY NOT NULL, place INTEGER NOT NULL) STRICT;
            """),
    ]
}
