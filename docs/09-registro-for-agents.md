# The Registro, for the agents

What an agent writes so that the person sees it, and reads back what they
answered (D191). A project's directives point here; the words below are the
ones `lampd` reads.

## Asking the person

Decide alone what the project's directives let you decide, and write the
decision down. Ask only for what is the person's, and always with your proposal
and a deadline:

```sh
lampd item new --kind question --project <folder name> \
  --title "Raise the preview cap to 150 \$?" \
  --option keep="Keep 60 \$" --option raise="Raise to 150 \$" \
  --recommended keep --only-you-option raise --deadline +60m
```

- `--recommended` is what happens if the person does nothing. An option only the
  person can take (`--only-you-option`) is never the default.
- A question with a proposal and no deadline is refused.
- `--act '<json>'` freezes what the proposal would run: typed parts — `type`,
  `summary`, `command`, `cwd` — and the preconditions to check again, each with a
  `check` command that exits 0 while it holds (one without a check never holds). Only an act the rule calls reversible may ever run
  at a deadline, and only where the project switched it on.
- The command prints the item's id — the existing one's, when the same request was
  already there. Give a question a stable `--identity`: asked again after the person
  answered, it is not asked again, and the command prints `<id> already answered:
  <answer>` and, on a line of its own, `Answered on 28 Nov to: «…»`: read it, because other words
  alone do not ask anew. With other options, steps or pictures it is asked anew; a question that
  is another one has another `--identity`. Later, `lampd item show --item <id>` says
  whether it is still open, the answer, and how far the answer got («delivery»).
  What the person writes in your conversation never touches an item: when it
  settles one, take your question back with `lampd item withdraw`, and say what you did.
- The item is yours: filed from a Claude Code conversation of that project, it
  carries its id without being told (`CLAUDE_CODE_SESSION_ID`); `--session <id>`
  says another. With neither, its words go to its role's conversation (`--role`),
  or to the project's director's; with none of them they reach nobody, and the page
  says so before the person writes.
- The answer comes to you: when the person
  answers, on the phone or in the Hub, `lampd` puts one message into your
  conversation — `Answer from the person on <id> «<title>»: <answer>. Act on it; if
  it no longer applies, say so with lampd item note.` It is sent once, through
  Claude Code's own message box, while your session runs on that machine; a session
  that is not running gets it at the first Registro round after it starts again, with
  the moment it was given when that is more than an hour before. One that does not
  arrive comes back in front of the person, once. Act on the answer as on the
  person's; when it no longer applies, say why with `lampd item note --item <id>
  --text <why>`.
- Taking a question back: `lampd item withdraw --item <id>`.
- `lampd item message --session <id>` is a write, not a lookup: it says that a message
  came into that conversation, which closes the questions the net caught there. To
  read, use `item show` and `item list`.

Where `lampd` is not at hand, end the turn with the block the net reads:

```
QUESTION FOR YOU: <the question, ending with ?>
PROPOSAL: <what you would do>
DEADLINE: <YYYY-MM-DD HH:MM>
```

A question left at the end of a long answer is read too, but held back for half an
hour so that you can ask it properly first.

## What the person's page needs

An item's page offers the person a way forward. Write it, do not describe it:

- `--step "<command>"`: the command they run, whole, with a Copy button. Not prose.
- `--why "<words>"`: why only they can do it.
- `--link https://… --link-title "pull request 12"`: an «Open pull request 12» button.
  Web addresses only.
- `--check "<command>"`: one command that only looks, and exits 0 once it is done.
  The page shows it, and «I did it» runs it at once: done, or «Not yet». Without it a step closes on the
  person's word, the page says so, and they may take it back for a week; a problem waits for its own probe.
- `--if-nothing "<words>"`: what happens if they do nothing. Always.
- `--do '<json>'`, once a step, in order: `text`, and when they help `note`, `command`,
  `link` (`url`, `title`), `who` (`agent` for a step you do). `--ask-file "<name>"` asks for a
  picture, once each.
- `--with <item>`, at most three: done in the same visit, each is shown beside the other.
- `--estimate <minutes>`, `--not-between "15:00-22:00 after the final"`, `--closes-when "<words>"`,
  `--suggest <project/role>` (who could take it), `--option-detail id="<what it does>"`.
- `--cause <item>`: another sign of an open item's cause. It becomes a signal of that item.

A title is at most ten words. `lampd item new --help` has an example per kind. What an item
lacks is said when it is written, and `itemFormat: enforce` in `config.json` refuses it.

Before asking, look for what was decided: `lampd item prior --project <folder> <words>`. A
strong match is put beside the question by itself.

The person's words on an item come as `Message from the person on <id>…`, with the path of
each picture. Answer with `lampd item say --item <id> --text "…"`, and `--back` when it is
their turn again. `lampd item resolve --item <id> --result "<what came of it>"` settles it:
it is taken only after the person's words on that item, and refused once you asked
something else. Written again with its `--identity` and other words, options or steps, an open
item asks the new thing: the person sees it, and an answer to the old one is refused. Time settles nothing: with no word you are reminded once, two
hours after you took it up, and the person sees *no word back*. Reply in the language of
their message; a new item is written in the language the command asks for.

They go on every kind. A problem with none of them, and no `--gesture`, tells the
person there is nothing for them to do: when it is a login or a merge only they can
do, say so with `--gesture --step …`. Written again with the same `--identity`, an
open item takes the new step, reason, check or link.

When the person gives you an item, one message comes into your conversation: `From
the person's Inbox, given to you: <id> «<title>» [<project>]…`. Decide it under the
project's rules and write the decision (`lampd item new --kind decided`). An undo
comes the same way: `Undo from the person on <id> …`. Put it back, or say with
`lampd item note` why it cannot be.

## A problem

A problem is a state, with the way to know whether it is still true:

```sh
lampd item new --kind problem --project <folder> --title "No data from the live feed" \
  --identity live-feed --every 300
lampd item probe --project <folder> --identity live-feed --fail    # each check that fails
lampd item probe --project <folder> --identity live-feed --ok      # each check that passes
```

It shows after fifteen minutes down, closes by itself after two passing checks, and
reopens as the same item if it falls again within a week. Never close it on your
word: "fixed" is a passing check, not a sentence. The block form:

```
PROBLEM: <what is broken>
HOW IT IS CHECKED: <the check that says it>
```

and, when the check passes again, `RECOVERED: <what>`.

## What only the person does

Root, an App Store or external TestFlight submission, a message or a post to people
outside, a payment, a key or a secret changed: `lampd guard`, Claude Code's
`PreToolUse` hook, refuses them even with permissions skipped, and while STOP is on
it refuses everything. Ask instead, and say why you cannot do it yourself. The
brake itself — `lampd resume`, `lampd away`, answering for the person — is the
person's too.

A project installs the hook as `PreToolUse` with the command
`sh -c '"$HOME/.local/bin/lampd" guard 2>/dev/null; exit 0'`, so that a `lampd`
that cannot answer never blocks the work.

## In an Org chart team

A role's questions and steps for the person go to the director as `blocked` items.
The director tries first; it brings to the person only what is theirs. A step only
the person can take reaches them by itself after half an hour, with the director's
note (`lampd item note --item <id> --text …`). The director reads what waits for it
with `lampd item list --project <folder> --kind blocked --open`. Whatever wakes the
director asks `lampd item digest --project <folder> --since <last> --last <fingerprint>`
first: it exits 3 when nothing changed of class, and the director is not woken.

## Rotating a long session

A director or a role that runs for days is replaced by a fresh session, between
turns, when `lampd rotation --session <id> --cwd <folder> --instructions <fp>`
says `"rotate"` (past 150k of context, cold after 55 minutes, or new
instructions). The fresh session starts from `lampd handoff --session <id>`, and
the old one's items follow with `lampd item relink`. Keep the `instructions`
fingerprint the command prints at the start, and pass it back each time.

## When an owner is gone

When a role is removed, a project leaves the team, or a conversation is ended for
good, its open items are not orphaned: `lampd item gone --owner <project/role |
project#session>` passes them to the director in an org-chart team, and to the
person otherwise, or when it is the director that is gone. The Inbox says «Its
owner is gone: passed to …».

## Running a task

A task is run headless with a spec, and answers in the contract every adapter
shares. There are two adapters: `claude`, built in, and `command`, any executable
you name.

```sh
lampd task run --spec task.json
```

```json
{"id": "t1", "adapter": "claude", "folder": "/abs/path/to/project",
 "instructions": "Write the summary in summary.md.", "session": null,
 "maxTurns": 20, "tokenBudget": 2000000, "configDir": null, "timeoutSeconds": null,
 "inactivitySeconds": null, "model": null, "effort": null,
 "appendSystemPrompt": null, "steer": null, "planFile": null}
```

- With `"adapter": "claude"` it runs `claude -p --output-format stream-json --verbose` in the folder, the
  instructions on standard input, `--resume` and `--max-turns` when the spec says
  so, `--model`, `--effort` and `--append-system-prompt` when the spec says so (a model the
  installed Claude Code is too old for is refused before anything starts),
  `CLAUDE_CONFIG_DIR` from `configDir`. A `session` that is no Claude Code id (a UUID)
  is not resumed, and one that does not exist is replaced by a fresh one, once (D217). Edits are accepted; the tools are Read,
  Write, Edit, Glob and Grep; permissions are never skipped. Never the home folder.
- It prints `id`, `adapter`, `outcome`, `text`, `session` (the one to resume),
  `tokens` (`input`, `cacheWrite`, `cacheRead`, `output`, `calls`), `failure`
  (`category`, `detail`, `resetsAt`, and beside them `code`, `family`, `source`,
  `cause` and `link`) or `null`, `costUsd`, `items`, `products` (the files it wrote),
  `startedAt`, `endedAt`, `run` (what it left beside its answer: the model, receipts,
  whether the count is the whole, the signal that ended it, the session it replaced,
  what was stopped). Every key is there; an absent value is
  `null`.
- `pass` (exit 0) is a result that says success, with a text: how the process exits
  after it changes nothing. `fail` (exit 1): a failure with its category —
  `loginRequired` is the person's, `quotaExhausted` waits for `resetsAt` or, with none,
  for the person, `transient` is a busy provider or a lost connection — and its `code`,
  finer; `unclassified` is a failure nobody can name, and is shown (D215). An empty text
  is «empty result». Nothing is retried by itself. `cantTell` (exit 3): the run could not
  start, ran past its time (`timeoutSeconds`, an hour when it says none, 0 for no end),
  did nothing for thirty minutes (`inactivitySeconds`, 0 for never), was stopped from outside, or left no result record. A malformed spec exits 2 and runs nothing.
- With `"adapter": "command"` the spec also has `command`, the absolute path of an
  executable. lampd runs it with no arguments in the folder, writes the spec's
  JSON on its standard input, and stops it at the same deadline. It writes one
  JSON object on standard output: `id` (the spec's), `outcome`, `text`, `tokens`
  and `products` are required; `session`, `failure` and `costUsd` may be there.
  The same rules judge it: a pass needs a clean exit, a text and no failure; an
  empty text is a fail, «empty result»; an answer that is not JSON, misses a
  field or names another task is `cantTell`. lampd fills in `adapter`, the dates
  and `items`.

  ```json
  {"id": "t1", "adapter": "command", "command": "/usr/local/bin/my-agent",
   "folder": "/abs/path/to/project", "instructions": "Write the summary."}
  ```
- `tokenBudget` counts the four counters together; the run is stopped at the
  line that passes it, and fails.
- The blocks of the final text (`QUESTION FOR YOU`, `PROBLEM`, …) come back as
  `items`, as the net would make them; writing them to the Registro is the
  caller's.

### The same task as a unit of its own

`lampd task start --spec task.json [--auto]` runs the task as a transient systemd
user unit, `lampboard-task-<id>`, and returns at once (exit 0 launched, 3 held by a
cap or queued, 1 refused or failed). The id is letters, digits, `.`, `_` and `-`.

- Its row is written before `systemd-run` is called. A run whose unit is gone is ended
  with what it left; a start that times out, or a run that cannot be proven dead, leaves
  the task `unknown`. Nothing is tried again by itself.
- `lampd task stop --id <id>` (or `--project p --role r`) stops its run: what was asked is
  written first; exit 0 when nothing of it is alive, 3 when that is not proven yet.
- The unit writes the result, the items of its final text into the Registro, and
  the task's end. A task whose text asks the person something is `deferred`: no
  process is left alive. With `executor` on, the round starts it again by itself,
  once, when every item it waits on is answered, on its last session and told the
  answers; they are delivered when that run ends well, and go with the next one otherwise. A director's
  wake is not resumed: its next wake reads the answer in its digest. `lampd task
  resume --id <id>` does the same by hand.
- Caps are costs: one task may spend 5% of the five-hour window (about 2.8 $, from
  a measured run); `--auto` runs together 40% of the five-hour window, or 20% of
  the week on an account without one. A run that says its cost is held by its
  dollars; its tokens count only when it says none (about 787k for one task). A
  task past a cap is `suspended` with one item that says why; a signed-out account
  holds its tasks with one only-you item. `task resume` lets it go on. The figures
  are the `caps` object of `config.json`.
- `lampd task list` shows each task and its last run.

### A run followed

- `lampd task live [--json]` says what each run going does: the tool it asked for last and
  its file, its last words, how long it has written nothing. With `--id <task> --run <n>`,
  one run, whatever became of it, with its last words once it has ended.
- `lampd task log --id <task> [--run n] [--follow] [--show tools|errors] [--find words]`
  reads a run's log, while it goes and for thirty days after it ended; `--json` is a page
  with the place to go on from (`next`, or `start` for what is before it). A hole, a line
  that cannot be read and an end with no last word are said. Credentials are out of it
  before it is written.
- A run that has written nothing for five minutes is said to be quiet, for fifteen, to be
  perhaps stuck. `lampd task quiet --id <task> --wait 30 | --fine` is the person's word on
  it, for that run only, and is refused from inside a run or a Claude Code session.
  Nothing is stopped and nothing starts because a run is quiet.
## Teams

A team is a folder: `TEAM.md` names it and its manager, each role is
`agents/<role>/AGENTS.md` (the text under the header is what the role reads, and
`reportsTo` its place in the chart), and `.lampboard.yaml` says how it runs:

```yaml
schema: lampboard/v1
mode: org            # or flat: no director, roles wake by task
director: ceo        # the top of the chart: TEAM.md's manager
account: default     # every role runs on it; a role never chooses its own
budget: 3000000      # a proposal, in tokens a week: no cap until the person sets one (`lampd budget set`)
roles:
  qa:
    agent: claude    # antigravity, opencode, command (your own), codex, consult
    wake: timer      # or task
    every: 120       # minutes, for a timer
    runs: task       # tmux, terminal
    permissions: deny  # skip; ask only for a role in a session open in front of the person
    tokens: 500000   # a proposal, a week: the same
```

`lampd team check <folder>` says what is wrong, one sentence per problem, and exits 1.
It reads only the team's files: `TEAM.md`, the sidecar, and what sits under
`agents/`, `skills/` and `projects/`; the project's own README, `CLAUDE.md` or
`AGENTS.md` are not the team's.

The Hub writes a team with `lampd team apply --folder <abs> --files -` (the files as
`{"files": {path: text}, "remove": [role]}` on standard input): checked before
anything is written, then registered in `teams.json` with its folder and roles. A
role that leaves passes its open items on, as `lampd item gone` does, and its folder
is kept under the state directory's `removed-roles/`, never deleted.
`lampd team live` prints every team as it runs, which the Mac draws in the Hub.

**A team that is there is the person's to change.** You read it (`lampd role files`, `read`,
`chart`, `show`, `lampd team history`, `diff`) and change none of its files, your own words
among them: say in a question what you would change. What a run changes of them on the disk is
asked of the person, who keeps it or puts it back (D271).

**Giving work.** `lampd item give --item <id> --to <project/role>`, or an item you write for
another role. Told that a role takes none — it ended, is paused, is not below you, its person
turned it off — do not try another way: keep it, or say so to the person. Nor hand work back to
who handed it to you.

### Propose a role

1. **Who you are**: your project and your role. A role may propose another until the person
   says no (`lampd role may`). Told that it is final, do not ask in another way: say in your
   report what is not getting done.
2. **What there is**: `lampd role chart --project <folder>` and `lampd role list`. A role that
   could do it already is not a new one.
3. **Its words**: one short paragraph of who it is and what it owns. `lampd role template` has
   four to start from (`"template":"qa"` in the proposal takes one); with neither words nor a
   template it gets the standard ones. No manual of work: the project's files and its skills
   are that.
4. **How it runs**: it wakes for a task and is denied what it would have to ask, unless the
   proposal says otherwise. A timer, `permissions: skip`, a skill or a tool that reaches out
   of the folder: say why in `why`.
5. **Look it over**: the name says what it owns; `reportsTo` is a role that is there; no key
   or password in its words; `from` names the items it comes from.
6. **Send it**, once:

```sh
lampd item new --kind role_proposal --project <folder> --role <you> --title "Add a role: Growth" \
  --proposal '{"role":"growth","name":"Growth","why":"Nobody follows up on sign-ups.",
               "instructions":"You follow up on each sign-up within a day.","tokens":300000,
               "reportsTo":"ceo","estimatedTokens":120000}'
```

   The fields: `role` `name` `why` `tokens`, and when needed `instructions` or `template`,
   `title` `reportsTo` `agent` `skills` `tools` `wake` `every` `runs` `permissions` `host`
   `estimatedTokens` `from`. One it does not know is refused, and each thing wrong is said.
7. **The same words again** are the same proposal, and answer with its item. Other words for
   the same role are refused while the first is open: withdraw it (`lampd item withdraw`).
8. **What comes of it**: nothing is written until the person says yes, from any device; you do
   not answer it. A yes writes the role, starts its agent once to say hello, and settles the
   item when the role is ready; when it is not, the item is the person's again with why. It
   has no default and no deadline: after seven days unanswered it becomes «Not now». In an
   org chart a role's proposal goes to the director first, like its questions; a yes the person
   gives it there is a yes.
9. **Asked to change**: the person's words on it are what to change, and neither a yes nor a no.
   Propose the role again, changed, under the same role of yours: what was asked is put beside
   it. The same words again are refused.

Whatever wakes a director asks the brake first:
`lampd team wake --project <folder> --trigger message|blocked|digest|timer`. It
prints `run …` with the digest to start the director with (exit 0), or `skip …` /
`hold …` with the reason (exit 3): nothing that no run has read, wakes gathered into one,
too soon, or slowed after runs that moved nothing. The person's message always runs.
When the director's turn ends, say `lampd team done --project <folder>` (`--failed` if it
failed: what it had read is then read again by the next); `lampd team log` shows every
skip and hold. A director that lampd runs itself (`executor` on, its project in `teams`) is
never handed over: the answer is `queued …`, exit 3, and lampd starts it.
