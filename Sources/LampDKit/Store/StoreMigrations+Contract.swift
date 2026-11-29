import Foundation

extension StoreMigrations {

    static let contract: [StoreMigration] = [StoreMigration(1, "the contract", contractTables)]

    /// docs/11-engine-contract.md says each column and who writes it. A column is
    /// named as the property of the Swift type is. Dates are text, UTC, with
    /// milliseconds; lists and objects are JSON text.
    private static let contractTables = """
    CREATE TABLE executions (
        id TEXT PRIMARY KEY NOT NULL, item TEXT, project TEXT, role TEXT, origin TEXT NOT NULL, status TEXT NOT NULL, reason TEXT,
        waitingOn TEXT NOT NULL, spec TEXT NOT NULL, rotatedFrom TEXT, instructionsAtStart TEXT,
        version INTEGER NOT NULL, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
    ) STRICT;
    CREATE INDEX executionsByRole ON executions(project, role);
    CREATE INDEX executionsByItem ON executions(item) WHERE item IS NOT NULL;

    CREATE TABLE runs (
        id TEXT PRIMARY KEY NOT NULL, execution TEXT NOT NULL REFERENCES executions(id), n INTEGER NOT NULL, project TEXT, role TEXT,
        state TEXT NOT NULL, version INTEGER NOT NULL, lane TEXT, attempt INTEGER NOT NULL, notBefore TEXT, predecessor TEXT REFERENCES runs(id),
        unit TEXT NOT NULL, account TEXT NOT NULL, invocation TEXT, pid INTEGER, pgid INTEGER, processStart TEXT, bootId TEXT,
        workStarted INTEGER, stopRequestedAt TEXT, stopBy TEXT, stopSource TEXT, stopReason TEXT,
        errorCode TEXT, errorFamily TEXT, cause TEXT, liveness TEXT, outcome TEXT, failure TEXT,
        sessionBefore TEXT, session TEXT, sessionDecision TEXT, tokens TEXT, costUsd REAL, items TEXT NOT NULL, detail TEXT,
        createdAt TEXT NOT NULL, queuedAt TEXT, launchedAt TEXT, startedAt TEXT, lastOutputAt TEXT, endedAt TEXT, updatedAt TEXT NOT NULL,
        UNIQUE (execution, n)
    ) STRICT;
    CREATE INDEX runsByState ON runs(state, notBefore);
    CREATE INDEX runsByRole ON runs(project, role, state);

    CREATE TABLE runEvents (
        run TEXT NOT NULL REFERENCES runs(id), seq INTEGER NOT NULL, at TEXT NOT NULL, kind TEXT NOT NULL, sourceEvent TEXT,
        by TEXT NOT NULL, payload TEXT, PRIMARY KEY (run, seq)
    ) STRICT, WITHOUT ROWID;
    CREATE UNIQUE INDEX runEventsBySource ON runEvents(run, sourceEvent) WHERE sourceEvent IS NOT NULL;
    CREATE TRIGGER runEventsKept BEFORE UPDATE ON runEvents BEGIN SELECT RAISE(ABORT, 'a run event is never changed'); END;
    CREATE TRIGGER runEventsStay BEFORE DELETE ON runEvents BEGIN SELECT RAISE(ABORT, 'a run event is never deleted'); END;

    CREATE TABLE runLogs (
        run TEXT NOT NULL REFERENCES runs(id), attempt INTEGER NOT NULL, path TEXT NOT NULL UNIQUE, bytes INTEGER NOT NULL,
        records INTEGER NOT NULL, sha256 TEXT, startedAt TEXT NOT NULL, finalizedAt TEXT, PRIMARY KEY (run, attempt)
    ) STRICT;

    CREATE TABLE sessions (
        scope TEXT PRIMARY KEY NOT NULL, adapter TEXT NOT NULL, session TEXT, params TEXT, run TEXT REFERENCES runs(id), error TEXT,
        version INTEGER NOT NULL, updatedAt TEXT NOT NULL
    ) STRICT;

    CREATE TABLE wakes (
        id TEXT PRIMARY KEY NOT NULL, project TEXT NOT NULL, role TEXT NOT NULL, source TEXT NOT NULL, reason TEXT NOT NULL, item TEXT,
        payload TEXT, actorKind TEXT NOT NULL, actor TEXT NOT NULL, idempotencyKey TEXT, state TEXT NOT NULL, version INTEGER NOT NULL,
        holdReason TEXT, holdUntil TEXT, run TEXT REFERENCES runs(id), "into" TEXT REFERENCES wakes(id), coalescedCount INTEGER NOT NULL,
        error TEXT, requestedAt TEXT NOT NULL, claimedAt TEXT, endedAt TEXT, updatedAt TEXT NOT NULL
    ) STRICT;
    CREATE UNIQUE INDEX wakesOnce ON wakes(idempotencyKey) WHERE idempotencyKey IS NOT NULL AND state NOT IN ('skipped', 'cancelled');
    CREATE INDEX wakesByRole ON wakes(project, role, state);
    CREATE INDEX wakesByRun ON wakes(run) WHERE run IS NOT NULL;

    CREATE TABLE work (
        item TEXT PRIMARY KEY NOT NULL, project TEXT NOT NULL, role TEXT, state TEXT NOT NULL, priority TEXT NOT NULL,
        run TEXT REFERENCES runs(id), lockedAt TEXT, version INTEGER NOT NULL, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
    ) STRICT;
    CREATE INDEX workByRole ON work(project, role, state);

    CREATE TABLE roles (
        id TEXT PRIMARY KEY NOT NULL, project TEXT NOT NULL, role TEXT NOT NULL, state TEXT NOT NULL, version INTEGER NOT NULL,
        holds TEXT NOT NULL, pauseReason TEXT, operation TEXT, error TEXT, pausedAt TEXT, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL,
        UNIQUE (project, role)
    ) STRICT;

    CREATE TABLE answerDeliveries (
        id TEXT PRIMARY KEY NOT NULL, item TEXT NOT NULL, kind TEXT NOT NULL, subject TEXT NOT NULL, correlation TEXT NOT NULL UNIQUE,
        payloadSha256 TEXT NOT NULL, state TEXT NOT NULL, mode TEXT, generation INTEGER NOT NULL, errors INTEGER NOT NULL,
        leaseOwner TEXT, leaseUntil TEXT, lastAttemptAt TEXT, targetSession TEXT, targetRun TEXT REFERENCES runs(id), sourceRun TEXT,
        wake TEXT REFERENCES wakes(id), errorCode TEXT, acknowledgedAt TEXT, version INTEGER NOT NULL,
        createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL, UNIQUE (item, kind, subject)
    ) STRICT;
    CREATE INDEX answerDeliveriesOpen ON answerDeliveries(state, createdAt);

    CREATE TABLE requests (
        item TEXT PRIMARY KEY NOT NULL, project TEXT NOT NULL, kind TEXT NOT NULL, schemaVersion INTEGER NOT NULL, payload TEXT NOT NULL,
        state TEXT NOT NULL, result TEXT, continuation TEXT NOT NULL, resolver TEXT NOT NULL, addressee TEXT, sourceRun TEXT, sourceComment TEXT,
        idempotencyKey TEXT, resolvedBy TEXT, resolvedAt TEXT, version INTEGER NOT NULL, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
    ) STRICT;
    CREATE UNIQUE INDEX requestsOnce ON requests(project, idempotencyKey) WHERE idempotencyKey IS NOT NULL;
    CREATE INDEX requestsOpen ON requests(project, state);

    CREATE TABLE products (
        id TEXT PRIMARY KEY NOT NULL, item TEXT NOT NULL, project TEXT NOT NULL, type TEXT NOT NULL, provider TEXT NOT NULL, externalId TEXT,
        title TEXT NOT NULL, url TEXT, summary TEXT, state TEXT NOT NULL, health TEXT NOT NULL, isPrimary INTEGER NOT NULL, metadata TEXT,
        run TEXT REFERENCES runs(id), version INTEGER NOT NULL, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
    ) STRICT;
    CREATE UNIQUE INDEX productsOnce ON products(item, provider, externalId) WHERE externalId IS NOT NULL;
    CREATE UNIQUE INDEX productsPrimary ON products(item) WHERE isPrimary = 1;

    CREATE TABLE costEvents (
        id TEXT PRIMARY KEY NOT NULL, idempotencyKey TEXT NOT NULL UNIQUE, receiptHash TEXT NOT NULL, supersedes TEXT UNIQUE REFERENCES costEvents(id),
        run TEXT REFERENCES runs(id), execution TEXT, item TEXT, project TEXT, role TEXT, goal TEXT, account TEXT NOT NULL,
        provider TEXT NOT NULL, biller TEXT NOT NULL, billing TEXT NOT NULL, state TEXT NOT NULL, model TEXT NOT NULL,
        input INTEGER NOT NULL CHECK (input >= 0), cacheWrite INTEGER NOT NULL CHECK (cacheWrite >= 0),
        cacheRead INTEGER NOT NULL CHECK (cacheRead >= 0), output INTEGER NOT NULL CHECK (output >= 0),
        microUsd INTEGER CHECK (microUsd IS NULL OR microUsd >= 0), source TEXT NOT NULL, providerRequest TEXT,
        occurredAt TEXT NOT NULL, createdAt TEXT NOT NULL
    ) STRICT;
    CREATE INDEX costEventsByRole ON costEvents(project, role, occurredAt);
    CREATE INDEX costEventsByAccount ON costEvents(account, occurredAt);
    CREATE INDEX costEventsByRun ON costEvents(run) WHERE run IS NOT NULL;
    CREATE TRIGGER costEventsKept BEFORE UPDATE ON costEvents BEGIN SELECT RAISE(ABORT, 'a cost event is never changed'); END;
    CREATE TRIGGER costEventsStay BEFORE DELETE ON costEvents BEGIN SELECT RAISE(ABORT, 'a cost event is never deleted'); END;

    CREATE TABLE routines (
        id TEXT PRIMARY KEY NOT NULL, project TEXT NOT NULL, title TEXT NOT NULL, description TEXT, role TEXT, goal TEXT, parent TEXT,
        priority TEXT NOT NULL, state TEXT NOT NULL, concurrency TEXT NOT NULL, catchUp TEXT NOT NULL, activityGate TEXT NOT NULL,
        variables TEXT, revision INTEGER NOT NULL, lastTriggeredAt TEXT, lastEnqueuedAt TEXT, createdBy TEXT NOT NULL,
        version INTEGER NOT NULL, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
    ) STRICT;
    CREATE INDEX routinesByProject ON routines(project, state);

    CREATE TABLE routineTriggers (
        id TEXT PRIMARY KEY NOT NULL, routine TEXT NOT NULL REFERENCES routines(id), kind TEXT NOT NULL, label TEXT, enabled INTEGER NOT NULL,
        cron TEXT, timezone TEXT, nextAt TEXT, lastFiredAt TEXT, lastResult TEXT, version INTEGER NOT NULL,
        createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
    ) STRICT;
    CREATE INDEX routineTriggersDue ON routineTriggers(nextAt) WHERE enabled = 1;

    CREATE TABLE routineRuns (
        id TEXT PRIMARY KEY NOT NULL, routine TEXT NOT NULL REFERENCES routines(id), "trigger" TEXT REFERENCES routineTriggers(id),
        state TEXT NOT NULL, dueAt TEXT, payload TEXT, idempotencyKey TEXT, item TEXT, "into" TEXT REFERENCES routineRuns(id), error TEXT,
        version INTEGER NOT NULL, createdAt TEXT NOT NULL, endedAt TEXT, updatedAt TEXT NOT NULL
    ) STRICT;
    CREATE UNIQUE INDEX routineRunsTick ON routineRuns("trigger", dueAt) WHERE "trigger" IS NOT NULL AND dueAt IS NOT NULL;
    CREATE UNIQUE INDEX routineRunsOnce ON routineRuns(routine, idempotencyKey) WHERE idempotencyKey IS NOT NULL;

    CREATE TABLE casLosses (
        id INTEGER PRIMARY KEY, at TEXT NOT NULL, tableName TEXT NOT NULL, rowKey TEXT NOT NULL, expected TEXT NOT NULL,
        found TEXT, wanted TEXT NOT NULL, by TEXT NOT NULL
    ) STRICT;

    CREATE TABLE outbox (
        id INTEGER PRIMARY KEY AUTOINCREMENT, file TEXT NOT NULL, line TEXT NOT NULL, afterByte INTEGER NOT NULL, createdAt TEXT NOT NULL
    ) STRICT;

    CREATE TABLE imports (
        file TEXT PRIMARY KEY NOT NULL, upTo INTEGER NOT NULL, lines INTEGER NOT NULL, skipped INTEGER NOT NULL, at TEXT NOT NULL
    ) STRICT;
    """
}
