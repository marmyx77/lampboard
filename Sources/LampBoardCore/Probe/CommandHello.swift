import Foundation

/// A command of the person's own that answers a hello (T-L09): it says so in its first lines,
/// `lampboard-hello: --hello`, and is then started with that one word and the prompt on its
/// standard input; its answer must say hello. One that says nothing is never started for a
/// test: run with no task, a program that does not know the word would do its work.
public enum CommandHello {
    public static let marker = "lampboard-hello:"
    /// How much of the file is read for it.
    static let head = 4096

    /// The word it is asked with, when its first lines declare one: an option, nothing else.
    public static func declared(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: head)) ?? Data()
        return declared(in: String(decoding: data, as: UTF8.self))
    }

    public static func declared(in text: String) -> String? {
        for line in text.split(separator: "\n").prefix(40) {
            guard let at = line.range(of: marker) else { continue }
            let word = line[at.upperBound...].trimmingCharacters(in: .whitespaces)
            return word.range(of: #"^--[a-z][a-z0-9-]{0,30}$"#, options: .regularExpression) != nil ? word : nil
        }
        return nil
    }

    // theirs: packages/adapters/gemini-local/src/server/test.ts#testEnvironment at dadbc495 (the hello's verdict: timed out, said hello, or not)
    public static func outcome(_ output: ProbeOutput) -> (check: EnvironmentCheck, log: ProbeDiagnostic?) {
        if output.timedOut {
            return (EnvironmentCheck("command_hello_probe_timed_out", .warn, "The command's hello timed out.", hint: "Run it with its hello word in a terminal to see why.", retryable: true), nil)
        }
        let said = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if output.exitCode == 0, said.range(of: #"\bhello\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return (EnvironmentCheck("command_hello_probe_passed", .info, "The command's hello probe succeeded."), nil)
        }
        let tail = String((output.stderr.isEmpty ? said : output.stderr).suffix(240))
        return (EnvironmentCheck("command_hello_probe_failed", .error, output.exitCode == 0 ? "The command ran but did not say hello." : "The command's hello failed (exit \(output.exitCode)).",
                                 detail: tail.isEmpty ? nil : tail, hint: "Run it with its hello word in a terminal to see why."), nil)
    }
}
