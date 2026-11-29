import Foundation

/// A team written over the files it came from: what did not change keeps its text —
/// the keys LampBoard has no name for, the comments, the order, the quotes — and what
/// did change is the only line that does (D220, D223: what a person wrote stays).
enum TeamMerge {

    /// The files of `team`, over `source`, whose team was `old`.
    static func files(_ team: TeamPackage, old: TeamPackage, source: [String: String]) -> [String: String] {
        var out = TeamWriter.files(team)
        if let text = source[TeamFormat.entry] { out[TeamFormat.entry] = entry(text, team, old) }
        if let text = source[TeamFormat.sidecar] { out[TeamFormat.sidecar] = sidecar(text, team, old) }
        for role in team.roles {
            let path = "agents/\(role.slug)/AGENTS.md"
            guard let text = source[path], let before = old.role(role.slug) else { continue }
            out[path] = agent(text, role, before)
        }
        return out
    }

    static func entry(_ text: String, _ team: TeamPackage, _ old: TeamPackage) -> String {
        var edits: [String: [String]?] = [:]
        if team.name != old.name { edits["name"] = ["name: \(TeamWriter.quote(team.name))"] }
        if team.description != old.description { edits["description"] = ["description: \(TeamWriter.quote(team.description))"] }
        if team.slug != old.slug { edits["slug"] = ["slug: \(team.slug)"] }
        if team.manager != old.manager { edits["manager"] = ["manager: agents/\(team.manager)/AGENTS.md"] }
        let gone = Set(old.roles.map(\.slug)).subtracting(team.roles.map(\.slug)).union(team.manager == old.manager ? [] : [team.manager])
        var new = Set(team.roles.map(\.slug)).subtracting(old.roles.map(\.slug)).subtracting([team.manager])
        if team.manager != old.manager, team.role(old.manager) != nil { new.insert(old.manager) }
        return document(text, edits: edits, body: team.summary == old.summary ? nil : team.summary) { segments in
            guard !gone.isEmpty || !new.isEmpty else { return segments }
            return includes(segments, gone: gone, new: new.sorted())
        }
    }

    static func agent(_ text: String, _ role: TeamRole, _ old: TeamRole) -> String {
        var edits: [String: [String]?] = [:]
        if role.name != old.name { edits["name"] = ["name: \(TeamWriter.quote(role.name))"] }
        if role.title != old.title { edits["title"] = .some(role.title.map { ["title: \(TeamWriter.quote($0))"] }) }
        if role.reportsTo != old.reportsTo { edits["reportsTo"] = ["reportsTo: \(role.reportsTo ?? "null")"] }
        if role.skills != old.skills { edits["skills"] = .some(role.skills.isEmpty ? nil : ["skills:"] + role.skills.map { "  - \($0)" }) }
        return document(text, edits: edits, body: role.instructions == old.instructions ? nil : role.instructions) { $0 }
    }

    static func sidecar(_ text: String, _ team: TeamPackage, _ old: TeamPackage) -> String {
        var edits: [String: [String]?] = [:]
        if team.mode != old.mode { edits["mode"] = ["mode: \(team.mode.rawValue)"] }
        if team.director != old.director { edits["director"] = .some(team.mode == .org ? team.director.map { ["director: \($0)"] } : nil) }
        if team.account != old.account { edits["account"] = ["account: \(team.account)"] }
        if team.budget != old.budget { edits["budget"] = .some(team.budget.map { ["budget: \($0)"] }) }
        return lines(text) { all in
            let segments = apply(edits, to: split(all), before: "roles")
            return roles(segments, team, old).flatMap(\.lines)
        }
    }

    // MARK: - Segments: a key with its lines, or what stands between keys

    struct Segment: Equatable {
        var key: String?
        var lines: [String]
    }

    /// The lines cut at each key of the top (`indent` 0): a key's own lines follow it,
    /// deeper ones and a list at its indent included; a blank or a comment at the top
    /// stands by itself.
    static func split(_ lines: [String], indent: Int = 0) -> [Segment] {
        var out: [Segment] = []
        for line in lines {
            let depth = line.prefix { $0 == " " }.count
            let content = line.trimmingCharacters(in: .whitespaces)
            if depth == indent, !content.isEmpty, !content.hasPrefix("#"), !content.hasPrefix("-"), let colon = content.firstIndex(of: ":") {
                out.append(Segment(key: content[..<colon].trimmingCharacters(in: .whitespaces), lines: [line]))
            } else if (depth > indent || content.hasPrefix("-")), !content.isEmpty, let last = out.indices.last, out[last].key != nil {
                out[last].lines.append(line)
            } else if let last = out.indices.last, out[last].key == nil {
                out[last].lines.append(line)
            } else {
                out.append(Segment(key: nil, lines: [line]))
            }
        }
        return out
    }

    /// The keys edited, removed, or added after the last one (before `before`, when there).
    static func apply(_ edits: [String: [String]?], to segments: [Segment], before: String? = nil) -> [Segment] {
        var out: [Segment] = []
        for segment in segments {
            guard let key = segment.key, let edit = edits[key] else { out.append(segment); continue }
            if let edit { out.append(Segment(key: key, lines: edit)) }
        }
        let have = Set(segments.compactMap(\.key))
        for (key, edit) in edits.sorted(by: { $0.key < $1.key }) where !have.contains(key) {
            guard let edit else { continue }
            let at = before.flatMap { b in out.firstIndex { $0.key == b } } ?? out.lastIndex { $0.key != nil }.map { $0 + 1 } ?? out.count
            out.insert(Segment(key: key, lines: edit), at: at)
        }
        return out
    }

    /// `includes`: the leaving roles' lines out, the new roles' in; a flow list is written out.
    static func includes(_ segments: [Segment], gone: Set<String>, new: [String]) -> [Segment] {
        let added = new.map { "  - agents/\($0)/AGENTS.md" }
        guard let at = segments.firstIndex(where: { $0.key == "includes" }) else {
            return added.isEmpty ? segments : apply(["includes": ["includes:"] + added], to: segments)
        }
        var lines = segments[at].lines
        if lines.count == 1, let colon = lines[0].firstIndex(of: ":"),
           let inline = Frontmatter.scalar(String(lines[0][lines[0].index(after: colon)...])).texts {
            lines = ["includes:"] + inline.map { "  - \($0)" }
        }
        lines.removeAll { line in gone.contains { line.contains("agents/\($0)/AGENTS.md") } }
        let indent = lines.dropFirst().first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("-") }.map { String($0.prefix { $0 == " " }) } ?? "  "
        lines += new.map { "\(indent)- agents/\($0)/AGENTS.md" }
        var out = segments
        if lines.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("-") }) { out[at].lines = lines } else { out.remove(at: at) }
        return out
    }

    /// The sidecar's `roles`: a leaving role's block out, a new one's in when it has
    /// settings, a changed one's written again; the others, and every comment, as they were.
    static func roles(_ segments: [Segment], _ team: TeamPackage, _ old: TeamPackage) -> [Segment] {
        let gone = Set(old.roles.map(\.slug)).subtracting(team.roles.map(\.slug))
        let changed = team.roles.filter { role in old.role(role.slug).map { $0.settings != role.settings } ?? true }
        guard !gone.isEmpty || !changed.isEmpty else { return segments }
        func block(_ role: TeamRole, _ indent: String) -> [String] {
            let set = TeamWriter.settings(role.settings)
            return set.isEmpty ? [] : ["\(indent)\(role.slug):"] + set.map { "\(indent)  \($0)" }
        }
        guard let at = segments.firstIndex(where: { $0.key == "roles" }) else {
            let new = changed.flatMap { block($0, "  ") }
            return new.isEmpty ? segments : apply(["roles": ["roles:"] + new], to: segments)
        }
        var out = segments
        let inner = Array(segments[at].lines.dropFirst())
        guard let first = inner.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }) else {
            // `roles:` empty, or on one line: written out.
            let all = team.roles.flatMap { block($0, "  ") }
            out[at].lines = all.isEmpty ? [] : ["roles:"] + all
            if all.isEmpty { out.remove(at: at) }
            return out
        }
        let depth = first.prefix { $0 == " " }.count
        var edits: [String: [String]?] = [:]
        for slug in gone { edits[slug] = .some(nil) }
        for role in changed {
            let lines = block(role, String(repeating: " ", count: depth))
            edits[role.slug] = .some(lines.isEmpty ? nil : lines)
        }
        let kept = apply(edits, to: split(inner, indent: depth))
        // With no role left in it the key would hold nothing: its comments stay without it.
        out[at].lines = (kept.contains { $0.key != nil } ? [segments[at].lines[0]] : []) + kept.flatMap(\.lines)
        return out
    }

    // MARK: - Text

    /// A markdown file with its header edited, and its body replaced when `body` says one.
    static func document(_ text: String, edits: [String: [String]?], body: String?, _ more: ([Segment]) -> [Segment]) -> String {
        lines(text) { all in
            guard all.first == "---", let close = all.dropFirst().firstIndex(of: "---") else { return all }
            let header = more(apply(edits, to: split(Array(all[1..<close])))).flatMap(\.lines)
            var rest = Array(all[(close + 1)...])
            if let body {
                let words = body.trimmingCharacters(in: .whitespacesAndNewlines)
                rest = words.isEmpty ? [""] : [""] + words.components(separatedBy: "\n") + [""]
            }
            return ["---"] + header + ["---"] + rest
        }
    }

    /// The text cut in lines, changed, and put back with the line ends it had.
    static func lines(_ text: String, _ body: ([String]) -> [String]) -> String {
        let windows = text.contains("\r\n")
        let plain = windows ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
        let out = body(plain.components(separatedBy: "\n")).joined(separator: "\n")
        return windows ? out.replacingOccurrences(of: "\n", with: "\r\n") : out
    }
}
