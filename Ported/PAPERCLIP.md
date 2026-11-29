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
| `Sources/LampBoardCore/Teams/WakeBrake.swift` | `server/src/services/issue-rewake-throttle.ts`, `computeIssueRewakeCooldownMs` and `evaluateIssueRewakeThrottle`; `skipTimerWhenNoActionableWork` of `server/src/services/heartbeat/timer-policy.ts` | a director's wakes instead of an issue's; no work is an empty digest or the same fingerprint; coalescing, gathering and a minimum interval in a ledger; every skip kept with its reason |
| `Sources/LampBoardCore/Teams/AssignedWork.swift` | `server/src/services/recovery/assigned-work-invariant.ts`, `evaluateAssignedWork`; the review finding of `server/src/services/recovery/issue-graph-liveness.ts` | the Registro's open items owned by a role instead of tasks; LampBoard's closed list; a dependency followed through the items given on |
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

Rules taken as rules, not as code (the design is Paperclip's, the code is not):
the status-card fingerprint before a model call (`RegistroDigest`), the closed list
of waiting reasons (`WaitingReason`), the recommended option as the proposal, the
idempotency key on every write.
