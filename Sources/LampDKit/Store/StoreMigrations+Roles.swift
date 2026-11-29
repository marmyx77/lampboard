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
    ]
}
