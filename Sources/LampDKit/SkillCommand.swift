import Foundation
import LampBoardCore

/// `lampd skill`: the skills kept on this machine.
///
///   lampd skill list [--search words] [--json]
///   lampd skill show --skill ref | file --skill ref --path p
///   lampd skill add <source> [--as slug] [--conflict skip|rename|replace]
///       a carried skill, a folder, a .zip, or an address (owner/repo/skill, https://…)
///   lampd skill update|reset|remove --skill ref
///   lampd skill new --name n [--as slug] [--description d]      its text on standard input
///   lampd skill edit --skill ref --version n [--path p]         the file on standard input
///   lampd skill rename --skill ref --name n [--as slug]
///   lampd skill fork --skill ref [--as slug] [--role project/role]…
///   lampd skill scan <folder> [--import path]… [--conflict c]
///   lampd skill assign --role project/role --mode add|remove|replace <skill[@version]>…
///   lampd skill versions --skill ref | given --role project/role
///
/// Adding looks first (`SkillAudit`): a hard stop keeps nothing. A role's skills are
/// kept here, and each run of the role on Claude Code is given them (T-S10).
public enum SkillCommand {

    public typealias Output = TeamCommand.Output

    static let verbs: [LampDArguments.Verb] = [
        .init(path: ["skill", "list"], values: ["search"], flags: ["json", "run"], freeText: true, usage: "skill list [--search words] [--json] | skill list --run   (what a run has, the manual's)"),
        .init(path: ["skill", "show"], values: ["skill"], usage: "skill show --skill ref"),
        .init(path: ["skill", "file"], values: ["skill", "path", "version"], usage: "skill file --skill ref --path p [--version n]"),
        .init(path: ["skill", "versions"], values: ["skill"], usage: "skill versions --skill ref"),
        .init(path: ["skill", "given"], values: ["role"], usage: "skill given --role project/role"),
        .init(path: ["skill", "add"], values: ["as", "conflict"], words: 1...1,
              usage: "skill add <carried skill|folder|file.zip|owner/repo/skill|https://…> [--as slug] [--conflict skip|rename|replace]"),
        .init(path: ["skill", "update"], values: ["skill"], usage: "skill update --skill ref"),
        .init(path: ["skill", "reset"], values: ["skill"], usage: "skill reset --skill ref"),
        .init(path: ["skill", "remove"], values: ["skill"], usage: "skill remove --skill ref"),
        .init(path: ["skill", "new"], values: ["name", "as", "description"], freeText: true, usage: "skill new --name n [--as slug] [--description d]   (its text on standard input)"),
        .init(path: ["skill", "edit"], values: ["skill", "version", "path"], usage: "skill edit --skill ref --version n [--path p]   (the file on standard input)"),
        .init(path: ["skill", "rename"], values: ["skill", "name", "as"], freeText: true, usage: "skill rename --skill ref --name n [--as slug]"),
        .init(path: ["skill", "fork"], values: ["skill", "as", "role"], repeated: ["role"], usage: "skill fork --skill ref [--as slug] [--role project/role]…"),
        .init(path: ["skill", "scan"], values: ["import", "conflict"], repeated: ["import"], words: 1...1,
              usage: "skill scan <folder> [--import path]… [--conflict skip|rename|replace]"),
        .init(path: ["skill", "assign"], values: ["role", "mode"], words: 0...40, usage: "skill assign --role project/role --mode add|remove|replace <skill[@version]>…"),
        .init(path: ["skill", "try"], values: ["skill", "version", "role", "cancel", "delete", "again"], flags: ["json", "list"],
              usage: "skill try --skill ref --role project/role [--version n]   (what to ask on standard input) | skill try --skill ref --list [--json] | skill try --cancel|--delete|--again <try>   (the person's alone)"),
    ]

    /// The options and the words of a verb already checked.
    struct Given {
        /// Said or not: they take no value.
        static let flags: Set<String> = ["json", "list", "no-schedule", "live", "apply", "no-projects", "paused", "external", "unpinned", "installed", "plan", "accept", "reject", "welcome"]
        var options: [String: [String]] = [:]
        var words: [String] = []
        init(_ arguments: [String]) {
            var i = 2
            while i < arguments.count {
                if arguments[i].hasPrefix("--") {
                    let name = String(arguments[i].dropFirst(2))
                    if Self.flags.contains(name) {
                        options[name] = [""]
                        i += 1
                    } else {
                        options[name, default: []].append(i + 1 < arguments.count ? arguments[i + 1] : "")
                        i += 2
                    }
                } else {
                    words.append(arguments[i])
                    i += 1
                }
            }
        }
        func one(_ name: String) -> String? { options[name]?.first }
    }

    public static func run(_ arguments: [String], paths: LampDPaths, input: () -> Data, git: GitSource = .live, now: Date = Date()) -> Output {
        let g = Given(arguments), store = SkillStore(paths: paths)
        do {
            switch arguments.count > 1 ? arguments[1] : "" {
            case "list": return try list(store, g)
            case "show": return try show(store, g, git)
            case "file": return try file(store, g)
            case "add": return try add(store, g, git, now)
            case "update": return try update(store, g, git, now)
            case "reset": return try reset(store, g, git)
            case "remove":
                let gone = try store.update { try $0.remove(try need(g, "skill")) }
                return Output(text: "removed \(gone.slug); its versions stay in \(store.directory)/content", code: 0)
            case "new": return try new(store, g, input(), now)
            case "edit": return try edit(store, g, input(), now)
            case "rename": return try rename(store, g, now)
            case "fork": return try fork(store, g, now)
            case "scan": return try scan(store, g, now)
            case "versions":
                let skill = try kept(try store.load(), try need(g, "skill"))
                return Output(text: skill.versions.reversed().map { "\($0.n)  \(EngineRowCodec.stamp($0.at))  \($0.why)\(store.files($0.hash) == nil ? ", its files are gone" : "")" }.joined(separator: "\n"), code: 0)
            case "given":
                let given = try store.load().given(try need(g, "role"))
                return Output(text: given.isEmpty ? "no skills" : given.map { "\($0.key)\($0.version.map { " at \($0)" } ?? "")\($0.pinned ? ", pinned" : "")" }.joined(separator: "\n"), code: 0)
            case "assign":
                let role = try need(g, "role")
                let change = try store.update { try $0.assign(role, g.one("mode"), g.words) }
                let lines = ["\(role): \(change.skills.isEmpty ? "no skills" : change.skills.joined(separator: ", "))"]
                    + change.missing.map { "· \($0) is no skill any more: remove it, or keep it again" }
                return Output(text: (lines + ["· its next run on Claude Code has them; an agent that takes no skills is said to lack them"]).joined(separator: "\n"), code: 0)
            case "try": return try tried(g, paths: paths, input: input)
            default: return Output(text: "no such verb", code: 2)
            }
        } catch let usage as Usage {
            return Output(text: usage.text, code: 2)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    struct Usage: Error { let text: String }

    /// `skill try` (T-S14): a skill tried by a role's agent in a hidden task, and its tries.
    static func tried(_ g: Given, paths: LampDPaths, input: () -> Data) throws -> Output {
        let trials = SkillTrials(paths: paths)
        var shown: [SkillTrial]
        // A list is anybody's, and does nothing else whatever else is said with it.
        if g.options["list"] != nil { shown = try trials.list(skill: try need(g, "skill")) }
        else if let id = g.one("cancel") { shown = [try trials.cancel(id)] }
        else if let id = g.one("delete") { try trials.delete(id); return Output(text: "deleted \(id)", code: 0) }
        else if let id = g.one("again") { shown = [try trials.again(id)] }
        else {
            let version = try g.one("version").map { try Int($0) ?? { throw Usage(text: "--version is a number") }() }
            shown = [try trials.start(skill: try need(g, "skill"), version: version, role: try need(g, "role"), input: String(decoding: input(), as: UTF8.self))]
        }
        guard g.options["json"] == nil else {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return Output(text: String(decoding: try encoder.encode(shown), as: UTF8.self), code: 0)
        }
        return Output(text: shown.isEmpty ? "no tries" : shown.map(line).joined(separator: "\n"), code: 0)
    }

    static func line(_ t: SkillTrial) -> String {
        var out = "\(t.id)  \(t.slug) v\(t.version)  \(t.role)  \(t.state.rawValue)"
        if let tokens = t.tokens { out += "  \(tokens.total) tokens" }
        if let cost = t.costUsd { out += String(format: "  $%.4f", cost) }
        if let error = t.error { out += "\n    " + error }
        if let output = t.output, !output.isEmpty { out += "\n    " + output.replacingOccurrences(of: "\n", with: "\n    ") }
        return out
    }

    static func need(_ g: Given, _ name: String) throws -> String {
        guard let value = g.one(name), !value.isEmpty else { throw Usage(text: "--\(name) is needed") }
        return value
    }

    static func conflict(_ g: Given) throws -> SkillShelf.OnConflict {
        guard let raw = g.one("conflict") else { return .skip }
        guard let c = SkillShelf.OnConflict(rawValue: raw) else { throw Usage(text: "--conflict is skip, rename or replace") }
        return c
    }

    // MARK: reading

    static func list(_ store: SkillStore, _ g: Given) throws -> Output {
        let shelf = try store.load()
        let rows = shelf.skills.map { SkillRow(key: $0.key, name: $0.name, slug: $0.slug, description: $0.description, categories: [$0.origin.source.rawValue]) }
            + CarriedSkills.skills.filter { c in !shelf.skills.contains { $0.key == c.key } }
            .map { SkillRow(key: $0.key, name: $0.name, slug: $0.slug, description: $0.description, categories: ["carried, not kept"]) }
        let found = SkillRow.filter(rows, g.one("search") ?? "")
        if g.one("json") != nil {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return Output(text: String(decoding: try encoder.encode(found.map { ["key": $0.key, "name": $0.name, "description": $0.description ?? "", "source": $0.categories[0]] }), as: UTF8.self), code: 0)
        }
        // Never the text of a skill: a list is a list.
        return Output(text: found.isEmpty ? "nothing found" : found.map { "\($0.key)  \($0.name) (\($0.categories[0]))" }.joined(separator: "\n"), code: 0)
    }

    static func kept(_ shelf: SkillShelf, _ ref: String) throws -> KeptSkill {
        let named = shelf.skills.filter { $0.slug == ref }
        if named.count > 1, !shelf.skills.contains(where: { $0.id == ref || $0.key == ref }) {
            throw SkillShelf.Problem("\(ref) is more than one: \(named.map(\.key).sorted().joined(separator: ", "))")
        }
        guard let skill = shelf.find(ref) else { throw SkillShelf.Problem("no skill \"\(ref)\" is kept") }
        return skill
    }

    static func show(_ store: SkillStore, _ g: Given, _ git: GitSource) throws -> Output {
        let shelf = try store.load()
        let skill = try kept(shelf, try need(g, "skill"))
        let origin = (try? read(origin: skill, git)).flatMap { files, _ in try? SkillShelf.read(files, slug: skill.slug) }
        let standing = SkillStanding(available: store.files(skill.hash) != nil, originHash: origin?.hash,
                                     updateAvailable: origin.map { $0.hash != skill.origin.hash } ?? false, usedBy: shelf.roles(using: skill.id))
        struct Shown: Encodable { let skill: KeptSkill, standing: SkillStanding }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return Output(text: String(decoding: try encoder.encode(Shown(skill: skill, standing: standing)), as: UTF8.self), code: 0)
    }

    static func file(_ store: SkillStore, _ g: Given) throws -> Output {
        let skill = try kept(try store.load(), try need(g, "skill")), path = try need(g, "path")
        var hash = skill.hash
        if let raw = g.one("version") {
            guard let n = Int(raw), let version = skill.versions.last(where: { $0.n == n }) else { throw SkillShelf.Problem("\(skill.slug) has no version \(raw)") }
            hash = version.hash
        }
        guard hash != skill.hash || skill.files.contains(where: { $0.path == path }) else { return Output(text: "\(path) is not a file of \(skill.slug)", code: 1) }
        guard let data = store.files(hash)?[path] else { return Output(text: "\(skill.slug)'s files are not there, or are not what they were", code: 1) }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { return Output(text: "\(path) is not text: no preview", code: 1) }
        return Output(text: text, code: 0)
    }

    // MARK: adding

    struct Taken {
        var files: [String: Data]
        var origin: (source: KeptSkill.Source, locator: String?, commit: String?)
        var key: String?
        var slug: String?
        var external: SkillNeed.Source?
    }

    /// What the words say, read: nothing is written and nothing in it is run.
    static func take(_ word: String, _ git: GitSource) throws -> Taken {
        let fm = FileManager.default
        var directory: ObjCBool = false
        if word.hasPrefix("/") || word.hasPrefix("./") || word.hasPrefix("../") {
            guard fm.fileExists(atPath: word, isDirectory: &directory) else { throw SkillShelf.Problem("\(word) is not there") }
            let full = URL(fileURLWithPath: word).standardizedFileURL.path
            if !directory.boolValue, full.hasSuffix(".zip") {
                guard let data = fm.contents(atPath: full) else { throw SkillShelf.Problem("\(word) could not be read") }
                return Taken(files: try ZipArchive.read(data).files, origin: (.zip, full, nil))
            }
            // Given by its own file: the skill is the folder it is in.
            let folder = directory.boolValue ? full : (full as NSString).deletingLastPathComponent
            let source = CatalogFolder.read(folder)
            guard source.problems.isEmpty else { throw SkillShelf.Problem("refused: " + source.problems.joined(separator: " ")) }
            // At the root of something larger it takes its own support folders alone.
            let found = SkillScan.Found(folder: ".", root: ".", isRoot: !directory.boolValue || source.files.keys.contains { $0.hasPrefix("src/") || $0 == "package.json" || $0 == "Package.swift" })
            return Taken(files: found.isRoot ? SkillScan.files(found, source.files) : source.files, origin: (.folder, folder, nil))
        }
        if let carried = CatalogLookup.find(word, CarriedSkills.skills) {
            return Taken(files: CarriedSkills.contents(carried), origin: (.carried, carried.key, nil), key: carried.key, slug: carried.slug)
        }
        let source = try SkillSource.parse(word)
        guard source.source.hasPrefix("https://") else { throw SkillShelf.Problem("\(word) is no carried skill, folder, zip or address") }
        let found = try git.skill(source)
        return Taken(files: found.files, origin: (.git, found.locator, found.commit), slug: found.slug, external: .github)
    }

    static func add(_ store: SkillStore, _ g: Given, _ git: GitSource, _ now: Date) throws -> Output {
        guard let word = g.words.first else { throw Usage(text: "skill add <source>") }
        let policy = try conflict(g)
        return try keep(store, try take(word, git), slug: g.one("as"), policy, now)
    }

    static func keep(_ store: SkillStore, _ taken: Taken, slug: String?, _ policy: SkillShelf.OnConflict, _ now: Date) throws -> Output {
        let r = try SkillShelf.read(taken.files, slug: slug ?? taken.slug, source: taken.external, commit: taken.origin.commit)
        let origin = KeptSkill.Origin(source: taken.origin.source, locator: taken.origin.locator, commit: taken.origin.commit, hash: r.hash)
        let out = try store.update(keeping: [(r.hash, taken.files)]) { shelf in
            shelf.keep(r, origin: origin, key: slug == nil ? taken.key : nil, onConflict: policy, id: UUID().uuidString, at: now)
        }
        var lines = ["\(out.outcome.rawValue) \(out.skill.key)"]
        if out.outcome == .skipped { lines.append("· a skill of that slug is kept already: --conflict rename, or replace") }
        lines += out.skill.codes.map { "· look: \($0)" }
        return Output(text: lines.joined(separator: "\n"), code: 0)
    }

    /// The files of a kept skill's origin, as they are now.
    static func read(origin skill: KeptSkill, _ git: GitSource) throws -> (files: [String: Data], commit: String?) {
        switch skill.origin.source {
        case .made, .fork: throw SkillShelf.Problem("\"\(skill.slug)\" was made here: it has no origin")
        case .git:
            let found = try git.again(skill.origin.locator ?? "")
            return (found.files, found.commit)
        case .carried, .folder, .zip:
            let taken = try take(skill.origin.locator ?? "", git)
            return (taken.files, nil)
        }
    }

    static func update(_ store: SkillStore, _ g: Given, _ git: GitSource, _ now: Date) throws -> Output {
        let skill = try kept(try store.load(), try need(g, "skill"))
        let (files, commit) = try read(origin: skill, git)
        let r = try SkillShelf.read(files, slug: skill.slug, source: skill.origin.source == .git ? .github : nil, commit: commit)
        guard r.hash != skill.hash else { return Output(text: "\(skill.slug) is what its origin has", code: 0) }
        let out = try store.update(keeping: [(r.hash, files)]) { try $0.update(skill.id, r, commit: commit, at: now) }
        return Output(text: "\(out.slug) is at version \(out.versions.last?.n ?? 0)", code: 0)
    }

    /// Kept files that are gone, or are not what they were, put back from where
    /// they came: only the same bytes, never an update by another name.
    static func reset(_ store: SkillStore, _ g: Given, _ git: GitSource) throws -> Output {
        let skill = try kept(try store.load(), try need(g, "skill"))
        guard store.files(skill.hash) == nil else { return Output(text: "\(skill.slug)'s files are what they were", code: 0) }
        let (files, _) = try read(origin: skill, git)
        guard try SkillShelf.read(files, slug: skill.slug).hash == skill.hash else {
            throw SkillShelf.Problem("\(skill.slug)'s origin has another version now: lampd skill update --skill \(skill.slug)")
        }
        try store.repair(skill.hash, files)
        return Output(text: "\(skill.slug)'s files are put back; what was there is beside them", code: 0)
    }
}
