import Foundation

extension StoreMigrations {
    /// Steps 90–92: the workspace lane, a project's setup and services (E-K7) and a role's home (E-K6, E-T17).
    static let workspace: [StoreMigration] = [
        // The setup the person let a project run, sealed by lampd: never a file an agent writes (D411).
        StoreMigration(90, "a project's setup, as the person let it", """
            CREATE TABLE workspaceSetups (
                project TEXT PRIMARY KEY NOT NULL, specJson TEXT NOT NULL, digest TEXT NOT NULL, source TEXT NOT NULL,
                allowedBy TEXT NOT NULL, allowedAt TEXT NOT NULL, proof TEXT NOT NULL
            ) STRICT;
            """),
        // Every command and service of a run, and every port it held: kept after the run, for the person.
        StoreMigration(91, "what a run's setup did, and the ports it held", """
            CREATE TABLE workspaceOps (
                id INTEGER PRIMARY KEY, project TEXT NOT NULL, run TEXT NOT NULL, kind TEXT NOT NULL, name TEXT NOT NULL,
                command TEXT NOT NULL, state TEXT NOT NULL, detail TEXT, output TEXT, at TEXT NOT NULL, endedAt TEXT
            ) STRICT;
            CREATE INDEX workspaceOpsByProject ON workspaceOps (project, id);
            CREATE TABLE workspacePorts (
                port INTEGER PRIMARY KEY NOT NULL, project TEXT NOT NULL, run TEXT NOT NULL, service TEXT NOT NULL,
                pid INTEGER, mark TEXT NOT NULL, leasedAt TEXT NOT NULL, releasedAt TEXT
            ) STRICT;
            CREATE INDEX workspacePortsOpen ON workspacePorts (run) WHERE releasedAt IS NULL;
            """),
        // A queued run whose role's home another run still holds: how many times it was put off, and until when.
        StoreMigration(92, "a run put off while its role's home is busy", """
            CREATE TABLE agentHomeDeferrals (run TEXT PRIMARY KEY NOT NULL, count INTEGER NOT NULL, until TEXT NOT NULL) STRICT;
            """),
    ]
}
