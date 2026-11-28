# The Registro, for the agents

What an agent writes so that the person sees it, and reads back what they
answered (D191). A project's directives point here; the words below are the
ones `lampd` reads.

## Asking the person

Decide alone what the project's directives let you decide, and write the
decision down. Ask only for what is the person's, and always with your proposal
and a deadline:

```sh
lampd item new --kind question --project <folder name> --session <your session id> \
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
  <answer>`. Later, `lampd item show --item <id>` says
  whether it is still open, the answer, and «maybeAnswered» when the person wrote
  in the conversation without answering the item: then confirm with
  `lampd item resolve --item <id>`, or ask again.
- Taking a question back: `lampd item withdraw --item <id>`.

Where `lampd` is not at hand, end the turn with the block the net reads:

```
QUESTION FOR YOU: <the question, ending with ?>
PROPOSAL: <what you would do>
DEADLINE: <YYYY-MM-DD HH:MM>
```

A question left at the end of a long answer is read too, but held back for half an
hour so that you can ask it properly first.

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
shares, Claude Code's and the others':

```sh
lampd task run --spec task.json
```

```json
{"id": "t1", "adapter": "claude", "folder": "/abs/path/to/project",
 "instructions": "Write the summary in summary.md.", "session": null,
 "maxTurns": 20, "tokenBudget": 2000000, "configDir": null}
```

- It runs `claude -p --output-format stream-json --verbose` in the folder, the
  instructions on standard input, `--resume` and `--max-turns` when the spec says
  so, `CLAUDE_CONFIG_DIR` from `configDir`. Edits are accepted; the tools are Read,
  Write, Edit, Glob and Grep; permissions are never skipped. Never the home folder.
- It prints `id`, `adapter`, `outcome`, `text`, `session` (the one to resume),
  `tokens` (`input`, `cacheWrite`, `cacheRead`, `output`, `calls`), `failure`
  (`category`, `detail`, `resetsAt`) or `null`, `costUsd`, `items`, `products` (the
  files it wrote), `startedAt`, `endedAt`. Every key is there; an absent value is
  `null`.
- `pass` (exit 0) is a clean exit with a text and no failure. `fail` (exit 1): a
  failure with its category — `loginRequired` is the person's, `quotaExhausted`
  waits for `resetsAt`, `transient` is retried, an empty text is «empty result».
  `cantTell` (exit 3): the run could not start, ran past its hour, or left no
  result record. A malformed spec exits 2 and runs nothing.
- `tokenBudget` counts the four counters together; the run is stopped at the
  line that passes it, and fails.
- The blocks of the final text (`QUESTION FOR YOU`, `PROBLEM`, …) come back as
  `items`, as the net would make them; writing them to the Registro is the
  caller's.
