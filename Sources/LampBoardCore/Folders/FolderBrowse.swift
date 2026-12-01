import Foundation

/// One folder's folders, read only, and where projects go on that machine: what
/// the New project sheet's «Choose…» shows, for this Mac and for a machine,
/// whose `lampd folders` answers with it. It reads names; it writes nothing.
public struct FolderListing: Codable, Sendable, Equatable {
    /// The folder listed, absolute.
    public var path: String
    /// The folder it is in; nil at the root.
    public var parent: String?
    public var home: String
    /// Where projects go there: what the sheet starts from.
    public var projects: String
    /// The folders in it, by name: hidden ones left out, at most `FolderBrowse.limit`.
    public var folders: [String]
    /// There were more than were said.
    public var more: Bool
    /// Why nothing could be listed; the rest is still the machine's.
    public var problem: String?

    public init(path: String, parent: String?, home: String, projects: String, folders: [String] = [], more: Bool = false, problem: String? = nil) {
        (self.path, self.parent, self.home, self.projects, self.folders, self.more, self.problem) = (path, parent, home, projects, folders, more, problem)
    }

    /// A folder of this one, absolute.
    public func child(_ name: String) -> String { path == "/" ? "/" + name : path + "/" + name }
}

public enum FolderBrowse {

    /// At most this many names: a folder of thousands is said to have more.
    public static let limit = 400

    /// Whether a path may be listed: absolute, with no `..`, no control characters.
    public static func isListable(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.split(separator: "/").contains("..") && path.count <= 4096
            && !path.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    /// Where projects go on a machine: the folder the projects it knows have in
    /// common, when that is inside the home and not the home itself; else
    /// `~/Development` when there is one; else the home.
    public static func projectsFolder(home: String, known folders: [String], isFolder: (String) -> Bool) -> String {
        let home = trimmed(home)
        let parents = folders.map(trimmed).filter { $0.hasPrefix(home + "/") }.map { ($0 as NSString).deletingLastPathComponent }
        if let first = parents.first {
            var common = first.split(separator: "/").map(String.init)
            for parent in parents.dropFirst() {
                let parts = parent.split(separator: "/").map(String.init)
                common = Array(zip(common, parts).prefix { $0 == $1 }.map(\.0))
            }
            let joined = "/" + common.joined(separator: "/")
            if joined.hasPrefix(home + "/"), isFolder(joined) { return joined }
        }
        let development = home + "/Development"
        return isFolder(development) ? development : home
    }

    /// The listing of `path` (nil: the projects folder), from the disk of the machine it runs on.
    public static func read(_ path: String?, home: String, projects: String, fileManager: FileManager = .default) -> FolderListing {
        let target = trimmed(path ?? projects)
        let parent = target == "/" ? nil : (target as NSString).deletingLastPathComponent
        var out = FolderListing(path: target, parent: parent, home: home, projects: projects)
        guard isListable(target) else { out.problem = "\(target) is not an absolute path"; return out }
        var directory: ObjCBool = false
        guard fileManager.fileExists(atPath: target, isDirectory: &directory), directory.boolValue else {
            out.problem = "\(target) is not a folder here"
            return out
        }
        guard let names = try? fileManager.contentsOfDirectory(atPath: target) else {
            out.problem = "\(target) cannot be read"
            return out
        }
        let folders = names.filter { name in
            var isDirectory: ObjCBool = false
            return !name.hasPrefix(".") && fileManager.fileExists(atPath: target == "/" ? "/" + name : target + "/" + name, isDirectory: &isDirectory) && isDirectory.boolValue
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        out.folders = Array(folders.prefix(limit))
        out.more = folders.count > limit
        return out
    }

    /// `lampd folders` on a machine, as JSON; nil for a path that may not be asked.
    public static func script(_ path: String?) -> String? {
        if let path, !isListable(path) { return nil }
        let at = path.map { " --in " + NewSession.shellQuoted($0) } ?? ""
        return NewSession.posix("exec \"$HOME/.local/bin/lampd\" folders" + at + " 2>&1")
    }

    public static func decode(_ data: Data) -> FolderListing? { try? JSONDecoder().decode(FolderListing.self, from: data) }

    public static func encode(_ listing: FolderListing) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(listing)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    private static func trimmed(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
