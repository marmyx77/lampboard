import Foundation
import LampBoardCore

/// The account's windows, read for the executor: the cached reading when it
/// is fresh, else one ask (`LampDUsage`); unknown when it cannot be read.
/// Only Claude Code's default account is read; a command's provider has none.
public enum ExecutorWindows {

    public static let fresh: TimeInterval = 10 * 60

    public static func reader(paths: LampDPaths, name: String) -> (TaskSpec) -> ExecutorCaps.Windows {
        { spec in
            guard spec.adapter == .claude else { return .none }
            guard spec.configDir == nil else { return .unknown }
            let file = paths.stateDirectory + "/executor-windows.json"
            if let kept = load(file), Date().timeIntervalSince(kept.at) < fresh { return kept.windows }
            let reading = LampDUsage.read(paths: paths, name: name)
            guard let report = reading.reports.first else { return .unknown }
            let windows = ExecutorCaps.Windows.from(report.limits)
            save(windows, at: reading.at, to: file)
            return windows
        }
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
