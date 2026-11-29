import Foundation
import LampBoardCore

/// `lampd team inputs`, `export`, `install` and `chat`: what a team needs, the team
/// taken elsewhere or brought in, and the conversation with its chief.
///
///   lampd team inputs --folder f             the values it needs, which are set; never a value
///   lampd team inputs --folder f --set -     {"KEY": "value"} on standard input, into the project's .env
///   lampd team export --folder f --zip out   the team as a template: no secret's value, and what goes is said
///   lampd team install <folder.zip|https://…> --folder f   a team's files into a folder with none
///   lampd team chat --project p              the one conversation with the project's chief, and what it is told
public enum TeamFolderCommand {

    public typealias Output = TeamCommand.Output

    static let verbs: [LampDArguments.Verb] = [
        .init(path: ["team", "inputs"], values: ["folder", "set"], usage: "team inputs --folder f [--set -]"),
        .init(path: ["team", "export"], values: ["folder", "zip"], usage: "team export --folder f --zip <out.zip>"),
        .init(path: ["team", "install"], values: ["folder"], words: 1...1, usage: "team install <file.zip|https://…> --folder f"),
        .init(path: ["team", "chat"], values: ["project"], usage: "team chat --project p"),
    ]

    public static func run(_ arguments: [String], paths: LampDPaths, input: () -> Data, git: GitSource = .live, now: Date = Date()) -> Output? {
        guard arguments.count > 1 else { return nil }
        let g = SkillCommand.Given(arguments)
        do {
            switch arguments[1] {
            case "inputs":
                let folder = try folder(g)
                guard let set = g.one("set") else { return try inputs(folder) }
                guard set == "-" else { throw SkillCommand.Usage(text: "--set takes only -, the standard input") }
                return try fill(folder, input())
            case "export": return try export(try folder(g), zip: try SkillCommand.need(g, "zip"), paths: paths)
            case "install": return try install(g.words.first ?? "", into: try folder(g), paths: paths, git: git, now: now)
            case "chat": return try chat(try SkillCommand.need(g, "project"), paths: paths, now: now)
            default: return nil
            }
        } catch let usage as SkillCommand.Usage {
            return Output(text: usage.text, code: 2)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    static func folder(_ g: SkillCommand.Given) throws -> String {
        let raw = try SkillCommand.need(g, "folder")
        guard raw.hasPrefix("/"), !raw.split(separator: "/").contains("..") else { throw SkillCommand.Usage(text: "\(raw) is not an absolute folder") }
        return raw.count > 1 && raw.hasSuffix("/") ? String(raw.dropLast()) : raw
    }

    static func team(_ folder: String) throws -> [String: String] {
        let (files, problems) = TeamFolder.read(folder: folder)
        guard problems.isEmpty, files[TeamFormat.entry] != nil else {
            throw SkillShelf.Problem(problems.isEmpty ? "\(folder) has no team" : problems.map(\.description).joined(separator: "\n"))
        }
        return files
    }

    // MARK: the values

    static func env(_ folder: String) throws -> String {
        let path = folder + "/.env"
        guard let type = (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType else { return "" }
        guard type == .typeRegular else { throw SkillShelf.Problem("\(path) is not a file of the project") }
        guard let text = FileManager.default.contents(atPath: path).flatMap({ String(data: $0, encoding: .utf8) }) else { throw SkillShelf.Problem("\(path) could not be read") }
        return text
    }

    static func inputs(_ folder: String) throws -> Output {
        let needs = TeamNeeds.of(try team(folder), env: try env(folder))
        let lines = needs.needs.map { n in
            "\(n.isSet ? "set    " : n.input.required ? "MISSING" : "not set") \(n.input.key)  \(n.input.kind.rawValue)\(n.input.role.map { ", \($0)" } ?? n.input.project.map { ", \($0)" } ?? "")"
        }
        return Output(text: lines.isEmpty ? "it needs no values" : lines.joined(separator: "\n"), code: needs.missing.isEmpty ? 0 : 3)
    }

    /// All of them or none, in a file git does not track, that only the account reads.
    static func fill(_ folder: String, _ input: Data) throws -> Output {
        guard let given = try? JSONDecoder().decode([String: String].self, from: input) else { throw SkillShelf.Problem("standard input is not {\"KEY\": \"value\"}") }
        let files = try team(folder), before = try env(folder)
        let (wanted, problems) = TeamNeeds.inputs(files)
        guard problems.isEmpty else { throw SkillShelf.Problem(problems.joined(separator: "\n")) }
        let values = try TeamNeeds.filling(given, inputs: wanted, env: before)
        guard !values.isEmpty else { return Output(text: "nothing to set", code: 0) }
        guard ignored(folder) else { throw SkillShelf.Problem("git would track \(folder)/.env: add .env to .gitignore first") }
        try AtomicFile.write(Data(DotEnv.setting(values, in: before).utf8), to: folder + "/.env")
        return Output(text: "set: " + values.keys.sorted().joined(separator: ", "), code: 0)
    }

    /// No repository, or one that ignores `.env` and does not have it.
    static func ignored(_ folder: String) -> Bool {
        func git(_ arguments: [String]) -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["git", "-C", folder] + arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return -1 }
            process.waitUntilExit()
            return process.terminationStatus
        }
        guard git(["rev-parse", "--git-dir"]) == 0 else { return !FileManager.default.fileExists(atPath: folder + "/.git") }
        return git(["check-ignore", "-q", "--no-index", ".env"]) == 0 && git(["ls-files", "--error-unmatch", ".env"]) != 0
    }

    // MARK: elsewhere

    static func export(_ folder: String, zip: String, paths: LampDPaths) throws -> Output {
        guard zip.hasPrefix("/"), zip.hasSuffix(".zip") else { throw SkillCommand.Usage(text: "--zip is an absolute path of a .zip") }
        guard !FileManager.default.fileExists(atPath: zip) else { throw SkillShelf.Problem("\(zip) is there already") }
        let files = try team(folder), name = (folder as NSString).lastPathComponent
        let shelf = try SkillStore(paths: paths).load()
        let cited = Set(files.filter { $0.key.hasSuffix("AGENTS.md") }.flatMap { Frontmatter.parse($0.value).fields["skills"]?.texts ?? [] })
        let kept = cited.filter { c in shelf.skills.contains { $0.slug == c } && files["skills/\(c)/SKILL.md"] == nil }.count
        let made = TeamExport.make(files, left: .init(keptSkills: kept), name: Frontmatter.parse(files[TeamFormat.entry] ?? "").fields["name"]?.text ?? name)
        var bytes = made.files.mapValues { Data($0.utf8) }, warnings = made.warnings
        // What is no text of the team's goes as it is on the disk.
        for path in files.keys where !TeamFolder.isText(path) {
            guard let data = FileManager.default.contents(atPath: folder + "/" + path) else { throw SkillShelf.Problem("\(path) could not be read") }
            bytes[path] = data
            if SecretName.isShown(in: String(decoding: data, as: UTF8.self)) { warnings.append("\(path) has what looks like a key in it, and goes as it is: look at it.") }
        }
        try AtomicFile.write(ZipArchive.write(bytes, root: name), to: zip, mode: 0o644)
        return Output(text: (["\(zip): \(bytes.count) files"] + warnings.map { "· \($0)" }).joined(separator: "\n"), code: 0)
    }

    /// A team's files checked before any is written, into a folder that has no team.
    /// It is not applied: `team apply` is the person's next word.
    static func install(_ word: String, into folder: String, paths: LampDPaths, git: GitSource, now: Date) throws -> Output {
        guard !TeamFolder.hasTeam(folder) else { throw SkillShelf.Problem("\(folder) has a team already: change it instead") }
        let bytes: [String: Data], from: String
        if word.hasSuffix(".zip"), word.hasPrefix("/") {
            guard let data = FileManager.default.contents(atPath: word) else { throw SkillShelf.Problem("\(word) could not be read") }
            (bytes, from) = (try ZipArchive.read(data).files, word)
        } else {
            let tree = try git.team(try RepositoryAddress.parse(word))
            (bytes, from) = (tree.files, "\(tree.locator) at \(tree.commit)")
        }
        let package = TeamPackageFiles.take(bytes)
        guard package.problems.isEmpty else {
            throw SkillShelf.Problem((package.problems.map { "refused: \($0)" } + ["nothing written in \(folder)"]).joined(separator: "\n"))
        }
        let files = package.files
        try TeamFolderCommand.clear(files.keys.sorted(), in: folder)
        let check = TeamFormat.check(files: files, folder: (folder as NSString).lastPathComponent, skills: SkillStore(paths: paths).known(), audited: package.skills)
        guard check.isValid, let team = check.team else { throw SkillShelf.Problem((check.problems.map { "✗ \($0)" } + ["nothing written in \(folder)"]).joined(separator: "\n")) }
        if let odd = team.roles.first(where: { $0.settings.agent == .command || $0.settings.permissions == .skip }) {
            throw SkillShelf.Problem("refused: \(odd.slug) asks to run a command, or to skip permissions: a team from outside may not\nnothing written in \(folder)")
        }
        try TeamFolder.write(files, to: folder, now: now)
        let missing = TeamNeeds.of(files, env: try env(folder)).missing
        return Output(text: (["\(team.name) from \(from), written in \(folder)"] + missing.map { "· it needs \($0): lampd team inputs" }
                             + ["· not applied: lampd team apply --folder \(folder)"]).joined(separator: "\n"), code: 0)
    }

    /// Nothing of the person's is written over, and nothing is written through a link.
    static func clear(_ paths: [String], in folder: String) throws {
        func type(_ path: String) -> FileAttributeType? { (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType }
        for path in paths {
            let parts = path.split(separator: "/").map(String.init)
            for n in 1..<parts.count where type(folder + "/" + parts[..<n].joined(separator: "/")).map({ $0 != .typeDirectory }) == true {
                throw SkillShelf.Problem("\(parts[..<n].joined(separator: "/")) there is not a folder\nnothing written in \(folder)")
            }
            if type(folder + "/" + path) != nil { throw SkillShelf.Problem("\(path) is there already\nnothing written in \(folder)") }
        }
    }

    // MARK: the chat

    static func chat(_ project: String, paths: LampDPaths, now: Date) throws -> Output {
        let teams = TeamsConfig.load(paths.teamsFile)
        guard let team = teams.projects[project] else { throw SkillShelf.Problem("\(project) has no team in teams.json") }
        guard let chief = team.director ?? team.roles?.first else { throw SkillShelf.Problem("\(project) has nobody to talk to") }
        var seed = StandingChat.Seed(organization: project)
        if let folder = team.folder, let text = FileManager.default.contents(atPath: folder + "/CLAUDE.md").flatMap({ String(data: $0, encoding: .utf8) }) {
            seed.goals = text.split(separator: "\n").filter { $0.hasPrefix("- Goal:") }.map { $0.dropFirst(7).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        let file = paths.stateDirectory + "/chats.json"
        try LampDPaths.makeDirectory(paths.stateDirectory)
        let chat = try FileLock.with(file + ".lock") { () -> StandingChat in
            let decoder = JSONDecoder(), encoder = JSONEncoder()
            decoder.dateDecodingStrategy = .iso8601
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            let had = try FileManager.default.contents(atPath: file).map { try decoder.decode([StandingChat].self, from: $0) } ?? []
            let out = StandingChat.open(had, project: project, role: chief, seed: seed, id: UUID().uuidString, at: now)
            if out.chats != had { try AtomicFile.write(try encoder.encode(out.chats), to: file) }
            return out.chat
        }
        return Output(text: "chat \(chat.id) with \(chat.role)\n\n\(chat.prompt)", code: 0)
    }
}
