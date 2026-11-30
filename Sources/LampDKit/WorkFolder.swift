import Foundation
import LampBoardCore

/// Where the files an agent puts before the person may come from: its own work's folder, or a
/// place the person allows (D401), and never the one it names. `lampd` reads with the person's own rights, and an agent may have
/// been given fewer.
public struct WorkFolder: Sendable {
    let paths: LampDPaths
    let asker: RequestAsker
    let project: String

    public init(paths: LampDPaths, asker: RequestAsker, project: String) {
        self.paths = paths
        self.asker = asker
        self.project = project
    }

    /// Why a folder is not this caller's to read, or nil.
    public func refusal(_ folder: String) -> String? {
        if asker.isPerson { return nil }
        guard let real = TargetReader.real(folder) else { return "\(folder) is not there" }
        if let home = TargetReader.real(paths.home), home == real || home.hasPrefix(real == "/" ? real : real + "/") {
            return "\(folder) is the home folder, or holds it: a file is asked about in its project's folder"
        }
        if let home = TargetReader.real(paths.home), real.hasPrefix(home + "/"), Self.isHidden(String(real.dropFirst(home.count + 1))) {
            return "\(folder) is a folder a program keeps for itself: a file is asked about in its project's folder"
        }
        // What the person allows besides (D401): the rule off, or one of their places.
        let rules = AgentRulesFile(paths: paths).load()
        if !rules.places.on { return nil }
        if rules.folders(home: paths.home).contains(where: { real == $0 || real.hasPrefix($0 + "/") }) { return nil }
        if let own = runs() {
            guard let root = TargetReader.real(own), real == root || real.hasPrefix(root + "/") else { return "\(folder) is not in this run's folder, nor in a place the person allows (lampd places list)" }
            return nil
        }
        // The project's own folder, as this machine registered it (verifier four on A-W12): a part of a
        // path that happens to be named as the project is no folder of it.
        // A project registered as the home folder, or above it, would be every file of it: none is.
        let home = TargetReader.real(paths.home)
        let roots = Self.registered(project, paths: paths).filter { root in home.map { !($0 == root || $0.hasPrefix(root == "/" ? root : root + "/")) } ?? true }
        guard !roots.isEmpty else { return "\(project) has no folder registered here: lampd projects attach -- <its folder>" }
        return roots.contains { real == $0 || real.hasPrefix($0 + "/") } ? nil : "\(folder) is not in \(project)'s folder, nor in a place the person allows (lampd places list)"
    }

    /// The folder of the task a run is of.
    private func runs() -> String? {
        guard let run = asker.scope?.run, let mark = run.lastIndex(of: "#") else { return nil }
        return TaskLedger(paths: paths).snapshot().tasks[String(run[..<mark])]?.spec.folder
    }

    /// Under the home folder, a part that starts with a point, but a project's own worktree.
    static func isHidden(_ below: String) -> Bool {
        let parts = below.split(separator: "/")
        for (at, part) in parts.enumerated() where part.hasPrefix(".") {
            if at > 0, part == ".claude", parts.indices.contains(at + 1), parts[at + 1] == "worktrees" { continue }
            return true
        }
        return false
    }

    /// A project's folders on this machine: the ones attached in its list, and its team's.
    /// The team's folder is attached to the project by its key; an attached folder only by its last
    /// name, so two of one name are nobody's (verifier four, Q7): another client's `shop` is not this `shop`.
    static func registered(_ project: String, paths: LampDPaths) -> [String] {
        if let folder = TeamsConfig.load(paths.teamsFile).projects[project]?.folder { return [folder].compactMap(TargetReader.real) }
        let named = ProjectsStore(paths: paths).list().map(\.path).filter { ProjectName.of($0) == project }
        return named.count == 1 ? named.compactMap(TargetReader.real) : []
    }

    /// A name that looks like a key, a password or a token's file.
    static func isSecret(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasPrefix(".env") || lower == ".netrc" || lower == ".npmrc" || lower == ".pypirc" || lower.hasPrefix("id_rsa") || lower.hasPrefix("id_ed25519") || lower.hasPrefix("id_ecdsa") || lower.hasPrefix("id_dsa") { return true }
        if [".pem", ".key", ".p12", ".pfx", ".jks", ".keystore", ".kdbx"].contains(where: lower.hasSuffix) { return true }
        return ["secret", "credential", "password", "passwd"].contains(where: lower.contains)
    }

    /// Why a file of a folder is not an agent's to hand over (verifier four, Q7): a hidden part of its
    /// path, or a secret's name, below the project's folder. Below a place the person allows, what is
    /// there is theirs to have said.
    public func fileRefusal(folder: String, inside: String) -> String? {
        if asker.isPerson { return nil }
        let real = TargetReader.real(folder) ?? folder
        let full = (real as NSString).appendingPathComponent(inside)
        let rules = AgentRulesFile(paths: paths).load()
        if rules.folders(home: paths.home).contains(where: { full.hasPrefix($0 + "/") }) { return nil }
        let base = ([runs()].compactMap { $0 } + Self.registered(project, paths: paths)).compactMap(TargetReader.real).first { real == $0 || real.hasPrefix($0 + "/") } ?? real
        var below = String(full.dropFirst(base.count)).split(separator: "/").map(String.init)
        // A project's own worktree is its folder.
        if below.count > 3, below[0] == ".claude", below[1] == "worktrees" { below.removeFirst(3) }
        if below.contains(where: { $0.hasPrefix(".") }) { return "\(inside) is hidden in its folder: a file an agent hands over is not one a program keeps for itself" }
        if let name = below.last, Self.isSecret(name) { return "\(inside) looks like a key or a password: no agent hands it over" }
        return nil
    }
}
