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
| `Sources/LampBoardCore/Teams/Frontmatter.swift` | `packages/teams-catalog/src/frontmatter.ts`, `parseFrontmatterMarkdown` | the YAML is `YamlReader`'s; a byte order mark is not a missing header |
| `Sources/LampBoardCore/Teams/YamlReader.swift` | `packages/shared/src/frontmatter.ts` and `server/src/services/company-portability.ts`, `parseYamlBlock` and `parseYamlScalar` | a nested block at the indent it is written at; quotes and their escapes as YAML's; flow lists and maps without JSON; a plain text over several lines; a link is not a key; a number not written back the same stays a text; by unicode scalar; each line looked at once; a limit to the nesting |
| `Sources/LampBoardCore/Teams/YamlWriter.swift` | `server/src/services/company-portability.ts`, `renderYamlBlock` and `renderFrontmatter` | keys in the order given, then by name; an odd key quoted |
| `Sources/LampBoardCore/Schedule/Cron.swift` | `server/src/services/cron.ts`, `parseCron`; `ui/src/lib/cron-fires.ts`, `matches` | one reading for the tick and its preview; digits only |
| `Sources/LampBoardCore/Schedule/CronClock.swift` | `server/src/services/routines.ts`, `nextCronTickInTimeZone`: what it answers | days walked, not minutes; a change of the clocks has an answer (D225) |
| `Sources/LampBoardCore/Schedule/MissedTicks.swift` | `server/src/services/routines.ts`, the catch-up of `tickScheduledTriggers`, `isSubHourlyCronExpression`; `ui/src/lib/routine-trigger-patch.ts` | pure, no trigger and no claim |
| `Sources/LampBoardCore/Schedule/RoutineVariables.swift` | `packages/shared/src/routine-variables.ts`; the variable rules of `server/src/services/routines.ts` | text, numbers and yes/no only; the clock handed in |
| `Sources/LampBoardCore/Catalog/CatalogEntry.swift` | `packages/teams-catalog/src/catalog-builder.ts` and `packages/skills-catalog/src/catalog-builder.ts`, the inventory, `deriveTrustLevel`, `buildContentHash`, the manifest | no disk; teams and skills together; LampBoard's ids; the hash over lines |
| `Sources/LampBoardCore/Catalog/CatalogBuilder.swift` | the same two files, `buildCatalogManifest`, `discoverTeamCandidates` and `buildCatalogTeam` | a catalog's files handed in; teams and skills in one |
| `Sources/LampBoardCore/Catalog/CatalogTeamReader.swift` | `packages/teams-catalog/src/catalog-builder.ts`, `readTeamPackageGraph`, `validateLocalReferences`, `collectRequiredSkills`, `collectSourceRefs` | a recurring task needs its project; an unpinned outside source of a bundled team is a problem where it is read |
| `Sources/LampBoardCore/Catalog/SkillNeed.swift` | the same file, the skill requirements and `readEnvInputs`; `server/src/services/teams-catalog.ts`, `collectCatalogTeamSkillPreparations` | pinned is a commit of its own; a secret has no default in a file |
| `Sources/LampBoardCore/Catalog/CatalogLookup.swift` | `server/src/services/teams-catalog.ts`, the listing, `readCatalogTeamProvenance`, `listInstalledCatalogTeams` | one lookup for teams and skills |
| `Sources/LampBoardCore/Catalog/SkillAudit.swift` | `server/src/services/company-skills.ts`, `auditInstalledSkillBytes`, `assertImportedSkillSourceAllowed`, `assertImportedSkillKeyAllowed` | files handed in; what a header grants its own skill, a header this does not read whole, a skill inside and an inline command are hard stops; a word's edge is ASCII; broken links not looked for |
| `Sources/LampBoardCore/Skills/SkillSource.swift` | `server/src/services/company-skills.ts`, `parseSkillImportSourceInput` and what it calls; `server/src/services/company-portability.ts`, `parseGitHubSourceUrl` | nothing fetched; addresses of the local network refused; a team's entry is TEAM.md |
| `Sources/LampBoardCore/Skills/SkillRoster.swift` | `server/src/routes/agents.ts`, the skill sync's modes; `ui/src/lib/agent-skills-state.ts`; `ui/src/pages/agent-skills/agent-skill-filter.ts` and `agent-skill-source.ts` | one selection, no versions; LampBoard's words |
| `Sources/LampBoardCore/Skills/SkillShelf.swift` | `server/src/services/company-skills.ts`, `importPackageFiles`, `renameSkill`, `forkSkill`, `deleteSkill`, the update of an installed skill | one person's shelf, no version pins; the bytes by their hash |
| `Sources/LampBoardCore/Skills/SkillScan.swift` | the same file, `discoverProjectWorkspaceSkillDirectories`, `readLocalSkillImportFromDirectory` | paths handed in; the roots of the agents LampBoard runs |
| `Sources/LampBoardCore/Catalog/ZipArchive.swift` | `packages/shared/src/portability-zip.ts`, `readZipArchive` and `validateCentralDirectory` | bytes are bytes; smaller limits; the sum checked; paths, links and encrypted entries refused |
| `Sources/LampBoardCore/Teams/TeamExport.swift` | `server/src/services/company-portability.ts`, the declarations of an export; `packages/shared/src/portability-fidelity.ts` | a team's folder instead of a company |
| `Sources/LampBoardCore/Interview/StandingChat.swift` | `server/src/services/onboarding-chat.ts` and `onboarding-chat-prompt.ts` | kept by `lampd`; asks through `lampd item`; nothing is woken |
| `Sources/LampBoardCore/Schedule/RoutineConcurrency.swift` | `server/src/services/routines.ts`, `createRoutineDispatchFingerprint` and the concurrency of `dispatchRoutineRun`; `ui/src/lib/cron-fires.ts`, `previewFirePolicies` | what is live is handed in; an environment is its names |
| `Sources/LampBoardCore/Schedule/RoutineActivity.swift` | `server/src/services/routines.ts`, `evaluateActivityGate` and `ACTIVITY_GATE_IGNORED_ACTIONS` | the Registro's events and commits in place of their log |
| `Sources/LampBoardCore/Schedule/RoutineHistory.swift` | `ui/src/lib/routine-run-display.ts` | LampBoard's words for why one was skipped |
| `Sources/LampBoardCore/Schedule/RoutineRevision.swift` | `server/src/services/routines.ts`, the snapshots; `packages/shared/src/validators/routine.ts` | a key nobody knows is refused |
| `Sources/LampBoardCore/Schedule/WebhookAuth.swift` | `server/src/services/app-webhook.ts`; `server/src/services/fireflies-webhook.ts`; the signing modes of `firePublicTrigger` | pure, over bytes |
| `Sources/LampBoardCore/Schedule/WebhookDelivery.swift` | `server/src/services/routine-trigger-update-plan.ts` | the delivery is a value |
| `Sources/LampBoardCore/Schedule/RoutineCadence.swift` | `packages/shared/src/routine-suggestions.ts` | offered with `lampd` |
| `Sources/LampBoardCore/Schedule/StandingCheck.swift` | `server/src/services/routine-standing-checks.ts`, `buildStandingCheckGuidance` | the report is a line of `lampd` |
| `Sources/LampBoardCore/Schedule/RoleTimer.swift` | `server/src/services/heartbeat/timer-policy.ts` | tokens in place of cents; the day of a zone; kept in lampd's state |
| `Sources/LampBoardCore/Catalog/SkillAudit+Source.swift` | `server/src/services/company-skills.ts`, `assertImportedSkillSourceAllowed`, `assertImportedSkillKeyAllowed`, `readCanonicalSkillKey` | every source a header names is judged |
| `Sources/LampBoardCore/Catalog/SkillNeed+Read.swift` | `packages/teams-catalog/src/catalog-builder.ts`, `resolveSkillRequirement`, `resolveDeclaredSkillRequirement` | one reading for the builder and a folder |
| `Sources/LampDKit/Routines/RoutineDesk+Fire.swift` | `server/src/services/routines.ts`, `tickScheduledTriggers`, `runRoutine`, `recordSuppressedAutomaticRun` | received here, carried out apart |
| `Sources/LampDKit/Routines/RoutineDesk+Dispatch.swift` | the same file, `dispatchRoutineRun`, `findLiveExecutionIssue`; `server/src/services/routine-execution-status.ts` | a lock of a file; who carries out is handed in |
| `Sources/LampDKit/Routines/RoutineDesk+Revisions.swift` | the same file, the revisions; `server/src/services/routine-tools.ts` | one transaction for a routine and its schedule |
| `Sources/LampDKit/Routines/RoutineDesk+Triggers.swift` | the same file, `createTrigger`, `updateTrigger`, `rotateTriggerSecret` | put away, never deleted; a key is a file |
| `Sources/LampDKit/Routines/RoutineDesk+Calls.swift` | the same file, `firePublicTrigger` | an answer in place of an error; off, it is skipped |
| `Sources/LampDKit/Routines/RoutineDesk+Assign.swift` | `server/src/services/agent-assignability.ts` | a role of teams.json, its life in the store |
| `Sources/LampDKit/Routines/RoutineDesk+Offers.swift` | `server/src/services/routine-suggestions.ts` | a task in place of an issue |
| `Sources/LampDKit/Routines/RoutineDesk+Timers.swift` | `server/src/services/heartbeat/timer-policy.ts`, `server/src/services/heartbeat/scheduling.ts`, the claim of a due timer | the engine's runs and tokens |
| `Sources/LampBoardCore/Teams/TeamRoutine.swift` | `server/src/services/company-portability.ts`, `resolvePortableRoutineDefinition`, `buildLegacyRoutineTriggerFromRecurrence` | a task's header says its schedule; a webhook is not made from a file |
| `Sources/LampBoardCore/Teams/TeamInstallPlan.swift` | the same file, the plan of `previewImport`; `server/src/services/teams-catalog.ts`, `prepareCatalogTeamSource` | files in, files out |
| `Sources/LampDKit/TeamInstallCommand.swift` | `cli/src/commands/client/teams.ts`; `server/src/services/teams-catalog.ts`, `previewCatalogTeamImport`, `installCatalogTeam` | a folder in place of a company |
| `Sources/LampBoardCore/Interview/FirstTask.swift` | `server/src/services/onboarding-first-task-admission.ts`; `server/src/services/confirmation-decision.ts`; `ui/src/lib/onboarding-agent-role.ts` | values in place of rows; a plan is its hash |
| `Sources/LampBoardCore/Interview/FirstTaskSkill.swift` | `server/src/onboarding-assets/first-task/skills/first-task/SKILL.md`, the text | LampBoard's name and commands |
| `Sources/LampBoardCore/Schedule/RoutineTick.swift` | `server/src/services/routines.ts`, `tickScheduledTriggers` and `dispatchRoutineRun`, what they decide | a decision, with no database and no wake |
| `Sources/LampBoardCore/Interview/InterviewText.swift` | `server/src/services/onboarding-first-task-assets.ts`; the texts of `server/src/onboarding-assets/first-task/` | the texts in the program; LampBoard's words; the persona without Paperclip's tools |
| `Sources/LampBoardCore/Teams/TeamFormat.swift` | `packages/teams-catalog/src/catalog-builder.ts`, the team checks of `buildCatalogTeam`, `validateLocalReferences`, `resolveTeamReference`, `readSlug` | files handed in, no disk; a role is its folder; no skill catalog; external includes refused; the chart checked for loops and depth; the sidecar is `.lampboard.yaml`, with LampBoard's own rules |
| `Sources/LampBoardCore/Teams/RoleProposal.swift` | `server/src/modules/agent-lifecycle/domain/policy.ts`, `transition`; the fields of `createAgentHireSchema` in `packages/shared/src/validators/agent.ts` | the hire's states only, with «not now» and withdrawn; who may move it checked; a budget in tokens, not cents |
| `Sources/LampBoardCore/Engine/EngineRole.swift` | `server/src/modules/agent-lifecycle/domain/policy.ts`, `transition`, `compatibilityStatus`, `isLifecycleWorkPending`, `assertAgentPurgeAllowed` | the table written out, refusals returned and not thrown |
| `Sources/LampBoardCore/Teams/WakeBrake.swift` | `server/src/services/issue-rewake-throttle.ts`, `computeIssueRewakeCooldownMs` and `evaluateIssueRewakeThrottle`; `skipTimerWhenNoActionableWork` of `server/src/services/heartbeat/timer-policy.ts` | a director's wakes instead of an issue's; no work is an empty digest or the same fingerprint; coalescing, gathering and a minimum interval in a ledger; every skip kept with its reason |
| `Sources/LampBoardCore/Teams/AssignedWork.swift` | `server/src/services/recovery/assigned-work-invariant.ts`, `evaluateAssignedWork`; the review finding of `server/src/services/recovery/issue-graph-liveness.ts` | the Registro's open items owned by a role instead of tasks; LampBoard's closed list; a dependency followed through the items given on |

Texts adapted, not code: the five example teams in `Tests/teams/` follow the teams of
Paperclip's catalog (`packages/teams-catalog/catalog/`), with generic names, its own
keys and words removed, and LampBoard's sidecar added. The app carries the same texts
as New project's templates, in `Sources/LampBoardCore/Teams/TeamCatalog.swift`.

The skills carried (`Tests/skills`, `Sources/LampBoardCore/Catalog/CarriedSkills.swift`) are
texts adapted from `packages/skills-catalog/catalog/`: `github-pr-workflow`, `task-planning`,
`issue-triage`, `qa-acceptance`, `doc-maintenance`, `wireframe` (its text alone) and
`design-critique`, with LampBoard's keys, words and commands.

Rules taken as rules, not as code (the design is Paperclip's, the code is not):
the status-card fingerprint before a model call (`RegistroDigest`), the closed list
of waiting reasons (`WaitingReason`), the recommended option as the proposal, the
idempotency key on every write.
