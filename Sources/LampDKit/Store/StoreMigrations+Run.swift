import Foundation

extension StoreMigrations {
    /// Steps 10–19: lane 1, the run.
    static let run: [StoreMigration] = [
        // What a run left beside its answer (`RunEvidence`, JSON): read whole,
        // never searched by a column, so it is one.
        StoreMigration(15, "a run's evidence", """
        CREATE TABLE runEvidence (
            run TEXT PRIMARY KEY NOT NULL REFERENCES runs(id), evidence TEXT NOT NULL, updatedAt TEXT NOT NULL
        ) STRICT;
        """),
        // What the person lets a role's runs do (D395). Written by `lampd grant` alone.
        StoreMigration(16, "what a role's runs are granted", """
        CREATE TABLE runGrants (
            project TEXT NOT NULL, role TEXT NOT NULL, grantJson TEXT NOT NULL, grantedBy TEXT NOT NULL, grantedAt TEXT NOT NULL,
            PRIMARY KEY (project, role)
        ) STRICT;
        """),
        // «Look at this again»: one for an item, whole, its moment beside it.
        StoreMigration(17, "an item's monitor", """
        CREATE TABLE itemMonitors (item TEXT PRIMARY KEY NOT NULL, nextAt TEXT NOT NULL, monitorJson TEXT NOT NULL) STRICT;
        CREATE INDEX itemMonitorsDue ON itemMonitors (nextAt);
        """),
        // A grant is taken only with lampd's seal on it: a row written past `lampd grant` is none.
        StoreMigration(18, "a grant's seal", """
        ALTER TABLE runGrants ADD COLUMN proof TEXT;
        """),
    ]
}
