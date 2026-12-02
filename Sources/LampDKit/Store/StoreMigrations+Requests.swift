import Foundation

extension StoreMigrations {
    /// Steps 60–69: lane 6, requests and products.
    static let requests: [StoreMigration] = [
        // One primary a type on an item (A-W03), where the contract had one an item.
        StoreMigration(60, "one primary product a type", """
        DROP INDEX productsPrimary;
        CREATE UNIQUE INDEX productsPrimary ON products(item, type) WHERE isPrimary = 1;
        """),
        // What a request is about, at the version it was asked of (A-I09).
        StoreMigration(61, "what a request is bound to", "ALTER TABLE requests ADD COLUMN bound TEXT"),
        // A choice with effects beside its request, and what came of each (A-D01 to A-D11).
        StoreMigration(62, "decisions and their effects", """
        CREATE TABLE decisions (
            item TEXT PRIMARY KEY NOT NULL REFERENCES requests(item), project TEXT NOT NULL, role TEXT, session TEXT, run TEXT, ruleKey TEXT, bundle TEXT,
            state TEXT NOT NULL, snapshots TEXT NOT NULL, signature TEXT NOT NULL, chosen TEXT, inputs TEXT, decidedBy TEXT, decidedAt TEXT, reason TEXT,
            tellsOrigin TEXT, expiresAt TEXT NOT NULL, version INTEGER NOT NULL, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL
        ) STRICT;
        CREATE INDEX decisionsOpen ON decisions(expiresAt, item) WHERE state = 'open';
        CREATE INDEX decisionsRunning ON decisions(updatedAt, item) WHERE state = 'running';
        CREATE TABLE decisionEffects (
            item TEXT NOT NULL REFERENCES decisions(item), n INTEGER NOT NULL, type TEXT NOT NULL, target TEXT NOT NULL, status TEXT NOT NULL,
            error TEXT, result TEXT, at TEXT NOT NULL, PRIMARY KEY (item, n)
        ) STRICT;
        CREATE TABLE itemLinks (item TEXT PRIMARY KEY NOT NULL, parent TEXT NOT NULL, project TEXT NOT NULL, createdAt TEXT NOT NULL) STRICT;
        CREATE INDEX itemLinksByParent ON itemLinks(parent);
        """),
        // What a task's plan was when each of its runs began and ended (A-I43).
        StoreMigration(63, "a plan's versions by run", """
        CREATE TABLE planRuns (execution TEXT NOT NULL, n INTEGER NOT NULL, path TEXT NOT NULL, before TEXT, after TEXT, wrote TEXT, PRIMARY KEY (execution, n)) STRICT;
        """),
        // A delivered text as it was each time it was read, and the person's words on it (A-W10).
        StoreMigration(64, "reviews of a delivered text", """
        CREATE TABLE reviews (product TEXT PRIMARY KEY NOT NULL REFERENCES products(id), item TEXT NOT NULL, locked TEXT, createdAt TEXT NOT NULL) STRICT;
        CREATE TABLE reviewRevisions (product TEXT NOT NULL REFERENCES reviews(product), n INTEGER NOT NULL, sha TEXT NOT NULL, title TEXT NOT NULL, run TEXT, at TEXT NOT NULL, PRIMARY KEY (product, n)) STRICT;
        CREATE TABLE reviewNotes (id TEXT PRIMARY KEY NOT NULL, product TEXT NOT NULL REFERENCES reviews(product), revision INTEGER NOT NULL, quote TEXT NOT NULL, resolvedAt TEXT, at TEXT NOT NULL) STRICT;
        CREATE INDEX reviewNotesByProduct ON reviewNotes(product, at);
        """),
        // The person's review a task needs, its cards, and the other keys of one (A-I41).
        StoreMigration(65, "the review a task needs", """
        CREATE TABLE requiredReviews (task TEXT PRIMARY KEY NOT NULL, project TEXT NOT NULL, requirement TEXT NOT NULL, hash TEXT NOT NULL, setBy TEXT NOT NULL, at TEXT NOT NULL) STRICT;
        CREATE TABLE reviewCards (item TEXT NOT NULL REFERENCES requests(item), task TEXT NOT NULL, slot TEXT NOT NULL, thing TEXT, hash TEXT NOT NULL, PRIMARY KEY (item, slot)) STRICT;
        CREATE INDEX reviewCardsByTask ON reviewCards(task, slot);
        CREATE TABLE requestAliases (project TEXT NOT NULL, key TEXT NOT NULL, item TEXT NOT NULL REFERENCES requests(item), at TEXT NOT NULL, PRIMARY KEY (project, key)) STRICT;
        CREATE INDEX requestAliasesByItem ON requestAliases(item);
        """),
        // The person's choice, signed in the step that took it, and what a piece of work waits for (A-D04, A-D02).
        StoreMigration(66, "a choice signed, and what work waits for", """
        ALTER TABLE decisions ADD COLUMN proof TEXT;
        CREATE TABLE workWaits (item TEXT NOT NULL, waitsFor TEXT NOT NULL, PRIMARY KEY (item, waitsFor)) STRICT;
        CREATE INDEX workWaitsByWaited ON workWaits(waitsFor);
        """),
        // Who may give the verdict on a piece of work in review, and who handed it over (A-I27).
        StoreMigration(67, "the review rule of a piece of work", """
        CREATE TABLE workReviews (
            item TEXT PRIMARY KEY NOT NULL, policy TEXT NOT NULL CHECK (policy IN ('anyone', 'not_creator', 'human_only')),
            requester TEXT, requestedAt TEXT, setBy TEXT, at TEXT NOT NULL
        ) STRICT;
        """),
        // What the person starred on «Made», by item, and when: the starred view's order (A-W11).
        StoreMigration(68, "what the person starred on Made", """
        CREATE TABLE madeStars (item TEXT PRIMARY KEY NOT NULL, at TEXT NOT NULL) STRICT;
        """),
        // What the person starred on «Made» card by card, and when (A-W11, m3).
        StoreMigration(69, "what the person starred on Made, card by card", """
        CREATE TABLE productStars (product TEXT PRIMARY KEY NOT NULL, item TEXT NOT NULL, at TEXT NOT NULL) STRICT;
        """),
    ]
}
