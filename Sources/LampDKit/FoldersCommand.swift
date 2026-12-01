import Foundation
import LampBoardCore

/// `lampd folders [--in <folder>]`: one folder's folders, and where projects go on
/// this machine, as JSON (the New project sheet's «Choose…» on a machine). Read
/// only: it lists names and writes nothing. The person's: an agent has no need of
/// the machine's tree beyond its own folder.
public enum FoldersCommand {

    public static let usage = "folders [--in <absolute folder>]   (read only: its folders, and where projects go here)"

    /// Where projects go here: the folders of the projects lampd knows, attached or of a team.
    public static func projectsFolder(paths: LampDPaths) -> String {
        let attached = ProjectsStore(paths: paths).list().map(\.path)
        let teams = TeamsConfig.load(paths.teamsFile).projects.values.compactMap(\.folder)
        return FolderBrowse.projectsFolder(home: paths.home, known: attached + teams) { path in
            var directory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
        }
    }

    public static func run(_ arguments: [String], paths: LampDPaths, caller: Caller) -> TeamCommand.Output {
        if case .agent(let how) = caller { return .init(text: "the machine's folders are the person's to look through (\(how))", code: 1) }
        let at = arguments.firstIndex(of: "--in").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        let listing = FolderBrowse.read(at, home: paths.home, projects: projectsFolder(paths: paths))
        return .init(text: FolderBrowse.encode(listing), code: listing.problem == nil ? 0 : 3)
    }
}
