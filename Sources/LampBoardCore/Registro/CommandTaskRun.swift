import Foundation

/// A finished run of the `command` adapter read into the task contract. The
/// command is any executable: it reads the spec's JSON on standard input, works
/// in the task's folder, and writes one JSON object on standard output:
///
/// - required: `id` (the spec's), `outcome` (`pass`, `fail` or `cantTell`),
///   `text`, `tokens` (`input`, `cacheWrite`, `cacheRead`, `output`, `calls`),
///   `products` (the files it wrote);
/// - optional: `session`, `failure` (`category`, `detail`, `resetsAt`), `costUsd`.
///
/// Its word is not taken on trust: the rules are Claude Code's. A pass needs a
/// clean exit, a text and no failure; an empty text is a fail (P5); an answer
/// that is not JSON, misses a field or names another task can't tell. The
/// dates are lampd's clock, the items `TurnCapture` makes from the text.
/// Pure: the runner hands in what the process left.
public enum CommandTaskRun {

    struct Answer: Decodable {
        var id: String
        var outcome: TaskOutcome
        var text: String
        var session: String?
        var tokens: TaskTokens
        var failure: TaskFailure?
        var costUsd: Double?
        var products: [String]
    }

    public static func result(spec: TaskSpec, stdout: String, stderr: String, exitCode: Int32,
                              startedAt: Date, endedAt: Date, interruption: ClaudeTaskRun.Interruption? = nil,
                              account: String = "default", known: [String] = []) -> TaskResult {
        func clean(_ text: String) -> String { SecretRedaction.text(text, known: known) }
        func verdict(_ outcome: TaskOutcome, _ detail: String?, answer: Answer? = nil, failure: TaskFailure? = nil) -> TaskResult {
            let text = clean((answer?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            let why = (failure ?? detail.map { TaskFailure(category: .other, detail: $0) }).map { said -> TaskFailure in
                var cleaned = said
                cleaned.detail = clean(said.detail)
                return cleaned
            }
            return TaskResult(id: spec.id, adapter: spec.adapter, outcome: outcome, text: text, session: answer?.session,
                              tokens: answer?.tokens ?? TaskTokens(), failure: outcome == .pass ? nil : why,
                              costUsd: answer?.costUsd.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
                              items: ClaudeTaskRun.items(spec: spec, text: text, session: answer?.session, messageId: nil,
                                                         account: account, at: endedAt),
                              products: products(answer?.products ?? [], folder: spec.folder),
                              startedAt: startedAt, endedAt: endedAt)
        }

        switch interruption {
        case .couldNotStart(let why, let cause):
            return verdict(.cantTell, nil, failure: TaskFailure(code: .couldNotStart, detail: "the run could not start: \(why)", cause: cause))
        case .timedOut(let seconds):
            return verdict(.cantTell, nil, failure: TaskFailure(code: .timeout, detail: "no answer within \(seconds) s: stopped, its work unknown"))
        case .inactive(let seconds):
            return verdict(.cantTell, nil, failure: TaskFailure(code: .inactivity, detail: "no output and no work for \(seconds) s: stopped, its work unknown"))
        case .asked(let signal):
            return verdict(.cantTell, nil, failure: TaskFailure(code: .killed, detail: "stopped from outside (\(RunFailureCause.signalName(signal))), its work unknown",
                                                                cause: "signal_\(RunFailureCause.signalName(signal))"))
        case .overBudget:
            return verdict(.fail, nil, failure: ClaudeTaskRun.overBudget(spec, TaskTokens()))
        case .wrongVersion, nil: break
        }

        let answer: Answer
        do {
            answer = try TaskContract.decoder.decode(Answer.self, from: Data(stdout.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
        } catch {
            return verdict(.cantTell, "the command's answer is not a result: \(TaskContract.describe(error))")
        }
        guard answer.id == spec.id else {
            return verdict(.cantTell, "the command answered for another task: \(answer.id)")
        }
        let text = answer.text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch answer.outcome {
        case .fail:
            return verdict(.fail, "the command said it failed", answer: answer, failure: answer.failure)
        case .cantTell:
            return verdict(.cantTell, "the command could not tell", answer: answer, failure: answer.failure)
        case .pass:
            break
        }
        if text.isEmpty { return verdict(.fail, "empty result", answer: answer) }
        if exitCode != 0 {
            let lastError = stderr.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .last { !$0.isEmpty }.map { ": " + String(clean($0).prefix(300)) } ?? ""
            return verdict(.fail, "the command said pass but exited \(exitCode)\(lastError)", answer: answer)
        }
        if let failure = answer.failure { return verdict(.fail, nil, answer: answer, failure: failure) }
        if let budget = spec.tokenBudget, answer.tokens.total > budget {
            return verdict(.fail, nil, answer: answer, failure: ClaudeTaskRun.overBudget(spec, answer.tokens))
        }
        return verdict(.pass, nil, answer: answer)
    }

    /// The files written, absolute and each once: a relative one is the
    /// folder's.
    static func products(_ paths: [String], folder: String) -> [String] {
        var seen = Set<String>()
        return paths.compactMap { path in
            guard !path.isEmpty else { return nil }
            let absolute = path.hasPrefix("/") ? path : (folder as NSString).appendingPathComponent(path)
            let standard = (absolute as NSString).standardizingPath
            return seen.insert(standard).inserted ? standard : nil
        }
    }
}
