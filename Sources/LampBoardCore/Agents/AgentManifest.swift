// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/adapters/plugin-loader.ts at dadbc495 (a package's own manifest, its
// entry point kept inside its folder). MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a folder and an executable that speaks the executor's contract, no
// code loaded into `lampd`. See Ported/PAPERCLIP.md.
import Foundation

// theirs: server/src/adapters/plugin-loader.ts#loadExternalAdapterPackage at dadbc495
/// An agent of the person's own, in a folder: `agents/<type>/agent.json` beside
/// `lampd`'s configuration, and the executable it names. It is run as the `command`
/// agent is: the spec on standard input, the contract's answer on standard output.
public struct AgentManifest: Decodable, Equatable, Sendable {
    public static let file = "agent.json"
    /// The contract it speaks; another number is another contract.
    public static let contract = 1

    public var type: String
    public var label: String
    public var contract: Int
    /// The executable, relative to the folder.
    public var command: String
    public var capabilities: [AgentDescriptor.Capability]?
    public var settings: [AgentSetting]?
    public var models: [String]?
    public var efforts: [String]?
    public var session: AgentDescriptor.Session?
    public var sessionManagement: AgentDescriptor.SessionManagement?

    /// The agent a folder holds, or why it holds none.
    /// - Parameter folder: absolute; its name is the agent's type.
    public static func read(_ data: Data, folder: String) -> Result<AgentDescriptor, TaskSpecError> {
        func no(_ why: String) -> Result<AgentDescriptor, TaskSpecError> { .failure(TaskSpecError(message: "\(folder)/\(file): \(why)")) }
        let manifest: AgentManifest
        do { manifest = try JSONDecoder().decode(AgentManifest.self, from: data) } catch { return no(TaskContract.describe(error)) }
        guard manifest.contract == contract else { return no("it speaks contract \(manifest.contract), this lampd \(contract)") }
        guard TaskAdapter.isName(manifest.type) else { return no("«\(manifest.type)» is no agent's name") }
        guard manifest.type == (folder as NSString).lastPathComponent else { return no("its type is not its folder's name") }
        let label = manifest.label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(label.count), !label.contains(where: \.isNewline) else { return no("label is 1 to 40 characters on a line") }
        // In a list it must not read as one of the others.
        let taken = AgentChoice.allCases.filter { $0 != .command && $0.rawValue != manifest.type }.map { $0.label.lowercased() }
        guard !taken.contains(where: label.lowercased().contains) else { return no("«\(label)» is another agent's name") }
        guard let path = inside(manifest.command, of: folder) else { return no("command is a file inside its folder") }
        let given = (manifest.settings ?? []).map(\.name)
        guard Set(given).count == given.count else { return no("a setting is there twice") }
        let session = manifest.session ?? .none
        let capabilities = manifest.capabilities ?? []
        guard capabilities.contains(.resume) == (session != .none) else { return no("resume and a session's shape go together") }
        return .success(AgentDescriptor(TaskAdapter(rawValue: manifest.type), label, capabilities: capabilities, settings: manifest.settings ?? [],
                                        models: manifest.models ?? [], efforts: manifest.efforts ?? [], session: session,
                                        sessionManagement: manifest.sessionManagement, folder: folder, command: path))
    }

    /// A file of the folder, or nil: nothing absolute, nothing that climbs out of it.
    static func inside(_ relative: String, of folder: String) -> String? {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !relative.isEmpty, !relative.hasPrefix("/"), !parts.contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }) else { return nil }
        return folder + "/" + relative
    }
}
