import Foundation

extension StoreMigrations {
    /// Steps 70–79: lane D, folders.
    static let folders: [StoreMigration] = [
        StoreMigration(70, "folders", """
        CREATE TABLE folderPolicies (
            scope TEXT PRIMARY KEY NOT NULL, policy TEXT NOT NULL, by TEXT NOT NULL, at TEXT NOT NULL
        ) STRICT;

        CREATE TABLE folderWorktrees (
            id TEXT PRIMARY KEY NOT NULL, task TEXT NOT NULL, project TEXT NOT NULL, root TEXT NOT NULL, repository TEXT NOT NULL,
            path TEXT NOT NULL, gitDir TEXT, branch TEXT NOT NULL, branchMade INTEGER NOT NULL, base TEXT NOT NULL, baseRef TEXT,
            print TEXT NOT NULL, attempt INTEGER NOT NULL, device INTEGER, state TEXT NOT NULL
                CHECK (state IN ('preparing', 'ready', 'left', 'gone', 'failed', 'removing', 'removed')),
            why TEXT, run TEXT NOT NULL REFERENCES runs(id), createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
        ) STRICT;
        CREATE UNIQUE INDEX folderWorktreesPath ON folderWorktrees(path) WHERE state IN ('preparing', 'ready', 'left', 'removing');
        CREATE UNIQUE INDEX folderWorktreesCurrent ON folderWorktrees(task) WHERE state IN ('preparing', 'ready', 'removing');
        CREATE TRIGGER folderWorktreesStay BEFORE DELETE ON folderWorktrees BEGIN SELECT RAISE(ABORT, 'a folder made is never forgotten'); END;

        CREATE TABLE folderRuns (
            run TEXT PRIMARY KEY NOT NULL REFERENCES runs(id), task TEXT NOT NULL, spot TEXT NOT NULL, shares INTEGER NOT NULL,
            worktree TEXT REFERENCES folderWorktrees(id), beside TEXT, given TEXT, prior TEXT, head TEXT, leftHead TEXT, leftChanges TEXT, leftBy TEXT,
            report TEXT, at TEXT NOT NULL, updatedAt TEXT NOT NULL
        ) STRICT;
        CREATE INDEX folderRunsByTask ON folderRuns(task, at);
        CREATE INDEX folderRunsByWorktree ON folderRuns(worktree) WHERE worktree IS NOT NULL;

        CREATE TABLE folderWaits (
            run TEXT PRIMARY KEY NOT NULL REFERENCES runs(id), askedAt TEXT NOT NULL
        ) STRICT;
        """),
    ]
}
