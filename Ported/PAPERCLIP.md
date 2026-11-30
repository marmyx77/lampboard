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
| `Sources/LampBoardCore/Run/SecretScan.swift` | the same, its four patterns of options, assignments and JSON fields | one linear walk: the patterns overflow here on a long run of letters and then match nothing |
| `Sources/LampBoardCore/Run/SignedLinks.swift` | `packages/adapter-utils/src/sigv4-presigned-url.ts` | no change of rules |
| `Sources/LampBoardCore/Registro/ItemRefusal.swift` | `server/src/services/attention-already-closed.ts`, `ui/src/lib/attention-close.ts` | one person: devices and agents instead of users; what was answered said with it; a code for each refusal |
| `Sources/LampBoardCore/Registro/OrderPin.swift` | `ui/src/lib/inboxOrderPin.ts`, `ui/src/hooks/useInboxSortAttention.ts` | keys instead of rows, no children; the timers as a pure clock |
| `Sources/LampBoardCore/Registro/Untrusted.swift` | `server/src/services/recovery/successful-run-handoff.ts`, `fenceUntrustedText`; the session message of `packages/adapter-utils/src/server-utils.ts` | one place for every prompt |
| `Sources/LampBoardCore/Run/UsageCheckpoint.swift` | `packages/adapter-utils/src/usage-checkpoint.ts` | the totals already read are saved, not their records; a pace |
| `Sources/LampDKit/RunEnvironment.swift` | `packages/adapter-utils/src/server-utils.ts`, the strip lists of `runChildProcess` | Claude Code 2.1.332's own variables added; the run's mark |
| `Sources/LampDKit/LiveTaskProcess.swift` | `packages/adapter-utils/src/server-utils.ts`, `runChildProcess` | the run's mark beside its group; a run whose process is gone is over; inactivity for every adapter |
| `Sources/LampDKit/RunProcessTable.swift` | `packages/adapters/codex-local/src/server/process-activity-monitor.ts` | the mark beside the group; one sample a caller asks for |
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
| `Sources/LampBoardCore/Products/ProductArt.swift` | `ui/src/components/artifacts/v1/kinds.ts`, `ArtifactPrint.tsx`, `geometry.ts` | a product instead of a company's artifact; the system's symbols; a picture is bytes kept here; more endings, as a file here has no type its sender said |
| `Sources/LampBoardCore/Products/ProductWords.swift` | `ui/src/components/artifacts/v1/when.ts`, `ui/src/lib/artifact-card-data.ts`, `ui/src/lib/issue-artifacts.ts`, `ui/src/hooks/useTaskArtifactArrival.ts` | the web's addresses alone, since a product's file has none; a file is named by its sum |
| `Sources/LampBoardCore/Products/CsvPreview.swift` | `ui/src/lib/artifact-card-data.ts`, `ui/src/lib/csv-preview.ts` | bytes kept here instead of a route |
| `Sources/LampBoardCore/Requests/RequiredReview.swift` · `Sources/LampDKit/Requests/RequiredReviewDesk.swift` | `server/src/services/required-quality-review.ts`, `requiredQualityReviewSchema` and the cards' part of `issue-thread-interactions.ts` | a deliverable is a file or a commit at its version; the requirement is kept beside the task; one person, one machine |
| `Sources/LampBoardCore/Requests/RuntimeQuestion.swift` | `server/src/services/native-runtime/native-interaction-bridge.ts` | the runtime's own question is AskUserQuestion held by the panel's gate; one person answers |
| `Sources/LampDKit/Products/ProductReview.swift` | `server/src/services/artifact-review-documents.ts` | a revision is bytes kept by their sum; a comment is the person's word on the item |
| `Sources/LampBoardCore/Products/LiveProduct.swift` | `server/src/services/work-products.ts`, the pull request and the runtime service | one machine; a service is what answers at its own port |
| `Sources/LampBoardCore/Products/DiffTotals.swift` | `server/src/services/work-products.ts`, the diff summary | read from git's count, not from an event or a provider |
| `Sources/LampDKit/Products/ProductDesk.swift` | `server/src/services/work-products.ts`, create, update and list | no telemetry, no workspaces table; the end of a run writes too |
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
