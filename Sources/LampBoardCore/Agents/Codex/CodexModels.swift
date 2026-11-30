// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/index.ts at dadbc495 (the models, the alias,
// the efforts of each, the fast mode's models). MIT, Copyright (c) 2025 Paperclip
// AI. Changed: nothing but the language. See Ported/PAPERCLIP.md.
import Foundation

/// The models Codex is known to have. Another name is passed as it is.
public enum CodexModels {
    // theirs: packages/adapters/codex-local/src/index.ts#models at dadbc495
    public static let known = ["gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-sol", "gpt-6-astra", "gpt-6-sol", "gpt-6-luna", "gpt-5.6-sol", "gpt-5.6-terra",
                               "gpt-5.6-luna", "gpt-5.5", "gpt-5.4", "gpt-5.4-mini", "gpt-5", "gpt-5-mini", "gpt-5-nano", "o3", "o4-mini", "o3-mini",
                               "codex-mini-latest"]
    static let fast = ["gpt-6.2-sol", "gpt-6.2-astra", "gpt-6-astra", "gpt-6.1-sol", "gpt-6-sol", "gpt-6-luna", "gpt-5.6-sol", "gpt-5.6-terra",
                       "gpt-5.6-luna", "gpt-5.5", "gpt-5.4"]
    /// A bare name Codex has no data of: its generic limits would be taken.
    static let aliases = ["gpt-5.6": "gpt-5.6-sol"]

    // theirs: packages/adapters/codex-local/src/index.ts#normalizeCodexModel at dadbc495
    public static func normalized(_ model: String?) -> String {
        let model = (model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return aliases[model] ?? model
    }

    // theirs: packages/adapters/codex-local/src/index.ts#isCodexLocalFastModeSupported at dadbc495
    /// No model is Codex's own choice, and one nobody knows is the person's: the
    /// fast mode is asked for, and Codex refuses it when it cannot.
    static func takesFast(_ model: String) -> Bool { model.isEmpty || !known.contains(model) || fast.contains(model) }

    static let maxEfforts = ["low", "medium", "high", "xhigh", "max"]
    static let ultraEfforts = maxEfforts + ["ultra"]
    static let defaultEfforts = ["minimal", "low", "medium", "high", "xhigh"]
    public static let allEfforts = ["minimal"] + ultraEfforts

    // theirs: packages/adapters/codex-local/src/index.ts#codexLocalReasoningEffortsForModel at dadbc495
    public static func efforts(_ model: String?) -> [String] {
        switch normalized(model) {
        case "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6-astra", "gpt-6.1-sol", "gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-terra": return ultraEfforts
        case "gpt-6-luna", "gpt-5.6-luna": return maxEfforts
        default: return defaultEfforts
        }
    }
}
