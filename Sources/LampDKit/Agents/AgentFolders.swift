import Foundation
import LampBoardCore

/// The agents of the person's own folders (D262): `~/.config/lampd/agents/<type>/`,
/// an `agent.json` and the executable it names. A folder that is not right is said and
/// left out: the others are there.
public enum AgentFolders {

    static let manifestLimit = 64 * 1024

    public static func path(_ paths: LampDPaths) -> String { (paths.configFile as NSString).deletingLastPathComponent + "/agents" }

    /// The machine's agents: `lampd`'s own, and the folders' the person allowed, as they were
    /// when they allowed them.
    public static func load(_ paths: LampDPaths) -> Agents {
        var out = Agents.builtIn
        let root = path(paths), grants = AgentGrants(paths: paths)
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted() where !name.hasPrefix(".") {
            let folder = root + "/" + name
            guard (try? FileManager.default.attributesOfItem(atPath: folder))?[.type] as? FileAttributeType == .typeDirectory else { continue }
            switch read(folder) {
            case .failure(let error): out.note(error.message)
            case .success(let agent):
                if let why = grants.refusal(folder: folder, type: agent.type.rawValue) { out.note(why) } else { out.add(agent) }
            }
        }
        return out
    }

    static func read(_ folder: String) -> Result<AgentDescriptor, TaskSpecError> {
        let file = folder + "/" + AgentManifest.file
        guard let data = FileManager.default.contents(atPath: file) else { return .failure(TaskSpecError(message: "\(file): there is none")) }
        guard data.count <= manifestLimit else { return .failure(TaskSpecError(message: "\(file): it is past \(manifestLimit) bytes")) }
        return AgentManifest.read(data, folder: folder)
    }
}

/// An agent of a folder's: its executable speaks the executor's contract, as a
/// command's does.
struct FolderAgent: AgentAdapter {
    let descriptor: AgentDescriptor

    func run(_ call: AgentCall) -> TaskResult {
        guard let command = descriptor.command else { return unrun(call, "\(descriptor.label) names no executable") }
        return CommandAgent.run(call, command: command)
    }
}
