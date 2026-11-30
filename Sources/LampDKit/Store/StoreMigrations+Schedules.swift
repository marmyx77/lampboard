import Foundation

extension StoreMigrations {
    /// Steps 50–59: lane 5, schedules.
    static let schedules: [StoreMigration] = [StoreMigration(50, "routines", routineTables), StoreMigration(51, "interviews", interviewTables),
                                              StoreMigration(52, "passed", "ALTER TABLE routineRunDetails ADD COLUMN passedAt TEXT;"),
                                              StoreMigration(53, "interview talk", interviewTalk)]

    /// Beside `routines`, `routineTriggers` and `routineRuns`: what they were at each
    /// change, where a call from outside comes in, what a run was made of, and the
    /// switch. No secret is here: a key is a file of its own.
    private static let routineTables = """
    CREATE TABLE routineRevisions (
        routine TEXT NOT NULL REFERENCES routines(id), n INTEGER NOT NULL, snapshot TEXT NOT NULL, summary TEXT NOT NULL, "by" TEXT NOT NULL,
        restoredFrom INTEGER, createdAt TEXT NOT NULL, PRIMARY KEY (routine, n)
    ) STRICT, WITHOUT ROWID;
    CREATE TRIGGER routineRevisionsKept BEFORE UPDATE ON routineRevisions BEGIN SELECT RAISE(ABORT, 'a revision is never changed'); END;
    CREATE TRIGGER routineRevisionsStay BEFORE DELETE ON routineRevisions BEGIN SELECT RAISE(ABORT, 'a revision is never deleted'); END;

    CREATE TABLE routineDetails (
        routine TEXT PRIMARY KEY NOT NULL REFERENCES routines(id), activityScope TEXT NOT NULL
    ) STRICT;

    CREATE TABLE routineTriggerDetails (
        "trigger" TEXT PRIMARY KEY NOT NULL REFERENCES routineTriggers(id), archivedAt TEXT, standing INTEGER NOT NULL, publicId TEXT, mode TEXT,
        replayWindow INTEGER, testing INTEGER NOT NULL, lastDelivery TEXT, rotatedAt TEXT, createdBy TEXT NOT NULL
    ) STRICT;
    CREATE UNIQUE INDEX routineTriggersByAddress ON routineTriggerDetails(publicId) WHERE publicId IS NOT NULL;

    CREATE TABLE routineTestReceipts (
        "trigger" TEXT NOT NULL REFERENCES routineTriggers(id), keyHash TEXT NOT NULL, createdAt TEXT NOT NULL, PRIMARY KEY ("trigger", keyHash)
    ) STRICT, WITHOUT ROWID;

    CREATE TABLE routineCalls (
        id INTEGER PRIMARY KEY AUTOINCREMENT, "trigger" TEXT NOT NULL REFERENCES routineTriggers(id), word TEXT NOT NULL, why TEXT, payload TEXT, at TEXT NOT NULL
    ) STRICT;
    CREATE INDEX routineCallsByTrigger ON routineCalls("trigger", id);

    CREATE TABLE routineRunDetails (
        run TEXT PRIMARY KEY NOT NULL REFERENCES routineRuns(id), source TEXT NOT NULL, fingerprint TEXT NOT NULL, revision INTEGER NOT NULL, role TEXT,
        "by" TEXT NOT NULL, causedBy TEXT
    ) STRICT;

    CREATE TABLE routineSwitches (
        name TEXT PRIMARY KEY NOT NULL, isOn INTEGER NOT NULL, "by" TEXT NOT NULL, at TEXT NOT NULL
    ) STRICT;

    CREATE TABLE routineTimers (
        project TEXT NOT NULL, role TEXT NOT NULL, policy TEXT NOT NULL, lastAt TEXT, version INTEGER NOT NULL, updatedBy TEXT NOT NULL,
        createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL, PRIMARY KEY (project, role)
    ) STRICT;

    CREATE TABLE routineOffers (
        item TEXT PRIMARY KEY NOT NULL, project TEXT NOT NULL, role TEXT NOT NULL, offer TEXT NOT NULL, state TEXT NOT NULL, routine TEXT, version INTEGER NOT NULL,
        takenAt TEXT, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
    ) STRICT;
    """

    /// A project's first task: its plan, its proposals and what the person said.
    private static let interviewTables = """
    CREATE TABLE interviews (
        task TEXT PRIMARY KEY NOT NULL, project TEXT NOT NULL, role TEXT NOT NULL, mode TEXT NOT NULL, plan TEXT, closedAt TEXT, createdAt TEXT NOT NULL
    ) STRICT;
    CREATE TABLE interviewProposals (
        task TEXT NOT NULL REFERENCES interviews(task), n INTEGER NOT NULL, key TEXT, body TEXT NOT NULL, version INTEGER NOT NULL, updatedAt TEXT NOT NULL,
        PRIMARY KEY (task, n)
    ) STRICT;
    CREATE UNIQUE INDEX interviewProposalsOnce ON interviewProposals(task, key) WHERE key IS NOT NULL;
    """

    /// How the person started it, and the questions the role asked with their answers.
    private static let interviewTalk = """
    ALTER TABLE interviews ADD COLUMN way TEXT;
    ALTER TABLE interviews ADD COLUMN words TEXT;
    CREATE TABLE interviewQuestions (
        task TEXT NOT NULL REFERENCES interviews(task), n INTEGER NOT NULL, body TEXT NOT NULL, answers TEXT, skipped INTEGER NOT NULL DEFAULT 0,
        askedAt TEXT NOT NULL, answeredAt TEXT, PRIMARY KEY (task, n)
    ) STRICT;
    """
}
