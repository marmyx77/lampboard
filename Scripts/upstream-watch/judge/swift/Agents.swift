import Foundation
@testable import LampBoardCore

private func words(_ i: J) -> String { [str(i["errorMessage"]), str(i["stdout"]), str(i["stderr"])].compactMap { $0 }.joined(separator: "\n") }
func ours(_ fn: String, _ a: [Any], _ now: Date) throws -> Any? {
    let name = String(fn.split(separator: "#")[1]); let i = a.first as? J ?? [:]
    switch name {
    case "buildCodexExecArgs":
        let o = a.count > 1 ? a[1] as? J ?? [:] : [:]
        func list(_ k: String) -> [String]? { (i[k] as? [Any])?.compactMap { $0 as? String } }
        let extra = (list("extraArgs") ?? []).isEmpty ? list("args") ?? [] : list("extraArgs")!, network = has(o["networkAccess"]) ? yes(o["networkAccess"]) : true
        // Decided: our sandbox is on unless asked, theirs is off. Their default is put in here, so that the rest is compared.
        let restricted = extra.contains { $0.range(of: #"^(?:(?:--config=|-c=?)\s*)?(?:approval_policy\s*=|sandbox_workspace_write\.network_access\s*=\s*false)"#, options: .regularExpression) != nil }
        let asked = ["dangerouslyBypassApprovalsAndSandbox", "dangerouslyBypassSandbox"].compactMap { i[$0] as? Bool }.first
        let c = CodexInvocation.make(model: str(i["model"]), effort: str(i["modelReasoningEffort"]) ?? str(i["reasoningEffort"]), search: yes(i["search"]), fast: yes(i["fastMode"]), network: network,
            bypass: asked ?? (!CodexInvocation.policy(extra: extra, bypass: nil).explicitSandbox && !restricted && network), extra: extra, resume: str(o["resumeSessionId"]), insideRepository: !yes(o["skipGitRepoCheck"]))
        return ["args": c.arguments, "model": c.model, "fast": c.fastApplied] as J
    case "parseCodexJsonl":
        let r = CodexStreamReader.read(str(a[0]) ?? ""), t = r.tokens
        return ["session": opt(r.session), "summary": r.summary, "error": opt(r.errorMessage), "sawEvent": r.sawEvent, "terminal": r.terminal != nil, "reported": r.usageReported, "complete": r.usageComplete,
                "input": t.input, "cached": t.cacheRead, "output": t.output] as J
    case "isCodexHarnessCrash":
        guard has(i["exitCode"]) else { return false }
        return Int32(num(i["exitCode"]) ?? 0) != 0 && yes(i["sawProtocolEvent"]) && !yes(i["sawProtocolTerminalEvent"])
    case "isCodexUnknownSessionError": return CodexFailure.isUnknownSession(a.compactMap { $0 as? String }.joined(separator: "\n"))
    case "classifyCodexAuthRefreshFailure": return opt(CodexFailure.refresh(words(i))?.rawValue)
    case "extractCodexRetryNotBefore": return out(CodexFailure.retryNotBefore(words(i), now: a.count > 1 ? date(a[1]) ?? now : now, local: TimeZone(identifier: "UTC")!))
    case "isCodexTransientUpstreamError": return CodexFailure.isTransient(words(i))
    case "isCodexProviderQuotaError": return CodexFailure.isQuota(words(i))
    case "parseClaudeModelId":
        return opt(ClaudeModels.key(str(a[0]) ?? "").map { ["family": $0.family, "major": $0.major, "minor": $0.minor, "pinned": $0.pinned, "snapshot": $0.snapshot] as J })
    case "sortClaudeModels": return ClaudeModels.sorted((a[0] as? [J] ?? []).compactMap { str($0["id"]) })
    default: return nil
    }
}
