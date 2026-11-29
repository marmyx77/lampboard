import Foundation
import LampBoardCore

/// `lampd catalog` and `lampd skill audit`: a folder of teams and skills read and
/// judged. It reads only, but for `--write`, which writes the folder's own
/// `catalog.json`.
///
///   lampd catalog check <folder> [--write]     every problem at once; `catalog.json` stale or not
///   lampd catalog list <folder> [--search w] [--category c] [--tag t] [--kind k] [--json]
///   lampd catalog show <folder> --ref <id|key|slug>
///   lampd catalog file <folder> --ref <id|key|slug> --path <file>
///   lampd skill audit <folder>                 a skill's files: exit 1 on a hard stop
public enum CatalogCommand {

    public typealias Output = TeamCommand.Output
    static let kept = "catalog.json"

    static let verbs: [LampDArguments.Verb] = [
        .init(path: ["catalog", "check"], flags: ["write"], words: 1...1, usage: "catalog check <folder> [--write]"),
        .init(path: ["catalog", "list"], values: ["search", "category", "tag", "kind"], flags: ["json"], words: 1...1, freeText: true,
              usage: "catalog list <folder> [--search words] [--kind bundled|optional] [--category c] [--tag t] [--json]"),
        .init(path: ["catalog", "show"], values: ["ref"], words: 1...1, usage: "catalog show <folder> --ref <id|key|slug>"),
        .init(path: ["catalog", "file"], values: ["ref", "path"], words: 1...1, usage: "catalog file <folder> --ref <id|key|slug> --path <file>"),
        .init(path: ["skill", "audit"], words: 1...1, usage: "skill audit <folder>"),
    ]

    /// The verb's arguments, already checked by `LampDArguments`.
    public static func run(_ arguments: [String]) -> Output {
        let rest = Array(arguments.dropFirst(2))
        func option(_ name: String) -> String? { rest.firstIndex(of: "--" + name).flatMap { $0 + 1 < rest.count ? rest[$0 + 1] : nil } }
        var folder = ""
        var skip = false
        for word in rest {
            if skip { skip = false; continue }
            if word.hasPrefix("--") { skip = !["--write", "--json"].contains(word) } else { folder = word }
        }
        if folder.count > 1, folder.hasSuffix("/") { folder.removeLast() }
        switch arguments.prefix(2).joined(separator: " ") {
        case "skill audit": return audit(folder)
        case "catalog check": return check(folder, write: rest.contains("--write"))
        case "catalog list":
            if let kind = option("kind"), CatalogKind(rawValue: kind) == nil { return Output(text: "--kind is bundled or optional", code: 2) }
            return list(folder, search: option("search"), kind: option("kind").flatMap(CatalogKind.init(rawValue:)), category: option("category"),
                        tag: option("tag"), json: rest.contains("--json"))
        case "catalog show", "catalog file":
            guard let ref = option("ref") else { return Output(text: "--ref is needed", code: 2) }
            if arguments[1] == "show" { return show(folder, ref: ref) }
            guard let path = option("path") else { return Output(text: "--path is needed", code: 2) }
            return file(folder, ref: ref, path: path)
        default: return Output(text: "no such verb", code: 2)
        }
    }

    static func built(_ folder: String) -> (manifest: CatalogManifest, problems: [String], source: CatalogSource) {
        let source = CatalogFolder.read(folder, under: "catalog")
        let made = CatalogBuilder.build(source)
        return (made.manifest, made.problems, source)
    }

    static func check(_ folder: String, write: Bool) -> Output {
        let (manifest, problems, _) = built(folder)
        var lines = problems.map { "✗ \($0)" }
        let at = folder + "/" + kept
        if write, problems.isEmpty {
            do { try AtomicFile.write(try manifest.encoded(), to: at, mode: 0o644) } catch { return Output(text: "✗ \(error)", code: 1) }
        }
        if let stale = manifest.staleness(of: FileManager.default.contents(atPath: at)) {
            lines.append("✗ \(stale) lampd catalog check \(folder) --write")
        }
        guard lines.isEmpty else { return Output(text: lines.joined(separator: "\n"), code: 1) }
        return Output(text: "✓ \(manifest.teams.count) teams, \(manifest.skills.count) skills", code: 0)
    }

    static func list(_ folder: String, search: String?, kind: CatalogKind?, category: String?, tag: String?, json: Bool) -> Output {
        var (manifest, _, _) = built(folder)
        manifest.teams = CatalogLookup.search(manifest.teams, search, kind: kind, category: category, tag: tag)
        manifest.skills = CatalogLookup.search(manifest.skills, search, kind: kind, category: category, tag: tag)
        if json { return encoded(manifest) }
        let lines = manifest.teams.map { "team   \($0.key)  \($0.name): \($0.counts.agents) roles, \($0.trust.rawValue)" }
            + manifest.skills.map { "skill  \($0.key)  \($0.name): \($0.trust.rawValue)" }
        return Output(text: lines.isEmpty ? "nothing found" : lines.joined(separator: "\n"), code: 0)
    }

    enum One { case team(CatalogTeam), skill(CatalogSkill), refused(String) }

    /// A slug a team and a skill both have is ambiguous too.
    static func one(_ ref: String, _ manifest: CatalogManifest) -> One {
        switch (CatalogLookup.look(ref, manifest.teams), CatalogLookup.look(ref, manifest.skills)) {
        case (.one(let team), .none): return .team(team)
        case (.none, .one(let skill)): return .skill(skill)
        case (.none, .none): return .refused("\(ref) is not in the catalog")
        case (let teams, let skills):
            func keys<T: CatalogListed>(_ f: CatalogLookup.Found<T>) -> [String] {
                switch f {
                case .one(let x): return [x.place.key]
                case .ambiguous(let k): return k
                case .none: return []
                }
            }
            return .refused("\(ref) is more than one, say which: " + (keys(teams) + keys(skills)).joined(separator: ", "))
        }
    }

    static func show(_ folder: String, ref: String) -> Output {
        switch one(ref, built(folder).manifest) {
        case .team(let team): return encoded(team)
        case .skill(let skill): return encoded(skill)
        case .refused(let why): return Output(text: why, code: 1)
        }
    }

    static func file(_ folder: String, ref: String, path: String) -> Output {
        let (manifest, _, source) = built(folder)
        let place: CatalogPlace, files: [CatalogFile]
        switch one(ref, manifest) {
        case .team(let team): (place, files) = (team.place, team.files)
        case .skill(let skill): (place, files) = (skill.place, skill.files)
        case .refused(let why): return Output(text: why, code: 1)
        }
        // Only what the inventory lists: a path made of dots is in none.
        guard let entry = files.first(where: { $0.path == path }), let data = source.files[place.path + "/" + path] else {
            return Output(text: "\(path) is not a file of \(place.key)", code: 1)
        }
        guard entry.kind != .asset, !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            return Output(text: "\(path) is not text: no preview", code: 1)
        }
        return Output(text: text, code: 0)
    }

    static func audit(_ folder: String) -> Output {
        let source = CatalogFolder.read(folder)
        let audit = SkillAudit.run(source.files)
        let refused = SkillAudit.refusal(slug: (folder as NSString).lastPathComponent, files: source.files)
        let lines = (source.problems + [refused].compactMap { $0 }).map { "✗ \($0)" }
            + audit.findings.map { "\($0.severity == .error ? "✗" : "·") \($0.path.map { $0 + ": " } ?? "")\($0.message) (\($0.code))" }
        let failed = !source.problems.isEmpty || refused != nil || audit.verdict == .fail
        return Output(text: ([failed ? "refused" : audit.verdict == .pass ? "nothing found" : "may be used, look first"] + lines).joined(separator: "\n"),
                      code: failed ? 1 : 0)
    }

    private static func encoded<T: Encodable>(_ value: T) -> Output {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return Output(text: "{}", code: 1) }
        return Output(text: String(decoding: data, as: UTF8.self), code: 0)
    }
}
