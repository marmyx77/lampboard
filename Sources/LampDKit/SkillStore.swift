import Foundation
import LampBoardCore

/// The skills kept on this machine, in `lampd`'s own state: the shelf in
/// `skills/shelf.json`, every version's files in `skills/content/<hash>/`, written
/// once and never over. Nothing here is in a project's folder, where an agent
/// writes (D226); an origin is read and never written.
public struct SkillStore {
    public let directory: String
    public init(paths: LampDPaths) { directory = paths.stateDirectory + "/skills" }

    var shelfFile: String { directory + "/shelf.json" }
    var lockFile: String { directory + "/shelf.lock" }

    /// A shelf that cannot be read is said: an empty one would lose what is there.
    public func load() throws -> SkillShelf {
        guard FileManager.default.fileExists(atPath: shelfFile) else { return SkillShelf() }
        guard let data = FileManager.default.contents(atPath: shelfFile) else { throw LampDError.io("could not read \(shelfFile)") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode(SkillShelf.self, from: data) } catch { throw LampDError.invalid("\(shelfFile) is not a shelf of skills: nothing was changed") }
    }

    /// Reads, changes and writes the shelf under its lock. `files` is kept first:
    /// a shelf never names what is not there.
    public func update<T>(keeping files: [(hash: String, files: [String: Data])] = [], _ body: (inout SkillShelf) throws -> T) throws -> T {
        try LampDPaths.makeDirectory(directory)
        return try FileLock.with(lockFile) {
            var shelf = try load()
            let out = try body(&shelf)
            for one in files { try keep(one.files, hash: one.hash) }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            encoder.dateEncodingStrategy = .iso8601
            try AtomicFile.write(try encoder.encode(shelf), to: shelfFile)
            return out
        }
    }

    func folder(_ hash: String) -> String { directory + "/content/" + hash.replacingOccurrences(of: "sha256:", with: "") }

    private func keep(_ files: [String: Data], hash: String) throws {
        let final = folder(hash)
        guard !FileManager.default.fileExists(atPath: final) else { return }
        let making = directory + "/content/.making-\(getpid())-\(UInt32.random(in: 0...UInt32.max))"
        for (path, data) in files {
            let to = making + "/" + path
            try LampDPaths.makeDirectory((to as NSString).deletingLastPathComponent)
            try AtomicFile.write(data, to: to)
        }
        try FileManager.default.moveItem(atPath: making, toPath: final)
    }

    /// A version's files; nil when they are not there, or are not what they were.
    public func files(_ hash: String) -> [String: Data]? {
        let source = CatalogFolder.read(folder(hash))
        guard source.problems.isEmpty, !source.files.isEmpty else { return nil }
        let inventory = CatalogInventory.make(source.files, entry: "SKILL.md", prefix: "skill")
        return CatalogInventory.hash(inventory.files) == hash ? source.files : nil
    }

    /// A version's files written again; what was in their place is moved aside, not deleted.
    func repair(_ hash: String, _ files: [String: Data]) throws {
        try FileLock.with(lockFile) {
            let at = folder(hash)
            if FileManager.default.fileExists(atPath: at) {
                try FileManager.default.moveItem(atPath: at, toPath: at + ".was-\(Int(Date().timeIntervalSince1970))-\(UInt16.random(in: 0...UInt16.max))")
            }
            try keep(files, hash: hash)
        }
    }

    /// What a role's run is given (E-E10): each skill the shelf gives the role, on its version, as
    /// the folder of that version's files. One whose files are not here, or are not what they
    /// were, is left out and the run goes on without it; a task of no role has none.
    public func runSkills(_ record: TaskRecord) -> [RunBundle.Skill] {
        guard let team = record.team, let shelf = try? load() else { return [] }
        return shelf.given("\(team.project)/\(team.role)").compactMap { given in
            guard files(given.hash) != nil else { return nil }
            return RunBundle.Skill(name: given.slug, folder: folder(given.hash))
        }
    }

    /// The skills there are: carried and kept.
    public func known() -> Set<String> { CarriedSkills.slugs.union((try? load())?.skills.map(\.slug) ?? []) }
}

/// How a skill stands against where it came from.
public struct SkillStanding: Codable, Equatable {
    /// Its files are here and are what they were.
    public var available: Bool
    /// Its origin can be read now, and what it has there.
    public var originHash: String?
    public var updateAvailable: Bool
    public var usedBy: [String]
}
