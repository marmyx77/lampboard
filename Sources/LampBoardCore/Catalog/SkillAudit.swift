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

    /// What a header may say, and nothing else: a key nobody here knows may be one
    /// Claude Code reads tomorrow.
    static let allowedKeys: Set<String> = ["name", "description", "key", "slug", "title", "category", "tags", "recommendedForRoles", "requires", "version", "license", "author",
                                           "homepage", "metadata", "when_to_use", "compatibility"]
    /// What only the person gives; named apart, so that it is said for what it is.
    static let granting: Set<String> = ["allowedtools", "tools", "hooks", "permissions", "permissionmode", "model", "env", "mcpservers"]
    /// The files a skill is made of: these folders, and these kinds.
    static let folders: Set<String> = ["references", "assets", "scripts", "templates", "examples"]
    static let extensions: Set<String> = ["md", "mdx", "txt", "json", "yaml", "yml", "csv", "tsv", "svg", "html", "css", "png", "jpg", "jpeg", "gif", "webp", "pdf", "sh", "py", "js", "ts", "rb"]
    /// Files an agent or its program reads by their name, wherever they are.
    static let readByName: Set<String> = ["claude.md", "agents.md", "gemini.md", "settings.json", "settings.local.json", "hooks.json", "plugin.json", "mcp.json", "package.json"]

    /// A header's keys that are not allowed, and whether it is one this reads
    /// whole: plain keys at the margin, each once, and their values under them.
    static func header(_ markdown: String) -> (refused: [String], readable: Bool) {
        let text = markdown.replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
        let lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { Substring($0) }
        guard let close = lines.dropFirst().firstIndex(of: "---"), lines.first.map(isFence) == true else { return ([], false) }
        var readable = true
        var keys: [String] = []
        for line in lines[1..<close] {
            if line.unicodeScalars.contains(where: { $0.value < 0x20 || $0 == "\u{85}" || $0 == "\u{2028}" || $0 == "\u{2029}" }) { readable = false }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || line.hasPrefix(" ") || line.hasPrefix("- ") || line == "-" { continue }
            // At the margin, one plain key and nothing else: no `? key`, no quotes, no merge, no flow, no tag, no anchor.
            guard line.range(of: #"^[A-Za-z][A-Za-z0-9_-]*:( |$)"#, options: .regularExpression) != nil else {
                readable = false
                continue
            }
            if line.range(of: #":[ ]+[&*!]"#, options: .regularExpression) != nil { readable = false }
            keys.append(String(line[..<line.firstIndex(of: ":")!]))
        }
        if Set(keys).count != keys.count { readable = false }
        // What the reader found too, however it came to it.
        let all = Set(keys).union(Frontmatter.parse(text).fields.keys)
        return (all.filter { !allowedKeys.contains($0) }.sorted(), readable)
    }

    static func isGrant(_ key: String) -> Bool { granting.contains(key.lowercased().filter { $0 != "-" && $0 != "_" }) }

    /// Why a file is none of a skill's, or nil.
    static func refusal(file path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if path.isEmpty || path.contains("\\") || parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) { return "A path leaves the skill." }
        if path == "SKILL.md" { return nil }
        if parts.contains(where: { $0.hasPrefix(".") }) { return "A hidden file or folder is none of a skill's." }
        let name = parts.last!.lowercased()
        if name.hasSuffix("skill.md") { return "A skill may not carry another one inside." }
        if readByName.contains(name) { return "A file an agent reads by its name is none of a skill's." }
        if parts.count > 1, !folders.contains(parts[0]) { return "A skill's folders are \(folders.sorted().joined(separator: ", "))." }
        guard let dot = name.lastIndex(of: "."), extensions.contains(String(name[name.index(after: dot)...])) else { return "A file of this kind is none of a skill's." }
        return nil
    }

    private static func isFence(_ line: Substring) -> Bool { line == "---" || line == "\u{FEFF}---" }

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

    /// A word's edge by its ASCII letters, as the patterns were written for: an
    /// accented letter against a command does not hide it.
    private static func ascii(_ regex: String) -> String {
        regex.replacingOccurrences(of: #"\b"#, with: "(?:(?<![A-Za-z0-9_])(?=[A-Za-z0-9_])|(?<=[A-Za-z0-9_])(?![A-Za-z0-9_]))", options: .literal)
    }

    private static func pattern(_ code: String, _ severity: Severity, _ message: String, _ regex: String)
        -> (code: String, severity: Severity, message: String, regex: NSRegularExpression) {
        (code, severity, message, try! NSRegularExpression(pattern: ascii(regex), options: [.caseInsensitive]))
    }

    static let outside = try! NSRegularExpression(pattern: #"(?:^|[\s(`'\"])@(?:~|/|\.\./)[^\s]*"#, options: [.anchorsMatchLines])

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
            let head = header(String(decoding: markdown, as: UTF8.self))
            for key in head.refused {
                if isGrant(key) { find("grants_itself", .error, "A skill may not set \(key) for itself.", "SKILL.md") }
                else { find("unknown_key", .error, "\(key) is not a key a skill's header may have.", "SKILL.md") }
            }
            if doc.hasFrontmatter, !head.readable {
                find("unreadable_header", .error, "The header must be plain keys, one a line: what cannot be read is refused.", "SKILL.md")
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
        if let why = refusal(file: path) { find("file_not_allowed", .error, why) }
        if data.count > CatalogInventory.maxBytes { find("oversized_file", .error, "Skill file exceeds \(CatalogInventory.maxBytes) bytes.") }
        let text = data.contains(0) ? nil : String(data: data, encoding: .utf8)
        guard kind == .asset || text != nil else {
            find("non_text_file", .error, "Non-asset skill files must be UTF-8 text.")
            return out
        }
        if [.asset, .script, .other].contains(kind) { find("\(kind.rawValue)_trust", .warning, "Skill includes a \(kind.rawValue) file.") }
        // A text asset is read too: a folder's name must not hide what it says.
        guard let text else { return out }
        // Claude Code runs what stands between !` and ` before the skill is read.
        if text.contains("!`") || text.contains("```!") { find("inline_command", .error, "A command run while the skill is read is not allowed.") }
        let all = NSRange(text.startIndex..., in: text)
        // A file of the machine's taken into the text as it is read.
        if outside.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { find("outside_reference", .error, "A reference to a file outside the skill is not allowed.") }
        for p in patterns where p.regex.firstMatch(in: text, range: all) != nil { find(p.code, p.severity, p.message) }
        if kind == .script, shellEval.firstMatch(in: text, range: all) != nil, !out.contains(where: { $0.code == "remote_fetch_exec" }) {
            find("remote_fetch_exec", .error, "Remote-fetch or dynamic execution pattern is not allowed.")
        }
        return out
    }

    /// Where a package's header says it came from, when it says it: theirs, in
    /// `metadata.sources`.
    public static func source(of files: [String: Data]) -> (type: SkillNeed.Source, commit: String?)? {
        guard let data = files["SKILL.md"],
              case .list(let entries)? = Frontmatter.parse(String(decoding: data, as: UTF8.self)).fields["metadata"]?.map?["sources"] else { return nil }
        for table in entries.compactMap(\.map) {
            switch table["kind"]?.text {
            case "github-dir", "github-file", "github": return (.github, table["commit"]?.text)
            case "skills-sh", "skills_sh": return (.skillsSh, table["commit"]?.text)
            case "url": return (.url, nil)
            default: continue
            }
        }
        return nil
    }

    /// Why a package is refused, from its own files: what `lampd skill audit`
    /// says, and what keeps it out.
    public static func refusal(slug: String, files: [String: Data], source given: SkillNeed.Source? = nil, commit: String? = nil) -> String? {
        let said = source(of: files)
        guard let type = given ?? said?.type else { return nil }
        let inventory = CatalogInventory.make(files, entry: "SKILL.md", prefix: slug).files
        let doc = Frontmatter.parse(String(decoding: files["SKILL.md"] ?? Data(), as: UTF8.self))
        let key = doc.fields["key"]?.text ?? doc.fields["metadata"]?.map?["skillKey"]?.text
        return refusal(slug: slug, source: type, trust: CatalogInventory.trust(inventory), commit: commit ?? said?.commit, key: key)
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
