# Code ported from Paperclip

Paperclip (https://github.com/paperclipai/paperclip), MIT License, Copyright (c)
2025 Paperclip AI. The licence is in `Ported/PAPERCLIP-LICENSE`. Nothing of
Paperclip runs inside LampBoard: a few pure pieces were rewritten in Swift, each
file saying so at its top, and listed here with the source it follows.

| LampBoard file | Paperclip source, at dadbc495 | what changed |
|---|---|---|
| `Sources/LampBoardCore/Registro/SessionHandoff.swift` | `server/src/services/native-runtime/native-session-handoff.ts`, `renderNativeSessionHandoff` | LampBoard's words and commands; a transcript's entries instead of an issue's; the newest entries kept first; no database |
| `Sources/LampBoardCore/Registro/QuotaReset.swift` | `server/src/services/provider-quota-reset.ts`, `parseProviderQuotaClockReset` | Foundation's calendar and time zones instead of `Intl`; line by line, and a clock with no zone in the caller's; the same pattern and rules |
| `Sources/LampBoardCore/Registro/TranscriptTokens.swift` | `packages/adapters/claude-local/src/server/parse.ts`, `createClaudeStreamParser` | its per-message ledger (the largest usage of a message id, counted once) on a transcript's records; four counters apart; calls and context per call |
| `Sources/LampBoardCore/Registro/ClaudeTaskRun.swift` | `packages/adapters/claude-local/src/server/parse.ts`, `createClaudeStreamParser` and `claudeModelUsageTotals` | a finished run read once into the task contract; the cache written kept apart from the input; the per-message ledger (`TranscriptTokens`) only when the result has no per-model one; failures by `RunFailure`; the files written from the tool calls |
| `Sources/LampBoardCore/Registro/RunFailure.swift` | `packages/adapters/claude-local/src/server/parse.ts`, the failure classifiers; `execute.ts`, `parsedSucceeded` and the order of the codes | one diagnosis with one class; the structured fields before any words; the result's own stops and the session's errors before login, which is first there; stderr and plain output only where the result says nothing |
| `Sources/LampBoardCore/Registro/RunFailurePatterns.swift` | the same file, its patterns; `extractClaudeLoginUrl` | beside `RunFailure`; the corpus's words added; a link only to the provider's own site, its query kept |
| `Sources/LampBoardCore/Run/RunFailureCause.swift` | `server/src/services/heartbeat/run-failure-cause.ts`, `packages/shared/src/run-failure-cause.ts` | Foundation's errors; no database; the typed kind of Claude Code; the provider's status before the family |
| `Sources/LampBoardCore/Run/ClaudeModelGate.swift` | `packages/adapters/claude-local/src/server/cli-capabilities.ts`, `models.ts`, `src/index.ts` (`resolveClaudeModel`) | with no model said none is passed; no update of the CLI |
| `Sources/LampBoardCore/Run/ClaudeStreamReader.swift` | `packages/adapters/claude-local/src/server/parse.ts`, `createClaudeStreamParser` | the cache written apart; the API error and the limit the run ended on; the files written; what is kept is bounded |
| `Sources/LampBoardCore/Run/OutputTail.swift` | `packages/adapter-utils/src/server-utils.ts`, `appendWithByteCap` | bytes trimmed in place; lines split from bytes, an over-long one dropped |
| `Sources/LampBoardCore/Run/SessionId.swift` | `packages/adapters/claude-local/src/server/execute.ts`, the resumable id; `server/src/services/heartbeat/run-state.ts`, `truncateDisplayId`, `isCanonicalSessionIdForAdapter` | two adapters, no session parameters but the id |
| `Sources/LampBoardCore/Run/RunReceipt.swift` | `packages/adapters/claude-local/src/server/parse.ts`, `claudeModelReceipts`; `execute.ts`, `resolveClaudeBillingType`; `packages/adapter-utils/src/api-billing-type.ts` | the cache written apart; the key Claude Code says it used first |
| `Sources/LampBoardCore/Run/SecretRedaction.swift` | `packages/adapter-utils/src/command-redaction.ts` | names found by a walk of the bytes; basic authorization, private keys; the environment's values by name and shape only; home folders not masked |
| `Sources/LampBoardCore/RunLog/RunLogRecord.swift` | `server/src/services/run-log-store.ts`, the record of `append` | a whole line, never over 8 MiB, what it lacks counted; the attempt is the file's |
| `Sources/LampBoardCore/RunLog/RunLogPager.swift` | the same file, `readLocalRange` and the alignment of `read` | a page is records and what they say, both ways; holes, damage and a torn end said |
| `Sources/LampBoardCore/RunLog/RunLogEntry.swift` | `packages/adapters/claude-local/src/ui/parse-stdout.ts`, `parseClaudeStdoutLine` | one shape of entry; the tool's argument in a few words; what nobody reads is nothing |
| `Sources/LampBoardCore/RunLog/RunLive.swift` | `server/src/services/heartbeat-run-runtime-status.ts` | a value a run writes of itself, told by its log's entries; the wait of the log is a phase |
| `Sources/LampBoardCore/RunLog/RunSilence.swift` | `server/src/modules/active-run-watchdog/domain/policy.ts`, `application/use-cases.ts` | five and fifteen minutes; the last wait counts; the person's decisions only |
| `Sources/LampBoardCore/RunLog/QueuedRun.swift` | `server/src/modules/run-dispatch/domain/policy.ts`, `decideQueuedRunStaleness` | an item, a role and a run; the same order and the same twelve codes |
| `Sources/LampDKit/RunLog/RunLogWriter.swift` | `server/src/services/run-log-store.ts`, `server/src/services/heartbeat/run-output.ts` | a file an attempt, held; whole lines cleaned first; a bounded wait for a store that does not write |
| `Sources/LampDKit/RunLog/RunFold.swift` | `server/src/modules/active-run-watchdog/application/use-cases.ts`, `adapters/process.ts` | no process signalled whose identity is not proved; the end injected |
| `Sources/LampDKit/RunLog/RunIdentity.swift` | `server/src/services/controller-process-identity.ts` | boot and namespace apart; the start in the kernel's ticks |
| `Sources/LampBoardCore/Run/SecretScan.swift` | the same, its four patterns of options, assignments and JSON fields | one linear walk: the patterns overflow here on a long run of letters and then match nothing |
| `Sources/LampBoardCore/Run/SignedLinks.swift` | `packages/adapter-utils/src/sigv4-presigned-url.ts` | no change of rules |
| `Sources/LampBoardCore/Registro/ItemRefusal.swift` | `server/src/services/attention-already-closed.ts`, `ui/src/lib/attention-close.ts` | one person: devices and agents instead of users; what was answered said with it; a code for each refusal |
| `Sources/LampBoardCore/Registro/OrderPin.swift` | `ui/src/lib/inboxOrderPin.ts`, `ui/src/hooks/useInboxSortAttention.ts` | keys instead of rows, no children; the timers as a pure clock |
| `Sources/LampBoardCore/Registro/Untrusted.swift` | `server/src/services/recovery/successful-run-handoff.ts`, `fenceUntrustedText`; the session message of `packages/adapter-utils/src/server-utils.ts` | one place for every prompt |
| `Sources/LampBoardCore/Run/UsageCheckpoint.swift` | `packages/adapter-utils/src/usage-checkpoint.ts` | the totals already read are saved, not their records; a pace |
| `Sources/LampDKit/RunEnvironment.swift` | `packages/adapter-utils/src/server-utils.ts`, the strip lists of `runChildProcess` | Claude Code 2.1.332's own variables added; the run's mark |
| `Sources/LampDKit/LiveTaskProcess.swift` | `packages/adapter-utils/src/server-utils.ts`, `runChildProcess` | the run's mark beside its group; a run whose process is gone is over; inactivity for every adapter |
| `Sources/LampDKit/RunProcessTable.swift` | `packages/adapters/codex-local/src/server/process-activity-monitor.ts` | the mark beside the group; one sample a caller asks for |
| `Sources/LampBoardCore/Run/RunActivity.swift` | `packages/adapters/codex-local/src/server/process-activity-monitor.ts`, the comparison | who samples and when is the caller's |
| `Sources/LampBoardCore/Run/RunStopReason.swift` | `server/src/services/heartbeat-stop-metadata.ts` | who asked for a stop is read from the row; no remote targets |
| `Sources/LampBoardCore/Run/RunLiveness.swift`, `Sources/LampBoardCore/Run/RunLivenessWords.swift` | `server/src/services/run-liveness.ts` | items, files and tools in place of comments, documents and products |
| `Sources/LampBoardCore/Run/RunVariables.swift` | `packages/adapters/claude-local/src/server/execute.ts`, `packages/adapter-utils/src/server-utils.ts` (identity keys) | LampBoard's names, no address and no key |
| `Sources/LampBoardCore/Watch/ItemMonitor.swift` | `server/src/services/heartbeat/issue-monitor-deferral.ts`, the monitors of `scheduling.ts` | an item; a due one is said to its caller and starts nothing |
| `Sources/LampBoardCore/Watch/TaskWatchdog.swift` | `packages/adapter-utils/src/server-utils.ts` (`WATCHDOG_DEFAULT_MANDATE`), `server/src/services/task-watchdogs.ts` | items and roles; our words |
| `Sources/LampBoardCore/Run/AuthorizationScan.swift` | `server/src/redaction.ts`, the authorization and bearer scanners | one pass over the units in place of regular expressions |
| `Sources/LampBoardCore/Run/RunPrompt.swift` | `packages/adapter-utils/src/server-utils.ts` (`selectPaperclipPromptSections`) and the sections of claude-local's `execute.ts` | LampBoard's sections |
| `Sources/LampBoardCore/Run/RunGrant.swift` | `packages/adapters/claude-local/src/server/permissions.ts` | granted by the person, not the default |
| `Sources/LampBoardCore/Run/RunConfinement.swift` | `packages/adapter-utils/src/local-process-sandbox.ts`, its filesystem scope | no process namespace, no session, the network left |
| `Sources/LampBoardCore/Run/RunMail.swift` | `packages/adapter-utils/src/acpx-engine/execute.ts` (`summarizeAcpStopActivity`), the steering rules | stream-json input, not an ACP session |
| `Sources/LampDKit/RunScratch.swift` | `server/src/services/run-scratch.ts` | whose it is said by the store; the sweep's place is its caller's |
| `Sources/LampDKit/PoisonedSession.swift` | `packages/adapters/claude-local/src/server/execute.ts`, the poisoned session's file | moved and kept, never deleted |
| `Sources/LampDKit/RunBundle.swift` | `packages/adapters/claude-local/src/server/prompt-cache.ts` | skills copied and not linked |
| `Sources/LampBoardCore/Agents/AgentDescriptor.swift` | `packages/adapter-utils/src/types.ts`, `server/src/adapters/registry.ts`, `ServerAdapterModule` | one value of what an agent takes; what it does not is refused |
| `Sources/LampBoardCore/Agents/AgentSetting.swift` | `packages/adapter-utils/src/types.ts`, `AdapterConfigSchema` | a setting is checked by it; a name not in it is refused |
| `Sources/LampBoardCore/Agents/AgentRegistry.swift` | `server/src/adapters/registry.ts`, the lookups | a value; a folder never takes one of `lampd`'s names |
| `Sources/LampBoardCore/Agents/AgentManifest.swift` | `server/src/adapters/plugin-loader.ts` | a folder and an executable that speaks the contract; no code loaded |
| `Sources/LampBoardCore/Agents/AgentAddress.swift` | `server/src/services/remote-http-endpoint-guard.ts`, `server/src/adapters/http/remote-fetch.ts` | addresses read as bytes; a user in the address refused |
| `Sources/LampBoardCore/Agents/HTTPTaskRun.swift` | `server/src/adapters/http/execute.ts` | the contract in the answer, or only taken; a header from a file |
| `Sources/LampBoardCore/Agents/PlainTaskRun.swift` | `server/src/adapters/process/execute.ts` | a variable that names a secret refused |
| `Sources/LampBoardCore/Agents/RunInactivity.swift` | `packages/adapters/codex-local/src/server/output-inactivity-monitor.ts` | asked for the moment, not armed with a timer; for every agent |
| `Sources/LampBoardCore/Agents/RunToken.swift` | `server/src/agent-auth-jwt.ts` | random, its digest kept; no key to sign with |
| `Sources/LampBoardCore/Agents/WakePayload.swift` | `packages/adapter-utils/src/server-utils.ts`, `normalizePaperclipWakePayload` | the Registro's items; a version |
| `Sources/LampBoardCore/Agents/Codex/CodexModels.swift` | `packages/adapters/codex-local/src/index.ts`, the models, the alias, the efforts | the language alone |
| `Sources/LampBoardCore/Agents/Codex/CodexInvocation.swift` | `packages/adapters/codex-local/src/server/codex-args.ts`; `src/index.ts`, `resolveCodexLocalCliPolicy`; `packages/adapter-utils/src/codex-shell-environment.ts` | the sandbox on unless asked; only a UUID resumed |
| `Sources/LampBoardCore/Agents/Codex/CodexStreamReader.swift` | `packages/adapters/codex-local/src/server/parse.ts`, `createCodexJsonlParser`, `isCodexHarnessCrash` | a line at a time; plain text apart; the last terminal event |
| `Sources/LampBoardCore/Agents/Codex/CodexFailure.swift` | the same file, the classifiers; `execute.ts`, `firstMeaningfulStderrLine`, `stripCodexRolloutNoise` | Codex's own error before its log, never the agent's words; 0.153.2's sentences |
| `Sources/LampBoardCore/Agents/Codex/CodexTaskRun.swift` | `packages/adapters/codex-local/src/server/execute.ts`, `toResult` | a completed turn is a success whatever the exit |
| `Sources/LampBoardCore/Agents/Codex/CodexFallback.swift` | `server/src/services/heartbeat/retries.ts`, `resolveCodexTransientFallbackMode`; `packages/adapters/codex-local/src/server/execute.ts`, `buildCodexTransientHandoffNote` | read from the run's own lane and attempt; the note in LampBoard's words |
| `Sources/LampBoardCore/RunLog/RunLogEntry+Codex.swift` | `packages/adapters/codex-local/src/ui/parse-stdout.ts`, `parseCodexStdoutLine` | one shape of entry; an answer without its command |
| `Sources/LampBoardCore/Agents/Codex/CodexQuota.swift` | `packages/adapters/codex-local/src/server/quota.ts`, `mapCodexRpcQuota` and the frames | the app-server alone; the person's address not read |
| `Sources/LampBoardCore/Agents/ClaudeModels.swift` | `packages/adapters/claude-local/src/server/model-order.ts`, `src/index.ts` | the list alone, not the API's |
| `Sources/LampDKit/Agents/CodexQuotaProbe.swift` | `packages/adapters/codex-local/src/server/quota.ts`, `CodexRpcClient` | one thread that waits; no fallback to the web |
| `Sources/LampDKit/Agents/AgentProbe.swift` | `server/src/adapters/process/test.ts`, `server/src/adapters/http/test.ts` | the run's own rules; what was answered in no check |
| `Sources/LampDKit/Agents/ProcessAgent.swift` | `server/src/adapters/process/execute.ts` | the instructions on standard input |
| `Sources/LampDKit/Agents/HTTPAgent.swift` | `server/src/adapters/http/execute.ts`, `remote-fetch.ts`, `server/src/services/remote-http-fetch.ts` | the request is the system's `curl`, a process of the run |
| `Sources/LampDKit/Agents/CodexAgent.swift` | `packages/adapters/codex-local/src/server/execute.ts` | the person's own home, never a copy |
| `Sources/LampBoardCore/Teams/Frontmatter.swift` | `packages/teams-catalog/src/frontmatter.ts`, `parseFrontmatterMarkdown` and its YAML reader | a nested block at the indent it is written at; a list at its key's indent; single-quoted strings; flow lists read without JSON |
| `Sources/LampBoardCore/Teams/TeamFormat.swift` | `packages/teams-catalog/src/catalog-builder.ts`, the team checks of `buildCatalogTeam`, `validateLocalReferences`, `resolveTeamReference`, `readSlug` | files handed in, no disk; a role is its folder; no skill catalog; external includes refused; the chart checked for loops and depth; the sidecar is `.lampboard.yaml`, with LampBoard's own rules |
| `Sources/LampBoardCore/Teams/RoleProposal.swift` | `server/src/modules/agent-lifecycle/domain/policy.ts`, `transition`; the fields of `createAgentHireSchema` in `packages/shared/src/validators/agent.ts` | the hire's states only, with «not now» and withdrawn; who may move it checked; a budget in tokens, not cents |
| `Sources/LampBoardCore/Engine/EngineRole.swift` | `server/src/modules/agent-lifecycle/domain/policy.ts`, `transition`, `compatibilityStatus`, `isLifecycleWorkPending`, `assertAgentPurgeAllowed` | the table written out, refusals returned and not thrown |
| `Sources/LampBoardCore/Teams/WakeBrake.swift` | `skipTimerWhenNoActionableWork` of `server/src/services/heartbeat/timer-policy.ts` | a role's waiting wakes, gathered, with a minimum interval; the throttle is beside it |
| `Sources/LampBoardCore/Work/RewakeThrottle.swift` | `server/src/services/issue-rewake-throttle.ts` | the actor is a kind of LampBoard's; progress is what the Registro and the store say a run left |
| `Sources/LampBoardCore/Work/WakeReason.swift` | the sets of reasons of `server/src/services/heartbeat/queue.ts`, `issue-rewake-throttle.ts`, `heartbeat/queued-run-dispatch-order.ts`, `heartbeat/run-state.ts` | one enum with a flag each; LampBoard's own causes added |
| `Sources/LampBoardCore/Work/WakeAdmission.swift` | `server/src/services/heartbeat/queue.ts` (`enqueueWakeup`'s gates, `shouldDeferFollowupWakeForSameIssue`, `shouldQueueFollowupForRunningIssueWake`), `server/src/modules/wake-queue/domain/policy.ts` `decideWakeAdmission`, `server/src/services/heartbeat.ts` `filterZombieCoalesceTarget` | one pure function over facts; what passes is held and not skipped |
| `Sources/LampBoardCore/Work/WakeWords.swift` | the bounds of `server/src/services/heartbeat/run-preparation.ts`; `server/src/modules/wake-queue/domain/context.ts` | messages and a digest's lines in place of a task's comments |
| `Sources/LampBoardCore/Work/Checkout.swift` | `server/src/services/issues.ts`, `checkout`; `server/src/services/heartbeat.ts`, `shouldAutoCheckoutIssueForWake`, `resolvedInteractionCheckoutExpectedStatuses` | one lock where they keep two; one pure answer over what its own transaction read |
| `Sources/LampBoardCore/Work/NextSession.swift` | `server/src/services/heartbeat/run-state.ts`, `resolveNextSessionState`, `buildExplicitResumeSessionOverride` | params as a value, «not said» as a case |
| `Sources/LampBoardCore/Work/RunCancellation.swift` | `server/src/services/run-cancellation.ts` | a value with a closed source in place of a run's result JSON |
| `Sources/LampBoardCore/Work/QueueLine.swift` | `server/src/services/heartbeat/queued-run-dispatch-order.ts`, `server/src/services/queued-run-dispatch-liveness.ts`, the claim backoff of `heartbeat/queue.ts` | one order by value, replayed; the schedule is a value |
| `Sources/LampBoardCore/Work/ReleasePolicy.swift` | `server/src/modules/wake-queue/domain/policy.ts`, `decidePreDrain`, `decideQueuedCommentAction`, `decideWakeOutcome`, `decideReleaseRecovery`, `deriveImmediateRecoveryContextLabels` | Swift values, the same order of checks |
| `Sources/LampBoardCore/Work/ContinuationPolicy.swift` | `server/src/routes/issues.ts` `queueResolvedInteractionContinuationWakeup`; `server/src/services/decision-wakeup.ts` | a verdict and its words; no chat publications, no native review |
| `Sources/LampDKit/DeliveryDesk.swift` | `server/src/services/question-response-delivery.ts`, its states, lease, fence and budget | the row is made from the Registro's event; a transcript and a process are the proof |
| `Sources/LampBoardCore/Work/RetryPlan.swift` | `server/src/services/heartbeat/retries.ts`, `system-recovery-state.ts`, `execution-recovery-attempt.ts` | the counters read from the chain's own rows; a verdict, nothing scheduled |
| `Sources/LampBoardCore/Work/RetryAllowance.swift` | `server/src/services/recovery/assigned-work-invariant.ts` `continuationAllowance`; `task-automatic-attempts.ts`; the sweep's repairs a minute | every automatic start is counted, whatever asks; the hour's cap waits |
| `Sources/LampBoardCore/Work/RetryBrake.swift` | `server/src/services/recovery/automatic-run-brake.ts` | one value for the machine; every run that is nobody's word is automatic; an unreachable provider in place of a sandbox's refusal |
| `Sources/LampBoardCore/Work/RetryGate.swift` | `server/src/modules/run-dispatch/domain/policy.ts`, `decideScheduledRetryGate` | one list of facts; what passes is told from what does not |
| `Sources/LampBoardCore/Work/RetryAsk.swift` | `server/src/services/task-retry.ts`, `agent-task-retry.ts` | a pure decision; the receipt and its run are one write |
| `Sources/LampBoardCore/Work/Concurrency.swift` | `server/src/modules/execution-admission/domain/policy.ts` | scopes of one person's machine |
| `Sources/LampBoardCore/Limits/AccountLimit.swift` | `server/src/services/native-runtime/native-startup-retry.ts`, `provider-quota-reset.ts` | the runs of an account; a window with no reset comes back; a model's limit is its own |
| `Sources/LampBoardCore/Limits/LimitResume.swift` | `server/src/services/native-runtime/provider-limit-resume.ts` | a pure decision over facts |
| `Sources/LampBoardCore/Limits/LimitCard.swift` | `server/src/services/attention-provider-limits.ts` | the episode is the item's identity; one person |
| `Sources/LampBoardCore/Teams/AssignedWork.swift` | `server/src/services/recovery/assigned-work-invariant.ts`, `evaluateAssignedWork`; the review finding of `server/src/services/recovery/issue-graph-liveness.ts` | the Registro's open items owned by a role instead of tasks; LampBoard's closed list; a dependency followed through the items given on |
| `Sources/LampBoardCore/Registro/ItemAudit.swift` | `server/src/services/issue-thread-interactions.ts`, the created and resolved dimensions it sends to telemetry | read off the Registro's events by a replay, sent nowhere; its continuation policy, target type, created and skipped task counts, resolver alias and company scope are not carried, there being no such things here; the closing reasons are LampBoard's; a thing left by a rule is never a «no» |
| `Sources/LampBoardCore/Manual/AgentManual.swift` | `packages/adapter-utils/src/server-utils.ts`, `resolveLegacyPaperclipDesiredSkillNames` and `buildRuntimeMountedSkillSnapshot` | one operational skill; no catalog and no per-agent store yet; the host's skills listed, never synced |
| `Sources/LampBoardCore/Requests/RequestShape.swift`, `RequestPayload.swift`, `RequestReader.swift` | `packages/shared/src/validators/issue.ts`, the five interaction payloads and `createIssueThreadInteractionSchema` | one form of a question set, never two to compare; a field that is not one refused at writing; web addresses only; no target, tool action, secret proposal or quality review; only the person resolves |
| `Sources/LampBoardCore/Requests/RequestResponse.swift` | `server/src/services/issue-thread-interactions.ts`, `normalizeQuestionAnswers`, `resolveSelectedCheckboxConfirmationOptions`, `resolveRequestItemVerdictSubmissions`, `resolveSelectedSuggestedTasks` | every reason told at once; a written answer's own rule here, its pattern elsewhere; a verdict says the device and the moment |
| `Sources/LampBoardCore/Requests/RequestWords.swift` | `server/src/services/question-response-delivery.ts`, `formatQuestionResponseSummary`; the checkbox lines of `packages/adapter-utils/src/server-utils.ts` | a question with no answer is said; ids beside the labels |
| `Sources/LampBoardCore/Decisions/Decision.swift`, `DecisionReader.swift` | `packages/shared/src/validators/decision.ts` | an item of the Registro for an issue, a role of its project for an agent; one person decides |
| `Sources/LampDKit/Decisions/DecisionSigning.swift` | `server/src/services/decision-signing.ts` | the key in lampd's state folder |
| `Sources/LampDKit/Decisions/DecisionDesk.swift`, `DecisionDesk+Run.swift`, `DecisionEffects.swift`, `BundleCommand.swift` | `server/src/services/decisions.ts`, `decision-effect-recovery.ts` | an effect is one transaction with its rows, its lines and its outcome; no members; strict past its own earlier effects |
| `Sources/LampDKit/Decisions/DecisionDesk+Expiry.swift` | `server/src/services/decision-expiry.ts`, `decision-targets.ts` | a look of the round in pages, no queue of hints |
| `Sources/LampDKit/Requests/PlanReview.swift` | `server/src/services/native-runtime/native-plan-review-card.ts` | a plan is a file; whose a version is, read from what it was when each run began and ended |
| `Sources/LampBoardCore/Requests/ResolverPolicy.swift` | `server/src/services/issue-thread-interaction-resolution.ts`, `resolveInteractionPolicy` of `issue-thread-interactions.ts` | a role for an agent, the person for a user; the person's where nobody says |
| `Sources/LampDKit/Requests/RequestDesk+Withdraw.swift`, `RequestDesk+Stale.swift` | `server/src/services/issue-thread-interactions.ts` | a decision at work for a linked action; words on an item, never a session's |
| `Sources/LampDKit/Requests/RequestDesk+Word.swift` | `server/src/services/confirmation-comment-resolution.ts` | a word on the item by its id |
| `Sources/LampBoardCore/Requests/Multiline.swift` | `packages/shared/src/validators/text.ts` | none |
| `Sources/LampDKit/Requests/RequestDesk+Again.swift` | `server/src/services/approvals.ts`, `resubmit` | the same item, its words in its conversation |
| `Sources/LampBoardCore/Requests/ItemTarget.swift` | `packages/shared/src/validators/issue.ts`, `requestConfirmationTargetSchema` | a file, a commit, a page or a named thing; a document and an attachment of an issue there |
| `Sources/LampDKit/Requests/RequestDesk+Target.swift` | `server/src/services/issue-thread-interactions.ts`, `assertRequestConfirmationTargetIsCurrent`, `expireStaleRequestConfirmationTarget`, `buildStaleTargetResult`, `withAcceptanceReadiness` | versions read by `lampd`; readiness is the run's end, where theirs is its workspace's sync |
| `Sources/LampBoardCore/Requests/RequestStanding.swift` | `server/src/services/issue-question-context.ts`, `historicalQuestionCondition` and `activeIssueInteractionCondition`; the terminal rule of `issue-thread-interactions.ts` | newer direction is the person's word on the item (D196); within one second the file's order says which came first; what a task's end closes is Expired and opens again |
| `Sources/LampBoardCore/Requests/QuestionPattern.swift` | `ui/src/components/task-chat/question-validation-pattern.ts`, `matchSafeQuestionValidationPattern` | the same subset and rules, on UTF-16 units as theirs |
| `Sources/LampDKit/Requests/PatternChild.swift` | `server/src/services/question-pattern-validation.ts` | a process of `lampd` instead of a worker thread; the same second and the same four at once |
| `Sources/LampBoardCore/Products/ProductDraft.swift` | `packages/shared/src/validators/work-product.ts` and `workspace-file-resource.ts` | a folder on its machine instead of workspace and task ids; the review read from the state; a path out of its folder refused at writing |
| `Sources/LampDKit/Products/ProductDeliver.swift` | `skills/paperclip/scripts`, the upload helper of a deliverable | no upload: a file of the folder, summed and written in one transaction; one a bytes on an item, whatever the run |
| `Sources/LampBoardCore/Products/MarkdownProduct.swift` | `packages/shared/src/markdown-work-products.ts` | a file of this machine, its type its name's |
| `Sources/LampDKit/Products/ProductReview.swift` | `server/src/services/artifact-review-documents.ts` | a revision is bytes kept by their sum; a comment is the person's word on the item |
| `Sources/LampBoardCore/Products/LiveProduct.swift` | `server/src/services/work-products.ts`, the pull request and the runtime service | one machine; a service is what answers at its own port |
| `Sources/LampBoardCore/Products/DiffTotals.swift` | `server/src/services/work-products.ts`, the diff summary | read from git's count, not from an event or a provider |
| `Sources/LampDKit/Products/ProductDesk.swift` | `server/src/services/work-products.ts`, create, update and list | no telemetry, no workspaces table; the end of a run writes too |
| `Sources/LampBoardCore/Wakes/StopClassifier.swift` | `server/src/services/task-watchdogs.ts`, `classifyTaskWatchdogSubtree` | no companies; the depth found by walking; the fingerprint byte for byte |
| `Sources/LampBoardCore/Wakes/RunContinuation.swift` | `server/src/services/recovery/run-liveness-continuations.ts`, `decideRunLivenessContinuation` | a role instead of an agent; its words |
| `Sources/LampBoardCore/Wakes/WakePrompt.swift` | `packages/adapter-utils/src/server-utils.ts`, `selectPaperclipPromptSections`, `selectPaperclipTaskMarkdown`, `hydrateFreshSessionHandoff` and the ownership rules of `renderPaperclipWakePrompt` | words and items of a task instead of an issue's thread; plain lines instead of its JSON; every quoted text fenced |
| `Sources/LampBoardCore/Wakes/RecoveryWords.swift` | `packages/adapter-utils/src/server-utils.ts`, the recovery contract of `renderPaperclipWakePrompt` | LampBoard's words and verbs |
| `Sources/LampBoardCore/Registro/RuleStats.swift` | `server/src/services/decisions.ts`, `stats` | off the items as they stand; what a reversal is: undone, or answered against the proposal |
| `Sources/LampBoardCore/Costs/RateCard.swift` | `server/src/services/anthropic-pricing.ts`, `codex-pricing.ts` | integers of a millionth of a dollar; the input without the cache written; a plan's list value by the same cards |
| `Sources/LampBoardCore/Costs/CostReceipt.swift` | `packages/adapter-utils` (`AdapterUsageCheckpoint`), `resolveLedgerCostStatus`, `resolveCacheAdjustedCostUsd` | the cache written apart; a split that does not add up is not used |
| `Sources/LampBoardCore/Costs/LiveSpend.swift` | `server/src/services/budget-live-usage.ts`, `knownRunCostCents` | tokens beside the dollars |
| `Sources/LampBoardCore/Costs/RunAccount.swift` | `server/src/services/run-cost-accounting.ts`, `usage-receipts.ts`, `accounting-corrections.ts` | one pure reading of every receipt in place of an order of writes |
| `Sources/LampBoardCore/Costs/CostRange.swift` | `server/src/services/cost-date-range.ts`, `parseCostDateRange` of `routes/costs.ts` | the person's month, not the UTC one |
| `Sources/LampBoardCore/Costs/CostReport.swift` | `server/src/services/costs.ts`, `cost-data-quality.ts` | four counters; a plan's worth beside what is owed |
| `Sources/LampBoardCore/Costs/BudgetPolicy.swift` | `server/src/services/budgets.ts`, `budget-exposure.ts`, `budget-reservations.ts` | tokens, owed, worth or percent; the hold read, not stored |
| `Sources/LampBoardCore/Costs/BudgetClaim.swift` | `server/src/services/budget-resume-continuation.ts`, `heartbeat/budget-cancellation.ts` | one row for a stop and its going on |
| `Sources/LampBoardCore/Costs/QuotaRow.swift` | `packages/adapters/claude-local/src/server/quota.ts`, `packages/adapters/codex-local/src/server/quota.ts` | an answer in hand read; nothing asked |

Texts adapted, not code: the five example teams in `Tests/teams/` follow the teams of
Paperclip's catalog (`packages/teams-catalog/catalog/`), with generic names, its own
keys and words removed, and LampBoard's sidecar added. The app carries the same texts
as New project's templates, in `Sources/LampBoardCore/Teams/TeamCatalog.swift`.
| `Sources/LampBoardCore/Probe/ProbeEnvironment.swift` | `packages/adapters/claude-local/src/server/probe-env.ts`, `buildLocalAdapterTestProbeEnv` | no Windows interpreter; relative folders of the PATH skipped; what a program needs to start named on the trusted side |
| `Sources/LampBoardCore/Probe/ProbeDiagnostics.swift` | `packages/adapters/claude-local/src/server/probe-diagnostics.ts` and `extractClaudeLoginUrl` of `parse.ts` | the log line returned, not printed; a host written with an escape refused |
| `Sources/LampBoardCore/Probe/EnvironmentTest.swift` | `packages/adapter-utils/src/types.ts` (`AdapterEnvironmentCheck`, `AdapterEnvironmentTestResult`) and `summarizeStatus`, the version comparison of `cli-capabilities.ts` | one check type for every agent |
| `Sources/LampBoardCore/Probe/ClaudeEnvironmentTest.swift` | `packages/adapters/claude-local/src/server/test.ts`, `resolveClaudeModel` of `src/index.ts`, `minimumClaudeCliVersionForModel` of `cli-capabilities.ts` | pure parts; no sandbox, no remote, no ACP; no permission flag on the hello |
| `Sources/LampBoardCore/Probe/CodexEnvironmentTest.swift` | `packages/adapters/codex-local/src/server/test.ts`, `cli-version.ts`, `parse.ts` and `src/index.ts` (floors, retirements) | the sign-in file looked for, never opened; no key written to a file; nothing the agent printed in a check; the hello read-only |
| `Sources/LampBoardCore/Probe/OpenCodeEnvironmentTest.swift` | `packages/adapters/opencode-local/src/server/test.ts` and `parse.ts` | nothing the agent printed in a check; a role with no model runs its own default |
| `Sources/LampDKit/RoleProbe.swift` | `packages/adapters/claude-local/src/server/test.ts`, `codex-local` and `opencode-local`'s (`testEnvironment`, the order of the checks) | one probe for the local agents; an error thrown by the start is a check, by its type |
| `Sources/LampBoardCore/Lifecycle/RoleLifecycle.swift` | `server/src/modules/agent-lifecycle/domain/policy.ts`, `compatibilityStatus`, `assertAgentPurgeAllowed` | over the contract's table (`RoleState`) |
| `Sources/LampBoardCore/Lifecycle/RoleStanding.swift` | `server/src/modules/agent-lifecycle/adapters/postgres.ts`, `changeLockedAgent`, `applyAgentPolicyHoldsInTransaction` | a value changed into another; STOP and a project's stop read where they are, never stored |
| `Sources/LampBoardCore/Lifecycle/RoleWork.swift` | `server/src/modules/agent-lifecycle/adapters/postgres.ts`, `createLifecycleStore`, the rechecks and the lease's release | values in place of conditional updates; plugins as required steps |
| `Sources/LampBoardCore/Lifecycle/RoleWorker.swift` | `server/src/modules/agent-lifecycle/application/worker.ts`, `ports.ts` | a pass in place of a running service; which phases a pass may take said by its caller |
| `Sources/LampBoardCore/Lifecycle/RoleFailure.swift` | `server/src/modules/agent-lifecycle/application/failure.ts` and `assertHarnessTestPassed` of `server/src/services/agent-harness-verification.ts` | an enumeration in place of strings; no managed connections, plugins or remote runner |
| `Sources/LampBoardCore/Teams/RoleChain.swift` | `server/src/services/agents.ts` (the tree, the chain of command), `agent-invokability.ts`, `packages/shared/src/agent-eligibility.ts`, `getAgentOrgChainHealth` | over a team's roles |
| `Sources/LampBoardCore/Teams/RoleBundle.swift` · `Sources/LampDKit/RoleFiles.swift` | `server/src/services/agent-instructions.ts`, `agent-instruction-files.ts`, `ui/src/pages/agent-detail/instruction-file-date.ts` | the role's folder is the only root; a link on the way refused in reading too |
| `Sources/LampBoardCore/Teams/ProjectGoal.swift` | `server/src/services/goals.ts`, `packages/shared/src/runner-goal.ts` (the bounds) | one measurable goal a project, no hierarchy |
| `Sources/LampBoardCore/Teams/RoleProposal+Payload.swift` | `packages/shared/src/validators/agent.ts`, `createAgentHireSchema`, and the hire's fingerprint of `server/src/routes/agents.ts` | a role of a team; the same words are the same proposal whoever says them |
| `Sources/LampBoardCore/Teams/RoleTemplate.swift` | `skills/paperclip-create-agent/references/agents/*.md`, `baseline-role-guide.md`, `server/src/onboarding-assets/default/AGENTS.md` | a role of a project; what it is told of the person added |
| `Sources/LampDKit/RoleHireDesk.swift` | `server/src/modules/agent-lifecycle/adapters/approvals.ts`, `server/src/services/approvals.ts` | the approval is the Registro's answer; a failure opens the item again |
| `Sources/LampDKit/RoleProof.swift` | `server/src/services/agent-harness-verification.ts`, `harnessVerificationDigest` | one machine; the sign-in file by its time and size |

| `Sources/LampBoardCore/Teams/RoleEligibility.swift` | `packages/shared/src/agent-eligibility.ts`, `server/src/services/agent-assignability.ts`, `agent-invokability.ts` | a team's roles; a life that cannot be read is the unknown status |
| `Sources/LampBoardCore/Teams/RoleAssignment.swift` | `server/src/routes/issues.ts` (`assertNoAgentDelegationCycle`, `normalizeIssueAssigneeAgentReference`), `server/src/services/authorization.ts` (the scope of an assignment) | the Registro's items; a role's scope is those below it and its manager unless the person says |
| `Sources/LampBoardCore/Teams/RoleInteraction.swift` | `server/src/services/agent-interaction-policy.ts`, `packages/shared/src/agent-interaction-permissions.ts` | seven of eleven: an agent configures no role, and an item has no mentions |
| `Sources/LampBoardCore/Teams/AssignmentWake.swift` | `server/src/services/issue-assignment-wakeup.ts`, and what recovery says of a held assignee | pure; the wake is the waker's |
| `Sources/LampBoardCore/Teams/GiveSuggestion.swift` | `ui/src/lib/assignees.ts` | an item's owner, conversation and gifts; one person |
| `Sources/LampBoardCore/Teams/RoleNames.swift` | `server/src/lib/agent-records.ts` (`deduplicateAgentName`), `packages/shared/src/validators/text.ts` | the folder's name is the collision; no clock's number |
| `Sources/LampBoardCore/Teams/RoleRoster.swift` | `ui/src/lib/agent-order.ts`, `duplicate-agent-payload.ts`, `agent-roster-filters.ts`, `ui/src/components/AgentLifecycleStatus.tsx` | a loop stands after the others; a copy is a draft |
| `Sources/LampBoardCore/Teams/TeamRevision.swift` | `server/src/lib/agent-records.ts` (`diffConfigSnapshot`), `ui/src/pages/agent-detail/AgentHistoryDialog.tsx` (`revisionSummary`) | the team's files are the configuration |
| `Sources/LampDKit/Roles/TeamDesk.swift` · `TeamSaves.swift` | `server/src/lib/agent-configuration-revision.ts`, `server/src/services/agent-instruction-revisions.ts`, `server/src/modules/agent-lifecycle/adapters/configuration.ts` | files on the disk; every content kept; a row before and after the files |
| `Sources/LampDKit/Roles/TeamEdits.swift` | `server/src/services/agent-instruction-working-copies.ts` | the edit is on the disk; kept or put back |
| `Sources/LampDKit/Roles/RoleHiredHook.swift` | `server/src/services/hire-hook.ts` | the person's program, on its standard input |
| `Sources/LampDKit/Roles/RolePurge.swift` | `server/src/services/agent-deletion.ts` | what was spent, and so its runs, is never taken away |
| `Sources/LampDKit/Roles/RoleTrial.swift` | `server/src/routes/agents.ts` (`test-environment`), `ui/src/lib/agent-setup-fields.ts` | over a saved role or the team's own settings; nothing kept |
| `Sources/LampDKit/Roles/RoleDrafts.swift` | `server/src/modules/agent-lifecycle/index.ts` (`setupOnly`, `setupAgentId`) | a row and no role; finishing is a proposal and its yes |
The agents' manual (`docs/09-registro-for-agents.md`): its contract, its table of kinds and
its rules on asking, verifying writes, watching and style follow `skills/paperclip/SKILL.md`,
in LampBoard's words and for LampBoard's commands.

The scenarios of `Scripts/eval-manual.py` follow `evals/promptfoo/tests/core.yaml`,
`governance.yaml` and `release-gates.yaml`: the thirteen, without the gateway's and the
memory's, each judged on LampBoard's own files instead of the model's words.

Rules taken as rules, not as code (the design is Paperclip's, the code is not):
the status-card fingerprint before a model call (`RegistroDigest`), the closed list
of waiting reasons (`WaitingReason`), the recommended option as the proposal, the
idempotency key on every write.
