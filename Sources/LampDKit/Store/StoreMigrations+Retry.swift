import Foundation

extension StoreMigrations {
    /// Steps 21–23: lane A, retries and limits.
    static let retry: [StoreMigration] = [
        // A limit itself is in how the account's runs ended; only what ends it early is written.
        StoreMigration(21, "words that end an account's limit early", """
            CREATE TABLE limitReleases (account TEXT NOT NULL, at TEXT NOT NULL, why TEXT NOT NULL, by TEXT NOT NULL, PRIMARY KEY (account, at)) STRICT;
            """),
        StoreMigration(22, "the brake on automatic work, and how many runs go at once", """
            CREATE TABLE automaticBrake (one INTEGER PRIMARY KEY CHECK (one = 1), brake TEXT NOT NULL, at TEXT NOT NULL) STRICT;
            CREATE TABLE runCaps (scope TEXT PRIMARY KEY NOT NULL, maximum INTEGER, by TEXT NOT NULL, at TEXT NOT NULL) STRICT;
            """),
        StoreMigration(23, "the words that try a run again, and who may say them", """
            CREATE TABLE retryReceipts (
                key TEXT PRIMARY KEY NOT NULL, execution TEXT NOT NULL, observed TEXT NOT NULL, actorKind TEXT NOT NULL, actor TEXT NOT NULL,
                run TEXT NOT NULL, at TEXT NOT NULL
            ) STRICT;
            CREATE UNIQUE INDEX retryReceiptsByRun ON retryReceipts (observed);
            CREATE TABLE retryGrants (project TEXT PRIMARY KEY NOT NULL, role TEXT NOT NULL, by TEXT NOT NULL, at TEXT NOT NULL) STRICT;
            """),
    ]
}
