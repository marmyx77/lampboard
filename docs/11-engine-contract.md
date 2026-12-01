# The engine's contract

What the engine of `lampd` keeps, what its words mean, and who may write them. Version 1
(`Engine.version`). The pure types and the transition tables are in
`Sources/LampBoardCore/Engine/`; the store is in `Sources/LampDKit/Store/`. A check reads
this document (`EngineContractSuite`): a column or a transition said here that the code
does not have, or the other way round, is red.

Only what a lane writes is a behaviour. What is here and live today is said under
[What is live](#what-is-live); everything else is a place kept for a lane.

## The rules

1. **The Registro is not in the store.** `registro.jsonl`, its events and the `v1` payloads
   (docs/10) keep their shape. There is no second task object: an **item** is what is to be
   done, an **execution** (what the executor calls a task) is an item — or a spec of the
   person's — being carried out, a **run** is one try of it. `work` is an item's place in
   the work: whose it is, where it stands, which run has it.
2. **One transaction or nothing.** A write that a reader could see half of is one
   `Store.write`. The end of a run is one `Store.end`.
3. **A state changes by `move`, from the state its writer saw.** Never by `save`. The one
   that lost is told, writes nothing else, and its loss is in `casLosses` (for a run, in its
   events too). A column that is not `state` — a trigger's `nextAt`, a piece of work's
   `run` — is taken with `claim`.
4. **A key is unique in the file, not in the code.** `insertOnce` says inserted, the same,
   or a conflict; a conflict is never written over.
5. **Nothing slow inside a transaction**: no process, no network, no file lock. The order is
   file lock → transaction, never the other way. `systemd-run` is called between two
   transactions, with the row written by the first (`launching`).
6. **What the engine has to say to a file goes through the outbox** (`tx.post`), in the same
   transaction, and is written there after the commit, once.
7. **Every writer of `executions` and `runs` posts the older line too** (`tx.mirror`), until
   going back is given up by a decision of its own.
8. **A step of the schema is never edited once it is on any machine.** Its words have a
   checksum; another one with the same number is refused.
9. Nothing here starts anything. No retry, no wake, no pause happens because a row exists.

## The file

`~/.local/state/lampd/engine.db` (D210): SQLite 3.54.1, in `lampd` alone
(`Vendor/SQLite`). WAL; `synchronous=FULL`, so the journal is synced before a commit is
told; foreign keys on; `BEGIN IMMEDIATE` for a write, so that there is one writer at a time
and it knows it before it reads; a writer waits ten seconds for another,
looking every millisecond or so (SQLite's own waits grow to a tenth of a second, and a writer
that takes the file again sooner kept another out for the ten seconds: 3 in 120 races, measured). Mode `0600`, and
its two companions with it.

- **Opening.** The service opens it before it says it is ready, reads it whole
  (`integrity_check`, `foreign_key_check`), and writes what was waiting in the outbox. Any
  other `lampd` opens it without reading it whole.
- **A store that cannot be opened** — damaged, not `lampd`'s, with a step this `lampd` does
  not know, or with a step edited since — **stops the engine and not the lights**: no task
  starts, no wake is let go, every change is refused with the reason; `lampd status` and
  `lampd doctor` say it. What the phone and the Mac read does not come from it. Nothing is
  repaired by itself. What is shown of tasks comes from the older files.
- **Migrations.** Named steps with a number, each in one transaction with its own row in
  `migrations`. Before the first step applied to a store that has any, the store is read
  whole and copied to `backups/engine-<when>-before-<n>.db` (SQLite's own backup, synced,
  renamed into place; never deleted by `lampd`). A step killed halfway is not applied; the
  next start applies it.
- **The numbers belong to the lanes**, a file each, so that two lanes never meet: a step
  depends on the contract's tables and on its own lane's. Steps are applied in the order of
  their numbers whenever they come, gaps and all. A `lampd` that does not know a step that
  was applied does not open the store.

| numbers | lane | file |
|---|---|---|
| 1–9 | the contract | `Store/StoreMigrations+Contract.swift` |
| 10–19 | 1 the run | `Store/StoreMigrations+Run.swift` |
| 20 | 2 work and wakes | `Store/StoreMigrations+Queue.swift` |
| 21–23 | A retries and limits | `Store/StoreMigrations+Retry.swift` |
| 24–26 | B recovery | `Store/StoreMigrations+Recovery.swift` |
| 27–29 | C checkout, sessions, wakes | `Store/StoreMigrations+Checkout.swift` |
| 30–39 | 3 roles | `Store/StoreMigrations+Roles.swift` |
| 40–49 | 4 costs | `Store/StoreMigrations+Costs.swift` |
| 50–59 | 5 schedules | `Store/StoreMigrations+Schedules.swift` |
| 60–69 | 6 requests and products | `Store/StoreMigrations+Requests.swift` |
| 70–79 | D folders | `Store/StoreMigrations+Folders.swift` |
| 80–84 | the agents | `Store/StoreMigrations+Agents.swift` |
| 85–89 | 8 attention | `Store/StoreMigrations+Attention.swift` |

### The files of before, and going back

`tasks.jsonl` and `task-runs.jsonl` are read in once, under `tasks.lock`, in one
transaction; `imports` keeps how far. A line that cannot be read is counted, shown by
`doctor`, and left in the file. Read again, nothing changes. After that they are **written
after every commit**, in their own shape, so they stay readable by anyone.

**An older `lampd` put back** reads those two files, which are current, and knows nothing
of `engine.db`. It goes on as it always did: it starts, ends and resumes tasks, and appends
its lines. It does not see a run that has not been launched (`queued`, `scheduled`), wakes,
roles, deliveries, requests, products, costs and routines; it sees `stopping` and
`settling` as started, `timed_out`, `cancelled` and `interrupted` as finished, `unknown` as
lost. **When this one comes back** it reads what the older one appended before it reads or
writes anything else, the latest line winning; its own lines are known and never taken for
the older one's. What the older one did to a task the store held in a finer state is then
the truth, with a `run.state` event by `import`; a run that has ended stays ended, and what the
line said is in `casLosses` (D247).

`team-wakes.json` was taken over once and is left as it was: an older `lampd` put back finds
there the wakes it had, looks at them again (at most one run too many, which reads a digest
that says nothing new), and adds its own, which are taken when the newer is back; the wakes
written meanwhile in the store wait there unseen. A run that something else runs (`external`)
is not told to it (D244).

Two things do not survive going back: a wake held or queued waits where it is, unseen, until
this `lampd` is back; and a `lampd` **of this kind but older**, with fewer steps, refuses the
store. For that one, either install the newer again, or stop `lampd` and put the copy from
`backups/` in the place of `engine.db` (with `engine.db-wal` and `engine.db-shm` put aside):
what was written since the copy is then in the JSONL and nowhere else.

### The outbox

`tx.post(event)` for the Registro, `tx.mirror(run)` and `tx.mirror(execution)` for the older
files. The line is in the transaction. After the commit `flush` takes the file's own lock,
looks for the same bytes past the point the file had when the line was posted, appends and
syncs what is missing, and forgets. Killed anywhere in between, the next flush — after the
next write, at the service's start, and at every round of the Registro — finishes it: each
line is there once. A file that cannot be written keeps its lines waiting, and undoes
nothing; `doctor` counts them.

## The tables

A column is named as the property of its Swift type (`Engine.Run.stopBy` is `runs.stopBy`).
Dates are text, UTC, milliseconds, always 24 characters, so text order is time order. Lists
and objects are JSON text. `version` is 1 at birth and one more at every `move`.
`createdAt` is written once; `updatedAt` by every write; neither is said again below. **Who**
is the part of `lampd` that may write the column; a lane writes only through it.

### `executions`

The executor's task. Today's `tasks.jsonl` rows are here, with no `item`.

| columns | who |
|---|---|
| `id` `item` `project` `role` `origin` `spec` `rotatedFrom` `instructionsAtStart` | admission (lane 2), at birth; `spec` and `instructionsAtStart` again at a new session |
| `status` `reason` `waitingOn` | admission and the run's end (lane 2) |
| `version` `createdAt` `updatedAt` | the store |

`origin` is `person` or `auto`; `lost` for one only its runs name. `status` is `ready`,
`deferred`, `suspended`, `done`, `failed`, `unknown`, `dropped` (the person's «Drop it» on its card, D346:
nothing starts it again; `reason` says who, `updatedAt` when).

### `runs`

One try. `id` is `<execution>#<n>`.

| columns | who |
|---|---|
| `id` `execution` `n` `project` `role` `account` `unit` `predecessor` | admission (lane 2), at birth |
| `state` `version` | `move` |
| `lane` `attempt` `notBefore` | admission and the retry plan (lane 2) |
| `launchedAt` `queuedAt` | the dispatcher (lane 2) |
| `invocation` `bootId` `startedAt` `sessionBefore` | exec, at its claim (lane 2); `bootId` is the kernel's boot id |
| `pid` `pgid` `processStart` `workStarted` `lastOutputAt` `liveness` | exec, while it runs (lane 1), over the row and no other column: no `version`, no `updatedAt`, no older line. `processStart` is `<ticks> <PID namespace> <boot>` |
| `stopRequestedAt` `stopBy` `stopSource` `stopReason` | Stop (lane 2, E-X1), in the write that moves it; `stopSource` and `stopReason` again at the end of one that nobody asked to stop |
| `errorCode` `errorFamily` `cause` `outcome` `failure` `session` `tokens` `costUsd` `items` `detail` `endedAt` | the run's end (lane 1 judges, lane 2 writes it with `Store.end`) |
| `sessionDecision` | the session's rule (lane 2, E-S5) |
| `createdAt` `updatedAt` | the store |

`lane` is the retry lane: `transient`, `quota`, `max_turns`, `restart`, `preparation`,
`workspace_busy`, `monitor`.

### `runEvents`

Append-only: the file refuses a change and a deletion. `seq` starts at 1 and has no gap.

| columns | who |
|---|---|
| `run` `seq` `at` `kind` `sourceEvent` `by` `payload` | `tx.note`, whoever moves the run |

| kind | payload | who |
|---|---|---|
| `run.state` | `from`, `to`, `event` | `move`, by itself |
| `run.cas_lost` | `wanted`, `expected`, `found` | `move`, by itself |
| `run.stop_asked` | `by`, `source`, `reason` | Stop (lane 2) |
| `run.invocation` | `invocation`, `pid`, `bootId` | exec (lane 1) |
| `run.usage` | the four counters | exec (lane 1) |
| `run.log` | `path`, `bytes`, `sha256` | exec (lane 1) |

A lane's own kinds begin with its name: `retry.…`, `work.…`, `role.…`.

### `runLogs`

The index of a run's log (E-E19); the NDJSON file is the log.

| columns | who |
|---|---|
| `run` `attempt` `path` `bytes` `records` `sha256` `startedAt` `finalizedAt` | exec (lane 1) |

### `sessions`

The session a role takes up for a piece of work (E-S5). `scope` is `<project>/<role>`,
`<project>/<role>#<item>`, or `task:<execution>` for a task of no team.

| columns | who |
|---|---|
| `scope` `adapter` `session` `params` `run` `error` `version` `updatedAt` | the run's end (lane 2) |

### `wakes`

A receipt written before anything runs. An `idempotencyKey` is free again only when its wake
was skipped or cancelled.

| columns | who |
|---|---|
| `id` `project` `role` `source` `reason` `item` `payload` `actorKind` `actor` `idempotencyKey` `requestedAt` | whoever causes it, through admission (lane 2) |
| `state` `version` | `move` |
| `holdReason` `holdUntil` `into` `coalescedCount` | admission (lane 2) |
| `run` | admission (lane 2); the successor's, at a run's end |
| `claimedAt` | exec, when the run reads it (lane 1 calls lane 2's function) |
| `error` `endedAt` `updatedAt` | the run's end (lane 2) |

`source` is `timer`, `assignment`, `on_demand`, `automation`. `reason` is one of `WakeReason`
(E-W2). `role` is a role, or `task:<execution>` for a task of no team. `holdReason` is one of
`WakeAdmission.Hold`: `retry_off` and `stopped_by_person` wait for another cause or the
person, the others for what they name. A run that began and failed leaves what it carried
`retry_off`, whatever its agent got to (one that could not start among them): only a retry
takes it on. The person's `lampd retries on` takes up, at the next look and once, what was
held so while the word was off (D410, E-W19).

### `work`

| columns | who |
|---|---|
| `item` `project` `role` `priority` | assignment (lane 2) |
| `state` `version` | `move` |
| `run` `lockedAt` | `claim` at the checkout (lane 2); `Store.end` lets it go |
| `createdAt` `updatedAt` | the store |

### `roles`

| columns | who |
|---|---|
| `id` `project` `role` | hiring (lane 3) |
| `state` `version` | `move(role:)` |
| `holds` `pauseReason` `pausedAt` | pause and resume (lane 3); `budget` by the budgets (lane 4) through lane 3's function |
| `operation` `error` | the lifecycle's worker (lane 3) |
| `createdAt` `updatedAt` | the store |

### `answerDeliveries`

The trip of an answer, an undo, a message or a gift; `kind` and `subject` with the item are
one trip.

| columns | who |
|---|---|
| `id` `item` `kind` `subject` `correlation` `payloadSha256` `sourceRun` | whoever first carries it (lane 2, D246): the courier, or the claim of the run that reads it. `correlation` is the words an agent's transcript has, and the id |
| `state` `version` | `move` |
| `generation` `leaseOwner` `leaseUntil` `lastAttemptAt` | the courier, at a claim (lane 2); every later write names the generation it claimed |
| `mode` `targetSession` `targetRun` `wake` | the courier, or the run's claim (lane 2) |
| `errors` `errorCode` | the courier (lane 2); waiting spends nothing |
| `acknowledgedAt` | the proof (lane 2), or `Store.end` |
| `createdAt` `updatedAt` | the store |

### `requests`

The engine's side of an item that asks. `payload` is what the kind adds (A-I02 to A-I08).

| columns | who |
|---|---|
| `item` `project` `kind` `schemaVersion` `payload` `continuation` `resolver` `addressee` `sourceRun` `sourceComment` `idempotencyKey` | `item new --request` (lane 6) |
| `state` `version` | `move`, and `RequestKind.after` first |
| `result` `resolvedBy` `resolvedAt` | the person's answer (lane 6) |
| `createdAt` `updatedAt` | the store |

Step 61 adds `bound`: what the request is about at the version it was asked of, written by
`item new --request`, and by what finds it moved (lane 6). Step 62 adds `decisions`,
`decisionEffects` and `itemLinks`, lane 6's own (D275); step 64 the reviews of a delivered text (`reviews`,
`reviewRevisions`, `reviewNotes`), its own; step 63 `planRuns`, its own too (nothing calls it
yet: it asks `TaskSpec` which file is a task's plan). Their effects write `work` (a row made, its
state by `move`, its `role`) and an execution's `status` and `waitingOn`, which are lane 2's.

### `products`

| columns | who |
|---|---|
| `id` `item` `project` `type` `provider` `externalId` `run` | the agent's verb, or the run's end (lane 6) |
| `title` `url` `summary` `metadata` `isPrimary` `health` | the same (lane 6) |
| `state` `version` | `move` |
| `createdAt` `updatedAt` | the store |

### `costEvents`

Append-only: the file refuses a change and a deletion. A better word is another event that
`supersedes` the first, once. A total leaves out what was superseded.

| columns | who |
|---|---|
| `id` `idempotencyKey` `receiptHash` `supersedes` `run` `execution` `item` `project` `role` `goal` `account` `provider` `biller` `billing` `state` `model` `input` `cacheWrite` `cacheRead` `output` `microUsd` `source` `providerRequest` `occurredAt` `createdAt` | lane 4, with `insertOnce` on `idempotencyKey` over `receiptHash` |

`microUsd` is millionths of a dollar; nil is not priced, zero is a price.

### `routines`

| columns | who |
|---|---|
| `id` `project` `title` `description` `role` `goal` `parent` `priority` `concurrency` `catchUp` `activityGate` `variables` `revision` `createdBy` | lane 5 |
| `state` `version` | `move` |
| `lastTriggeredAt` `lastEnqueuedAt` | the tick (lane 5) |
| `createdAt` `updatedAt` | the store |

### `routineTriggers`

| columns | who |
|---|---|
| `id` `routine` `kind` `label` `enabled` `cron` `timezone` | lane 5 |
| `nextAt` `lastFiredAt` `lastResult` `version` | the tick (lane 5), with `claim` on `nextAt` |
| `createdAt` `updatedAt` | the store |

### `routineRuns`

One firing; a trigger and its `dueAt` are one.

| columns | who |
|---|---|
| `id` `routine` `trigger` `dueAt` `payload` `idempotencyKey` | the tick (lane 5), in the transaction of the `claim` |
| `state` `version` | `move` |
| `item` `into` `error` `endedAt` | the dispatch (lane 5) |
| `createdAt` `updatedAt` | the store |

### The store's own

`migrations`, `imports`, `outbox`, `casLosses`: nobody else writes them.

### Lane 2's own

`engineSettings` (step 20): `name`, `value`, `by`, `at`. `automaticRetries`, which nothing in
lampd writes (D242), and `taken:team-wakes.json`, up to when that file was taken over.

Part A's (steps 21–23): `limitReleases` (what ended an account's limit early: `account`, `at`,
`why`, `by`), `automaticBrake` (one row: `brake`, `at`), `runCaps` (how many at once: `scope`,
`maximum`, null for no limit, `by`, `at`), `retryReceipts` (`key`, `execution`, `observed` once,
`actorKind`, `actor`, `run`, `at`), `retryGrants` (the role that may ask: `project`, `role`, `by`, `at`).
Its events: `retry.scheduled`, `retry.off`, `retry.exhausted`, `retry.never`, `retry.capped`, `work.automatic` and `work.repair`
(a launch that nobody asked for, and one made because an earlier did not end well).

### Part D's own (step 70)

`folderPolicies` (`scope`, `policy`, `by`, `at`): what the person set of the machine, a project, a folder or a task.
`folderWorktrees`: every worktree made, or begun; written before git is asked, never deleted. `state` is `preparing`,
`ready`, `left` (as it was, another was made), `gone`, `failed`, `removing`, `removed`; one `preparing`, `ready` or
`removing` a task, one line a path. `folderRuns`: where each run works (`spot`, taken in the launch's own transaction),
what its folder was when it was given (`given`), and what it left (`report`, `leftHead`, `leftChanges`, `leftBy`), read
before its end is written. `folderWaits` (`run`, `askedAt`): who waits for a folder; a line counts while its run is
`queued`. Event: `folder.changed`. Part D writes them, with `FolderFault` for the checks; no other table.
Lane 8's (steps 85–89): `quotaCards` (the key of an account's limit card: `key`, `account`,
`resetsAt`, `openedAt`, `closedAt`), claimed in the write that makes it (D369).

A writer of one column beside a state (lane 1's recorder) names that column alone. A `move`
writes the whole row from the one it has just read in its own transaction, never from an older
copy, so neither undoes the other.

## The states

Every pair of state and event has one answer. What is not in a state's line is refused, so a
new state or a new event is refused everywhere until its line is written. «No change» is the
event heard again.

### A run

`live` — a process may be alive — is `launching`, `launched`, `launch_unsure`, `running`,
`stopping`, `settling`.

<!-- states RunState -->
| state | what it takes |
|---|---|
| `queued` | `dispatch` → `launching` · `stop` → `cancelled` · `cancel` → `cancelled` |
| `scheduled` | `due` → `queued` · `stop` → `cancelled` · `cancel` → `cancelled` |
| `launching` | `accepted` → `launched` · `unanswered` → `launch_unsure` · `launch_refused` → `failed` · `claim` → `running` · `stop` → `stopping` · `interrupt` → `interrupted` · `proven_dead` → `failed` · `unsure` → `unknown` |
| `launched` | `accepted` no change · `claim` → `running` · `stop` → `stopping` · `interrupt` → `interrupted` · `proven_dead` → `failed` · `unsure` → `unknown` |
| `launch_unsure` | `claim` → `running` · `stop` → `stopping` · `interrupt` → `interrupted` · `proven_dead` → `failed` · `unsure` → `unknown` |
| `running` | `stop` → `stopping` · `exited` → `settling` · `interrupt` → `interrupted` · `proven_dead` → `failed` · `unsure` → `unknown` |
| `stopping` | `stop` no change · `exited` → `settling` · `proven_dead` → `cancelled` · `unsure` → `unknown` |
| `settling` | `exited` no change · `succeed` → `succeeded` · `fail` → `failed` · `time_out` → `timed_out` · `cancel` → `cancelled` · `interrupt` → `interrupted` · `proven_dead` → `failed` · `unsure` → `unknown` |
| `succeeded` | nothing |
| `failed` | nothing |
| `timed_out` | nothing |
| `interrupted` | nothing |
| `cancelled` | `cancel` no change |
| `unknown` | `succeed` → `succeeded` · `fail` → `failed` · `time_out` → `timed_out` · `cancel` → `cancelled` · `interrupt` → `interrupted` · `requeue` → `queued` · `unsure` no change |

- `due`: its time came, or the person said now. `stop` on one that never started ends it; on
  one that may have, it is written first and the kill follows. `claim` is the unit's exec.
- `exited` is said when the process group is empty, and only then; `settle` ends are `exec`'s,
  in one `Store.end`. A natural end and a Stop that race are two `move`s from `running`: one
  wins.
- `proven_dead` needs proof: the unit inactive with no result, or another boot id. Without
  proof it is `unsure`, and the person is asked once.
- `interrupt` is the machine shutting down (the unit's `ExecStop`).

### A wake

<!-- states WakeState -->
| state | what it takes |
|---|---|
| `requested` | `skip` → `skipped` · `hold` → `held` · `coalesce` → `coalesced` · `queue` → `queued` · `cancel` → `cancelled` |
| `held` | `hold` no change · `skip` → `skipped` · `coalesce` → `coalesced` · `queue` → `queued` · `cancel` → `cancelled` |
| `queued` | `queue` no change · `hold` → `held` · `claim` → `claimed` · `cancel` → `cancelled` |
| `claimed` | `claim` no change · `deliver` → `delivered` · `give_back` → `returned` |
| `returned` | `give_back` no change · `hold` → `held` · `coalesce` → `coalesced` · `queue` → `queued` · `cancel` → `cancelled` |
| `delivered` | `deliver` no change |
| `skipped` | `skip` no change |
| `coalesced` | `coalesce` no change |
| `cancelled` | `cancel` no change |

A wake is `delivered` only by a run that read it and ended well. `give_back` is everything
else; what it carried goes to the successor, or is held.

### A piece of work

<!-- states WorkState -->
| state | what it takes |
|---|---|
| `backlog` | `plan` → `todo` · `checkout` → `in_progress` · `cancel` → `cancelled` |
| `todo` | `plan` no change · `checkout` → `in_progress` · `release` no change · `block` → `blocked` · `finish` → `done` · `cancel` → `cancelled` |
| `in_progress` | `checkout` no change · `release` → `todo` · `review` → `in_review` · `block` → `blocked` · `finish` → `done` · `cancel` → `cancelled` |
| `in_review` | `checkout` → `in_progress` · `release` → `todo` · `review` no change · `block` → `blocked` · `finish` → `done` · `cancel` → `cancelled` |
| `blocked` | `checkout` → `in_progress` · `block` no change · `finish` → `done` · `cancel` → `cancelled` |
| `done` | `finish` no change · `reopen` → `todo` |
| `cancelled` | `cancel` no change · `reopen` → `todo` |

### A role

Paperclip's table, 1:1. `reconcile` is never a move of its own: what the holds say is decided
by lane 3 (T-L02). `complete` from `resuming` goes where the operation says (`preparing`,
`verifying`, `ready`); `ready` is shown here.

<!-- states RoleState -->
| state | what it takes |
|---|---|
| `pending_approval` | `approve` → `preparing` · `reject` → `rejected` · `terminate` → `terminating` |
| `preparing` | `pause` → `pausing` · `terminate` → `terminating` · `complete` → `verifying` · `retry` no change |
| `verifying` | `pause` → `pausing` · `terminate` → `terminating` · `complete` → `ready` · `retry` no change |
| `ready` | `pause` → `pausing` · `resume` no change · `terminate` → `terminating` |
| `pausing` | `pause` no change · `terminate` → `terminating` · `complete` → `paused` · `retry` no change |
| `paused` | `pause` no change · `resume` → `resuming` · `terminate` → `terminating` |
| `resuming` | `pause` → `pausing` · `resume` no change · `terminate` → `terminating` · `complete` → `ready` · `retry` no change |
| `terminating` | `terminate` no change · `complete` → `cleaning_up` · `retry` no change |
| `cleaning_up` | `terminate` no change · `complete` → `terminated` · `retry` no change |
| `terminated` | `terminate` no change |
| `rejected` | `reject` no change · `terminate` no change |

Holds: `manual`, `budget`, `stop`, `project_stop`, `setup`. The person's resume takes away
every one but `budget`, `stop` and `project_stop`.

### An answer's trip

<!-- states DeliveryState -->
| state | what it takes |
|---|---|
| `pending` | `claim` → `delivering` · `release` no change · `wake_returned` no change · `fail` → `failed` |
| `delivering` | `deliver` → `delivered` · `fall_back` → `fallback_queued` · `release` → `pending` · `expire_lease` → `pending` · `fail` → `failed` |
| `fallback_queued` | `deliver` → `delivered` · `fall_back` no change · `wake_returned` → `pending` · `fail` → `failed` |
| `delivered` | `deliver` no change |
| `failed` | `fail` no change · `retry` → `pending` |

### A request

<!-- states RequestState -->
| state | what it takes |
|---|---|
| `pending` | `accept` → `accepted` · `reject` → `rejected` · `answer` → `answered` · `cancel` → `cancelled` · `expire` → `expired` · `fail` → `failed` |
| `accepted` | `accept` no change |
| `rejected` | `reject` no change |
| `answered` | `answer` no change |
| `cancelled` | `cancel` no change |
| `expired` | `expire` no change |
| `failed` | `fail` no change |

`ask_user_questions` takes `answer`; `request_confirmation`, `request_checkbox_confirmation`
and `suggest_tasks` take `accept` and `reject`; `request_item_verdicts` takes `answer` and
`reject`. All of them take `cancel`, `expire` and `fail`.

### A product

<!-- states ProductState -->
| state | what it takes |
|---|---|
| `draft` | `activate` → `active` · `ask_review` → `ready_for_review` · `merge` → `merged` · `close` → `closed` · `fail` → `failed` · `archive` → `archived` |
| `active` | `activate` no change · `ask_review` → `ready_for_review` · `merge` → `merged` · `close` → `closed` · `fail` → `failed` · `archive` → `archived` |
| `ready_for_review` | `ask_review` no change · `approve` → `approved` · `ask_changes` → `changes_requested` · `merge` → `merged` · `close` → `closed` · `fail` → `failed` · `archive` → `archived` |
| `approved` | `approve` no change · `ask_changes` → `changes_requested` · `merge` → `merged` · `close` → `closed` · `fail` → `failed` · `archive` → `archived` |
| `changes_requested` | `ask_review` → `ready_for_review` · `approve` → `approved` · `ask_changes` no change · `merge` → `merged` · `close` → `closed` · `fail` → `failed` · `archive` → `archived` |
| `merged` | `merge` no change · `archive` → `archived` |
| `closed` | `close` no change · `reopen` → `active` · `archive` → `archived` |
| `failed` | `fail` no change · `reopen` → `active` · `archive` → `archived` |
| `archived` | `archive` no change |

### A cost

<!-- states CostState -->
| state | what it takes |
|---|---|
| `unpriced` | `estimate` → `estimated` · `report` → `reported` |
| `estimated` | `estimate` no change · `report` → `reported` |
| `reported` | nothing |

### A routine

<!-- states RoutineState -->
| state | what it takes |
|---|---|
| `active` | `pause` → `paused` · `resume` no change · `archive` → `archived` |
| `paused` | `pause` no change · `resume` → `active` · `archive` → `archived` |
| `archived` | `archive` no change · `restore` → `paused` |

### A routine's run

<!-- states RoutineRunState -->
| state | what it takes |
|---|---|
| `received` | `coalesce` → `coalesced` · `skip` → `skipped` · `create` → `item_created` · `complete` → `completed` · `fail` → `failed` |
| `item_created` | `create` no change · `complete` → `completed` · `fail` → `failed` |
| `coalesced` | `coalesce` no change |
| `skipped` | `skip` no change |
| `completed` | `complete` no change |
| `failed` | `fail` no change |

## What is live

- **Runs** — admission, dispatch, claim, end, sweep and Stop are moves; an end is `Store.end`.
  `TaskLedger` reads, and writes rows over for nobody but a check.
- **Wakes** — every cause of a director's, the person's «Run now», the answers a task waits
  for. `team-wakes.json` is taken over once and not written any more.
- **Answers' trips** — `answerDeliveries`: the courier's claims, their proof, and the runs that
  read them (D246).
- **Sessions** — one per role, or per task of no team.
- The service opens and reads the store whole; `doctor` and `status` speak of it; the round
  flushes the outbox; between two rounds `EngineClock` looks when something is due.
- Lane 4's ledger and caps: a run is charged with its end (`RunEnd.costs`) and settled after it
  and at every round; the round counts the teams' conversations; a cap is looked at at every
  charge, when a wake is admitted (E-W4), at a start, at the launch, at exec's last look, before
  the process, and at every line a run says. A run only others' holds are in the way of stays queued.
- Lane 3's gate (`RoleGate`), files (`RoleFiles`) and goal, asked by the engine through
  `TaskExecutor.circuit`: a role that is kept still keeps its wakes, one that is over has its
  queued runs cancelled. What stops a role's run (`RoleDriverLive`) writes the Stop first, with
  `stopBy` `role` or, for its cap alone, `budget`.
- **Engine only, no caller yet**: `insertOnce`, and every table but `executions`, `runs`,
  `runEvents`, `runLogs`, `wakes`, `sessions`, `answerDeliveries`, and `roles` (read for its holds). `RetryPlan`'s verdict is
  noted and not acted on.
- `RunRecorder`, in the unit's exec: the run's log and its row of `runLogs`, `run.invocation`
  and `run.log`; on `runs`, `pid`, `pgid`, `processStart` (the kernel's
  ticks, the PID namespace and the boot),
  `workStarted` and `lastOutputAt`. These are no change of state: `version`, `updatedAt` and
  the older line stay as they were.

## A page per lane

Every lane: one step file and one test file of its own; `docs/04` with its own numbers; the
code map's rows of its own files. It reads any table. **It writes only its own**, and asks
another lane's function for the rest. It adds no column to a table of the contract: a table
beside it, keyed the same, is its own. It never touches `Store*.swift` beside its own step
file, `EngineRowCodec`, `SQLiteConnection`, `Engine*.swift` beside its own, `registro.jsonl`'s
shape or docs/10. A change the contract needs is asked of the one who integrates.

### Lane 1 · the run

- **Files**: `TaskRunner.swift`, `TaskRunner+Command.swift`, `TaskProcess.swift`,
  `LiveTaskProcess.swift`, `TaskExecutor+Exec.swift`, `TaskUnits.swift`; in the Core
  `ClaudeTaskRun.swift`, `TaskTokenMeter.swift`, `RunFailure.swift`,
  `RunFailurePatterns.swift`, `TaskSpec.swift`, `TaskResult.swift`.
- **Writes**: `runLogs`; on `runs` the columns it has while a run runs; `runEvents` of its
  kinds. The claim, `exited` and Stop's `move` are lane 2's (E-Q1, E-X1).
- **Kind of its own**: `run.watch`, what the person said of a quiet run (`decision`, `until`);
  `RunBoard` writes it and reads it (D252).
- **Not**: how a run is admitted, scheduled, retried or ended in the store (lane 2 calls
  `Store.end` with what lane 1 judged); wakes; `TaskLedger`.
- **Order**: until lane 2 has moved the starts, exec still goes through `TaskLedger`.
  E-E19's file and row need nothing of lane 2.

### Lane 2 · work and wakes

- **Files**: `TaskExecutor+Start.swift`, `+Resume`, `+Reap`, `+Queries`, `TaskExecutor.swift`,
  `TaskLedger.swift`, `TaskRecord.swift`, `TaskRunRecord.swift`, `Store/Store+Tasks.swift`,
  `TeamWaker*.swift`; in the Core `WakeBrake.swift`, `AssignedWork.swift`,
  `SessionRotation.swift`.
- **Writes**: `executions`, `runs` (admission, dispatch, lanes, end), `wakes`, `work`,
  `sessions`.
- **Takes over** `team-wakes.json`: its pending wakes are read into `wakes` by a step or a
  first write of its own, once, with a key made of the role and the moment, and the file is
  left readable. It is not imported before that, because nothing would read it.
- **Not**: what a run's output means (lane 1); what a cap allows (lane 4: `ExecutorCaps`,
  asked); the answer's row (lane 6: `Store.end` moves it).
- **First**: E-Q1 makes `launch`, `exec`'s end and `reap` moves; E-W1 writes wakes; then
  E-T1, and nothing starts by itself until its brakes are in.

### Lane 2's four parts

Work that goes on in parallel over lane 2's engine. Each writes its own files and the hook
named; the engine's own (`TaskExecutor.swift`, `+Start`, `+Dispatch`, `+Claim`, `+Exec`, `+End`,
`+Reap`, `+Resume`, `+Stop`, `EngineClock.swift`, `TeamWaker.swift`, `LampD/main.swift`, this page)
are the integrator's: a change there is asked for. A verb has a file of its own. Nothing starts a
run by itself while `RetrySwitch` is off (D242). `EngineCircuitSuite` is run before every ledger
line.

- **A, retries and limits** — E-T2…T9, T11, T12, T14, T15, T16, E-L1…L5, L7, E-R6, R8, R19, E-X6,
  E-W14, E-Q3. Core: `Work/RetryPlan.swift`, new `Work/Retry*.swift`, `Limits/`. Kit:
  `TaskExecutor+Retry.swift`, `LimitDesk*.swift`, `RetryDesk*.swift`. Suites: `RetrySuite`,
  `LimitSuite`. Hooks: `planned(after:)`, `noteRetry`, `dueRetries`; `LimitDesk.until`
  (a wake's `limitUntil`).
- **B, recovery** — E-R1…R5, R7, R9…R18, R20…R26, E-W12, W24, E-Q12, Q14. Core:
  `Teams/AssignedWork.swift`, `Work/ReleasePolicy.swift`, new `Recovery/`. Kit:
  `TeamWaker+Absences.swift`, `TaskExecutor+Recovery.swift`, `RecoveryDesk*.swift`. Suite:
  `RecoverySuite`. Hook: `recover(now:enabled:teams:stopped:)`, at the end of every look. R13, R16 and R20
  wait for E-Q15.
- **C, checkout, sessions, wakes** — E-Q15 and E-Q5 first; E-S1, S2, S3, S6, S7, S8, S10, S11, S12;
  E-W8, W9, W15…W19, W21, W22, W23; E-X4, X5; E-Q4, Q8, Q9. Core: `Work/NextSession.swift`,
  `Work/WakeAdmission.swift`, `Work/WakeReason.swift`, `Work/QueueLine.swift`,
  `Work/WakeWords.swift`, `Work/RewakeThrottle.swift`, new `Work/Checkout*.swift`. Kit:
  `TaskExecutor+Session.swift`, `WakeDesk*.swift`, `WakeAsker.swift`, `CheckoutDesk*.swift`.
  Suites: `SessionSuite`, `WorkSuite`, `WakeRulesSuite`. Hooks: `CheckoutDesk.claimed` (the claim),
  `.ended` (the end's own write), `.stale` (the last look).
- **D, folders** — E-K1…K8, E-T13, T17. Core: new `Folders/`. Kit: `TaskExecutor+Folder.swift`,
  `Worktree*.swift`. Suite: `FolderSuite`. Hooks: `place(_:)` (the launch), `folderHeld` (the
  launch's own transaction: what waits for a folder is queued, not refused).

**Part B's own (steps 24–26).** `recoveryActions` (24: one open record per project, item, cause
and fingerprint), `recoveryClaims` (25: every time lampd takes an item up by itself, pending then
queued or not_started) and `recoveryRuns` (26: each ended run looked at once); nobody else writes
them. `recover` runs at the end of every look (dropPointless, questions, ends, sweep, drive). With
`RetrySwitch` off it writes `recoveryRuns`, asks the question of an `unknown` run (E-R25), and
starts nothing. A run's own kind is `recovery.process_lost`; recovery's wakes have `actorKind`
lampd and `actor` recovery. An item's automatic starts count the runs whose task names it and
those a wake about it started, as the launch said it in the run's own events (`work.about`,
written in the launch's transaction): a hold takes a wake's run away, that event stays (E-R4). D329: a digest entry from a card lampd wrote itself, by the road it came in
(`RegistroDigest.lampdsRoads`, whatever author it names; not an answer, not a gift) makes its wake with
actor `lampd-card` (`WakeDesk.cardActor`), born held `automatic_off` (`WakeRound.ask(automatic:
false)`) and let go only when the retries are on; a run it starts is a repair under T9. The card is
read in the digest all the same. A role's own card wakes its director, never itself, and is kept
while the role's newest run of that item failed; the starts it causes count under the same cap
(`RetryDesk.isCardStart`, `work.card`). A block that says nothing (no reason of its own) waits for an
Org chart director that lampd starts (one that has not run yet is started with it) and whose last
run neither failed nor was cut short, or
that wrote its note on it (D207, `AssignedWork.Facts.directed`, read by `RecoveryDesk.directed`);
otherwise it is an absence. A reason of its own is judged as E-R2 says. A project's absences are
one signal (`AssignedWork.key`, D207): the first three named, «and N more»; a card of one item from
before passes; with none left the signal passes and closes.

### Lane 3 · roles

- **Files**: in the Core `RoleProposal.swift`, `TeamFormat.swift`, `TeamDraft.swift`,
  `TeamWriter.swift`, `TeamsConfig.swift`; in the kit `TeamCommand.swift`, and new ones for
  the lifecycle and its worker.
- **Writes**: `roles`, and tables of its own. Step 32: `teamSaves`, `teamSaveFiles`,
  `teamHeads`, `teamLooks` (a team's files and who changed them, D270), `roleSwitches` (what
  the person allows a role, D272), `roleDrafts` (D274).
- **Gives** one function to put and to take away a hold, for lane 4 and for STOP; to lane 2
  `RoleAssignDesk.given` (what giving an item does, and the key its wake is made with, T-C12)
  and `RoleAssignDesk.assign` (whether a role may be given work, a routine among it).
- **Asks** lane 4's `BudgetBook.set` for the cap a role was hired with, or that its team's
  settings change, in the transaction that says it.
- **Not**: whether a wake runs (lane 2 asks the role's state); the STOP files, which the
  guard reads when the service does not answer, and which stay.

### Lane 4 · costs

- **Files**: in the Core `Costs/`, `ExecutorCaps.swift`, `TranscriptTokens.swift`; in the kit
  `Costs/`, `Budgets/`, `TaskExecutor+Caps.swift`, `ExecutorWindows.swift`, `TeamSpend.swift`.
- **Writes**: `costEvents`, and its own tables. Step 40: `costReceipts` (every receipt of a
  run, never changed), `costRuns` (how a run stands: `settled`, `partial`, `waiting`,
  `none`, `debt`), `costDetails` (what an event says besides its columns), `costTranscripts`
  and `costMessages` (how far each transcript was read; headless messages kept aside),
  `costAccounts` and `costAccountRevisions`. Step 41: `budgetPolicies`, `budgetIncidents`,
  `budgetReservations`, `budgetLive`, `budgetStops`, `budgetLog`. Step 42: `costHellos` (a hello
  of a role's test, from before it to its figure).
- **Gives** lane 2 the cost events of a run, to put in `RunEnd.costs`: they are in the run's
  own transaction (`RunCosts.forEnd`). Not given, the run is settled after its end
  (`RunCosts.settle`), by the same keys: both is as one. **Reads** lane 1's kept files:
  `task-results`, `task-usage`.
- **Gives** whoever admits work, each in the caller's transaction: `BudgetBook.admit` (the
  hold is made with it), `recheck` before the process, `hold` (why a scope is held now),
  `TaskExecutor.budgetBlocks` for a wake's receipt.
- **The hold of a role** (T-L02) is `BudgetBook.hold`: read from its caps, stored by nobody of
  lane 4. Of a cap over the role itself lane 3 is told in the same transaction
  (`RoleGate.budget`). A raise lifts it and touches no other hold (D258).
- **A fence, not a wall**: the verbs and the desk refuse an agent (`Caller`), a cap's card is
  `lampd`'s alone to write (`ItemReserved`, read by the fold); a program of the same account can
  still write the store, the Registro or the socket (D258).
- **Reads** `runs.stopBy`: a run somebody other than `budget` was asked to stop is a
  person's, and no raise starts it again (D260).
- **Not**: the pause of a role (lane 3's function), `runs.costUsd` and `runs.tokens` (the
  run's end), stopping a process: a run's own exec is told at its next line, and past its
  grace its unit is stopped (`UnitStopper`).

### Lane 5 · schedules

- **Files**: new ones: the cron in the Core, the tick and `lampd routine` in the kit.
- **Writes**: `routines`, `routineTriggers`, `routineRuns`, and revisions of its own (50–59).
  Step 50: `routineRevisions` (kept, never changed), `routineDetails`, `routineTriggerDetails`
  (put away, standing, the address of a call, its test, its last call; never its key),
  `routineCalls` (the calls that made no run), `routineTestReceipts`, `routineRunDetails` (what a
  run was of), `routineSwitches` (the clock, off), `roleTimers`, `routineOffers`.
  Step 51: `interviews`, `interviewProposals` (a first task's plan and what the person said).
  Step 52: `routineRunDetails.passedAt`. Step 53: `interviews.way` and `words`, `interviewQuestions`
  (what the role asked, and the person's answers).
- **Reads**: `wakes`, `runs`, `work`, to say whether a run's item is live or over; `roles`, to say
  whether a role may be given work; `costEvents`, for the day's cap of a role's timer.
- **Makes** an item in the Registro with `post`, and a wake through lane 2's admission.
- **Not**: a timer of its own that starts anything before lane 2's brakes are in; `runs`.

### Lane 6 · requests and products

- **Files**: `RegistroCommand*.swift`, `AnswerCourier*.swift`, `SessionBoxes.swift`,
  `ItemReach.swift`, `ItemPickup.swift`, `ItemDesk.swift`, `TaskExecutor+Items.swift`,
  `Options.swift`; in the Core the `Item*` files.
- **Writes**: `requests`, `products`, `answerDeliveries`.
- **An answer and its delivery are one**: the delivery's row and `post(answered…)` in one
  `Store.write`.
- **Not**: the shape of an item or of an event (docs/10), the fold of the lines there are;
  `wakes`, asked of lane 2; `Store.end`.

### What every lane meets

`Sources/LampD/main.swift` and `LampDArguments.swift` (a verb's lines), `LampDDoctor.swift`,
`Scripts/bite.sh`, `docs/04`, `docs/05`: add at the end of your own block, never reorder; the
one who integrates merges them. `LampDService*.swift` and `RegistroRound.swift`: one call, in
a line, to a function in a file of your own.
