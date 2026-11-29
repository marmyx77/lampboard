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
| `Sources/LampBoardCore/Teams/WakeBrake.swift` | `server/src/services/issue-rewake-throttle.ts`, `computeIssueRewakeCooldownMs` and `evaluateIssueRewakeThrottle`; `skipTimerWhenNoActionableWork` of `server/src/services/heartbeat/timer-policy.ts` | a director's wakes instead of an issue's; no work is an empty digest or the same fingerprint; coalescing, gathering and a minimum interval in a ledger; every skip kept with its reason |
| `Sources/LampBoardCore/Teams/AssignedWork.swift` | `server/src/services/recovery/assigned-work-invariant.ts`, `evaluateAssignedWork`; the review finding of `server/src/services/recovery/issue-graph-liveness.ts` | the Registro's open items owned by a role instead of tasks; LampBoard's closed list; a dependency followed through the items given on |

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

Rules taken as rules, not as code (the design is Paperclip's, the code is not):
the status-card fingerprint before a model call (`RegistroDigest`), the closed list
of waiting reasons (`WaitingReason`), the recommended option as the proposal, the
idempotency key on every write.
