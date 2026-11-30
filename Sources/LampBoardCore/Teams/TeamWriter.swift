import Foundation

extension TeamPackage {
    /// A team made by a sheet, not read from a folder: no skills or tasks of its own.
    init(slug: String, name: String, description: String, summary: String, manager: String, roles: [TeamRole],
         mode: RegistroRouting.Mode, director: String?, account: String, budget: Int? = nil) {
        self.init(slug: slug, name: name, description: description, summary: summary, manager: manager, roles: roles,
                  mode: mode, director: director, account: account, localSkills: [], tasks: 0, recurring: 0, budget: budget)
    }
}

/// The other way from `TeamFormat.check` (§4.7): a team written as its folder's
/// files, so that checking them gives the same team back.
public enum TeamWriter {

    /// `TEAM.md`, each role's `agents/<role>/AGENTS.md`, and `.lampboard.yaml`.
    public static func files(_ team: TeamPackage) -> [String: String] {
        var out: [String: String] = [:]
        var head = [
            "name: \(quote(team.name))",
            "description: \(quote(team.description))",
            "schema: \(TeamFormat.schema)",
            "slug: \(team.slug)",
            "manager: agents/\(team.manager)/AGENTS.md",
        ]
        let others = team.roles.map(\.slug).filter { $0 != team.manager }
        if !others.isEmpty { head += ["includes:"] + others.map { "  - agents/\($0)/AGENTS.md" } }
        out[TeamFormat.entry] = document(head, body: team.summary)
        for role in team.roles {
            var fields = ["name: \(quote(role.name))", "slug: \(role.slug)"]
            if let title = role.title { fields.append("title: \(quote(title))") }
            fields.append("reportsTo: \(role.reportsTo ?? "null")")
            if !role.skills.isEmpty { fields += ["skills:"] + role.skills.map { "  - \($0)" } }
            out["agents/\(role.slug)/AGENTS.md"] = document(fields, body: role.instructions)
        }
        out[TeamFormat.sidecar] = sidecar(team)
        return out
    }

    /// The sidecar: the mode, the director, the account, the budget, and each
    /// role's settings that differ from the defaults.
    public static func sidecar(_ team: TeamPackage) -> String {
        var lines = ["schema: \(TeamFormat.sidecarSchema)", "mode: \(team.mode.rawValue)"]
        if team.mode == .org, let director = team.director { lines.append("director: \(director)") }
        lines.append("account: \(team.account)")
        if let budget = team.budget { lines.append("budget: \(budget)") }
        if let origin = team.origin {
            lines += ["origin:", "  id: \(quote(origin.id))"] + [("key", origin.key), ("hash", origin.hash)].compactMap { name, value in value.map { "  \(name): \(quote($0))" } }
        }
        var roles: [String] = []
        for role in team.roles {
            let set = settings(role.settings)
            guard !set.isEmpty else { continue }
            roles.append("  \(role.slug):")
            roles += set.map { "    " + $0 }
        }
        if !roles.isEmpty { lines += ["roles:"] + roles }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A role's settings that differ from the defaults, one line each.
    static func settings(_ s: RoleSettings) -> [String] {
        let standard = RoleSettings()
        var set: [String] = []
        if s.agent != standard.agent { set.append("agent: \(s.agent.rawValue)") }
        if s.wake != standard.wake { set.append("wake: \(s.wake.rawValue)") }
        if let every = s.every { set.append("every: \(every)") }
        if s.runs != standard.runs { set.append("runs: \(s.runs.rawValue)") }
        // A consult role runs no tools: it says no permissions at all.
        if s.permissions != standard.permissions, s.agent != .consult { set.append("permissions: \(s.permissions.rawValue)") }
        if let tokens = s.tokens { set.append("tokens: \(tokens)") }
        if s.host != standard.host { set.append("host: \(s.host.rawValue)") }
        if s.check { set.append("check: true") }
        return set
    }

    static func document(_ fields: [String], body: String) -> String {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return "---\n" + fields.joined(separator: "\n") + "\n---\n" + (text.isEmpty ? "" : "\n" + text + "\n")
    }

    /// A one-line string as the header reads it back; a line break of any kind is one.
    static func quote(_ s: String) -> String {
        YamlWriter.quote(s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
    }
}

extension TeamFormat {
    /// A name as a slug: lowercase letters and digits, words joined by `-`.
    /// Empty when nothing of the name is a letter or a digit.
    public static func slugify(_ name: String) -> String {
        var out = ""
        var dash = false
        for scalar in name.lowercased().folding(options: .diacriticInsensitive, locale: nil).unicodeScalars {
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) {
                if dash, !out.isEmpty { out.append("-") }
                out.unicodeScalars.append(scalar)
                dash = false
            } else {
                dash = true
            }
        }
        return out
    }
}

/// A team's folder on a disk: the project's folder, whose own files the team
/// leaves alone (§4.7).
public enum TeamFolder {

    /// Where the team's files live in a project: `TEAM.md` and the sidecar at
    /// its root, and whatever sits under these three folders.
    public static let places = ["agents", "skills", "projects"]

    /// Whether a file's text is read: the rest — scripts, pictures — is the team's and stays on the disk.
    public static func isText(_ path: String) -> Bool { [".md", ".yaml", ".yml"].contains { path.hasSuffix($0) } }
    /// What a whole write left behind when it was cut short: the half of it nobody reads.
    public static func isLeftover(_ name: String) -> Bool { name.hasPrefix(".dat.nosync") || name.hasPrefix(".lampboard-") }

    /// Whether the folder has a team.
    public static func hasTeam(_ folder: String) -> Bool {
        FileManager.default.fileExists(atPath: folder + "/" + TeamFormat.entry)
    }

    /// The team's files, as `TeamFormat.check` wants them, and what the disk
    /// itself refuses: a link, a file too large, text that is not UTF-8. The
    /// rest of the project — its code, its README, a `CLAUDE.md` or an
    /// `AGENTS.md` of its own, the skills of `.claude/` — is not read: it is
    /// not the team's.
    public static func read(folder: String) -> (files: [String: String], problems: [TeamProblem]) {
        var files: [String: String] = [:]
        var problems: [TeamProblem] = []
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: folder, isDirectory: &isDirectory), isDirectory.boolValue else {
            return ([:], [TeamProblem(folder, "is not a folder")])
        }
        func take(_ path: String, _ attributes: [FileAttributeKey: Any]) {
            let full = folder + "/" + path
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            let name = (path as NSString).lastPathComponent
            if size > TeamFormat.maxFileBytes {
                problems.append(TeamProblem(path, "is larger than \(TeamFormat.maxFileBytes) bytes"))
            } else if isText(name) {
                if let data = fm.contents(atPath: full), let text = String(data: data, encoding: .utf8) {
                    files[path] = text
                } else {
                    problems.append(TeamProblem(path, "is not UTF-8 text"))
                }
            } else {
                // Assets and scripts belong to the team, but nothing here reads them.
                files[path] = ""
            }
        }
        func walk(_ relative: String) {
            guard let names = try? fm.contentsOfDirectory(atPath: folder + "/" + relative) else {
                problems.append(TeamProblem(relative, "could not be read"))
                return
            }
            for name in names.sorted() where name != ".git" && name != ".DS_Store" && !TeamFolder.isLeftover(name) {
                let path = relative + "/" + name
                guard let attributes = try? fm.attributesOfItem(atPath: folder + "/" + path),
                      let type = attributes[.type] as? FileAttributeType else { continue }
                if type == .typeSymbolicLink {
                    problems.append(TeamProblem(path, "is a link: copy the file into the team folder"))
                } else if type == .typeDirectory {
                    walk(path)
                } else if type == .typeRegular {
                    take(path, attributes)
                }
            }
        }
        for name in [TeamFormat.entry, TeamFormat.sidecar] {
            let full = folder + "/" + name
            guard let attributes = try? fm.attributesOfItem(atPath: full), let type = attributes[.type] as? FileAttributeType else { continue }
            if type == .typeSymbolicLink {
                problems.append(TeamProblem(name, "is a link: copy the file into the team folder"))
            } else if type == .typeRegular {
                take(name, attributes)
            }
        }
        for place in places {
            var directory: ObjCBool = false
            let full = folder + "/" + place
            if let type = (try? fm.attributesOfItem(atPath: full))?[.type] as? FileAttributeType, type == .typeSymbolicLink {
                problems.append(TeamProblem(place, "is a link: copy the folder into the team folder"))
            } else if fm.fileExists(atPath: full, isDirectory: &directory), directory.boolValue {
                walk(place)
            }
        }
        return (files, problems)
    }

    /// The folder checked: its files, then the format.
    public static func check(folder: String, skills: Set<String>? = nil) -> TeamCheck {
        let trimmed = folder.count > 1 && folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        let (files, disk) = read(folder: trimmed)
        let result = TeamFormat.check(files: files, folder: (trimmed as NSString).lastPathComponent, skills: skills, audited: skillBytes(folder: trimmed))
        guard disk.isEmpty else { return TeamCheck(team: nil, problems: disk + result.problems, notes: result.notes) }
        return result
    }

    /// The bytes of the team's own skills, for the audit (`SkillAudit.team`): what
    /// is too large or is a link is refused by `read` already.
    public static func skillBytes(folder: String) -> [String: Data] {
        let fm = FileManager.default
        var out: [String: Data] = [:]
        func walk(_ relative: String) {
            for name in (try? fm.contentsOfDirectory(atPath: folder + "/" + relative)) ?? [] where name != ".git" && name != ".DS_Store" {
                let path = relative + "/" + name
                guard let attributes = try? fm.attributesOfItem(atPath: folder + "/" + path), let type = attributes[.type] as? FileAttributeType else { continue }
                if type == .typeDirectory { walk(path) }
                guard type == .typeRegular, ((attributes[.size] as? NSNumber)?.intValue ?? 0) <= TeamFormat.maxFileBytes else { continue }
                out[path] = fm.contents(atPath: folder + "/" + path)
            }
        }
        if (try? fm.attributesOfItem(atPath: folder + "/skills"))?[.type] as? FileAttributeType == .typeDirectory { walk("skills") }
        return out
    }

    /// Writes files that are not there, all of them or none: one that is there, or
    /// a link, stops it, and what this call made is taken away again.
    public static func writeNew(_ files: [String: String], to folder: String) throws {
        let fm = FileManager.default
        var made: [String] = []
        do {
            for path in files.keys.sorted() {
                guard PlainPath.read(path) == path else { throw TeamWriteError.outside(path) }
                let full = folder + "/" + path
                // A folder on its way that is a link would take the file elsewhere.
                let parts = path.split(separator: "/").dropLast()
                for n in parts.indices {
                    var info = stat()
                    let step = folder + "/" + parts[...n].joined(separator: "/")
                    if lstat(step, &info) == 0, info.st_mode & S_IFMT != S_IFDIR { throw TeamWriteError.outside(path) }
                }
                try fm.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                let fd = open(full, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
                guard fd >= 0 else { throw TeamWriteError.there(path) }
                made.append(full)
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                try handle.write(contentsOf: Data(files[path]!.utf8))
                try handle.synchronize()
            }
        } catch {
            for full in made { unlink(full) }
            throw error
        }
    }

    /// Writes a team's files into `folder`, made when missing; each file whole,
    /// or not at all, and only one whose bytes change, with the mode it had. The folders of roles in `removing` are moved into
    /// `keep` (never deleted), under a name of their own.
    public static func write(_ files: [String: String], to folder: String, removing: [String] = [], keep: String? = nil,
                             now: Date = Date()) throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for path in files.keys.sorted() {
            guard !path.hasPrefix("/"), !path.split(separator: "/").contains(".."), !path.isEmpty else {
                throw TeamWriteError.outside(path)
            }
            let url = URL(fileURLWithPath: folder).appendingPathComponent(path)
            let bytes = Data(files[path]!.utf8), there = fm.contents(atPath: url.path)
            // What the team's reading holds empty — a script, a picture — is on the disk with
            // its own bytes: never written over with nothing, whoever sends it (D223).
            if bytes.isEmpty, !isText(path), there != nil { continue }
            if there == bytes { continue }
            let mode = (try? fm.attributesOfItem(atPath: url.path))?[.posixPermissions]
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url, options: .atomic)
            if let mode { try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path) }
        }
        guard !removing.isEmpty else { return }
        let stamp = Int(now.timeIntervalSince1970)
        let base = keep ?? folder + "/.lampboard-removed"
        for role in removing where TeamFormat.isSlug(role) {
            let from = folder + "/agents/" + role
            guard fm.fileExists(atPath: from) else { continue }
            try fm.createDirectory(atPath: base, withIntermediateDirectories: true)
            try fm.moveItem(atPath: from, toPath: base + "/\((folder as NSString).lastPathComponent)-\(role)-\(stamp)")
        }
    }
}

public enum TeamWriteError: Error, Equatable, CustomStringConvertible {
    case outside(String), there(String)
    public var description: String {
        switch self {
        case .outside(let path): return "\(path) is not a path inside the team folder"
        case .there(let path): return "\(path) is there already or could not be made\nnothing written"
        }
    }
}
