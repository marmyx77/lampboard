import Foundation

/// What a resumed conversation had already spent when a run began on it.
///
/// Claude Code keeps a conversation's running cost in its transcript (a
/// `cost-state` record at the end of each process) and puts it back on resume:
/// the result's `modelUsage` and `total_cost_usd` then count every earlier run
/// again. Measured on 4 December 2026 (lista-spesa, three runs on one session):
/// the third run said 1,316,415 cache reads, its own messages 743,580; the
/// three runs together said 32–38% more than was spent. The result's `usage` is
/// the process's own, but the main chain alone. So a run's own share is the
/// ledger less what was carried in.
public struct SessionCarry: Equatable, Sendable {
    /// By model, the counters as `modelUsage` names them.
    public var models: [String: [String: Double]]
    public var costUsd: Double

    public init(models: [String: [String: Double]], costUsd: Double) {
        self.models = models
        self.costUsd = costUsd
    }

    static let counters = ["inputTokens", "outputTokens", "cacheReadInputTokens", "cacheCreationInputTokens", "costUSD"]

    /// The last `cost-state` of the session in a transcript; nil when there is none.
    public static func read(transcript: Data, session: String) -> SessionCarry? {
        for line in transcript.split(separator: 0x0A).reversed() {
            // Cheap before any parse: a transcript is mostly other records.
            guard line.count < 1 << 20, let text = String(data: Data(line), encoding: .utf8), text.contains("\"cost-state\"") else { continue }
            guard let record = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  record["type"] as? String == "cost-state", (record["sessionId"] as? String).map({ $0 == session }) ?? true else { continue }
            return read(record)
        }
        return nil
    }

    static func read(_ record: [String: Any]) -> SessionCarry? {
        guard let byModel = record["modelUsage"] as? [String: Any] else { return nil }
        var models: [String: [String: Double]] = [:]
        for case let (model, entry as [String: Any]) in byModel {
            var kept: [String: Double] = [:]
            for key in counters { if let n = (entry[key] as? NSNumber)?.doubleValue, n.isFinite, n >= 0 { kept[key] = n } }
            models[model] = kept
        }
        let cost = (record["totalCostUSD"] as? NSNumber)?.doubleValue ?? models.values.reduce(0) { $0 + ($1["costUSD"] ?? 0) }
        return SessionCarry(models: models, costUsd: cost.isFinite && cost >= 0 ? cost : 0)
    }

    /// Whether a result's ledger holds what was carried: every counter of every
    /// model at least as large. One that does not was not carried, and is the
    /// run's own as it is.
    func isIn(_ modelUsage: [String: Any]) -> Bool {
        models.allSatisfy { model, carried in
            guard let entry = modelUsage[model] as? [String: Any] else { return carried.values.allSatisfy { $0 == 0 } }
            return carried.allSatisfy { key, n in ((entry[key] as? NSNumber)?.doubleValue ?? 0) >= n - 1e-9 }
        }
    }

    /// The ledger less what was carried; a model that took nothing more is left out.
    public func own(_ modelUsage: Any?) -> Any? {
        guard let byModel = modelUsage as? [String: Any], isIn(byModel) else { return modelUsage }
        var out: [String: Any] = [:]
        for (model, raw) in byModel {
            guard var entry = raw as? [String: Any] else { out[model] = raw; continue }
            let carried = models[model] ?? [:]
            for (key, n) in carried {
                guard let said = (entry[key] as? NSNumber)?.doubleValue else { continue }
                entry[key] = key == "costUSD" ? NSNumber(value: max(0, said - n)) : NSNumber(value: Int(max(0, said - n).rounded()))
            }
            let left = ["inputTokens", "outputTokens", "cacheReadInputTokens", "cacheCreationInputTokens"].reduce(0) { $0 + ((entry[$1] as? NSNumber)?.intValue ?? 0) }
            if carried.isEmpty || left > 0 { out[model] = entry }
        }
        return out
    }

    /// The dollars less what was carried, when the ledger held it.
    public func own(costUsd: Double, modelUsage: Any?) -> Double {
        guard let byModel = modelUsage as? [String: Any], isIn(byModel), costUsd >= self.costUsd - 1e-9 else { return costUsd }
        return max(0, costUsd - self.costUsd)
    }
}
