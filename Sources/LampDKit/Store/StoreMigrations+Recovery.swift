import Foundation

extension StoreMigrations {
    /// Steps 24–26: lane B, recovery.
    static let recovery: [StoreMigration] = [
        // E-R21. One open record for an item, a cause and what it depends on.
        StoreMigration(24, "recovery actions", """
        CREATE TABLE recoveryActions (
            id TEXT PRIMARY KEY NOT NULL, project TEXT NOT NULL, item TEXT NOT NULL, role TEXT, cause TEXT NOT NULL, fingerprint TEXT NOT NULL,
            owner TEXT NOT NULL, nextAction TEXT NOT NULL, state TEXT NOT NULL, outcome TEXT, attempts INTEGER NOT NULL, maxAttempts INTEGER NOT NULL,
            run TEXT REFERENCES runs(id), resumeAt TEXT, offersRetry INTEGER NOT NULL, card TEXT, note TEXT, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
        ) STRICT;
        CREATE UNIQUE INDEX recoveryActionsOpen ON recoveryActions (project, item, cause, fingerprint) WHERE state IN ('active', 'escalated');
        CREATE INDEX recoveryActionsItem ON recoveryActions (project, item);
        """),
        // E-R5. Every time lampd takes work up by itself: pending first, then what came of it.
        StoreMigration(25, "recovery continuations", """
        CREATE TABLE recoveryClaims (
            id TEXT PRIMARY KEY NOT NULL, project TEXT NOT NULL, role TEXT NOT NULL, item TEXT NOT NULL, violation TEXT NOT NULL, stateKey TEXT NOT NULL,
            attempt INTEGER NOT NULL, outcome TEXT NOT NULL, message TEXT NOT NULL, wake TEXT, run TEXT, refusedAt TEXT, at TEXT NOT NULL, updatedAt TEXT NOT NULL
        ) STRICT;
        CREATE INDEX recoveryClaimsItem ON recoveryClaims (project, item, at);
        """),
        // Each run that ended, looked at once: what its end asked for.
        StoreMigration(26, "ended runs looked at", """
        CREATE TABLE recoveryRuns (
            run TEXT PRIMARY KEY NOT NULL REFERENCES runs(id), verdict TEXT NOT NULL, wake TEXT, at TEXT NOT NULL
        ) STRICT;
        """),
    ]
}
