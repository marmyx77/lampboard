import Foundation
import LampBoardCore

extension TaskExecutor {
    /// The executor of this machine: `systemd-run`, this binary, the caps of the
    /// configuration, the account's windows read as `lampd usage` reads them.
    /// Nil without `systemd-run`.
    public static func live(paths: LampDPaths, config: LampDConfig, environment: [String: String]) -> TaskExecutor? {
        guard let tool = SystemdRunLauncher.locate(environment: environment) else { return nil }
        let me = (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe"))
            ?? URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
        var out = TaskExecutor(paths: paths, launcher: SystemdRunLauncher(tool: tool), selfPath: me, settings: config.caps,
                               windows: ExecutorWindows.reader(paths: paths, name: config.name), environment: passed(environment))
        out.agents = AgentFolders.load(paths)
        out.origins = config.agentOrigins
        return out
    }

    /// What the executor sets on a run's unit, of the environment it runs in.
    static func passed(_ environment: [String: String]) -> [String: String] {
        ["HOME", "PATH", "LANG", AppConfig.homeOverrideVariable].reduce(into: [:]) { out, key in
            if let value = environment[key], !value.isEmpty { out[key] = value }
        }
    }
}
