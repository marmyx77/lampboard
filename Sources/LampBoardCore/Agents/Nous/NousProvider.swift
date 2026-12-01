// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/hermes/src/server/detect-model.ts and src/shared/constants.ts
// at dadbc495 (`parseModelFromConfig`, `inferProviderFromModel`,
// `resolveProvider`, `VALID_PROVIDERS`, `MODEL_PREFIX_PROVIDER_HINTS`). MIT,
// Copyright (c) 2025 Paperclip AI. Changed: the file is read from its
// `HERMES_HOME` when the role names one. See Ported/PAPERCLIP.md.
// E-H5.
import Foundation

/// Which provider Hermes Agent is told to use (E-H5). Pure, but for the file it reads.
public enum NousProvider {

    // theirs: packages/adapters/hermes/src/shared/constants.ts#VALID_PROVIDERS at dadbc495
    public static let valid = ["auto", "openrouter", "nous", "openai-codex", "copilot", "copilot-acp", "anthropic", "huggingface", "zai",
                               "kimi-coding", "minimax", "minimax-cn", "kilocode"]

    // theirs: packages/adapters/hermes/src/shared/constants.ts#MODEL_PREFIX_PROVIDER_HINTS at dadbc495
    static let hints: [(String, String)] = [
        ("gpt-4", "openai-codex"), ("gpt-5", "copilot"), ("o1-", "openai-codex"), ("o3-", "openai-codex"), ("o4-", "openai-codex"),
        ("claude", "anthropic"), ("gemini", "auto"), ("hermes-", "nous"), ("glm-", "zai"), ("moonshot", "kimi-coding"), ("kimi", "kimi-coding"),
        ("minimax", "minimax"), ("deepseek", "auto"), ("llama", "auto"), ("qwen", "auto"), ("mistral", "auto"), ("huggingface/", "huggingface"),
    ]

    // theirs: packages/adapters/hermes/src/server/detect-model.ts#DetectedModel at dadbc495
    /// The model section of its config.yaml: whether a key is there, never the key.
    public struct Detected: Equatable, Sendable {
        public var model: String
        public var provider = ""
        public var baseUrl = ""
        public var hasApiKey = false
        public var apiMode = ""
        public init(model: String, provider: String = "", baseUrl: String = "", hasApiKey: Bool = false, apiMode: String = "") {
            self.model = model
            self.provider = provider
            self.baseUrl = baseUrl
            self.hasApiKey = hasApiKey
            self.apiMode = apiMode
        }
    }

    /// Its folder: `HERMES_HOME`, else `~/.hermes`.
    public static func home(_ environment: [String: String]) -> String? {
        if let own = environment[NousNames.home]?.trimmingCharacters(in: .whitespaces), own.hasPrefix("/") { return own }
        guard let home = environment["HOME"], home.hasPrefix("/") else { return nil }
        return home + "/" + NousNames.folder
    }

    // theirs: packages/adapters/hermes/src/server/detect-model.ts#detectModel at dadbc495
    public static func detect(_ environment: [String: String]) -> Detected? {
        guard let folder = home(environment), let data = FileManager.default.contents(atPath: folder + "/config.yaml") else { return nil }
        return parse(String(decoding: data, as: UTF8.self))
    }

    // theirs: packages/adapters/hermes/src/server/detect-model.ts#parseModelFromConfig at dadbc495
    /// `model:` at the start of a line, and its keys under it, read by line: no YAML reader.
    public static func parse(_ content: String) -> Detected? {
        var found: [String: String] = [:]
        var inside = false
        for raw in content.components(separatedBy: "\n") {
            let line = raw.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.count
            if indent == 0, line.range(of: #"^model:\s*$"#, options: .regularExpression) != nil {
                inside = true
                continue
            }
            if inside, indent <= 0, !line.isEmpty, !line.hasPrefix("#") { inside = false }
            guard inside, let match = line.range(of: #"^\s*\w+\s*:\s*.+$"#, options: .regularExpression) else { continue }
            let text = String(line[match])
            guard let colon = text.firstIndex(of: ":") else { continue }
            let key = text[..<colon].trimmingCharacters(in: .whitespaces)
            var value = String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            value = value.replacingOccurrences(of: "#.*$", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            value = value.replacingOccurrences(of: #"^['"]|['"]$"#, with: "", options: .regularExpression)
            found[key] = value
        }
        guard let model = found["default"], !model.isEmpty else { return nil }
        return Detected(model: model, provider: found["provider"] ?? "", baseUrl: found["base_url"] ?? "",
                        hasApiKey: !(found["api_key"] ?? "").isEmpty, apiMode: found["api_mode"] ?? "")
    }

    // theirs: packages/adapters/hermes/src/server/detect-model.ts#inferProviderFromModel at dadbc495
    public static func infer(_ model: String) -> String? {
        let lower = model.lowercased()
        let bare = lower.contains("/") ? String(lower.split(separator: "/").last ?? "") : lower
        return hints.first { bare.hasPrefix($0.0) }?.1
    }

    // theirs: packages/adapters/hermes/src/server/detect-model.ts#resolveProvider at dadbc495
    /// The provider and where it came from: the person's word, its config for the same model,
    /// its config's own runtime, the model's name, else its own choice.
    public static func resolve(explicit: String?, detected: Detected?, model: String?) -> (provider: String, from: String) {
        if let explicit, valid.contains(explicit) { return (explicit, "adapterConfig") }
        let matches = detected.map { !$0.model.isEmpty } == true && !(model ?? "").isEmpty && detected?.model.lowercased() == model?.lowercased()
        if matches, let provider = detected?.provider, !provider.isEmpty {
            return valid.contains(provider) ? (provider, "hermesConfig") : ("auto", "hermesConfigUnsupported:\(provider)")
        }
        let runtime = detected.map { !$0.baseUrl.isEmpty || $0.hasApiKey || !$0.apiMode.isEmpty } ?? false
        if matches, detected?.provider.isEmpty == true, runtime { return ("auto", "hermesConfigRuntime") }
        if let model, !model.isEmpty, let inferred = infer(model) { return (inferred, "modelInference") }
        return ("auto", "auto")
    }
}
