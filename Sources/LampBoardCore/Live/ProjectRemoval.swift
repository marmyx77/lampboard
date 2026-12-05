import Foundation

/// Remove on a project in the Hub, as the person decided it on 5 December 2026 (rows 74–75 of the Mac
/// round): LampBoard forgets the project. Its sessions stop, its team, items and history go, and it
/// is in no section of the column afterwards, «No sessions» included. The folder stays on disk.
///
/// Before, Remove only took the project out of the list: a session still running there brought its
/// heading straight back, with nothing to say why (prova-notte on 3.0.95).
public enum ProjectRemoval {

    /// The project's sessions the column knows: the ones of its folder on its machine.
    public static func sessions(of project: Workspace, in state: TrafficLightState) -> [SessionState] {
        state.sessions.values.filter { $0.workspace.key == project.key }.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// The names of the agents at work there now, the most recent first: the question says them.
    public static func working(of project: Workspace, in state: TrafficLightState,
                               name: (SessionState) -> String = { $0.displayName }) -> [String] {
        sessions(of: project, in: state).filter { $0.status == .working }.map(name)
    }

    /// The state without the project's sessions, each one dismissed at `moment`: what was known of
    /// them before Remove does not bring the project back; a session that speaks after it does.
    public static func forgetting(_ project: Workspace, in state: TrafficLightState, at moment: Date) -> TrafficLightState {
        sessions(of: project, in: state).reduce(state) { $0.dismissing(sessionId: $1.id, at: moment) }
    }

    /// What the Hub leaves once a project is removed.
    public struct Leave: Equatable, Sendable {
        /// The centre goes to the Inbox.
        public let toInbox: Bool
        /// The column on the right lets the project go.
        public let clearSide: Bool
        public init(toInbox: Bool, clearSide: Bool) { (self.toInbox, self.clearSide) = (toInbox, clearSide) }
    }

    /// Nothing of a removed project stays open (items 88 and 104): its page, or one of its sessions,
    /// at the centre; its team or its files in the column on the right (`side`).
    public static func leaving(_ project: Workspace, page: Workspace?, selected: Workspace?, side: Workspace?) -> Leave {
        // A project below it goes with it (item 113): a subfolder's session filed as a project of its own.
        let mine = { (open: Workspace?) in
            guard let open else { return false }
            return open.key == project.key || (open.host == project.host && open.path.hasPrefix(project.path + "/"))
        }
        return Leave(toInbox: mine(page) || mine(selected), clearSide: mine(side) || mine(page) || mine(selected))
    }
}

/// The tmux panes a removed project leaves behind on a machine (row 75): Claude Code working in its
/// folder, below it, or in the folder's copy in the Trash (a folder thrown away keeps its sessions,
/// whose working directory follows it there), and a start held on Claude Code's trust question.
/// A shell in the folder is the person's own and stays.
public enum ProjectSessions {

    /// The line of Claude Code's trust question a pane shows while a start waits on it.
    public static let trustChoice = "Yes, I trust this folder"

    /// What `tmux list-panes -a` is asked for.
    public static let listFormat = "#{session_name}\t#{pane_id}\t#{pane_current_path}\t#{pane_current_command}"

    public struct Pane: Equatable, Sendable {
        public let session: String
        public let pane: String
        public let path: String
        public let command: String

        /// Claude Code runs as `claude`.
        public var isClaude: Bool { command == "claude" }
    }

    /// The panes of a `listFormat` listing; a line that is not one is left out.
    public static func panes(_ listing: String) -> [Pane] {
        listing.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4, !parts[0].isEmpty, parts[1].hasPrefix("%"), parts[2].hasPrefix("/") else { return nil }
            return Pane(session: parts[0], pane: parts[1], path: parts[2], command: parts[3])
        }
    }

    /// Whether `path` is one of `folders` or below one: never a folder whose name only begins the same.
    public static func isWithin(_ path: String, _ folders: [String]) -> Bool {
        folders.contains { given in
            let folder = given.count > 1 && given.hasSuffix("/") ? String(given.dropLast()) : given
            return !folder.isEmpty && (path == folder || path.hasPrefix(folder + "/"))
        }
    }

    /// The Trash folders of a home: the freedesktop one (`$XDG_DATA_HOME/Trash`, by default
    /// `~/.local/share/Trash`).
    public static func trashes(home: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        var out = [home + "/.local/share/Trash"]
        if let data = environment["XDG_DATA_HOME"], data.hasPrefix("/"), !out.contains(data + "/Trash") { out.append(data + "/Trash") }
        return out
    }

    /// Where `folder` lies in those Trash folders, if it, or a folder below it, was thrown there: the copies whose
    /// `.trashinfo` names it or a path below it as their origin, whatever the copy is called (`gone.2`, entry 102).
    public static func trashedCopies(of folder: String, trashes: [String]) -> [String] {
        let fm = FileManager.default
        return trashes.flatMap { trash -> [String] in
            let info = trash + "/info"
            let names = (try? fm.contentsOfDirectory(atPath: info)) ?? []
            return names.sorted().compactMap { name -> String? in
                guard name.hasSuffix(".trashinfo"),
                      let text = fm.contents(atPath: info + "/" + name).flatMap({ String(data: $0, encoding: .utf8) }),
                      let line = text.split(separator: "\n").first(where: { $0.hasPrefix("Path=") }),
                      let origin = String(line.dropFirst("Path=".count)).removingPercentEncoding,
                      isWithin(origin, [folder]) else { return nil }
                return trash + "/files/" + String(name.dropLast(".trashinfo".count))
            }
        }
    }

    /// Stops the project's sessions through `tmux` (its arguments in, its output out, `nil` when it
    /// did not answer): a tmux session all of whose panes are the project's agents closes; in one
    /// that also holds something else only those panes do. Returns the tmux sessions touched.
    public static func stop(folders: [String], tmux: ([String]) -> String?) -> [String] {
        guard !folders.isEmpty, let listing = tmux(["list-panes", "-a", "-F", listFormat]) else { return [] }
        let all = panes(listing)
        let agents = all.filter { pane in
            guard isWithin(pane.path, folders) else { return false }
            if pane.isClaude { return true }
            return tmux(["capture-pane", "-p", "-t", pane.pane])?.contains(trustChoice) ?? false
        }
        var touched: [String] = []
        for session in Set(agents.map(\.session)).sorted() {
            let mine = Set(agents.filter { $0.session == session }.map(\.pane))
            if all.filter({ $0.session == session }).allSatisfy({ mine.contains($0.pane) }) {
                _ = tmux(["kill-session", "-t", "=" + session])
            } else {
                for pane in mine.sorted() { _ = tmux(["kill-pane", "-t", pane]) }
            }
            touched.append(session)
        }
        return touched
    }
}
