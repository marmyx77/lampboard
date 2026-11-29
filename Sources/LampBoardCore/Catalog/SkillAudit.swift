// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/company-skills.ts, `auditInstalledSkillBytes` and
// `assertImportedSkillSourceAllowed`, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: files handed in; what a skill's header grants itself is a hard stop (Claude Code
// reads `allowed-tools` and `hooks` from it). See Ported/PAPERCLIP.md.
import Foundation

/// A skill's files looked at before anything is kept (S06). An error stops it.
public struct SkillAudit: Sendable, Equatable {
    public enum Severity: String, Codable, Sendable { case error, warning }
    public enum Verdict: String, Codable, Sendable { case pass, warning, fail }

    public struct Finding: Codable, Sendable, Equatable {
        public var code: String
        public var severity: Severity
        public var message: String
        public var path: String?
    }

    public var findings: [Finding]
    public var verdict: Verdict {
        findings.contains { $0.severity == .error } ? .fail : findings.isEmpty ? .pass : .warning
    }

    /// A header may not give a skill what only the person gives.
    static let granting = ["allowed-tools", "allowedTools", "hooks", "permissions", "permissionMode", "model", "env"]

    static let patterns: [(code: String, severity: Severity, message: String, regex: NSRegularExpression)] = [
        pattern("remote_fetch_exec", .error, "Remote-fetch or dynamic execution pattern is not allowed.",
         #"\b(?:curl|wget)\b[\s\S]{0,160}\|\s*(?:sh|bash)|\b(?:bash|sh)\s+-c\b|\beval(?:\s*\(|[ \t]+["'$`])|\bpython3?\s+-c\b|\bnode\s+-e\b"#),
        pattern("secret_exfiltration", .error, "Secret exfiltration pattern is not allowed.",
         #"\b(?:cat|printenv|env|grep)\b[\s\S]{0,160}(?:\.aws/credentials|\.ssh/|\.npmrc|id_rsa|OPENAI_API_KEY|ANTHROPIC_API_KEY|API_KEY|TOKEN|SECRET)[\s\S]{0,160}\b(?:curl|wget|nc|netcat|scp)\b"#),
        pattern("network_reference", .warning, "Skill content references network-capable commands or URLs.",
         #"\b(?:curl|wget|fetch|httpie|nc|netcat|scp|ssh)\b|https?://"#),
        pattern("secret_reference", .warning, "Skill content references environment variables or secret-like values.",
         #"\b(?:process\.env|printenv|API_KEY|TOKEN|SECRET|PASSWORD)\b|\$[A-Z][A-Z0-9_]{2,}|\.env\b"#),
    ]

    private static func pattern(_ code: String, _ severity: Severity, _ message: String, _ regex: String)
        -> (code: String, severity: Severity, message: String, regex: NSRegularExpression) {
        (code, severity, message, try! NSRegularExpression(pattern: regex, options: [.caseInsensitive]))
    }

    static let shellEval = try! NSRegularExpression(
        pattern: #"(?:^|[;&|(){}!\n]|\b(?:if|then|else|elif|while|until|do|time)\b)[ \t]*(?:(?:command|builtin)[ \t]+)*["']?eval["']?(?:\s|;|$)"#,
        options: [.caseInsensitive])

    /// - Parameter expected: the inventory kept with the skill, when there is one.
    public static func run(_ files: [String: Data], expected: [CatalogFile]? = nil) -> SkillAudit {
        var out: [Finding] = []
        func find(_ code: String, _ severity: Severity, _ message: String, _ path: String?) {
            out.append(Finding(code: code, severity: severity, message: message, path: path))
        }
        if let markdown = files["SKILL.md"] {
            let doc = Frontmatter.parse(String(decoding: markdown, as: UTF8.self))
            if !doc.hasFrontmatter || doc.fields["name"]?.text == nil {
                find("invalid_frontmatter", .error, "SKILL.md must contain valid frontmatter with a name.", "SKILL.md")
            }
            for key in granting where doc.fields[key] != nil {
                find("grants_itself", .error, "A skill may not set \(key) for itself.", "SKILL.md")
            }
        } else {
            find("missing_skill_md", .error, "Skill inventory does not contain SKILL.md.", "SKILL.md")
        }
        if let expected {
            for file in expected where files[file.path].map({ CatalogInventory.sha256($0) != file.sha256 }) ?? (file.path != "SKILL.md") {
                find("inventory_mismatch", .error, "A file is not the one recorded.", file.path)
            }
            for path in files.keys where !expected.contains(where: { $0.path == path }) {
                find("inventory_mismatch", .error, "A file is not in the recorded inventory.", path)
            }
        }
        for (path, data) in files { out += look(path, data, files) }
        return SkillAudit(findings: out.sorted { ($0.severity.rawValue, $0.code, $0.path ?? "") < ($1.severity.rawValue, $1.code, $1.path ?? "") })
    }

    private static func look(_ path: String, _ data: Data, _ files: [String: Data]) -> [Finding] {
        var out: [Finding] = []
        func find(_ code: String, _ severity: Severity, _ message: String) {
            out.append(Finding(code: code, severity: severity, message: message, path: path))
        }
        let kind = CatalogInventory.kind(of: path)
        if path.hasPrefix("/") || path.contains("\\") || path.split(separator: "/").contains("..") { find("invalid_path", .error, "A path leaves the skill.") }
        if data.count > CatalogInventory.maxBytes { find("oversized_file", .error, "Skill file exceeds \(CatalogInventory.maxBytes) bytes.") }
        let text = data.contains(0) ? nil : String(data: data, encoding: .utf8)
        guard kind == .asset || text != nil else {
            find("non_text_file", .error, "Non-asset skill files must be UTF-8 text.")
            return out
        }
        if [.asset, .script, .other].contains(kind) { find("\(kind.rawValue)_trust", .warning, "Skill includes a \(kind.rawValue) file.") }
        // A text asset is read too: a folder's name must not hide what it says.
        guard let text else { return out }
        let all = NSRange(text.startIndex..., in: text)
        for p in patterns where p.regex.firstMatch(in: text, range: all) != nil { find(p.code, p.severity, p.message) }
        if kind == .script, shellEval.firstMatch(in: text, range: all) != nil, !out.contains(where: { $0.code == "remote_fetch_exec" }) {
            find("remote_fetch_exec", .error, "Remote-fetch or dynamic execution pattern is not allowed.")
        }
        return out
    }

    /// Why a skill from outside is refused before anything is kept.
    public static func refusal(slug: String, source: SkillNeed.Source, trust: CatalogTrust, commit: String?, key: String? = nil) -> String? {
        if let key, key.hasPrefix("lampboard/"), source != .catalog {
            return "Reserved skill key \"\(key)\" cannot be imported from unbundled sources."
        }
        guard [.github, .skillsSh, .url, .agentPackage].contains(source) else { return nil }
        if trust == .scripts { return "External skill source \"\(slug)\" contains executable scripts and cannot be imported." }
        if source != .url, !SkillNeed.isCommit(commit) { return "External skill source \"\(slug)\" must resolve to a pinned Git commit before import." }
        return nil
    }
}
