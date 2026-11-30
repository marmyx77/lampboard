import Foundation

extension StoreMigrations {
    /// Steps 80–89: the agents.
    static let agents: [StoreMigration] = [
        // A run's token is in its environment and nowhere else: here is its digest.
        // Whose it was stays after the run, as what it wrote does.
        StoreMigration(80, "the runs' tokens", """
        CREATE TABLE runTokens (
            digest TEXT PRIMARY KEY NOT NULL, run TEXT NOT NULL REFERENCES runs(id), execution TEXT NOT NULL,
            project TEXT NOT NULL, role TEXT, instance TEXT NOT NULL, issuedAt TEXT NOT NULL, expiresAt TEXT NOT NULL
        ) STRICT;
        CREATE INDEX runTokensByRun ON runTokens(run);
        """),
        // The unit's own process, in the run's words of a process: what is below it is the run.
        StoreMigration(82, "a token's process", """
        ALTER TABLE runTokens ADD COLUMN process TEXT;
        """),
        // What the person lets run: a role by this, a folder's agent as it is. The
        // fingerprint is of all of it; another is not allowed.
        StoreMigration(81, "what the person lets run", """
        CREATE TABLE agentGrants (
            subject TEXT PRIMARY KEY NOT NULL, fingerprint TEXT NOT NULL, words TEXT NOT NULL, grantedBy TEXT NOT NULL, grantedAt TEXT NOT NULL
        ) STRICT;
        """),
    ]
}
