import Foundation

/// Which folders are not there, on this Mac or on another machine, asked in one go: a project the
/// Hub keeps whose folder went away (row 44, «invoices» twice), and the machine a past conversation
/// found by the search was born on (row 43).
public enum FolderCheck {

    /// The last line of an answer: a machine that said nothing was not asked, never «all there».
    public static let done = "folder-check: done"

    /// `sh` that prints each of `paths` that is not a folder, one a line, then `done`; `nil` when one
    /// cannot be put in a command (not a whole path, or a line break in it).
    public static func script(_ paths: [String]) -> String? {
        guard !paths.isEmpty, paths.allSatisfy(isAskable) else { return nil }
        return paths.map { "test -d \(NewSession.shellQuoted($0)) || printf '%s\\n' \(NewSession.shellQuoted($0))" }.joined(separator: "\n") + "\necho '\(done)'"
    }

    /// A whole path with no line break or control character: one line of the answer each.
    static func isAskable(_ path: String) -> Bool {
        path.hasPrefix("/") && path.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }

    /// Whether what came back is a whole answer.
    public static func answered(_ output: String?) -> Bool {
        output?.split(separator: "\n").contains { $0 == done } == true
    }

    /// Whether a found conversation's folder is asked about again (108): never asked, asked before the
    /// search was last opened (its project may have gone to the Trash since), or longer ago than `every`.
    public static func due(asked: Date?, opened: Date?, now: Date, every: TimeInterval) -> Bool {
        guard let asked else { return true }
        if let opened, asked < opened { return true }
        return now.timeIntervalSince(asked) >= every
    }

    /// Of what `script(paths)` printed: the paths that are not folders there.
    public static func missing(_ output: String, asked paths: [String]) -> Set<String> {
        Set(output.split(separator: "\n").map(String.init)).intersection(paths)
    }
}
