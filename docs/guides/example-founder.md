# A worked example: one founder, twenty sessions

A solo founder runs about twenty Claude Code sessions across two machines, on two
Claude accounts. They want an Inbox that rings only for what needs them, agents
that work overnight with a brake, and an org-chart team for one project. This
guide configures all of it, step by step. Everything in it is an example: the
names, the folders, the ids.

| | |
|---|---|
| **Machines** | `mac`, a laptop with VS Code; `node`, an always-on Linux box, reached over ssh as `node` |
| **Accounts** | the default one in `~/.claude`, and `work` in `~/.claude-work`, on both machines |
| **Projects** | `blog` and `newsletter`, mostly on the Mac; `shop`, on the node, with a team; folders under `~/code` |
| **Sessions** | about five in VS Code on the Mac, about fifteen in tmux on the node |
| **Phone** | an iPhone, paired with the Mac and the node |

Steps 1 to 3 are what LampBoard does today. Steps 4 to 9 are **coming in the next
release**: they need the Mac app and `lampd` built from the current source. Every
**Not yet** is something this founder wants and LampBoard does not do.

In the JSON files below, absolute paths are written as `/home/you/…`: put your own
home there.

## 1. The two machines

Set up the Mac as in [one-mac.md](one-mac.md), with the helper installed and
*Notify me when a session waits for me or fails* on (Settings › Alerts), and
*Also when a turn finishes* off: a finished turn can wait until it is looked at.

Then the node, as in [mac-and-node.md](mac-and-node.md), with the tee, so that its
lights stay exact while the Mac is closed:

```bash
# on node, in a checkout of the repository
Scripts/lampd-install.sh --name node --tee
```

```bash
# on mac
lampboard remote add node
lampboard remote install node
```

Pair the phone with the Mac (Settings › iPhone & iPad › **Show the code**) and
keep **Also on node** ticked. The node's terminals open with the phone's action
key, behind Face ID; *Terminal and actions from iPhone & iPad*, on the Mac, is only
for the Mac's own sessions.

## 2. Two Claude accounts

The shop runs on the `work` account; everything else on the default one. Make the
account on **both** machines, under the same name:

```bash
Scripts/claude-account.sh add work
CLAUDE_CONFIG_DIR="$HOME/.claude-work" claude auth login
```

- **Not yet:** LampBoard reading another machine's accounts. It takes them to be
  named as the Mac's, so the name must match on the node.

`~/.claude-work` links `projects` and `sessions` to `~/.claude`, so the work
account's conversations are read, collected and lit like any other. On the Mac,
**New session…** has an **Account** menu and a project's menu in the Hub has
**As work ▸**; with *Usage left* on (Settings › Privacy & data), the strip draws
one group of bars per account.

- **Not yet:** a row that says which account it runs in.
- **Not yet:** starting a session in another account from the phone.

## 3. Twenty sessions

On the node, sessions run in tmux, so they outlive every window and the phone can
attach to them. Start them from the Mac: **New session…** (⌘N), the node, the
folder, **keeps running**, and the account. Or by hand, on the node:

```bash
tmux new-session -d -s shop-ceo -c ~/code/shop 'env CLAUDE_CONFIG_DIR="$HOME/.claude-work" claude'
```

LampBoard shows a tmux session under any name tmux gives it. On the Mac, give the
rows short names (`lampboard rename ~/code/blog blog`, or right-click › Rename…),
put them in the order you want, and bind the ones you visit most to the digit
slots (`lampboard open 3` raises slot 3).

## 4. An Inbox that rings only for what needs you

**Coming in the next release.**

### Turn the Registro on

On the node, `~/.config/lampd/config.json`:

```json
{
  "name": "node",
  "notifications": true,
  "registro": true
}
```

```bash
systemctl --user restart lampd
```

With `registro` on, the service runs a round every two minutes: it reads the new
turns of every conversation on the node for the blocks agents end with, applies
the rules of time, and rings the phone, once, for what entered **Needs you** or
**Broken** since the last round. Never while you are at the Mac. **FYI** never
rings. Without `registro`, `lampd item` and `lampd collect` still work; nothing
runs by itself.

- **Not yet:** one notification per item, replaced in place as it changes. Today
  it is one summary for what is new.
- **Not yet:** the Registro on the Mac's own sessions. The round reads the node's
  conversations only, so `blog` and `newsletter` sessions on the Mac raise nothing.

### Tell the agents how to ask

Each project's `CLAUDE.md` on the node gets a paragraph like this one; the full
words are in [docs/09](../09-registro-for-agents.md):

```markdown
## What is the person's

Decide alone what these directives let you decide, and write the decision down.
Ask only for what is the person's, always with your proposal and a deadline, with
`lampd item new --kind question` (docs/09 of LampBoard). A problem is a state with
a check: `lampd item new --kind problem --identity <key> --every <seconds>`, then
`lampd item probe --identity <key> --ok` or `--fail` after each check. Never close
a problem on your word.
```

An agent of the newsletter asks:

```bash
lampd item new --kind question --project newsletter --session <its session id> \
  --title "Send Thursday's issue at 8:00 instead of 9:00?" \
  --option keep="Keep 9:00" --option early="Move to 8:00" \
  --recommended keep --deadline +120m --identity send-time
```

It prints the item's id; asked again under the same `--identity` after you
answered, it prints the answer instead of asking twice. The agent reads where it
stands with `lampd item show --item <id>`.

- **Not yet:** the answer carried into the agent's conversation. The agent reads it
  with `lampd item show`.

A problem shows after fifteen minutes down, closes by itself after two passing
checks, and comes back as the same item, with a counter, if it falls again within
a week:

```bash
lampd item new --kind problem --project newsletter --title "The sign-up form returns errors" \
  --identity signup-form --every 300
lampd item probe --project newsletter --identity signup-form --fail
```

- **Not yet:** problems told in free text. A problem is raised only by a block
  (`PROBLEM:`, then `RECOVERED:`) or by `lampd item`.

## 5. The brake: the guard and STOP

**Coming in the next release.**

### The guard, in each project

`lampd guard` answers Claude Code's `PreToolUse` hook, so it holds with permissions
skipped too. In `~/code/shop/.claude/settings.json` on the node (and the same in
every project there):

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "*",
        "hooks": [
          { "type": "command", "command": "sh -c '\"$HOME/.local/bin/lampd\" guard 2>/dev/null; exit 0'" }
        ]
      }
    ]
  }
}
```

The `exit 0` means a `lampd` that cannot answer never blocks the work. The guard
refuses, with a reason the agent reads:

- running as root;
- an App Store review or external TestFlight submission;
- a message or a post to people outside, and a payment;
- a key or a secret changed;
- the brake itself: an agent lifting STOP, saying you are back, or answering an item
  for you;
- while STOP is on, everything;
- while you are away, a destructive command (it deletes recursively, force-pushes,
  discards changes).

It is a fixed list of spellings, not a sandbox: what it does not recognise goes
through, and the Registro's net catches what it can of the rest. A project that
must do one of these by itself (a newsletter whose agent sends the issue by mail,
say) can switch that category off in `~/.config/lampd/guard.json`, keyed by folder:

```json
{ "/home/you/code/newsletter": ["message_out"] }
```

- **Not yet:** LampBoard installing the hook in a project. It is the line above,
  written by you.
- **Not yet:** the guard for the Mac's own sessions; `lampd` runs on Linux only.
  The Mac's nearest is the helper's *Safety catch while I'm away*.

### STOP, and away

```bash
lampd stop        # every new step is held, in every session with the guard
lampd resume      # go on; deadlines that passed meanwhile come back with a new one
lampd away on     # destructive commands wait for you
lampd away off
```

The founder pulls STOP from the phone: a node session's terminal, **Shell**,
`lampd stop`. Typed into the session's own prompt, it would go to Claude.

- **Not yet:** STOP or away as a button in the Hub or on the phone.
- **Not yet:** the Mac's *I'm away* switching `lampd away` on. It quiets the
  notifications and tells the node; the guard's away is `lampd away on`.

## 6. The executor: a deadline that acts

**Coming in the next release.**

A question's proposal can carry a frozen act: what would run if you do nothing.
At its deadline, the executor runs it only if all of this holds:

- `executor` is on and the project is named in `deadlines`;
- the act is reversible by the rule, not by the agent's label: a user timer or
  service stopped, started or restarted (never `lampd`'s own), or a `git commit`
  on the current branch; anything else counts as irreversible;
- you have seen the item: the deadline counts from when you saw it, so a question
  asked at 3:00 while you sleep runs nothing until you have looked;
- it is not parked, not a step only you can take, and you have not written in that
  conversation since;
- every precondition's `check` exits 0 again just before; an act with no
  precondition does not run;
- STOP is off.

The founder trusts it with the blog only:

```json
{
  "name": "node",
  "notifications": true,
  "registro": true,
  "executor": true,
  "deadlines": ["blog"]
}
```

An agent of the blog asks:

```bash
lampd item new --kind question --project blog --title "Pause the preview deploys overnight?" \
  --option pause="Pause them" --option keep="Keep them running" \
  --recommended pause --deadline +60m --identity pause-previews \
  --act '{"parts":[{"type":"timer","summary":"Pause the preview deploys",
                    "command":"systemctl --user stop blog-preview.timer",
                    "cwd":"/home/you/code/blog"}],
          "preconditions":[{"id":"clean","summary":"nothing uncommitted in the blog",
                            "check":"git -C /home/you/code/blog diff --quiet"}]}'
```

Each part needs a folder of its own to run in (`cwd`), never `/` or the home. Each
run is written down before it starts: a run cut short is «to check», never run
twice, and a part that fails makes the item «to check» too.

## 7. An org-chart team for the shop

**Coming in the next release.**

### The team folder

A team is a folder named after its slug; this one is `~/teams/shop`:

```
~/teams/shop/
  TEAM.md
  .lampboard.yaml
  agents/ceo/AGENTS.md
  agents/cto/AGENTS.md
  agents/qa/AGENTS.md
```

`TEAM.md`:

```markdown
---
name: Shop
description: The team that runs the shop, with a director, an engineer and a tester.
schema: agentcompanies/v1
slug: shop
manager: agents/ceo/AGENTS.md
includes:
  - agents/cto/AGENTS.md
  - agents/qa/AGENTS.md
---

# Shop

- `ceo` sets the week's priorities and is the only role that brings anything to the person.
- `cto` builds and reports to the CEO.
- `qa` checks what was built and reports to the CTO.
```

`agents/cto/AGENTS.md` (the text under the header is what the role reads; the CEO's
says `reportsTo: null`, the QA's `reportsTo: cto`):

```markdown
---
name: CTO
slug: cto
title: Engineer
reportsTo: ceo
---

You build what the CEO asks for, and report what you did with evidence.
```

`.lampboard.yaml`:

```yaml
schema: lampboard/v1
mode: org
director: ceo
account: work
roles:
  ceo:
    agent: claude
    wake: task
    runs: tmux
    permissions: deny
    tokens: 400000
  cto:
    agent: claude
    wake: task
    runs: tmux
    permissions: skip
    tokens: 1500000
  qa:
    agent: claude
    wake: timer
    every: 120
    runs: task
    permissions: deny
    tokens: 600000
```

```bash
lampd team check ~/teams/shop
```

```
✓ Shop (shop): 3 roles, org chart, director ceo, account work
  ceo: claude, wakes by task, runs as tmux, permissions deny, 400000 tokens a week
  cto → ceo: claude, wakes by task, runs as tmux, permissions skip, 1500000 tokens a week
  qa → cto: claude, wakes by timer, runs as task, permissions deny, 600000 tokens a week
  Checked and kept, not active yet: agent, wake, every, runs, permissions, tokens, host, account and budget. lampd wakes an org chart's director only, where `executor` is on and `teams` names the project.
```

- **Not yet:** anything that starts the roles from this file. `agent`, `wake`,
  `every`, `runs`, `permissions`, `tokens` and `account` are checked and kept, and
  nothing acts on them. The roles below are started by hand, and the director's wake
  is a script of your own, or lampd's with the `teams.json` further down.
- **Other agents** run a task through the `command` adapter: any executable that
  reads the task's spec as JSON on standard input and writes the result as JSON on
  standard output (`"adapter": "command", "command": "/abs/path/to/your-adapter"`).
  See "Running a task" in `docs/09-registro-for-agents.md`.

### The director and the roles

Start the director and the CTO in tmux on the node, in the work account, each told
where its instructions are. The CTO skips permissions; the guard still holds it.

```bash
tmux new-session -d -s shop-ceo -c ~/code/shop 'env CLAUDE_CONFIG_DIR="$HOME/.claude-work" claude'
tmux new-session -d -s shop-cto -c ~/code/shop 'env CLAUDE_CONFIG_DIR="$HOME/.claude-work" claude --dangerously-skip-permissions'
```

The director's first message names its file and the routine of
[docs/09](../09-registro-for-agents.md#in-an-org-chart-team): read
`~/teams/shop/agents/ceo/AGENTS.md`; on each wake, read
`lampd item list --project shop --kind blocked --open`, settle what is yours, add a
note with `lampd item note --item <id> --text …` to what is the person's, and end
with `lampd team done --project shop`.

Then name the team in `~/.config/lampd/teams.json`, with the director's
conversation, so that LampBoard can tell whether it answers:

```json
{
  "shop": { "mode": "org", "director": "ceo", "account": "work",
            "directorSession": "11111111-2222-3333-4444-555555555555" }
}
```

The id is the name of the director's transcript, the newest file in
`~/.claude/projects/-home-you-code-shop/` right after its first message.

### How items flow

A role writes with `--role`, and in an org chart its questions and steps for you
go to the director first:

```bash
lampd item new --kind question --project shop --role cto --account work \
  --title "Use the new checkout page?" \
  --option keep="Keep the old page" --option switch="Switch to the new page" \
  --recommended keep --deadline +120m --identity checkout-page
# shop-1795856027-58496 (to the director)
```

- The director tries first; it brings to you only what is yours.
- A step only you can take reaches you by itself after the director's thirty
  minutes, with its note.
- A director silent for half an hour with blocked items waiting is one problem,
  «Director not responding», which closes by itself when it speaks again.
- A role that wants a new colleague writes a `role_proposal`; it has no default and
  no deadline, and becomes «Not now» after seven days unanswered. Add it on the Mac:
  a yes from the phone closes the item and writes no role.

### Waking the director

`lampd team wake` is the brake on the director's wakes: it says `run` with the
digest to start from (exit 0), or `skip` or `hold` with the reason (exit 3), and
gathers wakes that arrive together. This is the founder's own script,
`~/bin/wake-shop.sh`, not LampBoard's:

```sh
#!/bin/sh
# Wakes the shop's director in its tmux session, when the brake says run.
"$HOME/.local/bin/lampd" team wake --project shop --trigger "${1:-timer}" > /dev/null || exit 0
tmux send-keys -t shop-ceo "You were woken: read the shop's blocked items and settle what is yours." Enter
```

Run it from cron or a timer of your own; `lampd team log --project shop` shows
every skip and hold, with its reason.

Or let lampd do the waking. With `"executor": true` and `"teams": ["shop"]` in
`~/.config/lampd/config.json`, and the director's folder and adapter in
`teams.json`, the Registro's round asks the brake for each new digest and starts
the director's wake as a task of its own (`lampd task start`, a transient systemd
unit), the digest as its instructions:

```json
{
  "shop": { "mode": "org", "director": "ceo", "account": "work",
            "folder": "/home/you/code/shop", "adapter": "claude",
            "configDir": "/home/you/.claude-work" }
}
```

The director answers in its final text: `NOTE <item>: …` for a blocked item it
settles or has an opinion on, `QUESTION FOR YOU:` for what is yours. A Claude Code
director's session is replaced between wakes from its handoff note when it grows
past 150k, goes cold, or its instructions change. `lampd task list` shows its runs.

### The QA role, as a headless task

`runs: task` means a headless run. `~/teams/shop/qa-task.json`:

```json
{
  "id": "shop-qa",
  "adapter": "claude",
  "folder": "/home/you/code/shop",
  "instructions": "You are the shop's QA. Read docs/CHANGES.md, check what changed against the specs in docs/, and write what you found to qa/report.md. End with PROBLEM: blocks for what is broken.",
  "session": null,
  "maxTurns": 30,
  "tokenBudget": 300000,
  "configDir": "/home/you/.claude-work"
}
```

```bash
lampd task run --spec ~/teams/shop/qa-task.json
```

It runs `claude -p` in the folder with Read, Write, Edit, Glob and Grep only, never
with permissions skipped, stops at the token budget, and prints the result:
`outcome` (`pass`, exit 0; `fail`, exit 1, with a category such as
`quotaExhausted`; `cantTell`, exit 3), the text, the tokens, the cost and the files
it wrote. Its blocks come back as `items`; with `registro` on, the round also reads
them from the run's conversation. Every two hours from cron:

```
0 */2 * * * $HOME/.local/bin/lampd task run --spec $HOME/teams/shop/qa-task.json >> $HOME/.local/state/shop-qa.log 2>&1
```

### A director that runs for days

`lampd rotation --session <id> --cwd ~/code/shop --instructions <fingerprint>` says
whether to replace it with a fresh session, between turns: past 150k of context,
cold after 55 minutes, or new instructions. The fresh one starts from
`lampd handoff --session <id>`, and the old one's items follow with
`lampd item relink`. Doing the replacing is the waker's, which here is you.

## 8. Overnight

Before bed, on the node:

```bash
lampd away on
lampd inbox
```

Then close the Mac. During the night:

- the sessions in tmux go on, and the guard holds each project's steps that are the
  founder's, permissions skipped or not;
- the director is woken by the founder's script, and the QA runs every two hours;
- a question can go only as far as its deadline allows: the blog's reversible act
  runs once seen and due; everything else waits, held;
- each item that enters Needs you or Broken rings the phone once.

If anything looks wrong from the phone: a node session's terminal, **Shell**,
`lampd stop`. Everything stops at its next step, and nothing passed meanwhile is
lost: `lampd resume` gives each passed deadline a new one.

## 9. The daily routine

**Morning, on the phone.**

- **Not yet:** a morning summary push. What arrives is what rang during the night,
  one summary each time something entered Needs you or Broken.

Open the **Inbox** tab. Broken first, then Needs you, then FYI. A row's buttons answer
with one of its options, say *I did it*, or put it off (*Tomorrow 9:00*, a swipe too); a
tap opens its page, which marks it seen (and starts its deadline) and has the rest:
*Reply…*, *Give to…*, *Snooze…*, *Undo*, *Clear*.

**At the desk.**

```bash
lampd away off      # on node
```

and `lampd resume` if STOP was pulled. On the Mac, the Inbox is the first row of
the Hub's column, with the count of what there is to do, also on the Dock; it shows
every machine's items together, in **To do**, **Waiting** and **Done**. An item is a
conversation: its choices or its steps, *Let an agent do it…*, *Not now…*, *Accept
unverified* for delivered work nobody checked, and a field that says where your words go.
*See in Inbox*, on a project's page, lists only its items. **Done** shows what closed, on
whose word, and opens it again. In a terminal on the node,
`lampd inbox` prints the same Inbox.

**During the day**, the panel does the rest: amber asks, green has an answer,
red stopped. **On Friday**, *This week* in the bar (or `lampboard week`): prompts,
conversations and projects, and in the bar how long sessions waited on you.

## The files, at a glance

| File | Machine | Set in |
|---|---|---|
| `~/.claude/settings.json` (LampBoard's hooks) | both | step 1, by LampBoard |
| `~/.claude-work/` | both | step 2 |
| `~/.config/lampd/config.json` | node | steps 4 and 6 |
| `~/code/<project>/CLAUDE.md` (how to ask) | node | step 4 |
| `~/code/<project>/.claude/settings.json` (the guard) | node | step 5 |
| `~/.config/lampd/guard.json` (optional) | node | step 5 |
| `~/teams/shop/` | node | step 7 |
| `~/.config/lampd/teams.json` | node | step 7 |
| `~/teams/shop/qa-task.json`, `~/bin/wake-shop.sh`, the crontab | node | step 7, yours |
