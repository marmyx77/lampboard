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
    ]
}
