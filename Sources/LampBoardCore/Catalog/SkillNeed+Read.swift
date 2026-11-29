// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/teams-catalog/src/catalog-builder.ts, `resolveSkillRequirement` and
// `resolveDeclaredSkillRequirement`, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: one reading for the catalog's builder and for a team's folder. See Ported/PAPERCLIP.md.
import Foundation

extension SkillNeed {

    static func nowhere(_ ref: String) -> String { "skill reference \"\(ref)\" does not resolve to a local team skill or a catalog skill." }

    /// A skill by its name: the team's own first.
    static func named(_ ref: String, _ roles: [String], own: [String], catalog: (String) -> CatalogSkill?) -> SkillNeed {
        if own.contains(ref) { return SkillNeed(type: .local, ref: ref, roles: roles, resolved: true) }
        if let skill = catalog(ref) { return SkillNeed(type: .catalog, ref: ref, roles: roles, resolved: true, catalogKey: skill.key, catalogID: skill.id) }
        return SkillNeed(type: .catalog, ref: ref, roles: roles, resolved: false)
    }

    /// One entry of `requiredSkills`.
    static func declared(_ value: Frontmatter.Value, isRole: (String) -> Bool, named: (String, [String]) -> SkillNeed, say: (String) -> Void) -> SkillNeed? {
        func known(_ ref: String, _ roles: [String]) -> SkillNeed {
            let need = named(ref, roles)
            if !need.resolved { say(nowhere(ref)) }
            return need
        }
        if let ref = value.text { return known(ref, []) }
        guard let table = value.map else {
            say("requiredSkills entries must be strings or objects.")
            return nil
        }
        let said = table["type"]?.text ?? table["sourceType"]?.text ?? "catalog"
        guard let type = Source(rawValue: said) else {
            say("requiredSkills type \"\(said)\" is not supported.")
            return nil
        }
        guard let ref = ["ref", "key", "slug", "url", "path"].compactMap({ table[$0]?.text }).first else {
            say("requiredSkills \(said) entry must include a ref, key, slug, url, or path.")
            return SkillNeed(type: type, ref: "", resolved: false)
        }
        let roles = (table["agentSlugs"]?.texts ?? []).filter(isRole).sorted()
        if type == .catalog || type == .local {
            let need = known(ref, roles)
            if type == .local, need.type != .local, need.resolved {
                say("required local skill \"\(ref)\" does not resolve to skills/<slug>/SKILL.md.")
                return SkillNeed(type: .local, ref: ref, roles: roles, resolved: false)
            }
            return need
        }
        return SkillNeed(type: type, ref: ref, roles: roles, resolved: true, commit: table["commit"]?.text ?? table["sourceRef"]?.text)
    }

    /// What a team's folder asks for beside its roles' own skills, and what is
    /// wrong with it. An outside source is pinned, whoever the team is from; whether
    /// it may be read at all is asked when the team is installed (F18).
    /// - Parameter known: the skills there are, by slug; nil when that is not known here.
    static func required(_ fields: [String: Frontmatter.Value], own: [String], roles: [String], known: Set<String>?) -> (needs: [SkillNeed], problems: [String]) {
        guard let value = fields["requiredSkills"], !value.isNull else { return ([], []) }
        guard case .list(let items) = value else { return ([], ["requiredSkills must be a list"]) }
        var problems: [String] = []
        let needs = items.compactMap { item in
            declared(item, isRole: roles.contains, named: { ref, roles in
                let found = named(ref, roles, own: own, catalog: { CatalogLookup.find($0, CarriedSkills.skills) })
                guard !found.resolved else { return found }
                let kept = known?.contains(ref.split(separator: "/").last.map(String.init) ?? ref) ?? true
                return SkillNeed(type: .catalog, ref: ref, roles: roles, resolved: kept)
            }, say: { problems.append($0) })
        }
        let outside = needs.filter { $0.type != .catalog && $0.type != .local }
        problems += prepare(outside, kind: .optional, policy: Policy(external: true)).problems
        return (needs, problems)
    }
}
