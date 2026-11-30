import Foundation

extension StoreMigrations {
    /// Steps 30–39: lane 3, roles. A table beside the contract's, keyed the same:
    /// no column of `roles` is added.
    static let roles: [StoreMigration] = [
        StoreMigration(30, "a role's work and what its pauses stopped", """
            CREATE TABLE roleWork (
                id TEXT PRIMARY KEY NOT NULL, work TEXT NOT NULL, requiredSteps TEXT, holderBoot TEXT, holderPid INTEGER,
                pendingReason TEXT, pendingPasses INTEGER NOT NULL
            ) STRICT;
            CREATE TABLE roleStops (
                run TEXT NOT NULL, role TEXT NOT NULL, phase TEXT NOT NULL, holds TEXT NOT NULL, at TEXT NOT NULL,
                PRIMARY KEY (run, role)
            ) STRICT;
            """),
        StoreMigration(31, "what a test proved, who may propose, what a yes began", """
            CREATE TABLE roleProofs (
                id TEXT PRIMARY KEY NOT NULL, digest TEXT NOT NULL, at TEXT NOT NULL
            ) STRICT;
            CREATE TABLE roleMays (
                id TEXT PRIMARY KEY NOT NULL, proposes INTEGER NOT NULL, by TEXT NOT NULL, at TEXT NOT NULL
            ) STRICT;
            CREATE TABLE roleHires (
                item TEXT PRIMARY KEY NOT NULL, role TEXT NOT NULL, project TEXT NOT NULL, answeredAt TEXT NOT NULL, proposal TEXT NOT NULL,
                tries INTEGER NOT NULL, state TEXT NOT NULL, reason TEXT, updatedAt TEXT NOT NULL
            ) STRICT;
            CREATE TABLE roleHiresSince (one INTEGER PRIMARY KEY CHECK (one = 1), at TEXT NOT NULL) STRICT;
            """),
        StoreMigration(32, "a team's files and who changed them, what the person allows a role, a role being drafted", """
            CREATE TABLE teamSaves (
                project TEXT NOT NULL, seq INTEGER NOT NULL, state TEXT NOT NULL, at TEXT NOT NULL, by TEXT NOT NULL, source TEXT NOT NULL,
                run TEXT, restoredFrom INTEGER, changes TEXT NOT NULL, item TEXT, PRIMARY KEY (project, seq)
            ) STRICT;
            CREATE TABLE teamSaveFiles (
                project TEXT NOT NULL, seq INTEGER NOT NULL, path TEXT NOT NULL, beforeSha TEXT, afterSha TEXT, beforeText TEXT, afterText TEXT,
                bytes INTEGER NOT NULL, PRIMARY KEY (project, seq, path)
            ) STRICT;
            CREATE TABLE teamHeads (
                project TEXT NOT NULL, path TEXT NOT NULL, sha TEXT NOT NULL, text TEXT, PRIMARY KEY (project, path)
            ) STRICT;
            CREATE TABLE teamLooks (project TEXT PRIMARY KEY NOT NULL, at TEXT NOT NULL) STRICT;
            CREATE TABLE roleSwitches (
                id TEXT NOT NULL, name TEXT NOT NULL, value TEXT NOT NULL, by TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY (id, name)
            ) STRICT;
            CREATE TABLE roleDrafts (
                id TEXT PRIMARY KEY NOT NULL, project TEXT NOT NULL, draft TEXT NOT NULL, revision INTEGER NOT NULL, state TEXT NOT NULL, item TEXT,
                createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
            ) STRICT;
            """),
        StoreMigration(33, "a file's mode, what a save left, and whether the person's program was told of a role", """
            ALTER TABLE teamSaveFiles ADD COLUMN mode INTEGER;
            ALTER TABLE teamSaves ADD COLUMN note TEXT;
            ALTER TABLE roleHires ADD COLUMN hook TEXT;
            UPDATE roleHires SET hook = 'done' WHERE state = 'ready';
            """),
    ]
}
