import Foundation

extension StoreMigrations {
    /// Steps 20–29: lane 2, work and wakes.
    static let queue: [StoreMigration] = [StoreMigration(20, "the engine's own words", engineWords)]

    /// Words of lampd's own: whether anything is tried again by itself, how far the
    /// wakes of before were taken over. No verb, no socket and no configuration writes them.
    private static let engineWords = """
    CREATE TABLE engineSettings (name TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL, by TEXT NOT NULL, at TEXT NOT NULL) STRICT;
    """
}
