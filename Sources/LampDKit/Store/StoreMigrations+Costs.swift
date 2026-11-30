import Foundation

extension StoreMigrations {
    /// Steps 40–49: lane 4, costs.
    static let costs: [StoreMigration] = [StoreMigration(40, "costs", costTables), StoreMigration(41, "budgets", budgetTables),
                                          StoreMigration(42, "hellos", helloTables)]

    /// Beside `costEvents`: every receipt a run had, how a run stands, what an
    /// event says besides its columns, and how far each transcript was read.
    private static let costTables = """
    CREATE TABLE costReceipts (
        id TEXT PRIMARY KEY NOT NULL, run TEXT NOT NULL REFERENCES runs(id), source TEXT NOT NULL, seq INTEGER NOT NULL,
        receipt TEXT NOT NULL, hash TEXT NOT NULL, debt INTEGER NOT NULL, at TEXT NOT NULL, UNIQUE (run, source, seq)
    ) STRICT;
    CREATE TRIGGER costReceiptsStay BEFORE DELETE ON costReceipts BEGIN SELECT RAISE(ABORT, 'a receipt is never deleted'); END;
    CREATE TRIGGER costReceiptsKept BEFORE UPDATE OF id, run, source, seq, receipt, hash, at ON costReceipts
        BEGIN SELECT RAISE(ABORT, 'a receipt is never changed'); END;
    CREATE INDEX costReceiptsOwed ON costReceipts(run) WHERE debt = 1;

    CREATE TABLE costRuns (
        run TEXT PRIMARY KEY NOT NULL REFERENCES runs(id), state TEXT NOT NULL, endedAt TEXT NOT NULL, updatedAt TEXT NOT NULL
    ) STRICT;
    CREATE INDEX costRunsOpen ON costRuns(state) WHERE state != 'settled';

    CREATE TABLE costDetails (
        event TEXT PRIMARY KEY NOT NULL REFERENCES costEvents(id), chain TEXT NOT NULL, kind TEXT NOT NULL, session TEXT,
        complete INTEGER NOT NULL, priceVersion TEXT, priceEvidence TEXT
    ) STRICT;
    CREATE INDEX costDetailsBySession ON costDetails(session) WHERE session IS NOT NULL;

    CREATE TABLE costTranscripts (
        path TEXT PRIMARY KEY NOT NULL, upTo INTEGER NOT NULL, head TEXT NOT NULL, tail TEXT NOT NULL, at TEXT NOT NULL
    ) STRICT;

    CREATE TABLE costMessages (
        id TEXT PRIMARY KEY NOT NULL, session TEXT NOT NULL, account TEXT NOT NULL, project TEXT, at TEXT NOT NULL, model TEXT NOT NULL,
        input INTEGER NOT NULL, cacheWrite INTEGER NOT NULL, cacheRead INTEGER NOT NULL, output INTEGER NOT NULL, counted INTEGER NOT NULL
    ) STRICT;
    CREATE INDEX costMessagesBySession ON costMessages(session, at);
    CREATE INDEX costEventsByTime ON costEvents(occurredAt);

    CREATE TABLE costAccounts (
        account TEXT PRIMARY KEY NOT NULL, provider TEXT NOT NULL, billing TEXT NOT NULL, plan TEXT, configDir TEXT, currency TEXT NOT NULL,
        monthlyMicro INTEGER CHECK (monthlyMicro IS NULL OR monthlyMicro >= 0), revision INTEGER NOT NULL, closedAt TEXT, updatedBy TEXT NOT NULL,
        createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
    ) STRICT;
    CREATE TABLE costAccountRevisions (
        account TEXT NOT NULL REFERENCES costAccounts(account), revision INTEGER NOT NULL, billing TEXT NOT NULL, plan TEXT, currency TEXT NOT NULL,
        monthlyMicro INTEGER, fromAt TEXT NOT NULL, by TEXT NOT NULL, PRIMARY KEY (account, revision)
    ) STRICT, WITHOUT ROWID;
    CREATE TRIGGER costAccountRevisionsKept BEFORE UPDATE ON costAccountRevisions BEGIN SELECT RAISE(ABORT, 'a price that was is never changed'); END;
    CREATE TRIGGER costAccountRevisionsStay BEFORE DELETE ON costAccountRevisions BEGIN SELECT RAISE(ABORT, 'a price that was is never deleted'); END;
    """

    /// The hellos of the roles' tests: paid, and no run's (T-K16).
    private static let helloTables = """
    CREATE TABLE costHellos (
        id TEXT PRIMARY KEY NOT NULL, project TEXT NOT NULL, role TEXT, account TEXT NOT NULL, state TEXT NOT NULL, session TEXT, at TEXT NOT NULL, endedAt TEXT
    ) STRICT;
    CREATE INDEX costHellosOpen ON costHellos(state) WHERE state = 'waiting';
    CREATE TABLE costHelloHolds (
        hello TEXT NOT NULL REFERENCES costHellos(id), policy TEXT NOT NULL, amount INTEGER NOT NULL CHECK (amount >= 0), PRIMARY KEY (hello, policy)
    ) STRICT, WITHOUT ROWID;
    """

    /// The caps and what they did, in lampd's own state.
    private static let budgetTables = """
    CREATE TABLE budgetPolicies (
        id TEXT PRIMARY KEY NOT NULL, scope TEXT NOT NULL, metric TEXT NOT NULL, window TEXT NOT NULL, zone TEXT NOT NULL,
        amount INTEGER NOT NULL CHECK (amount >= 0), warnPercent INTEGER NOT NULL, hardStop INTEGER NOT NULL, notify INTEGER NOT NULL,
        unpriced TEXT NOT NULL, reservation INTEGER NOT NULL CHECK (reservation >= 0), isActive INTEGER NOT NULL, enforcement INTEGER NOT NULL,
        closed INTEGER NOT NULL, updatedBy TEXT NOT NULL, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL, UNIQUE (scope, metric, window)
    ) STRICT;

    CREATE TABLE budgetIncidents (
        id TEXT PRIMARY KEY NOT NULL, policy TEXT NOT NULL REFERENCES budgetPolicies(id), threshold TEXT NOT NULL, state TEXT NOT NULL,
        amountLimit INTEGER NOT NULL, observed INTEGER NOT NULL, windowStart TEXT NOT NULL, windowEnd TEXT NOT NULL, item TEXT, card TEXT,
        resolvedBy TEXT, note TEXT, createdAt TEXT NOT NULL, resolvedAt TEXT
    ) STRICT;
    CREATE UNIQUE INDEX budgetIncidentsOnce ON budgetIncidents(policy, threshold) WHERE state = 'open';

    CREATE TABLE budgetReservations (
        run TEXT NOT NULL, policy TEXT NOT NULL, amount INTEGER NOT NULL CHECK (amount >= 0), at TEXT NOT NULL, PRIMARY KEY (run, policy)
    ) STRICT, WITHOUT ROWID;

    CREATE TABLE budgetLive (
        run TEXT PRIMARY KEY NOT NULL REFERENCES runs(id), spend TEXT NOT NULL, last TEXT NOT NULL, seq INTEGER NOT NULL, tokens INTEGER NOT NULL,
        owed INTEGER, worth INTEGER, at TEXT NOT NULL
    ) STRICT;

    CREATE TABLE budgetStops (
        id TEXT PRIMARY KEY NOT NULL, execution TEXT NOT NULL, run TEXT, policy TEXT NOT NULL, incident TEXT NOT NULL REFERENCES budgetIncidents(id),
        enforcement INTEGER NOT NULL, state TEXT NOT NULL, reason TEXT NOT NULL, attempts INTEGER NOT NULL, error TEXT, triedAt TEXT,
        claim TEXT NOT NULL, claimBy TEXT, claimedAt TEXT, outcome TEXT, nextRun TEXT, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
    ) STRICT;
    CREATE INDEX budgetStopsOpen ON budgetStops(state) WHERE state IN ('asked', 'delivered');
    CREATE INDEX budgetStopsClaimed ON budgetStops(claim) WHERE claim = 'pending';
    CREATE INDEX budgetStopsByIncident ON budgetStops(incident);
    CREATE UNIQUE INDEX budgetStopsByRun ON budgetStops(run) WHERE run IS NOT NULL;

    CREATE TABLE budgetLog (
        id INTEGER PRIMARY KEY, at TEXT NOT NULL, by TEXT NOT NULL, action TEXT NOT NULL, policy TEXT NOT NULL, details TEXT NOT NULL
    ) STRICT;
    CREATE TRIGGER budgetLogKept BEFORE UPDATE ON budgetLog BEGIN SELECT RAISE(ABORT, 'what was done is never changed'); END;
    CREATE TRIGGER budgetLogStay BEFORE DELETE ON budgetLog BEGIN SELECT RAISE(ABORT, 'what was done is never deleted'); END;
    """
}
