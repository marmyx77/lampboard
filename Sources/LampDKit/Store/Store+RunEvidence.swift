import Foundation
import LampBoardCore

/// A run's evidence, in a table of the run's lane beside `runs`.
extension StoreTransaction {

    func evidence(_ run: String) throws -> RunEvidence? {
        try query("SELECT evidence FROM runEvidence WHERE run = ?", [.text(run)]).first.flatMap { Self.evidence($0["evidence"]) }
    }

    /// Every run's, by its id.
    func evidences() throws -> [String: RunEvidence] {
        var out: [String: RunEvidence] = [:]
        for row in try query("SELECT run, evidence FROM runEvidence") {
            guard let run = row["run"]?.text, let evidence = Self.evidence(row["evidence"]) else { continue }
            out[run] = evidence
        }
        return out
    }

    /// Written with the run's row, in its transaction. Absent writes nothing:
    /// what was known of a run is not forgotten by a later line of it.
    func save(_ evidence: RunEvidence?, run: String) throws {
        guard let evidence, try self.evidence(run) != evidence else { return }
        let json = String(decoding: try TaskLedger.encoder.encode(evidence), as: UTF8.self)
        try query("INSERT INTO runEvidence (run, evidence, updatedAt) VALUES (?, ?, ?) ON CONFLICT(run) DO UPDATE SET evidence = excluded.evidence, updatedAt = excluded.updatedAt",
                  [.text(run), .text(json), .text(EngineRowCodec.stamp(at))])
    }

    /// One that cannot be read is none, not a run lost.
    private static func evidence(_ value: SQLValue?) -> RunEvidence? {
        value?.text.flatMap { try? TaskLedger.decoder.decode(RunEvidence.self, from: Data($0.utf8)) }
    }
}
