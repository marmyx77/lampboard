import Foundation
import LampBoardCore

/// A skill made, changed, copied, or found in a project.
extension SkillCommand {

    /// A header and a text, whatever came: a text with no header gets the one it needs.
    static func document(_ data: Data, name: String, description: String) throws -> Data {
        guard data.count <= CatalogInventory.maxBytes, let text = String(data: data, encoding: .utf8) else { throw SkillShelf.Problem("the text is not UTF-8, or is too large") }
        if Frontmatter.parse(text).hasFrontmatter { return data }
        let head = YamlWriter.header(["name": .string(name), "description": .string(description)], first: ["name", "description"])
        return Data((head + "\n\n" + text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n").utf8)
    }

    static func new(_ store: SkillStore, _ g: Given, _ input: Data, _ now: Date) throws -> Output {
        let name = try need(g, "name").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.contains(where: \.isNewline) else { throw SkillShelf.Problem("a name is one line of words") }
        let files = ["SKILL.md": try document(input, name: name, description: g.one("description") ?? "")]
        let r = try SkillShelf.read(files, slug: g.one("as") ?? TeamFormat.slugify(name), source: .local)
        let out = try store.update(keeping: [(r.hash, files)]) { shelf -> KeptSkill in
            // Made again the same is the same; made again otherwise is refused.
            if let same = shelf.skills.first(where: { $0.slug == r.slug }) {
                if same.isManaged, same.hash == r.hash { return same }
                throw SkillShelf.Problem("a skill \"\(r.slug)\" is kept already")
            }
            return shelf.keep(r, origin: .init(source: .made, hash: r.hash), id: UUID().uuidString, at: now).skill
        }
        return Output(text: "\(out.key) version \(out.versions.last?.n ?? 0)", code: 0)
    }

    static func edit(_ store: SkillStore, _ g: Given, _ input: Data, _ now: Date) throws -> Output {
        let skill = try kept(try store.load(), try need(g, "skill")), path = g.one("path") ?? "SKILL.md"
        guard let version = Int(try need(g, "version")) else { throw Usage(text: "--version is a number") }
        guard skill.versions.contains(where: { $0.n == version }), var files = store.files(skill.hash) else {
            throw SkillShelf.Problem("\(skill.slug)'s files are not there, or are not what they were")
        }
        files[path] = path == "SKILL.md" ? try document(input, name: skill.name, description: skill.description) : input
        let r = try SkillShelf.read(files, slug: skill.slug, source: .local)
        let out = try store.update(keeping: [(r.hash, files)]) { try $0.edit(skill.id, version: version, r, at: now) }
        return Output(text: "\(out.key) version \(out.versions.last?.n ?? 0)", code: 0)
    }

    static func rename(_ store: SkillStore, _ g: Given, _ now: Date) throws -> Output {
        let skill = try kept(try store.load(), try need(g, "skill")), name = try need(g, "name")
        let to = try store.load().renaming(skill.id, name: name, slug: g.one("as"))
        guard to.changes else { return Output(text: "\(skill.key) is called that already", code: 0) }
        guard var files = store.files(skill.hash), let text = files["SKILL.md"].flatMap({ String(data: $0, encoding: .utf8) }) else {
            throw SkillShelf.Problem("\(skill.slug)'s files are not there, or are not what they were")
        }
        files["SKILL.md"] = Data(Self.named(text, to.name).utf8)
        let r = try SkillShelf.read(files, slug: to.slug, source: .local)
        let out = try store.update(keeping: [(r.hash, files)]) { shelf -> SkillShelf.Renamed in
            // Looked at again under the lock: two renames cannot take the same slug.
            let again = try shelf.renaming(skill.id, name: name, slug: g.one("as"))
            return try shelf.rename(skill.id, to: again.slug, r, at: now)
        }
        let lines = ["\(out.previousKey) is \(out.skill.key): \(out.skill.name)"] + out.roles.map { "· \($0) has it under its new name" }
        return Output(text: lines.joined(separator: "\n"), code: 0)
    }

    /// The header's `name:` line, another; the rest is the same bytes.
    static func named(_ text: String, _ name: String) -> String {
        let line = "name: " + (YamlWriter.isPlain(name) ? name : YamlWriter.quote(name))
        guard let range = text.range(of: #"(?m)^name:[^\n]*(\n[ \t]+[^\n]*)*"#, options: .regularExpression) else { return text }
        return text.replacingCharacters(in: range, with: line)
    }

    static func fork(_ store: SkillStore, _ g: Given, _ now: Date) throws -> Output {
        let skill = try kept(try store.load(), try need(g, "skill"))
        guard let files = store.files(skill.hash) else { throw SkillShelf.Problem("\(skill.slug)'s files are not there, or are not what they were") }
        let r = try SkillShelf.read(files, slug: skill.slug, source: .local)
        let out = try store.update { try $0.fork(skill.id, as: g.one("as"), r, roles: g.options["role"] ?? [], id: UUID().uuidString, at: now) }
        return Output(text: "\(out.key) is a copy of \(skill.key)", code: 0)
    }

    // MARK: a project's own

    static func scan(_ store: SkillStore, _ g: Given, _ now: Date) throws -> Output {
        guard let word = g.words.first else { throw Usage(text: "skill scan <folder>") }
        let folder = URL(fileURLWithPath: word).standardizedFileURL.path, asked = g.options["import"] ?? [], policy = try conflict(g)
        for path in asked where path.hasPrefix("/") || path.split(separator: "/").contains("..") {
            throw SkillShelf.Problem("\(path) is not a path inside the project")
        }
        let found = try found(in: folder, named: asked)
        let shelf = try store.load()
        guard !asked.isEmpty else {
            let lines = found.map { one -> String in
                let at = one.folder == "." ? folder : folder + "/" + one.folder
                if shelf.skills.contains(where: { $0.origin.locator == at }) { return "kept       \(one.folder)" }
                let slug = one.folder == "." ? "" : (one.folder as NSString).lastPathComponent
                if CarriedSkills.slugs.contains(slug) { return "carried    \(one.folder)" }
                return (shelf.skills.contains { $0.slug == slug } ? "conflict   " : "new        ") + one.folder
            }
            return Output(text: lines.isEmpty ? "no skills found" : lines.joined(separator: "\n"), code: 0)
        }
        var lines: [String] = [], failed = false
        for path in asked {
            // Only what is found there again: a name made up is not a path to read.
            guard let one = found.first(where: { $0.folder == path }) else {
                lines.append("✗ \(path): no skill of this project")
                failed = true
                continue
            }
            do {
                let at = one.folder == "." ? folder : folder + "/" + one.folder
                let source = CatalogFolder.read(at)
                let bad = source.problems.filter { p in !one.isRoot || SkillScan.rootFolders.contains { p.hasPrefix($0 + "/") } || p.hasPrefix("SKILL.md") }
                guard bad.isEmpty else { throw SkillShelf.Problem("refused: " + bad.joined(separator: " ")) }
                let files = one.isRoot ? SkillScan.files(one, source.files) : source.files
                lines.append(try keep(store, Taken(files: files, origin: (.folder, at, nil)), slug: nil, policy, now).text)
            } catch {
                lines.append("✗ \(path): \(error)")
                failed = true
            }
        }
        return Output(text: lines.joined(separator: "\n"), code: failed ? 1 : 0)
    }

    /// The `SKILL.md` files in the folders looked at, and in those named: no
    /// other folder is entered, and no link is followed.
    static func found(in folder: String, named: [String]) throws -> [SkillScan.Found] {
        let fm = FileManager.default
        func type(_ path: String) -> FileAttributeType? { (try? fm.attributesOfItem(atPath: path))?[.type] as? FileAttributeType }
        guard type(folder) == .typeDirectory else { throw SkillShelf.Problem("\(folder) is not a folder") }
        /// Every step down is a folder, never a link.
        func isPlain(_ relative: String) -> Bool {
            var at = folder
            for part in relative.split(separator: "/") {
                at += "/" + part
                guard type(at) == .typeDirectory else { return false }
            }
            return true
        }
        var paths: [String] = []
        if type(folder + "/SKILL.md") == .typeRegular { paths.append("SKILL.md") }
        let candidates = SkillScan.roots.filter(isPlain).flatMap { root in
            ((try? fm.contentsOfDirectory(atPath: folder + "/" + root)) ?? []).map { root + "/" + $0 }
        } + named
        for one in Set(candidates) where one != "." && isPlain(one) && type(folder + "/" + one + "/SKILL.md") == .typeRegular { paths.append(one + "/SKILL.md") }
        return SkillScan.find(paths, named: named)
    }
}
