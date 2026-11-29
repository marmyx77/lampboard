// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/parse.ts at dadbc495,
// `createClaudeStreamParser` (the session id from `system`/`init`, the
// assistant's records and the result; the text from `result.result`, else the
// assistant's text blocks; the cost from `total_cost_usd`) and
// `claudeModelUsageTotals` (the result's per-model ledger). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: one pure reading of a finished run into
// LampBoard's task contract, the cache written kept apart from the input, the
// per-message ledger read by `TranscriptTokens` when there is no per-model one,
// failures named by `RunFailure`, the files written read from the tool calls.
// See Ported/PAPERCLIP.md.
import Foundation

/// A finished `claude -p --output-format stream-json --verbose` run read into
/// the contract. Pure: the runner hands in what the process left.
public enum ClaudeTaskRun {

    /// Why the runner stopped the run, or could not start it.
    public enum Interruption: Equatable, Sendable {
        case couldNotStart(String)
        case timedOut(seconds: Int)
        case overBudget
    }

    /// The tools whose `file_path` is a file the run wrote.
    static let writingTools = ["Write", "Edit", "MultiEdit", "NotebookEdit"]

    /// What the stream says, record by record.
    struct Stream {
        var session: String?
        var result: [String: Any]?
        var assistantTexts: [String] = []
        var lastMessageId: String?
        var products: [String] = []
    }

    static func records(_ stdout: String) -> [[String: Any]] {
        stdout.split(whereSeparator: \.isNewline).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("{") else { return nil }
            return (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any]
        }
    }

    static func read(_ stdout: String, folder: String) -> Stream {
        var stream = Stream()
        var writes: [(id: String, path: String)] = []
        var failedTools = Set<String>()
        for record in records(stdout) {
            let type = record["type"] as? String ?? ""
            // The latest non-empty id wins: init, then each record, then the result.
            if let id = record["session_id"] as? String, !id.isEmpty,
               type == "system" || type == "assistant" || type == "result" {
                stream.session = id
            }
            switch type {
            case "assistant":
                guard let message = record["message"] as? [String: Any] else { continue }
                // A sub-agent's message is not the conversation's last word.
                if let id = message["id"] as? String, !id.isEmpty, !(record["parent_tool_use_id"] is String) { stream.lastMessageId = id }
                for block in message["content"] as? [[String: Any]] ?? [] {
                    switch block["type"] as? String {
                    case "text":
                        if let text = block["text"] as? String, !text.isEmpty { stream.assistantTexts.append(text) }
                    case "tool_use":
                        guard let name = block["name"] as? String, writingTools.contains(name),
                              let input = block["input"] as? [String: Any],
                              let path = (input["file_path"] as? String) ?? (input["notebook_path"] as? String),
                              !path.isEmpty else { continue }
                        let absolute = path.hasPrefix("/") ? path : (folder as NSString).appendingPathComponent(path)
                        writes.append((block["id"] as? String ?? "", (absolute as NSString).standardizingPath))
                    default: break
                    }
                }
            case "user":
                // A write the tool refused wrote nothing.
                let content = (record["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
                for block in content where block["type"] as? String == "tool_result" && block["is_error"] as? Bool == true {
                    if let id = block["tool_use_id"] as? String { failedTools.insert(id) }
                }
            case "result":
                stream.result = record
            default: break
            }
        }
        var seen = Set<String>()
        for write in writes where write.id.isEmpty || !failedTools.contains(write.id) {
            if seen.insert(write.path).inserted { stream.products.append(write.path) }
        }
        return stream
    }

    /// The run as the contract says it.
    /// - Parameters:
    ///   - exitCode: the process's status.
    ///   - interruption: set when the runner stopped the run or never started it.
    ///   - account: the account the items belong to.
    public static func result(spec: TaskSpec, stdout: String, stderr: String, exitCode: Int32,
                              startedAt: Date, endedAt: Date, interruption: Interruption? = nil,
                              account: String = "default") -> TaskResult {
        let stream = read(stdout, folder: spec.folder)
        let ledger = TaskTokens(TranscriptTokens.read(lines: stdout.split(whereSeparator: \.isNewline).map(String.init)))
        let tokens = modelUsageTotals(stream.result?["modelUsage"], calls: ledger.calls) ?? ledger
        let cost = (stream.result?["total_cost_usd"] as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let text: String = {
            if let result = stream.result, let said = result["result"] as? String { return said }
            return stream.assistantTexts.joined(separator: "\n\n")
        }().trimmingCharacters(in: .whitespacesAndNewlines)

        let (outcome, failure) = judge(spec: spec, stream: stream, text: text, tokens: tokens, stderr: stderr,
                                       stdout: stdout, exitCode: exitCode, now: endedAt, interruption: interruption)
        let session = stream.session
        let items = Self.items(spec: spec, text: text, session: session, messageId: stream.lastMessageId,
                               account: account, at: endedAt)
        return TaskResult(id: spec.id, adapter: spec.adapter, outcome: outcome, text: text, session: session,
                          tokens: tokens, failure: failure, costUsd: cost, items: items, products: stream.products,
                          startedAt: startedAt, endedAt: endedAt)
    }

    /// The Registro items a final text raises, as the net makes them: the same
    /// for every adapter.
    static func items(spec: TaskSpec, text: String, session: String?, messageId: String?, account: String,
                      at: Date) -> [RegistroItem] {
        guard !text.isEmpty else { return [] }
        return TurnCapture.events(from: TurnCapture.Turn(
            session: session ?? spec.id, project: (spec.folder as NSString).lastPathComponent, account: account,
            messageId: messageId ?? "task:\(spec.id)", text: text, at: at, providerId: messageId)).compactMap {
            if case .created(let item) = $0.change { return item }
            return nil
        }
    }

    /// The result's per-model ledger, summed over its models: what backs
    /// Claude Code's `/cost`. The result's top-level `usage` is the main chain
    /// alone and undercounts a run with sub-agents (six times over, measured on
    /// a real run); the per-message ledger misses them too. Nil when absent.
    /// The cache written stays apart from the input (Paperclip adds it in).
    static func modelUsageTotals(_ modelUsage: Any?, calls: Int) -> TaskTokens? {
        guard let byModel = modelUsage as? [String: Any] else { return nil }
        var out = TaskTokens(calls: calls)
        var sawEntry = false
        for case let entry as [String: Any] in byModel.values where !entry.isEmpty {
            sawEntry = true
            func n(_ key: String) -> Int { (entry[key] as? NSNumber)?.intValue ?? 0 }
            out.input += n("inputTokens")
            out.cacheWrite += n("cacheCreationInputTokens")
            out.cacheRead += n("cacheReadInputTokens")
            out.output += n("outputTokens")
        }
        return sawEntry ? out : nil
    }

    /// Pass needs a clean exit, a text and no failure; what the run left
    /// unseen is can't tell, never a pass.
    static func judge(spec: TaskSpec, stream: Stream, text: String, tokens: TaskTokens, stderr: String, stdout: String,
                      exitCode: Int32, now: Date, interruption: Interruption?) -> (TaskOutcome, TaskFailure?) {
        switch interruption {
        case .couldNotStart(let why):
            return (.cantTell, TaskFailure(category: .other, detail: "the run could not start: \(why)"))
        case .timedOut(let seconds):
            return (.cantTell, TaskFailure(category: .other, detail: "no answer within \(seconds) s: stopped, its work unknown"))
        case .overBudget:
            return (.fail, overBudget(spec, tokens))
        case nil:
            break
        }
        if let failure = RunFailure.classify(result: stream.result, stdout: stdout, stderr: stderr,
                                             succeeded: exitCode == 0, now: now) {
            return (.fail, describe(failure, stream: stream, stderr: stderr, exitCode: exitCode))
        }
        if let budget = spec.tokenBudget, tokens.total > budget { return (.fail, overBudget(spec, tokens)) }
        // A clean exit with no result record: the stream was cut, or was not
        // stream-json. Nothing says the task was done.
        if stream.result == nil {
            return (.cantTell, TaskFailure(category: .other, detail: "no result record in the output"))
        }
        // P5: an adapter that exits 0 without a text did not do the task.
        if text.isEmpty { return (.fail, TaskFailure(category: .other, detail: "empty result")) }
        return (.pass, nil)
    }

    static func overBudget(_ spec: TaskSpec, _ tokens: TaskTokens) -> TaskFailure {
        TaskFailure(category: .other, detail: "token budget of \(spec.tokenBudget ?? 0) exceeded: \(tokens.total) spent")
    }

    static func describe(_ failure: RunFailure, stream: Stream, stderr: String, exitCode: Int32) -> TaskFailure {
        let said = ((stream.result?["result"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lastError = stderr.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty } ?? ""
        let evidence = String((said.isEmpty ? lastError : said).prefix(300))
        func with(_ sentence: String) -> String { evidence.isEmpty ? sentence : "\(sentence): \(evidence)" }
        switch failure {
        case .loginRequired: return TaskFailure(category: .loginRequired, detail: with("the account is not logged in"))
        case .quotaExhausted(let at): return TaskFailure(category: .quotaExhausted, detail: with("the account's quota is spent"), resetsAt: at)
        case .transient: return TaskFailure(category: .transient, detail: with("the provider is busy or limiting; try again"))
        case .modelNotFound: return TaskFailure(category: .modelNotFound, detail: with("the model was not found"))
        case .maxTurns: return TaskFailure(category: .maxTurns, detail: with("the run reached its turn limit"))
        case .refusal: return TaskFailure(category: .refusal, detail: with("the model refused"))
        case .unknownSession: return TaskFailure(category: .unknownSession, detail: with("the session to resume does not exist"))
        case .imageProcessing: return TaskFailure(category: .imageProcessing, detail: with("an image could not be processed"))
        case .other(let why):
            // RunFailure names the result's words; with none, the exit and stderr.
            let bare = why == "Claude run failed"
            return TaskFailure(category: .other, detail: bare ? with("Claude run failed (exit \(exitCode))") : why)
        }
    }
}
