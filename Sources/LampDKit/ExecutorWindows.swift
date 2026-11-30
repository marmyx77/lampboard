import Foundation
import LampBoardCore

/// The account's windows, read for the executor: the cached reading when it
/// is fresh, else one ask (`LampDUsage`); unknown when it cannot be read. Each
/// account is read with its own sign-in and kept in a file of its own (D261); a
/// command's provider has none.
public enum ExecutorWindows {

    public static let fresh: TimeInterval = 10 * 60

    public static func reader(paths: LampDPaths, name: String) -> (TaskSpec) -> ExecutorCaps.Windows {
        { spec in
            if spec.adapter == .codex { return codex(spec, paths: paths, environment: ProcessInfo.processInfo.environment) }
            guard spec.adapter == .claude else { return .none }
            return read(paths: paths, name: name, account: TaskExecutor.accountKey(spec), configDir: spec.configDir)
        }
    }

    /// An account's file: the default's has the name it always had.
    static func file(_ paths: LampDPaths, account: String) -> String {
        account == "claude:default" ? paths.stateDirectory + "/executor-windows.json"
            : paths.stateDirectory + "/executor-windows-\(TaskExecutor.slug(account))-\(CostAccounts.mark(account)).json"
    }

    /// Only the account's own sign-in: another's figures, hosted on the machine,
    /// are not this one's.
    static func read(paths: LampDPaths, name: String, account: String, configDir: String?, now: Date = Date()) -> ExecutorCaps.Windows {
        let file = file(paths, account: account)
        // A clock that went back makes no old reading fresh.
        if let kept = load(file), abs(now.timeIntervalSince(kept.at)) < fresh { return kept.windows }
        let reading = LampDUsage.read(paths: paths, name: name, at: now, configDir: configDir)
        guard let own = reading.own else { return .unknown }
        let windows = ExecutorCaps.Windows.from(own.limits)
        save(windows, at: reading.at, to: file)
        return windows
    }

    /// Codex's, of the account a run of it would use: the figures kept, else asked of
    /// its app-server, which starts no turn (E-C8). Kept a file an account.
    static func codex(_ spec: TaskSpec, paths: LampDPaths, environment: [String: String], now: Date = Date()) -> ExecutorCaps.Windows {
        var given = RunEnvironment.child(of: environment, over: spec.configDir.map { ["CODEX_HOME": $0] } ?? [:], mark: "")
        given[RunEnvironment.mark] = nil
        // A key of the person's own has no window.
        if RunBilling.codex(given).kind == .api { return .none }
        let account = spec.configDir ?? given["CODEX_HOME"] ?? ""
        let file = paths.stateDirectory + "/executor-windows-codex-\(RunToken.fingerprint(account)).json"
        if let kept = load(file), now.timeIntervalSince(kept.at) < fresh { return kept.windows }
        guard let codex = TaskRunner.locate("codex", environment: given), let quota = try? CodexQuotaProbe(codex: codex, environment: given).read() else { return .unknown }
        try? LampDPaths.makeDirectory(paths.stateDirectory)
        save(quota.caps, at: now, to: file)
        return quota.caps
    }

    static func encode(_ w: ExecutorCaps.Window?) -> Any {
        guard let w else { return NSNull() }
        return ["percent": w.percent, "resetsAt": w.resetsAt.map { ISO8601DateFormatter().string(from: $0) } ?? NSNull()] as [String: Any]
    }

    static func decode(_ any: Any?) -> ExecutorCaps.Window? {
        guard let object = any as? [String: Any], let percent = (object["percent"] as? NSNumber)?.intValue else { return nil }
        return ExecutorCaps.Window(percent: percent, resetsAt: (object["resetsAt"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) })
    }

    static func save(_ windows: ExecutorCaps.Windows, at: Date, to path: String) {
        guard case .read(let session, let week) = windows else { return }
        let object: [String: Any] = ["at": ISO8601DateFormatter().string(from: at), "session": encode(session), "week": encode(week)]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        try? AtomicFile.write(data, to: path)
    }

    static func load(_ path: String) -> (at: Date, windows: ExecutorCaps.Windows)? {
        guard let data = FileManager.default.contents(atPath: path),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let at = (object["at"] as? String).flatMap({ ISO8601DateFormatter().date(from: $0) }) else { return nil }
        return (at, .read(session: decode(object["session"]), week: decode(object["week"])))
    }
}
