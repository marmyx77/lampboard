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
| `Sources/LampBoardCore/Teams/Frontmatter.swift` | `packages/teams-catalog/src/frontmatter.ts`, `parseFrontmatterMarkdown` and its YAML reader | a nested block at the indent it is written at; a list at its key's indent; single-quoted strings; flow lists read without JSON |
| `Sources/LampBoardCore/Teams/TeamFormat.swift` | `packages/teams-catalog/src/catalog-builder.ts`, the team checks of `buildCatalogTeam`, `validateLocalReferences`, `resolveTeamReference`, `readSlug` | files handed in, no disk; a role is its folder; no skill catalog; external includes refused; the chart checked for loops and depth; the sidecar is `.lampboard.yaml`, with LampBoard's own rules |
| `Sources/LampBoardCore/Teams/RoleProposal.swift` | `server/src/modules/agent-lifecycle/domain/policy.ts`, `transition`; the fields of `createAgentHireSchema` in `packages/shared/src/validators/agent.ts` | the hire's states only, with «not now» and withdrawn; who may move it checked; a budget in tokens, not cents |
| `Sources/LampBoardCore/Engine/EngineRole.swift` | `server/src/modules/agent-lifecycle/domain/policy.ts`, `transition`, `compatibilityStatus`, `isLifecycleWorkPending`, `assertAgentPurgeAllowed` | the table written out, refusals returned and not thrown |
| `Sources/LampBoardCore/Teams/WakeBrake.swift` | `server/src/services/issue-rewake-throttle.ts`, `computeIssueRewakeCooldownMs` and `evaluateIssueRewakeThrottle`; `skipTimerWhenNoActionableWork` of `server/src/services/heartbeat/timer-policy.ts` | a director's wakes instead of an issue's; no work is an empty digest or the same fingerprint; coalescing, gathering and a minimum interval in a ledger; every skip kept with its reason |
| `Sources/LampBoardCore/Teams/AssignedWork.swift` | `server/src/services/recovery/assigned-work-invariant.ts`, `evaluateAssignedWork`; the review finding of `server/src/services/recovery/issue-graph-liveness.ts` | the Registro's open items owned by a role instead of tasks; LampBoard's closed list; a dependency followed through the items given on |

Texts adapted, not code: the five example teams in `Tests/teams/` follow the teams of
Paperclip's catalog (`packages/teams-catalog/catalog/`), with generic names, its own
keys and words removed, and LampBoard's sidecar added. The app carries the same texts
as New project's templates, in `Sources/LampBoardCore/Teams/TeamCatalog.swift`.

Rules taken as rules, not as code (the design is Paperclip's, the code is not):
the status-card fingerprint before a model call (`RegistroDigest`), the closed list
of waiting reasons (`WaitingReason`), the recommended option as the proposal, the
idempotency key on every write.
