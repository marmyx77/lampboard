import Foundation
import LampBoardCore

/// The environment the executor's runs are given (D231): a transient unit gets its
/// manager's, and over it what the executor sets on it. The executor of a run is the
/// service's, so what it sets is taken from the service, not from the shell that asks.
public struct RunSurroundings: Equatable, Sendable {
    public var environment: [String: String]
    /// What could not be had as a run has it, in words; empty when it is the run's own.
    public var unsure: [String]

    /// - Parameters:
    ///   - manager: systemd --user's own environment; nil when it did not say.
    ///   - service: the service's; nil when none runs.
    ///   - shell: this process's.
    public static func of(manager: [String: String]?, service: [String: String]?, shell: [String: String]) -> RunSurroundings {
        var unsure: [String] = []
        if manager == nil { unsure.append("systemd did not say its environment: a run may have more variables than this test") }
        if service == nil { unsure.append("the service is not running: this shell's PATH is taken for its own") }
        let set = TaskExecutor.passed(service ?? shell)
        return RunSurroundings(environment: (manager ?? [:]).merging(set) { $1 }, unsure: unsure)
    }

    /// This machine's.
    public static func live(paths: LampDPaths, environment: [String: String]) -> RunSurroundings {
        let systemctl = environment["LAMPD_SYSTEMCTL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/bin/systemctl"
        let said = try? Command.run(systemctl, ["--user", "show-environment"], deadline: 10)
        return of(manager: said.flatMap { $0.succeeded ? parse($0.output) : nil }, service: service(paths), shell: environment)
    }

    /// `KEY=value` a line; a value with anything odd in it as `$'…'`.
    static func parse(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let equal = line.firstIndex(of: "=") else { continue }
            out[String(line[..<equal])] = unquoted(String(line[line.index(after: equal)...]))
        }
        return out
    }

    static func unquoted(_ value: String) -> String {
        guard value.hasPrefix("$'"), value.hasSuffix("'"), value.count >= 3 else { return value }
        var out = ""
        var escaped = false
        for c in value.dropFirst(2).dropLast() {
            if escaped {
                out.append(c == "n" ? "\n" : c == "t" ? "\t" : c)
                escaped = false
            } else if c == "\\" { escaped = true } else { out.append(c) }
        }
        return out
    }

    /// The service's environment, only the variables the executor passes on.
    static func service(_ paths: LampDPaths) -> [String: String]? {
        guard let answer = LampDStatus.ask(paths.socket, line: "status", timeout: 5),
              let object = (try? JSONSerialization.jsonObject(with: Data(answer.utf8))) as? [String: Any],
              let pid = (object["pid"] as? NSNumber)?.int32Value,
              let data = FileManager.default.contents(atPath: "/proc/\(pid)/environ") else { return nil }
        var all: [String: String] = [:]
        for entry in data.split(separator: 0) {
            let text = String(decoding: entry, as: UTF8.self)
            guard let equal = text.firstIndex(of: "=") else { continue }
            all[String(text[..<equal])] = String(text[text.index(after: equal)...])
        }
        return TaskExecutor.passed(all)
    }
}
