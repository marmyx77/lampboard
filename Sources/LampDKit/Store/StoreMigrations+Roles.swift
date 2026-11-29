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
    ]
}
