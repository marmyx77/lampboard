import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The files of a team that are no text, or that leave it, kept whole beside the store:
/// what the history cannot say in words it can put back (T-L23, T-I02).
struct TeamKept {

    let root: String
    let folder: String
    private var fm: FileManager { .default }

    init(paths: LampDPaths, project: String, folder: String) {
        root = paths.stateDirectory + "/team-kept/" + TeamDesk.sha(Data(project.utf8)).prefix(16)
        self.folder = folder
    }

    /// Where the bytes of a file are, by what they are.
    func place(_ file: TeamDesk.File) -> String { root + "/files/" + TeamDesk.sha(Data(file.sha.utf8)) }
    /// Where a file that a save took away is.
    func place(_ seq: Int, _ path: String) -> String { root + "/taken/\(seq)/" + path }

    /// A copy of what is at the path now, if it is what it was read as. A large one only when
    /// it is asked for: it is told by its size and its time, so the copy has the same.
    func copy(_ path: String, _ file: TeamDesk.File) throws {
        let to = place(file)
        if !file.isLarge, fm.fileExists(atPath: to) { return }
        guard !file.isOdd else { throw TeamDesk.Refusal("\(path) cannot be read, so it cannot be kept") }
        try LampDPaths.makeDirectory(root + "/files")
        let part = to + ".part-\(UUID().uuidString)"
        do {
            try duplicate(folder + "/" + path, part)
            guard try TeamDesk.read(part).sha == file.sha else { throw TeamDesk.Refusal("\(path) changed while it was kept", stale: true) }
            try rename(part, over: to)
        } catch {
            try? fm.removeItem(atPath: part)
            throw error is TeamDesk.Refusal ? error : TeamDesk.Refusal("\(path) could not be kept")
        }
    }

    /// The path taken out of the team's folder, whole: a file, a link, a folder nobody reads.
    func take(_ path: String, _ file: TeamDesk.File, seq: Int) throws {
        let from = folder + "/" + path, to = place(seq, path)
        try LampDPaths.makeDirectory((to as NSString).deletingLastPathComponent)
        guard (try? fm.attributesOfItem(atPath: to)) == nil else { throw TeamDesk.Refusal("\(path) is kept already") }
        do { try rename(from, over: to); try open(to); return } catch let code as Code where code.errno == EXDEV {}
        // Another disk: copied, looked at, and only then taken away.
        guard !file.isOdd else { throw TeamDesk.Refusal("\(path) cannot be read, so it cannot be kept: take it away yourself") }
        try copy(path, file)
        try duplicate(place(file), to)
        guard try TeamDesk.read(to).sha == file.sha else { throw TeamDesk.Refusal("\(path) could not be kept") }
        guard unlink(from) == 0 else { throw Code(errno: errno) }
    }

    /// Where what a file was can be had again, or nil.
    func find(_ path: String, _ file: TeamDesk.File, takenBy seqs: [Int]) -> String? {
        for at in [place(file)] + seqs.map({ place($0, path) }) {
            guard let there = try? TeamDesk.read(at), there.sha == file.sha else { continue }
            return at
        }
        return nil
    }

    /// Put at the path what is kept there, over nothing or over what is written.
    func put(_ from: String, at path: String) throws {
        let to = folder + "/" + path, part = (to as NSString).deletingLastPathComponent + "/.lampboard-\(UUID().uuidString)"
        try fm.createDirectory(atPath: (to as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        do {
            try duplicate(from, part)
            try rename(part, over: to)
        } catch {
            try? fm.removeItem(atPath: part)
            throw error
        }
    }

    /// The folders of what was taken open to the person (u+rwx), whatever they were: their own
    /// modes kept beside, as they come back with them.
    private func open(_ at: String) throws {
        var modes: [String: Int] = [:]
        func walk(_ path: String, _ relative: String) {
            guard let attributes = try? fm.attributesOfItem(atPath: path), attributes[.type] as? FileAttributeType == .typeDirectory,
                  let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue else { return }
            if mode & 0o700 != 0o700 { modes[relative] = mode; chmod(path, mode_t(mode | 0o700)) }
            for name in (try? fm.contentsOfDirectory(atPath: path)) ?? [] { walk(path + "/" + name, relative.isEmpty ? name : relative + "/" + name) }
        }
        walk(at, "")
        guard !modes.isEmpty else { return }
        try JSONEncoder().encode(modes).write(to: URL(fileURLWithPath: at + ".modes"))
    }

    /// The folders' own modes again, deepest first, once it is back.
    private func close(_ at: String, from kept: String) {
        guard let data = fm.contents(atPath: kept + ".modes"), let modes = try? JSONDecoder().decode([String: Int].self, from: data) else { return }
        for (relative, mode) in modes.sorted(by: { $0.key.count > $1.key.count }) { chmod(relative.isEmpty ? at : at + "/" + relative, mode_t(mode)) }
        try? fm.removeItem(atPath: kept + ".modes")
    }

    /// What a save took away, back where it was; nil when it did not take it.
    func back(_ path: String, seq: Int) throws -> Bool {
        let from = place(seq, path), to = folder + "/" + path
        guard (try? fm.attributesOfItem(atPath: from)) != nil else { return false }
        guard (try? fm.attributesOfItem(atPath: to)) == nil else { throw TeamDesk.Refusal("\(path) is there again: what was taken is in \(from)") }
        try fm.createDirectory(atPath: (to as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        do { try rename(from, over: to) } catch let code as Code where code.errno == EXDEV {
            try put(from, at: path)
            try? fm.removeItem(atPath: from)
        }
        close(to, from: from)
        return true
    }

    // MARK: the disk

    struct Code: Error { let errno: Int32 }

    private func rename(_ from: String, over to: String) throws {
        if Foundation.rename(from, to) == 0 { return }
        // A folder that is closed is opened to be moved, and closed again where it is.
        let failed = errno, mode = (try? fm.attributesOfItem(atPath: from)).flatMap { $0[.type] as? FileAttributeType == .typeDirectory ? ($0[.posixPermissions] as? NSNumber)?.intValue : nil }
        guard failed == EACCES, let mode, chmod(from, 0o700) == 0 else { throw Code(errno: failed) }
        let moved = Foundation.rename(from, to) == 0, again = errno
        chmod(moved ? to : from, mode_t(mode))
        guard moved else { throw Code(errno: again) }
    }

    /// Its bytes, its mode and its time.
    private func duplicate(_ from: String, _ to: String) throws {
        let attributes = try fm.attributesOfItem(atPath: from)
        try fm.copyItem(atPath: from, toPath: to)
        if let mode = attributes[.posixPermissions] { try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: to) }
        // Its time to the last digit: a large file is told by it.
        var info = stat()
        guard lstat(from, &info) == 0 else { throw Code(errno: errno) }
        #if canImport(Darwin)
        let times = [info.st_atimespec, info.st_mtimespec]
        #else
        let times = [info.st_atim, info.st_mtim]
        #endif
        guard utimensat(AT_FDCWD, to, times, 0) == 0 else { throw Code(errno: errno) }
    }
}
