// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/company-skills.ts, `parseSkillImportSourceInput`,
// `normalizeRemoteSkillImportSource`, `normalizeGitHubSkillDirectory`, and
// server/src/services/company-portability.ts, `parseGitHubSourceUrl`, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: nothing is fetched; a machine's own address is refused; an owner or a repository
// made of dots is none; a team's entry is TEAM.md. See Ported/PAPERCLIP.md.
import Foundation

/// Where a person says a skill is, read without running anything they pasted.
public struct SkillSource: Sendable, Equatable {
    public var source: String
    public var skill: String?
    /// The skills.sh page it was named by.
    public var page: String?

    public init(source: String, skill: String?, page: String?) {
        self.source = source
        self.skill = skill
        self.page = page
    }

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public var description: String
        init(_ text: String) { description = text }
    }

    public static func parse(_ raw: String) throws -> SkillSource {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var source = trimmed
        var skill: String?
        if trimmed.range(of: #"^npx\s+skills\s+add(\s+|$)"#, options: [.regularExpression, .caseInsensitive]) != nil {
            let tokens = self.tokens(trimmed)
            source = tokens.count > 3 ? tokens[3] : ""
            for (i, token) in tokens.enumerated().dropFirst(4) {
                if token == "--skill" { skill = i + 1 < tokens.count ? slug(tokens[i + 1]) : nil }
                if token.hasPrefix("--skill=") { skill = slug(String(token.dropFirst(8))) }
            }
        }
        guard !source.isEmpty else { throw Problem("Skill source is required.") }
        if source.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:"#, options: .regularExpression) == nil {
            let parts = source.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard (2...3).contains(parts.count), parts.allSatisfy(isName) else { return SkillSource(source: source, skill: skill, page: nil) }
            let repository = "https://github.com/\(parts[0])/\(parts[1])"
            guard parts.count == 3 else { return SkillSource(source: repository, skill: skill, page: nil) }
            return SkillSource(source: repository, skill: slug(parts[2]), page: "https://skills.sh/" + source)
        }
        return try remote(source, skill)
    }

    private static func remote(_ raw: String, _ skill: String?) throws -> SkillSource {
        guard let url = URLComponents(string: raw), let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme) else {
            throw Problem(raw.lowercased().hasPrefix("http") ? "Invalid remote skill source URL." : "Remote skill sources must use HTTPS")
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else { throw Problem("Invalid remote skill source URL.") }
        guard url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
            throw Problem("Remote skill source URLs cannot include credentials, query parameters, or fragments.")
        }
        guard scheme == "https" else { throw Problem("Remote skill sources must use HTTPS") }
        guard !PrivateHost.matches(host) else { throw Problem("Remote skill source URLs cannot name a machine of the local network.") }
        let segments = url.path.split(separator: "/").map(String.init)
        guard !segments.contains(where: { $0 == ".." || $0 == "." }) else { throw Problem("Invalid remote skill source URL.") }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if bare == "skills.sh", (2...3).contains(segments.count), segments.allSatisfy(isName) {
            let repository = "https://github.com/\(segments[0].lowercased())/\(segments[1].lowercased())"
            let page = "https://skills.sh/" + segments.joined(separator: "/")
            return SkillSource(source: repository, skill: segments.count == 3 ? slug(segments[2]) : skill, page: page)
        }
        guard segments.count >= 2, !host.hasSuffix(".githubusercontent.com"), host != "gist.github.com", !url.path.hasSuffix(".md") else {
            return SkillSource(source: url.string ?? raw, skill: skill, page: nil)
        }
        let name = (bare == "github.com" ? bare : host) + (url.port.map { ":\($0)" } ?? "")
        let path = [segments[0].lowercased(), bareRepository(segments[1]).lowercased()] + segments.dropFirst(2)
        return SkillSource(source: "https://\(name)/" + path.joined(separator: "/"), skill: skill, page: nil)
    }

    /// Words as a shell would split them, and nothing a shell would do with them.
    static func tokens(_ raw: String) -> [String] {
        let all = NSRange(raw.startIndex..., in: raw)
        return (try! NSRegularExpression(pattern: #""[^"]*"|'[^']*'|\S+"#)).matches(in: raw, range: all).compactMap { m in
            Range(m.range, in: raw).map { raw[$0].trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
        }
    }

    static func isName(_ s: String) -> Bool {
        s.range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil && s.contains { $0 != "." }
    }

    static func slug(_ s: String) -> String? {
        let slug = TeamFormat.slugify(s)
        return slug.isEmpty ? nil : slug
    }

    static func bareRepository(_ s: String) -> String { s.lowercased().hasSuffix(".git") ? String(s.dropLast(4)) : s }

    /// A skill's folder in a repository, from what a person pasted or an old record kept.
    public static func directory(_ raw: String, fallback: String) -> String {
        let parts = raw.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init).filter { $0 != "." }
        if parts.last?.lowercased() == "skill.md" { return parts.dropLast().joined(separator: "/") }
        return parts.isEmpty ? (raw.isEmpty ? fallback : "") : parts.joined(separator: "/")
    }
}

/// An address of this machine or of its network: nothing is ever asked of one
/// because a file or a pasted line named it.
public enum PrivateHost {
    public static func matches(_ raw: String) -> Bool {
        let host = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        if host == "localhost" || [".localhost", ".local", ".internal", ".lan", ".home.arpa"].contains(where: { host.hasSuffix($0) }) { return true }
        if host.contains(":") {
            return host == "::1" || host == "::" || host.hasPrefix("fe8") || host.hasPrefix("fe9") || host.hasPrefix("fea") || host.hasPrefix("feb")
                || host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("::ffff:")
        }
        // A number alone is an address too, written another way.
        if !host.contains(".") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ $0.first?.isNumber == true }) else { return false }
        guard parts.count == 4, let a = Int(parts[0]), let b = Int(parts[1]), Int(parts[2]) != nil, Int(parts[3]) != nil else {
            return parts.last.map { !$0.contains(where: \.isLetter) } ?? true
        }
        return [0, 10, 127].contains(a) || (a == 169 && b == 254) || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
            || (a == 100 && (64...127).contains(b)) || a >= 224
    }
}

/// A team in a repository, by the address a person pasted.
public struct RepositoryAddress: Sendable, Equatable {
    public var host: String
    public var owner: String
    public var repository: String
    public var ref: String
    public var folder: String
    public var entry: String

    public init(host: String, owner: String, repository: String, ref: String, folder: String, entry: String) {
        self.host = host
        self.owner = owner
        self.repository = repository
        self.ref = ref
        self.folder = folder
        self.entry = entry
    }

    public static func parse(_ raw: String) throws -> RepositoryAddress {
        guard let url = URLComponents(string: raw), let host = url.host?.lowercased(), !host.isEmpty else { throw SkillSource.Problem("Invalid GitHub URL") }
        guard url.scheme?.lowercased() == "https" else { throw SkillSource.Problem("GitHub source URL must use HTTPS") }
        guard url.user == nil, url.password == nil else { throw SkillSource.Problem("A source URL cannot include credentials.") }
        guard !PrivateHost.matches(host) else { throw SkillSource.Problem("A source URL cannot name a machine of the local network.") }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { throw SkillSource.Problem("Invalid GitHub URL") }
        func query(_ name: String) -> String { url.queryItems?.first { $0.name == name }?.value?.trimmingCharacters(in: .whitespaces) ?? "" }
        var out = RepositoryAddress(host: host, owner: parts[0], repository: SkillSource.bareRepository(parts[1]), ref: "main", folder: "",
                                    entry: TeamFormat.entry)
        let ref = query("ref"), path = try inside(query("path")), entry = try inside(query("entry"))
        if !ref.isEmpty || !path.isEmpty || !entry.isEmpty {
            if !ref.isEmpty { out.ref = ref }
            out.folder = path.isEmpty ? folder(of: entry) : path
            out.entry = entry.isEmpty ? [path, TeamFormat.entry].filter { !$0.isEmpty }.joined(separator: "/") : entry
        } else if parts.count > 2, ["tree", "blob"].contains(parts[2]) {
            if parts.count > 3 { out.ref = parts[3] }
            let rest = try inside(parts.dropFirst(4).joined(separator: "/"))
            if parts[2] == "blob" {
                guard !rest.isEmpty else { throw SkillSource.Problem("Invalid GitHub blob URL") }
                (out.entry, out.folder) = (rest, folder(of: rest))
            } else {
                out.folder = rest
                out.entry = [rest, TeamFormat.entry].filter { !$0.isEmpty }.joined(separator: "/")
            }
        }
        return out
    }

    private static func folder(of path: String) -> String { path.split(separator: "/").dropLast().joined(separator: "/") }

    private static func inside(_ path: String) throws -> String {
        let parts = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init).filter { $0 != "." }
        guard !parts.contains("..") else { throw SkillSource.Problem("A source path leaves the repository.") }
        return parts.joined(separator: "/")
    }
}
