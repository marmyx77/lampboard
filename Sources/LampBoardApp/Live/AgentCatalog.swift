import Foundation
import LampBoardCore

/// Which agents a start may run, machine by machine (r5.3 §21): this Mac's from
/// the folders their installers use and Settings' own agents, looked up when a
/// form opens (a few `stat`s); another machine's from its `lampd agents`,
/// asked over ssh when a form names it, and kept while LampBoard runs. Until
/// a machine answers, or where it has no `lampd`, it offers Claude Code alone,
/// as before.
@MainActor
final class AgentCatalog: ObservableObject {
    static let shared = AgentCatalog()

    @Published private(set) var remote: [String: [SessionAgent]] = [:]
    private var asking: Set<String> = []

    /// The agents of `host`; `nil` is this Mac.
    func agents(on host: String?) -> [SessionAgent] {
        guard let host else { return Self.here() }
        return remote[host] ?? [.claudeCode]
    }

    /// Asks `host` once more, in the background; the form follows the answer.
    func ask(_ host: String) async {
        guard !asking.contains(host), case .success(let command) = NodeAction.agents.command() else { return }
        asking.insert(host)
        defer { asking.remove(host) }
        guard let output = await ProjectSource.ssh(host, command), let agents = AgentRoster.parse(output) else {
            return Diagnostics.log("agents: \(host) did not say which agents it has; Claude Code only")
        }
        remote[host] = agents
    }

    /// This Mac's. Under a test's home only that home's folders are looked in,
    /// so a run never depends on what the test Mac has installed.
    static func here() -> [SessionAgent] {
        let home = AppConfig.homeDirectory.path
        let folders = AppConfig.isUsingHomeOverride
            ? [home + "/.local/bin", home + "/bin"]
            : AgentRoster.folders(path: ProcessInfo.processInfo.environment["PATH"], home: home)
        return AgentRoster.offered(isInstalled: { AgentRoster.isInstalled($0, folders: folders, home: home) },
                                   commands: Preferences().agentCommands)
    }
}
