# LampBoard

A floating column of traffic lights that tells you, at a glance, what state your
coding sessions are in — Claude Code and Codex, in VS Code, in a terminal, in a
desktop app, on another machine. One traffic light per project, and beside each
one a ring saying **how much room that conversation has left**. You click it and
you're in that window, or that tab.

It comes from a concrete problem: with a dozen editor windows open, finding out
which one is waiting for an answer and which one is still working means going
through all of them.

The two questions it answers that a list of sessions does not: *how much context
is left in there*, and *has it really finished* — a turn can hand back control
while three background agents keep working for another forty minutes.

<img src="docs/images/panel.png" width="340" alt="The panel: six projects, six
states, and a ring on each row showing how full its context window is.">

A project in each state, a ring on every row, and under each name what that
session is doing now. The letter in the ring is the
model — `S`onnet, `O`pus, `H`aiku, and `G` for the GPT model of the Codex row at the
bottom. The bar at the top counts what waits for you — sessions asking, answers to
read, turns that stopped — and ends with LampMaster's star; a permission the panel
holds opens under its own row, with Allow and Deny. Under the rows, the usage left
on the account. That picture is not a screenshot somebody took: `Scripts/make-screenshots.sh`
starts the demo — the real app on a temporary home, playing a script of invented
projects, reachable only that way — and captures its window, so the image can never contain
anybody's real work and never falls behind the panel it shows. The band at the top
says so on the picture itself.

> **Need to get your hands dirty?** The complete technical documentation lives in
> **[docs/](docs/)**. If you only have time for one file, read
> [docs/07 traps](docs/07-traps.md): it is the catalogue of defects already paid
> for, and each one is a day you won't have to spend again.

## The states

| Color | State | Meaning |
|---|---|---|
| 🟠 blinking amber | *needs you* (`awaiting`) | Claude is waiting for an answer from you — a permission, or a dialog opened by an MCP server. It is the only state that blocks the work, and the only one that blinks. |
| 🟢 green | *done* (`ready`) | The turn has finished: there is an answer to read. |
| 🔴 solid red | *stopped* (`failed`) | The turn stopped without producing anything: rate limit, overload, authentication error. |
| 🟡 yellow | *working* | Claude is processing or running tools. |
| 🔵 soft blue | *paused* (`waiting`) | The turn is over, but something Claude started is still running — a shell, a monitor on a CI run, a subagent — and will wake it. Nothing for you to do yet. |
| ◯ grey ring | *resting* (`idle`) | Resting: the session is at rest. Nothing to read. After twelve hours at rest, a row folds into one *Resting* line at the foot of the column. |

The table is in order of urgency; the column is not — rows keep the order **you**
gave them, and a state lights a row up where it is. Green does not
mean "all good", it means "there is something you haven't seen yet". Clicking the
traffic light returns the session to a grey ring: you've seen it.

Blue is the one state that says *neither* "working" nor "done". Before it existed,
a session that had stopped and was waiting an hour for a CI run stayed yellow the
whole hour — and yellow reads as "Claude is thinking". The tooltip says what the
row is waiting on: `waiting on monitor ×2, shell`.

Red is a turn that failed and nothing else. A session at rest used to be the same
red, dimmed, and on the dark panel it read as broken: reading a green answer turned
its row "red". At rest is a grey ring now
([D124](docs/04-decisions.md#d124--the-panel-without-its-copies)). `failed` sits
**below** `ready` because a ready answer is consumed at once, whereas there is
nothing you can do about a rate limit until it expires.

Two shapes say what the colour cannot. A **dashed** yellow light is a session at
work that has sat on one tool for a quarter of an hour or more: a long build, or a
command waiting on input. A **hollow** light is a session the helper does not
speak for, while other sessions have it: its colour comes from the hooks alone, and
what needs the helper is not there for it, usually because it started before the helper
was installed. The legend, *What the lights mean…*, draws both
([D115](docs/04-decisions.md#d115--the-lights-shape-dashed-when-stuck-hollow-without-the-mod)).

## The ring beside the light

Every row carries a second, smaller ring: the arc is how much of the model's
context window that session has spent, and the letter in the middle is the model
family — `O`pus, `S`onnet, `H`aiku, `F`able, `M`ythos, `G` for the GPT family
Codex runs, `n` for one this build has no window for. Monochrome, deliberately:
six states already own the colour here. The letter is also what tells two rows in
the same project apart when one is Claude Code and the other is Codex, which
costs no pixels and no second glyph.

Three different silences get three different marks. A **dashed** circle means
nothing has been read from that session yet. A **paler** arc means the reading is
a floor — at least this much — because only a reply carries a token count and
anything loaded since is invisible. A solid circle with a **dimmed letter** and no
arc means the figure is void: the session was compacted after that reading, so it
describes a conversation that no longer exists.

The denominator is the whole window, and for Claude Code that was measured rather
than assumed — see [04-decisions, D30](docs/04-decisions.md) and
`Scripts/measure-compaction.py`.

For Codex it is not measured at all, and that is a fourth mark: **`declared`**.
Codex writes `model_context_window` into the same record as the token count, so a
Codex percentage rests on nothing of ours — no table, no calibration, nothing a
vendor can invalidate without telling anybody. The card says so.

With the helper installed (below), a Claude Code session counts its own
context and the helper passes the figure on: **`reported`**, the number Claude Code's
status line shows. Nothing read from the transcript afterwards replaces it.

## The marks beside the name

At most a few, and only when they say something:

- **⟳43m**, on a row that waits for you: how many more minutes the prompt cache
  stays warm. An answer given now rereads the conversation cheaply. The figure comes
  from the transcript, which says whether the cache was written for five minutes or
  an hour ([D100](docs/04-decisions.md#d100--a-waiting-row-says-how-long-its-prompt-cache-stays-warm)).
- **⚠**, in red: two live sessions wrote the same file in the last two hours. The
  tooltip names the file and the other session
  ([D99](docs/04-decisions.md#d99--two-sessions-on-one-file-show-it-on-their-rows)).
- **✉3**, in teal: three answers since you last looked. One answer is what green
  already says, so the mark appears from two on, on a session woken again and again,
  by its own background work or by another session's message, with nobody reading.
  Clicking the row clears it, and so does typing a prompt into it
  ([D108](docs/04-decisions.md#d108--a-row-counts-the-answers-nobody-has-read)).

**Before two sessions write the same file.** The ⚠ says it after the fact. With
the helper, a session about to edit a file that another live session wrote
in the last two hours is stopped first, even when it would have edited on its own:
it asks you, and a line at its foot says why, such as "notes.txt was written by
“api” 12 minutes ago: check with it before changing it". In auto mode the question
goes to the mode's own judge rather than to you, so there the line is all you get
([D113](docs/04-decisions.md#d113--the-radar-a-file-another-session-just-wrote-is-asked-about-first)).

## Two harnesses, one row

LampBoard watches **Claude Code** and **Codex**. Both get the same row: the same
dot with the same six meanings, the same ring meaning the same thing, the same
slot number. What differs is not the drawing — it is what a row is able to
promise, and the card says so rather than leaving you to find out.

| | Claude Code | Codex |
|---|---|---|
| Where its sessions live | `~/.claude` | `~/.codex` |
| Context ring | measured denominator, with a confidence | **window declared by the harness** |
| Usage left | not on disk anywhere | in the card |
| Amber says *what* is being asked | no, by our choice: see below | **yes**, `Bash: git push origin main` |
| Red, when a turn fails | yes | **never**: Codex publishes no error event at all |
| Blue, while background agents work | yes | yes |

### Which surfaces, and how far

A harness is not a surface. The same agent reaches this machine through several
programs, and they do not all speak to us the same way, so the honest unit is the
surface rather than the vendor. Measured on 30 August 2026, and a line moves only
when a test of that surface moves it.

| Surface | Discovered | Liveness | State | Focus | Evidence |
|---|---|---|---|---|---|
| Claude Code, VS Code extension | yes | window lock | full | window | unit · end-to-end · live |
| Claude Code, terminal | yes | session file and pid | full | terminal seat | unit · end-to-end · live |
| Claude Code, over the tunnel | yes | probe on the far side | full | Remote-SSH window | unit · end-to-end · live |
| Claude Code, desktop app — local session | index and transcript | the app is running | **derived from the transcript**, never red, never amber | raises the app | unit · end-to-end |
| Claude Code, desktop app — cloud session | **no** | | | | — |
| Codex, CLI | open rollout | open descriptor | hooks, never red | terminal seat | unit · end-to-end · live |
| Codex, VS Code extension | open rollout | open descriptor | hooks, never red | window | unit · live discovery |
| Codex, ChatGPT app | open rollout | open descriptor | **presence only** | raises the app | unit · live discovery |

The last column says what kind of proof stands behind the line, because one word
for all of them was doing too much work:

- **unit** — the decision is covered in the domain suite, and a mutation of it
  turns that suite red.
- **end-to-end** — the shipping binary, against a fixture home: files are written
  where the real thing writes them, and the row has to appear on its own.
- **live** — a real session of that surface on this machine, clicked, with the
  window watched.
- **live discovery** — the sessions were found and classified on this machine,
  from real processes. The click was not exercised on that surface.

The end-to-end suite proves the command line surface with a copy of `/usr/bin/tail`
named `codex`, which is honest about discovery and says nothing about raising a
ChatGPT window. That is why the last two lines say what they say.

Six of those lines are worth the words.

**Claude Desktop has two kinds of session, and only one of them is here.** A
cloud session runs on Anthropic's servers: its transcript never touches this disk,
its hooks are a documented open gap ([anthropics/claude-code#40495](https://github.com/anthropics/claude-code/issues/40495),
three root causes, open since March), and no probe tried — descriptor, socket,
network route, session file — found anything at all. A **local** session runs
here, as a child of the application, and writes exactly the files every terminal
session writes. The application says which is which itself, in
`resolvedFolderKinds`, and that answer is taken rather than guessed at.

**A Claude Desktop colour is derived, not reported.** Those sessions run with a
`CLAUDE_CONFIG_DIR` of their own and never read the hooks on this machine, so
nothing announces what they are doing. What is left is the transcript, and what a
transcript can say is whether a turn is running or has ended. It cannot say a
session is waiting for a permission — no record marks that pause — so those rows
never go amber, and never red. A limit you are told is a limit.

**Presence there is not the agent process.** That process lives one turn: the
application starts it to answer and removes its session file when it exits.
Measured here, a conversation whose last word landed at 22:44:38 left an empty
sessions directory stamped 22:44 — so a row built on it appeared while the model
worked and vanished at the moment there was an answer to read. The row lives on
the index and the transcript, and goes when the conversation is archived, when
the app is quit, when it has been silent for twelve hours, or when you delete the
conversation — which takes its folder off the disk, and the row with it.

**A click opens that very conversation in the Claude app's Code tab.** The app
files each Code conversation under an id of its own, beside the id every hook
carries, and has a link that opens it: `claude://code/continue?session=local_<id>`.
A click finds that id in the app's own index and opens the link. Measured on the
test Mac, the app was on one conversation, and clicking the other's row brought
that one up ([D107](docs/04-decisions.md#d107--a-click-opens-that-conversation-in-the-claude-app)).
A conversation the app does not file that way still only raises the app.

**A Codex session is found, not announced.** Codex inside the ChatGPT app
registers our hooks, marks them trusted, runs a whole session and sends nothing at
all: measured here, with eight events configured and not one line in the log. So
the evidence runs the other way. A live `codex` process holds its rollout open;
that file says which session and which folder; the binary behind the pid says which
surface. Nothing has to be sent to us, and the folder of a row found this way is
never taken from anything that was: a hook arriving on the unauthenticated route
may move such a row's colour and nothing else. That is the property the old
admission gate had and the reason it could not simply be widened.

**An open rollout is a conversation loaded, not a model working.** The editor
extension was seen holding one open whose last record was a year old. A session
found this way and never heard from carries presence and focus and no colour it
cannot prove; the states come from hooks, where hooks arrive.

**A cloud session in the desktop app is still not something we can see.** It runs
inside an isolated Linux VM with an address of its own. A hook fired in there
would look for this panel on the VM's own loopback, and nothing we can install
reaches inside. That remains a declared limit rather than a missing feature.

**A terminal Codex is raised by its ancestry, not by its folder.** The same binary
runs in Terminal, Ghostty, tmux and VS Code's own terminal, so the executable
proves which program it is and not where it is being typed. Opening the folder's
editor window would be the convincing wrong answer, so the click asks the question
a terminal row already answers — whose ancestry is this, and what tab does that
application select — starting from the process holding the rollout open, because
Codex writes no session file. It used to stop there and say the row could not be
raised, which was honest and useless.

Two of those rows are worth the words.

**Codex has no error event.** Not `StopFailure`, not `Error`, not `TurnFailed` —
checked against its published event table. A turn that fails simply stops
emitting hooks, and silence does not distinguish a crash from a model thinking
for a long time. So a Codex row never turns red, and every card on a Codex row
carries the line *Codex reports no failures: a turn that fails stops speaking*. A
limit you are told is a limit; a limit you meet by trusting a green row that was
never going to turn red is a defect with a good explanation.

**Codex says what it is asking for, and that is our doing rather than a
difference between the two agents.** Both publish a `PermissionRequest` carrying
the tool and its arguments. What differs is which hooks LampBoard is willing to
register.

On Claude Code the amber state already arrives through `Notification`, which is
passive: the shipped binary builds it as *Claude needs your permission to use
Bash* and carries no arguments at all. So amber costs nothing there, and we
decline to sit in the approval path for the sake of the extra sentence. Codex has
no `Notification`, so refusing the same hook would not cost a sentence, it would
cost the amber state itself. It is registered there, and the command comes with
it.

Only five fields are ever shown: `command`, `file_path`, `path`, `url`,
`description`. A patch's input carries the contents of the file being written,
and this panel floats above screens that get shared.

### Installing Codex's hooks

Connecting — from the welcome window, Settings, or `lampboard install-hooks` — installs
both, wherever both are present. Then one step
that cannot be automated:

> **Codex will not run a hook it has not been told to trust, and says nothing
> when it declines.** Open Codex, run `/hooks`, approve the entry. Until you do,
> the file is correct, the events never fire, and there is no error anywhere to
> explain it.

That sentence is printed by the installer for the same reason it is here: finding
it out cost an hour.

## Hovering a row

The panel draws its own tooltips, because AppKit's only appear in a window that
is key and this one never is. Resting on a row opens a card: the name, the state,
the machine and the folder underneath a name you chose, the exact figure with the
tokens behind it, the model with its version, what the row is waiting on, its
slot and the command that opens it, and what the conversation has cost when the
helper is installed (at list price). Resting on a project's heading opens the
project's card: where it is, its account and team, how many sessions live there by
state, what the Inbox holds for it, when anything last happened.

While the pointer is on a row, a folder glyph appears between the timestamp and
the drag handle: it opens a Finder window inside that project. ⇧+click does the
same, and so does *Show in Finder* in the row's menu. None of the three appears
on a session that lives on another machine.

## Under the rows

A hairline, then five controls. On the left, in the lights' own column, the one
that narrows the panel to a strip of lights and widens it again, and beside it
the one that sends the panel to the menu bar or brings it back. In the middle,
**Open the Hub**: the main window, one click away (as wide as the strip, in the
narrow panel). On the right, in the drag handles' column, the legend — what the six colours and the two rings
mean, with a live count of each — and the menu.

## Usage left: how much of your plan remains

**Off by default.** Turned on, a strip appears at the foot of the column with
three bars: the rolling five-hour window Claude Code calls the session limit, the
week, and one model's own weekly cap — Fable 5.1 on the account this was written
against. The same figures `/usage` shows. They belong to the account, not to a
row, which is why they are drawn once, underneath, and in bars rather than rings:
the ring beside each row already means how full *that conversation's* context
window is, and a second ring meaning something else would read as the same
measurement about a different subject.

**When the window runs out before it resets.** The panel remembers the session
window's readings, and at the pace of the last hour it works out when the window
reaches a hundred. When that would happen before the window resets, the time it
runs out takes the reset's place at the end of the line, in orange, such as `~11:40`.
Hovering it shows the sentence: "runs out ~11:40, resets 13:10". Under ten minutes of
readings, or with no climb in them, it says nothing rather than guess
([D111](docs/04-decisions.md#d111--the-strip-says-when-the-window-runs-out-at-this-pace)).

**Lowering a session until the reset.** A row whose session runs on Opus or Sonnet
offers, in its menu, *Use Sonnet until the window resets (13:10)*, or Haiku for a
Sonnet session. Chosen, the helper runs that session one model lower from
its next turn until the window resets, then lets it go back on its own model.
Choosing the item again gives the model back sooner. The session in focus is never
offered. Nothing is lowered without your click
([D112](docs/04-decisions.md#d112--a-session-lowered-one-model-until-the-window-resets)).

**One group of bars per account, and the machines on other machines are asked
too.** You can be signed in differently in different places — measured across the
two machines this was built on, an organization account on the laptop and a
personal one on the build box, on two different plans with two different-sized
allowances, with most of the work happening on the second. A single unlabelled bar
there would not be incomplete, it would be wrong: it would look like your
remaining room while the sessions spending a different allowance sat a few rows
above. So each group is named, the name appears only when there is more than one
account, and two machines signed into the same account draw one group. Each node
is asked **on the node** — only the three percentages come back over the tunnel,
never the credential.

**With the helper, no request at all.** A Claude Code session counts its
account's session and week windows on every response, and the helper passes them on:
with it installed the strip draws those two bars for this Mac with the switch off,
since nothing leaves the Mac to get them. They are taken only from sessions on
Claude Code's default configuration — a session with a `CLAUDE_CONFIG_DIR` of its
own may be another account — and a session does not say whose account it is, so
the group is labelled by the machine unless the request below has named it. Turned
on as well, the request stays the reserve and the only source of the model's own
weekly cap; whichever reading is newer draws the session and week bars
([D67](docs/04-decisions.md)).

**This is the only thing lampboard sends anywhere apart from the update check,
and the reason it has a switch.** Everything else here reads files that are
already on your Mac. This asks `api.anthropic.com`, roughly every two and a half
minutes, signed with the token Claude Code already keeps in your keychain. The
panel says so before the first request leaves. The token is read through
`/usr/bin/security`, the tool Claude Code writes it with and the one the keychain
item trusts, so macOS asks nothing — the first version read it through the
Security framework, and every launch of a new copy brought up the keychain dialog
(D52).

It **borrows** that token and never renews it. The keychain blob also holds a
refresh token, and there is deliberately no code here that reads it: refresh
tokens are commonly rotated when spent, so minting a new one could invalidate
Claude Code's own copy and sign you out of the tool this panel exists to watch.
The consequence is visible and intended — a Mac with no Claude Code session in
eight hours has an expired token, and the strip goes quiet until Claude Code
refreshes it. That is the stretch in which nobody is spending any allowance.

Claude Code keeps its own copy of these figures in `~/.claude.json`, free to read
and needing no credentials, and it is deliberately not used. Measured on 20
September 2026: that cache said the five-hour window was at 0% and the week at 6%
while the account was really at 9% and 15% — fifteen hours out of date. A number
nobody can tell is stale is worse than no number.

## The app and its window

LampBoard is a Mac app like the others: it is in the Dock and in ⌘Tab, with a menu
bar, and it opens on [the Hub](#the-hub), its main window
([D194](docs/04-decisions.md#d194--lampboard-is-an-app-the-hub-is-its-window-the-lights-are-what-it-minimises-into)).

- **Opening it** — the Dock, Finder, Spotlight, `open -a`, while it runs too — opens the
  Hub as you left it: the conversation or the project, its size, its columns, full
  screen. At login (*Open at login*, Settings › General) and after an update, LampBoard
  comes back as it was, the Hub or only the lights, and never takes the keyboard.
- **Show lights only** (View, ⌃⌘L, or the Dock's menu) puts the Hub away into the
  lights. **Open the Hub** under the rows, the lamp's menu, the Dock or ⌘1 brings it
  back, with its terminals as they were.
- **The lights have two forms.** The lamp in the menu bar is always there, and its panel
  opens as a menu does. The floating panel stays above everything and steps aside while
  the Hub is on screen; it comes back when the Hub is closed, minimised, hidden or on
  another Space. *Keep the floating lights while the Hub is open* (Settings › Panel)
  keeps it there. A click on the lamp, or the shortcut from any application, brings it
  over the Hub until you look elsewhere.
- **Closing the Hub** (the red button, ⌘W) closes a window: LampBoard, the lights and
  every session go on. The first time, it says so.
- **Quitting** (⌘Q) asks only when something ends with it — a session that ends when
  closed, a shell with a program running — and names it. Nothing in tmux, in the
  background or on another machine is touched.
- **The menu bar** has everything the Hub and the panel do: *Session* and *Project* are
  the chosen conversation's and project's own menus, and what cannot be done now says
  why. Help › *Keyboard shortcuts* lists every key.
- **The Dock** shows how many things need you, the Inbox's number, and nothing at zero.
  Its menu has the conversations that wait, the Inbox, *New session…* and *Show lights
  only*.

Switch off *Show LampBoard in the Dock* (Settings › General) and LampBoard is what it
was before: a lamp in the menu bar and the panel, opening on the lights, in the Dock
only while the Hub or a session's window is open, and without ⌘Q.

## In the menu bar

The panel can live in one of two places, and a lamp can sit in the menu bar in
either case.

**Its own window**, above everything, staying where you put it. That is what it
has always been and what it still is by default.

**Under a lamp in the menu bar**, opening and closing when you click it, the way
a menu does. The button under the rows moves it either way, and so does *Panel
lives in* in Settings › Panel. Coming back, the panel returns to the corner
you last left it in rather than to wherever the drop-down was hanging.

**The lamp is a separate switch** (*Show a lamp in the menu bar*, in Settings, on), because the
panel floats below the system menus and a full-screen editor covers it: somebody
who keeps the panel out all day may still want the lamp for those moments. Only
one direction is forced — a panel that lives in the menu bar keeps its lamp,
and so does LampBoard out of the Dock, since nothing else could bring it back.

**Start LampBoard again and the Hub opens**, or, out of the Dock, the panel appears,
wherever it lives: the door that needs no lamp and nothing learned in advance.

**A full menu bar cannot swallow the panel.** `NSStatusItem` says yes to a lamp
it will not draw — measured: twenty-six items accepted, twenty-six reported
visible, none on screen — and a panel living behind one of those could not be
opened by anything. A panel in the menu bar now checks that its lamp was really
drawn, and comes back to its own window, saying so, when it was not.

### What the lamp says

One lamp, carrying the most urgent state the column is showing, with a number
beside it when more than one row is in that state **and** that state wants
something from you. Six lamps up there would be a second column, worse than the
first at everything the first is for, out of the scarcest space on the machine.

It blinks for **amber, green and red** — the three states a click clears, which
are the three that mean there is news nobody has taken in. Yellow and blue never
blink: a session merely working is the ordinary condition of the machine, and a
signal that is on most of the day is not a signal. *Don't blink* on a project
silences the movement up here too, and not the colour.

*Count beside the lamp*, in Settings › Panel, puts `2 · 3` beside the lamp instead: how
many sessions want you — waiting, finished to read, failed — and how many are at
work, zeros included, since "nothing waits, three at work" is half of the answer.

At rest it is a hollow ring that follows the menu bar's own light, like the
column's grey ring of a resting row.

Right-clicking the lamp opens a short menu: how many sessions wait and how many
work, the panel, *Open the Hub*, the two ways of keeping quiet — *Mute alerts for
an hour* and *I'm away* —, where the panel lives, Settings and Quit. *Put the panel
in its own window* stays there as the way back if the drop-down ever cannot be
opened ([D125](docs/04-decisions.md#d125--one-place-for-every-switch)).

The drop-down closes when you click elsewhere, because that is what makes it a
drop-down rather than a window hanging off an icon. That is the whole difference
between the two: everything else — the click on a row, the menus, the card — is
identical. See [D40](docs/04-decisions.md).

## The right-hand slot

It doesn't always show the same thing, because the useful information isn't always
the same:

| State | Shows | Why |
|---|---|---|
| `working`, `waiting` | `42m`, `7h` | On a working or waiting session what counts is *how long*: `7h` on a yellow reads in half a second, `08:14` has to be computed |
| `failed` | `rate limit`, `auth`, `billing` | What counts is *why* it died, not when |
| the others | `14:49`, `1d`, `3d`, `22/07` | The time of the last activity |

The time thresholds reason in calendar days: at 00:30 an event from 23:50 is
yesterday — `1d` — and not "40 minutes ago". The labels are terse because this
field and the project's name share one line (240 points then, 340 now) and the timestamp has
priority: `yesterday` measured 49.83 points against `1d`'s 13.04, all of it taken
off the name of the row that had least to say. The full sentence — "last activity
yesterday at 22:30" — is in the tooltip, in every case. The click does not update that timestamp: it records Claude's
activity, not yours.

With grouping off, the sessions of one project share its place: the most urgent
comes first, then the one waiting longest — never the alphabetically luckier name.

A badge can appear next to a conversation's name: `×3` is the number of **subagents** at
work in it. It explains *why* the row is yellow — or blue, once the parent turn has
stopped and only the agents are left.

## A project is a heading

A light belongs to a conversation, so a project is a heading
([D195](docs/04-decisions.md#d195--a-project-is-a-heading-and-a-light-belongs-to-a-conversation)):
its folder, its name, its machine, and one mark in the colour of the **most important**
thing its sessions say, with how many say it. Red and orange win over everything and are
both shown; then green, yellow, blue. Under it every session that is not silent has its
row. The silent ones are behind the chevron, and a grey ring says how many.

A click on the heading opens the project's page in the Hub; two open its **most urgent**
session — not the most recent. If in one project one is waiting for a permission and
another has finished, it takes you where something is blocked. Opened that way, only the
sessions that were in the most urgent state are marked as seen. A click on a session's
row opens that session. Drag a heading to move its project: the order is one, in the
panel and in the Hub.

In the narrow panel a project is one light, the most urgent of its sessions.

## What to show and what not to

Right-click **on a row**: the Hub first, then where the session lives and what can
start beside it, then the ways of keeping it quiet under
*Quiet* and the rarer things under *More*.

| Entry | What it does |
|---|---|
| Open in the Hub | the session in the Hub, its terminal at the centre; ⌘+click does the same ([D165](docs/04-decisions.md#d165--one-place-for-a-session-the-hub-the-windows-before-it-are-gone)) |
| Show in VS Code, or Show in the Claude app | for a session LampBoard has no terminal into: where it lives |
| Move to LampBoard… | a conversation in VS Code goes on in tmux, in its own terminal in the Hub, with its memory, so VS Code can stay closed ([D135](docs/04-decisions.md#d135--move-to-lampboard)) |
| Start a session that keeps running | a new session in the row's folder, on the row's machine, in tmux, in the Hub |
| Start a session that ends when closed | the same in the Hub's own terminal: it ends with it |
| Fork this conversation | a copy of the row's one conversation goes on as a new one; the original stays ([D186](docs/04-decisions.md#d186--fork-a-conversation-and-take-it-up-from-there)) |
| In Auto ▸, Skipping permissions ▸, As *account* ▸ | the same starts in Auto (where Settings start in another mode), without permission prompts, or in another account ([D188](docs/04-decisions.md#d188--every-start-offers-the-same-choices), [D202](docs/04-decisions.md#d202--auto-is-the-permission-mode-of-a-session-lampboard-starts)) |
| New session here… | the form, with the row's machine and folder in it |
| New conversation in VS Code | a new conversation in the editor's window for that folder |
| End session… | Claude Code stops, and its tmux session closes with it; the conversation is kept |
| Rename… | the name you want to read; the session, its window and its folder keep theirs — leave it empty to go back |
| Hide | the row is collected into the summary |
| Quiet ▸ | *Don't alert me* silences the notifications, *Don't blink* the movement — **not** the colour, and only where something blinks or it is on —, *Focus on this session* puts it in front |
| More ▸ | open without marking as read (alt+click), mark as unread, move up or down (the drag, in words), show in Finder, add a project rule or take one off, copy the attach command of a background session, a lighter model until the window resets |

One click is enough, even when you are working in another window: the panel
makes itself key before the click is dispatched, so the first click is delivered
rather than spent on focus. On a row a double-click counts as one — the second click
is dropped; on a project's heading two open its most urgent conversation.

Click **⋯** under the rows — or right-click **on the panel's margins** — for the
panel's menu: *New session…* (⌘N), *New project…* (⇧⌘N), *Attach a project…*, *Open the
Hub*, *History*, *What the lights mean…*, *What
LampBoard can do…*, *Show only what's waiting*, *Mute alerts for an hour*, *I'm away*, **Settings…** (⌘,) and Quit
— and, while some projects are hidden, the way to show them again. Every other
switch is in Settings, a window of eleven sections — General, Panel, Clicks & keys, Alerts,
Claude Code & Codex, Acting on sessions, LampMaster, Other machines, iPhone & iPad, Privacy & data,
About & help — each switch with one name and a line under it saying what it does
([D125](docs/04-decisions.md#d125--one-place-for-every-switch)).

**Hidden projects don't disappear.** They are collected into a summary row that
**lights up** when one of them asks for attention. That is not an aesthetic
detail: without it, "hide" would become "forget", which is precisely the harm this
panel exists to prevent. A click on the summary brings them all back into the
column.

The filter says what it is keeping out too (`and 7 more with nothing new`): a
column with two rows must not suggest there are only two sessions.

## When you're not looking

Two features, both **off by default**. Neither turns itself on. Notifications ask for their system permission only at
the moment you enable them; presence needs no permission, only the environment
variable below.

**Notify when a session gets blocked, or a turn fails.** `awaiting` and `failed`,
not `ready` unless you ask. That distinction is the whole feature: a ready answer
can wait until you look at it, a permission or a dead turn cannot — until you act,
that work is stopped. With a dozen sessions, notifying on green too would produce
tens of alerts a day, and a channel that alerts too often gets switched off within
two days: at that point the real blocks would stop arriving as well. *Also notify
when a turn finishes*, in Settings, is there for whoever wants the stream anyway.

The notification says what happened, so some are answered by reading: the command
waiting for a yes or the question, why the turn ended, the first line of a finished
answer. Clicking it takes you **to that session**.

*Say it aloud when I'm away from the keys*, also in Settings, adds a voice to the
notification for a session waiting for you: "docs-site is waiting for you." It
speaks only when nobody has touched the Mac for a minute and the screen is
unlocked, never while you type, and never while you are away, muted or in focus. It
is meant for someone across the room, who would not see a banner
([D117](docs/04-decisions.md#d117--a-session-waiting-said-aloud-to-someone-away-from-the-keys)).

**I'm away.** Say so with *I'm away* in the panel's ⋯ or the lamp's menu, or just
lock the screen: after three minutes locked you count as away. While
you are, no notification interrupts, and the panel counts what happens. When you
come back, one line at the foot of the panel says what the rows no longer show, and
the same line arrives as a notification: "While you were away (1h 20m): 2 earlier
answers (api, docs-site), 1 earlier failure (billing), $2.10 spent." What the rows
still say — an answer still green, a session still asking — is not repeated, and when
there is nothing else there is no line. The first click on the panel puts it away
([D114](docs/04-decisions.md#d114--im-away-nothing-interrupts-one-line-on-return)). With the helper,
while you are away, a command that would delete recursively, force-push, discard
changes or run as root waits for you, even where your settings would let it run on
its own. The session shows why, and the dialog is there when you come back
([D116](docs/04-decisions.md#d116--away-a-destructive-command-waits-for-the-person)).

**One session in focus.** *Focus on this session*, in a row's Quiet menu, puts that session in the foreground and marks its row with a pin.
While it is there, the other sessions' notifications wait. Their rows still change
colour; they just do not interrupt you. When you take the focus off, one
notification says what waited: "While you were focused: 1 waiting for you (api), 2
answers (docs-site, search)."
([D110](docs/04-decisions.md#d110--one-session-in-focus-the-others-wait)).

What suppresses an alert is only what you asked for: the memory that avoids
duplicates, the per-project silence, and the timed one. A presence condition used
to be there too — no alert if the panel is visible and you touched the Mac
recently — and it was removed in the face of the evidence: the panel is floating,
so it is always on screen, and if you're at the Mac you're active. The result was
a feature you switched on and nothing ever arrived.

### Keyboard shortcuts

lampboard does **not** register a global combination, and that is a choice: on
macOS 26 the only mechanism that requires no extra permissions
(`RegisterEventHotKey`) registers without errors and **never delivers** the
events, and the app has no way of noticing. A switch that can lie is worse than a
switch that isn't there.

The actions, though, do exist:

```bash
lampboard next       # raise the next waiting session
lampboard open 3     # raise whatever holds slot 3
lampboard new 3      # open a new conversation in slot 3's project
lampboard chat 3     # open the Hub on the row in slot 3
lampboard open       # list what the slots address
```

To bind one to a key, using the macOS **Shortcuts** app:

1. Shortcuts → **new shortcut** → the "Run Shell Script" action
2. paste the full path:
   `<your-checkout>/dist/LampBoard.app/Contents/MacOS/lampboard open 1`
3. **Details** panel on the right → "Add Keyboard Shortcut"

It is better than having it inside the app on three counts: you pick the
combination, the interface tells you straight away whether it is already taken,
and when it doesn't work **you can see it**. The same goes for Raycast, Alfred or
Karabiner, if you already use them.

#### The order is yours

The column **never reorders itself**. A project seen for the first time is
appended at the bottom, and from then on it moves only when you move it: drag a
row by its handle (≡, on the right), or right-click → **More** → **Move up / Move down**. A
row that needs you lights up where it is. The eye learns the column once, and a
row never slides under the pointer between two clicks.

#### Slots — one key, always the same project

The first nine rows are slots 1 to 9, and `lampboard open 3` raises whatever
sits third. The number is not printed on the row — the cell it used to occupy
now carries the context ring — but the tooltip says it, along with the command
that opens it. Because the column keeps your
order, the third row is the same project tomorrow — and a shortcut you press
without looking has to be right every time. A project with no live session keeps
its place; its slot is simply empty until it has one.

`lampboard open <n>` answers in three distinct ways, because a key pressed
blind has to tell them apart:

| | |
|---|---|
| exit 0 | raised, and it prints what |
| exit 1 | that slot is empty — nothing is bound, or the project has no live session |
| exit 2 | that isn't a slot number |

It never opens the neighboring row when a slot is empty. For a key you press
without looking, opening the wrong project is the worst thing it could do.

## The Hub

The Hub is where a session is read and driven now. Open it from the panel's menu
(**Open the Hub**), from a row (**Open in the Hub**, or **⌘+click** on it), or with
`lampboard chat 3`, which opens it on the row in slot 3. It is one dark window in
four columns: your projects in your order, each a heading that says what its sessions
ask, with the ones that are not silent under it
([D195](docs/04-decisions.md#d195--a-project-is-a-heading-and-a-light-belongs-to-a-conversation)),
the Inbox and Today above them, the projects with no session at the foot (drag a heading to
move its project, a click opens the project's page, a double click or Return its most urgent
conversation, ⌘, ⌥ and ⇧ do what they do in the panel, and LampMaster is in **Search
or ask…** and **+**); the session's own terminal at the centre ([D162](docs/04-decisions.md));
and beside it the project's files and a shell. A session LampBoard has no terminal
into is shown as its conversation, read only, with **Move to LampBoard…** where
that is possible.

The extended window, the Plancia, the chat tab of the live window and dictation
were removed in favour of the Hub ([D165](docs/04-decisions.md#d165--one-place-for-a-session-the-hub-the-windows-before-it-are-gone)).

### The Inbox

What waits on you that no row shows — a question an agent asked with its proposal
and a deadline, a step only you can take, a problem that is still broken, what the
agents decided or delivered while you were away — has one place: the **Inbox**, the
first row of the Hub's column, with the number of things to do, also on the
Dock. It opens as a page in three views, **To do**, **Waiting** and **Done**
([D191](docs/04-decisions.md#d191--one-place-for-what-waits-on-the-person-the-registro-and-its-brake),
[D201](docs/04-decisions.md#d201--the-macs-inbox-three-views-and-an-item-is-a-conversation)).

- **To do** asks one of three things: *Decide*, *Do*, or *Nobody is on it*, a problem no
  conversation is working on. Each item says what happens if you leave it, with its choices, its
  steps (Copy, a tick) or the pictures it asks for.
- **An item is a conversation.** The field under it is always open, takes pictures, and
  says where your words go before you send them. What you press waits six seconds, with
  *Undo*; then the page says what is proved: sent, delivered, picked up, done.
- **Waiting** holds what is with an agent, what waits for a check, what you put off, and, in
  red, what did not arrive. Time closes nothing: an agent that says nothing is *no word back*.
- **Done** is kept for good, searched, with whose word closed it, and opens again.
- A problem is a state, not a message: it closes by itself when its check passes
  again, and a failure that comes back is the same item with a counter.
- *Open conversation* brings the agent's own conversation to the centre, with the item over
  it and *Back to Inbox*. The keys: `j` `k` move, `1`–`9` choose, `r` write, `d` done, `o` open, `n` next.

The iPhone and the iPad show the same three views, in their **Inbox** tab: what you press waits
its six seconds there, goes even if you put the phone away, and is kept and said when there is no
link ([D203](docs/04-decisions.md#d203--the-iphones-inbox-the-same-three-views-and-nothing-sent-twice)).
*Language agents write to you in*, in Settings › General and in the phone's Settings, is what they
are asked to write in.

The items live in `lampd`'s Registro on a Linux machine; agents write to it with
`lampd item`, and `lampd guard`, as Claude Code's `PreToolUse` hook, holds the steps
only you take even with permissions skipped. How an agent asks:
[docs/09](docs/09-registro-for-agents.md).

### Writing back

**Off by default.** Turn on *Send messages to sessions* in Settings › Acting on
sessions. Until you do, the Hub reads and nothing else — no listener, nothing that can
start a turn in your name. The dialog says why before you agree to it.

Text is never sent for you. A handoff, a LampMaster card's question and `@name message`
from `⌘K` wait in the session's terminal in the Hub, to read, change and send with Enter
([D85](docs/04-decisions.md)). Where LampBoard has no terminal into a session, a handoff
and a card are copied to paste where they go, and `@name message` goes into the session's
own message box instead, when it has one, with sending on.

**Through Claude Code's own message box**, when the session has one (Claude Code
2.1.224 or later, on this Mac): every session listens on a socket named in its
file under `~/.claude/sessions/`, and LampBoard puts your message there
([D81](docs/04-decisions.md)). An idle session starts a turn on it at once; a busy
one takes it into the turn it is running. Claude Code tells the session the
message came from another program, not typed in its own terminal, and holds it to
the session's own permissions: it can ask for work, never grant itself more. It
appears in the conversation as yours.

**From the bar**, with sending on and without opening anything first: `⌘K`, then `@name`
and the message — `@api run the tests` — and `⏎`. The Hub opens on that session with the
message waiting in its terminal, unsent, or, where there is no terminal, it goes into the
session's own box.

**Asking without disturbing**: `@name ?question` asks the session a quick question
and shows the answer right there in the bar. The session's LampBoard helper (1.5.0)
takes the question before the session sees it and answers it with a fork over the
conversation — no turn, nothing added to it, the conversation read from cache —
so a session in the middle of work is not interrupted ([D82](docs/04-decisions.md)).
The question is proven with the same key as the permissions (D80); a message in
that shape that is not proven is taken all the same and answered by nobody.
Measured on the test Mac: about two seconds to an answer, idle or mid-turn. Each
question costs the session's account the conversation read again from cache —
some tens of thousands of cached tokens on a long session.

**Asking LampMaster**: `?question` in the bar, or the box on *Today* in
LampMaster's view in the Hub, asks it about all your sessions at once: "which conversation
renamed slots?". The box keeps a conversation: a follow-up, "and what did it keep
for the old name?", is read against the last three answers, until *New
conversation*. Asked from the panel, LampMaster also gets what the search index
remembers about the question's words, the conversation's title, project and date,
never its words. *Today* lists who asked what today, sessions and you. It runs with
Sonnet, under the same switch, hourly limits and daily tokens as a session's
`/lampmaster` ([D118](docs/04-decisions.md#d118--lampmaster-in-conversation-from-its-plancia)).

**Handing over**: `/handoff @from @to` asks the first session, the same way and
without a turn, for what the second needs — what it understood, decided and left,
the files it touched — and proposes it into the second session's terminal in the Hub, to read, change
and send. It is never sent by itself; to a session on another machine it is copied
([D91](docs/04-decisions.md)). From inside a session, `/handoff <name>` (helper 1.9.0)
does the same in the other direction: this session writes its own handoff and it
waits in the named session's terminal in the Hub.

The Hub's terminal is the live view's terminal, moved rather than attached again, so a
session open in a window of its own and in the Hub is one attach, not two.

**Skip Claude Code's phone pushes while I'm at this Mac** (Settings › Alerts). Claude Code skips
the push notifications if the file named by `CLAUDE_CLIENT_PRESENCE_FILE` exists;
the panel creates it while you're there and deletes it when you lock the screen.
This one inverts a built-in behavior, and if the detection gets it wrong the
result is not one notification too many but a notification **lost**. To make it
work:

```bash
export CLAUDE_CLIENT_PRESENCE_FILE="$HOME/.lampboard/presence"
```

## Sessions on other machines

A session running over ssh on an always-on box used to be invisible: no hook is
registered there, the hook posts to `127.0.0.1`, the server listens on
`127.0.0.1`, and a row needs a local editor window to claim its folder. Four
barriers, all by design — and reading the machine over ssh, the first answer,
gave rows that never changed colour and that a click could not open.

Now the machine's hooks **reach this Mac**. In **Settings › Other machines** add the
machine under the name ssh knows it by, and press **Connect…**:
lampboard writes the hook script and registers it in that machine's
`~/.claude/settings.json` (dated backup, atomic write, refused if the file changed
in between), and keeps a reverse ssh tunnel open so that a loopback port *of your
own over there* — derived from your uid, and checked after every connect to be
bound to loopback and nothing else — is this app. From a terminal:

```bash
lampboard remote add node         # a name ssh understands; key login only
lampboard remote install node     # two ssh round trips, nothing else installed
lampboard remote check node       # python, curl, hooks, and whether the tunnel answers
```

A remote session gets its row when it **speaks** — its first hook arrives through
the tunnel — marked with an `R` before its name, and loses it when the machine's
probe says the process is gone. Its folder is the **editor window open on that
machine** whose folder contains the session's `cwd`, read from the node's own lock
files exactly as a local row is read from this Mac's: a hook's `cwd` follows every
`cd` the session makes, and a row named after a subfolder is a row whose click
finds no window (D51). The card says which machine, in words: the name
of the host was on every row of that node and left `AWeve…isforum` where a project
name should be. Clicking the row raises the **Remote-SSH** window of that
folder here, if one is open (`… — folder [SSH: host]`); otherwise the menu says
where the session is. The Hub reads a remote session's transcript over ssh, read only where LampBoard has no
terminal into it.

**The hooks over there are kept current by the panel, not by you.** Every time it
connects to a node it reads what is registered there and, when the hooks carry no
token or were written under the project's previous name, rewrites them — dated
backup, refused if the file changed in between, and only when they post to that
user's own tunnel port, by the same rule that governs this Mac's file (D48).
Measured on the node this panel watches: nine command hooks under the old name,
alive and posting through the tunnel, that a repair knowing only the current name
read as *nothing installed*.

**The helper goes there too**, when it is on here and the machine's Claude
Code is 2.1.287 or later: *Connect…* (or `lampboard remote install`) also puts
the helper into that machine's Claude Code with its own `claude plugin`, and the three
files it reads into `~/.lampboard` there, owner-only — this panel's token, the
tunnel's port and the permission key. Its sessions then report their context, cost
and limits through the tunnel, and their permissions come to this panel
like a local session's ([D83](docs/04-decisions.md)). From the bar, `@name message`
and `@name ?question` reach a node's sessions too, over ssh into their own message
box; the bar says where the message went, and a quick question's answer comes back
through the tunnel. A machine that runs a
LampBoard panel of its own is left alone. The launch brings a node's helper up to this
app's version, and puts it beside the hooks of a machine connected before it could go
there ([D143](docs/04-decisions.md#d143--the-helper-beside-the-hooks)); `remote uninstall` takes the helper out with the hooks. The tunnel keeps
an ssh connection of its own, whatever your `ControlMaster` settings say, so a host
reached only through a master you authenticated by hand needs key login straight
through.

The machine needs ssh key login (no password prompt is possible), `python3` and
`curl`. The tunnel is restarted with backoff when the machine sleeps or the VPN
drops; the Settings window shows its state and the outcome of every operation.
Hosts were read from `~/.lampboard/remotes` before; that file is imported once
and no longer consulted. See
[D24](docs/04-decisions.md#d24--other-machines-are-heard-through-a-tunnel-we-open).

## Sessions in a terminal

Off by default. *Show sessions started in a terminal* (Settings › Panel, or `lampboard
terminal on`) gives a row to every `claude` started by hand in a folder no editor
window has open — Terminal, iTerm2, Ghostty, a tmux or zellij pane. The row is
named by its conversation title, carries a small terminal glyph, and is anchored
on the folder the session **started** in: the hook's folder follows every `cd`
Claude makes, the session file's does not. It exists only while
`~/.claude/sessions/` has a live file for it, and turning the switch off takes
those rows away at once.

Clicking a terminal row takes you to the **tab** hosting the session — found
through the session's process, never by guessing a window title:

| Where `claude` runs | How the tab is found | What it needs |
|---|---|---|
| **Terminal.app** | by tty, through Terminal's dictionary | Automation → Terminal, asked once |
| **iTerm2** | by tty, through iTerm2's dictionary | Automation → iTerm2, asked once |
| **Ghostty** | by the conversation title or the folder; when those name more than one surface, or none, by writing a marker title to the session's tty and asking which surface carries it | Automation → Ghostty, asked once |
| **WezTerm** | by tty, through `wezterm cli` | nothing |
| **kitty** | by pid, over kitty's remote-control socket | `allow_remote_control yes` and `listen_on unix:/tmp/kitty` in `kitty.conf`; without them the click activates kitty and the menu says why |
| **tmux** pane | the pane is selected inside tmux, then the attached client's tab as above | nothing |
| **zellij** pane | the client is paired with its server, then its tab as above; the pane inside zellij is yours to find | nothing |
| VS Code's integrated terminal | the session belongs to that window (see below) | as any editor row |

Two limits, stated. A `claude` in a terminal tab **inside a folder that is open
in VS Code** is an editor row like any other — same project, same window — and
its click raises the VS Code window. And a `claude` started from a shell that a
Claude Code session opened (a nested one) writes no session file, so it gets no
row.

Rows can be **renamed** (right-click → Rename…, or `lampboard rename <folder>
[name]`): the name is what the panel shows, by folder, and nothing else changes —
the window is still found by its title, `/sessions` still says the folder. Leave
the name empty to go back to the original.

## Sessions in the background

A session started with `claude --bg`, the kind the Agent View runs with nobody
at a terminal, is a row of its own whether terminal sessions are shown or not
([D103](docs/04-decisions.md#d103--a-background-session-is-a-row-of-its-own)).
It sits in no window, even when an editor has its folder open. The row is named by
its conversation, its second line starts with "background", and a click opens it in the
Hub, where its terminal is and you can type to it like any other session. A background session
started before the panel was running is found from its live file, just as a terminal one is.

Claude Code keeps a one-line summary of each background session, along with what
the session needs when it is blocked. The row reads both
([D104](docs/04-decisions.md#d104--a-background-row-reads-its-job)). When the
session is blocked, the row shows what it needs. When the session is resting, the
row shows the summary instead of the first line of its last answer. The row's menu
still copies `claude attach <id>`, for a terminal of your own.

### The live view

A **live window** shows a session's own terminal in a window of LampBoard's: a background session of
this Mac, or a session that runs in tmux, on this Mac or on any machine under
Settings › Other machines ([D132](docs/04-decisions.md#d132--sessions-in-tmux-here-and-on-other-machines)).
tmux keeps one process however many screens look at it, so your own terminal,
your phone and the live view can watch the same session at once. Its real
Claude Code interface, every dialog, slash command and mod included, drawn by a
terminal that does not look like one
([D130](docs/04-decisions.md#d130--the-live-view)). A header carries the session's
lamp, name and state; the window around the card takes a theme (Night, Lagoon,
Ember, Paper) and a text size from Settings › Clicks & keys, and Claude Code keeps
its own colours inside. **VS Code Light** and **VS Code Dark** bring VS Code's own
terminal colours too, so the window reads like the editor's own terminal; any fixed-width
font and a little line spacing can be chosen beside them
([D142](docs/04-decisions.md#d142--vs-codes-colours-in-the-live-view)). **Like my
VS Code** reads the colours of the VS Code on this Mac instead, its profile and
theme, and the fixed-width sibling of its chat font when there is one
([D144](docs/04-decisions.md#d144--like-my-vs-code)).

- **Closing the window detaches.** The session goes on under Claude Code's own
  supervisor, its lamp keeps working, and opening it again picks it up where it is. A
  session that ends when closed goes back to the Hub instead.
- **In the Window menu** while it is open, and ⌘C, ⌘V and ⌘A work
  as anywhere else ([D138](docs/04-decisions.md#d138--keys-and-a-way-back-to-the-live-window)).
  Out of the Dock, LampBoard is in it while a live window is open.
  Quitting LampBoard detaches every window the same way; a session that ends when
  closed ends with LampBoard, which asks first.
- **One window per session.** Two attaches of different sizes draw over each
  other, so a second window brings the first one forward. The Hub's centre shows the same
  terminal, moved rather than attached again (D162).
- **Only sessions with one writer.** A background session, or one in tmux. A
  session open in an editor or a plain terminal has a writer already: a second one
  would fork its conversation without a word (measured). Its click still goes where
  it lives.
- **New session…** (the panel's ⋯, ⌘N) asks where, which folder and what name,
  then starts it in tmux, on this Mac or on that machine, and opens it in the Hub,
  which it outlives ([D133](docs/04-decisions.md#d133--a-new-session-from-lampboard)).
- **New session here…** (a row's menu) is the same form with the row's folder and
  machine in it.
- **Permissions.** A session starts in Claude Code's Auto: it checks each action
  itself, refuses what looks risky, and asks after refusing too often. Where an account
  or a model has no Auto, Claude Code asks. Settings › Acting on sessions › Permissions
  in sessions LampBoard starts changes that for every start: Auto, Ask (what Claude
  Code's allow rules permit still runs without asking), Bypass on Shift+Tab, or Bypass.
  New session…, Attach a project and Resume choose it for one session. A Claude Code
  too old to have the mode starts without it, and its terminal says so in one line
  ([D202](docs/04-decisions.md#d202--auto-is-the-permission-mode-of-a-session-lampboard-starts)).
- **Agent.** New session…, New session here… and Attach a project ask which agent
  to start: Claude Code, as always, or Codex, opencode or Antigravity (`agy`) where
  that machine has it installed, or a command of your own (Settings › Acting
  on sessions › Your own agents on this Mac; `"agents": [{"name": …, "command": …}]`
  in `~/.config/lampd/config.json` on another machine, listed by `lampd agents`).
  Another agent starts in tmux in the folder, in the same terminal in the Hub; the
  account and the permission mode are Claude Code's and are not offered for it. Its
  row is open while its tmux session is and goes when it ends. Its lamp rests: only
  opencode's state is read (working, done, stopped, from its own `opencode.db`).
  Resume takes up Claude Code conversations only
  ([D192](docs/04-decisions.md#d192--the-agent-is-chosen-when-a-session-opens)).
- **Move to LampBoard…**, on a row whose conversation is open in VS Code (or
  Cursor, or Windsurf), ends that editor's process and takes the conversation up
  here in tmux, in its own terminal in the Hub, with its memory (in the
  background where tmux is not installed). It is offered only between
  turns, and only for a folder Claude Code trusts, so nothing is left without a
  process. Close the tab in VS Code afterwards.

The terminal is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), vendored
([D129](docs/04-decisions.md#d129--a-terminal-of-our-own-vendored)).

## Any long job as a row

`lampboard watch -- npm test` runs the command in your terminal, exactly as it
would have run — same output, same input, same exit code, Ctrl-C included — and
puts a row in the panel for it: yellow while it runs, green when it exits 0, red
with its exit code otherwise. The row sits with the sessions of the same folder;
`--name` gives it a name other than the program's (arguments are never shown:
they carry passwords). With no panel running, the
command runs anyway and says so once ([D70](docs/04-decisions.md)).

## The helper

The helper is LampBoard's companion mod: Claude Code 2.1.287 and later run plugins
of function hooks inside each session, and LampBoard carries one. Settings › Claude
Code & Codex installs it, and so does `lampboard mod install`, into every Claude Code on
this Mac, through Claude Code's own `claude plugin` commands. From then on each
session tells the panel its context as Claude Code counts it, what it has cost, the
account's rate-limit windows, which tool it is running, and why it ended. A working
row that has sat on one tool for a quarter of an hour shows `⌛` and how long, and
its card names the tool and the line: a build that takes ten minutes, or a command
left waiting on input.

It reads the home, LampBoard's token, port and permission key, and of a running tool its name and
the first line of its shell command or its file path — no conversation, no file's
contents; the panel masks anything in a command that looks like a secret — never
runs a tool or writes a file itself, adds nothing to a conversation but the project
rules (below), and talks only to
`127.0.0.1`, and only once that port answers as LampBoard. `claude plugin validate
--strict ~/.lampboard/mod-marketplace/mod` lists exactly that. The colours of the
rows still come from the hooks, with or without the helper
([D65](docs/04-decisions.md)). `lampboard mod uninstall` takes it out, and
`uninstall-hooks` takes it out with the hooks.

**Searching what was said.** The bar finds your conversations by their words too,
after the open sessions — "zanzibar" finds the closed one where you planned it, and
choosing it copies the command that resumes it. The index lives in
`~/.lampboard/index.sqlite`, owner-only: what you typed and what Claude answered, from
the last ninety days, kept up from the transcripts every thirty seconds, no token
spent, left out of backups. `lampboard search <words>` answers from a terminal, and
`lampboard search --reset` takes the index away ([D88](docs/04-decisions.md)).
"This week" in the bar, or `lampboard week`, sums up the last seven days from the
same index: prompts, conversations, projects, the busiest day, and per project the
conversations' names, without a token ([D90](docs/04-decisions.md)). In the bar the figures are
tiles, and one of them is how long your sessions waited on you: from an answer to
your next prompt in that conversation, leaving out any gap over four hours, which
is you away rather than a session waiting
([D109](docs/04-decisions.md#d109--the-week-in-tiles-with-the-time-sessions-waited-on-you)).

**A line above every session's prompt.** While another session waits for you — a
permission, a question, a stuck or failed turn — the helper draws one line above the
prompt of the others: `⚑ LampBoard · 1: docs-site: Bash: npm publish`. A digit at an
empty prompt brings this panel up on that session; nothing is answered from the
line. In the terminal and the Claude app (one chat at a time there); not in VS Code,
where mods draw nothing. Settings › Claude Code & Codex turns it off
([D84](docs/04-decisions.md)).

**Every lamp beside the conversation.** `/lamps` (helper 1.14.0) opens a pane next
to the conversation with every session the panel shows, the ones that want
something first, each in its colour and its state's word. A digit, or a click,
brings that session forward as a click on its lamp would. It opens only when
asked, refreshes every three seconds while open and asks nothing once closed; it
needs Claude Code's full-screen layout, which a background session's attach and
the live view always use ([D131](docs/04-decisions.md#d131--every-lamp-beside-the-conversation)).

**Claude Code's look.** In the live view the helper (1.15.0) draws the
conversation the way Claude Code's VS Code panel does:
- your prompts in rounded boxes;
- one line per tool call, with its file or command and a dot for how it went;
- edits as framed diffs;
- todo lists as checklists;
- the model and how full the context is under the prompt.

The permission dialog and the prompt box stay Claude Code's own.
Settings › Clicks & keys › *Claude Code's look* turns it on in LampBoard's
windows (the default), in every terminal, or off
([D134](docs/04-decisions.md#d134--claude-codes-look)).

**Permissions from the panel**, off until you switch on *Answer permission prompts
and questions* in Settings › Acting on sessions. Then a call Claude Code would put to its "Do you want to proceed?" dialog is
put to the panel first: it opens under the session's own row with **Allow** and
**Deny** (or `A` and `D` once you have clicked the panel; `J` and `K` move between
the rows that wait), inert for the first 0.6 seconds so a click meant for something
else never answers it. Unanswered in 55 seconds, it goes back to the session's own
dialog, and the line says so. Only
what the engine would have asked you: a call it allows or refuses by itself is
never changed. What the call would do, when that is known without running it, is
read from the command's first line — a command that "deletes recursively" or
"force-pushes", or "more lines unseen" when it goes on past that line; an edit's "−3
+5 lines". A red ⚠ beside the line marks the dangerous ones, its tooltip says why,
and its Session view shows it in full ([D87](docs/04-decisions.md)). A fixed list of
spellings, not a guarantee. A question Claude asks you with two to four options waits there the
same way for 20 seconds, its options as buttons and on the digit keys, and the one
you pick is your answer ([D86](docs/04-decisions.md)). The helper proves the ask with a key of its own,
`~/.lampboard/check-key`, which it sends nowhere, and believes only an answer
signed with it, so nothing else listening on that port can say *allow*; it finds
the panel from your home folder, which a project's settings cannot move
([D80](docs/04-decisions.md)).

**Project rules every session keeps to.** When you settle something in one session,
for example "every timestamp is stored in UTC", the parallel sessions in the same
repository don't know it. A project rule — `lampboard decide <repo> <text>`, or a
row's menu — puts it on the repository's board. With its next prompt, each session
working in that repository reads the rules as
context the model gets and you don't see. It reads it once each time the board
changes, not with every prompt. When a project rule is taken off, a session that
was told about it is told it no longer applies.

A repository holds at most twenty project rules, one line each, because each one
enters every one of its conversations. From the panel, right-click a row:
choose *Add a project rule for “repo”…* to add one, or open *Project rules* to take
one off. From a terminal, `lampboard decisions` lists them and
`lampboard undecide <repo> <n>` takes one off. The board lives in
`~/.lampboard/decisions.json`, owner-only. The helper asks for the board with the
permission key and takes it only when it is signed with that key, so nothing else
listening on the port can put words in front of a model
([D105](docs/04-decisions.md#d105--a-decision-pinned-for-a-repository-reaches-every-session-in-it)).

## The first minute

The first launch opens a small window of eight screens, each with one idea and one
button that does what is still missing: connect Claude Code (and Codex, where it is
installed); wait for the first lamp, or put three sample rows in the panel; the
three colours worth knowing; the click that brings the right window forward, and
the Accessibility permission it needs; answering a permission from the panel, and
the helper that takes; ⌘K; alerts only when a session needs you; and, for teams,
`lampd` on a Linux machine that stays on, with the lines that install it and
*Link a machine…*. A screen whose
step is already done says *Next*. Settings › About & help opens it again
([D126](docs/04-decisions.md#d126--the-first-minute-on-your-own-sessions)).

**Practice with samples** puts three invented rows at the top of the real panel —
api, docs-site, events — marked by a band that says *Samples*, with *Remove* beside
it. api works, then has an answer, then asks, so the three colours play out in
twenty seconds; a click on a sample reads it. They are drawn and nothing else: no
notification, count or LampMaster round ever sees them. In 1.0 this was a second
copy of the app, opened over the real panel; it is gone.

**Learning when it matters.** The first time something is on the panel — a session
asks, a turn stops, four fifths of the five-hour window are gone, six rows are
open, a project folds under *Resting* — two lines at the top say what it means and what
can be done, with *Got it*. Each tip once, one a day at most, only while the panel
is on screen and nobody is typing in it, and gone by itself once its thing is over ([D127](docs/04-decisions.md#d127--learning-when-it-matters)).

**What LampBoard can do**, in the panel's ⋯ and in Settings › About & help, lists
every capability by what you want — answer sooner, stay out of trouble, spend less,
work across sessions, step away, look back and far —, each in a sentence, saying
whether it needs the helper, with *Try*, which does the gesture in the real panel,
and *Turn on…*, which opens its switch in Settings and installs the helper first
when it is the helper's.

## Ways to set it up

Step by step, in [docs/guides](docs/guides/README.md): everything on
[one Mac](docs/guides/one-mac.md), with the phone optional; a Mac and an
[always-on Linux machine](docs/guides/mac-and-node.md) running `lampd`, with an
iPhone or iPad; and a [worked example](docs/guides/example-founder.md) with two
machines, two accounts, agents at night and a team.

## Installation

```bash
brew tap marmyx77/tap
brew trust marmyx77/tap
brew install --cask lampboard
open -a LampBoard
```

That is the whole of it: the first launch connects Claude Code from its welcome
window. The middle line is not ceremony: since Homebrew 6 a
cask from a third-party tap is refused until the tap is trusted, and the refusal
names neither the cask nor a reason a newcomer can act on. Measured here on
Homebrew 6.0.20 — without it, `brew install` ends at *Refusing to load cask …
from untrusted tap*.

**Claude Code 2.1.63 or later for native hooks.** Most of the hooks post
natively, and the `http` hook type appeared in that release (its changelog, not a
measurement here). The installer reads which Claude Code is installed — the native
installer's `~/.local/bin/claude` link names its version, `claude --version` is the
fallback — and below that release keeps every event on the script and says so;
`lampboard status` shows the version it found. A version it cannot read is taken
as current, because Claude Code updates itself and degrading everybody for a
failed read would be the wrong trade (D49). The same rule is applied to every node.

**Without Homebrew**, the disk image lives at one address that never changes:

```
https://github.com/marmyx77/lampboard/releases/latest/download/LampBoard.dmg
```

**From a fleet manager**, the signed and notarized installer package, at an
address that never changes either:

```
https://github.com/marmyx77/lampboard/releases/latest/download/LampBoard.pkg
```

It installs `LampBoard.app` into `/Applications` and declares `com.lampboard.app`
and its version in the package's own metadata, which is what an MDM reads to
decide whether the copy on a Mac is older than this one. A disk image has no
version field anywhere in the format, so with one of those the number has to be
typed by hand — typed high, update commands never stop; typed low, they never
start.

Every release publishes four files: each artefact under its version, and a
byte-for-byte copy under the version-free name, made after notarization so the
ticket travels with it. Those two addresses are meant for anything that fetches
on a schedule rather than by hand, because a link carrying a version is correct
the day it is written and wrong at the next release, while still answering 200.

The package carries no install scripts. The hooks live in each person's own
`~/.claude/settings.json` and the app offers to register them on first launch,
which is the moment somebody is there to answer; a package runs as root with no
session around it, and `lampboard install-hooks` can be run per user from a
script if you would rather not wait for that.

> **macOS asks once, and everything waits until you answer.** Homebrew marks
> every download, so the first launch raises the *downloaded from the Internet*
> dialog — while you are still reading the terminal. Click **Open**. Until you
> do, the panel does not appear and every `lampboard` command hangs against a
> server that has not bound its port, with nothing on screen to say why.

The app opens on install, on its welcome and then the Hub, with a lamp in the menu
bar and the lights in a corner of the screen, and `install-hooks` registers
Claude Code's hooks, and Codex's too if you have it.

> One step nobody can do for you, and only for Codex: open Codex, run `/hooks`,
> and approve the entry. Codex will not run a hook it has not been told to trust,
> and **says nothing when it declines** — the file is right, the events never
> fire, and there is no error anywhere to explain it.

To build it yourself instead, you need macOS 14 or later, and
Xcode's Command Line Tools (`xcode-select --install`), which ship the Swift 6.2
toolchain. Full Xcode is not required.

```bash
./Scripts/build-app.sh
open dist/LampBoard.app
```

The icon is drawn by [`Scripts/make-icon.py`](Scripts/make-icon.py) and committed
as `Resources/LampBoard.icns`, so the build needs no Python. It is the letter
**L**, built from six lamps on a dark plate: four down the stem, three along the
foot, the corner counted once. Four tall and three wide comes to exactly six
lamps and the panel has exactly six states, so the letter carries the whole
vocabulary rather than being only an initial — and the lamps sit along the path
the eye takes anyway, urgency falling as it goes: the orange that is asking for
you, the green that has an answer, the yellow that is working, the blue that is
waiting on something it started, then the two reds. Those two are the same hue at
two brightnesses: a turn that failed, and the dim red a session at rest had until
1.1. The column now draws rest as a grey ring
([D124](docs/04-decisions.md#d124--the-panel-without-its-copies)); the icon keeps
the red, because a grey lamp in the foot of the letter reads as a stroke switched
off.

A letter needs every stroke lit, so this is the one drawing here that shows a
pose the panel never strikes: with half the lamps dark the L breaks in two. The
last red is dimmed and never switched off for the same reason — a hole in the
foot reads as a letter fading out.

It is generated rather than drawn because the rules that keep it readable are
arithmetic, and here they are three `assert`s rather than a habit: the gap
between two lamps is never less than a fifth of a lamp, below which the stem
closes into a bar and the L stops being a letter; four lamps tall always fit
inside the tile with a margin, because a mark touching the rounded edge reads as
a rendering fault; and a lamp is never less than two pixels across at 16 px. That
last one bit immediately — the small sizes draw their lamps larger to survive,
and the first lift tried was big enough to push the foot into the edge. The sizes
below 128 px are not the large one shrunk: they get flat discs, drawn larger,
because at that scale the gradient and the halo land between pixels and only mute
the colour.

On first launch the welcome window connects **every agent on this machine** with
one button: `~/.claude/settings.json` for Claude Code, and `~/.codex/hooks.json`
where Codex is present. A script that sets up many Macs can do it from a terminal:

```bash
dist/LampBoard.app/Contents/MacOS/lampboard install-hooks
```

Existing hooks are preserved and a dated backup copy of each file is created,
named after the file it copies. Sessions that are **already open** pick up the
new configuration only when they restart.

The command answers `0` when everything that could be installed was, `1` when
nothing worked, and `2` when one agent was set up and another failed — because a
script that has half-installed the hooks should not be told it is finished.

### What it asks for, and why

Nothing on first launch. The traffic lights light up from the hooks alone, and
the two system permissions are asked for at the moment they are needed — the
first time you click a row — because a permission requested before you have seen
what the app does is a permission you have no reason to grant.

| What | What it is used for | If you refuse |
|---|---|---|
| **Nine lines in each agent's own configuration** | `~/.claude/settings.json`, and `~/.codex/hooks.json` where Codex is present: they tell the panel when a session changes state. Existing hooks are kept and a dated backup is written. | The column stays empty; nothing else works either. Undo: *Disconnect…* in Settings › Claude Code & Codex, or `lampboard uninstall-hooks`. |
| **Accessibility** | macOS calls it "controlling your computer". It is used for one thing: bringing the editor window of the row you clicked to the front. | The click still activates the editor, but cannot choose which window — you land wherever you were last. |
| **Automation** | Reading window titles, to tell your projects apart. One entry per application it has to ask: System Events for editors, plus a terminal application for its own tabs. | Same as above: the application comes forward, the right window does not. |
| **Notifications** *(optional)* | Alerting you when a session blocks while you are elsewhere. | The panel still shows it; nothing pops up. |

Everything stays on this Mac. The panel's server listens on `127.0.0.1` and is
never exposed, and it refuses anything a web page in your browser could send it —
a request carrying `Origin`, or a `Host` that is not loopback
([D68](docs/04-decisions.md)); nothing is sent anywhere. Every switch above can be turned off
again in the same place, and lampboard keeps working with less precision
rather than failing.

When a click cannot raise a window, the panel says so **on itself** — a line
under the rows with a button that explains the permission and opens the right
pane. It used to say so only at the bottom of a context menu, which is a place
nobody looks; the result was an app that read as broken.

### Permissions

On the first click on a traffic light, macOS asks for **two distinct
authorizations**, granted in two different panes:

- **Privacy & Security › Accessibility** — to raise the exact VS Code window
- **Privacy & Security › Automation › lampboard › System Events** — to read the
  window titles
- **Privacy & Security › Automation › lampboard › Terminal / iTerm2 / Ghostty**
  — one entry per terminal application, asked at the first click on a row of
  a session running there (only with *Show terminal sessions* on). WezTerm and
  kitty are driven through their own CLIs and ask for nothing.

Both of the first two are needed. Without them the click falls back to `open -b`: VS Code still comes to the
front, but the right window is not raised.

> **If lampboard is already in the list with the switch on and the click still
> doesn't work**, macOS is remembering an older copy. These authorizations are
> keyed on the signature, not the name, so a build from source and a release
> leave separate records — measured on one machine: four of them for the same
> bundle identifier, of which the list showed one, switched on, while the running
> app held nothing. Removing the visible row is not enough:
>
> ```bash
> tccutil reset Accessibility com.lampboard.app
> tccutil reset AppleEvents com.lampboard.app
> pkill -x lampboard && open -a LampBoard
> ```
>
> The relaunch is not optional: `tccutil` clears the records, but macOS keeps the
> accessibility session of a **running** process open until it exits — so without
> it the app goes on holding what you have just taken away, and the next check
> reports a state nobody is in any more. Then click a traffic light and answer
> the request.

> **It has to be re-authorized after every rebuild.** The bundle is ad-hoc signed,
> and the signature changes on every build: macOS considers it a different app and
> the previous authorization no longer counts, while still showing the switch as
> on. If the app is already listed but the permission doesn't work, select it,
> press "−", and add it back from `dist/LampBoard.app`.

**To never do that again**, once and for all:

```bash
./Scripts/create-signing-identity.sh   # asks for your keychain password
./Scripts/build-app.sh
```

It creates a self-signed certificate in the user keychain: the signing requirement
hooks onto the identity instead of the binary's hash, and the authorizations
survive rebuilds. No administrator privileges, no system modifications; at the
bottom of the script there is how to undo everything. It is also the prerequisite
for launch at login, which with an ad-hoc signature stays **blocked** — it would
leave an orphaned record in Settings on every build.

`lampboard status` shows the state of the two permissions separately.

### Giving it to somebody else

```bash
./Scripts/release.sh            # dist/LampBoard-<version>.dmg
```

The version comes from the git tag, so a disk image cannot carry a number no
commit has. The script has three outcomes and tells you which one you got,
asking Gatekeeper here before the file leaves:

| What is in the keychain | What comes out |
|---|---|
| the local certificate only | a disk image **macOS refuses** on any other Mac. A tester gets in with right-click on the app › Open, knowingly |
| a Developer ID certificate | a signed disk image, **still refused** the first time on a Mac that has never seen it: signing is not what lifts that |
| Developer ID + a notarization profile | signed, notarized, stapled — it opens with a double click |

The last one needs the Apple Developer Program, and two things from you once:
the **Developer ID Application** certificate, and a notarization profile in the
keychain, built from an app-specific password made at appleid.apple.com.

```bash
xcrun notarytool store-credentials lampboard \
    --apple-id you@example.com --team-id TEAMID --password <app-specific>

export LAMPBOARD_SIGNING_IDENTITY='Developer ID Application: … (TEAMID)'
export LAMPBOARD_NOTARY_PROFILE='lampboard'
```

Neither belongs in this repository, so the script reads both from the
environment; with a single Developer ID in the keychain it finds it on its own.
The bundle it signs is a **copy**, never `dist/LampBoard.app`: macOS grants
Accessibility and Automation to a signing identity, so signing the daily app
with a different one would silently revoke the permissions of the panel you are
running while you release.

**From a machine that cannot sign.** On a Mac nobody logs into, the identities and
the notarization profile live in a keychain of their own, which `release.sh`
unlocks from a file only its owner can read (`LAMPBOARD_NOTARY_KEYCHAIN`,
`LAMPBOARD_NOTARY_KEYCHAIN_PASSWORD_FILE`). `Scripts/release-remote.sh vX.Y.Z`
sends the tag to the mirror, runs the release on that account over ssh, and
brings the four files back into `dist/`; nothing secret crosses the connection
([D106](docs/04-decisions.md#d106--releases-are-signed-on-the-test-mac-in-a-keychain-of-their-own)).
Notarization is what forces the **hardened runtime**, which by default takes
away the thing this app does for a living — Apple Events — so the script signs it
with the entitlement that gives it back, and nothing else.

> If the click stops working, the first thing to check isn't the permission: it is
> **how long the app has been running**. A new bundle does not replace the process
> already running, and a build that is an hour old is indistinguishable from a
> revoked permission. `pkill -x lampboard; open dist/LampBoard.app`

### Updating it

*Check for updates…* in Settings › About & help. It asks GitHub what the latest release
is and says one of three things: you are on it, there is a newer one, or the
question could not be answered.

**How it asks matters.** It sends one request to the address that never changes,
`…/releases/latest/download/LampBoard.dmg`, without following the redirect GitHub
answers with: the redirect names the newest release, and reading it costs no API
call. The first version asked the REST API instead, and the API answers anonymous
callers **sixty times an hour per public address**. An office shares one address,
so it shares those sixty among every panel in it and every other tool that asks
GitHub without a token — which is how, on 21 September 2026, the colleagues behind
one router read "GitHub is rate-limiting anonymous requests" while a person on
another network was offered the update. The API is asked only when the redirect
could not be read at all, never when it was read and refused (D50).

If there is a newer one you get a button, and nothing happens until you press it.
That is not timidity: macOS grants Accessibility and Automation to a **signing
identity**, so a replacement signed with the same certificate inherits the
permission to drive this Mac's keyboard and windows without asking anybody
anything. An app with that permission asks before it replaces itself.

When you do press it, four things are proved before the running copy is touched,
and any one of them failing stops everything with nothing installed:

- the disk image passes **Gatekeeper's own assessment** — signed *and* notarized,
  the same verdict a stranger's Mac would reach;
- the app inside verifies as intact against its own signature;
- its **Team ID equals this copy's**, so a valid Developer ID belonging to
  somebody else is refused — compared against the running app rather than a
  constant, because a constant could be edited by whoever edited the download;
- its bundle identifier is ours.

The download location is pinned to this project's releases, so the answer from
GitHub cannot redirect the update elsewhere. Then the app replaces itself and
comes back: the permissions survive, because the certificate is the same one.

### Removing it

In this order, because the second step needs the app to still be there:

```bash
pkill -x lampboard
/Applications/LampBoard.app/Contents/MacOS/lampboard uninstall-hooks
rm -rf ~/.lampboard "$HOME/Library/Application Support/lampboard"
tccutil reset Accessibility com.lampboard.app
tccutil reset AppleEvents com.lampboard.app
```

Then drag the app to the Trash. `uninstall-hooks` reaches both configurations —
`~/.claude/settings.json` and `~/.codex/hooks.json` — and removes only the
registrations it added, leaving the rest of each file alone; the `tccutil` lines
take the authorizations back, which the Trash does not do on its own, and the
helper and the `lampmaster` MCP server go with the hooks, and a
record left behind is what makes a later reinstall behave strangely.

## How it works

Two independent sources, because neither is enough on its own:

```
  what happens                        who exists right now
       │                                     │
Claude Code (hooks)                 ~/.claude/sessions/<pid>.json
       │                                     │  every 5 s, kill(pid, 0)
   hook.sh                                   │
       │                                     │
POST 127.0.0.1:9877/signal ──────┐   ┌───────┘
                                 ▼   ▼
                            state machine
                                  │
                     ~/.claude/ide/*.lock → workspace
                                  │
                        column of traffic lights
```

**The signal.** Claude Code exposes thirty-one lifecycle events. Nine are
needed: six at the edges of the turn — `SessionStart`, `UserPromptSubmit`,
`Notification`, `Stop`, `StopFailure`, `SessionEnd` — plus `SubagentStart`,
`SubagentStop`, and `PostToolUse`, the one in-turn heartbeat, which is there for
a single reason: it is the only event that can prove a permission prompt was
answered. A shell script of some twenty lines forwards them to the local server and
**always exits 0**: a failing hook can interrupt a Claude Code turn, and nobody
wants their work to stop because a widget wasn't running.

The two subagent events cost in proportion to the **number of agents**, not to
tool calls: a thirty-three agent workflow is sixty-six requests over three
quarters of an hour, against the thousands `PreToolUse` would produce.

With `--with-tool-events` you also register `PreToolUse`. It makes the yellow
move on every tool call rather than every completed one, at the cost of one more
process per **single tool call** — and it cannot release a pending question, since
it runs *before* the prompt, not after the answer.

**The workspace.** The hook only reports the `cwd`. To work out which window hosts
it, the app reads the lock files the extension drops in `~/.claude/ide/`, one per
window, with `workspaceFolders` inside. The match is by longest prefix, comparing
path components rather than strings: `/dev/project-old` must not come out as
inside `/dev/project`. If no window contains that `cwd`, the session belongs to no open editor: it is
ignored — unless *Show terminal sessions* is on, in which case the folder it
started in becomes its place (see 'Sessions in a terminal').

**It doesn't matter how you started the session, it matters where it runs.**
`claude` launched from VS Code's *integrated* terminal sits in the same window and
the same project, and deserves the same traffic light. The only filter left excludes what isn't interactive — the `sdk*` entrypoints,
`print`, and a session file whose `kind` is not `interactive` — because there
nobody is waiting. It is a **deny**-list, not an allow-list: when it's wrong it shows one
row too many, a mistake you can see and fix, instead of hiding one, which stays
silent.

**Cursor too.** The name in the lock is `vscode.env.appName`, and VS Code forks
write their own into it: discarding them was not a choice, it was a side effect of
the check on the name. The table of recognized editors is deliberately short —
only the ones whose declared name, bundle identifier and process name are known,
and whose window title follows VS Code's format.

**Who exists right now.** The hooks report what *happens*, never what disappeared
or what was already there. That's why every 5 seconds the app reads
`~/.claude/sessions/`, where Claude Code writes one file per process with the PID
in the name, and checks liveness with `kill(pid, 0)` — a syscall that sends no
signal, it only asks the kernel whether that process exists. It serves two
purposes:

- **dead rows disappear**: close a Claude panel and the row goes within 5 seconds,
  instead of staying clickable for hours pointing at nothing;
- **the column is full at startup**: sessions already open are adopted as `idle`
  with the timestamp taken from the file, instead of staying invisible until you
  do something in that window.

An empty set is ignored: it almost always means the read failed, not that every
session vanished at once.

**The subagents, and why the state is derived.** With background agents the real
sequence is: `SubagentStart` ×N → `Stop` (the parent turn returns control) → *the
agents work for tens of minutes* → `SubagentStop` ×N.

Taking that `Stop` literally paints green — "there is an answer to read" — onto a
session that is still working. So the displayed state is not the one the hooks
wrote, it is **derived**:

```swift
public var status: SessionStatus {
    guard activeSubagents > 0 else { return baseStatus }
    switch baseStatus {
    case .awaiting: return .awaiting
    case .working: return .working
    case .ready, .idle, .waiting, .failed: return .waiting
    }
}
```

It follows on its own that when the last agent finishes, the green set aside
resurfaces without anyone having to remember it. Waiting for a permission wins
regardless: it blocks everything.

The counter resets at the **next prompt**, not at the end of the turn — it is a
certain boundary, and it doubles as a safety net if a `SubagentStop` gets lost
along the way.

**Getting back to the window.** VS Code exposes no AppleScript dictionary, so the
only handle is the window title, which has the form
`<context> — <folder> — <profile>`. Recognition lives in Swift rather than inside
the AppleScript script, so it is verifiable without opening windows: it scores the
titles and raises the winner. If the Accessibility permission is missing, the
fallback is `open -b <bundle>` **with no path**: it brings VS Code to the front
without being able to create windows.

**The right tab, not just the window.** Once the window is raised, the click can
also open the Claude tab of that precise session. The extension registers a URI
handler for `/open` that reads the `session` and `prompt` parameters — verified by
reading `extension.js` of 2.1.220:

```js
case "/open": {
  let w = x.get("session"), E = x.get("prompt");
  executeCommand("claude-vscode.primaryEditor.open", w, E);
}
```

Hence `vscode://Anthropic.claude-code/open?session=<id>`.

Two cautions, because it is an extension's **internal** contract and not a public
API. First: the deep link fires **only once the right window is already in front**,
never as a fallback — the extension opens it in whichever window has the focus,
and if that were the wrong one, not finding the session there, it would open a new
tab for it. For the same reason it is never sent for a session the extension did
not start — `claude` typed in the integrated terminal has no tab to find, and the
link would open one on every click; the entrypoint the hook reports decides.
Second: there is a switch in the context menu, so if a future version
changes the contract there is no need to recompile. It is **off by default**,
because VS Code asks for confirmation on every invocation. If it stops working,
the click still takes you to the right window.

## Non-obvious choices

**Red is dim.** With a dozen sessions the column spends most of its time entirely
red. If rest shouted as loudly as green, the eye would stop distinguishing the
state that matters.

**Only amber blinks.** Blinking is a scarce signal: spent on several states it
signals nothing at all.

**Green resists late signals.** After `Stop`, a `PostToolUse` from the turn that
just closed can arrive. Without an explicit rule the traffic light would go back
to yellow and the ready answer would go unnoticed. A new `UserPromptSubmit`, by
contrast, does return it to yellow: it means you read it and started again.
`failed` is the exception — it clears on click like the others, but it does **not**
resist a restart: if the turn resumes after an error, yellow is the correct
information and red would be a leftover.

**Four events that stated falsehoods, and what became of them.**

| Event | Before | Now |
|---|---|---|
| `StopFailure` | `ready` (green) | `failed`. A turn cut short by a rate limit produced nothing to read: showing it green like a completed turn was the most expensive lie in the column. The only exception is `max_output_tokens`, where the text exists and is merely incomplete |
| `Notification(idle_prompt)` | `ready` (green) | nothing. It is an inactivity timer, not an answer: it invented answers that never arrived. If it does reveal a session the app didn't know about, it creates it as `idle` |
| `SessionStart(source: compact)` | `idle` (red) | nothing. Auto-compact fires **mid-turn**: treating it as the start of a session cleared the yellow of a working session and sank it to the bottom of the column |
| `Notification(elicitation_dialog)` | ignored | `awaiting`. An MCP dialog blocks the session as much as a permission request |

**Yellow expires.** The periodic cleanup exempted `working` unconditionally — the
rule was "a long turn is not a dead session". But `Stop` **doesn't fire if you
interrupt a turn with Esc**, and no other hook covers it: every interruption left
a yellow row behind forever. The threshold now applies to every state. If it gets
it wrong, the damage is bounded: on the next signal the reducer recreates the row.

**Subagents have no traffic light, but they count.** They work inside the parent's
turn, so their signals — recognizable by `agent_id` — are discarded.
`SubagentStart` and `SubagentStop` are the exception: they carry `agent_id` too,
but they don't report the subagent's *work*, they report that the subagent
**exists**, and that is a fact about the parent's turn.

**The panel is `nonactivating`.** Without it, clicking a traffic light would
activate lampboard and take the focus away from VS Code an instant before giving
it back, with a visible flicker on every click.

**The server listens only on 127.0.0.1, and the constraint is explicit.** For a
while the code relied on `NWParameters.acceptLocalOnly`, which looks like it says
"this machine only" and actually says "this network link only": `lsof` showed
`TCP *:9877 (LISTEN)`, that is, a socket reachable by anyone on the Wi-Fi. Now
there is `requiredLocalEndpoint`, and an end-to-end test queries `lsof` against
the live process to verify the fact instead of the intention.

**`GET /sessions` wants a token, `POST /signal` refuses a wrong one.** The read
endpoint exposes the names and paths of the open projects, which on a development
machine are information: without a token any local process could read them,
including the Claude Code sessions themselves. The one that *receives* the signals
used to stay open, on the reasoning that a hook failing authentication would block
a Claude Code turn for the sake of a decorative widget. Measured on 20 September
2026, that premise did not hold: a hook whose endpoint is gone costs the turn
nothing, and nothing but `SessionEnd` ever says so on screen. So the route now
refuses a token that is present and wrong, and still accepts one that is absent —
for one more release, because hooks written by 0.4.0 carry none. Both halves of an
installation carry it now, the native headers and the script, and every launch
brings an installation addressed to it up to the current token (D48). A node's
hooks are brought up to date the same way, over ssh, every time the panel connects
to it — including the ones written under the project's previous name.

**What a still-open endpoint is not allowed to do.** Because that route still
accepts a request with no token, everything arriving on it is treated as untrusted. The `transcript_path`
it carries is opened for reading, so it is accepted only under `~/.claude`, where
Claude Code actually writes transcripts — `..` resolved first, and a sibling
directory whose name merely starts the same refused. Before that rule a forged
signal naming any file produced a row holding it, and the Hub would
have read it. A row itself still cannot be conjured out of nothing: it needs an
editor window open on that folder, or a live session file.

## Commands

```
lampboard                          start the panel
lampboard install-hooks            register the hooks in ~/.claude/settings.json
lampboard install-hooks --with-tool-events
lampboard uninstall-hooks          remove the registrations (the script stays on disk)
lampboard status                   configuration and detected sessions
lampboard selftest                 check the whole chain and report what's missing
lampboard sessions                 the column as the running app sees it
lampboard usage                    ask Anthropic how much of the plan is used, here and on every node
lampboard terminal on|off|status   rows for claude started in a terminal
lampboard rename <folder> [name]   the panel's word for a row; no name restores it
lampboard decide <repo> <text>     pin a decision every session in that repository reads
lampboard decisions [repo]         the pinned decisions, numbered
lampboard undecide <repo> <n>      take one off
lampboard remote [list|add|install|check|uninstall|remove] [host]   another machine's sessions (see above)
lampboard next                     raise the next waiting session
lampboard open <n>                 raise the project bound to slot n
lampboard open                     list what the slots address
lampboard new <n>                  open a new conversation in slot n's project
lampboard chat <n>                 open the Hub on the row in slot n
lampboard focus <workspace>        reproduce the click and explain what happens
lampboard focus <workspace> --dry-run    diagnose without activating anything
lampboard mod install|uninstall|status   the helper (the companion mod) in every Claude Code session
lampboard watch [--name N] -- <command>  the command as a row: yellow, then green on 0 or red
lampboard help
```

Options: `--port N` (default 9877), `--skip-setup-prompt` (useful if you launch
the app at login), `--headless` (server only, no panel: the e2e tests use it).

`sessions` and `next` talk to the **running instance**: the terminal process knows
nothing about the column's state, and asking it is the only way to get a true
answer instead of a plausible reconstruction.

The panel can be dragged and remembers its position.

With `LAMPBOARD_DEBUG=1` the app writes `~/.lampboard/debug.log`.
`LAMPBOARD_HOME` moves every path under a different root — the end-to-end tests
use it so they never touch the real `~/.claude`.

### The read endpoint

```bash
curl -H "X-LampBoard-Token: $(cat ~/.lampboard/token)" \
     http://127.0.0.1:9877/sessions
```

It returns, for every session: `status`, `workspace` (the folder's name) and
`path`, the timestamps in ISO 8601, `activeSubagents` and `waitingOn`,
`failureReason` and `lastMessage`, `muted`, the **keyboard slot**, the
`transcriptPath`, the `host` when the session runs on another machine, the
`entrypoint` Claude Code reported, the `origin` (`editor` or `terminal`), the
conversation `title` once there is one, and the `label` — what the panel calls
the row: the name you gave it, or the title of a lone terminal row, or the
folder. The slot and the label are in the contract because no outside reader
could work them out: the order and the names are yours, and they live in the
preferences. The token lives in `~/.lampboard/token`
with mode `0600`; if the app finds the permissions any wider it **regenerates** the
token instead of narrowing them: a secret that has been readable by others must be
considered burned.

## When something's wrong

`lampboard selftest` checks, in order: the server opens the port, a signal
crosses HTTP, it gets decoded, the current folder resolves to a workspace, the
Accessibility permission is there, the Automation permission for System Events
is there, the hooks are registered. It says which link
broke instead of leaving you staring at an unlit dot.

`lampboard status` reports how many sessions have a live process, how many
deserve a traffic light and how many resolve to a recognized workspace — the last
number is how many sessions you should see (grouped, there will be fewer rows).

`lampboard sessions` shows the column as the running app sees it. If `status`
counts rows that `sessions` doesn't list, the problem sits between the filesystem
read and the state machine; if both list them but the panel is empty, it's in the
drawing.

`lampboard focus <workspace>` reproduces the click and prints the window titles
read from System Events, with an arrow on the chosen one. If the read comes back
empty you see it at once, instead of inferring it from a click that does nothing.
With `--dry-run` it diagnoses without moving any windows.

If the panel stays empty even though `status` reports the rows you expect, check
the permissions: without Accessibility or Automation the click falls back to
`open -b`, which brings VS Code to the front but doesn't raise the right window.

## After a Claude Code update

```bash
./Scripts/check-contract.sh --live
```

Everything this app knows about Claude Code was worked out by observation: hook
event names and payload shapes, the files the extension leaves on disk, a URI
handler. None of it is promised to stay the same.

The check verifies those assumptions against the installed version —
`Contracts/assumptions.md` names each one and says where the code depends on it.
It **reports, it doesn't repair**: a wrong automatic fix would hide the breakage
instead of naming it.

The static tier is free and takes seconds. The `--live` tier records a real
session and costs a few tokens, and it is the one that matters: an event that
stops firing raises no error — the column simply freezes on a state that is no
longer true, which is the one failure you cannot see.

## Development

```
Sources/
  LampBoardCore/     pure logic — parsing, workspace, state machine
    Models/           states, signals, durations, column composition
    Parsing/          decoding and validation of the hook payloads
    Reducer/          (state, action) -> new state
    Server/           HTTP parser, JSON contract, token
    Setup/            hook script generation and merge into settings.json
    Workspace/        IDE locks, live sessions, window title matching, remote hosts
    Seat/             where a session's process lives: chains, terminals, tty, procStart
    Transcript/       reading what was said: records, the tail, the window, the title
    Chat/             the mailbox files
    Config/           AppConfig — ports, paths, thresholds
  LampBoardApp/      AppKit/SwiftUI shell — panel, server, focus, seats, notifications
  LampBoardTests/    domain suite, instantaneous
  LampBoardE2E/      end-to-end run: launches the real binary
  TestKit/            minimal assertions
```

```bash
./Scripts/test.sh                      # both suites, then the documentation
swift run LampBoardTests              # 3641 domain tests, instantaneous
swift run LampBoardE2E                # 347 end-to-end tests, ~1 minute
swift run LampBoardTests "Subagents"  # filter by suite or case
./Scripts/check-docs.sh                # the figures the docs state are still true
./Scripts/check-contract.sh            # the assumptions about Claude Code still hold
./Scripts/build-app.sh                 # bundle into dist/
./Scripts/release.sh                   # signed disk image into dist/
python3 Scripts/make-icon.py --preview # redraw the icon, with a size check
```

The Command Line Tools without Xcode provide neither XCTest nor the complete
swift-testing, hence `TestKit`: a couple of hundred lines covering what's needed
to verify pure functions. All the logic that decides a traffic light's color lives
in `LampBoardCore` and never touches AppKit, precisely so it stays under test.

### Why there are two suites

`LampBoardTests` verifies pure functions: it is instantaneous and precise, and it
touches neither network nor filesystem.

`LampBoardE2E` launches **the real binary** against a fake home
(`LAMPBOARD_HOME`) and talks to it over HTTP, the way the hooks do. It goes as
far as running the generated `hook.sh` script with the payload on stdin: in
between sit bash, `curl`, the socket, the HTTP parser, the decoder and the
reducer — the complete chain. It touches neither `~/.claude` nor the preferences,
asks for no system permissions, and deletes everything at the end.

It exists for the reason below.

### A lesson paid for dearly

Window title matching didn't work for an entire working session despite ten green
tests. The defect lived outside the function under test: `NSAppleScript` returns
the window list as an **AppleScript list**, and on a list `stringValue` is `nil`.
The code split it on `", "` and always got a single empty element.

The initial check had been done with `osascript` from a terminal, which
**serializes the list into text** — that is, with a tool that behaves differently
from the one the app actually uses. The tests covered the function, the manual
check covered a different transport, and nobody covered the joint between the two.

Two things came out of that: the `focus` command, which prints the titles actually
read, and the end-to-end suite, which verifies the **fact** instead of the
intention. The defect of the socket listening on every interface was found that
way — by looking at `lsof` instead of re-reading the code that configured it.

### Knowing when accessibility can't see anything

If `focus` says "accessibility sees no editor window at all", it doesn't mean the
project isn't open: it means macOS is not letting us read other applications'
windows. The most frequent cause is a **locked screen**, which restricts AX access
to other applications while still letting System Events answer simple questions.
The two cases have different remedies, so the app tells them apart instead of
saying "window not found" to both.

## License

**MIT.** Copyright © 2026 Marco Armellino. The full text is in
[LICENSE](LICENSE), and it is the canonical MIT text, unmodified.

It covers the software and this documentation. It grants no rights in the
project's name or its icon: a fork is free and welcome, and should carry a name
of its own.

There are **two third-party packages**, each vendored rather than fetched, with
its licence beside it and a `VENDORED.md` recording the release, what was taken
and every local change. The licences also travel inside the app.
- [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT), the terminal
  emulator behind the live view, in `Vendor/SwiftTerm` (D129).
- Part of [Clarc](https://github.com/ttnear/Clarc) (Apache 2.0), its message
  views and transcript reader, behind the Hub's transcript, in `Vendor/Clarc`
  (D147). Every line under `Sources/` was written for this project, the test
framework included.

[NOTICE](NOTICE) carries one more statement, and it belongs at the end of a
document like this rather than in the middle of it: lampboard is an
independent project by one person. It is not affiliated with, endorsed by, or
sponsored by Anthropic PBC or any other maker of the tools it watches. "Claude"
and "Claude Code" are trademarks of Anthropic PBC, named here descriptively
because a tool that reads another program's lifecycle events cannot say what it
does without saying which program.
