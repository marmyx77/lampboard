import Foundation
@testable import LampBoardCore

private let mark = "[MARK]"
private func unmarked(_ s: String) -> String { s.replacingOccurrences(of: SecretRedaction.redacted, with: mark) }
private func state(_ s: Any?) throws -> WorkState? {
    guard let s = str(s) else { return nil }
    guard let w = WorkState(rawValue: s) else { throw Skip("no such state here: \(s)") }
    return w
}
private func reason(_ s: Any?) throws -> WakeReason? {
    guard let s = str(s) else { return nil }
    guard let r = WakeReason(rawValue: s) else { throw Skip("no such reason here: \(s)") }
    return r
}
private func trace(_ i: J) -> RunTrace {
    let parsed = i["parsed"] as? J
    let r = ClaudeStreamReader.read(str(i["stdout"]) ?? "", folder: "/w")
    var t = RunTrace(result: parsed ?? r.result, error: r.error, limit: r.limit, plain: r.plain, stderr: str(i["stderr"]) ?? "", exitCode: 1, worked: r.worked, modelText: r.modelText)
    if let e = str(i["errorMessage"]), !e.isEmpty { t.plain.append(e) }
    return t
}
private func receipt(_ r: J) throws -> CostReceipt {
    let u = r["usage"] as? J
    let cw = num(u?["cacheWriteTokens"]), cr = num(u?["cachedInputTokens"]), input = num(u?["inputTokens"])
    for n in [cw, cr, input, num(u?["outputTokens"])] { if let n, n != n.rounded() || n.magnitude > 9e15 { throw Skip("a count that is no integer") } }
    let tokens = u.map { _ in TaskTokens(input: Int((input ?? 0) - (cw ?? 0)), cacheRead: Int(cr ?? 0), cacheWrite: Int(cw ?? 0), output: Int(num(u?["outputTokens"]) ?? 0)) }
    let billing: Engine.BillingType
    switch str(r["billingType"]) {
    case "api", "metered_api": billing = .meteredApi
    case "subscription", "subscription_included": billing = .subscriptionIncluded
    case nil: billing = .unknown
    case let b?: guard let x = Engine.BillingType(rawValue: b) else { throw Skip("billing \(b)") }; billing = x
    }
    let basis: CostReceipt.Basis? = str(r["usageBasis"]) == "per_run" ? .perRun : str(r["usageBasis"]) == "session_cumulative" ? .sessionCumulative : nil
    let pc = r["pricingContext"] as? J
    func micro(_ x: Any?) -> Int? { num(x).map { Int(($0 * 1_000_000).rounded()) } ?? str(x).flatMap(Double.init).map { Int(($0 * 1_000_000).rounded()) } }
    if has(r["usageByModel"]), let l = r["usageByModel"] as? [Any], !l.isEmpty { throw Skip("a split per model") }
    return CostReceipt(complete: yes(r["complete"]), basis: basis, provider: str(r["provider"]) ?? CostReceipt.unknown, biller: str(r["biller"]) ?? CostReceipt.unknown,
        billing: billing, model: str(r["model"]) ?? CostReceipt.unknown, tokens: tokens, cacheSaid: cw != nil && cr != nil,
        microUsd: micro(r["costUsdExact"]) ?? micro(r["costUsd"]), billedMicroUsd: micro(r["cacheAdjustedCostUsd"]), serviceTier: str(pc?["serviceTier"]), contextTier: str(pc?["contextTier"]))
}
private func cancellation(_ x: Any?) throws -> RunCancellation? {
    guard let c = x as? J else { return nil }
    let d = (c["cancellation"] as? J) ?? c
    guard let s = str(d["source"]) else { return nil }
    guard let source = RunCancellation.Source(rawValue: s), let by = RunCancellation.Initiator(rawValue: str(d["initiator"]) ?? str(d["initiatorType"]) ?? "") else { throw Skip("not a cancellation here: \(s)") }
    return RunCancellation(source: source, expected: yes(d["expected"]), initiator: by, by: str(d["initiatorId"]), reason: str(d["reason"]) ?? "", at: date(d["requestedAt"]) ?? date(d["at"]) ?? Date(timeIntervalSince1970: 0))
}

func ours(_ fn: String, _ a: [Any], _ now: Date) throws -> Any? {
    let parts = fn.split(separator: "#"); let name = String(parts[1]); let i = a.first as? J ?? [:]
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
    // 3. run-dispatch/domain/policy.ts
    case "decideQueuedRunStaleness":
        var f = QueuedRun.Facts(run: str(i["runId"]) ?? "", role: str(i["runAgentId"]) ?? "")
        switch str(i["retryReasonKind"]) { case "max_turn_continuation": f.again = .maxTurns; case "native_safe_replacement": f.again = .safeReplacement; case "ai_connection_wait": f.again = .accountWait; default: f.again = .other }
        f.found = yes(i["issueFound"]); f.state = try state(i["issueStatus"]); f.owner = str(i["issueAssigneeAgentId"]); f.lock = str(i["issueExecutionRunId"]); f.checkout = str(i["issueCheckoutRunId"])
        f.afterResolution = yes(i["isResolvedInteractionContinuation"]); f.afterConnection = yes(i["isConnectionContinuation"]); f.answersUnstarted = yes(i["isUnstartedTaskQuestionAnswer"])
        f.answersDependency = yes(i["isDependencyBlockedInteractionResponse"]); f.answersOwnBlock = yes(i["isAgentBlockingQuestionAnswer"]); f.interactionWake = yes(i["isInteractionWake"])
        f.recovery = yes(i["isAuthorizedSourceScopedRecovery"]); f.recordedWait = yes(i["isNonAssigneeWorkspaceBusyRetry"]); f.resume = yes(i["resumeIntent"]); f.message = yes(i["wakeCommentIdPresent"])
        f.childrenReport = yes(i["isCompletedOnboardingHandoffWake"]) && str(i["wakeReason"]) == "issue_children_completed"; f.assignedWake = str(i["wakeReason"]) == "issue_assigned"
        f.pendingResponse = has(i["pendingResponse"]); f.dependenciesBlocked = has(i["dependenciesBlocked"]); f.continuesNoWork = yes(i["continuesNoWorkRunOnBlockedTask"])
        f.parkApplies = yes(i["continuationParkApplies"]); f.parks = yes(i["continuationParksExecutor"])
        f.reconciliation = has(i["executionReconciliationRequired"]) && yes(i["executionReconciliationRequired"])
        let p = i["reviewParticipant"] as? J ?? [:]
        f.reviewer = .init(inReview: yes(p["isInReview"]), exists: yes(p["participantExists"]) || has(p["currentParticipant"]), isRole: yes(p["participantIsAgent"]), role: str(p["participantAgentId"]))
        return QueuedRun.stale(f).map { $0.rawValue.replacingOccurrences(of: "item_", with: "issue_") } ?? "wanted"
    // 4. active-run-watchdog/domain/policy.ts
    case "silenceStartedAt", "silenceAgeMs":
        let m = RunSilence.Moments(lastOutput: date(i["lastOutputAt"]), processStarted: date(i["processStartedAt"]), started: date(i["startedAt"]), created: date(i["createdAt"]))
        if name == "silenceStartedAt" { return out(m.since) }
        return opt(m.age(at: date(a[1])!).map { ($0 * 1000).rounded() })
    case "classifySilenceLevel":
        return RunSilence.level(running: yes(i["isRunningRun"]), age: num(i["silenceAgeMs"]).map { $0 / 1000 }, dismissed: yes(i["dismissedFalsePositive"]), snoozed: yes(i["snoozed"]),
            suspicion: num(i["suspicionThresholdMs"])! / 1000, critical: num(i["criticalThresholdMs"])! / 1000).rawValue
    case "evaluateSuppression":
        func b(_ k: String) -> Bool? { has(i[k]) ? yes(i[k]) : nil }
        return RunSilence.suppression(snoozed: b("snoozedOrContinued"), recoveryOrigin: b("recoveryOriginSource"), blocked: b("blockedSource"), dismissed: b("dismissedFalsePositive"))?.rawValue ?? "none"
    case "isTerminalIssueStatus": return RunSilence.isEnded(try state(a.first))
    case "shouldFoldTerminalSource": return RunSilence.folds(work: try state(i["sourceIssueStatus"]), closedByThisRun: yes(i["hasSameRunTerminalEvidence"]))
    // 5. wake-queue/domain/policy.ts
    case "decidePreDrain":
        var f = ReleasePolicy.PreDrain()
        f.itemPresent = yes(i["issueRowPresent"]); f.runHoldsIt = yes(i["executionRunIdMatchesRun"]); f.workspaceFailed = yes(i["isWorkspaceValidationFailedRun"])
        f.configurationFailed = yes(i["isConfigurationIncompleteFailedRun"]); guard let s = try state(i["issueStatus"]) else { throw Skip("no state") }; f.status = s
        f.hasPerson = yes(i["hasAssigneeUser"]); f.sameRole = yes(i["assigneeAgentMatchesRunAgent"]); f.needsReconciliation = yes(i["legacyExecutionNeedsReconciliation"]); f.stopAcknowledged = yes(i["executionCancellationAcknowledged"])
        switch ReleasePolicy.preDrain(f) { case .released: return "released"; case .blocked(let n): return "blocked:" + n.rawValue; case .proceed: return "proceed" }
    case "decideQueuedCommentAction":
        var f = ReleasePolicy.Words()
        f.hasIds = yes(i["hasQueuedCommentIds"]); f.liveOthers = Int(num(i["liveNonSelfCommentIdsLength"]) ?? 0); f.differ = yes(i["liveCommentIdsDiffer"]); f.ownOnly = yes(i["containedSelfAuthoredComment"]); f.independent = yes(i["preservesIndependentContinuation"])
        switch ReleasePolicy.words(f) { case .cancelEmpty(let s): return "cancel_empty:\(s)"; case .normalize: return "normalize"; case .proceed: return "proceed" }
    case "decideWakeOutcome":
        var f = ReleasePolicy.Agent(); let g = i["agent"] as? J ?? [:], h = i["pauseHold"] as? J ?? [:]
        f.found = yes(g["agentFound"]); f.invokable = yes(g["invokable"]); f.paused = yes(g["paused"]); f.held = yes(h["activePauseHold"]); f.survivesHold = yes(h["treeHoldInteractionWake"])
        switch ReleasePolicy.agent(f) { case .notInvokable: return "fail_not_invokable"; case .deferPause: return "defer_agent_pause"; case .cancelHold: return "cancel_pause_hold"; case .promote: return "promote" }
    case "decideReleaseRecovery":
        var f = ReleasePolicy.Recovery(); let r = i["reviewParticipant"] as? J ?? [:], m = i["immediate"] as? J ?? [:], s = i["shared"] as? J ?? [:]
        f.suppressed = yes(i["suppressImmediateRecovery"]); f.reviewApplies = yes(r["applies"]); f.reviewWasRecovery = yes(r["isExecutionReviewParticipantRecoveryRun"])
        f.immediateApplies = yes(m["applies"]); f.dispositionRepair = yes(m["isDispositionRepairRetry"]); f.explicitBlocker = yes(m["hasExplicitBlockerPath"]); f.workspaceFailed = yes(m["isWorkspaceValidationFailedRun"])
        f.configurationFailed = yes(m["isConfigurationIncompleteFailedRun"]); f.alreadyFailed = yes(m["automaticRecoveryAlreadyFailed"]); f.retryableBeforeWork = yes(m["automaticRecoveryRetryableBeforeProviderWork"]); f.needsExplicit = yes(m["sourceRequiresExplicitRecovery"])
        f.hasPath = yes(s["hasExistingExecutionPath"]); f.hasMonitor = yes(s["hasPersistedMonitor"]); f.held = yes(s["suppressedByPauseHold"]); f.strandedOrigin = yes(s["isStrandedRecoveryOrigin"]); f.rolePresent = yes(s["recoveryAgentPresent"]); f.roleInvokable = yes(s["recoveryAgentInvokable"])
        switch ReleasePolicy.recovery(f) { case .released: return "released"; case .blockedInPlace: return "blocked_recovery_in_place"; case .blocked(let n): return "blocked:" + n.rawValue; case .queueReview: return "queue_review_participant_recovery"; case .queue: return "queue_recovery" }
    case "deriveImmediateRecoveryContextLabels":
        guard let s = try state(a.first) else { throw Skip("no state") }
        return ReleasePolicy.recoveryReason(s).rawValue
    // 6. issue-rewake-throttle.ts
    case "computeIssueRewakeCooldownMs": return RewakeThrottle.cooldown(streak: Int(num(a[0])!)) * 1000
    case "evaluateIssueRewakeThrottle":
        let runs = (i["recentRuns"] as? [J] ?? i["runs"] as? [J] ?? []).map { RewakeThrottle.Sample(id: str($0["id"]) ?? "", succeeded: str($0["status"]) == "succeeded", finishedAt: date($0["finishedAt"]),
            progress: yes($0["progressed"]) || yes($0["hasProgress"]) || (has($0["livenessState"]) && ["advanced", "completed"].contains(str($0["livenessState"]) ?? ""))) }
        switch RewakeThrottle.decide(runs, newInput: yes(i["hasNewInputSinceLastRun"]) || yes(i["hasNewInput"]), now: date(i["now"]) ?? now) {
        case .go(let n): return ["throttle": false, "streak": n] as J
        case .wait(let n, let c, _): return ["throttle": true, "streak": n, "cooldown": c * 1000] as J }
    // 7. provider-quota-reset.ts
    case "parseProviderQuotaClockReset": return out(QuotaReset.parse(str(a[0]) ?? "", now: date(a[1]) ?? now))
    // 8. agent-lifecycle
    case "transition":
        guard let s = RoleState(rawValue: str(a[0]) ?? str(i["phase"]) ?? "") else { throw Skip("no such phase") }
        let c = (a.count > 1 ? str(a[1]) ?? str((a[1] as? J)?["type"]) : nil) ?? ""
        guard let cmd = RoleState.Command(rawValue: c) else { throw Skip("no such command: \(c)") }
        let back = a.count > 2 ? RoleState(rawValue: str(a[2]) ?? str((a[2] as? J)?["resumePhase"]) ?? "") : nil
        switch RoleLifecycle.transition(s, cmd, back: back ?? .ready) { case .success(let n): return n.rawValue; case .failure: return "refused" }
    case "lifecycleVerificationNeedsRetry", "lifecycleFailureMessage":
        guard a.count > 1 else { throw Skip("one argument") }
        guard let stage = RoleFailure.Stage(rawValue: ["verify": "host", "host_verification": "host"][str(i["stage"]) ?? ""] ?? str(i["stage"]) ?? "") else { throw Skip("no such stage: \(str(i["stage"]) ?? "")") }
        let ctx = RoleFailure.Context(stage: stage, phase: RoleState(rawValue: str(i["phase"]) ?? ""), failures: num(i["verificationFailures"]).map { Int($0) } ?? num(i["failures"]).map { Int($0) })
        let e = a[1] as? J ?? [:]
        let error: Error = RoleFailure(rawValue: str(e["code"]) ?? "") ?? CocoaError(.fileNoSuchFile)
        return name == "lifecycleFailureMessage" ? ["words": RoleFailure.message(ctx, error)] as J : RoleFailure.parks(ctx, error)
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
    // 10. anthropic-pricing.ts, 11. budget-live-usage.ts
    case "priceAnthropicReceipt":
        let r = try receipt(i), p = RateCard.priced(r)
        return ["micro": opt(p.knownMicroUsd), "estimated": p.estimated, "rates": opt(p.price?.rates), "version": opt(p.price?.version)] as J
    case "liveRunUsageCostCents": return opt(LiveSpend.microUsd(try receipt(i)).map { $0 / 10_000 })
    case "resolveCacheAdjustedCostUsd", "resolveLedgerCostStatus":
        let r = CostReceipt(complete: true, tokens: nil, microUsd: num(i["costUsd"]).map { Int(($0 * 1e6).rounded()) }, billedMicroUsd: num(i["cacheAdjustedCostUsd"]).map { Int(($0 * 1e6).rounded()) })
        return name == "resolveLedgerCostStatus" ? r.state.rawValue : opt(r.knownMicroUsd)
    // 12. heartbeat.ts, heartbeat/queue.ts
    case "isZombieRun", "filterZombieCoalesceTarget":
        let row = name == "isZombieRun" ? i : i
        guard has(a.first) else { return name == "isZombieRun" ? false : NSNull() }
        guard let s = RunState(rawValue: str(row["status"]) ?? "") else { throw Skip("no such run state") }
        var tracked = false
        let set = (a.count > 1 ? (a[1] as? J)?["__set"] as? [Any] ?? (a[1] as? J)?["__map"] as? [Any] : nil) ?? []
        for x in set { if let k = x as? String ?? (x as? [Any])?.first as? String, k == str(row["id"]) { tracked = true } }
        if a.count > 1, let b = a[1] as? J, b["__function"] != nil { throw Skip("a function as the map of the live") }
        let t = WakeJoin.Target(id: str(row["id"]) ?? "", state: s, tracked: tracked)
        return name == "isZombieRun" ? WakeJoin.isZombie(t) : opt(WakeJoin.standing(t)?.id)
    case "shouldDeferFollowupWakeForSameIssue":
        return WakeJoin.defers(behind: RunState(rawValue: str(i["activeRunStatus"]) ?? ""), sameRole: yes(i["isSameExecutionAgent"]), comment: has(i["wakeCommentId"]), freshSession: yes(i["forceFreshSession"]))
    case "shouldQueueFollowupForRunningIssueWake":
        return WakeJoin.followsUp(reason: try reason(i["wakeReason"] ?? i["reason"]), comment: has(i["wakeCommentId"]), interactionAnswered: has(i["interactionId"]) || yes(i["isResolvedInteraction"]))
    // 13. run-cancellation.ts
    case "requestedRunCancellation":
        let who = str(i["initiator"]) ?? str(i["initiatorType"]) ?? str((i["actor"] as? J)?["type"])
        let c = RunCancellation.requested(by: who.flatMap { RunCancellation.Initiator(rawValue: $0) }, id: str(i["initiatorId"]), message: str(i["source"]) == "queued_message" || yes(i["queuedMessage"]), reason: str(i["reason"]) ?? "", at: now)
        return ["source": c.source.rawValue, "expected": c.expected, "initiator": c.initiator.rawValue] as J
    case "isUnexpectedRunCancellation":
        throw Skip("their row, read by hand")
    // 14. probe-diagnostics.ts
    case "normalizeClaudeLoginUrl": return opt(SafeLoginURL.normalized(str(a.first)))
    case "buildClaudeLoginRequiredHint": return SafeLoginURL.hint(str(a.first))
    // 15. teams frontmatter
    case "parseFrontmatterMarkdown":
        let d = Frontmatter.parse(str(a[0]) ?? "")
        func v(_ x: Frontmatter.Value) -> Any { switch x { case .string(let s): return s; case .number(let n): return n; case .bool(let b): return b; case .null: return NSNull(); case .list(let l): return l.map(v); case .map(let m): return m.mapValues(v) } }
        return ["has": d.hasFrontmatter, "body": d.body, "fields": d.fields.mapValues(v)] as J
    default: return nil
    }
}
