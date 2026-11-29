import Foundation

extension StoreMigrations {
    /// Steps 70–79: the agents.
    static let agents: [StoreMigration] = [
        // A run's token is in its environment and nowhere else: here is its digest.
        // Whose it was stays after the run, as what it wrote does.
        StoreMigration(70, "the runs' tokens", """
        CREATE TABLE runTokens (
            digest TEXT PRIMARY KEY NOT NULL, run TEXT NOT NULL REFERENCES runs(id), execution TEXT NOT NULL,
            project TEXT NOT NULL, role TEXT, instance TEXT NOT NULL, issuedAt TEXT NOT NULL, expiresAt TEXT NOT NULL
        ) STRICT;
        CREATE INDEX runTokensByRun ON runTokens(run);
        """),
    ]
}
