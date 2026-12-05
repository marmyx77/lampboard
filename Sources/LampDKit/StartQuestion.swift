import Foundation
import LampBoardCore

/// Claude Code's question before it starts in a folder it was never told to trust: «Do you trust
/// this folder?», with the arrow on «No, exit». A conversation taken up in tmux from a card sits on
/// it, unseen, until somebody answers it there (Mac round, 04/12, row 41: «Starting content-lead…»
/// for ever). lampd does not answer it — trusting a folder is the person's word — and never writes
/// Claude Code's settings: it says, on the item's route, that the question will come, and where a
/// start sits on it now.
public enum StartQuestion {

    /// The line of the question's choice a pane shows while it waits.
    public static let choice = ProjectSessions.trustChoice

    /// Whether a pane's screen is the question.
    public static func asks(_ screen: String) -> Bool { screen.contains(choice) }

    /// The tmux sessions whose pane works in `folder`, from `tmux list-panes -a` lines of
    /// `session<TAB>pane<TAB>path`.
    public static func panes(_ listing: String, folder: String) -> [(session: String, pane: String)] {
        listing.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3, parts[2] == folder, !parts[0].isEmpty, parts[1].hasPrefix("%") else { return nil }
            return (parts[0], parts[1])
        }
    }

    /// What is known of a machine's starts, looked at once for one Inbox: Claude Code's settings
    /// read once, tmux asked once a folder, and only for a route that will meet the question.
    public final class Look: @unchecked Sendable {
        let configFile: String
        let socket: String?
        private let lock = NSLock()
        private var config: Data??
        private var seen: [String: String?] = [:]

        /// - Parameter socket: a tmux server of its own, for the checks; the person's otherwise.
        public init(configFile: String, socket: String? = nil) {
            self.configFile = configFile
            self.socket = socket
        }

        /// The route as the Inbox says it: with the question a start of it will meet, and where one waits on it.
        /// - Parameter project: the project's own folder, for a route that names none: a role lampd
        ///   wakes whose conversation's transcript is not here (05/12, row 67: said nothing of the question).
        public func annotate(_ route: ItemRoute, project: String? = nil) -> ItemRoute {
            guard route.kind == .rest || route.kind == .wake, let folder = route.folder ?? project else { return route }
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue,
                  !MoveHere.isTrusted(folder: folder, config: settings()) else { return route }
            var route = route
            route.asksTrust = true
            route.heldIn = held(folder)
            return route
        }

        private func settings() -> Data? {
            lock.lock()
            defer { lock.unlock() }
            if let config { return config }
            let read = FileManager.default.contents(atPath: configFile)
            config = .some(read)
            return read
        }

        /// The tmux session whose pane in `folder` shows the question.
        public func held(_ folder: String) -> String? {
            lock.lock()
            if let known = seen[folder] {
                lock.unlock()
                return known
            }
            lock.unlock()
            let found = look(folder)
            lock.lock()
            seen[folder] = .some(found)
            lock.unlock()
            return found
        }

        private func look(_ folder: String) -> String? {
            let server = socket.map { ["-S", $0] } ?? []
            guard let listing = tmux(server + ["list-panes", "-a", "-F", "#{session_name}\t#{pane_id}\t#{pane_current_path}"]) else { return nil }
            for pane in StartQuestion.panes(listing, folder: folder) {
                if let screen = tmux(server + ["capture-pane", "-p", "-t", pane.pane]), StartQuestion.asks(screen) { return pane.session }
            }
            return nil
        }

        /// tmux's answer, or `nil`: no tmux here, no server, or no answer within two seconds. `-u`: with
        /// no UTF-8 locale (a service's, a container's) tmux writes a tab as «_», and no line would parse.
        private func tmux(_ arguments: [String]) -> String? {
            guard let result = try? Command.run("/usr/bin/env", ["tmux", "-u"] + arguments, deadline: 2, capturingStandardError: false),
                  result.succeeded else { return nil }
            return result.output
        }
    }
}
