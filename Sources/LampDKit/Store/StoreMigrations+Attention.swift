import Foundation

extension StoreMigrations {
    /// Steps 85–87: lane 8, attention (88–89 are lane last's).
    static let attention: [StoreMigration] = [
        // The key of the one card of an account's limit, claimed in the write that makes it (D369):
        // two that meet the same limit at the same moment take the same key.
        StoreMigration(85, "the key of an account's limit card, one each", """
            CREATE TABLE quotaCards (
                key TEXT PRIMARY KEY NOT NULL, account TEXT NOT NULL, resetsAt TEXT, openedAt TEXT NOT NULL, closedAt TEXT
            ) STRICT;
            CREATE INDEX quotaCardsOpen ON quotaCards (account) WHERE closedAt IS NULL;
            """),
    ]
}
