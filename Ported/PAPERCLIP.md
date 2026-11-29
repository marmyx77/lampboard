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
| `Sources/LampBoardCore/Registro/ItemAudit.swift` | `server/src/services/issue-thread-interactions.ts`, the created and resolved dimensions it sends to telemetry | read off the Registro's events by a replay, sent nowhere; its continuation policy, target type, created and skipped task counts, resolver alias and company scope are not carried, there being no such things here; the closing reasons are LampBoard's; a thing left by a rule is never a «no» |
| `Sources/LampBoardCore/Manual/AgentManual.swift` | `packages/adapter-utils/src/server-utils.ts`, `resolveLegacyPaperclipDesiredSkillNames` and `buildRuntimeMountedSkillSnapshot` | one operational skill; no catalog and no per-agent store yet; the host's skills listed, never synced |
| `Sources/LampBoardCore/Requests/RequestShape.swift`, `RequestPayload.swift`, `RequestReader.swift` | `packages/shared/src/validators/issue.ts`, the five interaction payloads and `createIssueThreadInteractionSchema` | one form of a question set, never two to compare; a field that is not one refused at writing; web addresses only; no target, tool action, secret proposal or quality review; only the person resolves |
| `Sources/LampBoardCore/Requests/RequestResponse.swift` | `server/src/services/issue-thread-interactions.ts`, `normalizeQuestionAnswers`, `resolveSelectedCheckboxConfirmationOptions`, `resolveRequestItemVerdictSubmissions`, `resolveSelectedSuggestedTasks` | every reason told at once; a written answer's own rule here, its pattern elsewhere; a verdict says the device and the moment |
| `Sources/LampBoardCore/Requests/RequestWords.swift` | `server/src/services/question-response-delivery.ts`, `formatQuestionResponseSummary`; the checkbox lines of `packages/adapter-utils/src/server-utils.ts` | a question with no answer is said; ids beside the labels |
| `Sources/LampBoardCore/Requests/QuestionPattern.swift` | `ui/src/components/task-chat/question-validation-pattern.ts`, `matchSafeQuestionValidationPattern` | the same subset and rules, on UTF-16 units as theirs |
| `Sources/LampDKit/Requests/PatternChild.swift` | `server/src/services/question-pattern-validation.ts` | a process of `lampd` instead of a worker thread; the same second and the same four at once |
| `Sources/LampBoardCore/Products/ProductDraft.swift` | `packages/shared/src/validators/work-product.ts` and `workspace-file-resource.ts` | a folder on its machine instead of workspace and task ids; the review read from the state; a path out of its folder refused at writing |
| `Sources/LampDKit/Products/ProductDesk.swift` | `server/src/services/work-products.ts`, create, update and list | one primary an item, as the store's index holds it; no telemetry, no workspaces table; the end of a run writes too |
| `Sources/LampBoardCore/Wakes/StopClassifier.swift` | `server/src/services/task-watchdogs.ts`, `classifyTaskWatchdogSubtree` | no companies; the depth found by walking; the fingerprint byte for byte |
| `Sources/LampBoardCore/Wakes/RunContinuation.swift` | `server/src/services/recovery/run-liveness-continuations.ts`, `decideRunLivenessContinuation` | a role instead of an agent; its words |
| `Sources/LampBoardCore/Wakes/WakePrompt.swift` | `packages/adapter-utils/src/server-utils.ts`, `selectPaperclipPromptSections`, `selectPaperclipTaskMarkdown`, `hydrateFreshSessionHandoff` and the ownership rules of `renderPaperclipWakePrompt` | words and items of a task instead of an issue's thread; plain lines instead of its JSON; every quoted text fenced |
| `Sources/LampBoardCore/Wakes/RecoveryWords.swift` | `packages/adapter-utils/src/server-utils.ts`, the recovery contract of `renderPaperclipWakePrompt` | LampBoard's words and verbs |
| `Sources/LampBoardCore/Registro/RuleStats.swift` | `server/src/services/decisions.ts`, `stats` | off the items as they stand; what a reversal is: undone, or answered against the proposal |

Texts adapted, not code: the five example teams in `Tests/teams/` follow the teams of
Paperclip's catalog (`packages/teams-catalog/catalog/`), with generic names, its own
keys and words removed, and LampBoard's sidecar added. The app carries the same texts
as New project's templates, in `Sources/LampBoardCore/Teams/TeamCatalog.swift`.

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
