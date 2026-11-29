import Foundation

/// «Ready-made teams» (parity mock 7): the templates that come with LampBoard and
/// the person's own, looked at before anything is written. Pure.
public struct TeamGallery: Sendable, Equatable {

    public struct Card: Sendable, Equatable, Identifiable {
        public var id: String
        public var name: String
        public var about: String
        public var kind: String
        public var roles: Int
        public var recurring: Int
        public var trust: CatalogTrust
        /// Everything wrong with it; empty, it can be used.
        public var problems: [String]
        public var files: [String: String]
        public var mine: Bool
    }

    public static let kinds = ["Start here", "Software", "Product", "Content", "Communication", "Mine"]
    static let kindOf = ["core-exec-team": "Start here", "product-engineering": "Software", "product-design": "Product",
                         "content-machine": "Content", "front-desk": "Communication"]

    /// The carried ones first, as the page has them.
    public static func cards(own: [(slug: String, files: [String: String])] = []) -> [Card] {
        let carried = TeamCatalog.templates.map { card($0.slug, $0.files, kind: kindOf[$0.slug] ?? "Software", mine: false) }
            .sorted { (kinds.firstIndex(of: $0.kind) ?? 9) < (kinds.firstIndex(of: $1.kind) ?? 9) }
        return carried + own.map { card($0.slug, $0.files, kind: "Mine", mine: true) }
    }

    public static func card(_ slug: String, _ files: [String: String], kind: String, mine: Bool) -> Card {
        let check = TeamFormat.check(files: files, folder: slug)
        let header = files["TEAM.md"].map { Frontmatter.parse($0) }
        return Card(id: (mine ? "mine/" : "") + slug, name: check.team?.name ?? header?.fields["name"]?.text ?? slug, about: check.team?.description ?? header?.fields["description"]?.text ?? "",
                    kind: kind, roles: check.team?.roles.count ?? files.keys.filter { $0.hasPrefix("agents/") && $0.hasSuffix("/AGENTS.md") }.count,
                    recurring: recurring(files).count, trust: trust(files), problems: check.team == nil ? check.problems.map { "\($0)" } : [], files: files, mine: mine)
    }

    /// What a person trusts in it: its own settings file is no picture.
    static func trust(_ files: [String: String]) -> CatalogTrust {
        let made = CatalogInventory.make(files.filter { $0.key != TeamFormat.sidecar }.mapValues { Data($0.utf8) }, entry: TeamFormat.entry, prefix: "team")
        return CatalogInventory.trust(made.files)
    }

    /// `TASK.md` files: the ones that come back, and the ones given once.
    static func tasks(_ files: [String: String]) -> [(name: String, recurring: Bool)] {
        files.keys.filter { $0.hasSuffix("/TASK.md") }.sorted().map { path in
            let header = Frontmatter.parse(files[path] ?? "")
            return (header.fields["name"]?.text ?? path, header.fields["recurring"]?.bool == true)
        }
    }
    static func recurring(_ files: [String: String]) -> [String] { tasks(files).filter(\.recurring).map(\.name) }

    public static func find(_ cards: [Card], query: String, kind: String?) -> [Card] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return cards.filter { c in
            (kind == nil || c.kind == kind) && (q.isEmpty || (c.name + c.about + c.files.keys.joined()).lowercased().contains(q))
        }
    }

    public static func said(_ trust: CatalogTrust) -> (text: String, warns: Bool) {
        switch trust {
        case .markdown: return ("Only text", false)
        case .assets: return ("Text and pictures", false)
        case .scripts: return ("Contains programs", true)
        case .external: return ("Takes pieces from outside", true)
        }
    }

    // MARK: one team

    public struct Role: Sendable, Equatable, Identifiable {
        public var id: String
        public var name: String
        public var level: Int
        public var does: String
        public var reports: String
        public var agent: String
    }

    /// The chart: who is over whom, the manager first.
    public static func roles(_ card: Card) -> [Role] {
        guard let team = TeamFormat.check(files: card.files, folder: card.id).team else { return [] }
        var out: [Role] = [], seen: Set<String> = []
        func add(_ r: TeamRole, _ level: Int) {
            guard seen.insert(r.slug).inserted else { return }
            let boss = r.reportsTo.flatMap { b in team.roles.first { $0.slug == b }?.name }
            let first = r.instructions.split(separator: "\n").first.map(String.init) ?? ""
            out.append(Role(id: r.slug, name: r.name, level: min(2, level), does: r.title ?? first, reports: boss.map { "reports to \($0)" } ?? "reports to you",
                            agent: AgentChoice(r.settings.agent).label))
            team.roles.filter { $0.reportsTo == r.slug }.forEach { add($0, level + 1) }
        }
        team.roles.filter { $0.reportsTo == nil }.forEach { add($0, 0) }
        team.roles.forEach { add($0, 1) }
        return out
    }

    public struct Line: Sendable, Equatable, Identifiable {
        public var name: String
        public var said: String
        public var kind: String
        public var id: String { kind + name }
    }

    /// What it brings beside its roles: skills, work that comes back, tasks, sections, what it asks for.
    public static func brings(_ card: Card, known: Set<String> = CarriedSkills.slugs) -> [Line] {
        guard let team = TeamFormat.check(files: card.files, folder: card.id).team else { return [] }
        let own = Set(card.files.keys.filter { $0.hasPrefix("skills/") }.map { String($0.split(separator: "/")[1]) })
        var out: [Line] = []
        for skill in Set(team.roles.flatMap(\.skills)).union(own).sorted() {
            out.append(Line(name: skill, said: own.contains(skill) ? "Skill, comes with it" : known.contains(skill) ? "Skill, comes with LampBoard" : "Skill, nowhere to be found", kind: "skill"))
        }
        for task in tasks(card.files) {
            out.append(Line(name: task.name, said: task.recurring ? "Recurring, no time set: arrives paused" : "One task, given once", kind: task.recurring ? "recurring" : "task"))
        }
        for path in card.files.keys.filter({ $0.hasSuffix("/PROJECT.md") }).sorted() {
            out.append(Line(name: Frontmatter.parse(card.files[path] ?? "").fields["name"]?.text ?? path, said: "Section of the project, with its goal", kind: "section"))
        }
        return out
    }

    public static func fileNames(_ card: Card) -> [String] { card.files.keys.sorted { a, b in
        func rank(_ s: String) -> Int { s == "TEAM.md" ? 0 : s.hasPrefix("agents/") ? 1 : s.hasPrefix("projects/") ? 2 : s.hasPrefix("skills/") ? 3 : 4 }
        return (rank(a), a) < (rank(b), b)
    } }

    public static func size(_ card: Card) -> String {
        let bytes = card.files.values.reduce(0) { $0 + $1.utf8.count }
        return "\(card.files.count) files, \(max(1, (bytes + 512) / 1024)) KB"
    }

    // MARK: before anything is written

    public struct PlanRow: Sendable, Equatable, Identifiable {
        public var id: String
        public var name: String
        public var said: String
        public var on: Bool
    }

    /// The roles that join, ticked or not, and who a left-out role's own report to.
    public static func plan(_ card: Card, out: Set<String>) -> [PlanRow] {
        guard let team = TeamFormat.check(files: card.files, folder: card.id).team else { return [] }
        return team.roles.map { r in
            let on = !out.contains(r.slug)
            let under = team.roles.contains { $0.reportsTo == r.slug && !out.contains($0.slug) }
            return PlanRow(id: r.slug, name: r.name, said: on ? "Joins" : "Left out" + (under ? ". Those under it will report to you" : ""), on: on)
        }
    }

    /// The team as it will be written: what was unticked is not in it.
    public static func draft(_ card: Card, out: Set<String>, account: String) -> TeamDraft? {
        guard let team = TeamFormat.check(files: card.files, folder: card.id).team else { return nil }
        var draft = TeamDraft(team, extra: card.files.filter { $0.key.hasPrefix("skills/") || $0.key.hasPrefix("projects/") })
        draft.account = account
        draft.roles = draft.roles.map { r in
            var r = r
            r.on = !out.contains(r.slug)
            if let boss = r.reportsTo, out.contains(boss) { r.reportsTo = nil }
            return r
        }
        if let director = draft.director, out.contains(director) { draft.director = draft.on.first?.slug }
        return draft
    }
}
