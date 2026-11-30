// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/cli-capabilities.ts, models.ts
// (`isBedrockModelId`) and src/index.ts (`resolveClaudeModel`) at dadbc495. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: with no model said none is passed,
// and the account's own default holds. See Ported/PAPERCLIP.md.
import Foundation

/// Which model a run is started with, and the Claude Code it needs (E6).
public enum ClaudeModelGate {

    /// The effort levels `claude --effort` takes.
    public static let efforts = ["low", "medium", "high", "xhigh", "max"]

    /// The model to pass, or nil: the spec's, then the environment's; under
    /// Bedrock only a name of Bedrock's own, since another is refused there.
    // theirs: packages/adapters/claude-local/src/index.ts#resolveClaudeModel at dadbc495
    public static func model(_ said: String?, environment: [String: String]) -> String? {
        func text(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        guard let model = text(said) ?? text(environment["ANTHROPIC_MODEL"]) else { return nil }
        let bedrock = RunBilling.claude(environment).biller == "aws_bedrock"
        return bedrock && !isBedrock(model) ? nil : model
    }

    // theirs: packages/adapters/claude-local/src/server/models.ts#isBedrockModelId at dadbc495
    public static func isBedrock(_ model: String) -> Bool {
        model.range(of: #"^\w+\.anthropic\."#, options: .regularExpression) != nil || model.hasPrefix("arn:aws:bedrock:")
    }

    /// The first Claude Code that knows the model; nil for one every version does.
    // theirs: packages/adapters/claude-local/src/server/cli-capabilities.ts#minimumClaudeCliVersionForModel at dadbc495
    public static func minimum(_ model: String) -> String? {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\[1m\]$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^(?:(?:us|eu|apac|global|jp|au)\.)?anthropic\."#, with: "", options: .regularExpression)
        switch name {
        case "claude-fable-5-2": return "2.1.321"
        case "claude-opus-5-5": return "2.1.280"
        case "claude-sonnet-5-5": return "2.1.284"
        case "claude-fable-5-1": return "2.1.251"
        default: return nil
        }
    }

    /// A wrapper of the person's own answers for itself.
    // theirs: packages/adapters/claude-local/src/server/cli-capabilities.ts#claudeCommandLooksLike at dadbc495
    public static func isClaude(_ command: String) -> Bool { (command as NSString).lastPathComponent.lowercased() == "claude" }

    /// The version in what `claude --version` prints.
    // theirs: packages/adapters/claude-local/src/server/cli-capabilities.ts#parseClaudeCliVersion at dadbc495
    public static func version(in output: String) -> String? {
        output.range(of: #"\b\d+\.\d+\.\d+\b"#, options: .regularExpression).map { String(output[$0]) }
    }

    // theirs: packages/adapters/claude-local/src/server/cli-capabilities.ts#claudeCliVersionAtLeast at dadbc495
    public static func atLeast(_ version: String, _ minimum: String) -> Bool {
        func parts(_ text: String) -> [Int]? {
            let numbers = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            guard numbers.count == 3, numbers.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
            return numbers.compactMap { $0 }
        }
        guard let have = parts(version), let want = parts(minimum) else { return false }
        for (a, b) in zip(have, want) where a != b { return a > b }
        return true
    }

    /// Why the run is not started, or nil. `installed` is asked only when it matters.
    public static func refusal(model: String?, command: String, installed: () -> String?) -> String? {
        guard let model, isClaude(command), let minimum = minimum(model) else { return nil }
        let found = installed()
        if let found, atLeast(found, minimum) { return nil }
        return "\(model) requires Claude Code \(minimum) or newer; "
            + (found.map { "\($0) is installed" } ?? "the installed version could not be read") + ". Update Claude Code, or choose another model."
    }
}
