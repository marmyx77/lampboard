import Foundation
import LampBoardCore

/// The agents of the person's own folders (D262): `~/.config/lampd/agents/<type>/`,
/// an `agent.json` and the executable it names. A folder that is not right is said and
/// left out: the others are there.
public enum AgentFolders {

    static let manifestLimit = 64 * 1024

    public static func path(_ paths: LampDPaths) -> String { (paths.configFile as NSString).deletingLastPathComponent + "/agents" }

    public static func load(_ paths: LampDPaths) -> Agents {
        var out = Agents.builtIn
        let root = path(paths)
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted() where !name.hasPrefix(".") {
            let folder = root + "/" + name
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            let file = folder + "/" + AgentManifest.file
            guard let data = FileManager.default.contents(atPath: file) else {
                out.note("\(file): there is none")
                continue
            }
            guard data.count <= manifestLimit else {
                out.note("\(file): it is past \(manifestLimit) bytes")
                continue
            }
            switch AgentManifest.read(data, folder: folder) {
            case .success(let agent): out.add(agent)
            case .failure(let error): out.note(error.message)
            }
        }
        return out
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
