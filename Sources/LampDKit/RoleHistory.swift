import Foundation
import LampBoardCore

/// The changes of a project's roles, kept beside the state (T-L23, T-I02): each
/// look that finds a role not as it was last kept keeps it, with who wrote it when
/// this engine did. What changed with nobody saying so is said to be from outside.
public struct RoleHistory {
    let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    static let most = 100

    private func file(_ project: String, _ role: String) -> String { paths.stateDirectory + "/role-history/\(project)/\(role).json" }

    public func read(_ project: String, _ role: String) -> CrewHistory {
        guard let data = FileManager.default.contents(atPath: file(project, role)),
              let found = try? V1Codec.decoder().decode([CrewRevision].self, from: data) else { return CrewHistory([]) }
        return CrewHistory(found)
    }

    /// The team's roles as they are now, kept where they differ from what was kept last.
    /// - Parameter by: `you` just after a verb of theirs wrote them; nil for a look.
    /// - Parameter only: the roles a verb changed; the others' difference is nobody's.
    public func look(_ project: String, folder: String, by: String? = nil, only: Set<String>? = nil, now: Date) {
        let found = RoleSnapshot.all(TeamFolder.read(folder: folder).files, folder: (folder as NSString).lastPathComponent)
        guard !found.isEmpty, TeamAction.isName(project) else { return }
        try? FileLock.with(paths.stateDirectory + "/role-history.lock") {
            try LampDPaths.makeDirectory(paths.stateDirectory + "/role-history/\(project)")
            for (role, snapshot) in found where TeamAction.isName(role) {
                var known = read(project, role).revisions
                guard known.first?.after != snapshot else { continue }
                let mine = by != nil && only?.contains(role) != false
                let revision = CrewRevision(id: UUID().uuidString.lowercased(), at: now, by: mine ? by! : CrewRevision.outside, after: snapshot, before: known.first?.after)
                known.insert(revision, at: 0)
                try AtomicFile.write(try V1Codec.encoder().encode(Array(known.prefix(Self.most))), to: file(project, role))
            }
        }
    }

    /// The last change, from outside, is kept by the person's word.
    public func keep(_ project: String, _ role: String) throws {
        try FileLock.with(paths.stateDirectory + "/role-history.lock") {
            var known = read(project, role).revisions
            guard !known.isEmpty else { return }
            known[0].kept = true
            try AtomicFile.write(try V1Codec.encoder().encode(known), to: file(project, role))
        }
    }
}
