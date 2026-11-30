import Foundation

/// Where an agent may ask for a run (E-C1, D370): a registered project's folder or one under it,
/// never the home or anything above it, never the person's or `lampd`'s own places. The folder is
/// the sandbox's writable root of a Codex run and the working folder of any other: chosen by an
/// agent, it was the road out of the sandbox (verify2, V/cw.sh: `~/.config/lampd`, `~/.ssh`, `/etc`).
///
/// Pure: every path is given resolved, links followed, by the caller.
public enum RunFolderRule {

    /// The person's own places under their home, closed to an agent's run wherever a project is.
    public static let personal = [".config", ".ssh", ".claude", ".local", ".codex", ".gnupg", ".aws", ".kube", ".docker", ".cache", ".bashrc", ".profile"]
    /// The machine's own, closed to an agent's run.
    public static let machine = ["/etc", "/tmp", "/var/tmp", "/dev", "/proc", "/sys", "/run", "/boot", "/usr", "/bin", "/sbin", "/lib", "/var"]

    /// Why an agent may not run in `folder`, or nil.
    /// - Parameters:
    ///   - projects: the folders of the projects the person registered, resolved.
    ///   - closed: places closed whatever the projects say, resolved; one that holds the home is
    ///     the home's own place and is left to the rules of the home.
    public static func refusal(folder: String, projects: [String], home: String, closed: [String]) -> String? {
        let folder = clean(folder), home = clean(home)
        if let why = protectedRefusal(folder: folder, home: home, closed: closed) { return why + ": a run of an agent's is in a project's folder" }
        let roots = projects.map(clean).filter { $0 != "/" && !isWithin(home, $0) }
        guard roots.contains(where: { isWithin(folder, $0) }) else {
            return "\(folder) is no registered project's folder, nor under one: a run of an agent's is in a project's folder (lampd projects attach, by the person)"
        }
        return nil
    }

    /// Why no run, anybody's, works in `folder` (E-C1, D370): a repository's `.git`, the home or
    /// above it, or in or around a closed place. For every launch of every task (lane D's
    /// FolderGuard asks it as `protected_folder`), the folder given resolved, links followed.
    public static func protectedRefusal(folder: String, home: String, closed: [String]) -> String? {
        let folder = clean(folder), home = clean(home)
        // Git runs what its hooks say: a repository's own folder is no place to work in.
        if folder.split(separator: "/").contains(".git") { return "\(folder) is in a repository's .git, where its hooks live" }
        if folder == "/" || isWithin(home, folder) { return "\(folder) is the home, or above it" }
        for place in closed.map(clean) where !isWithin(home, place) && (isWithin(folder, place) || isWithin(place, folder)) {
            return "\(folder) is \(place == folder ? "" : "in or around ")\(place), which is no project's"
        }
        return nil
    }

    /// The places of a home closed to an agent's run.
    public static func closed(home: String) -> [String] {
        personal.map { clean(home) + "/" + $0 } + machine
    }

    /// `path` is `root` or below it.
    static func isWithin(_ path: String, _ root: String) -> Bool {
        root == "/" || path == root || path.hasPrefix(root + "/")
    }

    static func clean(_ path: String) -> String {
        let standard = (path as NSString).standardizingPath
        return standard.count > 1 && standard.hasSuffix("/") ? String(standard.dropLast()) : standard
    }
}
