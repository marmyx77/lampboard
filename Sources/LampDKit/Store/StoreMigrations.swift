import Foundation

/// One step of the store's schema: applied once, in one transaction, and never
/// edited after. `checksum` is of its words: a step whose words changed after it
/// was applied is refused.
public struct StoreMigration: Sendable {
    public let number: Int
    public let name: String
    public let sql: String

    public init(_ number: Int, _ name: String, _ sql: String) {
        self.number = number
        self.name = name
        self.sql = sql
    }

    /// FNV-1a, 64 bits: told apart, not kept secret.
    public var checksum: String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in sql.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}

/// Every step this `lampd` knows, by number. The numbers belong to the lanes, a
/// file each, so that two lanes never meet: a step depends on the contract's
/// tables and on its own lane's, never on another lane's, and so the steps are
/// applied whenever they come, in the order of their numbers, gaps and all.
///
/// 1–9 the contract · 10–19 the run · 20–29 work and wakes · 30–39 roles ·
/// 40–49 costs · 50–59 schedules · 60–69 requests and products · 70–79 folders · 80–84 agents · 85–87 attention · 88–89 last (ask-first actions) · 90–94 workspace; 990 and up, the store's own tests;
/// of 20–29, 21–23 are retries, 24–26 recovery, 27–29 checkout, sessions and wakes
public enum StoreMigrations {
    public static let all: [StoreMigration] = (contract + run + queue + retry + recovery + checkout + roles + costs + schedules + requests + folders + agents + attention + last + workspace)
        .sorted { $0.number < $1.number }
}
