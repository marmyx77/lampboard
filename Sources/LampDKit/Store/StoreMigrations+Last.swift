import Foundation

extension StoreMigrations {
    /// Steps 88–89: lane last, the ask-first actions (A-I30). 90 and up are the store's own tests' (StoreSuite.later).
    static let last: [StoreMigration] = [
        // One call a run asked the person for, as it was asked and signed; its state moves once each way.
        StoreMigration(88, "the ask-first actions, signed as asked", """
            CREATE TABLE askFirstActions (
                id TEXT PRIMARY KEY NOT NULL, task TEXT NOT NULL, run TEXT NOT NULL, project TEXT NOT NULL, role TEXT,
                tool TEXT NOT NULL, call TEXT NOT NULL, digest TEXT NOT NULL, signature TEXT NOT NULL, item TEXT NOT NULL,
                state TEXT NOT NULL, version INTEGER NOT NULL, createdAt TEXT NOT NULL, expiresAt TEXT NOT NULL,
                decidedBy TEXT, decidedAt TEXT, startedAt TEXT, endedAt TEXT, result TEXT, deliveredAt TEXT
            ) STRICT;
            CREATE INDEX askFirstPending ON askFirstActions (task, digest) WHERE state = 'pending';
            CREATE INDEX askFirstByRun ON askFirstActions (run);
            """),
        // «Remember this action»: the person's yes to a tool of a role, whatever its words, until taken back.
        StoreMigration(89, "the ask-first tools a person said yes to for good", """
            CREATE TABLE askFirstRemembered (
                project TEXT NOT NULL, role TEXT NOT NULL, tool TEXT NOT NULL, by TEXT NOT NULL, at TEXT NOT NULL,
                PRIMARY KEY (project, role, tool)
            ) STRICT;
            """),
    ]
}
