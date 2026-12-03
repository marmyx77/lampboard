import Foundation
import LampBoardCore

/// J7: a team already in a folder, brought in as it is. On a machine, its `lampd team apply
/// --folder` registers it; on this Mac, `~/.lampboard/teams.json` does. Its `.lampboard.yaml`
/// changes only with the edit the person chose, after its diff was shown, and the old
/// file is kept beside it first.
extension HubTeams {

    /// The folder's team, read before anything is written; nil without one.
    func bringInReading(_ ref: HubProjectRef) async -> (reading: TeamBringIn.Reading, files: [String: String])? {
        guard let files = await files(ref), files[TeamFormat.entry] != nil else { return nil }
        let accounts: [String: String]? = ref.host == nil ? nil : await self.accounts(ref.host!) ?? [:]
        return TeamBringIn.read(files: files, folder: ref.name, accounts: accounts).map { ($0, files) }
    }

    /// The accounts the machine's lampd knows, by name.
    func accounts(_ host: String) async -> [String: String]? {
        await ProjectSource.ssh(host, TeamBringIn.accountsScript).map(TeamBringIn.accounts)
    }

    /// An account registered on a machine, by the person's click: what lampd said.
    func registerAccount(_ host: String, name: String, folder: String) async -> (passed: Bool, text: String) {
        TeamFolder.applied(await ProjectSource.ssh(host, TeamBringIn.registerAccountScript(name: name, folder: folder)) ?? "")
    }

    /// The team registered as its files say it, or with the person's edit of its sidecar.
    /// - Parameter base: the files as they were read: one changed since is not written over.
    @discardableResult
    func bringIn(_ ref: HubProjectRef, edit: TeamBringIn.Edit?, base: [String: String]) async -> Bool {
        busy = true
        defer { busy = false }
        let kept = TeamBringIn.keptName(Date())
        let (passed, text): (Bool, String)
        if let host = ref.host {
            if let edit {
                let wire = TeamApplyWire(files: [TeamFormat.sidecar: edit.text], base: Self.sidecarBase(base))
                let input = (try? JSONEncoder().encode(wire)) ?? Data()
                (passed, text) = TeamFolder.applied(await ProjectSource.ssh(host, TeamBringIn.changeScript(folder: ref.root, kept: kept), input: input) ?? "")
            } else {
                (passed, text) = TeamFolder.applied(await ProjectSource.ssh(host, TeamBringIn.registerScript(folder: ref.root)) ?? "")
            }
        } else {
            let root = ref.root, file = Self.localTeamsFile, keep = Self.removedRoles
            (passed, text) = await Task.detached { () -> (Bool, String) in
                guard let edit else {
                    return Self.applyHere(folder: root, files: nil, removing: [], teamsFile: file, keep: keep)
                }
                if let refusal = TeamBringIn.keep(folder: root, kept: kept) { return (false, refusal) }
                return Self.applyHere(folder: root, files: [TeamFormat.sidecar: edit.text], removing: [], teamsFile: file, keep: keep,
                                      base: Self.sidecarBase(base))
            }.value
        }
        result = text
        Diagnostics.log("teams: bring in \(ref.name)\(ref.host.map { " on \($0)" } ?? ""): \(passed ? "passed" : "refused")")
        reload(ref)
        return passed
    }

    /// The sidecar as it was read; none read, none was there.
    nonisolated static func sidecarBase(_ base: [String: String]) -> [String: String] {
        base[TeamFormat.sidecar].map { [TeamFormat.sidecar: $0] } ?? [:]
    }
}
