// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/parse.ts (`claudeModelReceipts`),
// packages/adapters/claude-local/src/server/execute.ts (`isBedrockAuth`,
// `resolveClaudeBillingType`) and packages/adapter-utils/src/api-billing-type.ts
// at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: the cache written
// apart, the key Claude Code says it used read before the environment. See
// Ported/PAPERCLIP.md.
import Foundation

/// What one model of a run took, and what it cost at the list price.
public struct RunReceipt: Codable, Sendable, Equatable {
    public var model: String
    public var tokens: TaskTokens
    public var costUsd: Double

    public init(model: String, tokens: TaskTokens, costUsd: Double) {
        self.model = model
        self.tokens = tokens
        self.costUsd = costUsd
    }

    /// The result's per-model ledger, as receipts: all of them or none. A model
    /// with no price, or a counter that is no number, makes the whole unknown,
    /// never a smaller total.
    // theirs: packages/adapters/claude-local/src/server/parse.ts#claudeModelReceipts at dadbc495
    public static func read(_ modelUsage: Any?) -> [RunReceipt]? {
        guard let byModel = modelUsage as? [String: Any], !byModel.isEmpty else { return nil }
        var out: [RunReceipt] = []
        for (model, raw) in byModel.sorted(by: { $0.key < $1.key }) {
            guard let entry = raw as? [String: Any], !entry.isEmpty,
                  let cost = (entry["costUSD"] as? NSNumber)?.doubleValue, cost.isFinite, cost >= 0 else { return nil }
            var counts: [String: Int] = [:]
            for key in ["inputTokens", "cacheCreationInputTokens", "cacheReadInputTokens", "outputTokens"] where entry[key] != nil {
                guard let n = (entry[key] as? NSNumber)?.intValue, n >= 0 else { return nil }
                counts[key] = n
            }
            out.append(RunReceipt(model: model, tokens: TaskTokens(input: counts["inputTokens"] ?? 0, cacheWrite: counts["cacheCreationInputTokens"] ?? 0,
                                                                   cacheRead: counts["cacheReadInputTokens"] ?? 0, output: counts["outputTokens"] ?? 0),
                                  costUsd: cost))
        }
        return out
    }
}

/// Who a run's dollars are owed to, if they are owed.
public struct RunBilling: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        /// An API key of the person's own: the dollars are spent.
        case api
        /// The account's plan: the dollars are the list price of what the plan includes.
        case subscription
        /// Another cloud's meter.
        case meteredApi = "metered_api"
        /// A word of a later version.
        case unknown

        public init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public var provider: String
    public var biller: String
    public var kind: Kind

    public init(provider: String, biller: String, kind: Kind) {
        self.provider = provider
        self.biller = biller
        self.kind = kind
    }

    /// - Parameters:
    ///   - environment: what the run's process got.
    ///   - keySource: Claude Code's `apiKeySource`, when its `init` said one.
    // theirs: packages/adapters/claude-local/src/server/execute.ts#resolveClaudeBillingType at dadbc495
    // theirs: packages/adapters/claude-local/src/server/execute.ts#isBedrockAuth at dadbc495
    // theirs: packages/adapter-utils/src/api-billing-type.ts#apiKeyBillingType at dadbc495
    public static func claude(_ environment: [String: String], keySource: String? = nil) -> RunBilling {
        func set(_ key: String) -> Bool { environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
        let bedrock = ["1", "true"].contains(environment["CLAUDE_CODE_USE_BEDROCK"] ?? "") || set("ANTHROPIC_BEDROCK_BASE_URL")
        if bedrock { return RunBilling(provider: "anthropic", biller: "aws_bedrock", kind: .meteredApi) }
        let key: Bool
        switch keySource {
        case "none", "oauth": key = false
        case .some(let said) where !said.isEmpty: key = true
        default: key = set("ANTHROPIC_API_KEY")
        }
        return RunBilling(provider: "anthropic", biller: "anthropic", kind: key ? .api : .subscription)
    }

    /// Codex's: a key of the person's in what it was given, else its own sign-in.
    /// - Parameter environment: what the run's process got.
    public static func codex(_ environment: [String: String]) -> RunBilling {
        let key = ["OPENAI_API_KEY", "CODEX_API_KEY"].contains { environment[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
        return RunBilling(provider: "openai", biller: key ? "openai" : "chatgpt", kind: key ? .api : .subscription)
    }
}
