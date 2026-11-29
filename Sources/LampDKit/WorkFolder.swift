import Foundation
import LampBoardCore

/// Where the files an agent puts before the person may come from: its own work's folder, and
/// never the one it names. `lampd` reads with the person's own rights, and an agent may have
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
        if let own = runs() {
            guard let root = TargetReader.real(own), real == root || real.hasPrefix(root + "/") else { return "\(folder) is not in this run's folder" }
            return nil
        }
        return Self.isIn(real, project: project, home: TargetReader.real(paths.home)) ? nil : "\(folder) is not a folder of \(project)"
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

    /// The project's folder, or one under it. What is hidden is a program's own, not a
    /// project's: a worktree apart.
    static func isIn(_ real: String, project: String, home: String?) -> Bool {
        let parts = real.components(separatedBy: "/")
        for at in parts.indices.dropFirst() where parts[at] == project {
            if parts[..<at].joined(separator: "/") + "/" + parts[at] == home { continue }
            let visible = real.replacingOccurrences(of: "/.claude/worktrees/", with: "/worktrees/")
            return !visible.components(separatedBy: "/").contains { $0.hasPrefix(".") }
        }
        return false
    }
}
