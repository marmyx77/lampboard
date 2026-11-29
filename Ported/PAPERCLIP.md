# Code ported from Paperclip

Paperclip (https://github.com/paperclipai/paperclip), MIT License, Copyright (c)
2025 Paperclip AI. The licence is in `Ported/PAPERCLIP-LICENSE`. Nothing of
Paperclip runs inside LampBoard: a few pure pieces were rewritten in Swift, each
file saying so at its top, and listed here with the source it follows.

| LampBoard file | Paperclip source, at dadbc495 | what changed |
|---|---|---|
| `Sources/LampBoardCore/Registro/SessionHandoff.swift` | `server/src/services/native-runtime/native-session-handoff.ts`, `renderNativeSessionHandoff` | LampBoard's words and commands; a transcript's entries instead of an issue's; the newest entries kept first; no database |
| `Sources/LampBoardCore/Registro/QuotaReset.swift` | `server/src/services/provider-quota-reset.ts`, `parseProviderQuotaClockReset` | Foundation's calendar and time zones instead of `Intl`; the same pattern and rules |
| `Sources/LampBoardCore/Registro/TranscriptTokens.swift` | `packages/adapters/claude-local/src/server/parse.ts`, `createClaudeStreamParser` | its per-message ledger (the largest usage of a message id, counted once) on a transcript's records; four counters apart; calls and context per call |
| `Sources/LampBoardCore/Registro/ClaudeTaskRun.swift` | `packages/adapters/claude-local/src/server/parse.ts`, `createClaudeStreamParser` and `claudeModelUsageTotals` | a finished run read once into the task contract; the cache written kept apart from the input; the per-message ledger (`TranscriptTokens`) only when the result has no per-model one; failures by `RunFailure`; the files written from the tool calls |
| `Sources/LampBoardCore/Registro/RunFailure.swift` | `packages/adapters/claude-local/src/server/parse.ts`, the failure classifiers | one function, one category, in the order their checks exclude each other; the quota's reset read by `QuotaReset` |
| `Sources/LampBoardCore/Registro/RunFailurePatterns.swift` | the same file, its patterns | beside `RunFailure`, which reads them |
| `Sources/LampBoardCore/Teams/Frontmatter.swift` | `packages/teams-catalog/src/frontmatter.ts`, `parseFrontmatterMarkdown` and its YAML reader | a nested block at the indent it is written at; a list at its key's indent; single-quoted strings; flow lists read without JSON |
| `Sources/LampBoardCore/Teams/TeamFormat.swift` | `packages/teams-catalog/src/catalog-builder.ts`, the team checks of `buildCatalogTeam`, `validateLocalReferences`, `resolveTeamReference`, `readSlug` | files handed in, no disk; a role is its folder; no skill catalog; external includes refused; the chart checked for loops and depth; the sidecar is `.lampboard.yaml`, with LampBoard's own rules |
| `Sources/LampBoardCore/Teams/RoleProposal.swift` | `server/src/modules/agent-lifecycle/domain/policy.ts`, `transition`; the fields of `createAgentHireSchema` in `packages/shared/src/validators/agent.ts` | the hire's states only, with «not now» and withdrawn; who may move it checked; a budget in tokens, not cents |
| `Sources/LampBoardCore/Engine/EngineRole.swift` | `server/src/modules/agent-lifecycle/domain/policy.ts`, `transition`, `compatibilityStatus`, `isLifecycleWorkPending`, `assertAgentPurgeAllowed` | the table written out, refusals returned and not thrown |
| `Sources/LampBoardCore/Teams/WakeBrake.swift` | `skipTimerWhenNoActionableWork` of `server/src/services/heartbeat/timer-policy.ts` | a role's waiting wakes, gathered, with a minimum interval; the throttle is beside it |
| `Sources/LampBoardCore/Work/RewakeThrottle.swift` | `server/src/services/issue-rewake-throttle.ts` | the actor is a kind of LampBoard's; progress is what the Registro and the store say a run left |
| `Sources/LampBoardCore/Work/WakeReason.swift` | the sets of reasons of `server/src/services/heartbeat/queue.ts`, `issue-rewake-throttle.ts`, `heartbeat/queued-run-dispatch-order.ts`, `heartbeat/run-state.ts` | one enum with a flag each; LampBoard's own causes added |
| `Sources/LampBoardCore/Work/WakeAdmission.swift` | `server/src/services/heartbeat/queue.ts` (`enqueueWakeup`'s gates, `shouldDeferFollowupWakeForSameIssue`, `shouldQueueFollowupForRunningIssueWake`), `server/src/modules/wake-queue/domain/policy.ts` `decideWakeAdmission`, `server/src/services/heartbeat.ts` `filterZombieCoalesceTarget` | one pure function over facts; what passes is held and not skipped |
| `Sources/LampBoardCore/Work/WakeWords.swift` | the bounds of `server/src/services/heartbeat/run-preparation.ts`; `server/src/modules/wake-queue/domain/context.ts` | messages and a digest's lines in place of a task's comments |
| `Sources/LampBoardCore/Work/NextSession.swift` | `server/src/services/heartbeat/run-state.ts`, `resolveNextSessionState`, `buildExplicitResumeSessionOverride` | params as a value, «not said» as a case |
| `Sources/LampBoardCore/Work/RunCancellation.swift` | `server/src/services/run-cancellation.ts` | a value with a closed source in place of a run's result JSON |
| `Sources/LampBoardCore/Work/QueueLine.swift` | `server/src/services/heartbeat/queued-run-dispatch-order.ts`, `server/src/services/queued-run-dispatch-liveness.ts`, the claim backoff of `heartbeat/queue.ts` | one order by value, replayed; the schedule is a value |
| `Sources/LampBoardCore/Work/ReleasePolicy.swift` | `server/src/modules/wake-queue/domain/policy.ts`, `decidePreDrain`, `decideQueuedCommentAction`, `decideWakeOutcome`, `decideReleaseRecovery`, `deriveImmediateRecoveryContextLabels` | Swift values, the same order of checks |
| `Sources/LampBoardCore/Work/ContinuationPolicy.swift` | `server/src/routes/issues.ts` `queueResolvedInteractionContinuationWakeup`; `server/src/services/decision-wakeup.ts` | a verdict and its words; no chat publications, no native review |
| `Sources/LampDKit/DeliveryDesk.swift` | `server/src/services/question-response-delivery.ts`, its states, lease, fence and budget | the row is made from the Registro's event; a transcript and a process are the proof |
| `Sources/LampBoardCore/Work/RetryPlan.swift` | `server/src/services/heartbeat/retries.ts`, `system-recovery-state.ts`, `execution-recovery-attempt.ts` | the counters read from the chain's own rows; a verdict, nothing scheduled |
| `Sources/LampBoardCore/Teams/AssignedWork.swift` | `server/src/services/recovery/assigned-work-invariant.ts`, `evaluateAssignedWork`; the review finding of `server/src/services/recovery/issue-graph-liveness.ts` | the Registro's open items owned by a role instead of tasks; LampBoard's closed list; a dependency followed through the items given on |

Texts adapted, not code: the five example teams in `Tests/teams/` follow the teams of
Paperclip's catalog (`packages/teams-catalog/catalog/`), with generic names, its own
keys and words removed, and LampBoard's sidecar added. The app carries the same texts
as New project's templates, in `Sources/LampBoardCore/Teams/TeamCatalog.swift`.

Rules taken as rules, not as code (the design is Paperclip's, the code is not):
the status-card fingerprint before a model call (`RegistroDigest`), the closed list
of waiting reasons (`WaitingReason`), the recommended option as the proposal, the
idempotency key on every write.
