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
        var passed: [String: String] = [:]
        for key in ["HOME", "PATH", "LANG", AppConfig.homeOverrideVariable] {
            if let value = environment[key], !value.isEmpty { passed[key] = value }
        }
        var executor = TaskExecutor(paths: paths, launcher: SystemdRunLauncher(tool: tool), selfPath: me, settings: config.caps,
                                    windows: ExecutorWindows.reader(paths: paths, name: config.name), environment: passed)
        executor.history = { session in RegistroCollect(paths: paths).handoff(session: session).flatMap { SessionHandoff.hasHistory($0) ? $0 : nil } }
        return executor
    }
}
