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

    /// What a role's run is given (E-E10, T-S10): each skill the shelf gives the role, on its
    /// version, as the folder of that version's files. A carried skill whose files are not kept
    /// yet is written from the text LampBoard carries, and checked by its hash; one whose files
    /// are gone, or are not what they were, is given with why, so that the run says it lacks it
    /// and goes on without. A task of no role has none.
    public func runSkills(_ record: TaskRecord) -> [RunBundle.Skill] {
        guard let team = record.team else { return [] }
        let shelf: SkillShelf
        do { shelf = try load() } catch {
            return [RunBundle.Skill(name: "shelf", folder: directory, unavailable: "could not be read, so none of the role's skills is given (\(error))")]
        }
        return shelf.given("\(team.project)/\(team.role)").map { given in
            if files(given.hash) != nil { return RunBundle.Skill(name: given.slug, folder: folder(given.hash)) }
            // theirs: server/src/services/company-skills.ts#materializeRuntimeSkillFiles at dadbc495 (the stored text when the source is gone)
            if let carried = CarriedSkills.skills.first(where: { $0.contentHash == given.hash }) {
                if (try? restore(given.hash, CarriedSkills.contents(carried))) != nil, files(given.hash) != nil {
                    return RunBundle.Skill(name: given.slug, folder: folder(given.hash))
                }
                return RunBundle.Skill(name: given.slug, folder: folder(given.hash), unavailable: "could not be written from the text LampBoard carries")
            }
            let why = FileManager.default.fileExists(atPath: folder(given.hash)) ? "is not what it was on lampd's shelf" : "has no files on lampd's shelf any more"
            return RunBundle.Skill(name: given.slug, folder: folder(given.hash), unavailable: why + (given.version.map { " (version \($0))" } ?? ""))
        }
    }

    /// A skill LampBoard carries, as a run is given it: written from its text where it is not kept yet (T-S02).
    public func carried(_ slug: String) -> RunBundle.Skill? {
        guard let carried = CarriedSkills.skills.first(where: { $0.slug == slug }) else { return nil }
        if files(carried.contentHash) == nil, (try? restore(carried.contentHash, CarriedSkills.contents(carried))) == nil || files(carried.contentHash) == nil {
            return RunBundle.Skill(name: slug, folder: folder(carried.contentHash), unavailable: "could not be written from the text LampBoard carries")
        }
        return RunBundle.Skill(name: slug, folder: folder(carried.contentHash))
    }

    /// A version's files written where they are missing, or again where they are not what they were.
    func restore(_ hash: String, _ files: [String: Data]) throws {
        if FileManager.default.fileExists(atPath: folder(hash)) { return try repair(hash, files) }
        try LampDPaths.makeDirectory(directory + "/content")
        try FileLock.with(lockFile) { try keep(files, hash: hash) }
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
