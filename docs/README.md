# lampboard documentation

This folder exists for a precise reason: **whoever comes next should not have to
pay again what this project has already paid.**

lampboard is a two-hundred-and-forty-pixel widget, but it balances on four
things that are documented nowhere — the Claude Code hooks, the files the VS Code
extension leaves on disk, the way macOS decides whether you may touch another
application's windows, and what each terminal's dictionary, CLI or socket will
tell you about which tab a process lives in. Each of them has a trap that shows
up as "sometimes it doesn't work", and each has already swallowed at least a day.

## Where to start

It depends on why you are here.

| If you want to… | Read, in this order |
|---|---|
| **use it** | the main [README](../README.md), and nothing else |
| **set it up on your machines** | [the setup guides](guides/README.md): one Mac, a Mac and a Linux machine, and a worked example |
| **understand how it works** | [01 architecture](01-architecture.md) → [02 Claude Code](02-claude-code.md) |
| **change the code** | [01](01-architecture.md) → [05 map](05-code-map.md) → [06 working here](06-working-here.md) |
| **understand why it's like this** | [04 decisions](04-decisions.md) |
| **avoid repeating other people's mistakes** | [07 traps](07-traps.md) — if you read one file, read this one |
| **touch windows, permissions, signing** | [03 macOS](03-macos.md) |
| **add or trust an automated check** | [08 gates](08-gates.md) |
| **write to the Registro as an agent** | [09 the Registro, for the agents](09-registro-for-agents.md) |
| **draw the Inbox on an app** | [10 the Inbox, as the apps read it](10-inbox-payload.md) |
| **write to the engine's store** | [11 the engine's contract](11-engine-contract.md) |

## The documents

**[01 · Architecture](01-architecture.md)**
The complete flow of an event, from Claude Code emitting it to the dot changing
color. The layers, the boundaries, why the state has two sources instead of
one — and how sessions on other machines and in terminals join the column.

**[02 · Claude Code from the outside](02-claude-code.md)**
Everything this project worked out by reverse-engineering Claude Code 2.1.220
(and re-checked against 2.1.247):
the hook events and the exact shapes of their payloads, the extension's lock
files, the session files, the VS Code extension's URI handler. Nothing here is
officially documented. Every claim states **how it was verified**.

**[03 · macOS: permissions, windows, signing](03-macos.md)**
TCC and its distinct authorizations — one per application a click has to talk
to — the "responsible process" attribution that makes every check run from a
terminal a liar, System Events and window ordering, how a click finds a terminal
tab through the process tree, code signing and why the ad-hoc kind breaks the
permissions on every build.

**[04 · Decisions](04-decisions.md)**
Every non-obvious choice with its reason and the alternatives that were
discarded. Includes the **negative** decisions: what was decided against, and
why that reason still holds.

**[05 · Code map](05-code-map.md)**
File by file: what it contains, why it exists, what you would break by touching it.

**[06 · Working here](06-working-here.md)**
Build, test, diagnose. The two suites and why there are two. The rules the
project has given itself, every one of them derived from a concrete mistake.

**[07 · Traps](07-traps.md)**
The catalogue of the defects found, each with its symptom, cause, correction and
lesson. It is the most useful document of the set, because every entry is a day
of work you won't have to repeat.

**[08 · The gates](08-gates.md)**
Every automated check, what proves it still works, and which of them are allowed
to block. Written after a guard that had never examined a single file spent
weeks printing a green tick.

**[09 · The Registro, for the agents](09-registro-for-agents.md)**
What an agent writes so that the person sees it — a question with its proposal and
deadline, a problem as a state — and how it reads the answer back (D191).

**[10 · The Inbox, as the apps read it](10-inbox-payload.md)**
The payload, the trip of the person's words and what proves each stage, the verbs, the
pictures, the history by the page, the language.

**[11 · The engine's contract](11-engine-contract.md)**
What a run, a wake, a role, a delivery, a request, a product, a cost and a routine are: the
tables, the states, who writes each column, and what going back to an older `lampd` means.

## Other documents in the project

| File | What it is |
|---|---|
| [README.md](../README.md) | the front door: what it does, how to install it, how to use it |
| [guides/](guides/README.md) | the setup guides: [one Mac](guides/one-mac.md), [a Mac and an always-on Linux machine](guides/mac-and-node.md), [a worked example](guides/example-founder.md) |
| [Contracts/assumptions.md](../Contracts/assumptions.md) | every undocumented thing we depend on, where the code leans on it, and what breaks when it goes |
| [PLAN.md](../PLAN.md) | the development plan with the outcome table |
| [WORKLOG.md](../WORKLOG.md) | the chronicle of the execution, in chronological order |

A plan for work not started yet goes in `docs/plans/`, one file each, with the
review it went through; it leaves when its decision has landed in
[04](04-decisions.md) and its chronicle in `WORKLOG.md` — the terminal-sessions
plan of 27 August 2026 was the first to.

That folder is **not in the repository**. It never emptied itself the way this
paragraph describes, so it is ignored instead: a plan is scaffolding, and what
survives it is the decision it produced. If you are reading a decision here and
want to know what it was weighed against, the argument is in `04` beside it and
the chronicle is in `WORKLOG.md`, not in a folder of drafts.

`PLAN.md` and `WORKLOG.md` describe **how we got here**; this folder describes
**where it arrived**. If the two contradict each other, the code is right: report
it and fix the documentation.

## The language of this repository

**English, everywhere, without exceptions.** Every tracked file: documents,
comments, commit messages, script output, test names.

The project is thought about and argued over in Italian, and that is where it
should stay — in the conversation, in the plans that never enter here, in
whatever anybody writes to themselves. What ships is English, because a
repository that mixes the two makes a reader guess which parts were meant for
them.

It is a gate, not a paragraph. `check-docs.sh` reads every tracked file against
`Scripts/italian-words.txt`, a list of function words that carry no meaning in
English and appear in no identifier, and `bite.sh` proves it twice: once by
planting a sentence, once by emptying the list — because a check that has quietly
stopped asking looks exactly like a repository with nothing to find.

When it was written, it found three occurrences, all of them the same quoted
sentence kept as evidence for a decision. They were translated rather than
exempted. A rule that ships with an exception has stopped being inflexible on its
first day, and what mattered about that quotation was what it said, which
survives translation.

## No private names

The repository is public; the machines, people and projects of whoever writes it
are not. Examples use generic names — the node, the test Mac, the person,
`example.com` — and a gate keeps it so. `check-docs.sh` breaks every tracked file
into words and looks each one up in `Scripts/private-names.sha256`, salted
fingerprints of a list that never enters the repository
(`Scripts/private-names-update.sh` writes them from it). It reports where, with
the word masked. The one exception is the author's name on a copyright line of
LICENSE, NOTICE and README.md.

## A note on tone

The comments in the code and these documents explain **why**, not **what** — the
what is what the code says. Where a comment looks verbose, it usually recounts a
defect that cost dearly: `SessionState.status`, `VSCodeFocuser.windowTitles` and
`AccessToken` are the three places where it is worth reading everything before
changing a line.
