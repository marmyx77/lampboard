// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/adapters/process/execute.ts at dadbc495. MIT, Copyright (c) 2025
// Paperclip AI. Changed: the task's folder, the runner's own deadline and
// inactivity, a variable that names a secret refused (a spec is kept in plain
// text). See Ported/PAPERCLIP.md.
import Foundation

/// A finished run of the `process` agent: any program, with its own words, the task's
/// instructions on standard input. Its exit is all it says of how it went, so its exit
/// is what it is judged by (D264): 0 is a pass whatever it printed, and what it printed
/// is the run's text.
public enum PlainTaskRun {

    /// From SIGTERM to SIGKILL, unless the spec says otherwise.
    public static let grace: TimeInterval = 15

    static let settings = [
        AgentSetting("args", .list, "Its words"),
        AgentSetting("env", .map, "Variables set for it"),
        AgentSetting("graceSeconds", .number, "Seconds from the stop to the kill"),
    ]

    static func problem(_ spec: TaskSpec) -> String? {
        if let grace = spec.number("graceSeconds"), !(0...600).contains(grace) { return "settings.graceSeconds is from 0 to 600" }
        return environmentProblem(spec.map("env"))
    }

    static func environmentProblem(_ env: [String: String]) -> String? {
        for name in env.keys.sorted() {
            guard name.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil else { return "settings.env: «\(name)» is no variable's name" }
            if SecretRedaction.isSecretName(name.utf8) { return "settings.env: \(name) names a secret, and a spec is kept in plain text: set it where the program runs" }
        }
        return nil
    }

    // theirs: server/src/adapters/process/execute.ts#executeProcess at dadbc495
    /// Its variables, those that are `lampd`'s own left out: what a run is told of
    /// itself comes from the run.
    public static func environment(_ spec: TaskSpec) -> [String: String] {
        spec.map("env").filter { !$0.key.hasPrefix("LAMPBOARD_") && !$0.key.hasPrefix("LAMPD_") }
    }

    // theirs: server/src/adapters/process/execute.ts#executeProcess at dadbc495
    public static func result(spec: TaskSpec, stdout: String, stderr: String, exitCode: Int32, signal: Int32? = nil, startedAt: Date, endedAt: Date,
                              interruption: ClaudeTaskRun.Interruption? = nil, account: String = "default", known: [String] = []) -> TaskResult {
        let verdict = AgentVerdict(spec: spec, startedAt: startedAt, endedAt: endedAt, account: account, known: known, signal: signal)
        if let (outcome, failure) = AgentVerdict.stopped(interruption, spec: spec, tokens: TaskTokens()) {
            return verdict.result(outcome, text: stdout, failure: failure)
        }
        if exitCode == 0, signal == nil { return verdict.result(.pass, text: stdout) }
        // Its own words say why; they are cut after the secrets are out.
        let said = [stderr, stdout].lazy.map { verdict.clean($0).trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        let last = said.map { $0.split(whereSeparator: \.isNewline).last.map(String.init) ?? "" } ?? ""
        let code: RunErrorClass = signal != nil ? .killed : .unclassified
        let sentence = signal.map { "killed by \(RunFailureCause.signalName($0))" } ?? "the program exited \(exitCode)"
        return verdict.result(.fail, text: stdout, failure: TaskFailure(code: code, detail: last.isEmpty ? sentence : "\(sentence): \(String(last.prefix(300)))",
                                                                        cause: RunFailureCause.of(signal: signal, exitCode: exitCode)))
    }
}
