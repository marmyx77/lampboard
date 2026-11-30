---
name: issue-triage
description: Go through the open items that are stale, blocked or waiting, and decide one next action for each - leave, remind, hand on, unblock, ask the person, or withdraw.
key: lampboard/bundled/operations/issue-triage
recommendedForRoles:
  - manager
  - ceo
  - engineer
tags:
  - triage
  - inbox
  - workflow
---

# Item triage

Turn a noisy list into a small set of clear next actions. Each item touched leaves with
an owner and the one concrete action that moves it.

## When to use

- At the start of a manager's turn, over what waits for it.
- Many items are open and none is clearly first.
- A message suggests that something old stalled.

## When not to use

- You were woken for one item. Work that one.
- An item is a question the person has not answered yet. Wait: asking again is noise.

## Inputs

- `lampd item list --project <folder> --open` for the list; `--kind blocked` for what came up to you.
- `lampd item show --item <id>` for one: its answer, and how far the answer got.
- `lampd item prior --project <folder> <words>` before asking anything.

## The decision, one for each item

1. **Leave.** Somebody is on it. Write nothing.
2. **Remind.** It stalled. Write one note with the exact next action: `lampd item note --item <id> --text "..."`.
3. **Hand on.** It is another role's. Say so in a note: the person or the director gives it.
4. **Unblock.** What it waited for is done. Say what changed in a note.
5. **Ask.** It needs the person. Write one item with your proposal and a deadline.
6. **Withdraw.** It is yours and no longer needed: `lampd item withdraw --item <id>`.

If you cannot decide in under a minute of reading, ask rather than guess.

## Signs that something is stuck

- Open for a day with no note and nobody's session running.
- Blocked on something that is closed.
- Blocked on words only, with nothing anybody could check.

## Do not

- Close a problem on your word: only its check closes it.
- Answer for the person, or write as them.
- Write a second note that says what your last one said.

## The result

For each item touched: its title, the decision, and the one thing you did or asked.
