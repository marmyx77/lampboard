// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/server/parse.ts at dadbc495
// (`classifyCodexAuthRefreshFailure`, `isCodexUnknownSessionError`,
// `isCodexTransientUpstreamError`, `isCodexProviderQuotaError`,
// `extractCodexRetryNotBefore`) and execute.ts (`firstMeaningfulStderrLine`,
// `stripCodexRolloutNoise`, the order of `toResult`). MIT, Copyright (c) 2025
// Paperclip AI. Changed: the words are Codex's own error, its standard error only
// when it said none, never what the agent wrote; the messages of Codex 0.153.2
// added; one class. See Ported/PAPERCLIP.md.
import Foundation

/// Why a Codex run failed.
public enum CodexFailure {

    public enum RefreshFailure: String, Sendable {
        case reused = "refresh_token_reused", expired = "refresh_token_expired", invalidated = "refresh_token_invalidated"
    }

    static let reused = RunFailure.rx(#"(?:refresh[_\s-]?token[_\s-]?reused|refresh token (?:has |was )?already (?:been )?used|token reuse detected)"#)
    static let expired = RunFailure.rx(#"(?:refresh[_\s-]?token[_\s-]?expired|refresh token (?:has )?expired|expired refresh token)"#)
    static let invalidated = RunFailure.rx(#"(?:refresh[_\s-]?token[_\s-]?(?:invalidated|revoked|invalid)|refresh token (?:(?:has been|was) )?(?:invalidated|revoked|invalid)|invalid refresh token|missing bearer)"#)
    static let invalidGrant = RunFailure.rx(#"\binvalid_grant\b"#)
    static let contextual = RunFailure.rx(#"(?:(?:oauth|refresh|access[_\s-]?token|bearer|credential).{0,80}(?:\b401\b|unauthori[sz]ed|\binvalid[\s-]grant\b)|(?:\b401\b|unauthori[sz]ed|\binvalid[\s-]grant\b).{0,80}(?:oauth|refresh|access[_\s-]?token|bearer|credential))"#)

    // theirs: packages/adapters/codex-local/src/server/parse.ts#classifyCodexAuthRefreshFailure at dadbc495
    public static func refresh(_ text: String) -> RefreshFailure? {
        if RunFailure.matches(reused, text) { return .reused }
        if RunFailure.matches(expired, text) { return .expired }
        if RunFailure.matches(invalidated, text) || RunFailure.matches(invalidGrant, text) || RunFailure.matches(contextual, text) { return .invalidated }
        return nil
    }

    static let usageLimit = RunFailure.rx(#"you(?:'|’)ve hit your usage limit"#)
    static let capacity = RunFailure.rx(#"(?:model (?:is )?at capacity|at capacity for this model|is at capacity|capacity limit)"#)
    static let quota = RunFailure.rx(#"(?:you(?:'|’)ve hit your usage limit|usage limit|model (?:is )?at capacity|at capacity for this model|capacity limit|quota exceeded|to use codex with your chatgpt plan, upgrade)"#)

    // theirs: packages/adapters/codex-local/src/server/parse.ts#isCodexProviderQuotaError at dadbc495
    public static func isQuota(_ text: String) -> Bool { RunFailure.matches(quota, text) }

    // theirs: packages/adapters/codex-local/src/server/parse.ts#extractCodexRetryNotBefore at dadbc495
    /// When a spent window comes back: Codex writes the machine's own clock.
    public static func retryNotBefore(_ text: String, now: Date, local: TimeZone = .current) -> Date? {
        guard RunFailure.matches(usageLimit, text) else { return nil }
        // A zone nobody knows is the machine's, as theirs: the Registro's reading takes it for no date.
        return QuotaReset.parse(text, now: now, local: local)
            ?? QuotaReset.parse(text.replacingOccurrences(of: #"\s*\([A-Za-z_]+(?:/[A-Za-z_]+)+\)"#, with: "", options: .regularExpression), now: now, local: local)
    }

    static let upstream = RunFailure.rx(#"(?:we(?:'|’)re\s+currently\s+experiencing\s+high\s+demand|temporary\s+errors|rate[-\s]?limit(?:ed)?|too\s+many\s+requests|\b429\b|server\s+overloaded|service\s+unavailable|try\s+again\s+later)"#)
    static let compaction = RunFailure.rx(#"remote\s+compact\s+task"#)
    static let demand = RunFailure.rx(#"high\s+demand|temporary\s+errors"#)

    // theirs: packages/adapters/codex-local/src/server/parse.ts#isCodexTransientUpstreamError at dadbc495
    public static func isTransient(_ text: String) -> Bool {
        guard !isQuota(text), RunFailure.matches(upstream, text) else { return false }
        return RunFailure.matches(compaction, text) || RunFailure.matches(demand, text)
    }

    static let unknown = RunFailure.rx(#"unknown (session|thread)|session .* not found|thread .* not found|conversation .* not found|missing rollout path for thread|state db missing rollout path|state db returned stale rollout path|no rollout found for (?:thread|conversation) id|no thread with id"#)

    // theirs: packages/adapters/codex-local/src/server/parse.ts#isCodexUnknownSessionError at dadbc495
    public static func isUnknownSession(_ text: String) -> Bool { RunFailure.matches(unknown, text) }

    // MARK: standard error

    static let noise = RunFailure.rx(#"^\d{4}-\d{2}-\d{2}T[^\s]+\s+ERROR\s+codex_core::rollout::list:\s+state db missing rollout path for thread\s+[a-z0-9-]+$"#)
    static let benign = RunFailure.rx(#"^YOLO mode is enabled\b|^\[lampd\]"#)

    static func lines(_ text: String) -> [String] {
        ClaudeStreamReader.lines(of: text).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    // theirs: packages/adapters/codex-local/src/server/execute.ts#stripCodexRolloutNoise at dadbc495
    /// Without the lines about threads that are not this run's.
    public static func withoutNoise(_ stderr: String) -> String {
        stderr.components(separatedBy: "\n").filter { !RunFailure.matches(noise, $0.trimmingCharacters(in: .whitespacesAndNewlines)) }.joined(separator: "\n")
    }

    // theirs: packages/adapters/codex-local/src/server/execute.ts#firstMeaningfulStderrLine at dadbc495
    /// The first line that may say why; the first of all when every one is harmless.
    public static func firstMeaningful(_ stderr: String) -> String {
        let all = lines(stderr)
        return all.first { !RunFailure.matches(benign, $0) } ?? all.first ?? ""
    }

    // MARK: the class

    static let status = RunFailure.rx(#"(?:unexpected status|last status:?)\s+(\d{3})\b"#)
    static let cut = RunFailure.rx(#"stream disconnected|connection failed|connection (?:reset|refused|closed)|error sending request|timed out (?:waiting|while)|dns error"#)
    static let model = RunFailure.rx(#"The '[^']+' model is not supported when using Codex with a ChatGPT account\.|model_not_found|The model `[^`]+` does not exist"#)
    static let login = RunFailure.rx(#"not\s+logged\s+in|please\s+run\s+[`']?codex\s+login|sign in again|log out and sign in"#)
    static let tools = RunFailure.rx(#"\b(?:r?mcp|mcp[_ -]?(?:server|client|oauth)s?|tools?|connectors?|plugins?)\b|codex_core_plugins"#)
    static let window = RunFailure.rx(#"context[_ ]window|context_length_exceeded"#)

    /// The class one text says, or nil.
    static func read(_ text: String, now: Date, local: TimeZone) -> RunDiagnosis? {
        // A tool's own sign-in is not the account's: its lines say nothing of it.
        let own = lines(text).filter { !RunFailure.matches(tools, $0) }.joined(separator: "\n")
        if let refresh = refresh(own) { return RunDiagnosis(.loginRequired, .text, kind: refresh.rawValue) }
        if RunFailure.matches(login, own) { return RunDiagnosis(.loginRequired, .text) }
        if let reset = retryNotBefore(text, now: now, local: local) { return RunDiagnosis(.quota, .text, resetsAt: reset) }
        if RunFailure.matches(capacity, text) { return RunDiagnosis(.modelQuota, .text) }
        if isQuota(text) { return RunDiagnosis(.quotaAction, .text) }
        if isTransient(text) { return RunDiagnosis(.busy, .text) }
        if RunFailure.matches(model, text) { return RunDiagnosis(.modelNotFound, .text) }
        if RunFailure.matches(window, text) { return RunDiagnosis(.invalidRequest, .text, kind: "context_window_exceeded") }
        if let said = statusSaid(text) { return RunDiagnosis(said.cls, .text, status: said.status) }
        return RunFailure.matches(cut, text) ? RunDiagnosis(.connection, .text) : nil
    }

    private static func statusSaid(_ whole: String) -> (status: Int, cls: RunErrorClass)? {
        let text = lines(whole).filter { !RunFailure.matches(tools, $0) }.joined(separator: "\n")
        guard let status, let match = status.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text), let code = Int(text[range]) else { return nil }
        switch code {
        case 401: return (code, .loginRequired)
        case 402: return (code, .quotaAction)
        case 403: return (code, .accountAction)
        case 408, 429, 500...599: return (code, .busy)
        case 400, 413, 422: return (code, .invalidRequest)
        default: return nil
        }
    }

    /// - Parameters:
    ///   - resumed: it was to go on from a session.
    ///   - local: the zone of the machine whose clock Codex writes.
    static func diagnose(_ stream: CodexStreamReader, stderr: String, exitCode: Int32, signal: Int32?, resumed: Bool, now: Date,
                         local: TimeZone = .current) -> RunDiagnosis {
        let errors = withoutNoise(stderr)
        if resumed, stream.session == nil, signal == nil, exitCode != 0,
           isUnknownSession((stream.plain + [stream.errorMessage ?? "", stderr]).joined(separator: "\n")) {
            return RunDiagnosis(.unknownSession, .text)
        }
        // What Codex says of itself; its log and its plain words only when it says nothing.
        let own = stream.errorMessage.flatMap { read($0, now: now, local: local) }
        let around = own ?? read((stream.plain + lines(errors)).joined(separator: "\n"), now: now, local: local)
        // Around a message that says why in words nobody knows, only the sign-in counts:
        // the rest of the log may be about a tool's own service.
        if let found = stream.errorMessage == nil ? around : (own ?? (around?.cls == .loginRequired ? around : nil)) { return found }
        // A signal's exit is 128 and it: it is no clean one either.
        if stream.crashed(exitCode: exitCode) { return RunDiagnosis(.harnessCrash, .process) }
        if signal != nil { return RunDiagnosis(.killed, .process) }
        return RunDiagnosis(.unclassified, .none)
    }

    /// What a person reads of it: Codex's own error, else the first line that says
    /// something, else how it exited.
    static func words(_ stream: CodexStreamReader, stderr: String, exitCode: Int32, signal: Int32? = nil) -> String {
        if let said = stream.errorMessage { return said }
        let line = firstMeaningful(withoutNoise(stderr))
        if !line.isEmpty { return line }
        return stream.plain.first { !RunFailure.matches(benign, $0) } ?? signal.map { "Codex was killed (\(RunFailureCause.signalName($0)))" }
            ?? "Codex exited with code \(exitCode)"
    }
}
