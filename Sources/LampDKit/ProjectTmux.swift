import Foundation
import LampBoardCore

/// The tmux sessions the app opened in a project's folder (New session, a director's conversation),
/// closed when the project is removed: real use, 4 December 2026 (item 58), two removed projects
/// still had theirs open, stuck on a question nobody would answer. Only a session named as the app
/// names one for that folder (`NewSession.tmuxName`), and started in it, is closed.
struct ProjectTmux {
    /// `name<TAB>start folder`, one a line; nil when tmux is not there or has no server.
    var list: () -> String?
    var kill: (String) -> Void
    /// tmux asked anything else, for the Claude Code left working in the folder (rows 74–75); nothing by default.
    var run: ([String]) -> String? = { _ in nil }

    static let live = ProjectTmux.server([])

    /// A tmux server of its own, for the checks.
    static func on(socket: String) -> ProjectTmux { server(["-S", socket]) }

    private static func server(_ socket: [String]) -> ProjectTmux {
        ProjectTmux(list: { tmux(socket + ["list-sessions", "-F", "#{session_name}\t#{session_path}"]) },
                    kill: { _ = tmux(socket + ["kill-session", "-t", "=" + $0]) },
                    run: { tmux(socket + $0) })
    }

    /// The sessions of `folder` in tmux's listing.
    static func of(_ listing: String, folder: String) -> [String] {
        let root = folder.hasSuffix("/") && folder.count > 1 ? String(folder.dropLast()) : folder
        let base = NewSession.tmuxName(for: root, taken: [])
        return listing.split(separator: "\n").compactMap { line -> String? in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[1] == root || parts[1].hasPrefix(root + "/") else { return nil }
            let name = parts[0]
            guard name == base || (name.hasPrefix(base + "-") && Int(name.dropFirst(base.count + 1)) != nil) else { return nil }
            return name
        }
    }

    /// Closes them; their names.
    func close(folder: String) -> [String] {
        guard let listing = list() else { return [] }
        let names = Self.of(listing, folder: folder)
        names.forEach(kill)
        return names
    }

    private static func tmux(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        // `-u`: with no UTF-8 locale (a service's) tmux writes a tab as «_», and no line would parse.
        process.arguments = ["tmux", "-u"] + arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}
