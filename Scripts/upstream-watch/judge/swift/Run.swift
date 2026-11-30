import Foundation
@testable import LampBoardCore

// What the run and its log answer: on every branch that has them.
private let mark = "[MARK]"
private func unmarked(_ s: String) -> String { s.replacingOccurrences(of: SecretRedaction.redacted, with: mark) }
private func trace(_ i: J) -> RunTrace {
    let parsed = i["parsed"] as? J
    let r = ClaudeStreamReader.read(str(i["stdout"]) ?? "", folder: "/w")
    var t = RunTrace(result: parsed ?? r.result, error: r.error, limit: r.limit, plain: r.plain, stderr: str(i["stderr"]) ?? "", exitCode: 1, worked: r.worked, modelText: r.modelText)
    if let e = str(i["errorMessage"]), !e.isEmpty { t.plain.append(e) }
    return t
}

func run(_ fn: String, _ a: [Any], _ now: Date) throws -> Any? {
    let name = String(fn.split(separator: "#")[1]); let i = a.first as? J ?? [:]
    switch name {
    // 1. command-redaction.ts, 2. redaction.ts
    case "redactCommandText", "redactDiagnosticText", "redactSensitiveText":
        if a.count > 1, let l = a[1] as? J, has(l["sensitiveValues"]) || has(l["secrets"]) { throw Skip("with values of its own") }
        guard let s = str(a.first) else { throw Skip("not a text") }
        return unmarked(name == "redactCommandText" ? SecretRedaction.command(s) : SecretRedaction.diagnostic(s))
    case "looksLikeCredentialJwt": return SecretRedaction.looksLikeJWT(str(a[0]) ?? "")
    case "collectDiagnosticEnvironmentSecrets":
        var env: [String: String] = [:]
        for (k, v) in i { guard let s = v as? String else { continue }; env[k] = s }
        return SecretRedaction.secrets(of: env).sorted()
    // 7. provider-quota-reset.ts
    case "parseProviderQuotaClockReset": return out(QuotaReset.parse(str(a[0]) ?? "", now: date(a[1]) ?? now))
    // 9. claude-local/parse.ts
    case "isClaudeProviderQuotaError", "isClaudeTransientUpstreamError", "detectClaudeLoginRequired", "isClaudeModelNotFoundError", "isClaudeRefusalResult", "isClaudeMaxTurnsResult", "isClaudeUnknownSessionError",
         "isClaudePoisonedPreviousMessageIdError", "isClaudeImageProcessingError", "extractClaudeRetryNotBefore":
        let whole = ["isClaudeRefusalResult", "isClaudeMaxTurnsResult", "isClaudeUnknownSessionError", "isClaudePoisonedPreviousMessageIdError", "isClaudeImageProcessingError"].contains(name)
        if whole, !(a.first is J) { throw Skip("no result at all") }
        let d = RunFailure.diagnose(whole ? RunTrace(result: i, exitCode: 1) : trace(i), now: a.count > 1 ? date(a[1]) ?? now : now, local: TimeZone(identifier: "UTC")!)
        if name == "extractClaudeRetryNotBefore" { return out(d?.resetsAt) }
        let want: [String: Set<RunErrorClass>] = ["isClaudeProviderQuotaError": [.quota, .quotaAction, .modelQuota], "isClaudeTransientUpstreamError": [.busy, .connection], "detectClaudeLoginRequired": [.loginRequired],
            "isClaudeModelNotFoundError": [.modelNotFound], "isClaudeRefusalResult": [.refusal], "isClaudeMaxTurnsResult": [.maxTurns], "isClaudeUnknownSessionError": [.unknownSession],
            "isClaudePoisonedPreviousMessageIdError": [.poisonedSession], "isClaudeImageProcessingError": [.imageProcessing]]
        let is_ = d.map { want[name]!.contains($0.cls) } ?? false
        if name == "detectClaudeLoginRequired" { return ["requires": is_, "link": is_ ? opt(d?.link) : NSNull()] as J }
        return is_
    case "parseClaudeStreamJson":
        let r = ClaudeStreamReader.read(str(a[0]) ?? "", folder: "/w"); let t = r.tokens
        return ["session": opt(r.session), "text": (r.result?["result"] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? r.text, "input": t.input + t.cacheWrite, "cached": t.cacheRead, "output": t.output] as J
    default: return nil
    }
}
