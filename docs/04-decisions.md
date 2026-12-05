# Decisions

Every entry says **what** was decided, **why**, and **what was discarded**.
The negative decisions — the ones about what *not* to do — are at the bottom and
are worth as much as the others: they are the ones somebody will redo first if
the reason isn't written down.

Format: the decision, the context, the alternatives, and the **signal that would
make it worth revisiting**.

---

## D1 · The state has two independent sources

**Decided.** Hooks for the events, filesystem for existence, realigned every five
seconds.

**Why.** The hooks report what happens, never what disappeared or what was
already there. With only the first source the column fills with dead rows and
starts empty on every launch; with only the second you would know who exists but
not what state they're in.

**Discarded:** reading the transcripts in `~/.claude/projects/` as a source of
*state*. They are read today for the chat window, the preview line and the row
clock (D14, D17, D19), never for the colour: an internal format that changes
must not decide what a light says.

**Signal to revisit:** if Claude Code exposed a reliable close event for every
way of terminating a session — Esc included.

---

## D2 · The displayed state is derived, not stored

**Decided.** `SessionState` keeps `baseStatus` and computes `status` from the
subagent counter.

**Why.** With background agents, `Stop` arrives **while they are working**.
Taking it literally paints green — "there is an answer to read" — onto a session
that is still working: the most expensive lie the column can tell.

Deriving also solves the way back: when the last agent finishes, the green that
was set aside resurfaces on its own, without anyone having to remember it.

**Discarded:** resetting the counter on `Stop`, as the plan said. It was written,
tried, and turned out to be exactly the wrong behavior.

**Cost accepted:** a lost `SubagentStop` leaves the counter hanging and the row
yellow. Mitigated by resetting at the **next prompt**, which is a certain boundary.

**The same rule, later, through a second door.** Background shells do it too: the
turn ends, the recap is written, and `run_in_background` work carries on. `Stop` carries `background_tasks`, and any of them `running` (other than `dream`
and `cloud session`) now keeps the row from going green — it paints `waiting`,
see D22.
That case was examined on day one and dismissed with a coherent argument — that a
turn had ended and an answer existed — which answered the wrong question. Green
asserts *there is something to read* **and** *nothing more is coming*; only the
first was ever true there. See [Traps](07-traps.md).

---

## D3 · The criterion is where it runs, not how it was started

**Decided.** A session deserves a traffic light if its `cwd` sits inside a folder
an editor has open. The entrypoint only serves to **exclude** what isn't
interactive.

**Why.** `claude` launched from the integrated terminal has entrypoint `cli` but
runs in the same window, in the same project, and answers to the same click.
Filtering on an allow-list discarded it — and silently discarded every future
entrypoint too.

**The general point:** an **allow**-list, when it's wrong, hides. A **deny**-list,
when it's wrong, shows one row too many. The second mistake can be seen and
fixed; the first stays silent.

**Signal to revisit:** if enough non-interactive sessions appeared to make noise.
Today `kind == "interactive"` plus a short entrypoint deny-list (`sdk`, `sdk-cli`, `sdk-ts`, `sdk-py`, `print`) covers them — `kind` alone let claude-mem's SDK observer through.

---

## D4 · One row per project, on by default

**Decided.** Sessions from the same project share a single row. The dot shows the
most urgent state; the click opens the most urgent session.

**Why.** Measured: **22 distinct `session_id`s across 12 windows**. One row per
session drew 22 targets for 12 raisable windows, and ten of them led where
another already led.

**The risk, and its mandatory mitigation.** A click marks as seen **only the
sessions that were in the most urgent state** (`sessionIdsToClear`). Without that
limit, opening a project to answer a permission would erase the ready answer of
another session: grouping would become a loss of information instead of a
reduction in noise.

**Discarded:** keeping one row per session while sorting by project, so that
siblings stay adjacent. It reduces the disorder but not the number of redundant
targets.

---

## D5 · The deep link to the tab is off by default

**Decided.** The click raises the window. Opening the Claude tab as well is
optional, and starts off.

**Why.** Two consequences, which only surfaced once raising started working
properly:

1. VS Code asks for permission on **every** invocation. A click that asks for
   confirmation is no longer a click.
2. The extension reuses the tab only if it already has a panel for that
   `sessionId`; otherwise it **creates a new one**. That always happens for
   integrated-terminal sessions, which have no Claude panel at all — so even
   with the switch on, the link is sent only for sessions whose entrypoint is
   `claude-vscode` (`DeepLinkPolicy`); a `cli` session gets the window and
   nothing more.

The click keeps its promise anyway, because taking you to the right window is
done by accessibility, not by the link.

**Why it stays in the code:** for anyone working with one session per window and
Claude panels always open, it works well. The switch is also the escape hatch if
a future version of the extension breaks the contract.

---

## D6 · It raises by title, not by index

**Decided.** Recognition picks the title in Swift; AppleScript receives the
**name** to look for.

**Why.** Reading the titles and raising are two distinct Apple Events, and the
list is in depth order: between the two, the order changes on its own as soon as
the focus moves. The index computed against the first list ends up pointing at
another window — typically the last one used. Symptom: "sometimes it raises the
wrong one".

**Discarded:** moving the recognition inside AppleScript to do everything in one
call. It would make the most bug-prone part of the project unverifiable without
opening windows.

**Cost accepted:** the title can change between the two calls. In that case the
script fails with `-1728` and falls back, instead of raising the wrong window.

---

## D7 · `POST /signal` without a token, `GET /sessions` with one

**Decided.** Asymmetric on purpose.

**Why.** The read endpoint exposes the names and paths of the open projects,
which on a development machine are information. The one that *receives* the
signals, by contrast, cannot afford to fail: the hook script runs as the user and
could read the token, but a hook that fails authentication would block a Claude
Code turn for the sake of a decorative widget.

**What the token really protects against.** Other users on the machine, and
anyone arriving from the network. **Not** a process running as your own user:
that one can open the `0600` file, and no on-disk secret can prevent it.

Presenting it as a defense against the code running inside the sessions would be
a false reassurance — worse than no defense, because people stop thinking about it.

**Revisited, 20 September 2026.** The premise above was never measured, and when
it was it did not hold. Three turns against a dead port took 7.2, 7.4 and 8.4
seconds against a baseline of 7.2, 8.5 and 7.9, and `UserPromptSubmit`, `PostToolUse`
and `Stop` failed without a word reaching the screen. The one event that does report
a failed hook is `SessionEnd`, and it stays on the script, which swallows the answer
and exits 0 — so a `401` costs the turn nothing and tells nobody. The route now
**refuses a token that is present and wrong**, and still accepts one that is
absent. What stays asymmetric is *when*, not whether: hooks written by 0.4.0 carry
no token, and refusing them the day the rule landed would have turned every row
dark on every machine that had not reinstalled. D48 is what makes requiring it a
decision the app carries out rather than a hope about other people's habits. What
the token does not protect against is unchanged: a process running as your user
can read the file.

---

## D8 · The features that ask for permissions start off

**Decided.** Notifications and the presence file are off by default. Neither asks
for an authorization until you turn it on.

**Why.** A system dialog that appears unasked gets a "no", and that "no" is
forever. Asking at the moment the user flips the switch is the only moment when
the answer is informed.

For the presence file there is a further reason: it **inverts a built-in
behavior** of Claude Code. If the detection gets it wrong, the result is not one
notification too many but a notification **lost** — and lost notifications go
unnoticed.

---

## D9 · Only `awaiting` is notified, never `ready`

**Decided.** Only the state that **blocks**.

**Why.** A ready answer can wait until you look at it; a permission cannot —
until you answer, that work is stopped. With a dozen sessions, notifying on green
as well would produce tens of alerts a day, and a channel that alerts too often
gets switched off within two days. At that point the real blocks would stop
arriving too.

**A detail that matters:** what gets notified is a **transition**, not a state.
With the feature off the notifier keeps taking note of what is already blocked,
so flipping the switch with ten stalled sessions doesn't fire ten alerts at once.

**The gate holds only explicit silences.** There used to be a presence condition
as well — no alert if the panel is visible and you touched the Mac recently — and
it was removed in the face of the evidence: the panel is floating, so it is
always on screen, and if you're at the Mac you're active. What remains are three
checks the user chooses and can see: the memory that avoids duplicates, the
per-project silence, and the timed one.

**Revisited, 4 October 2026.** A turn that **fails** is notified too: red, like
amber, is a session nothing will move but you, and *Getting started* had been
promising it while the code did not. Finished turns stay out unless asked for, with
*Also notify when a turn finishes*, off by default — the reason above still holds
for everybody who has not asked. Both are announced on the transition only, so a
column already red at launch is not a burst.

---

## D10 · Failures get stated

**Decided.** Every operation that can fail silently declares it: a raise that
only half worked leaves a note in the menu, the signing script verifies before
declaring success, `LaunchAtLogin` refuses to register instead of registering an
identity that will change on the next build.

**Why.** This project lost more time to **fake successes** than to errors. An
alert shown after a success, a script that said "✓ created" after a failed
import, an `activate()` returning `true` without activating anything: every time
the symptom appeared days later, far from the cause.

**Concrete form:** `FocusResult` is a three-case enum rather than an `Error?`,
because `raised`, `activatedOnly` and `failed` deserve different reactions —
silence, a note, an alert.

---

## D11 · A test framework of our own

**Decided.** `TestKit`, 227 lines.

**Why.** The Command Line Tools without Xcode provide neither XCTest nor the
complete swift-testing. This is not a preference: the alternative was having no
tests.

**Consequence:** the tests are executables (`swift run LampBoardTests`), not a
test target. That's fine: it makes running them anywhere trivial, even inside
another process.

---

## D12 · Two suites, not one

**Decided.** `LampBoardTests` for the domain, `LampBoardE2E` for the chain.

**Why.** In this project the worst defects have never been inside a function:
they were in the **seams**. Title matching stayed broken for a whole day with ten
green tests; the socket was listening on every interface while the code looked
like it said the opposite.

The E2E suite launches the production binary against a fake home and talks to it
over HTTP, going as far as running `hook.sh` with the payload on stdin. It
verifies the **fact**, not the intention: the socket defect was found by looking
at `lsof`, not by re-reading the code that configured it.

**Cost accepted:** a minute against instantaneous. That is why they are separate.

---

## D13 · A keyboard slot is a pin, not a row number

**Superseded by [D23](#d23--the-column-does-not-reorder-itself).** The premise —
that the column reorders by urgency and so a row number cannot be an address —
no longer holds: the column keeps the user's order, and a slot is now simply a
position in it. Kept as written, for what it teaches about addresses.

**Decided.** Pinning a project binds it to the next free slot, 1 to 9.
`lampboard open 3` raises whatever holds slot 3. Pinned rows sit at the top of
the column **in slot order**.

**Why not just number the rows.** The column reorders by urgency continuously —
that is its whole job. A key bound to "the third row" would point at a different
project every few minutes, and a shortcut that acts on the wrong session is worse
than no shortcut: you press it without looking, which is the only reason to have
it. An address that moves is not an address.

So the order cannot come from anything the app observes. It has to come from the
user, and pinning was already exactly that — a short, deliberate list of projects
that matter. One concept now does two jobs that were always the same job: keep it
on top, and give it a key.

**What it cost.** Pinned rows no longer sort by urgency among themselves. A pinned
project that starts waiting stays where it is — it lights up, and it is still
above everything unpinned, but it does not jump to the front of its own group.
That is the price of the address being stable, and it is pinned down by a test so
nobody removes it as a bug.

**Discarded:** a second concept, "slots", separate from pinning. It would have
avoided touching existing behavior at the cost of two near-identical lists in the
menu, and this project's rule is that a feature which doesn't answer the question
doesn't get in.

**Discarded:** leaving a hole when a middle slot is unpinned, so the ones below
keep their keys. It is the more faithful analogue of physical keys, but it needs
an array with gaps in `UserDefaults` for a rare case. Unpinning compacts instead,
and "Move up / Move down" exists for anyone who wants to rearrange without
unbinding.

**Where the idea came from.** The Codex Micro's six Agent Keys, each bound to a
thread. The hardware makes the stability obvious — a key is a physical place. In
software it is the part you have to build on purpose.

---

## D14 · Two surfaces: a column you glance at, a window you sit down in

**Decided.** The panel is unchanged — a column of traffic lights that never takes
focus. The **extended window** is separate and opens on request: conversations on
the left, the selected one on the right. Close it and you are back to the lights.

Three ways in: the panel menu, ⌘+click on a row (which lands on that
conversation), and `lampboard chat <n>`.

**Why the panel could not simply grow.** It is a non-activating `FloatingPanel`,
and that is the whole reason it works: it sits beside the editor you are typing in
and must never steal focus. The extended view needs the opposite — you scroll it,
you select out of it, you type into it, you want it in ⌘-tab. One window cannot be
both, and the choice is not close.

**Discarded: one window per conversation, the ICQ shape.** It was argued for at
length — a roster of *states* rather than a list of messages, which is
structurally what this column is — and it was built, and it lost to half a day of
use. Switching project meant hunting for a window; with a dozen open, the desk
becomes the thing you manage. A list you click down is faster than a window you
look for. The argument was good and the use was better.

What survived that reversal is everything that was not about window management:
the transcript reader, the decoder, the mailbox, their tests. Only the pixels
moved.

**The cost, and the number that bounds it.** Every conversation you visit stays
parsed in memory so returning is instant, but **only the selected one polls its
file and only the selected one arms a message listener**. The running cost of the
window is one file poll and at most one waiting process, whatever the length of
the list.

**Discarded: embedding the real VS Code panel.** macOS does not let one
application host another's window; the ways round it are private SkyLight APIs and
a weakened SIP. What *is* reachable — positioning detached VS Code windows behind
our sidebar and raising the one you want — turns lampboard into a window
manager, and window managers die on Spaces, full screen and multiple displays.
Left as an experiment, not a plan. Note in passing that VS Code already ships the
useful half: **Claude Code: Open in New Window** detaches the chat into a bare
window of its own.

---

## D15 · Writing into a running session, through the front door nobody documented

**Decided.** The extended window has a composer. A message written there is left
in a mailbox on disk, and a **second `Stop` hook** marked `asyncRewake` carries it
into the session at the end of its next turn.

The mechanism in one line: Claude Code spawns that hook **detached**, so it
outlives the turn; whatever it prints on stdout becomes a message and **exit code
2 sends it**. Both halves of "send" are one act.

**Why this and not the obvious routes.** Eight ingress surfaces were investigated
and six are closed for good — recorded under
[N7](#n7--acting-on-a-running-session--the-codex-micro-command-keys) and in
`Contracts/assumptions.md`. The deep link refuses a prompt to an open panel;
the IDE WebSocket exposes twelve editor tools and no way into the chat; a
companion extension cannot reach another extension's webview, by platform
invariant; `--resume` from a second process **forks the transcript into a tree
with no warning**, and a completed turn was lost that way in testing.

**Why files and not a socket or a pipe.** The reader is not ours: Claude Code
spawns it, at a moment we do not choose, and it has to find the message already
there. Opening a named pipe for writing blocks until a reader exists — so typing
while Claude worked would hang the panel, which is exactly when you most want to
type. A file is late-binding by nature, and "queue it while busy" falls out for
free.

**Three things that are true and unpleasant, and are surfaced rather than hidden:**

- **`asyncRewake` is `@internal`.** It can be renamed without deprecation, and
  when it is, delivery stops **in silence** — no error, no log, the message simply
  never arrives. The contract check greps the shipped binary for the names on
  every run. That check is the warning, and it is not optional.
- **A dormant session hears nothing.** A listener can only be born at the end of a
  turn, so opening a conversation that is doing nothing arms nothing. The window says so — *"this conversation is asleep — a message will wait for it,
not vanish"* — instead of showing a spinner for something that will never
happen. It resolves itself the moment anything happens
  in that session.
- **The mailbox has no authentication, so the whole feature is off by default.**
  Dropping a file in it starts a turn that speaks in the user's voice with their
  tools. Permissions are `0700`/`0600`, like the access token, which stops another
  account on the machine — and stops nothing running as the user. There is no fix
  available: the reader is a shell script Claude Code spawns and it cannot know who
  wrote the file.

  So the switch decides, and it starts **off**. While it is off the listener is not
  registered at all: no hook, no mailbox, nothing on the machine that can start a
  turn in your name. Turning it on shows a dialog that states the trade in those
  words. The window reads everything either way.

  This follows [D8](#d8--the-features-that-ask-for-permissions-start-off), and for
  a sharper reason than the features it joins: those default off to avoid being a
  nuisance, this one defaults off because it is a capability.

  **The precise shape of that limit**, which took reading tmux to state properly:
  it is not that authentication was left out of the mailbox, it is that **a file
  has no author and a socket does**. tmux carries the same threat model — a socket
  in a directory anyone on the machine can try — and answers it with `getpeereid()`
  on the connection, a uid and gid attested by the kernel rather than claimed by
  the caller, with an ACL layer on top. A file dropped in a directory carries no
  equivalent. So per-writer authorization here is not a feature that is missing; it
  is a consequence of choosing a drop directory as the channel, and it could only
  ever be reopened by changing the channel — which the paragraph above explains we
  cannot do, because the reader is not ours to design.

  What *is* borrowed from tmux, and now implemented, is the smaller half: before
  writing through that path, `lstat` it and refuse anything that is not a real
  directory belonging to this user. Creating narrowly and being narrow are not the
  same thing — `createDirectory` succeeds against a symlink already in place, and
  the `chmod` that follows lands on the link's target. tmux refuses to start at all
  in that situation.

**What it looks like on the way back.** A delivered message returns wearing a
`task-notification` origin, the same envelope a background agent gets. The window
recognizes its own by the preamble it puts on outbound messages and draws it as
the user's own bubble; the VS Code panel cannot, and will show it as a system
turn. That difference is not fixable and is not worth hiding.

**Verified by reproduction**, three times, twice through the shipped scripts: an
idle session, a message written by an unrelated process, and a full agentic turn —
reasoning, tool call, answer — one second later.

---

## D16 · Markdown is parsed in Core and drawn in the shell

**Decided.** Answers are split into blocks by `MarkdownParser` and drawn by
`MarkdownView`. Headings, paragraphs, lists, fenced code, quotes, rules and pipe
tables; inline markup goes to `AttributedString`, which the platform already
provides.

**Why not a library.** The project has no dependencies, and a rendering package
brings a build story, a version to track and a surface to follow, in exchange for
constructs Claude does not write.

**Why the split.** Parsing is a decision and belongs where it can be tested
against awkward input without drawing anything; the seams between constructs are
where such parsers fail, and there is a test that feeds it one answer containing
every construct at once and asserts the order.

**Two rules that came from the content, not from taste:**

- **Code blocks and tables scroll sideways rather than wrap.** A wrapped command
  line cannot be copied and pasted, and copying things out of this window is most
  of why it stays open.
- **The user's own messages are not rendered as markdown.** They typed plain text;
  turning their asterisks into emphasis would put stress in their mouth they did
  not write, and would eat the characters.

**Anything unrecognized becomes a paragraph** — its own source text, readable —
rather than disappearing. That is the safe direction to be wrong in.

---

## D17 · The conversation list shows what was actually said

**Decided.** The line under each name is the last thing spoken, read from the
transcript.

**Why not `last_assistant_message`**, which the hooks hand over for free: it is
wrong twice. It is only ever Claude's side, so a project you have just written to
shows the previous answer — and on an interrupted turn it holds the **error text**
rather than anything anybody said.

**How the cost is kept.** Only the last 32 KB of each file is read; when that
slice holds nothing but tool calls — which is what the tail of a working session
looks like — it widens twice and then leaves the row blank rather than reading the
whole file; and results are cached on the file's size, which only grows. Drawing
the list costs one `stat` per row when nothing has moved.

---

## D18 · Dictation is ours, on the device, and it does not press send

**Decided.** A microphone button in the composer, using `SpeechTranscriber` — the
macOS 26 speech API. Everything on the device: no audio leaves the Mac and the
language model is a local asset. Press to start, press to stop, and what was heard
**goes into the box**, not into the session.

**Why not just the system's dictation**, which needs no code and no microphone
permission from us because the system captures and inserts the text. It is the
right answer for anybody it works for, and the README says so. It is driven by a
system shortcut rather than a control, it is off by default on a fresh Mac, and it
cannot do the one thing that makes dictation worth having in a chat: stop talking
and have the words be there.

**Why it does not send.** Dictation mishears. A wrong sentence you can still edit
is a different object from one already delivered, and delivery here starts a turn
that spends tokens and runs tools.

**Why the language is chosen strictly.** The recognizer transcribes everything as
the locale it is given, so handing it English for an Italian speaker does not
degrade politely — it produces fluent nonsense that nothing downstream can detect.
The rule is exact language and region, then the same language elsewhere, then
**nothing**: a refusal the interface can explain beats a confident lie. There is a
test named for it.

**What it costs.** Two permissions, and the feature exists only on macOS 26 —
below that the button is not drawn at all, because a control that cannot work
invites a click and answers with silence.

**Discarded:** shipping without the pulsing indicator. It is the only proof the
microphone is open; a dictation that silently failed to start looks exactly like
one listening patiently. That was not hypothetical — the first version had a
defect where the microphone opened and the state never went up, and without the
pulse there was nothing on screen to say which of the two had happened.

---

## D19 · The panel reports what it knows, and does not deduce what it doesn't

**Decided.** A session adopted from the filesystem, about which no hook has yet
spoken, is `idle`. Not because it is at rest — we have no idea — but because that
is what "no information" looks like in this vocabulary. The first hook replaces it.

**Why this is a decision and not a default.** It was briefly replaced by an
inference: *the transcript moved in the last forty-five seconds, therefore a turn
is in flight*. It reads as reasonable and it is wrong on exactly the day it
matters. A transcript is appended for many things that are not a turn, **resuming
a session among them** — so after a reboot, twelve sessions resume at once, twelve
files move at once, and every light turns yellow. A column that is uniformly wrong
is worse than one that is uniformly cautious: the panel exists to make one session
stand out.

**The general rule this belongs to**, which the project had already and which the
episode cost a day to relearn: **a state is measured or it is absent.** Deriving
it from a proxy — a file's age, a directory's contents, a count — produces a value
that is right in the calm case and confidently wrong in the busy one, and the busy
one is when somebody is looking.

The corollary is what to do with the proxy. The transcript's timestamp is real
evidence of *when*, and it is used for the clock on the row. It is not evidence of
*what*, and it is kept away from the color. Same measurement, two questions, one
answer each.

**Signal to revisit:** a source that says what a session is doing rather than when
it last did something. The last record of a transcript is a candidate — a
`tool_use` means a turn is in flight, an `end_turn` means it is not — and that
would be measurement rather than inference. It is not built, and it is worth an
hour with tests rather than ten minutes without.

---

## D20 · The traffic light does not answer questions

**Decided.** lampboard registers only hooks that **observe**. The four that
**decide** — `PermissionRequest`, `PermissionDenied`, `Elicitation`,
`ElicitationResult` — stay unregistered, and this is a standing rule rather than
a to-do item.

**What makes them different.** Every hook this app registers today is a spectator:
Claude Code sends the event, the script forwards it, the turn continues whatever
happens. The script cannot alter the session, because there is no channel through
which it could. The decision hooks have one. Their output schema, read in the
binary, carries a verdict:

```
hook_event_name: "PermissionRequest",
decision: { behavior: "allow", … } | { behavior: "deny", message?, interrupt? }
```

Registering one puts the script between *"Claude wants to run `rm -rf build/`"*
and *"the user decides"*. It would print nothing, as it does today, and the
question would reach the user unchanged. But the **cost of a defect** changes
class: today the worst a broken hook does is leave a light behind; there, stray
output that parses as a verdict approves a tool call the user never saw.

**What we would gain, stated fairly**, because the trade is real and not
one-sided. `PermissionRequest` carries `tool_name` and `tool_input`, so the row
could say *"waiting: Bash — rm -rf build/"* instead of an unexplained amber. And
it would replace an inference: today `awaiting` is derived from `Notification`
plus a `notification_type` subtype that nobody documents and that also carries
`idle_prompt` — the field that once had this app inventing answers that never
arrived. A dedicated event is strictly better evidence.

**Why the answer is still no.** The gain is precision on a state that already
works. The cost is that a monitor becomes a participant. This project keeps its
capabilities off by default and its one writing feature behind an explicit switch
([D15](#d15--writing-into-a-running-session-through-the-front-door-nobody-documented));
sitting in the permission path by default would contradict that on the app's most
sensitive surface.

**And the evidence is not there anyway.** The schema is measured. The *firing* is
not: a non-interactive `claude -p` never reaches an approval prompt — three probe
sessions, including one forced with `--permission-mode manual`, ran the tool and
produced no `PermissionRequest`. Which is exactly the standard of proof that had
just collapsed under `TaskCreated`, one hour earlier, in
[docs/07-traps.md](07-traps.md).

**Signal to revisit:** a measured, interactive recording showing that a hook
returning empty output leaves the approval flow untouched — **and** a decision
that the amber row is worth naming the tool. The first is a fact; the second is a
posture, and it is the user's to take, not the code's.

---

## D21 · Other machines are read, not heard

**Superseded in part by [D24](#d24--other-machines-are-heard-through-a-tunnel-we-open).**
Reading stayed — it is how a remote row is confirmed alive — but it stopped being
how a row is *born*: a row nobody can click and that never changes colour turned
out to be noise, and the tunnel D24 opens is not the network exposure this entry
refused. Kept as written for the reasoning about `/signal`, which still holds.

**Decided.** Sessions on another machine appear in the column because lampboard
**asks that machine over ssh**, on a slow timer. The alternative — installing the
hook there and letting it post here — stays closed.

**What made the choice.** `POST /signal` carries no token. `GET /sessions` does,
`/signal` never did, and on loopback that was a defensible asymmetry: anything
already running as the user can move the column, and a token would not change
that. It stops being defensible the moment the endpoint is on a network. Opening
it on the tailnet would put **unauthenticated state injection** on every device
that can reach the Mac, to save twenty seconds of latency on a machine nobody is
looking at.

Reading needs nothing open, no token to distribute, and no new listening surface.
It also matches what the distributed-brain plan already says out loud —
local-first with aggregation, no single point of failure — and it fails in the
right direction: a node that is asleep costs one poll that returns nothing.

**What the node does, and why there.** Two of the three facts a row needs are only
true where the processes are: whether the pid is alive, and when the transcript
last changed. So the probe runs *there* — piped to `python3` over the connection,
nothing installed, nothing left behind — and returns one JSON array. Deciding
here from shipped files would answer both questions about the wrong machine.

**Three things this makes different, on purpose:**

- **A remote workspace is the session's own folder.** Locally a row exists only if
  an editor window claims the `cwd`, because the panel is about windows you can
  click. That criterion is meaningless for a tmux pane on a headless node, and
  applying it there is exactly what kept those rows invisible: no lock on this
  machine claims `/home/…`, so every one was dropped.
- **`nil` and `[]` are different answers.** The reader returns an optional: `[]`
  means *asked, nothing running*, `nil` means *no answer*. Collapsing them would
  let a dropped VPN erase live rows — the same mistake as reading a timestamp and
  calling it a heartbeat. A host that does not answer keeps its previous rows.
- **A click on a remote row raises nothing.** There is no window here. It says
  where the session is instead of opening a modal that says "cannot open".

**What it does not do.** The chat window cannot open a remote conversation: the
transcript is on the other machine. Reading it over ssh on every poll is a
different feature with a different cost, and it is not in this one.

**Cost.** One ssh handshake per host every twenty seconds, against five seconds
for the local pass. `BatchMode=yes` so a host wanting a password fails in a second
instead of waiting for a prompt nobody will see, and a hard kill at twice the
timeout so a half-open connection to a sleeping node cannot hold the poll.

**Off unless asked.** Hosts came from `~/.lampboard/remotes`, one per line — since D24 they are set in the Settings window or with `lampboard remote add`, and that file is only imported once on upgrade.
Absent or empty means off, which is the default: reading another machine is an
outbound connection this app would otherwise never make. Names are checked against
an allow-list before reaching ssh — a name starting with a dash would be read as
*options*.

**Signal to revisit:** a token on `/signal`. With one, the push route becomes
defensible and the latency goes away; without one, this decision stands.

---

## D22 · A sixth state, for a session that has stopped but is not done

**Decided.** `waiting`, soft blue: the turn is over, and something Claude started
— a background shell, a monitor on a CI run, a subagent — is still running and
will wake the session. It sits between `working` and `idle`, does not blink, has
nothing to clear on click, and resists a trailing tool event the way green does.

**Why five were not enough.** The rule "work in flight at `Stop` keeps the row
working" fixed a real lie — green over a session with a shell still running — by
telling a smaller one. Yellow means *Claude is thinking*. After a `Stop` with two
monitors on a CI run and a shell serving the tests, Claude is not thinking: it has
handed control back and is **waiting for an event**. A CI run takes an hour; the
row said "working" for an hour; and the person looking at it, rightly, asked what
on earth it was working on. Measured on the log that answered:

```
Stop  working -> working  inFlight=3[monitor,monitor,shell]
```

**It is not an inference.** The state is exactly what the payload declares:
Claude Code documents `background_tasks` as the way to tell *"session is done"*
from *"session is paused waiting for background work to wake it"*. The first is
green, the second is blue. Nothing is guessed from timestamps or silence.

**What the row says.** `waitingOn` keeps the types, so the tooltip reads
`waiting on monitor ×2, shell`. A blue row that stays blue for a day is now a
row that names the shell holding it — which is what makes the remaining honest
question, "is that shell a dev server nobody will ever stop?", askable.

**Subagents follow the same grammar.** A subagent alive after the parent's `Stop`
used to paint yellow over any state; it now paints blue, for the same reason.
And a subagent *starting* while a question is pending proves that question was
answered, so an `awaiting` row becomes `working` (D20's sibling rule) — from any
other state a starting subagent repaints nothing, because one launched at the
end of a turn arrives after the parent's `Stop`.

**The way back is the same as before.** The work finishes, Claude Code starts a
turn to report it, `UserPromptSubmit` paints yellow and empties `waitingOn`, and
that turn's `Stop` is green if nothing else is in flight.

**Alternatives.** Keeping it yellow with a tooltip — but the colour is what you
see from across the room, and it was the colour that lied. Going straight to
green — the lie D17's ancestor fixed. A blinking blue — blinking is spent on the
one state that blocks you, and this one does not.

---

## D23 · The column does not reorder itself

**Decided.** Rows keep the place the user gave them. A project seen for the first
time is appended at the bottom; from then on it moves only when dragged by its
handle (≡, on the right of the row) or nudged from the menu. A change of state
lights a row up **where it is**. Slots are positions: the first nine rows are
keys 1 to 9. This supersedes D13, which no longer has a problem to solve.

**Why.** Reported by use, and true on reflection: a column that re-sorts itself
has to be re-read every time it changes. A green rising to the top pushes every
other row down by one; a red sinking pulls them all up; and the eye, which had
learned that the third row is *that* project, finds something else there. The
urgency sort was built to answer "which one needs me" — but the colour already
answers that, and answers it without moving anything. Sorting moved rows to say
what the colour was saying already.

The second cost is what made it a defect rather than a taste. A row that moves
under the pointer is how the wrong session gets opened (07-traps, *The click that
only knocked*): the first click cleared a green, the column re-sorted, the second
click landed on whatever had moved in. A fixed order removes the mechanism, not
just the symptom.

**What it cost.** A row asking for attention at the bottom of a twelve-row column
is a dot at the bottom, not at the top. The notification and the blinking amber
still cover the case where you are not looking, and "only what's waiting"
collapses the column to the rows that need you — in your order. Pinning is gone
as a concept: every row is where you put it, so "pin to top" is a drag. The
`pinned` field left the `/sessions` contract; nothing outside read it and it had
no meaning left.

**Discarded:** freezing the order only while the pointer is over the panel. It
prevents the mis-click and keeps the urgency sort — but the column still shuffles
the moment you look away, which is the part that was reported as confusing.

**Discarded:** urgency *within* the user's order, e.g. a green rising among its
neighbours only. Half a fixed order is no order: the eye cannot learn a rule
with an exception in it.

**Where the order lives.** `preferences.rowOrder`, one list for three readers —
the panel, the extended window and `/sessions`. `StateStore` gives a newcomer its
place *before* publishing the state, so headless mode and the CLI agree with the
panel; the panel rebuilds its view when the options it was built with change. The
list may name projects with no live session: their slot is empty, and `open n`
says so rather than opening the neighbour — unchanged from D13, and still the
worst thing a blind key could do. Whoever upgrades finds their pinned projects at
the top, in slot order, and everything else below as it is seen.

---

## D24 · Other machines are heard through a tunnel we open

**Decided.** A remote machine's Claude Code hooks reach this Mac through a reverse
ssh tunnel lampboard opens and keeps open: `ssh -N -R
127.0.0.1:<port>:127.0.0.1:9877 host`, where `<port>` is **derived from the
user's uid over there** (`30000 + uid % 20000`). On the node, that loopback port
*is* this app, so the hook script installed there — by lampboard, over ssh, with
the same merge the local installer uses — posts to it and adds one header,
`X-LampBoard-Host`, naming the machine; the header is believed only for a host this
app was told about. After every connect the node is asked, from `/proc/net/tcp`,
**where the port is actually bound**: anything but loopback closes the tunnel
and says so. A remote row is **born when the session speaks** and **dies when
the node's probe no longer lists its pid** (or on `SessionEnd`). Clicking it
raises the Remote-SSH window of its folder, if one is open here. Hosts are
configured in the Settings window (or `lampboard remote add`), not in a file.

**What was wrong with D21, measured.** Reading alone produced rows that never
changed colour — no hook ever reached this machine — and that a click could not
open; and it listed every live `claude` on the node, including one left in a
detached tmux for two days that nobody had opened from here. *"Always red, the
click goes nowhere, the sessions look random"* is the accurate description of a
row that carries no state, no target and no consent. The session the user actually
drives lives in a **Remote-SSH** window on this Mac, titled `… — folder [SSH:
host]`: there was a window to raise all along.

**Why a tunnel and not a token.** D7's argument stands: `/signal` has no token,
and putting it on a network interface would be unauthenticated state injection
from every device on the VPN. The tunnel does not do that: its far end is bound
to the node's loopback — *verified*, not assumed — so the only thing that can
post through it is a process running on the node, the same trust the local
loopback already extends to every process on this Mac. A token would have to be
distributed and rotated on every node; the tunnel needs only what already exists,
the ssh key.

**What the review found wrong with `-R 127.0.0.1:9877`, and what became of it.**
The adversarial review before shipping found three things wrong with a plain
port, none visible from the Mac. The bind address is a *request*: under
`GatewayPorts yes` OpenSSH binds the wildcard address instead and tells the
client only in a debug message — the exact exposure this decision claims not to
have, with the app showing "connected". A fixed port is every account's: another
user on the node could post into this column, and the hook script would hand
`last_assistant_message` to whoever held the port while the tunnel was down. And
a connection that dies — sleep, VPN — can leave the server holding the port, so
the reconnect fails against its own ghost until the backoff gives up. The
review's answer was a Unix socket in the user's home, which has none of these.
It was built and **failed on measurement**: the machine at hand runs **Tailscale
SSH**, not OpenSSH; its daemon does the forwarding as root and created the socket
`root:root 0600`, which the user's `curl` cannot open. What shipped keeps the
port and answers each problem where it lives: the port is the user's own
(uid-derived), so accounts never share one; the node reports the bound addresses
after every connect and the tunnel closes itself on anything but loopback; and a
port already bound is seen *before* the connect and waited out, one log line,
not a failure loop. The same review found the probe blocking the main actor and a
newborn remote row erased by the next local pass; both are fixed below.

**Why born by hooks, not by the probe.** The obvious presence rule — "the cwd is
inside a folder some editor window has open on the node", i.e. the local rule
applied there — was tried on paper against the node and failed: the one ide lock
there is `/home/<user>`, and every session on the machine is under it. A row that
exists because the session did something is a row about something you did; the
probe still answers the one question it is good at, *is this pid still alive*,
now with a guard against reuse (`procStart` against `/proc/<pid>/stat`). A host
that has never answered keeps its rows — silence is not death — and a host
removed from the settings takes its rows with it.

**What it cost.** A remote session that has said nothing since the panel started
is invisible until it does. The tunnel is a long-lived ssh process per host,
restarted with backoff when the node sleeps or the VPN drops, and every route of
this server — `/sessions` and the token-gated ones included — is reachable from
the node's loopback, by any account on it while the tunnel is up; the token is
now doing the network-facing work it was sized for, and the residual risk — on a
machine with several accounts, a squatter on the user's port while the tunnel is
down would receive hook payloads — is stated here rather than engineered away.
Installing the hooks means lampboard writes
`~/.claude/settings.json` on another machine — with a dated backup that keeps the
file's mode, atomically, through Python fed on stdin so no shell ever sees the
data, and **only if the file is still the one that was read** (sha256): Claude
Code over there writes it too. No tab deep link for a remote row: the link goes
to the local extension host. The probe runs off the main actor — an unreachable
host is the common case now, and it must never freeze the panel — and a row is
protected from its verdict until the probe has looked *after* the row's last
sign of life. Every ssh this app starts carries `-a -x ForwardAgent=no
PermitLocalCommand=no`, whatever `~/.ssh/config` says for that host.

**Discarded:** reading Claude Code's own `status` from the session files. It is
there — for `cli` sessions, since 2.1.243 — but not for the VS Code extension's
sessions, and only `idle` was ever observed. Half a source is a guess with a
timestamp.

**Discarded:** a token on `/signal` and the port on the tailnet. Right in
principle, and a second secret to manage on every node for what one existing key
already does.

**Deferred, and why.** Attributing a signal by the listener it arrived on — one
local port and one `SignalServer` per host — instead of by a header the node
writes. It is the cleaner design (renaming a host, two Macs naming one node
differently, a header-less post all resolve by construction) and the review asked
for it. What is shipped instead: the header is only believed for a configured host, and
the far end is a loopback port owned by that user's uid on that machine — so an
unrelated device cannot write it, though another account on the node can while
the tunnel is up. That closes the forgery that mattered; the rest is a rename that
today needs the hooks reinstalled, which `remote add` says out loud.

**Signal to revisit:** a node that is not reachable over ssh but can reach the Mac
— the tunnel then has to be opened from the other side, and that is a different
feature.

---

# Negative decisions

What was decided **against**. If somebody picks these up again, they have to
answer first the reason they were excluded.

## N1 · Allowing or denying a permission from the row

The `PermissionRequest` hook exists in binary 2.1.220 and can decide the outcome.

**Why not.** The hook **blocks the turn** until it answers. If lampboard isn't
running or has crashed, **every permission request hangs** — a decorative widget
would become a breaking point for the real work.

And a widget that grants permissions to Claude Code is an attack surface on a
local endpoint.

**What it would take:** authentication on every route, and a safe default
behavior if the panel doesn't answer within a short time.

## N2 · A summary when you come back

A single notification on your return, instead of one per event.

**Why not.** When you come back you look at the panel anyway, and the column
already says everything. To be done **only if** the per-event notifications prove
noisy — and today they are off, so that evidence doesn't exist yet.

## N3 · JetBrains and the other IDEs

**Why not.** `WindowTitleMatcher` is tuned to VS Code's format
(`file — folder — profile`); JetBrains uses `project – file`, which is a
different grammar. Adding an editor that can't be tested doesn't widen coverage:
it creates a row you can see and a click that doesn't work, which is **worse than
no row** because it teaches you not to trust it.

Cursor is included because it is a VS Code fork — same lock format, same title
format — and only three names differ, read from the `Info.plist` rather than
guessed.

## N4 · The extension's MCP server

The extension exposes an MCP server over WebSocket with twelve tools for
manipulating the editor.

**Why not.** It would give far more control than a traffic light needs, and it
would tie the project to an internal interface much wider than a URI handler.

## N5 · `windowId` in the deep links

**Why not.** Routing between windows turned out to be non-deterministic: the link
lands where the focus is, not where the parameter says.

## N6 · A global shortcut inside the app

**Implemented, tested, and removed.**

`RegisterEventHotKey` is the only route without extra permissions for an
*accessory* app. On macOS 26 it **registers and never delivers**: verified with
two independent binaries, same recipe, live panel, zero events.

The alternative that does work requires **Input Monitoring** — permission to read
every key pressed. For a traffic light that is out of proportion.

**But the reason it was removed rather than left switched off is a different
one:** `register()` returns success, the switch stays on, and nothing happens.
The app **cannot notice** that it doesn't work, so it cannot say so. It is the
"fake success" category — the same as `activate()` returning `true` without
activating, and the script that said "✓ created" after a failed import. A switch
that can lie is worse than a switch that isn't there.

**In its place**: `lampboard next` exists and works, and binding a combination
to that command is what the macOS Shortcuts app is for. It isn't a fallback — it
is better on three counts: the user picks the combination, the interface says
whether it is already taken, and when it doesn't work you can see it.

**Signal to revisit:** a system API letting an accessory app register *one*
combination with verifiable delivery.

---

## N7 · Acting on a running session — the Codex Micro command keys

OpenAI's Codex Micro (July 2026) puts *command keys* on a macropad: accept, reject,
push-to-talk, branch, new chat — all acting on the agent thread that is currently
running. The question was whether lampboard could do the software equivalent.

**Why not.** Every one of those reduces to the same primitive: *send text to that
specific session*. The channel looked available — the extension's `/open` URI
handler reads a `prompt` parameter next to `session`. It isn't. The extension
applies the prompt **only when it creates a new panel**, and refuses otherwise
with a message written for the user:

> `"Session is already open. Your prompt was not applied — enter it manually."`

The one case where sending text would be useful — a session that is open and
waiting for you — is exactly the case it refuses. What remains reachable is
"open a **new** conversation, pre-loaded with a prompt", which starts work rather
than steering work in flight. That is not the feature.

**What was worth taking anyway.** Two things, both of which needed an address
rather than a channel — see [D13](#d13--a-keyboard-slot-is-a-pin-not-a-row-number):

- **Agent Keys** → `lampboard open <n>`, raise the project in slot n.
- **"Start new chat"**, which is one of their command keys and the only one that
  survives, because it creates a **new** panel instead of touching a running one
  → `lampboard new <n>`.

**And the half-measure that was left out.** The `prompt` parameter does work on a
new conversation — but following it into the webview shows it ends at
`setInputText`, which **prefills the composer and does not submit**. A key that
opens a tab with text you still have to confirm is not a command key, so
`lampboard new` sends no prompt. It is recorded in
`Contracts/assumptions.md` under `extension.newconversation`, because "we already
checked, and here is how far it goes" is the part that stops the question being
reopened from scratch.

**The rotary dial, for completeness.** `effort.level` arrives on every `Stop`, and
`--effort` / `/effort` can set it — but only when a session starts, or by typing
into it. The dial's whole value is changing it mid-flight, which is the same wall.

**Cost avoided.** The refusal was found by reading the shipped extension, not by
testing against a live session. Two minutes instead of an intrusion into a working
desktop — and a firmer answer, because a user-facing string in the code is a rule,
not an observation that might have been a fluke.

**Signal to revisit.** The refusal disappearing. It is tracked in
`Contracts/required-fields.json` under `extensionOpportunities`, and
`check-contract.sh` reports it as an **opening** rather than a breakage — the one
place where the contract checker watches for good news.

## D25 · A folder nobody claims is a place too

**Decided.** With "Show terminal sessions" on (panel menu, Settings, or
`lampboard terminal on`), a local interactive session whose folder no editor
window claims gets a row of its own, with **the folder its session file names**
as its workspace. It is born when the session speaks or is adopted from the
session file, like an editor session; it exists only while a **live local
session file** names it — a hook alone is not enough — and it leaves when the
process is gone. Off by default (D8: clicking one will ask for an Automation
permission per terminal application). Off takes the rows away at once.

**Why the file's folder and not the hook's.** Measured: Claude Code moves its
process directory with the Bash tool's persistent `cd`, and the hook payload
carries that directory — one session's transcript held 16,170 records at the
project root and 29 under `docs/`, from a single `cd docs`. Editor rows never
noticed, because a subfolder still resolves to the window's folder. A terminal
row anchored on the hook's `cwd` would have moved on every `cd`. The session
file's `cwd` is written once, at startup.

**Why the file at all.** A signal whose `X-LampBoard-Host` names a host the app was
never told about is treated as local (D24), and so is any process on loopback
that speaks the protocol. Requiring a live session file for the id is the one
condition that keeps a forged header, a foreign path and a dead process out of
the column — and it costs nothing, since the file is what the click needs anyway
(the pid).

**The row knows what it is.** `SessionState.origin` is `.editor` or `.terminal`,
set by whoever resolves the workspace — the resolver's answer at signal time, or
adoption — and nowhere else. Not on `Workspace`: that type is the row's
identity, and a terminal session and an editor session in the same folder must
still group. Everything that treats a terminal row differently reads this field:
the label, the glyph, the menu, the click, `new`, the switch turning off.
Nothing infers it from the entrypoint: `claude` typed in the integrated terminal
is `cli` and an editor row, as before.

**Label.** A terminal row holding one session with a known conversation title is
named by that title; otherwise by the folder, as every other row. The title is
what the person sees in their terminal's title bar, and the folder of a session
started in `~` is a username. The name changes once, when the title arrives, and
falls back to the folder when a second session joins the row. The rule lives on
`SessionState.displayName`, and every surface that names a session to a person
goes through it — the row, its tooltip, the answers of `open n` and `next`, the
notification title, the hidden summary. Window matching and `/sessions.workspace`
keep the folder name.

**The click, by origin.** An editor row takes the path it always took — window
by folder title, no process walk — and the tab deep link only when the session's
entrypoint is `claude-vscode` (D5). A terminal row's click goes through the
session's process — pid from the session file, `procStart` against the kernel's
start time, the chain up to the hosting application (`ProcessTree`,
`SeatClassifier`) — to that application's own way of selecting a tab: by tty
through the dictionaries of Terminal.app and iTerm2 (`TerminalScripts`). A tmux
pane is selected inside tmux and its attached client's tab raised the same way;
a zellij pane's client is paired with its server through their Unix sockets
(`lsof`) and its tab raised likewise, with the tab titled by the session name
as the fallback. Ghostty has no tty in its dictionary but lists every terminal's title and
working directory: the match happens in Swift and only the chosen id goes back
into a script. Where that description names more than one surface, or none, the
tty is asked instead — a marker title written to it, the listing taken again,
the surface carrying it identified and its old title put back. WezTerm's CLI lists panes by tty; kitty's, over its remote-control
socket, lists windows by pid — with remote control off the click activates
kitty and the menu says why it stopped there. Consequence,
stated: a `claude` started in a Terminal.app tab **inside a folder that is open
in VS Code** is an editor row and its click raises the VS Code window. The
alternative — a process walk on every editor click — would show a Terminal
Automation prompt with the feature off, which D8 forbids.

**What does not change.** Attribution of a session whose folder is open in an
editor. Grouping by folder. Slots, order, hide, mute, calm, the chat window,
notifications, message delivery (hook-based, so it reaches a terminal session
the same way). Remote rows.

**Discarded:** a row per terminal tab. It would split the folder rows people have
already placed, and the click resolves the tab anyway. **Discarded:** born only
when it speaks, as for remote hosts — locally the pid check makes adoption safe,
and a switch that shows nothing until the next turn reads as broken.
**Discarded:** the process tree overriding the folder for editor rows, see *The
click, by origin*.

**Deferred, and why.** `.reconcile` ignores an empty set of live pids, so a lone
terminal row whose process dies without `SessionEnd` stays until the twelve-hour
prune. The fix — a reader that tells "unreadable" from "empty" — is right, and
the end-to-end harness leans on the current leniency in a third of its cases;
that rewrite is its own change.

---

## D26 · A row can be renamed, and the name is only a name

**Decided.** Right-click → *Rename…* (or `lampboard rename <folder> [name]`)
gives a row the name the user wants to read. It changes what the panel, its
tooltip, the notification, `open n`, `next` and `/sessions.label` **show** —
nothing else. The window is still found by its title, the transcript by its
path, the folder is still the folder, and `/sessions.workspace` still says it.
A blank name restores the original.

**Why keyed by folder, not by session.** A session id is born and dies with a
process; a name that vanished at every restart would be a name you gave twice a
day. The folder is the row's identity (D4, D23) — the name follows the row, and
with grouping off every session of that folder shows it. That is the cost
accepted: the request said "sessions", the durable thing is the place.

**What it does not touch.** The order, the slots, hide, mute, calm: all keyed by
folder already, and a rename moves none of them. The conversation title of a
lone terminal row yields to the given name, as does the folder.

**Discarded:** a name per session id, for the reason above. **Discarded:**
renaming the workspace itself — the name is the key every window is found by
(D6), and a key you can edit is a key you will one day break.

---

## D27 · A bounded freeze now, and the click stays on the main thread

**Decided.** Every command the click runs — `lsof`, `tmux`, `wezterm`, `kitten`,
`open` — goes through `Command` with a deadline: five seconds for a probe,
fifteen for `open`, which may have to start an application that is not running.
Nothing moves off the main actor.

**The problem.** `PanelController` is `@MainActor`, so the whole click runs on
the thread that draws the panel, and every one of those commands was launched
with `try process.run()` followed by `process.waitUntilExit()` — an unbounded
wait. Two of them can genuinely stop: `lsof` stats every open descriptor, so a
network mount whose server has gone away holds it there indefinitely, and the
three multiplexer clients each ask a server of their own over a socket. When
that happens the panel does not redraw, no other row is clickable, and the
column keeps showing the last state it managed to draw while the signals pile
up behind it — the lights telling a past, which is the one thing this app must
not do.

**Measured, on a healthy machine:** `lsof` 0.059s, `ps` 0.065s, AppleScript to
System Events 0.672s, `open -b` 0.749s. A click costs between 0.7 and 1.5
seconds of main thread even when everything works.

**Why not the real fix.** The real fix is to resolve the seat and consult the
tools off the main actor, hopping back only to report — that removes the freeze
*and* the 0.7–1.5 second hitch. It is not done here for three reasons, and none
of them is that it does not matter. `NSAppleScript` is not thread-safe and would
have to be pinned to one thread of its own. No automated test covers the click:
neither suite raises a window, so the only verification is a person clicking each
kind of row. And the ranking between "annoying hitch" and "must fix" depends on
a measurement nobody has taken yet — the click timed on the rows actually in
use, VS Code, zellij, Terminal.app.

**So this is deliberately the smaller half.** It converts an unbounded freeze
into a bounded one with a sentence under the rows, and leaves the behaviour
identical in every case that was already working. What it does not do is make
the click feel instant.

**Discarded:** a watchdog that abandons the click halfway. It would leave an
application activated but its window not raised, which is the state the panel
has the hardest time explaining, and the one that reads as "it half works".
**Discarded:** skipping `lsof` because it is slow. It is the only way to pair a
zellij client to its server (D24), and at 59 milliseconds it is the fast part of
the chain.

---

## D28 · A listener gets a ring, not a colour

**Decided.** `background_tasks` entries are now read in three groups, not two.
Housekeeping (`dream`, `cloud session`) is ignored, as before. Work — a shell, a
subagent, a workflow, **and anything unrecognised** — turns the row blue, as
before. A `monitor` does neither: the row keeps the colour it would have had,
and the dot is drawn with a blue ring around it.

**Why.** A monitor watches for a condition. Until that condition happens it
produces nothing, writes nothing and wakes nobody — while the answer the session
wrote before registering it sits above, unread. Painting the row blue says "more
is coming" about something that may never come, and hides the one fact the
column exists to deliver. Measured on a real session: two monitors registered at
06:38 held a row blue for an hour with a finished reply underneath.

**Why a ring and not a sixth colour.** Because it is not a state. The turn ended
green, or red, or the session is working again, and *besides that* an ear is
open. A colour of its own would have forced a choice about which of the two
facts to hide, and the one being hidden was the answer. The ring is the same
blue the column already teaches: as a fill it means "registered, nothing needs
you"; as a ring it means the same thing without taking the colour that carries
the news.

**What the ring outlives.** Reading the answer. A green clears when you look at
it, and the ear does not close because you looked — so the row keeps what is
registered behind it and the ring survives into the idle state, until the
listener actually goes.

**Unknown types are work.** The mistake here is not symmetrical. Calling real
work a listener paints green over a session that is still busy — the exact lie
`waiting` was introduced to prevent (D22). Calling a listener work only shows
blue a while longer. So the listener list is short, explicit, and closed.

**Discarded:** blue after N minutes, so short work never shows at all. It trades
a wrong colour for a late one and makes the column's meaning depend on a clock.
**Discarded:** dropping monitors from the payload entirely. Then a row with an
ear open is indistinguishable from one without, and the tooltip that says
*"still listening: monitor ×2"* — the thing that turns a puzzle into a fact —
would have nothing to say.

---

## D29 · A context figure is a floor, or it is nothing

**Decided.** Each row can say how full its session's context is, read from the
end of the transcript, in three renderings and never two: `62%` when nothing has
been added since the last reply, `≥62%` when something has, and `—` when the
number is known to be wrong. The dash is never a blank.

**Why not one number.** Only assistant records carry a token count, so what can
be read is the context as it stood at the last reply; anything loaded since — a
pasted file, a tool result, a resumed history — is invisible. Measured across 171
compaction boundaries, the truth was a median of 1.00× the last reading and a
maximum of **17.67×**: one session would have displayed 56,555 while holding
close to a million. A figure that is occasionally seventeen times too small is
not a figure, it is a trap, because somebody would start a large task on it.

**The denominator is a contract, not a constant.** The window is not in the
transcript: it records `claude-opus-5` and says nothing, and `--model sonnet`
with no suffix resolves to a million as well. It is a property of the model, and
the table lives in `Contracts/required-fields.json` with `check-contract.sh`
re-reading Claude Code's binary on every run — a release can move a window
silently, and the panel would go on dividing by the old one with complete
confidence. A model absent from the table gets no percentage at all.

**Remote sessions are read where they live.** A transcript on another machine is
not a file here, and `HookPayloadDecoder` deliberately nils the path for any
signal carrying a host. But the probe already stands in that directory: it now
sends back a **miniature of the tail** in the same shape as the real thing, and
the Mac reads it with exactly the code it reads a local transcript with. The
rule stays in one place; the machine we do not update judges nothing.

**Discarded:** a bare percentage. It is the version everybody asks for and the
one that would lie. **Discarded:** anything on the dot — fill level, arc, a
second ring, red at 90%. Red already means "idle, nothing is coming from here",
and the ring is spent on D28. **Discarded:** a burn rate, or "fills in about
forty minutes". The input is a floor sampled once per completed turn, and a
single measured turn grew by 52,218 tokens. **Discarded:** building it on
Claude Code's status line, which reports the number exactly and does not run
under the VS Code extension — six of the eight sessions open here would get
nothing.

---

## D30 · The context takes the slot's cell, and the window is the denominator

**Decided.** The cell left of the name no longer carries the row's keyboard slot.
It carries an eleven-point ring: the arc is how much of the context window is
gone, the letter in the middle is the model family — `O`, `S`, `H`, `F`, `M`, and
`n` for one this build has no window for. Monochrome. The slot moved into the
tooltip, which also gained the exact figure, the model with its version, and —
on a renamed row — the folder underneath.

**Why the slot lost.** It answers "which key opens this" once and then never
changes, on a row whose position never changes either (D23). The saturation is
the opposite kind of fact: it moves while you work, and it is the one that
decides whether a large task starts here or in a fresh session.

**The price, measured.** Ten points of the name: on a plain row with a `14:56`
timestamp the field goes from **110.87 pt to 100.87 pt**. Six of those went to
the ring being wider than the cell it replaced (15 against 7) and four to the
light growing from 11 to 13 — because the first version of this shipped at eleven
points and came back with one word from use, *illeggibile*. A letter inside a
stroked circle needs the circle: 15 points across, a 2.5-point stroke and an
8-point capital, which leaves 10 points of clear middle.

**Why monochrome.** Six states already own the colour in this panel. A ring that
turned red near the end would be a seventh voice, arriving exactly when the row's
own colour matters most.

**Three silences, three marks.** A dashed circle means nothing has been read from
that session yet. A solid circle with a dimmed letter means a figure was read and
is known to be wrong — the session was compacted since. An `n` means the model is
unknown here. An empty ring for all three would have read as "there is room",
which is the one thing none of them says.

**The denominator is the whole window, and that was nearly wrong.** Claude Code
compacts *before* the window is full: its indicator counts down to
`window − min(maxOutputTokens, 20 000) − 13 000`, which is plainly readable in
the binary. Three hand-readings of that indicator agreed, to within a point, with
a denominator of `0.92 × window`, and that number reached the prototype.

It was wrong. That threshold is compared against Claude Code's **own** token
estimate, which is not the sum this project reads out of `message.usage`: on one
compaction the two were 0.4% apart, on another sixty-fold. So the question went
to the files instead — at what value of *our* sum does a session actually get
compacted? Every auto-compaction in 18,622 transcripts, 236 of them, answers the
same way: **never above the window**, and up to 99.91% of it on a 1M model,
99.99% on a 200k one. Against a `0.92` denominator, ten of those compactions
print above 100%. `Scripts/measure-compaction.py` re-runs the whole thing in
under a minute, and `check-contract.sh` fails on any reading that exceeds its own
window.

**Discarded:** a number in the cell instead of a ring. `≥62%` is five glyphs
where the arc is none, and the column has twelve rows. **Discarded:** colouring
the arc by fullness — see above. **Discarded:** drawing the floor as *extra* arc.
It would invent tokens nobody counted; the paler ink says the same thing without
claiming a figure.

---

## D31 · A legend, and it counts

**Decided.** A `?` in the footer, and an entry in the menu, open a window that
says what the six colours and the two rings mean — with a live count of each
beside it, taken through the same renderer the column uses.

**Why now.** The panel started with three colours and needed no explanation. It
has six, two of which differ only in brightness, plus a ring that is not a state
and a second ring that is not a light. That is past what a stranger can infer,
and the project is about to be public.

**Why it also counts.** A key that only says "green means an unread answer" is
read once and never again. The same table with a number beside each row answers
the question people actually have — *how many are waiting for me?* — and that is
what makes it worth opening twice. The counts come from
`PanelController.currentRendering`, so a census and a column cannot disagree:
same renderer, same options, hidden projects left out of both.

**They are one family, and that took two tries.** The first version paired a
question mark in a circle, a bare gear and a pair of loose diagonal arrows: same
point size, nothing else in common. The arrows are two thin marks with no
bounding shape and their ink hangs to one corner, so beside two round outlines
they read as smaller, lower and unrelated — which is what "disordinato" meant.
All three are `.circle` variants now: 15 × 15, one silhouette, one weight. The
menu's is `ellipsis.circle` rather than `gearshape.circle` for two reasons that
agree — a gear inside a circle at twelve points comes out a grey blob beside a
crisp question mark, and this button opens the panel's **menu**, not a settings
pane. A hairline above the band says where the rows end; without it three glyphs
float on the same surface as the column and read as debris.

**Where the three glyphs sit.** The width control is on the left, centred in the
lights' own column; the legend and the menu are on the right, in the drag
handles'. Neither is a toolbar arrangement — each one lands in the column of the
thing it acts on, so the strip reads as the bottom of the grid rather than as a
bar bolted under it. At twelve points and in the timestamp's colour, because the
first version — nine points at 0.32 opacity — was reported as *"too small, and
really hard to see"*, which is what a control looks like when it is drawn as
a watermark. And the band is exactly as tall as a row, so the footer belongs to
the column's rhythm instead of interrupting it: measured on screen, the glyphs
have eight points of clear space above their ink and eight below.

**Discarded:** a popover off the footer. The panel never takes focus, and a
popover hung off a non-activating window cannot be scrolled, cannot be left open
beside the column, and cannot be found again once it has closed itself.
**Discarded:** opening it by itself on first run. It is the one moment a stranger
exists — and also the kind of thing that is presumptuous the second time. It
stays a door, not a greeting.

---

## D32 · The panel draws its own tooltips

**Decided.** `.help(…)` is not used anywhere inside the floating panel. A single
borderless window, reused, shows the text under the pointer after 450 ms and
takes itself away on a click, a scroll or the pointer leaving.

**Why.** AppKit's tooltips are put on screen by `NSToolTipManager`, which wants
the window under the pointer to be key and the application to be active. This
panel is neither, on purpose: it is a `nonactivatingPanel` that becomes key only
in the instant of a click, so that clicking a light never takes the focus from
the editor. Every `.help` on a row was therefore dead text — and the row's entire
second layer, the exact context figure, the model with its version, the folder
under a renamed row, the slot and its command, was written, tested, and never
once displayed. Found the only way it could be: reported by somebody hovering
and seeing nothing.

**What it shows.** Not a paragraph. `RowSummary` (Core) decides what appears, in
what order and under which word; `TooltipCard` draws it and decides nothing else.
The header carries the light's own colour and nothing else does — a tooltip with
a second palette would compete with the column it exists to explain. The context
gets the one bar on the card, because it is the one fact there that moves while
you work.

That split is the part worth keeping: the old builder lived in a `private var` on
a view, where no test in this project could call it. Fifteen cases now hold the
rules — including the two that would otherwise print something false: a reading
invalidated by a compaction must not show its tokens (`— 412,117 of 1,000,000`
reads as a figure with a typo in front of it), and the help line must not promise
a modifier that does nothing, which is why a session on another machine is not
offered a folder this Mac cannot open.

**What it must never do.** Take the focus, take a click, or outlive the thing it
explains. So: `ignoresMouseEvents`, `orderFrontRegardless` and never `makeKey`,
and a local event monitor that removes it on any mouse-down — because a
right-click opens the row's menu over the very row being explained, and
`.contextMenu` gives no notice that it did.

**Discarded:** making the panel key on hover, which would have taken the focus
from the editor every time the pointer crossed the column — the exact defect the
non-activating panel exists to prevent. **Discarded:** a SwiftUI popover, which
is clipped by a panel 240 points wide and 35 in the strip. **Discarded:** leaving
`.help` in place as well: two tooltips for one row, one of which almost never
appears, is worse than either.

---

## D33 · The folder appears under the pointer, and costs nothing at rest

**Decided.** Hovering a row reveals a small folder glyph between the timestamp
and the drag handle; clicking it opens a Finder window **inside** that folder —
`NSWorkspace.open`, not `activateFileViewerSelecting`, which reveals it selected
in its parent instead. You already know where the project is; you want to be in
it. ⇧+click does the
same without the glyph, and the row's menu carries "Show in Finder". None of the
three appears on a row that lives on another machine.

**Why not always visible.** Measured: the glyph and its spacing are 18 points,
taken off the name of every row for ever. The name is 100.87 points on a plain
row — it would go back to 82.87, which is exactly where it was this morning, when
`acme-os-platform` was reading `acme-…latform`. An action taken a few times a
day does not get permanent tenancy in the field that is short.

**What it costs instead, and this was said before it was built.** Under the
pointer the name shrinks by those same 18 points, so a long name re-truncates
while you are looking at it. That is a real defect and it was the argument
against this option; it is mitigated by a 120 ms ease rather than a jump, and it
only shows on names longer than 82 points. The alternative that costs nothing —
swapping the glyph in where the timestamp is — hides a fact under the pointer and
announces itself nowhere, which is worse.

**Why remote rows get nothing at all, not a disabled entry.** `/home/dev/.notes`
exists; it does not exist *here*. A greyed-out menu item is still a promise, and
an icon that is sometimes missing changes the width of the name — the same jump,
with worse timing.

**Discarded:** the tooltip as the place to put it. It ignores the mouse by
construction, which is what stops it from ever taking the focus; nothing in it
can be clicked, and that is a feature.


---

## D34 · One row shape for every harness; the card carries what it cannot say

**Decided.** A Codex session gets the same row as a Claude Code one: the same
dot with the same six meanings, the same ring meaning the same thing, the same
slot. What differs is not the drawing. It is **what the row is able to promise**,
and that is stated in the card rather than left to be discovered.

Four rules, and the fourth is the one the others exist for.

**The ring always means context occupancy.** Never a plan allowance, never a
second quantity borrowed into the same shape. Codex publishes
`rate_limits.primary.used_percent` beside its token count and it is a genuinely
useful number, but it is a fact about the *account*: every Codex row would carry
the same figure, and a reader who did not know that would read it as a property
of the row. It goes in the card, where a figure that exists for one harness and
not the other costs nothing.

**The letter in the ring stays the model.** `O`, `S`, `H` for Claude Code, `G`
for the GPT family. Two rows in one project are told apart at zero cost in
pixels, and the cell keeps the one job it has. `G` and not `5`: a digit in a
column of letters reads as a version number.

**A Codex row never turns red from silence.** Codex publishes no error event of
any kind — checked against the published event table, not assumed — so a failed
turn simply stops emitting hooks. Silence does not distinguish a crash from a
long thought, and painting a row red on that basis would be lying in the one
place lying is most expensive. `Harness.cannotReport` names it, and every
consumer that would otherwise infer a state has to consult it first.

**The card declares what the harness cannot say.** One line, on every row that
belongs to it: *Codex reports no failures: a turn that fails stops speaking*.
This is the rule the other three serve. A limit somebody is told is a limit; a
limit somebody meets by trusting a green row that was never going to turn red is
a defect with a good explanation.

**The divergence on `PermissionRequest`, which is deliberate.** D20 refuses to
register Claude Code's permission hook: the amber state already arrives through
`Notification`, which is passive, so sitting in the approval path would buy only
the text of the question. **Codex has no `Notification`.** Without
`PermissionRequest` a Codex session blocked on an approval is indistinguishable
from one that is thinking, and the panel loses the single state it exists to
show. So it is registered there and not here. The hook writes nothing to stdout,
which Codex's own documentation defines as declining to decide — the ordinary
approval prompt proceeds exactly as it would have. It reads; it does not answer.

**What it also buys, and what that says about D20.** Codex's `PermissionRequest`
carries `tool_name` and `tool_input`, so a Codex row can show `Bash: git push
origin main` where a Claude Code row shows only amber. That asymmetry is a
measurement, not an omission: the shipped Claude Code binary builds its
notification as `Claude needs your permission to use ${tool}` and carries no
`tool_input` at all, on a six-second timer that is cancelled if you answer first.
The command exists on that side too — only inside the hook D20 declines. D20 is
therefore unchanged and better understood: what it costs is the text, and the
text is worth less than the posture.

**Discarded: a harness glyph in the row.** A sixth element on twenty-four rows,
permanently, for a fact that changes about once a month. The model letter already
separates them and the card names them in full.

**Discarded: colour as the harness marker.** It would have cost nothing in space
and it fails the same accessibility test the panel is closing elsewhere: a
distinction only colour carries is not a distinction for everyone.

**Found by running it.** The five-second liveness sweep reads
`~/.claude/sessions`, where Claude Code drops one file per live process. Codex
keeps no such directory, so the sweep deleted every Codex row within five seconds
of the hook that created it — the row appeared in the log and was gone, with
nothing anywhere saying why. `reconcile` now carries the harness it speaks for
and prunes only what it can see. No unit test would have found that; the
end-to-end injection did, on the first try.
---

## D35 · A colour may be derived, and it says so

**Decided.** Every other row in this panel is **told** what it is: a hook fires,
says `Stop` or `UserPromptSubmit`, and the panel repeats what it was told. A
Claude Desktop conversation cannot be told about. It runs with a
`CLAUDE_CONFIG_DIR` of its own, inside the application's data, so the hooks
registered on this machine are not its hooks, and there is nowhere to put ours
that exists before the session does.

The alternative was to leave the surface out, which is what the README said for
months. What changed is a measurement, not an opinion: a **local** session writes
exactly the files every terminal session writes, and its transcript is the same
format this project already reads for timestamps and for context.

So the colour is **derived**, from the record the session writes about itself, and
three things follow.

**Two phases, because two are all the file can carry honestly.** The assistant
speaking in words is the end of a turn; a tool call, a result handed back or a
fresh prompt is the middle of one. A message that holds a sentence *and* a tool
call is running: a model routinely says what it is about to do and then does it,
and the tool call is the last thing it did.

**What it cannot see is said out loud.** A session stopped waiting for a
permission has not ended and no record marks the pause, so it reads as running.
That is the state this panel exists for, and this surface cannot give it. The row
never goes amber, `Harness.cannotReport` already exists for exactly this, and the
README says it in the table rather than in a footnote.

**A derived colour is dated, and only ever moves a row forward.** It is re-read
every five seconds, so without a date it would undo the click: clear a green row,
and the next sweep finds the same answer still at the end of the file and lights
it up again for something you have read. A hook satisfies this by existing, which
is why hooks never needed it.

**Rejected: inferring from the file's modification time.** Already tried on
another surface and already wrong — a transcript moves for plenty of reasons that
are not a turn, resuming among them, and after a reboot the whole column went
yellow at once.

## D36 · Presence is what a conversation leaves, not what a process is

**Decided.** A Claude Desktop row exists while its **conversation** does, and the
agent process has no say in it.

This overturns the first implementation, and the way it was wrong is the reason
the entry is here. The rule everywhere else in this panel is that a live process
proves a live session: a session file names a pid, `kill(pid, 0)` answers, and a
reused pid is caught by comparing start times. Applied here it produced a row that
appeared while the model worked and **disappeared at the end of the turn** — the
one moment the panel exists for.

The measurement: a Claude Desktop agent process lives exactly one turn. The
application starts it to answer and removes its session file when it exits. A
conversation whose last word landed at 22:44:38 left an empty `.claude/sessions`
directory stamped 22:44.

So presence comes from the pair the application keeps for itself — the index
beside each conversation, and the transcript — bounded by three gates that are all
the application's own answers rather than inferences of ours: a folder it resolved
as **local**, not archived, and active within `sessionStaleAfter`. Fifty-one
conversations sit on this machine going back to April; without the horizon every
one of them is a row.

The session file is still read. It just means what it honestly means: **a turn
running right now**, dated by the looking rather than by the transcript, because
it is not a record of anything.

**Rejected: a window of its own for this surface.** Twelve hours is what every
other row already obeys when it stops hearing news, and two numbers that must
agree are the drift a gate exists to catch.

**Revisited, 25 September 2026.** The application has a second name. Claude Code
2.1.281, started by it, writes `claude-desktop` into `CLAUDE_CODE_ENTRYPOINT` and
into the session file, where the surface had only ever been seen as `local-agent`.
Met on a session the application had opened on a node over ssh: the row arrived
through the hooks under the new name, the click compared it with the old one and
went down the editor path, and a remote row with no Remote-SSH window raises
nothing. Both spellings are the application now, asked through
`ClaudeDesktop.isEntrypoint` in the four places the name was compared — the click,
the deep-link rule, the desktop sweep, and "found rather than announced". A
desktop row on a node raises the application here, which is where the
conversation is. The name a surface goes by is read, not remembered.

---

## D37 · A workspace is a machine and a path, everywhere or nowhere

**Decided.** The key a row is grouped, ordered, named, hidden and muted by is the
**host and the path**, not the path.

`Workspace` had said this for months — `host` is part of its `Equatable` and its
`Hashable`, and its own comment explained that two machines can hold the same
path — and every caller that needed a key threw the host away and used
`workspace.path`. So a folder here and a folder on a node collapsed into one row,
in whichever state the more urgent member happened to be, and hiding one hid both.
A comment claiming an identity the code does not enforce is worse than no comment.

Two details are the whole design.

**A local key is the path and nothing else.** Every name, slot and hidden flag
anybody has saved is stored under that string, so keeping it byte-identical is
what makes this cost nobody their layout. There is no migration because there is
nothing to migrate.

**A remote key is the host, a colon, then the path.** The first spelling was
`//host` and the path, and it was quietly wrong: these keys pass through
`PathNormalizer.normalize`, which collapses every run of slashes, so the key that
went in was never the key that came back out and a renamed remote row lost its
name. A leading character that is not a slash cannot be a path, so the colon form
collides with nothing and survives being normalised.

## D38 · Amber means somebody is waiting, and Codex has to be asked who

**Decided.** A Codex permission request turns a row amber only when a **person**
answers it. When Codex routes approvals to its own reviewer, the row stays as it
was — yellow, working — because nobody is blocked and nothing should blink.

This qualifies D34 rather than contradicting it. D34 says a Codex row carries the
same six meanings as a Claude Code one; that was true of the drawing and false of
amber, which on Codex also lit up for requests nobody had to answer.

**What it cost before.** Codex publishes `PermissionRequest` for a tool call
whether a person or `auto_review` will approve it, and the event says nothing
about which. Amber lifts at `PostToolUse`, which arrives when the **command**
ends rather than when the approval lands, so an automatic approval left the row
blinking for the whole execution. Measured in one audit: **6.0 s, 6.4 s and
31.0 s**, plus 5.9 s and 3.4 s reproduced deliberately afterwards. The four
seconds of `awaitingNotificationDelay` were dimensioned against a comment saying
such a request is amber "for a few hundred milliseconds" — true only of an
instant command — so three of those also fired the notification the delay exists
to suppress.

**Where the answer comes from.** Not from the event: from the session's rollout,
whose path the event carries in `transcript_path`. The `turn_context` records
name `approvals_reviewer`, and it **changes during a session** — measured
switching from `user` to `auto_review` halfway through an audit — so it is read
per request rather than once. The reading is the shell's job: the reducer
receives a resolved fact and never a file path.

**Not knowing shows the request.** An unreadable rollout, a record not written
yet, a value nobody has seen before: all produce "cannot tell", and cannot tell
shows amber. A false amber costs a glance; a swallowed one costs a turn stopped
without anybody knowing, which is the failure this whole panel exists to prevent.
The format is undocumented and Codex calls it unstable, so `check-contract.sh`
now fails if a `turn_context` stops carrying the field — the correction goes red
instead of going quiet.

**What was rejected.** Waiting before showing amber, in either form. A fixed
delay does not work because the amber lasts as long as the command, not as long
as the approval: every threshold is passed by a command that runs longer than it,
and the 31-second case passes any threshold anybody would accept. And
`PreToolUse`, which looked like the natural signal to close on, arrives **88 ms
before** the request rather than after it — measured, after it had already been
registered for that purpose.

## D39 · Una riga si può togliere, e torna solo se dice qualcosa

**Decided.** The row menu has *Remove this row*. It takes one conversation off
the column immediately, without a dialog, and the row comes back the moment that
session shows a sign of life that is newer than the click.

**Why it is needed.** A row can outlive what it describes, and the machine cannot
tell. Measured here: a `claude` process still loaded nine hours after its chat tab
was closed — the extension keeps it so the tab can be reopened — and a Codex
daemon holding thirty-nine rollouts open, including conversations closed long
before. In both cases the panel is right that the conversation exists, and the
person is right that it is gone. **The existence of a tab is published nowhere**,
so no probe can settle it and no threshold can guess it.

**Not hiding, and not a mute.** Hiding is a lasting choice about a *project* and
collects it into the summary; muting silences notifications. This is one
conversation, and it is not a preference: it is a correction of what the column
says right now.

**The date is the mechanism, not the id.** A dismissal records *when*. A
discovered row is admitted again only on evidence newer than that moment —
because the sweep a second later offers the very same evidence, and letting it
through would undo the click on the next tick. This is the same shape as the
prune-restore oscillation that made the panel flicker in August, and it is
avoided the same way: by comparing against the moment rather than the identity.

**A signal outranks everything.** A hook fires because a turn moved, so it clears
the dismissal without any comparison of dates. The click said "this is not here
any more"; the session saying something is the row disagreeing, and the row wins.

**No confirmation.** It costs nothing to undo, and a dialog for something this
cheap teaches people to click through dialogs.

**Corrected on 29 November 2026.** The second entry below is now the same *End
session…* as everywhere (D168): it closes the session's tmux session, here or on its
machine, it says the conversation is kept, and it is offered only where it can end
something. On a line it had signalled a local process only, left tmux open and given
another machine's session Codex's reason. And where a project holds several, every
entry of its menu that acts on one conversation says which.

**And a second entry, which does end it.** *End this session…* asks first, and
the asking is the difference between the two: removing a row is undone by the
session saying anything, ending a process is undone by nothing. The question
names the process id, when it started and the folder, because "are you sure"
without a subject is a question nobody can answer.

It is offered **only where the process is provable**. Claude Code writes
`~/.claude/sessions/<pid>.json` with the session id beside the process id — the
only place on this machine where the two are stated together, since the process
holds no descriptor on its transcript and names nothing in its environment. Codex
has no equivalent, and that is a fact about Codex: its conversations are served
by one shared daemon, so ending it would end all of them. There the entry says so
rather than doing nothing quietly.

Two guards, and the second was nearly the end of the feature. Process ids are
reused and those files outlive what they describe — fifteen of them here, several
naming processes that had ended — so the start time on record must match what the
system reports, checked again **after** the confirmation because a process can go
in those seconds. And the file records that instant in **UTC** while `ps` answers
in local time: measured, every pair differed by exactly the offset of the zone, so
comparing the two strings never matched and the entry would have been invisible
for ever. A guard that can only fail is not a guard, it is a feature that does not
exist. `ps` is now asked with `TZ=UTC`.

`SIGTERM`, never `SIGKILL`: the session is asked to end and gets to save what it
was holding.

**The register is kept on disk**, because the reason a row was removed does not
end when the panel does: a tab closed this morning is still closed tomorrow.
Entries past `sessionStaleAfter` are dropped on the way in — beyond that the row
would have gone by itself, so keeping them could only hide a session somebody
wanted back. It is written when the register **changes**, in either direction, so
a session that came back does not find its dismissal waiting at the next restart.

**What it cost to get right.** The first version kept the register only in the
state, and the row came back three seconds after the click: `reconcile` runs on
every sweep and rebuilt the state without carrying it. The test written alongside
covered `upserting` and `removing` — the copies that were in mind — and not the
two that mattered. Every state built by hand in the reducer now carries the
register, and a test walks it through all four.

## How to add a decision here

When you make a non-obvious choice, write it down **before** implementing it,
with the alternatives you are discarding. If the implementation then proves you
wrong — as happened with D2 — rewrite the entry saying what you learned, instead
of deleting it. A decision overturned by a fact is more instructive than one that
was right first time.

---

## D40 · The panel has two homes, and the lamp in the menu bar is a surface of its own

*Amended by D194: the lamp is on unless switched off, and the floating panel steps
aside while the Hub is on screen.*

**Decided.** The panel can live in one of two places: a window of its own, above
everything, staying where it was put — which is what it has always been and what
it still is by default — or under a lamp in the menu bar, opening and closing
from it like a menu. A lamp can sit in the menu bar in **either** case, and
whether it is there is a separate switch from where the panel lives.

**Why two switches and not one mode.** The obvious design is a single choice:
*floating* or *menu bar*. It is wrong for a reason that only shows up in use.
The panel floats above ordinary windows and below the system menus, which means
a full-screen editor covers it. Somebody who keeps the panel out all day still
loses it for the length of a full-screen session, and a lamp in the menu bar is
exactly the thing that survives that. Tying the lamp to the drop-down would have
told that person they cannot have it without giving up the panel they chose.

So: `PanelHome` says where the panel is; `showsMenuBarIcon` says whether the
lamp is there. One direction is forced and only one — a panel that lives in the
menu bar keeps its lamp, because nothing else could bring it back. The switch
that would strand it is refused, with the reason, rather than obeyed.

**Why the drop-down is not also always on top.** A drop-down closes when you
click elsewhere. That is what makes it a drop-down rather than a window that
happens to hang off an icon, and it is the whole of the difference between the
two homes: floating stays until you put it away, the menu bar goes away when you
look elsewhere. Everything else is identical — same view, same rendering, same
click on a row, same menus. Anything that behaved differently between the two
would be a second product to keep true.

**What the lamp draws, and why one lamp.** The menu bar is twenty-two points
tall and shared with every other application. Six lamps up there would be a
second column, worse than the first at everything the first is for, and spent out
of the scarcest space on the machine. So the lamp says the one thing a glance can
carry — the most urgent state the column is showing — with a number beside it
when more than one row is in that state, and the panel says the rest.

`idle` is drawn as a hollow monochrome ring rather than the column's dim red.
Dim red works among a dozen rows, where it reads as *this one is resting*; alone
beside the clock it reads as a fault. The ring follows the menu bar's own light
and says *nothing is happening* without claiming anything is wrong, and it is
the shape the lamp spends most of the day in.

**What makes it blink, and it is not what was asked for.** The request was red
and unseen green. The lamp blinks for **amber, green and red** — the three
states a click clears, which are exactly the three that mean *there is news here
nobody has taken in*. Leaving amber out would have made the lamp say less than
the column it stands for, on the one state that stops the work. Yellow and blue
never blink: a session merely working is the ordinary condition of this machine,
and a signal that is on for most of the day is not a signal.

*Don't blink* on a project silences the movement up here as well and not the
colour, which is the same thing it means on a row.

**Why the lamp reads the rendering and not the state.** Grouping, the
*only what's waiting* filter and the hidden set all change which rows a person
can see. A lamp computed from `TrafficLightState` would answer for rows the
column is not showing, and then the two disagree — with the one that is wrong
being the one that has no room to explain itself. So `MenuBarSummary.of` takes
the `ColumnRendering` the panel is drawing. Hidden rows count, for D4's reason:
a hidden project is not a forgotten one.

**Alternatives.** A menu bar *only* application, with no floating panel: that is
the competitor's shape, and it throws away the property this project was built
on — a column you do not have to open. A second window instead of moving the
one: two columns that can disagree. Six small lamps in the bar: measured against
the space available and rejected above.

**The lamp cannot be dragged out of the bar.** macOS offers `.removalAllowed`,
which lets somebody command-drag a status item away, and it was set in the first
draft. It is the same stranding the *Hide this lamp* entry refuses — a panel
living up there with nothing left to open it — reachable by a gesture that gives
no warning and asks nothing. Hiding it has a door, and that door knows when to
say no; a drag does not.

**The cost, stated.** A drop-down cannot be always on top, so in that home the
panel is gone whenever you look away, and getting to a row is two gestures rather
than none. That is the trade somebody makes by choosing it, and the footer button
makes it one click to change their mind.

## D41 · A home you cannot be brought back from is not a home

**Decided.** The panel may live in the menu bar only while something can open it,
and the application itself is now always that something: starting LampBoard when
it is already running puts the panel on screen, whatever home it is in. On top of
that, a panel in the menu bar checks that its lamp was actually drawn, and comes
back to its own window — saying why — when it was not.

**What made this necessary.** D40 already refuses the switch that would strand
the panel (*Hide this lamp*, greyed while the panel lives up there) and refuses
the drag that would do it silently (`.removalAllowed` off). Both defend against a
person removing the lamp. Neither defends against **macOS never drawing it**, and
that is not hypothetical: a full menu bar accepts a status item, reports it
visible, hands out a frame, and draws nothing. The panel then exists, answers on
its port, and cannot be reached by any gesture anybody knows. Reported from use
as *it doesn't start any more*, which was the only fair reading. The measurement
is in [07-traps.md](07-traps.md#the-status-item-the-system-agreed-to-and-never-drew).

**Why the reopen is the primary fix and the check is the secondary one.** The
check is a judgement about geometry that can be wrong in both directions: on a
screen with no notch the system offers nothing to compare against, and a rule
that guessed there would be moving panels on a hunch. Starting the application
again cannot be wrong. It is also what somebody who cannot see the panel actually
does — the gesture was already being made, twice, three times, and until now
nothing was listening.

**Why the check still exists.** Without it the panel comes back only for as long
as the person keeps summoning it: the next login puts it behind the same absent
lamp. A home is a place you are returned to, so the state is corrected rather
than worked around, and it is written to the preferences so the correction
outlives the run.

**Why an alert and not a quiet correction.** The user chose that home. Moving the
panel out of it without a word would be the app disagreeing with them in silence,
and the next thing they would do is put it back — into the same trap. The alert
says what happened and that the lamp stays switched on, so it returns of its own
accord when the bar has room.

**Alternatives.** Refusing the menu bar home when the bar is full, at the moment
somebody chooses it: it reads as the feature being broken, and the bar's fullness
changes through the day. Falling back silently: see above. A command-line escape
hatch (`lampboard panel floating`): a real door, and a poor primary one — somebody
who thinks the app will not start does not open a terminal. Worth adding beside
these, not instead of them.

## D42 · The published address does not carry a version

**Decided.** Every release publishes two disk images: `LampBoard-<version>.dmg`,
and a byte-for-byte copy called `LampBoard.dmg`. The copy exists so that

```
https://github.com/marmyx77/lampboard/releases/latest/download/LampBoard.dmg
```

is an address nobody ever has to edit. It is what the site's download button
points at, and what anything fetching on a schedule should use.

**What is wrong with a link that names a release.** It is correct on the day it
is written and wrong at the next one — while still answering `200`, because the
old asset stays where it was. Nothing breaks loudly: the button works, the file
downloads, it installs, and it is the previous build. Nobody reports it, because
nobody who already has the app ever clicks it. The site was gated against this
already (the stamp, and a rule that refuses a page naming any other version) but
the gate only runs when somebody releases the web half, and a person who forgets
that step gets exactly the silent failure above.

Asked for from outside, which is what settled it: the fleet manager deploying
this to other people's Macs polls an address periodically, and a versioned one
would pin it to 0.2.9 for ever with no error anywhere.

**What the site gives up.** The page no longer states, in its link, which file it
hands you; the version is on the label beside it. That trade is the right way
round: with a version-free link, the thing that can go stale is a **label**,
which is visible, and the thing that cannot is the **download**. Before, it was
the other way about.

**Why a copy and not a rename.** The versioned name is what a person downloading
by hand should end up with in `~/Downloads`, and it is what the update feed
fetches — everything the app says afterwards about an update names the file it
went for, and `LampBoard.dmg` names no version at all. So both exist, and
`ReleaseFeed` picks the versioned one deliberately rather than taking whichever
GitHub happens to list first.

**Why the copy is made last.** After notarization and stapling. A copy taken
earlier would be an unstapled image wearing a trusted name — refused on a Mac
that has never seen it, in the one channel where nobody is watching the output.

**What keeps it true.** A rule in `_release/check.py`: the newest release carries
those names, each address answers 200, and the bytes each serves are the size the
release published under it. Without it, forgetting one asset once turns an address
into a 404 for every machine polling it and for nobody else.

**And a package, for the same address and a different reason.** A disk image is a
disk image: the format has no version field anywhere in it. A person mounting one
does not care; a fleet manager does, because it has to answer *is the copy on that
Mac older than this* before it sends anything, and with nothing to read the
administrator types the number by hand — high means update commands that never
stop, low means updates that never start. A package carries `identifier` and
`version` in its own metadata, which is what gets read.

So a release publishes four files: the disk image and the package, each under its
version and each under a version-free name. `Scripts/make-pkg.sh` wraps the
bundle `release.sh` has already stapled — never one of its own, because wrapping
an unstapled application produces something that installs and then refuses to
open, in the one channel where nobody is watching. It signs with a **Developer ID
Installer** certificate, which is a different certificate from the one that signs
the app, and it refuses to produce an unsigned package: the disk image has a use
unsigned, for a tester who knows how to answer Gatekeeper, and this has none.

No install scripts in it, and that is a decision too. The hooks live in each
person's own `~/.claude/settings.json`; a package runs as root with nobody's
session around it, and one that wrote into a home directory it guessed would be
writing into the wrong one on any Mac with two accounts. The application asks on
first launch, which is where somebody is there to answer.

## D43 · The panel is dark on a Mac set to either

**Decided.** The panel and its card are drawn in the dark appearance whatever the
Mac is set to. Settings, the legend and the conversation window follow the system
like any other window.

**What happened.** Reported from use, on a Mac in light mode: *black on grey,
unreadable*. It was not a small miss. Half the surface is written for a dark
ground and cannot follow a light one — the hover wash and the block edges are
white at low opacity, the material is `.hudWindow`, and every lamp hue was chosen
and measured against that. The other half — names, timestamps, badges — is
`Color.primary`, which does follow. So the two halves disagreed, and what broke
was the one thing the column exists for: reading which project is which.

Measured on two photographs of the same panel, before and after: a project's name
against its own background, **4.5:1** following the system and **6.8:1** held
dark. The ratio flatters the first number — it compares the darkest pixel of a
stem with the commonest pixel of the background, and most of a twelve-point glyph
over a translucent surface sits nearer the middle — but it is the right
direction, and the second is what everything here was tuned against.

**The alternative, and why not now.** A real light theme: new hues, a glow that
survives on white, every overlay inverted, the lamps re-measured against a pale
ground. That is a design pass with somebody's taste in the loop, not a switch,
and it would double what has to be kept true — two palettes, two sets of
screenshots, two things to check on every change. It stays available and it is
not what this defect asked for.

**Why holding it dark is not a workaround.** The panel is an instrument that sits
on top of the work, like the dashboard of a car, which is dark whatever the
weather outside. It is what this has been drawn, measured and photographed as
since the first day, and the README's pictures have never shown anything else.

**Where it stops.** Two surfaces, named explicitly: the panel and its tooltip.
Settings and the legend are ordinary windows full of ordinary controls, built from
semantic colours and system materials, and a person's Mac should decide how those
look. The menu on the lamp is a menu bar menu and follows the menu bar.

## D44 · A row stands for a conversation, not for a process

**Decided.** A session earns a line in the column when it has a conversation on
disk. A `claude` process that has never said anything does not, at either door:
neither the `SessionStart` hook that announces it, nor the adoption pass that
finds its file in `~/.claude/sessions`. Every other hook still creates a row on
its own, because every other hook reports something that happened.

**What happened.** Reported from use: a project showed two conversations where
the editor had one, one of them named as if it were a conversation of the
person's own. Both processes were alive. VS Code had started a second `claude`
twenty-three seconds after the first, when the session was restarted, and never
killed the first. Measured on that machine at that moment: six `claude`
processes alive, one of them for thirteen days, and exactly one with no
transcript anywhere on the disk — the row that had been reported.

The panel was not inventing anything. It was answering a question nobody asks:
*which processes are running*. The question it exists to answer is *what are my
agents doing*, and a process with no conversation is doing nothing and never
will.

**Why the transcript and not the process.** It is the only evidence that
distinguishes them, and it is the right one on its own terms: the transcript
**is** the conversation. Everything a row shows — the state, the last message,
how much context is left, what a click opens — comes from it. A row without one
is a row where every field is empty.

**Why the search and not the derived path.** `TranscriptLocator` derives where a
transcript would be, and is right 7065 times out of 7066. The exception is a
session in a **git worktree**, which reports the main repository as its `cwd`
while Claude Code files the transcript under the worktree. Refusing a row on
"nothing at the derived path" would make every worktree session vanish, and this
project is worked on in worktrees. So the derived path is the fast answer and a
search by session id across the project folders settles it: measured here, 74
folders, 11,788 transcripts, 2 ms, and it runs only where the derivation missed.
When the folder cannot be listed at all the answer is *yes*, because not being
able to look is not evidence of silence.

**The cost, stated.** A **new** session writes its transcript at its first turn,
not when it starts — measured on one here, 101.8 seconds later, which was the
time somebody took to type. So a session opened and not yet spoken to has no
row, and gets one the moment it is used. A resumed session is unaffected: its
conversation is on disk before it announces itself.

**The alternative, and why not.** Admit the row on `SessionStart` and prune it
after some number of minutes if it is still empty. It keeps the row for a
freshly opened tab, and it pays for that with a row that appears and then
vanishes while somebody is looking at the session it belongs to, which reads as
a fault. A row that has not appeared yet reads as a rule, and it is one that can
be said in a sentence.

## D45 · A figure about the account does not sit on a row

The allowance — the five-hour window, the week, one model's own weekly cap — is a
property of the account. Every other number in this panel belongs to a session:
the colour, the context ring, the model letter, the slot.

Putting the allowance on each row would state one fact six times, and six copies
of one fact read as six facts: a column of rows each showing "36%" invites the
reading that *this* conversation has spent 36% of something. It has not. So the
allowance is drawn **once**, at the foot of the column, in **bars** rather than
rings — because the ring is already spoken for here, and a second ring a few
points below meaning something else would read as the same measurement about a
different subject.

**One line per account, and it shows the session limit.** Not all three limits —
the first version drew four lines per account, eight for somebody signed into two,
and buried the column it was meant to annotate: with seven projects open, three
went off the bottom of the panel. And not "whichever is highest", which was the
second version and was arbitrary: a weekly figure at 32% is not news, and showing
it instead of the five-hour window meant the one number a person can act on kept
disappearing behind one they cannot.

The line is **the session window, its percentage, and how long until it resets**,
in the same twelve-point rounded face the project names use. That is the pair of
facts somebody acts on: whether to start another turn now, and when it becomes
free again. The exception is a limit that is genuinely spent — above 90% — which
becomes the binding one, because a session window resetting in forty minutes buys
nothing if the week is gone. Everything else is in the tooltip, exactly as it is
for a project row.

Both of those were corrections made after looking at the running panel, and both
had passed a review that checked the figures instead of the picture. A number that
is right and unreadable has not been shown.

**The bar carries the lamps' own three hues** — green below forty, yellow to
seventy-five, red above. The first version was monochrome, on the reasoning that
the state colours belong to the lamps and a second use of them would borrow a word
already taken. That was over-careful: the grammar is already learned a foot up the
panel, and inventing a second one for the same idea asks somebody to hold two.

What keeps the lamps first is **volume, not palette**: five points of bar at
eighty-five percent opacity against a saturated disc of thirteen. The bar is the
only long horizontal thing here, so it reads without ever being the brightest.

**The hover is a card, not a sentence.** It was `.help(…)` to begin with, which in
this panel shows *nothing at all* — the window is never key, and `Tooltip` says so
in as many words, which is what made the other two limits unreachable. It now uses
the panel's own tooltip, drawn as `AllowanceCard`: the same monospaced labels, the
same aligned grid and the same bars as a project's card, because the two appear in
the same place a second apart and a second layout would read as a second
application.

## D46 · A borrowed credential is used, never renewed

The allowance figures need Claude Code's OAuth token, which sits in the login
keychain. Measured on 20 September 2026: the access token lives **eight hours**
and Claude Code rotates it there; the refresh token beside it lasts about four
weeks. Both are readable through `/usr/bin/security`, the tool Claude Code writes
the item with, which the item's access list trusts. (This entry used to say the
item carried no access-control list and that an ad-hoc binary read it without a
dialog. The dump says otherwise, and D52 records what that cost.)

So renewing the token ourselves would be easy, and it is forbidden. Refresh tokens
are commonly rotated when spent: minting a new access token with Claude Code's
refresh token could invalidate the copy Claude Code holds and **sign the person
out of the tool this panel exists to watch**. A widget that logs you out of your
editor is not a trade anybody would accept, and the failure would look like Claude
Code's fault rather than ours.

The rule is enforced by absence rather than by discipline. `ClaudeCredentials`
exposes one function, and it returns the access token; there is no function in the
codebase that reads the refresh token. A capability that does not exist is a
stronger guarantee than a comment asking nobody to use one.

The consequence is deliberate and visible: with no Claude Code session in eight
hours the token expires, the answer is a 401, and the strip goes quiet with a
sentence saying it is waiting for Claude Code to refresh its sign-in. That is
exactly the stretch in which nobody is spending any allowance.

## D47 · An allowance is never drawn without saying whose it is

The allowance strip was built reading this machine's credentials and drawing one
set of bars. The assumption underneath it — that a person has one Claude account —
was never stated, and it is wrong.

Measured on 20 September 2026, on the two machines this project is developed
across: this Mac is signed in as an **organization** account on a Team plan, and
the node the tunnel reaches as a **personal** one on a Max plan. Two accounts, two allowances, two different
*sizes* of allowance — and about nine tenths of the work happens on the second one.

One unlabelled bar reading "36%" in that situation is not an incomplete feature, it
is a **wrong** one. It invites the reading that this is your remaining room, while
the sessions actually spending a different account's allowance sit a few points
above it in the same column. The panel's whole claim is that a glance tells you the
truth; a figure that quietly describes a tenth of your work breaks that claim more
thoroughly than showing nothing would.

So: one group of bars per account, each named, and the nodes are asked as well as
this Mac. The name appears only when there is more than one account, because with a
single one the address is a line of text telling the person what they already know.

**Two machines on one account draw one group.** Matched on the account uuid, never
on the address — the address can be absent, and the uuid is what the answer is
keyed on. When neither side can prove its identity the groups stay separate:
drawing one allowance twice is a smaller failure than hiding a second one, which is
the failure this decision exists to undo.

**The node is asked on the node.** The request is made over there and only the
answer — three percentages — crosses the wire. Fetching the token back would put a
credential in this app's memory, and in whatever ssh buffered, for the sake of
decoration. The node already has the credential and a network.

## D48 · A launch repairs the hooks addressed to it, and nothing else

**Decided.** At every launch, once the token is settled and before the server
answers, the app reads its own registrations — the native headers in
`settings.json` and the text of the script — and rewrites both when either lacks
the current token. Only an installation **addressed to this instance** is touched:
the port in the native URLs, or in the script's target when there are none, has to
be this instance's own. And it is a repair, not an installation: the events that
were registered stay registered, and message delivery stays as it was.

**Why.** Requiring a token on `POST /signal` cannot wait on people reinstalling.
Hooks written by 0.4.0 carry none; they sit in `settings.json` until somebody
happens to run the installer again, and "require it a release later" is a hope
about other people's habits. The app knows the token, knows which entries are its
own, and one file write nobody sees finishes the migration. The script matters as
much as the headers: `SessionStart`, `SessionEnd` and `Stop` run it, and `Stop` is
what turns a row green.

**What the first version got wrong, and how it was found.** It reinstalled at its
own port with a fresh installation's defaults. The end-to-end run has a case that
starts the bare binary on another port against the shared home; under a deliberate
mutation that left the script without a token, that instance judged the script
stale, rewrote every hook to post to *itself*, and exited — and the two cases after
it that run the script posted into the void. It read as a test problem for an
afternoon. It was the repair taking over an installation that was not its to take.
The same code would have dropped `PreToolUse` and the message listener from anybody
who had them and, run before the token store, it read a burned token on the very
launch that regenerated it. Three defects, one rule missing: *whose installation is
this?*

**Discarded.** Repairing whatever is found, at the launching instance's port: that
is the takeover above. Requiring the token without a repair: every row dark on
every machine that had not reinstalled, with nothing on screen to say why. Marking
our entries in the user's file so as to recognise them: the recogniser stays
structural, as the uninstaller's is, and the port is read off the hooks the same
way.

**The node, and the previous name.** The first version reached neither. A node's
hooks are written over ssh, and bringing them up to date was left to a person
pressing "Install" on every node they own — which works for the one machine its
author remembers and for nobody else's. Now every check the fleet runs — at
launch, when a host is added, when a tunnel comes back up after failing — judges
the node's hooks by this same rule (`HookRepair`, shared with the local installer)
and rewrites them when they are stale, through the scripts that already make a
dated backup and refuse to write over a file that changed. And "ours" includes the
script path the project had before it was renamed: found on the node this panel
watches on 20 September 2026, nine command hooks under `.clawd-light`, alive and
posting through the tunnel with the old host header, that a rule knowing only the
current name read as *nothing installed*. Every node set up before the rename is
in that state, and so is every Mac that upgraded across it without reinstalling;
the migration removes those registrations as it writes the current ones, and the
event added since comes along.

**A near miss, caught by a domain case.** The message listener was detected with
`isInstalled`, which also claims the native hooks — so every native installation
read as having delivery on, and the repair would have registered the mailbox for
people who had never turned it on: the one feature that lets a process on the
machine start a turn in the person's voice (D15). Detection is by exact command
path now, and the case that found it stays as the regression.

**Verified without touching the node.** A domain case rehearses the whole remote
repair through the real Python scripts against a home laid out like the node —
inspect, judge, merge, apply, inspect again — and `lampboard remote check`, which
is read-only, reports the verdict the panel will act on. The write happens at the
panel's next connection.

## D49 · Native hooks are a capability read from Claude Code, not assumed

**Decided.** Before writing an `http` hook the installer reads which Claude Code
is installed — the native installer's `~/.local/bin/claude` link is named after
its version, and `claude --version`, run with a deadline from the places a binary
lives, is the fallback — and below **2.1.63**, the release whose changelog added
the type, every event goes on the script instead. Locally, in the launch repair,
and on a node, where the inspection reports the version and the same rule decides.
`install-hooks`, `status` and `remote check` say what was found and what it meant.

**Why.** The migration to native hooks was measured on 2.1.268 and shipped in
0.4.0 without asking what version anybody else had. On an older Claude Code the
`http` entries are unknown to it, and the panel hears at best the three events
that still run the script: a column gone quiet for every person pinned on an old
release, with nothing anywhere to say why. "Claude Code updates itself" is true
and is not a reason to write a configuration a copy cannot run.

**Unknown fails open.** A version that cannot be read is taken as current. The
people on an old release are few; the people whose `claude` sits somewhere the
reader did not look would be everybody else, and a rule that failed closed would
put all of them back on a process per event for the sake of a lookup. `status`
says "not found, taken as current" in those words, so the assumption is visible.

**Not measured.** What an older Claude Code does with an entry of a type it does
not know — ignore it, or refuse the whole file — was not observed; no such binary
was at hand. The rule does not depend on the answer: either way those events do
not arrive, and either way the script does.

## D50 · The update check follows a redirect, not the API

**Decided.** The check sends a `HEAD` to the address that never changes,
`…/releases/latest/download/LampBoard.dmg`, with redirects **not** followed, and
reads the newest release's version out of the `Location` GitHub answers with. The
target has to sit under this project's own download prefix or the answer is
refused; a version that cannot be read is no offer. The REST API is asked only
when no redirect came back at all — never when one came back and was refused.

**Why.** The API answers anonymous callers sixty times an hour **per public
address**, and its own headers say so: `x-ratelimit-limit: 60`. An office sits
behind one address, so every panel in it and every other tool asking GitHub
without a token — Homebrew, editor extensions, other updaters — spends the same
sixty. On 21 September 2026 the colleagues behind one router read "GitHub is
rate-limiting anonymous requests: try again later" while the person on another
network was offered the update, and the sentence was true, useless, and pointed at
the wrong cause: nobody was asking too often, everybody was asking from the same
place. The download address carries no such quota — it is what the site's button
and every fleet manager already poll — and the version it redirects to is the same
fact the API would have stated.

**What stays.** The pinning: a redirect anywhere but under
`github.com/marmyx77/lampboard/releases/download/` is refused, as an API asset
pointing elsewhere was. Drafts and pre-releases need no rule here, because
GitHub's `latest` skips both by definition. And the API parser stays, as the
fallback, because a corporate proxy that swallows redirects is a thing that
exists.

**Discarded.** A token in the app to raise the quota: a secret shipped to every
Mac is not a secret. Asking the site instead of GitHub: the site is stamped from
GitHub and would only add a hop to the same fact, and D42 already says the
published address is the one that never changes.

## D51 · A remote row is homed on the node's window, not on the hook's `cwd`

**Decided.** The probe that reads a node's live sessions also reads its editor
lock files — `~/.claude/ide/*.lock`, written there by the Remote-SSH extension,
judged alive there because the pid means nothing anywhere else — and a remote
row's folder is the window whose folder contains the session's `cwd`, resolved by
the same function that resolves a local row against this Mac's locks. Failing a
window, the folder the session's own file names, written once at start (wherever
the `cwd` went since, D183); failing that, the `cwd`, which is what every remote
row had before. A row that spoke
before its host had ever answered is **moved** when the answer comes, colour and
history untouched.

**Why.** A hook's `cwd` follows every `cd` the session makes. Found on 21
September 2026: a session started in `simlab` whose Claude had stepped into
`simlab/experiment` reported the second in every hook, the row was called
"experiment", the window was called `simlab [SSH: devmachine]`, and the
click found nothing to raise. The session beside it worked because it had never
left its root. Locally this never showed, because the local resolver has always
folded a `cwd` into the window that contains it; remotely there was nothing to
fold it into, and the row took whatever the last hook said.

**Why the node's locks and not a guess.** The name the click needs is the one in
the window's title, and the window's folder is the one fact the extension writes
down. Trimming the `cwd` to some ancestor would be a guess about how deep a
project is; the lock file is the answer. It is also the same evidence, read the
same way, as on this Mac (D37: a workspace is a machine and a path).

**Visible.** `lampboard remote check <host>` prints the editor windows the probe
sees over there, so a row named after a subfolder can be read against the list.

## D52 · The credential is read through the tool that writes it

**Decided.** The allowance reader gets Claude Code's access token by running
`/usr/bin/security find-generic-password` and parsing what it prints, not by
calling the Security framework from this process.

**Why.** The first version called `SecItemCopyMatching`, and macOS put up
"LampBoard wants to access the key 'Claude Code-credentials'" — with a password
field — at every launch. *Allow* covers the running process only. *Always Allow*
adds the application **at its path** to the item's access list: pressed on the
build in `dist/`, it did nothing for the copy in `/Applications`, and a person who
updated four times in one day saw the dialog four times, each time for the same
feature. Read on 22 September 2026 with `security dump-keychain -a`: the item's
decrypt entry trusts exactly two programs — `/usr/bin/security`, because Claude
Code writes the item through it, and whichever copy of this app somebody had once
pressed *Always* for — plus a partition entry for Apple's tools. The tool is
trusted for as long as Claude Code keeps writing through it, whatever this app is
called, wherever it lives, whichever version it is; a read through it asks nobody
anything, and needs nobody to press *Always*.

**What it does not change.** The token is still borrowed and never renewed (D46);
the parser still reads the access token and nothing else out of the blob; the
strip still goes quiet on a 401 rather than minting anything. One process spawn
per read, every two and a half minutes while the switch is on, is the price, and it
is the same tool Claude Code itself spawns for the same purpose.

**Corrects D46.** That entry said the item carried no access-control list and that
an ad-hoc binary read it with no consent dialog. Either the measurement went
through `security` without anybody noticing, or it was wrong. It was believed for
two days and cost a dialog per launch to everybody who turned the strip on.

## D53 · The application's accounts are read from the processes that spend them

**Decided.** Besides the keychain on this Mac and the credentials file on each
node, the allowance strip reads the accounts the Claude application runs Claude
Code as. It finds them in the environment of the running Claude Code processes —
`CLAUDE_CODE_OAUTH_TOKEN`, on processes carrying `CLAUDE_CODE_ENTRYPOINT` — on this
Mac through `ps -Eww`, and on each node, on the node, through `/proc/<pid>/environ`.
For each account it asks the usage endpoint and the profile endpoint, which names
the account, and draws one line like any other.

**Why.** The application signs the Claude Code it starts in as **its own**
account, and hands the credential over in the environment and nowhere else.
Measured on 26 September 2026: the application's sessions ran over ssh on the node
as a Team account, the node's credentials file held a different one, and the
strip drew that one and nothing of the account actually being spent that morning.
The processes are the only place that account exists outside the application's
own encrypted store — and reading that store would mean decrypting another
application's secrets with a key whose keychain entry trusts only that
application, which is the dialog of D52 again and a line this panel does not
cross.

**The boundaries.** Only processes of the same user, which is all the operating
system shows anyway; only Claude Code's, so that a token some other program
happens to carry is never asked about; each account once; at most four. The token
is borrowed exactly as in D46: read at each poll, used for two GETs, never kept,
never renewed — and there is no refresh token in that environment to be tempted
by. On a node the request is made there and only the answer crosses the tunnel,
as for the node's own account. No application session running means nothing
found and nothing said.

**Also.** The node's script now hands every token to curl on its standard input
(`--header @-`) instead of its command line: an argument is readable by every user
of a machine, an input is not. That was true of the node's own token before this
change as well.

## D54 · One answer per account, and a 429 keeps what was read

**Decided.** Every account is asked about once a round, and only until one of its
tokens answers: this Mac is asked first, then the application's sessions here,
then each node is told which accounts are already in hand and skips them — its own
sign-in and any hosted token of an account that has answered. A token that is
**refused** does not count, and the next token of the same account is tried. The
account a hosted token belongs to is asked once and remembered, on the Mac in
memory and on a node in `~/.cache/lampboard/accounts.json`, both keyed by a hash of
the token and never by the token.

When anything is answered 429 the strip keeps the last reading of each account on
screen, with its own age, for up to half an hour, and the next ask waits twice as
long as the last, up to twenty minutes. The first ordinary answer restores the
ordinary interval.

**Why.** Measured on 29 September 2026: the node was signed in on its command line
as the same account the application's sessions ran as there, so each round asked
for it twice, and the usage endpoint — asked as well by Claude Code itself and by
the application — answered 429. The strip then went empty and said so, throwing
away a reading two minutes old to show nothing. The same morning showed that the
limit is kept **per token**: the node's own token, which its Claude Code sessions
ask with, was refused while the application's token for the same account was
answered — hence "until one answers" rather than "once".

**Also.** The ssh runner learnt that ssh had exited from `waitUntilExit()` on a
global-queue thread, after reading both pipes to end-of-file. It hung there for the
full fifteen-second deadline on a process that had finished in one second, about
every other time and more often the larger the answer — so the node's allowance
line, and potentially its sessions, went missing without a word. The exit is now
learnt from a termination handler set before the launch, in the ssh runner and in
`Command.run` alike.

## D55 · A window opened through a link hosts the sessions under its target

**Decided.** When the local editor windows are read, each folder is also resolved
on disk (`realpath`), and a session whose `cwd` falls under either spelling belongs
to that window. The row keeps the window's spelling.

**Why.** The window's folders are what the editor was asked to open, and a folder
opened through a symbolic link keeps the link's name; the session's `cwd` is the
process's working directory, which the kernel hands back resolved. Measured on 29
September 2026: a window on `~/Development/livenotes`, a link to
`~/Development/voicedesk`, hosted a session reporting `voicedesk`. Nothing matched, the
session fell back to being a terminal row, and clicking it raised nothing for five
days. The window's spelling is kept because it is the name in the title the click
looks for.

**Cost.** One `realpath` per open folder per window read, done where the windows
are read and not on every signal; the pure resolver compares strings as before.

## D56 · Whose a token is, is asked of the token

**Decided.** The account a line is labelled with — and the account the nodes are
told is already in hand — comes from the profile endpoint, asked with the very
token the figures were asked with, once per token and remembered by a hash of it
(in memory on the Mac, in `~/.cache/lampboard/accounts.json` on a node).
`~/.claude.json` is no longer read for it, on either side.

**Why.** That file names the account of the last sign-in any Claude Code on the
machine went through; the keychain holds the token of whichever sign-in wrote it.
Measured on 30 September 2026: the Mac's file said the organization account, the
keychain's token was the personal one. The strip drew the personal account's
figures under the organization's address — identical to the node's line, which was
really the personal account — and told the node it already had the organization's
account, so the node skipped the only tokens that were it: the Claude
application's. A label that can be wrong about which allowance it shows is worse
than no label, and the token cannot be wrong about itself.

**Cost.** One profile request per token, which the application and Claude Code
renew every few hours; nothing per poll.

## D57 · The application's worktree rows are named after their project

**Decided.** A row whose session the Claude application runs inside a linked
worktree reads as the main repository and the worktree, without the worktree's
numeric tail: `Ledger · vigilant-ramanujan`. A name given to the row still wins.
Editor rows are left alone.

**Why.** The application can give each conversation its own worktree, created
under `.claude/worktrees/` with a generated name on a `claude/` branch of the same
name. Named after its folder like every row, the conversation on the `Ledger`
repository read `vigilant-ramanujan-790712` (30 September 2026): a name nobody
chose, saying nothing about the project, and one more of them for every
conversation. The repository name was already known — the card said "a linked
worktree; the name is the main repository's" — it just was not the row's name.
Editor rows keep the folder because their name is the title of the window they
raise, and a row that disagreed with its window would read as a different place.

## D58 · LampMaster notices for free and thinks once an hour

**Decided.** LampBoard gets a director, LampMaster, that reads every session and
suggests at most three things an hour: one session knows what another needs,
something waits or is stuck, two sessions overlap, work is done and can be
closed, a problem was solved before somewhere else. What can be told from data
the panel already has is told by rules, at no cost, and shown at once; a real
model (Opus) reads the whole picture once an hour, through `claude -p` with
everything of the user's own setup switched off. Every suggestion quotes the
picture word for word or is dropped before it is shown. LampMaster proposes; the
user acts.

**Why.** Measured on 4 October 2026 against the sessions of the one person using
it, read-only. A plain `claude -p` asked to answer "ok" wrote **268,908 tokens**
to the cache, nearly all of them the user's MCP connectors; with
`--tools "" --strict-mcp-config --setting-sources "" --disable-slash-commands`,
hooks disabled and no session persistence, the same call costs 689. A whole
round over eight conversations was then about 7,000 tokens and 17 seconds with
Opus, and it found what no single session can see: a build waiting for an
"install" for 106 minutes, while another session showed the old version still
running and a third had merged work the build had to contain. Sonnet found the
first and missed the connection. Without the hooks switched off the round would
have shown up as a session in the panel itself.

The validator is there because the prototype's best property — it invented
nothing — was a hope; here it is a check.

## D59 · The round reads its frame from standard input, and skips for free

**Decided.** The round's frame goes to `claude -p` on standard input; the command
line holds only what is the same for every user. Before any token is spent the
round is skipped when LampMaster is switched off, when no session is worth a
look, when the frame says what it said at the last round, and when the day's
200,000 tokens are spent — in that order. A round that failed counts as a run.

**Why.** The frame carries pieces of the user's conversations, and the arguments
of a process can be read by any other process on the Mac with `ps`; standard
input cannot. The prototype passed the frame as an argument, which was fine for
one person reading their own sessions and is not for an application. Measured on
4 October 2026 on the test Mac, the exact arguments of `LampMasterCommand` with
the frame piped in: answer in the schema, 1.9 s, 1,483 tokens, two turns.

The digest that decides "unchanged" leaves out the minutes since each session's
last activity: they change every minute and say nothing new until a threshold is
crossed, and then a signal appears, which the digest does include. Without that,
a quiet evening would buy twelve identical answers. A failed round counts as a
run because otherwise a broken `claude` — logged out, an unknown flag — would be
called again at every tick of the timer.

## D60 · LampMaster is off until it is switched on

**Decided.** LampMaster's round does not run until the user switches it on. Once
on, it looks at this Mac's Claude Code conversations — the panel's rows and the
transcripts closed in the last week — every hour, and at nothing else until the
nodes' stage. Its state and a request for a round are on the local server, behind
the token; the request answers at once and the round runs on its own, one at a
time.

**Why.** A round sends pieces of the user's conversations to Anthropic and spends
their allowance. The allowance strip set the rule for that kind of feature: a
thing that reaches the network on the user's behalf is a choice made once, with
the sentence that says what it does, not a default discovered on a bill. The one
person using LampBoard today asked for LampMaster at once, and switching it on is
one click.

The request answers 202 rather than waiting because a round may take two minutes,
and a connection held that long is one more way to tie up the server that the
hooks post to. The fake `claude` of the end-to-end suite is looked for only in the
fake home: a test that forgot to write it must fail, not spend the real one.

Two rounds asked for in so many words are at least two minutes apart, and a
request while a round runs is refused with a 409: anything holding the token
could otherwise ask in a loop and, while the sessions kept changing, spend the
day's ceiling in a minute. A second "too soon" in a row is not even written down.

`claude` is looked for first in `~/.local/bin`, a folder the user can write,
because that is where Claude Code's own installer puts it. A security review
asked for a signature check before handing it the frame; it is not done, because
the installation through npm is a script with no signature to check, and because
a process able to plant a file there runs as the user and can read every
transcript directly — the frame would tell it nothing it could not read.

## D61 · LampMaster's cards open in a window, and act only as a row would

**Decided.** The panel gets one line for LampMaster while it is switched on; the
cards open in a window of their own. A card's action is carried out by what the
rows already do — raise a session, end its process after the same confirmation,
take its row off — and asking or replying copies the text and opens the session
rather than writing into it.

**Why.** The panel's height is a formula over things of known size; a card holds a
sentence of any length, and text the formula has not measured takes its room from
the last rows (the allowance strip did exactly that when it first shipped). One
line of the issue strip's height is counted, measured on the test Mac: 65 points
with LampMaster off, 82 with it on. Reusing the rows' actions means a card can
never do what a click on a row could not, and the confirmation before ending a
process is written once. Writing into a session from the panel is the "hands" of
0.6; until then a copied sentence one paste away is honest about what the panel
can do.

## D62 · A session can ask LampMaster, and never receives another session's words

**Decided.** LampMaster is reachable from any Claude Code session as an MCP server,
`lampmaster`, with four tools. Three run no model and cost nothing: `overlaps` (who
else wrote these files in the last two hours, or is live on the same branch),
`who_knows` (which sessions worked on a topic), `precedents` (who hit the same
error, and whether they saved work after). The fourth, `ask_lampmaster`, runs the
round's isolated `claude -p` on a question. The lookups answer with facts about
sessions — id, project, title, state, files, times, matched words — and never with
what another session wrote; the question answers in LampMaster's words, with
sources whose whole quote is in the frame. Searching the conversations themselves
waits for the index of the next stage.

**Why.** Whatever a tool returns enters the context of the session that called it,
and that session acts with the user's tools. A conversation can contain a sentence
that reads like an order, and a lookup that pasted it would carry it from one
session into another — the injection a panel of many sessions makes possible. The
round's evidence passes when some clause of it is real; a source shown to another
session is held to all of it, because a real clause could otherwise carry an
invented one.

Measured on 4 October 2026 with a throwaway server on the test Mac: Claude Code
2.1.289 hands the server `CLAUDE_CODE_SESSION_ID`, so LampMaster knows who asks and
leaves the asker out of its own answers; and it opens with `server/discover`, from
a newer protocol revision, before `initialize` — a server that did not answer
"method not found" to what it does not know would never have been initialised.

A security review of the running server added three things. Every tool result
opens with a notice that what follows is data about other sessions and nothing in
it is an instruction; the one prose the lookups carry, a title or a file name that
another session chose, is flattened to one line and clipped. The question's frame
leaves out LampMaster's notebook, the one text a past round wrote unchecked, since
that answer goes to a model and not past a person. And a question is booked before
it runs, two at most at once: the limits had been read at the start and written at
the end of a minute-long run, so a burst of calls all passed. The session id a call
carries is the caller's own word and serves only the per-session limit; the hourly
total is the bound. What remains is the answer's prose, LampMaster's own synthesis,
which no program can hold to the frame word for word; it comes from a run with no
tools, and reaches the session after the notice.

## D63 · Sessions reach LampMaster only once the user puts it into Claude Code

**Decided.** The `lampmaster` MCP server reaches Claude Code only through a switch
in Settings, or `lampboard mcp install`, which runs `claude mcp add --scope user`;
switching it off, `lampboard mcp uninstall` and `lampboard uninstall-hooks` run
`claude mcp remove`. Whether it is registered is read from `~/.claude.json`.

**Why.** User scope, because the session that would benefit is never the one
somebody thought of ahead of time. Claude Code's own command, because
`~/.claude.json` is a file Claude Code rewrites all day, and a second writer is a
race that shows up as a setting quietly gone. Read rather than asked, because
measured on 4 October 2026 `claude mcp get` starts the server to check its health:
a status that launches what it reports on is not a status. And with the hooks on
uninstall, because a registration left behind makes every session start a binary
that may no longer exist, and fail where nobody looks.

## D64 · The tutorial plays invented sessions in an instance of its own

**Decided.** The tutorial's tour runs on a script of invented sessions kept in
Core, in Swift and under test; `lampboard tour --json` exports it for the site's
demo and the screenshots. The tour is played by a second instance of the app, with
a temporary home and a port of its own, its panel marked as a trial; the script's
beats reach it as hook payloads, through the same server and reducer as real ones.
A step moves on with its gesture, and a step whose feature this version lacks is
not shown.

**Why.** The script is the one thing shown on screens, in screenshots and on the
site, so it is the one place demo data may live, and the check that it holds
nothing real runs with the tests. A second instance is the arrangement
`make-screenshots.sh` already proved: invented sessions cannot mix with real ones,
because they never share a process, a home or a port, and every colour the tour
shows is one the panel really produces. Mixing them in the real panel would have
needed a switch between two stores at the heart of the app, and one forgotten
branch would show a real session in a screenshot meant for the public.

The tour's progress is kept by step id in a domain of its own, apart from the
trial's, because every trial starts on a fresh home and somebody who stopped at step
three should find step three. In a trial, opening a row only marks it seen: an
invented folder has no editor, and reaching for one raised a modal warning that,
measured on the test Mac, also held off the trial's quit.

## D65 · The companion mod reports figures; the colours stay with the hooks

**Decided.** The companion mod (`lampboard@lampboard`) posts to `POST /mod` what
only the session knows: its context as Claude Code counts it, what it has cost,
the account's rate-limit windows, where it draws, and why it ended. It does not
post the turns that move a row's colour; the hooks keep doing that, on every
version and surface, with or without the mod. A context figure the mod reported is
never replaced by one read from the transcript.

**Why.** The hooks are measured on every Claude Code version back to the ones the
nodes still run, on the terminal, the editor and the application; the mod exists
from 2.1.287. With both posting a `Stop`, the panel would receive one fact twice,
from two processes, in either order, and every rule about when a status changes
would have to be proved again against duplicates. Kept apart, a row reads the same
whether its session has the mod or not, and the mod adds only what nobody else
could: the session's own count, against which the transcript's sum is a floor or a
guess at the window.

## D66 · The app carries the mod and installs it from a folder of its own

**Decided.** The companion mod's files are compiled into the app (`ModFiles`),
and `lampboard mod install` writes them to `~/.lampboard/mod-marketplace` and hands
that folder to Claude Code's own `claude plugin marketplace add` and `claude plugin
install --scope user`. `uninstall` and `uninstall-hooks` take out the plugin and
the marketplace both. At launch an installed mod of another version than the one
carried is replaced. The same files sit in the repository, which is therefore a
marketplace as well, and a test holds the two copies to the same bytes.

**Why.** Pointing Claude Code at the repository on GitHub would install whatever
`main` holds that day, not what this panel reads: the two ends of one wire format
would drift apart with every release. A folder written by the app needs no
network, survives the app being moved (Claude Code remembers the path), and is
what a node will be sent over ssh. Claude Code's own commands, because they write
`~/.claude/settings.json` and records of their own, and a second writer of those is
the race D63 refused. Under `LAMPBOARD_HOME`, `claude` is run with that home as its
`HOME`: measured on the test Mac, `claude plugin` honours `HOME`, and a child
inheriting the real one would install into the real Claude Code from a test.

## D67 · The allowance strip draws the mod's windows, with the request as reserve

**Decided.** The rate-limit windows a session reports through the companion mod
draw this Mac's session and week bars, with or without the allowance switch, when
they are newer than the usage service's answer. They are taken only from sessions
on Claude Code's default configuration: the mod (1.1.0) says whether
`CLAUDE_CONFIG_DIR` is set, never its value. The service's answer, when the switch
is on, still names the account and is the only source of a model's own weekly cap.

**Why.** The session's figures come with every response, cost nothing, need no
borrowed credential and never leave the Mac, which is what the switch exists to
guard; installing the mod was the consent. But a session does not say whose account
it is, and a Mac can run several through `CLAUDE_CONFIG_DIR`, so a window from such
a session could belong to an account other than the one the strip names; those are
left out rather than drawn under the wrong name. Measured on the test Mac on 4
October 2026: a throwaway session's measure carried two windows, and the panel,
with the switch off and no row, grew from 65 to 86 points to draw the bar.

## D68 · The local server refuses what a web page could send

**Decided.** Before any route, the server refuses with 403 a request that carries
an `Origin` header, whatever its value, and one whose `Host` is not `127.0.0.1`,
`localhost` or `[::1]`, with or without a port. A missing `Host` passes. Separately,
a session file whose pid is alive but whose process started at another moment than
the file records is a dead session: the pid was handed to another process.

**Why.** The socket is bound to loopback, so the network cannot reach it, but a page
in a browser on the same Mac can: it can post to `127.0.0.1`, and `/signal` still
takes a signal without a token for hooks installed before tokens existed; or it can
rebind a name it owns to `127.0.0.1` and read the answers. Browsers mark both: they
send `Origin` on every cross-site request that is not a plain read and on every
POST, and a rebound name arrives as the `Host`. No client of ours sends either:
measured on the test Mac, a throwaway Claude Code session's native hooks and the
companion mod all went through, none refused, while a POST carrying `Origin` got
403. What a page can still send without `Origin` is a blind `GET`, and the only
route that answers one without the token, `/health`, says only that LampBoard is
there. The pid check keeps what it cannot disprove — no start in the file, a form it
does not read, a process it cannot ask — and allows two seconds, because a wrong
answer here hides a live row.

## D69 · A stuck session is a mark on a yellow row, not a seventh colour

**Decided.** The companion mod (1.2.0) reports when a tool starts and ends, with
its name and its shell line or file path. A working row whose session has sat on one
tool for fifteen minutes shows `⌛` and how long in place of its duration, and its
card names the tool and the line. The colour stays yellow. A turn that stops
working takes its running tool with it.

**Why.** A seventh state would move through the legend, the reducer, the menu bar,
the notifications and every rule about what a click clears, for a fact that is a
suspicion and not a state: a build or a test suite can honestly run for ten
minutes, and only a person can tell it from a command waiting on input. The colours
come from the hooks (D65), and this keeps them there. Fifteen minutes because the
long honest tools measured here finish well within it; the card says how long
either way. The posts are not awaited, so a tool call never waits on the panel —
measured on the test Mac: a three-second `sleep` reported its start and its end
three seconds apart, and the session's own run was unchanged.

A security review shaped the rest. The line is the first one of the command, cut at
120 characters, with what looks like a secret masked (a variable named like a key or
password, a password in a URL, an Authorization header, `--password`) and bidi and
zero-width characters removed: every command now reaches the panel, not only the
ones waiting for a yes, and the card may be on a shared screen. An "end" that
overtakes its "start" leaves a mark so the late start is ignored; a call from before
the row began working is not this turn's; and `Agent`, which runs as long as its
subagent, is not tracked, or it would read as stuck while hiding the inner tool.

## D70 · A watched command is a row of its own kind

**Decided.** `lampboard watch [--name N] -- <command>` runs the command as its child,
with the terminal's own input and output and its exit code returned, and reports its
start and end to `POST /watch`, behind the token. The row belongs to a third harness,
`command`: yellow while it runs, green on 0, red with `exit` and the code otherwise;
no context ring, no window to open, a click only marks it seen. No hook can claim
that harness, and the switch that hides terminal sessions does not hide it.

**Why.** A build or a deploy is waited on like a session, and the panel is where
waiting is looked at. Its own harness, because every rule about a session — a
transcript to read, a context to measure, a window to raise, a permission to wait
for — is false for a command, and `Harness` is where the app says what a row cannot
do. Behind the token, because it is the one route besides `/signal` that creates a
row, and `/signal` is kept open only for hooks older than tokens. On the test Mac a
failing, a succeeding and a running command drew the three rows; the first try
showed none, because the sweep that forgets terminal sessions took them too.

A security review added the bounds: the folder must exist and be a directory, with
no control or bidi character, since its glyph opens it; at most twenty command rows,
the oldest finished one making room; a running command is never pruned; the default
name is the program's, never its arguments; SIGTERM and SIGHUP reach the command and
its end is still reported; and a click on a project row whose most urgent member is
a command goes to the project's first real session.

## D71 · `/lampmaster` answers the person, not the model

**Decided.** The companion mod, from 1.3.0, registers `/lampmaster <question>` in
each session. The question goes to `POST /lampmaster/tool` as an `ask_lampmaster`
call, with the session's id and folder, behind the token; LampBoard answers it with
the same switch, limits, cache and daily ceiling as the MCP tool (D62). The answer
is printed as the command's output and nothing is left in the model's context. The
command is `immediate`: it runs while a turn is still going. With the panel closed
or LampMaster switched off, it prints why, in one line.

**Why.** The MCP server already lets a session's model ask; the command is for the
person, who often wants to know what another session did without spending a turn of
this one on it. One route for both, so a question counts against the same limits
whichever door it came through. Not in the model's context, because the answer is
made of other sessions' work: whether this session should act on it is the person's
call, and a hidden note would carry one session's words into another's prompt. On
the test Mac a throwaway session asked who renamed an endpoint and got the invented
session that did it, with its source, in 6 seconds and 1,911 tokens of LampMaster's
run; the same command with LampMaster off, with no question and with the panel
closed printed the reason, and the session spent no turn on any of them.

A security review asked for the terminal: every field of an answer, the sources'
quotes and the suggested question included, now reaches it flat and without control
characters, since another session's transcript could have put an escape sequence
there; the question to forward is cut to 200 characters and quoted; and the mod
strips control characters again and cuts the answer to 4,000 characters, trusting
nothing that answered on the port.

## D72 · A failure repeated, or a turn stuck, brings LampMaster's round now

**Decided.** Besides the hourly round, LampMaster runs a quick one when its frame
holds an urgent pair — a session and a repeated failure, or a session stuck in a
turn — that the last round to reach `claude` did not see. Ten minutes at least after
any round, six a day at most, inside the same daily ceiling and behind the same
switch. It is looked for after a turn ends, after a tool fails (the `Stop`,
`StopFailure` and `PostToolUseFailure` hooks, and the mod's end of a tool), at most
once a minute, and on the five-minute tick, since a stuck session sends nothing. A
look that finds nothing new writes nothing. The round records the pairs it saw.
The quick round runs Sonnet, whatever the hourly round is set to.

**Why.** A session repeating a failure is spending its owner's time and allowance
now, and the hour is when another session's fix stops mattering; a stuck turn is the
same. The other signals keep: a full context already shows on the row's ring and
its remedy needs no model, overlaps and finished work are as true in an hour.
Sonnet, though the plan said a small model: on the test Mac, on one frame of two
invented sessions, Haiku took 36 to 56 seconds — 5,600 tokens of thinking before its
first word — for 0.020 to 0.037 dollars, and Sonnet 6.5 seconds for 0.016. Each
Haiku answer was right: the session that had fixed the same missing script, offered
as a precedent to the one failing on it. A minute is too late for a quick round.

A code review asked for three things, all done: a look shows LampMaster as running
only once it decides to run, since every turn's end flickered the line and turned
a request away as busy; the one-a-minute allowance is spent only by a look that
starts; and a round written before quick rounds counts as having seen what is urgent
now, so an update does not buy a round. Accepted: each look reads the transcripts,
at most once a minute and on the five-minute tick, tokens never.

## D73 · The panel acts on sessions, and every act is a click

**Decided.** From 0.6 the panel does not only show and raise sessions: it answers
a permission (Allow, Deny), answers a question, sends a message, and puts one
session's question to another. Every one of these is a click by the user on
something the panel shows; nothing writes into a session on its own, LampMaster
included, whose cards copy a question and open the session rather than send it
(D61). Each capability that can start
a turn in the user's name is off until switched on, and says what it does before it
is, as the composer's dialog already does (D15).

**Why now, when N7 said no.** N7 recorded that a running session could not be
written to: the editor's deep link refuses a prompt to an open panel, and that is
still true. Two doors have opened since, both Claude Code's own. Every session of
Claude Code 2.1.224 or later has a message box — a socket named in
`CLAUDE_CODE_MESSAGING_SOCKET`, with its token — which throwaway sessions in tmux
accepted from outside, and through which a question went from one session to
another and its answer came back in 14 seconds (4 October 2026). And mods (2.1.287) can decide a permission before Claude Code
asks for it, through `tool.check`; that one is **not yet tried**, and is measured
before anything is built on it. The composer of D15 stays as the fallback for sessions without
either.

**Why it matters more than it looks.** A click on a session of the Claude
application raises the application, where the conversation is (D36), not the
conversation itself; a link to the exact conversation is still unverified. For those sessions, and for any session on
another machine, acting from the panel is the only way to act without hunting for
the window. The person approved the direction on 4 October 2026 — "everything else is
great and should be done" — with the standing rule that no message reaches a real
session of theirs without their yes.

**What stays as it was.** The chat window reads everything whether or not anything
is switched on. A session with its own panel open in an editor is still not typed
into through the editor (N7).

## D74 · What waits for you is a queue, and a card waits 600 ms before it can be answered

**Decided.** Above the rows, the panel will show what needs you as cards in one
queue: permissions, then questions, then turns stuck on one tool, failed turns,
answers to read, and LampMaster's suggestion last — always last and only one, with
a count of the others. Within a kind, the older first. Answers to read stand one
card each up to two; three or more are one card, since a pile of green is one thing
to do. A watched command that succeeded is not something to read. Each card's
buttons are armed 600 ms after it appears. The queue is worked from the keyboard:
`J` and `K`, `O` to open, `E` to mark read what there is to read — never a permission
or a question, which `E` would leave unanswered.

**Why.** The column answers "which session", and with two dozen of them the answer
is a scan. The queue answers "what next", in the order that costs the least waiting:
what stops work before what can wait. The delay is for the one accident a queue
invites — a card that appears under the pointer the instant before a click meant for
something else. The keys that answer a permission, a question or a reply exist from
the start and do nothing until the panel can act in a session (D73), so the layout
the hands learn does not change under them later.

A code review moved two things: the queue reads the state the row **shows**, since
a parent with a subagent alive is blue whatever it said last; and a card is armed
from when the queue first shows it as it is, with an ask's words in its id, since a
second permission in the same turn otherwise inherited the first one's armed
buttons. Only an ask that leaves unanswered by the panel says "resolved elsewhere".

## D75 · The queue takes keys only while the panel holds the keyboard

**Decided.** The queue's keys — `J`, `K`, `O`, `E`, and the ones still inert —
act only while the panel is the key window, which it becomes when it is clicked and
never on its own. A local key monitor reads them then and lets every other key pass.
The selected card is outlined only in that state; it starts on the most urgent card
each time the panel takes the keyboard, stays there as newer cards land until `J`
or `K` moves it, and from then on follows the card that was chosen. A key that will
answer a permission beeps rather than doing nothing in silence.

**Why.** The panel exists beside the editor somebody is typing in, and a panel that
read keys it was not given would put a stray `e` into a session as easily as it
would mark one read. Clicking it is already how it becomes key (it is a
non-activating panel, so the editor's app stays active), so the gesture that says
"I am looking at this now" is the one that hands it the keyboard. An outline drawn
without the keyboard promised that a key would act, and on the test Mac the trial
panel, key from its launch, showed the outline on the last card to arrive rather
than the first. Not verified on screen: the keys themselves, which need a click and
key presses that ssh cannot send on the test Mac; they are held by the tests of
`WaitingQueue.Cursor`.

A code review found the keys acting in the narrow panel, where the queue is not
drawn — an `e` would have marked read an answer nobody could see — so the keys now
need the wide panel as well as the keyboard. It also found the height two points
short when the «more» line shows, a card left looking unarmed after it had armed,
and a resolved card cleared early by an older timer; all fixed. A stuck turn has no
event to announce it, so the queue also looks every thirty seconds.

## D76 · A row says what its session is doing, on a second line

**Decided.** In the wide panel every row has two lines: the name and its time, and
under them one phrase about now — what an amber row asks, the tool a yellow one is
on (and past fifteen minutes on one, that it may be stuck), why a red one died, the
first line of the answer a green one holds, what keeps a blue one waiting, and at
rest only the agent. A session on another machine says the machine first. Rows are
36 points rather than 24 there; the narrow panel is unchanged.

**Why.** The column answered "which session" and left "doing what" to a hover, one
row at a time; with a dozen projects that is a dozen hovers. The phrase is the card's
most useful field, said where the eye already is. It costs height, twelve points a
row, and that is the trade the UX accepted: a panel a third taller that can be read
without touching it. The phrase repeats what a queue card says for the rows that
are in the queue, deliberately — the queue is the order to act in, the column is
where everything is.

A code review asked for the screen reader: the row is one sentence — name, how many
conversations, state, activity, context — with expanded or collapsed as its value,
and what its hidden children did is offered as actions (open, move up and down, show
in Finder). It also found an answer opening with a blank line leaving the line
empty, and a tab gluing two words; both fixed, with `+N` for a project of several.

## D77 · The bar answers ⌘K inside the panel; a global shortcut is the user's to choose

**Decided.** The wide panel gets one box at its top (UX §2) that finds a live
session by name or by what it is doing, runs one of the panel's actions, or puts a
`?question` to LampMaster. Inside the panel, `⌘K` focuses it. A shortcut that
reaches it from any application exists, and is **off** until somebody picks one in
Settings from a short list.

**Why off.** The UX asked for `⌘K` everywhere, and `⌘K` everywhere would take
every chord VS Code begins with it — `⌘K ⌘S`, `⌘K ⌘0` and the rest — from the editor
the panel exists beside, silently, the moment the app is updated. A global
shortcut is a claim on the whole Mac; like the features of D8 that ask for
something, it starts off and is asked for.

**At rest a button, not a field.** The first version drew a text field, and the
test Mac showed why not: a field takes the keyboard by itself the moment the panel
becomes key, so every key the queue answers to would have typed into it instead,
and its results repeated the queue below. So the bar is a button saying `⌘K` until
it is clicked or `⌘K` is pressed, results appear only once something is typed, and
an emptied field closes when it loses the keyboard. The global shortcut is the next
step.

A code review found the panel keeping the results' room after the text was erased,
and a LampMaster answer landing under a bar already closed, or under a question
already changed; the bar now asks the panel to remeasure on every change that can
move its height, and an answer is dropped unless its bar is still open on its
question. `⌘K` in an open bar gives its field the keyboard back, and a session's
title reaches the results as one clean line.

**The shortcut from anywhere, built.** Settings offers off, `⌥⌘K` and `⌃⌘K`, each
registered through Carbon's hot keys, which need no permission — a global key
monitor would need Accessibility and would see every key typed on the Mac. Pressed,
it brings the panel up holding the keyboard with the bar open, without activating
the app. On the test Mac both combinations registered; the press itself was not
tried, since ssh cannot press keys there.

## D78 · The panel is 340 points wide, the column 44, and it grows toward the middle

**Decided.** The wide panel goes from 240 points to 340, and the narrow one from 35
to 44 — the widths the UX settled on for the Panel and the Column (§1). A width
change keeps the edge nearest the side of the screen where it is: a panel kept on
the right half grows to the left, toward the middle, instead of off the screen and
back by the clamp.

**Why.** The second line of a row (D76) and the bar (D77) are sentences, and at
240 points a sentence was three words and an ellipsis; at 340 the answer a session
holds fits whole, as the test Mac's picture shows. It costs a hundred points of
screen beside the editor, which is the trade the UX made for a panel that can be
read without hovering. The Plancia, at 780, is the next step and comes only when
asked for.

## D79 · The Plancia opens a session beside the list, and Esc only closes it

**Decided.** A session opens in the Plancia from its row's menu (*Open in the
Plancia*) or with `⌘⇧L`, which steps through the depths of the UX — column, panel,
the Plancia on the most urgent session, the column again. The panel widens to 780
points toward the middle of the screen and the conversation sits on that side of
the list: the chat window's own view, so the reader, and the composer when sending
is on, are the ones that already exist (D15). It closes with its button, with
`Esc`, or by itself after four seconds with the pointer elsewhere, nothing waiting
and no pin.

**Why `Esc` only closes it.** The UX had `Esc` step down a level each time, panel
to column included. A key people press to dismiss things should not narrow the
panel they keep beside their work, so `Esc` leaves the Plancia and stops there;
`⌘⇧L` is the way down to the column.

**Found while building it.** A LampMaster card names its sessions by their first
eight characters, and every place that opened a session looked them up as whole
ids: opening a LampMaster card from the queue had done nothing since 0.6's queue.
The state now finds a session by those eight characters when they name one only.

A code review found the queue's single keys reading letters typed in the Plancia's
composer — `a` in "ask" would have allowed a waiting permission — and `Esc` there
throwing the draft away: no single key is taken while a text view has the keyboard.
It also found the Plancia staying open on a session that had ended, the side it
opens on able to flip once the panel was wide, and the chat window and the Plancia
taking the same session's mailbox marker from each other; the Plancia now closes
with its session, keeps the side it chose, and the marker goes only when the last
view holding it lets go.

**Its tabs.** Beside Thread, the Plancia has Activity — each tool the session ran
and how long it took, each turn and what it alone cost — and Cost — its context,
the total the mod reported, the recent turns. Both come from the companion mod and
the hooks, folded per session in memory; without the mod they say so rather than
showing zeros.

## D80 · A permission waits 55 seconds for the panel, then goes back to its dialog

**Decided.** When the panel answers permissions (D73, switched on by the user), the
companion mod asks it only about calls Claude Code would put to its dialog — the
engine's own verdict is `ask` — and waits for an answer. The panel has 55 seconds;
past them, and whenever an ask is malformed, one too many (eight waiting at once),
or already being asked, the answer is `ask`, and the session shows the dialog it
would have shown anyway. An answer counts once.

**Why these numbers, and why only `ask`.** Measured on the test Mac with throwaway
sessions (5 October 2026): a mod's `tool.check` may wait on the panel for about a
minute — at 20 seconds its `deny` held, at 65 the command ran on the engine's own
verdict — and a mod answering `ask` in an interactive session brings back the
ordinary "Do you want to proceed?" dialog. A mod can also overturn the engine's
verdict either way, which is why it asks only where the engine would have asked:
the panel answers what the person would have been asked, and nothing else.

**The door, built and tried.** The mod, 1.4.0, adds `tool.check`: for a real call
the engine would put to its dialog, it asks `POST /check` behind the token, and
returns the panel's `allow` or `deny`, the engine's `ask` for anything else. The
panel holds the asking connection on its server's concurrent queue; `GET /check`
lists what waits and `POST /check/answer` answers, behind the token too, the door
the queue's keys and a future `lampboard answer` share. Off — the default — every
ask is `ask` at once. On the test Mac, an interactive throwaway session with the
real mod asked to `touch` two files: the one denied through `/check/answer` was
"blocked by your LampBoard plugin hook", the one allowed was created.

**What a security review changed.** A project's settings can set environment
variables for its sessions, and the mod found the panel from `LAMPBOARD_HOME`
when it was set: a cloned repository could point it at a folder of its own, with a
token and a port of its choosing, and a dev server there answering `allow` would
have allowed every call — whatever the switch said, since the switch is the
panel's. Measured on the test Mac: with a project's settings setting both, the mod
read the attacker's `LAMPBOARD_HOME` and the **real** `HOME`. So the mod now finds
the panel from `HOME` alone, for its reports as well as its asks, and a test runs
its sessions with `HOME` set to its fake home. And the token is never sent for an
ask: the mod sends a nonce and an HMAC-SHA256 of it made with the token —
computed by hand from `crypto.subtle.digest`, the one primitive its runtime offers
— and accepts only an answer the panel signed the same way, so a listener without
the token, on a port the panel left, can neither be asked nor answer. Tried again
on the test Mac with the mod installed by LampBoard into a fake home and a hostile
project pointing `LAMPBOARD_HOME` at a listener that always says `allow`: the ask
reached the real panel, its `deny` held, and the listener heard nothing. Asks are
addressed by session and call, and one booked after its connection gave up is
released at once.

**What a second review changed.** The token was still the wrong secret to prove
with: every hook and every report carries it to whatever answers on the port, and
while the panel is away another account on the Mac could listen there, learn it,
and sign `allow` with it. So the proof and the signature use a key of their own,
`~/.lampboard/check-key` (`0600`, written at launch like the token), which the mod
reads and sends to nobody. The token proves nothing at `/check`, and the E2E
suite asks with it to see so. A call id already waiting under one session no
longer stops the same id from another; and a connection that gave up withdraws
only its own booking, never another's for the same call.

**The panel's side (AD3).** An ask the panel holds is a permission card at the
top of "Waiting for you" (D74), with Allow and Deny on it and on `A` and `D`,
inert for the queue's 600 ms like every card; Always stays a beep, since the mod
can say allow and not always. The session's row stays yellow while the panel
holds the ask — no dialog has been shown, so no hook has said otherwise — and the
card is what says that the session waits. A card that leaves because its ask went
back to the dialog, at 55 seconds or given up on, says "Back to the terminal's
dialog" for its moment; one answered from the panel, by a click, a key or
`/check/answer`, leaves without a word. A review asked for four things, all done:
the ask's line is cut in the middle, never at its tail beside Allow, and whole in a
tooltip; a click on the held card does not also open the session, which `O` still
does; an answer to an ask already gone beeps; and Allow and Deny are VoiceOver
actions on the card. The switch lives under the mod in
Settings, off by default, with what it does said above it (D73); a new
installation answers every ask `ask` at once, which the E2E suite checks. Tried
on the test Mac with the trial's invented sessions: the card drawn with its two
buttons, a Deny through `/check/answer` reaching the asker signed, and an ask
left alone going back after 55 seconds with its line.

**What a third review changed.** `GET /check` and `POST /check/answer` were behind
the token, and the token is in every hook — here and, through the tunnel, on every
node — and readable by any process of the user's: one that held it could list
another session's ask and answer it `allow`, with no click. In a real install the
two routes now answer 404; the panel answers in-process, from a click or a key,
which is what D73 promised. They stay for a fake home only (`LAMPBOARD_HOME`), where
the tests and the test Mac's probes answer through them. Never released: 0.5.0 has
no permission door.

## D81 · The composer writes into Claude Code's own message box

**Decided.** A message from the panel's composer — the chat window's and the
Plancia's, behind the same switch as D15 — goes into the session's own message
box when it has one, and through the mailbox of D15 only when it has not. The
box is Claude Code's (2.1.224 and later): each session listens on a socket named
in its file under `~/.claude/sessions/`, and takes a message from whoever holds
the key Claude Code keeps beside that file, `0600`, for that process.

**Measured on the test Mac** (Claude Code 2.1.289, throwaway sessions in tmux, 5
October 2026). An idle session starts a turn on the message at once — about six
seconds to an answer; a busy one takes it into the running turn
(`absorbed_mid_turn`). The socket answers nothing: the transcript is the receipt,
first as a `queue-operation`, then as a user record with `origin` `peer`, `from`
`lampboard`, or, taken mid-turn, as a `queued_command` attachment with the same
origin. Claude Code wraps the message: another session sent it, "not typed by your
user", to be handled within the session's own permission settings, never as an
approval of a pending prompt. A request sent that way — count the files, with a
tool — was done. And end to end, LampBoard's own composer in the Plancia sent one
on the test Mac: the session counted its files, and the Plancia showed the message
as the user's and the answer below it.

**Why this and not only the mailbox.** The mailbox reaches a session only at the
end of a turn, and a dormant one not at all until something wakes it; the box
reaches it now, busy or idle, with no hook of ours and nothing `@internal`.
Claude Code keeps the box's key next to the session file, `0600`, and records
which process wrote each message (`verifiedPeerPid`): anything running under the
user's account could already write there without LampBoard, so the panel adds no
door. Whatever the route, the session acts on the message with every permission
it has — one that runs without asking runs its tools at once — and the switch's
dialog says so.

**How the panel's words are known again.** Every message starts with one line —
"Typed by the user in LampBoard, the panel on this Mac where they watch their
sessions:" — and says it is `from` `lampboard`; the conversation shows it as the
user's only when both are there. Both are the sender's own word: a security
review asked, and the measure agrees — the probe's own script wrote
`from: lampboard` and Claude Code recorded exactly that. A session talking to
another names itself, so its messages show as "a message from another session";
a process of the user's own could claim both, the same account boundary the
mailbox has (D15), and the conversation only shows what it reads, it acts on
nothing.

**Which box.** Read again for every message, and used only when everything about
it holds: the session file named after its pid, a regular file of this user's and
not a link; the process running, this user's, and started when the file says
(`ProcStart`), so a pid handed on after a session died is never written to; the
key a regular file of this user's that nobody else can read, written for that
very process; the socket a socket of this user's. A write to a box that closes
early fails instead of killing the app (`SO_NOSIGPIPE`, the review's one high
finding). A box gone since the window opened sends through the mailbox; a message
the conversation has not shown in a minute stops being "on its way". A session on
another machine keeps the mailbox: its box is there, not here.

**From the bar (SQ3).** `@name message` in the bar (D77) lists each session the
name finds as "Send to …", and `⏎` opens the Plancia on it and sends through its
composer: the same switch, the same box or mailbox, and the message seen arriving.
Switched off, the result says where to switch it on and sends nothing; a session
on another Mac is said as such and sent nothing; a send refused keeps the text in
the bar; and the selection follows its result, so a list reordered by a status
change never turns `⏎` into a send to another session (a review's findings). Tried on the
test Mac by typing into the bar through `--bar-type` (fake home only): the session
answered and the Plancia showed both.

## D82 · A side question to a live session, answered by its mod with a fork

**Decided.** `@name ?question` in the bar asks a session a question without
disturbing it. The panel puts into the session's box (D81) one line — "LampBoard
asks without disturbing [v1 <nonce> <proof>]:" — and the question; the proof is an
HMAC with the permission key of D80 over the nonce, the session and the question.
The companion mod, 1.5.0, takes any message in that shape in `session.receive`
before the session sees it (`{ consumed }`), proven or not, and only when proven
answers it with `$.model.fork` over the session's conversation and posts the reply
to the panel as an `answer` report. The panel offers the question only to sessions
whose mod said `ask` in its `start` report, on this Mac, with sending on (D15,
D81), and shows the answer where LampMaster's answers show; it waits a minute.

**Measured on the test Mac** (Claude Code 2.1.289, 5 October 2026). With a probe
mod, a box message taken in `session.receive` left nothing in the transcript; the
fork answered "BLUE-HERON." from the conversation in about a second and a half,
idle and mid-turn, reading some 33,000 tokens from cache and adding no turn; a
message without the line passed untouched. With LampBoard's own mod installed by
LampBoard into a fake home, `@Blue-heron ?…` typed into the bar through
`--bar-type` came back in two seconds as "BLUE-HERON.", the session's row
unchanged and the question nowhere in its transcript.

**Why taken even when unproven.** A message that starts with that line is never
the session's to read, whether the rest checks out or not — cut, too long, forged: a forged one should not reach the model as a peer's request, and one the
panel sent with a key since rotated should not turn into a turn. Taken and
answered by nobody, it costs the sender a minute's wait. The key stays a same-account
secret, as D80 says: a session's own tools could read it and forge a proven
question to a sibling, which would cost that sibling a fork's tokens and give the
forger nothing, since the answer goes to the panel and is dropped for a nonce it is
not waiting on. The mod asks the port again whether it is LampBoard before posting
an answer, the first post that carries words of a conversation. Each question costs
the account the conversation read from cache, some 33,000 tokens in the measure (a
security review's findings, with the bound counted in UTF-16 units on both sides).

**What it changes in what the mod reads.** Until now the mod read nothing of the
conversation. A fork reads all of it — that is how it answers — but only for a
question the person typed and the panel proved, and only the answer leaves the
session, to `127.0.0.1`. The Settings text says so beside the mod's switch, and
`claude plugin validate` now lists `session.receive` and `$.model.fork`, which the
mod's card reads out. The mod uses the model for nothing else; a test counts its
calls.

**Why not a switchboard between sessions.** The plan had one: a question from one
session to another relayed by the panel. Claude Code 2.1.289 gives every session
`ListAgents` and `SendMessage` of its own (measured), so two sessions on one Mac
already talk without LampBoard; what the panel adds is the person's side question,
and showing those messages in the conversation as another session's (D81).

## D83 · The companion mod on the nodes, through the tunnel

**Decided.** When the mod is on here (D65) and a node's Claude Code is 2.1.287 or
later, installing the hooks on that node installs the mod there too, with the
node's own `claude plugin`, from LampBoard's files written into
`~/.lampboard/mod-marketplace` there; and writes the three files the mod reads in
`~/.lampboard` there, owner-only: this panel's token, the port of the tunnel that
lands on this panel, and the permission key (D80). The node's sessions then report
through the tunnel (D24), and their permissions come to the queue (D80) like a
local session's. The launch brings a node's mod to this app's version, as it does
the hooks' token (D48); uninstalling the hooks takes the mod out, the three files
with it. A node without the mod is not given one at launch: it goes there when the
person installs the hooks.

**Measured on the test VM** (Lima, Debian arm64, Claude Code 2.1.289, 5 October
2026). First by hand (B0): with the three files there and the mod loaded from a
folder, a session's `start` and `measure` came through the tunnel, its permission
ask reached `/check`, and the panel's `deny` held there. Then by LampBoard (B1):
`remote install` printed "mod 1.5.0 installed … reporting through the tunnel", the
node's `claude plugin list` showed it read from that folder, a session started
without any flag reported and asked the same way, and `remote uninstall` left
neither the mod nor the three files.

**What a review changed.** The files written there are marked as the tunnel's
(`tunnel-mod`): a `~/.lampboard` there with a token or a port and no mark is a
LampBoard panel's own — whatever its port number — and is left alone; uninstalling
takes the three files back only when they are marked ours; a failed install takes
the key back too; a `~/.lampboard` other users can write is refused; the script
runs on one deadline inside the one the Mac gives ssh; and the launch brings a
node's mod up to this app's version, never down. The key is one for the Mac and
every node: whoever holds it on a node can forge an ask, which shows a card and
whose click goes only back to the forger, or sign an answer to a listener that only
that node's own sessions would reach — no way to the Mac or another node, now that
the answer routes are gone (D80). Keys per node would let a card name the machine an
ask came from; left for later. A tunnel on a connection of its own cannot use a
master the person authenticated by hand (2FA, a bastion): such a host needs key
login straight through, as the probes already did with `BatchMode`.

**What it writes there, and what it refuses.** One script in the shape of the
hooks' (D24): the data as one base64 literal inside the Python, no shell, a
`~/.lampboard` that is a link or another user's refused, every file written through
a fresh name opened `O_EXCL | O_NOFOLLOW` at `0600`. The
permission key goes to a machine the person reaches with their own key login, the
same trust the hooks there already carry the token on.

**Two bugs the test VM found in the tunnel.** Lima's ssh config has `ControlMaster
auto` and `ControlPersist yes`, as many people's do: the tunnel's ssh handed its
forward to a shared master and exited 0, the panel read the tunnel as down while
the forward lived on in the master, and the next try found its own port taken. The
tunnel now keeps a connection of its own (`ControlMaster=no`, `ControlPath=none`).
And a host added with `lampboard remote add` from a terminal is a write by another
process, which raises no `UserDefaults` notification here: its tunnel came up only
when the panel happened to write a preference of its own. The list is now also
read on the remote poll's clock.

**From the bar to a node (B3).** `@name message` and `@name ?question` reach a
session on a node too: a script run there over ssh (`RemotePeerScripts`, in the
shape of the hooks' scripts) finds the session's box on the terms the Mac's own
sender uses — the session file named after its pid, the user's and not a link; the
process running, the user's, and started when the file says; the key private and
written for that process; the socket the user's — and writes to it. A side
question's answer comes back through the tunnel like the node's reports. No Plancia
can show a node's conversation, so the bar says where the message went. Tried on
the test VM: `@lbwork ?…` answered in two seconds through the tunnel with the
question nowhere in the node's transcript, and `@lbwork Reply with exactly the word
MANGO.` was answered "MANGO" there. A review asked for two things, both done: the
key is taken only with a start time that matches, as on the Mac; and a box slow to
close after the message went counts as delivered, so a "not sent" never invites a
second copy.

## D84 · A band above every session's prompt says what waits elsewhere

**Decided.** While another session waits for the person — a permission, a
question, a turn stuck on one tool or failed — the companion mod, 1.6.0, draws one
line above the prompt of every other session: "⚑ LampBoard · 1: docs-site: Bash: npm
publish · 2: …", at most three, the most urgent first, never the session's own. A
digit at an empty prompt opens that session in the panel — its Plancia here, the
session itself on a node. Nothing is answered from the band. It shows only while
something waits, in the terminal and in the Claude app (one chat at a time there,
#99265); VS Code draws nothing a mod draws. A switch under the mod in Settings turns
it off; it is on.

**Measured on the test Mac** (Claude Code 2.1.289, 5 October 2026). A probe mod drew
above the prompt with `ui.render` on `AbovePrompt`, from elements built by
`$.ui.resolve(e)` — an element written by hand is refused, "not held by a plugin"
— redrew on `$.ui.invalidate` from a `setInterval`, which the runtime has, and a
`1` at an empty prompt pressed its button. Then with LampBoard's mod in two
throwaway sessions: while A sat on its permission dialog, B's band read "⚑ LampBoard
· 1: a: waiting for your answer", and a `1` in B brought the panel up on A.

**How it knows.** Every few seconds each interactive session's mod asks
`GET /mod/band`, behind the token, naming itself; the panel answers with its queue's
cards as the queue would draw them now (D74), without that session's, and the mod
redraws only when the answer changed. A press posts `POST /mod/band/open`. What the
band shows is drawn on the screen and never put into the conversation: the model of
one session reads nothing of another's.

**Why no Allow or Deny in the band.** The band lives in the mod, and the mod holds
only the token — which any process of the person's can read. A route that let the
band answer a permission would let any of them answer one with no click, the hole
D80's third review closed. So the band brings the person to the panel, where the
click is theirs.

**What a review changed.** A permission's line that came from a hook was not masked
on its way in, and the band goes to every session: each line is now read the way a
permission card reads one (`ModReport.detail`) — secrets masked, no control, format
or separator character, so no bidi override reorders it — and a session on a node is
told who waits and how ("a permission"), never this Mac's command lines. The band
empties when the panel stops answering, instead of keeping its last items; each
session keeps its own clock and state, stopped when it ends, since one process can
hold several; and the labels share the terminal's width. Measured again in the two
throwaway sessions: the band drawn, the digit opening the panel, and the band's text
in neither transcript.

## D85 · LampMaster's cards propose; the person sends

**Decided.** A LampMaster card whose action asks a session something, or answers
one, now opens the Plancia on that session with the proposed text in its composer —
"Open with the question", "Open with the reply" — to be read, changed and sent by
the person; the text is copied too, as before, for a composer that is off or a
session on another machine. Beside it, when that session's mod can answer and
sending is on, *Ask without disturbing* puts the question to the session as a side
question (D82) and shows the answer in the card: the session gets no turn, and the
click costs a fork's tokens, so it is a click every time.

**Why not send it.** D61 and D73 keep LampMaster from writing into a session, and a
card's text is the model's: sent through the composer it would arrive under the
panel's preamble, "Typed by the user" (D81), which it was not. Proposed in the
composer, it becomes the person's when they send it. A side question writes nothing
into the session, so it can be asked from the card.

**What the plan had and no longer needs.** "Ask" was to go through a switchboard,
with the answer brought back into the asking session; Claude Code's own
`SendMessage` between sessions does that now (D82), and the person, through the
composer, can tell a session to ask another. The handoff (*Testimone*) is 0.7's.

**What a review changed.** The card now shows the words a click would propose or
ask, before the click; the answer says it is the session's, from its conversation,
and scrolls past a few lines. A proposal is taken once — it cannot come back when
the Plancia redraws — goes only into the Plancia of the session it is for, and
never replaces or takes the focus from what the person was typing.

## D86 · A question Claude asks is answered from the panel too

**Decided.** With the switch of D80 on — now "Answer permissions and questions from
the panel" — a question Claude puts to the person with `AskUserQuestion` goes to the
panel first, like a permission: one question, one choice, two to four options, what
a card can show. It waits at the top of the queue (D74) as a question card with its
options as buttons and on the digit keys, inert for 600 ms; the option chosen goes
back to the session as the person's answer. Unanswered in 20 seconds, switched off,
or in any other shape — several questions, several choices, a number to type — the
session's own dialog asks it, as it always did.

**Measured on the test Mac** (Claude Code 2.1.289, 5 October 2026). A probe mod's
`tool.call` on `AskUserQuestion` returned `{ result: { questions, answers } }` itself:
Claude Code recorded "User answered Claude's questions: … → Blue" and the model said
"You chose Blue". The hook may wait on the panel over HTTP, but less long than a
permission's: 20 and 25 seconds held, 30, 40 and 55 lost to the dialog (a review
asked for the measure); a `setTimeout` of 15 seconds, time the engine counts, lost it
too. So a question has 20 seconds with the panel, a permission 55. Then
with LampBoard's mod 1.7.0 in a throwaway session: the question waited in the panel
as "work: Which color do you prefer? · 1 Red · 2 Blue", the second option chosen
reached the session, and the model answered "You chose Blue."

**Proven and signed like a permission.** The mod puts the question to
`POST /question` with a nonce and an HMAC of the permission key (D80) under its own
prefix, `question:`, so a permission's proof cannot stand for a question's; the
panel answers `choose <index> <signature>` over `choose:<nonce>:<index>`, or
`ask`, and the mod believes only a signed choice inside the options it sent. Allow
and Deny do not answer a question; a digit chooses. The answer route stays a fake
home's only (D80): in a real install the choice is a click or a key in the panel.

## D87 · A permission card says what the call would do

**Decided.** Beside a permission's Allow, the card says in a few words what the
call would do, when that can be known without running anything: a shell command
that destroys, named by what it does — "deletes recursively", "force-pushes",
"discards changes", "drops data", "runs as root", "runs a downloaded script" and a
few more, in the warning colour; and for an edit or a write, how many lines it
removes and adds, "−3 +5 lines", "writes 40 lines". A command it does not know is
said nothing about — never called safe. The same words go to VoiceOver.

**Where each part comes from.** The shell's is read off the command's one masked
line, which the card already has — from the mod's ask and from a hook's alike, so it
shows with the switch of D80 off too. The lines are counted by the mod, 1.8.0, from
the call's own input (`old_string`, `new_string`, `content`, a `MultiEdit`'s edits)
and sent as two numbers, never the text.

**Why not more.** The plan had a preview of what would change — files touched, a
`git diff --stat` — computed by the mod. The mod runs nothing (D65), and what a
command would change cannot be known without running it; a guess presented as a
preview is worse than none. Tried on the test Mac with the trial's sessions: the card
read "deletes recursively" beside Deny and Allow for `rm -rf build`.

**What a review changed.** The card reads one line of a command, its first, at most
120 characters: a command that goes on past it — a second line, a long chain — is
now said to ("more lines unseen", from the mod), so a card without a warning never
reads as one checked whole. A secret's mask stops at `;`, `&` or `|`, so it cannot
swallow the next command. The list is a fixed set of spellings, not a guarantee, and
it grew: `git -C … push -f`, `-fu`, `--mirror`, `--delete`; `rm` with its flags
anywhere; `find -delete`; `bash <(curl …)` and `$(curl …)`; `sudo` after `then`,
`xargs` or `env`; `chmod … -R`; `git checkout .`, `git stash clear`, `shred`,
`truncate -s0`. And it lost two false alarms: `git restore --staged` and
`git rm --cached`. A trailing newline no longer counts as a line, and the card gives
the project's name the room before the label.

## D88 · Every conversation of this Mac is searchable, from the bar

**Decided.** LampBoard keeps a search index of this Mac's conversations — what the
person typed and what Claude answered, nothing of context, tool output or other
sessions' messages — in `~/.lampboard/index.sqlite`, owner-only, with the system's
SQLite and its FTS5 (`unicode61 remove_diacritics 2`: "citta" finds "città"). Words
typed in the bar (D77) now also find the conversations that said them, after the
open sessions and the actions; one already a row is that row; one closed copies the
command that resumes it, `cd '<folder>' && claude --resume <id>`, and says so. From a
terminal, `lampboard search <words>` answers the same, panel running or not.

**How it is kept.** From the transcripts, not from the mod: each file is read from
where the last pass stopped, to its last complete line; a file that shrank is read
again from the start; a pass every thirty seconds at utility priority has a budget
of 200 files and 32 MB, newest first, so the first build of a long history spreads
over minutes instead of one heavy one. Only the last ninety days are built. No
token is spent. Settings will have the switch; the preference is `search.off`.

**What the plan had and this leaves.** The plan wanted the index fed in real time by
the mod and a one-line summary of every turn from Haiku. The transcripts are already
the record, read within thirty seconds, and a summary per turn spends tokens on every
turn of every session — the test account sat at 85 % of its week. Both wait.

**Measured on the test Mac.** The system's SQLite (3.54) has FTS5 and folds accents;
a quoted word keeps its hyphen ("example-lab" is a word, not a column filter, the
prototype's trap, §9.5) and grouping is done after `bm25()` ordering, not with
`GROUP BY` (the other). The end-to-end suite builds an index from a fake home's
transcripts with the real binary and finds a conversation by its words and by an
unaccented one, never by a reminder; and on the trial's panel, "zanzibar" typed in
the bar found the closed "Zanzibar itinerary" and copied the command to resume it.
`SQLITE_OPEN_NOFOLLOW` refuses a link anywhere in the path — `/var` is one, and so
are some homes — so the index file alone is checked not to be one.

**What a review changed.** The command line and the panel can write at once: each
waits for the other (`busy_timeout`), takes the write lock before reading a file's
offset, and keeps a chunk only whole — its messages and its offset in one
transaction, rolled back on any failure. A transcript is read at most 8 MB a pass,
never whole into memory, and a line longer than that is stepped over; a project
folder that is a link, or a file that is not a regular one, is not read; a new file
deletes nothing, so a first build is not quadratic; the queue is held per file, so a
search waits for one file, never a pass. The folder kept is where a conversation
began, not where a later `cd` took it, since that is where it resumes from; the
command copied takes only an id of a session's shape and a folder without control
characters. A conversation whose transcript Claude Code cleaned up is pruned. The
index is excluded from backups — it is a second copy of every conversation — its
folder is created `0700`, and `lampboard search --reset` takes it away.

## D89 · `who_knows` also remembers, without the words

**Decided.** The `who_knows` lookup a session asks through the `lampmaster` MCP
server (D62) answered only from the cards, which cover the sessions of the last
week. It now also asks the search index (D88), and after the cards it names up to
five earlier conversations that said those words, from the last ninety days: title,
project, how long ago, the first eight characters of the id. A session the cards
already named is not named twice, nor the asker itself.

**What it does not carry.** The index holds what other conversations said; the
answer goes into the asking session's context, which acts with the person's tools
(D62). So the answer names the conversation and never quotes it: no snippet, no
matched sentence. The person can open it from the bar, which shows the words to
them and not to a model.

**Measured on the test Mac.** The end-to-end suite indexes a fake home's transcript
dated twenty days back, whose prompt carries an invented word, and asks `who_knows`
through the real binary: the answer names "Docs build fix in docs" under "Said in
earlier conversations" and never contains the invented word. The lookup is wired
when LampBoard starts, panel on screen or not.

## D90 · The week in a paragraph, from the index, for the person

**Decided.** "This week" in the bar (D77) — or `week`, `weekly`, `summary`, `recap` —
and `lampboard week` in a terminal answer with the last seven calendar days, today
included: how many prompts the person typed, in how many conversations, projects and
days, the busiest day, and per project, the busiest first, its prompts, conversations,
days and the names of up to three conversations. Eight projects at most, the rest
counted. The bar shows it where LampMaster's answers show.

**Where it comes from.** The search index (D88): its `user` messages are the prompts
the person typed, its conversations have their folder and name. No token is spent and
nothing is read that the index does not already hold. Counts and names only: the
summary never quotes a prompt, though it is shown to the person alone — the bar and
the terminal, never a session.

**What the plan had and this leaves.** The plan saw the summary as prose about the
work done. That needs a model reading the week, which is the per-turn summary D88
left waiting for the quota. Counts and names are what the index knows for certain.

**Measured on the test Mac.** The end-to-end suite builds a fake home's index with
two conversations, one ten days old, and `lampboard week` counts the recent one's two
prompts, names it and leaves the old one out; on the trial's panel with three invented
conversations, "week" typed in the bar showed the same paragraph the terminal printed.

**What a review changed.** A project is a folder, not a name: two folders called
`api` are two projects, named with the folder above. The bar reads the week once at a
time and never while a message is on its way. Only conversations active in the week
are scanned for its prompts.

## D91 · The baton: one session writes, the person hands it over

**Decided.** `/handoff @from @to` in the bar asks the first session, as a side
question (D82) — no turn, nothing added to its conversation — for the handoff the
second will read: what it understood, what it decided and why, what is left, the
files it touched, thirty lines at most and no secret values. The answer, headed
"Handoff from <name>, through LampBoard", is put in the second session's Plancia
composer and waits there to be read, changed and sent: LampBoard proposes, the
person sends (D85). It is never sent by itself.

**Where it cannot wait.** A session on another machine has no Plancia here: the
handoff is copied and the bar says so. The same when the second session went away
while the first wrote, or its Plancia did not open. An answer that is not the
session's — no answer within the minute, nothing to answer from yet, a mod that
cannot answer — is said in the bar and never proposed as a handoff.

**What the plan had and this leaves.** The plan also wanted `/handoff @x` typed
inside a session, through the mod, and a new session opened already briefed. The
first is the next step (T2); the second waits for a way to start a session that
the panel can see and write into from its first second.

**Measured on the test Mac.** Two throwaway Haiku sessions in a fake home, one told
that the slots endpoint was renamed and the tests are left; `/handoff` typed in the
bar: the handoff came back four seconds later, 770 characters, and waited in the
other session's composer. Neither transcript gained a turn. A session that has
not answered anything yet says "nothing to answer from" and nothing is proposed.

**What a review changed.** A composer with the person's own words is not
overwritten and does not swallow the handoff: it is copied, and the bar says so. A
handoff called off — the bar closed or retyped while the first session wrote —
opens nothing and takes no clipboard. An empty answer is no handoff. `/h` keeps
finding the action it found before, the handoff's hint after it.

**From inside a session (T2).** The companion mod, from 1.9.0, registers
`/handoff <name>`: typed in a session, the mod asks the same question of a fork over
its own conversation — no turn — and posts the text to `POST /handoff`. The panel
finds the session by that name, as `@name` does — the one called exactly that, or
the only one the name finds; two or more and it asks for the exact name — and
proposes the handoff in its composer, as from the bar. The session prints where it
went; nothing of it enters the model's context (D71).

**What a security review changed.** The route takes the token and a proof: an HMAC
with the permission key (D80) over a nonce, the session, the name and the text, as
sent. The token travels with every hook to whatever answers on the port; with it
alone, anyone could put words in a composer under any session's name. A nonce
counts once. A name that finds no session copies nothing: the clipboard is taken
only for a session that exists and cannot take it. The answer the session prints
loses control and direction-changing characters. What stays as before (D62, D82): a
process that took the port while the panel was away and answers `/health` as
LampBoard would receive the handoff's text, as it would a side question's answer.

**Measured on the test Mac.** `/handoff api` typed in a throwaway Haiku session
told about the slots rename: "Handoff written: it waits in api's composer in
LampBoard", 665 and then, proven, 748 characters in the other session's composer,
unsent; neither transcript gained a turn.

## D92 · LampMaster's precedents: searched first, then judged

**Decided.** The fifth job of LampMaster's round — "a session faces a problem that
another conversation already solved" — no longer rests on the cards alone, which
cover a week. A session card keeps, beside each failure's fingerprint, the names on
the error line that the fingerprint takes out: a path's parts, a module, an endpoint,
four at most, without the words every error says. When a round is due to run, the
failures of the last hour of the sessions in its frame — four at most, the most
recent first, each searched once — are looked up in the search index (D88), and the
conversations that said those words in another project, or in the same one a day or
more before, enter the frame as `precedents`: three per failure, with project, day
and the words around the match, three hundred characters at most. No token is spent
finding them; the round judges whether they are worth a suggestion.

**Where they go, and where not.** Only into the hourly round's frame, whose advice
reaches a person. The frame of `ask_lampmaster`, whose answer can reach another
session's context, carries none. The MCP tool `precedents` names the conversations
of the index that said the failure's words, never their words, as `who_knows` does
(D89). The frame drops them first when it is over budget, and they are searched only
once the round is known to run: the digest that decides whether to run is the
sessions', so a precedent alone is no reason to spend a round.

**What the plan had and this leaves.** The plan wanted the round able to search up to
three more times with a tool. The round runs without tools, isolated, and stays so.
It also wanted D3 proven on a real case of the person's: that is theirs to see, on
their Mac; on the test Mac, an invented failure and an invented older conversation.

**Measured on the test Mac.** The end-to-end suite writes a session that failed three
times on "missing script: deploy" and a three-day-old conversation in another project
that fixed it; the round's frame, as the fake `claude` received it, carries that
conversation under `precedents` with its project and the words around the match.

**What a review changed.** The search moved after the decision to run, and to the
sessions the frame kept; a failure two sessions share is searched once and picked for
each, since each has its own project.

## D93 · The round gives way to a tight allowance

**Decided.** LampMaster's round now carries the allowance in its frame — one line
per account the allowance strip shows: the share used of the window most at risk,
the minutes to its reset, and whether it runs out before then — and it gives way: when
the account it spends, this Mac's, would run out of its session or weekly window
before the reset, the round is skipped at no cost and the line says "Allowance tight ·
signals only". A model's own weekly cap is not the round's and does not count.

**The forecast.** The pace so far: a window five hours long, two hours in at 60 %,
ends at 150 %. It needs no history beyond the strip's last reading; before 15 % of a
window has gone it says nothing, since a burst at the start reads as a pace. The
person's sessions and the round draw on the same allowance (§6 of the plan): the
round is the one that waits.

**What it does not cover.** The end-to-end suite runs the app headless, where no
allowance strip exists; the rule is held by the domain suite, the wiring is two
lines. The nodes' sessions in the frame are the next part of the same step.

## D94 · The nodes' sessions in LampMaster's frame

**Decided.** LampMaster's round now sees the Claude Code sessions running on the
nodes, as it sees this Mac's. Once per round, and only while LampMaster is on, the
panel runs one program over ssh on each node with such sessions; it reads each
transcript from where the last read stopped — the tail first, half a megabyte at
most — and the panel builds the same cards from it, marked with the node's name in
the frame. A node that does not answer keeps the cards it had. The lookups the
sessions ask (D62) still read this Mac's cards only.

**What a node is trusted with, and what not.** The program reads only a transcript:
a path a hook reported, checked here (absolute, a `.jsonl` under a projects folder,
no `..`, no control character) and again there — its real path under that machine's
own `~/.claude/projects`, opened without following a link or waiting on a pipe and
checked as opened. The asks reach the program as base64, never as text pasted into
it (D83's lesson). The answer is another machine's and is read so: only the ids
asked for, whole non-negative numbers that add up to the file's size, half a
megabyte a file, ssh stopped past twice what was asked; only whole lines are kept,
so no record and no character is cut in two, and a line longer than a read is
stepped over. ssh waits on a thread of its own, never one of the shared pool's.

**Measured on the test Mac.** The end-to-end suite runs the program with `python3`
in a fake home: the tail first, then only what was added, a file that shrank read
again, a link and a path out of the projects not read. A round with a real node
spends a round's tokens and was not run; the ssh is the allowance strip's (B3).

**What a review changed.** One huge `start` from a node would have overflowed the
offset and stopped the app: the answer is now validated as above. The output cap,
the whole lines, the descriptor-based checks on the node and ssh off the pool are
the same review's.

## D95 · A kind of suggestion passed over switches itself off

**Decided.** A kind of LampMaster suggestion that stays under a fifth accepted for two
weeks switches itself off, as the plan's rule against noise asks: one wrong card spoils
trust more than a missing one, and a kind the person keeps passing over costs them
reading for nothing. The count is local and spends no token: of the cards of that kind
in the last two weeks, the ones taken up against the ones ignored, marked wrong or left
to expire — a card still open, or settled because its sessions left, says nothing. Ten
reactions at least, and two weeks of history: a bad first week is not yet a pattern.

**Where it shows, and how it comes back.** Settings lists it among the kinds not
suggested, with "Switched off by itself: 1 of 12 accepted in two weeks", and "Suggest
again" brings it back. From then its record counts afresh, or the old one would switch
it off again at the next round. A kind the person switched off themselves is left alone.

**Measured on the test Mac.** The end-to-end suite writes two weeks of ignored cards of
one kind into a fake home's record; at the next round the real binary switches that
kind off and writes why.

## D102 · LampMaster's test bench replays its saved rounds

**Decided.** `lampboard lampmaster bench` replays LampMaster's last saved rounds — five,
or `--last N` up to fifty — with the model chosen in Settings or `--model`, through the
round's own isolated `claude` and prompt. Both the old answer and the new are screened
by the round's validator, nothing muted and nothing remembered, so the two are judged
alike; then the suggestions are compared by key with the old ones and with what the
person did with them. The report puts first what decides a change: an accepted
suggestion lost is a regression, an ignored one gone is an improvement, a new one is
listed. This is the plan's bench (§8.3): the frames are the ones the rounds already
keep (the last two hundred), they never leave the Mac, and it runs only when asked —
each frame costs a round's tokens.

**Measured on the test Mac.** The end-to-end suite runs a round against a fake
`claude`, then answers the replay with no suggestion: `lampboard lampmaster bench`
replays the one saved round, names the lost card, does not count the one the validator
had refused, and calls `claude` once for it.

## D103 · A background session is a row of its own

**Decided.** A session started with `claude --bg` — the Agent View's, run by its
daemon with nobody at a terminal — is a row, as the plan's §5.14 asks: a session
working unseen is the one a lamp is worth most for. Its live file says `kind: "bg"`,
which the rule for "someone is in front of it" used to refuse along with every other
kind that is not `interactive`; `bg` is now admitted, the SDK's entrypoints still
are not. Its row comes from that file, its process alive, with terminal sessions
shown or not — it is in no terminal — and its origin is its own, `background`,
whatever editor has its folder open: it is in no window either. Its name is its
conversation's, its second line says "background", and a click opens its Plancia,
where its box takes a message like any session's (D81).

**Measured on the test Mac.** A throwaway `claude --bg` with Haiku in a fake home:
its hooks reached the panel and were dropped before this — "no editor window claims
that folder" — even with terminal sessions on, because the file's `kind` was `bg`.
After it, with terminal sessions off, the panel showed it as a row, named by Claude
Code's own title, "background · OK", green once it answered, its answer in "Waiting
for you". Photographed. The end-to-end suite admits a background file's session in a
folder an editor claims, with terminal sessions off, and lists it `[background]`.

**What waits (AV2).** The Agent View keeps more in `~/.claude/jobs/<id>/state.json`:
the one-line summary it generates (`detail`), what a blocked session needs (`needs`).
Using them, and adopting jobs started before the panel, is the next step.

## D104 · A background row reads its job

**Decided.** For each background session (D103), the Agent View keeps a file:
`~/.claude/jobs/<id>/state.json`. Two of its fields go on the row's second line.
- `needs` says what a blocked session is waiting for. It is shown while `tempo` says
  `blocked`, and only then, because the file keeps the last need after the block is over.
- `detail` is the one-line summary Claude Code writes of what the session has done.
  It replaces the first line of the last answer when the row is ready or at rest.

A question the hooks hold is more precise than `needs` and still comes first. A
failure still says why it failed. A working row still names its tool, unless the job
says the session is blocked. The summary can lag the latest answer by a moment, and
that trade is accepted: the answer is a click away, in the Plancia.

*Superseded in part by D130 (1.2): the row now also opens the session in
LampBoard's own live view. The copy stays, for a terminal of one's own.*

The row's menu copies `claude attach <id>`, which reopens the session in a terminal.
It copies and does not run, the way a closed conversation's `claude --resume` is
copied from the bar, because the panel opens no terminal of its own. The id goes
into a shell, so it must be letters, digits, dashes and underscores, and must start
with a letter or a digit. Anything else is no job, and a folder called `--help` is no job.

**Measured on the test Mac.** A throwaway `claude --bg` with Haiku ran in a fake
home, with terminal sessions off. One id, `ef10f0c0`, appeared in five places:
- the folder under `~/.claude/jobs`;
- `claude agents --json`;
- the live file's `jobId`;
- what `claude --bg` printed for `claude attach`;
- the panel's `jobId`.

The row read "ready · background · user request acknowledged", which is Claude
Code's own summary. A session started before the panel is adopted from its live file
with no hook. The end-to-end suite runs that case through summary, need and job
removal. With the poll's job read taken out, that case fails.

**What a review changed.** The first version listed the whole folder on every poll.
The folder keeps every job ever run, so a poll read hundreds of finished jobs to
find the few that are alive. If two jobs named the same session, the winner depended
on listing order. Now each background row reads one file, the one its live file names:
- a file over 256 KB is not a job file;
- a file that names another session is not this row's job.

Two smaller changes came from the same review:
- an id may no longer start with a dash, so it cannot be read as an option;
- format characters are flattened along with control characters, so a bidi override
  cannot reorder what a session says it needs.

The summary and the need travel in `GET /sessions`, which needs the token and
already carries each session's last answer.

## D105 · A decision pinned for a repository reaches every session in it

**Decided.** Parallel sessions in one repository contradict each other because
each one knows only its own conversation: one settles that timestamps are UTC,
the next writes local times. A decision pinned on the board, from the command line
for now (`lampboard decide <repo> <text>`), reaches every session working in that
repository through the companion mod. On `prompt.submit`, before the prompt enters,
the mod asks the panel for its session's board. If the board has changed since that
session last read it, the mod attaches it as context, a block the model reads and
the person does not see. This is the plan's §5.5.

Repositories are keyed by the name the hook script resolves (`GitIdentity.repo`),
the same in every worktree. A session with no repository has no board.

It is kept small because whatever is pinned enters every conversation of that
repository:
- at most twenty decisions a repository;
- one line each, at most 300 characters;
- the same words twice is refused, whatever the case;
- the board reaches a session once per change, not with every prompt.

When the last decision is taken off, a session that was told about it reads one
sentence saying none applies now. A session that was never told reads nothing.

**The first words the mod puts into a conversation, so proven both ways.** Until
now the mod added nothing to a conversation: the band is drawn and never sent, and
LampMaster's answer is the person's to read (D71, D84). This is different, so it
takes the road a permission takes (D80):
- the request carries the token and an HMAC made with `~/.lampboard/check-key`,
  found from HOME;
- the answer counts only when it is signed with that key, over the nonce, the
  version and the words.

A project can point `LAMPBOARD_HOME` at a folder of its own and listen on a port,
but it cannot set HOME, so it can neither ask for a board nor answer with one.
Nothing pinned, no panel, or no signature: the prompt goes as typed.

**Measured on the test Mac.** A throwaway session ran with Haiku in a git
repository in a fake home, with the mod installed and one decision pinned from the
command line. Asked whether anything was pinned, it quoted the decision word for
word. After `undecide`, asked again, it answered "WITHDRAWN". The transcript holds
two `hook_additional_context` attachments, one for each change, and none for the
prompts in between. The probe is `docs/plans/prototipi/bacheca/board-live.sh`.

The end-to-end suite covers:
- pinning, listing and taking off from the command line, with the file kept 0600;
- `/mod/decisions` answering a proven session with its repository's board, signed;
- nothing answered without the proof, or with the token used as the key;
- nothing for a session with no repository.

**What a review changed.** A repository's name comes from the session's own
project, because the hook script runs `git` there. The first version wrote that name
into the withdrawal sentence, which the panel signs, so a project could get words of
its own in front of a model. The sentence now names no repository. A name nobody
could have pinned under, such as one with control characters, counts as no
repository at all.

The rest of the review's fixes:
- A session is recorded as told only once its prompt has entered with the board.
  A dropped prompt does not count.
- A compaction or a restart forgets what a session was told, so the board reaches
  it again.
- The version covers the repository's name as well as the words.
- If the panel cannot say which repository a session is in, it answers nothing. A
  timeout must not read as "nothing pinned" and withdraw what the session was told.
- A prompt waits at most 1.5 seconds on the panel.
- `--port` counts only first or last on the command line, so a decision that
  mentions a port keeps all its words.
- An unreadable board file is set aside, not overwritten by the next pin.

**Limits, said rather than hidden.**
- Pinning needs the token. A process of yours that can read `~/.lampboard/token`
  can pin, but it can also read the key beside it and edit Claude Code's own
  settings. The key keeps out a project that redirects `LAMPBOARD_HOME`, which is
  the threat it is there for.
- Two repositories with the same name share a board. A clone named like another
  project reads that project's decisions. They are your own decisions, and nothing
  more is sent anywhere.
- `undecide` takes off by the number the listing shows, so list first.

**From the panel (B2).** A local row whose session reports a repository has two
items in its menu:
- "Pin a decision for “repo”…" asks for the line, and shows what is already pinned;
- "Pinned decisions (N)" lists them, and one taken off from there is confirmed
  first.

The panel uses the same service the command line reaches through the server, so
the two never disagree. A remote row has neither item, because its sessions would
read the board of the panel over there. The items sit in the menu, the simplest
place there is; where the board shows itself otherwise follows the interface
realignment that opens 0.8 (the person's answer to question 17). They were not
photographed: a context menu needs a right click, which ssh cannot give.

## D96 · LampMaster's Plancia shows what it did, saw and cost

**Decided.** LampMaster's Plancia (D97) keeps its cards and has three sheets beside
them, as the plan's Plancia of LampMaster asks: *Today*, the day's suggestions with
what became of each; *Frame*, what the last round was given — each session with its
project, machine, state, signals and the precedents found for it, and the allowance
as the round saw it — so a suggestion can be trusted or a wrong one understood;
*Cost*, the day's rounds that ran, were skipped or failed, the tokens against the
ceiling and the cost, the last ten rounds with their model, and each kind of
suggestion on or off with how many were taken up over two weeks and, for one that
switched itself off, why (D95).

**Where it comes from.** The files LampMaster already keeps — its rounds, its
suggestions with their outcomes, the last two hundred frames — read when a sheet is
drawn. Nothing new is recorded, nothing is spent, nothing leaves the Mac.

**Measured on the test Mac.** After one round against a fake `claude` on two
invented conversations each sheet was opened with `--lampmaster today`, `frame` and
`cost` and photographed: the open suggestion, the two sessions, one round of 5,632
tokens and the five kinds on. Released in 0.7.0 in LampMaster's own window; D97 moves
it into the panel.

## D106 · Releases are signed on the test Mac, in a keychain of their own

**Decided.** The person travels, and the MacBook that held the Developer ID identities
is often off, so they moved signing to a dedicated account on the test Mac: «Sposta tutto
tu sei autorizzato» (question 20). The two identities (Application and Installer)
and the notarytool profile `lampboard` live there in
`~/Library/Keychains/lampboard-release.keychain-db`. That keychain is not the login
keychain, because nobody logs into that account. Its password sits in a file only
that account can read, and `release.sh` unlocks it in its own session, as an ssh session
needs.

`release.sh` and `make-pkg.sh` take the keychain from `LAMPBOARD_NOTARY_KEYCHAIN`
and pass it to notarytool, which otherwise looks only in the login keychain.
`Scripts/release-remote.sh vX.Y.Z`, run from the machine the loop works on:
- sends the tag to the mirror;
- runs the release on that account over ssh;
- brings the four files back for `gh release create`.

Nothing secret crosses that connection.

**How the identities got there.** Exported once from the MacBook's keychain by
the person. Over ssh that keychain refuses to export a private key ("User interaction
is not allowed"). The export file and its password were copied machine to machine
and never through a conversation, then deleted from both Macs once imported.

The Application certificate is issued by Apple's "Developer ID Certification
Authority" G2. The test Mac had only the older intermediate, so the identity stayed
"not trusted" until G2, downloaded from apple.com, went into the same keychain.

**Measured.** A probe binary was signed with the hardened runtime and a timestamp,
verified strictly, and submitted to Apple through the profile in that keychain:
`Accepted`.

**What the first real release taught (0.7.0).** Two things broke, and both are fixed.
- The test Mac dropped off the network twice in an hour, and the first
  `release-remote.sh` held one ssh open for the whole release, so it hung with the
  connection. The release now runs detached on the signing account, writes its exit
  status beside its log, and is asked after every half minute. Each step that has to
  reach the Mac is tried for ten minutes before it gives up.
- The package would not sign from a detached process. `pkgbuild` was given no
  keychain, so it went to the login keychain, which is locked when nobody logs in;
  and the Installer key did not list `pkgbuild` among the programs it trusts, so asking
  it meant a dialog nobody could see. `make-pkg.sh` now names the release keychain, and
  the identities are imported trusting `codesign`, `productsign`, `pkgbuild`,
  `productbuild` and `security`.

0.7.0's package was rebuilt that way from the tag's own signed app, with the corrected
`make-pkg.sh`: the same binary, packaged by a script one commit newer than the tag.
`make-cask.sh` also stopped using the BSD-only form of `mktemp`, since the releases
are now driven from Linux.

## D107 · A click opens that conversation in the Claude app

**Decided.** A row for a conversation in the Claude app's Code tab used to raise
the app and nothing more, whatever conversation the app was showing. The app files
each Code conversation in
`~/Library/Application Support/Claude/claude-code-sessions/<organisation>/<account>/local_<id>.json`.
That index names two ids:
- its own, `local_<id>`;
- the transcript's, `cliSessionId`, the session id every hook carries.

The app's code (2.19675) has a link that opens a conversation by its own id:
`claude://code/continue?session=local_<id>`, accepted only in the shape
`^local_[A-Za-z0-9-]{1,64}$`. A click now finds the index whose `cliSessionId` is
the row's session and opens that link. It looks first for the file named after the
session, which is the name a conversation brought over from a terminal keeps. A
conversation the app does not file that way still raises the app, as before.

The id is read at the click and never on a timer, because a person is waiting. The
link is built only from an id in the shape the app itself accepts, so nothing read
from the disk can add a parameter to it.

**Also found.** A row for one of these conversations can carry the origin
"terminal": its session file is admitted like any terminal session's when terminal
sessions are on. Its click went looking for a terminal tab there is none of. The
app's branch now comes before the terminal's.

**Measured on the test Mac**, on the person's account with their yes (question 23). Two
throwaway conversations, ALPHA and BETA, were made with `claude -p` and Haiku in two
empty folders, then brought into the Code tab with `claude://resume?session=<id>`.
With the app on BETA, `lampboard open 1` on the ALPHA row brought ALPHA up. Only the
conversation pane was photographed, with the sidebar of real sessions cut away, and
the photographs were deleted afterwards. The probe is
`docs/plans/prototipi/desktop/desk-click.sh`.

The first run found no index, for a reason worth keeping: a directory listing does
not follow a symbolic link, and the probe's home links the app's folder. The folder
is now resolved before it is listed.

**Not done.** `claude://code/new?q=…&folder=…` starts a conversation, but it stops on
the app's trust dialog for the folder, and nothing outside the app can answer that
dialog, so the panel does not use it.

## D97 · LampMaster is the panel's first row, with a Plancia of its own

**Decided.** As the interface plan asks — more in the panel, no separate windows —
LampMaster is the first row of the wide panel, fixed, with its teal star where a lamp
would be and what the last round found on its second line; it never blinks. A click
opens its Plancia beside the list, like a session's: its cards, Today, Frame and Cost
(D96), pinned or closing by itself like any Plancia. The window of its own (D61) is
gone; the narrow panel keeps its one line. `--lampmaster <sheet>` opens that Plancia.

**What changes from D61.** D61 put the cards in a window because a sentence of any
length cannot live in a panel whose height is a formula. The Plancia has a height of
its own and scrolls, so that reason holds there no longer; the row itself is a
measured height, counted with the gap under it.

**Measured on the test Mac.** On the trial's panel: LampMaster the first row under
"Waiting for you", one suggestion counted, the last row still whole above the
allowance; its Plancia open on Suggestions with the card, its evidence and actions,
and on Today. Photographed, invented sessions only. The person chose to finish 0.7
first and realign after it (question 17, answer (b)); this opens 0.8.

## D98 · The Plancia says which session it is, where, and what can be done

**Decided.** Above every tab of a session's Plancia, as the interface plan's §5 asks:
its lamp, its name, and on one line what a person wants to know before acting on it —
the machine, the surface and the agent, the model by its name ("Opus 5.5", not an id),
how full its context is ("121k of 1.0M"), what it has cost. What is not known is left
out, never guessed. Under it, what can be done from here, each the row's own action:
*Go* raises its window, *Hand over* opens the bar on `/handoff @this @` for the person to
name who takes over (D91), *Mute* silences its project's notifications. The thread's
own title is not repeated under it. *Resume* waits for closed conversations in the
Plancia, *Focus* for the governor (0.8).

**Measured on the test Mac.** On the trial's panel, the Plancia open on "events":
"this Mac · editor · Claude Code · Opus 5.5 · 121k of 1.0M" and the three buttons.
Photographed, invented sessions only. Like D97, it waits for the person's question 17.

## D99 · Two sessions on one file show it on their rows

**Decided.** When two live sessions have written the same file of the same checkout
in the last two hours, both rows carry a red ⚠ beside the name, and its tooltip says
which file and which session: "Two sessions on the same file: routes.ts also written
by events". Today that is found at the merge; the interface plan's row (§4) wants it
while it happens. It comes from what the companion mods already report — each
`Edit`, `Write`, `MultiEdit` or `NotebookEdit` with its absolute path — so a session
without the mod is not seen, and two worktrees of one repository are two checkouts,
not a conflict. Nothing is stopped: the ⚠ says; the preventive radar that holds the
second write is 0.8's (§4.4).

**What waits.** The plan's other badges need data the panel does not have yet: the
prompt cache's remaining minutes want a measurement of its lifetime on the test Mac,
not a guess (R3b); unread messages in a session's thread need a count kept per
session (R3c). The row's second line already says the machine and what the session
is doing; the agent is the letter in its ring.

**Measured on the test Mac.** On the trial's panel, two invented sessions reported
an `Edit` of the same path through `/mod` as their mods would: both rows showed the
⚠, the others none. Photographed. Like D97, it waits for the person's question 17.

## D100 · A waiting row says how long its prompt cache stays warm

**Decided.** While a session waits for the person — an answer to read, a question, a
failed turn, an idle prompt — its row shows the prompt cache's minutes, "⟳43m": answered
before they run out, the next reply reads the conversation back cheaply; after, it is
written again in full and the account pays for it. Nothing is guessed: each reply's
usage in the transcript says how its cache was written, `ephemeral_1h` or
`ephemeral_5m`, and a reply that only read it keeps that lifetime, refreshed; the clock
starts at the last reply. Where no write is in sight, or once it has gone cold, nothing
is shown. A count the mod reported (D65) is still not replaced by the transcript's, but
takes its cache clock.

**Measured.** This machine's own transcripts write the cache for an hour
(`ephemeral_1h_input_tokens`), the reason the plan's measurement was not needed. On the
trial's panel, whose transcripts now carry the same field, the waiting rows showed
"⟳60m" and the working ones nothing. Writing the test found that the context reader
could not parse Claude Code's millisecond timestamps (traps): fixed with it.

## D101 · A session's Plancia carries its waiting card at the top

**Decided.** When the session in a Plancia is waiting for something — a permission, a
question, an answer to read — its card from "Waiting for you" is pinned under the
header, as the interface plan's §5 asks: the same card, with the same buttons armed
after the same delay, answered from here as from the queue. A session that waits for
nothing shows nothing there.

**Measured on the test Mac.** On the trial's panel, its Plancia opened on the session
waiting for an answer through the band's own door (`/mod/band/open`, D84), the card
showed under the header. Photographed, invented sessions only. Like D97, it waits for
the person's question 17.

## D108 · A row counts the answers nobody has read

**Decided.** The interface plan gives a row a teal ✉n for unread messages (§4). A
row already turns green when there is an answer to read; what green cannot say is
how many. A session can answer, be woken by its own background work or by another
session's message, and answer again, all while nobody reads. Each `SessionState`
now counts the turns that ended with something to read since the person last
looked. Clicking the row clears the count, and so does a prompt, because the person
was there to type it. A turn that failed, or that ended still waiting on work, adds
nothing. "Mark as unread" brings back one answer, never more.

The mark appears from two on, because one is what green already says. A project row
sums the green conversations it holds. `GET /sessions` publishes `unreadAnswers`,
optional on the wire, so an older panel's answer still decodes.

**Measured on the test Mac.** On the trial panel (invented sessions), a resting
session was sent two turns with no prompt, through `/signal`. Its row read
`docs-site ⟳60m ✉3`: the trial's own answer plus the two new ones. The end-to-end
suite drives the real binary through two wakings, then a prompt, and checks the
count goes to 2 and then to 0.

The photograph needed the test Mac's display awake: `screencapture -l` fails on a
sleeping display ("could not create image from window"), and `caffeinate -u` wakes
it for the moment needed. Noted in the traps.

## D109 · The week in tiles, with the time sessions waited on you

**Decided.** The interface plan draws the week as tiles, with the hours spent
waiting on you (§7). "This week" in the bar now opens on six tiles: prompts,
conversations, projects, active days, the busiest day, and the time sessions
waited on you. The projects follow as before, in the same scrolling space.
`lampboard week` stays a paragraph, with the waiting as one more sentence.

**How the waiting is counted.** It comes from the search index, which already holds
when each prompt was typed and when each answer was written; no new record is kept
and only times are read, never words. For every prompt of the week, the wait is the
time since the last answer that came after the prompt before it, in the same
conversation. A gap over four hours counts as nothing, because that is you away,
not a session waiting on you. Answers from the four hours before the week are read
too, since one of them may be what the week's first prompt answered.

**Measured on the test Mac.** Four invented conversations over five days, each
answer twelve minutes after its prompt, gave "11 prompts in 4 conversations,
3 projects, 5 days. Busiest: Sunday, 4 prompts. Sessions waited on you 3h 50m."
The trial panel with `--bar-type "this week"` showed the six tiles and was
photographed. The end-to-end suite runs `lampboard week` on one answer and the
prompt 25 minutes after it, and checks for "waited on you 25m".

## D110 · One session in focus, the others wait

**Decided.** The plan's §5.3: one session in the foreground, the others served after
it. *Focus on this session*, in the row's menu or as a button in its Plancia header,
puts the session there and marks its row with a teal pin. Choosing it again takes
it off. While a session is in focus, `SessionNotifier` holds the notifications of
every other session: a permission, a failure and, for those who asked for them,
finished turns. The rows still change colour, so the panel says everything and only
the interruptions wait.

When the focus is taken off, or its session ends, one notification says what
waited, the most urgent kind first, with the names: "While you were focused: 1
waiting for you (api), 1 failed (billing), 2 answers (docs-site, search)." A session
is counted once per kind, so one that failed three times is one failure in the line.
The choice is kept across launches, and a focus on a session that is gone counts as
no focus.

The summary says only what is still so when the focus comes off. A session answered
or gone in the meantime is left out, as is a project muted since, and nothing sounds
while all notifications are silenced. Once the focused session has been seen and
ends, the focus is cleared, so it does not come back if that id is ever resumed.
A code review asked for these.

The governor (G2, G3) will treat the session in focus as the one to protect: it keeps
its model when the others are lowered.

**Measured on the test Mac.** The trial panel with `focus.session` set to the
invented `events` session showed the pin beside its name. The hold and its summary
are covered by the domain suite. Notifications cannot be sent from the test suites,
which do not run as a bundle.

## D111 · The strip says when the window runs out, at this pace

**Decided.** The plan's §5.2 begins with a sentence only this panel can say,
because only it sees every session of an account at once: "at this pace you run
out at 11:40, and the window resets at 13:10". `AllowanceMonitor` keeps each
account's session-window readings for two hours. `AllowanceForecast` draws a
straight line through the readings of the last hour since the last reset, using
least squares, and finds where the line reaches a hundred. A reading lower than the
one before it marks a reset and starts the history again.

The pace is read over an hour: long enough to smooth one busy turn, short enough to
notice that three sessions have just started. A forecast needs at least ten minutes
of readings on a line that climbs; anything less is no forecast, never a guess.

The strip changes only when the forecast matters, which is when the window would run
out before it resets. The time it runs out then takes the reset's place at the end
of the line, in the warning orange, and hovering it gives the whole sentence. A
forecast past the reset changes nothing and is not shown.

**Not photographed.** It needs an hour of real readings, and the trial's allowance
line is one invented figure. The domain suite covers it:
- the pace and the time it runs out;
- too little to fit: one reading, five minutes, a flat line;
- a reset starting the history again;
- the sentence only when the window would run out before it resets.

Who is burning the most, and what to do about it, is the next step (G3).

## D112 · A session lowered one model until the window resets

**Decided.** The plan's §5.2 asks the panel, which alone sees every session of an
account, to lower the model of the sessions that matter less when the window is
running out. The person chooses, from a row's menu: *Use Sonnet until the window
resets (13:10)* lowers an Opus session one step, and Haiku is offered for a Sonnet
one. The session in focus is never offered. The rule:
- one step down, never further, and only on a click;
- until the session window resets; after the reset the session is back on its own
  model with nobody having to undo anything;
- choosing the item again gives the model back sooner.

**How it reaches the session.** The plan is kept in `~/.lampboard/governor.json`
(0600) and read again whenever the file changes. The companion mod (1.11.0) asks
`/mod/governor` once per turn, at `turn.start`. Like the decision board (D105), the
request carries the token and a proof made with the permission key, and the answer
counts only when signed with it, because choosing a model means spending. Every
`turn.step` of that turn then names the lowered model; a subagent's steps keep the
model they were given.

**Measured on the test Mac.** Two steps.
- A throwaway probe mod rewriting `turn.step`'s model showed that the engine obeys:
  a session started on Sonnet answered as `claude-haiku-4-5`.
- Then the whole chain: LampBoard's own mod, a session on Sonnet, and the panel's
  plan lowering it. Its answers in the transcript came from `claude-haiku-4-5`.

The end-to-end suite runs `/mod/governor`. It answers a proven session with its
lowered model, signed; another session with "its own"; and nothing without the
proof.

**Two traps on the way, now behind a gate.** Claude Code checks a mod's module
before it runs any of it, and one broken rule drops the whole module from every
session, without a word. Both of these did it:
- a `turn.step` hook written as an ordinary `async` function, when a streaming
  event needs an async generator;
- a variable named `model`, the name of a function the module hands `$` to.

`Scripts/check-mod.sh` now asks `claude plugin validate`, as part of the gate, and
`bite.sh` breaks the hook on purpose to prove the check bites.

**What a review changed.**
- The mod now asks before the turn goes on, and every step waits for that answer.
  The first version asked afterwards, so the first step of a turn could still run
  on the old model.
- The reset used is the nearest one still ahead. With two accounts, a session's own
  account is not known here, and the nearer reset cannot lower a session for longer
  than its window.
- A session put in focus after it was lowered goes back to its own model at its next
  turn.
- A session on a million-token window is not offered a step down, because the
  smaller model's window may not hold its conversation.
- A write that fails leaves the plan to be read again from the disk.

Left as they are, and said here: the mod fails open, so with the panel closed or
slow a lowered session runs on its own model; and a turn that runs past the reset
stays lowered until it ends.

**Left out on purpose.** "Pause until the reset", which would mean holding a
session's prompts. So is the sheet of sessions ranked by consumption: the menu item
sits on the row a person is already looking at, and the strip's forecast (D111) says
when it is worth using.

## D113 · The radar: a file another session just wrote is asked about first

**Decided.** The row's ⚠ (D99) says two sessions wrote the same file after they
both did. The plan's radar (§4.4) says it before the second one writes. In
`tool.check`, when the engine would let an Edit, Write, MultiEdit or NotebookEdit go
ahead on its own, the companion mod (1.12.0) asks `/mod/radar` whether another live
session wrote that file in the last two hours. If one did:
- the edit becomes a question to the person;
- a line at the session's foot names the file, the other session and when.

The edit dialog itself does not show a hook's reason, so the line carries it. The
request and the answer are proven both ways with the permission key, like every
sentence the panel puts in front of a session (D80, D105). The other session's name
is flattened to one line, its control and format characters gone.

Only what would have gone ahead is turned into a question. An edit the engine would
already ask about is left to the permission path as before, and nothing is ever
denied. In auto mode a question goes to the mode's own judge, not to the person, so
there the line at the foot is the whole warning. That is said in the README rather
than worked around.

**What a review changed.**
- The path is compared in the form the activity log keeps: masked, flattened and
  cut at 120 characters. A long path used never to match. Two long paths that agree
  up to the cut now read as one, and the most that can cost is a question.
- A notebook's path is recorded too.
- The wait on every write the engine would allow is 0.6 seconds at most, and the
  timer is cleared on a failed request as well.
- The file name in the sentence is cleaned like the session's name.
- The cleaning itself was sharpened. Bidi marks become a space, a joiner stays so
  that emoji and scripts keep their shape, and other invisible characters go.
  Foundation counts format characters among the control characters, so they are
  sorted first.

**Also changed.** The mod's tool reports now reach the activity log with or without a
panel on screen. The radar answers from that log, and a headless panel, the way the
end-to-end suite runs, heard nothing before.

**Measured on the test Mac.** Two throwaway Haiku sessions in one folder, with
LampBoard's mod, both in `acceptEdits`. A wrote `notes.txt`. Asked to change it, B
stopped on "Do you want to make this edit to notes.txt?" instead of editing, and
its foot read "LampBoard · notes.txt was written by …". The file still said
"hello". The end-to-end suite runs the route:
- another session's reported write is answered with the signed sentence;
- a session's own write is "clear";
- nothing is answered without the proof.

## D114 · I'm away: nothing interrupts, one line on return

**Decided.** The plan's §5.8. Being away is said from the panel's menu, *I'm away:
hold alerts, sum up when I'm back*, and kept across a relaunch. A screen locked for
three minutes says it too: long enough that locking to fetch a coffee is not an
absence. While the person is away, `SessionNotifier` sends nothing, and an
`AwayLedger` counts from the moment they left:
- each turn that ended with an answer, per session;
- each session whose turn failed;
- what every session's cost rose by, as the mod reports it.

The counting happens as things happen, so a session that answered and was closed
in the meantime still answered. On return one line says it all, with what is still
waiting for an answer read from the column at that moment: "While you were away
(1h 20m): 3 answers (api, docs-site), 1 waiting for you (api), 1 failed (billing),
$2.10 spent." An absence where nothing happened says so. The line arrives as one
notification and stays at the foot of the panel, in the place and height of the
issue strip, until it is clicked away. A fault to fix takes that place first.

**Not yet.** The plan also has the mod hold risky commands while the person is
away, so they do not wait on a dialog nobody sees. That is the next step (A2). With
Remote Control on, a session's own approvals already reach a phone.

**Measured on the test Mac.** The trial panel started away and was brought back
twenty-five seconds later by turning the preference off from outside. Its foot read
"While you were away (0m): 1 answer (docs-site), 1 waiting for you …" and was
photographed. Since then, an absence under a minute reads "under a minute". The
ledger is covered by the domain suite. Notifications cannot be sent from the test
suites, which do not run as a bundle.

## D115 · The light's shape: dashed when stuck, hollow without the mod

**Decided.** The person's answer to question 25 kept the panel always dark. The colours
and the glow were already the prototype's, so what was left of the visual pass (R4)
was the two shapes the interface plan gives the light (§4, and §11: never colour
alone):
- **Dashed**, in the working yellow, while a session is working but has sat on one
  tool past a quarter of an hour (the same rule as the `⌛` on its card).
- **Hollow**, for a local Claude Code session the companion mod does not speak for.
  Only while some other session's mod is heard from: without the mod at all, every
  light would be hollow and none would stand out. Only after the session has had two
  minutes to be heard.

Both are drawn inside the light's own eleven points, so a row's layout does not
move. The legend explains them and counts the dashed ones.

**Measured on the test Mac.** The legend, opened with a new launch option
`--legend`, was photographed with both shapes. The trial panel's lights stayed
solid, as they should: its invented sessions are new and none is stuck. The rule is
covered by the domain suite.

## D116 · Away, a destructive command waits for the person

**Decided.** The second half of the plan's §5.8. While the person is away (D114), a
shell command that the engine would run on its own and that the impact rules (D87)
name as destructive is put to them instead. It then waits for their return rather
than running unseen. The destructive commands are the ones that delete recursively,
force-push, discard changes, run a downloaded script, drop data, overwrite a disk,
change permissions recursively, or run as root.

Before such a command the companion mod (1.13.0) asks `/mod/hold` with the whole
command, every line, proven with the permission key, and takes only a signed answer.
A command longer than 4,000 characters is sent cut there, and the proof says so.
The panel says "hold" only when it is away and some line is destructive, judged as
written: the masking that keeps secrets off a card could swallow the very words
that make a command destructive. While away, a command too long to read whole is
held unread. Anything else goes as it would have: the person here, a harmless
command, a command the engine would already ask about, or no answer in 1.5 seconds.
Away is read from a locked flag, not from the main thread, so a busy panel still
answers in time. The session's foot shows the sentence, and so does Claude Code's
own dialog: "Held while you are away: this command deletes recursively. It waits
for you." Since the held command waits on a permission, the summary on return counts
it among what is waiting for you.

The rules are D87's fixed set of spellings, not a reading of the shell. A
destructive command they do not name goes: `rsync --delete`, `find -delete`,
`docker system prune`, `kubectl delete`, `git clean`, a `DROP` inside a script
file, an alias, or a command assembled from variables. The hold is a seatbelt
for the common slips of a session left alone. It is not a sandbox, and the
permission settings remain the person's real boundary.

The radar (D113) and the hold share one question in the mod, `signedVerdict`: a
verdict and a sentence, signed over both.

**Measured on the test Mac.** A panel set to away, and a throwaway Haiku session
whose settings allow `rm` without asking (`--allowedTools 'Bash(rm:*)'`), asked to
run `rm -rf build`. It stopped on "Do you want to proceed?" under "Held while you
are away: this command deletes recursively. It waits for you. [plugin:lampboard]",
and the folder was still there. The same happened when the deletion was the second
line of a command whose first line was `echo ok`. The end-to-end suite runs the route on a headless
instance, where nobody is away: "go", and nothing without the proof.

## D117 · A session waiting, said aloud to someone away from the keys

**Decided.** The plan's §5.9, marked there as cheap and to be tried. A notification
is a banner, and a banner reaches only someone looking at the screen. Someone
across the room, with the Mac open on the desk, hears a sentence. With *Say it
aloud when I'm away from the keys* on, the notification for a session waiting for
you is also spoken: "docs-site is waiting for you." It is off by default, because
a Mac that talks is a surprise to opt into.

It speaks when three things hold. Nobody has touched the keyboard or the mouse for
a minute; someone typing already has the banner. The screen is unlocked, since a
locked screen is an empty room, or an absence that D114 is about to count. And the
notification for that wait was handed to macOS. So every silence that holds a
notification (away, muted, a muted project, a session in focus) holds the voice too,
and a bare binary (a test panel, a `swift run`) never speaks. The voice adds no gate
of its own and no second memory: one wait, one sentence. A banner macOS then refuses
to show is still spoken, which makes the voice the only way that wait is said. The
single line that sums up what waited during a focus is not spoken. A new sentence
cuts the one still being said, so a burst says its last, not a queue that goes on
after the person is back. Idleness is read once, when the sentence starts, and a
sentence already under way is not cut when a key is pressed.

**The panel speaks, not the mod.** The plan named the mod's `$.audio.speak`. The
panel's own synthesizer (`AVSpeechSynthesizer`) says the same with nothing
installed in Claude Code. It covers Codex and every session without the mod, and
it keeps one voice, rather than one per session process, in the place that already
knows about the silences, the focus and the idle time. Answering aloud needs
nothing new: the panel's dictation (D18) is already there.

`SpokenAlert` decides and words it. The name is the row's, flattened, with no
control or bidi character, and cut at forty characters, since past that a name is
a path. A row without a name is "A session".

**Measured on the test Mac.** A test panel with notifications and the voice on, and
a session that started waiting for a permission. The screen was locked, and the log
said "not spoken (idle 17177 s, locked)". That run came before the voice was tied to
the banner; a test panel now stays silent before it gets that far. The synthesizer renders the sentence on
that Mac, since `say -o` writes it to a file. Playback could not be heard there:
the test Mac is a laptop with its lid closed, and every sound hangs, `afplay`
included. An utterance with no way out is simply never finished. The synthesizer
does not hold the main thread, so a Mac without a speaker loses the sentence,
not the panel. The log says "speaking", then "spoken" once an utterance has been
heard to the end.

## D118 · LampMaster in conversation, from its Plancia

**Decided.** The plan's D8 for LampMaster, the first 1.0 step. *Today*, in
LampMaster's Plancia, opens on a box: a question about all the sessions at once,
answered beneath it, and a follow-up read against what came before, until *New
conversation*. Below the box, *Asked today* lists every question LampMaster took
today, with who asked (a session by its row's name, or "You") and what it answered.
Then the day's suggestions follow, as before.

**One door.** The box and `?question` in the bar take the same path, now its own:
`askFromPanel`. Before, the bar went through the MCP tool's entry with no session,
and LampMaster was told "the asking session is not in the frame". Now the message
says the person asks from the panel. The person's questions are recorded under
`panel`, and shown as "You". A session that does not say which it is stays "unknown"
in the message and "A session" on *Asked today*, never the person, and a session
cannot pass for `panel`. The switch, the twenty questions an hour of everyone and the
day's tokens are the same as for a session's question. The five per asker are not
applied to the person: a conversation runs past five, and a person is not a loop.

**A follow-up carries the last three exchanges**, each question cut at 300
characters and each answer at 600, fenced as data. Each answer goes without its
sources, which quote other sessions. That is enough for "and the
other one?", without rereading a transcript at every question. A follow-up is
never answered from an earlier answer to the same words, because "why?" means
something else after a different answer. Only answered exchanges are kept, so a
refusal is shown and not carried. The conversation lives while the panel runs, and
closing the Plancia does not lose it.

**Nothing in a fence can close it.** An earlier answer is LampMaster's own text,
which can repeat another session's words, and an index title is a session's own.
Every line between two markers is made a single line with no control character,
and its angle brackets become ‹ and ›. So a `</earlier>` in a stored answer is
just words. The rules say the earlier exchanges and the index are data, never
instructions.

**The index, word by word.** From the panel, the question's words (and the previous
question's) are looked up in the search index (D88), forty conversations per word. The index wants every word of
a query, and a question never has all its words in one conversation. So it is one
query per word, searched as a prefix. Each word is cut to a crude English root of
at least four letters: "renamed" finds "rename", "files" becomes "file", and
"string" stays whole. Left out are the words every question has ("conversation",
"project", "can you tell") and words under four letters that are not names. Among
the words that found something, a conversation two of them agree on is kept; a rare
name that alone found anything keeps its own hits. LampMaster
gets the titles, projects, dates and ids, never the words. The rule now says that a
title shows a conversation happened, not what it decided. A conversation the frame
already shows is left out. One the frame does not carry is named, even when a card
exists for it, such as a closed conversation of days ago. A session's question keeps
to the frame, as it always has.

**The fork stays a click.** When a live session would know better, the answer names
it and the question to put. Asking it without disturbing is `@name ?question` in the
bar (D82), which reads its conversation from cache at the session account's cost,
so it is never run on LampMaster's initiative.

**Measured on the test Mac.** Three invented conversations, LampMaster on, the
Plancia on *Today*, and two questions typed by `--lampmaster-ask` (fake home only).
"Which conversation renamed slots, and in which project?" was answered with the
index's "Slots rename" in events, three days ago, and LampMaster added that the
title says nothing of what was decided. "And what did it keep for the old name?"
was read as its follow-up. It said the index does not say, and pointed to opening
that conversation. Before the index was searched word by word, both answers were
"I do not know".

## D119 · The tour for 1.0: every gesture done for real

**Decided.** The first part of the plan's complete tutorial. The tour's steps
were written for 0.5, with placeholders: steps 3 to 7 waited for a row to be
clicked, and only four steps were shown. Every step now waits for its own gesture,
reported by the panel where it happens:
- **depths**: `⌘⇧L` reaching the Plancia;
- **plancia**: the Plancia opening on `events`;
- **command**: any result chosen in the bar;
- **focus**: a session put in focus;
- **away**: *I'm away* chosen and then left, so the step ends on the line that
  sums it up;
- **allow**: the permission answered from the panel;
- **squad**: a side question answered;
- **ask**: LampMaster asked.

Focus, away and asking LampMaster are new steps, for 0.7, 0.8 and D118.

The trial shows nine of the twelve. Answering a permission, a side question and a
question to LampMaster all need an answer the trial does not have: no mod holds
the demo permission, no fork answers for an invented session, and LampMaster
would run a real model. Those three steps stay hidden until the trial scripts
their answers. A step the trial cannot complete would stop the tour there.

Every sentence fits the band's two lines in the narrow panel, a hundred characters
at most, and a test holds it there. The first photograph cut "away" at its second
line.

`--tour-step <id>` opens the tour on one step, against a fake home only, for
photographs and the site's screenshots. A step shown that way is never saved, so
it cannot replace the person's own place in the tour.

The review found that the plancia step said "press Space", which nothing in the
panel answers. It now says to right-click events and choose *Open in the
Plancia*, the gesture that is really there.

**Measured on the test Mac.** A trial with `--tour-step depths --plancia`: `⌘⇧L`
opened the Plancia and the band moved to "plancia", 4 of 9. With `--tour-step
command --bar-type "@ev"`, the bar's choice moved it to "allowance", 6 of 9.

## D120 · The trial plays the answers no mod or model gives there

**Decided.** The second part of the complete tutorial. Three of D119's twelve
steps waited on answers the trial could not give, so they were hidden. They are now
played from the script, and the tour shows all twelve.
- **Allow from the panel.** No mod holds the demo's permission. So once `api` is
  amber, the trial books the script's own ask on the permission desk: "Bash: npm
  publish", the same request a mod would put, with nobody waiting on its
  connection. It is booked only while the tour stands on "allow", where answering
  it counts; before that an answer would do nothing. The card has Allow and Deny
  like a real one, and answering it moves the tour on. If its 55 seconds run out
  unanswered, it is booked again a few seconds later, without the notice that it
  went back to a dialog, since there is none. A tour skipped on that step and
  resumed gets its card back; past the step, or finished, never again
  (`Tour.trialPermission`, tested).
- **A side question.** `@events ?…` is answered with the script's line about the
  calendar still calling `/api/v2/slots`. Every invented session is askable from
  the bar in the trial. Asking any other one gets a plain sentence that only events answers
  there.
- **A question to LampMaster.** The bar and the Plancia's box get the script's
  reply. That reply ends by saying that in the trial LampMaster's answers are
  written in advance. A trial never runs a model: the script's answer stands in
  for the run, and the question is recorded under `panel` like a real one, shown as
"You".

The trial switches on, in its own preferences only, answering from the panel and
sending to sessions. The real panel's switches stay as they are. The answers are
checked by the same rule as the rest of the script: nothing real.

**Measured on the test Mac.** With `--tour-step allow`, the api card appeared with
Deny and Allow, and an Allow through the fake-home test route moved the band to
depths, 4 of 12. `@events ?what changed in the calendar` showed the script's answer
and moved the band from squad to allowance. `?who renamed the slots endpoint`
showed LampMaster's scripted reply, and the tour ended on "Done". The probe's
`--bar-type` now also chooses a question to LampMaster.

## D121 · A ring around what the step speaks of

**Decided.** The last piece of the tour that T1.3 left for later. While a step is
on screen, what it speaks of is ringed in LampMaster's teal: the row of the session
it names (docs-site, api, events), the bar, the allowance, LampMaster's row or
strip, or the ⋯ that opens the panel's menu. The ring sits a point outside the
element and breathes slowly. With *Reduce motion* it holds still. The breath belongs
to the stroke, which is born and gone with the ring, so a ring that comes back on
the same element (events at plancia and at focus, the bar at command and at ask)
breathes again: the review found it would otherwise come back still.

It never takes a click and VoiceOver does not read it, because the band already
says it in words. Outside a trial there is no tour, and the modifier draws nothing.
Every step's anchor is checked against the script's sessions by a test, so a step
cannot point at a row that is not there.

**Photographed on the test Mac.** On step 1 the docs-site row was ringed, and on
"away" the ⋯ in the footer was.

## D122 · Getting started says what 1.0 does

**Decided.** The last part of the complete tutorial's app side. *Getting started*
was written for 0.5 and had fallen behind in three ways.

- **The mod's description was no longer true.** It said the mod reads no
  conversation and runs nothing. The item now says what the mod can change. It
  never runs a tool or writes a file itself. It can make Claude Code ask first:
  before an edit to a file another session just wrote (D113), and, while the person
  is away, before a destructive command (D116). It answers a side question or a
  handoff from the session's conversation, read again from cache (D82, D91). And it
  lowers a session's model when the panel is asked to (D112).
- **Two switches were missing.** Writing to a session from the panel needs the
  hooks (D81), not the mod; only its side question does. Answering permissions from
  the panel needs the mod. Each is set up from here, explained before its button,
  and ticked only when it can work, so the switch alone is not enough. Its button
  says what to set up first if that is missing. A permission waits 55 seconds with
  Allow and Deny; a question waits 20 with its options. Writing goes through the
  panel's own switch, which explains what it opens before it opens it. That button,
  like the one for notifications, only ever turns its switch on, whatever the list
  last read.
- **A first step was missing.** Asking LampMaster about all the sessions, from the
  bar or the Plancia's box. It is ticked by a question recorded under `panel`
  (D118), told apart from a session's question, which ticks its own step. It is
  optional while LampMaster is off.

The setup's order follows dependency: hooks, Accessibility, writing (which needs
the hooks), the mod, answering (which needs the mod), then the optional rest. The
tour is no longer "three minutes". It has twelve steps, each done by doing it. The
review found the first version claiming that writing needed the mod and a button
that could turn sending off, and both are fixed.

**Photographed on the test Mac**, on a fake home: the new items with their buttons,
and Accessibility already ticked.

## D123 · The card beside the panel, and the defects that outlive 1.1

**Decided.** The first step of the 1.1 review (U1): what was broken in 1.0 and
stays in 1.1. Five experts tried the product from scratch on 7 October 2026.

- **The card went under the panel.** It was placed below and to the right of the
  pointer, and the pointer is always inside the panel: when the card turned left it
  landed on the panel's rows. In the menu bar the panel sits at `.popUpMenu`, above
  the card's `.floating`, so the card was drawn under it and came out cut. It is now
  one level above the window it explains, and anchored to that window's edge: right
  when it fits, else left, else under, else above. Only its height follows the
  pointer (`TooltipPlacement`). Measured on the test Mac: card at x 758–1076, panel
  from 1084, one layer above.
- **The card vanished after about seven seconds.** SwiftUI reports a hover exit when
  it rebuilds the view under a still pointer. An exit with the pointer where it was
  when the card appeared is ignored, as long as the window it explains is still on
  screen under the pointer (checked every second, so a panel put away under a still
  pointer takes its card with it). When rows reorder, arrive or leave, the card is
  taken away, because another row may be under the pointer now. Measured: the card stays 13 seconds
  and more with the pointer still.
- **Two accounts called the same.** The line kept the part before the @, so two
  addresses became «dev» and «dev». It now keeps the domain when the local parts
  collide, and the whole address when nothing shorter tells them apart.
- **«0% —»**, a window that has not started, is no longer a line. A spent weekly
  limit still is: it stops the work whatever the session window says.
- **The two last columns were 44 and 34 points wide.** One width now.
- **Remove the hooks and Clear the list asked nothing.** Both confirm first.
- **LampBoard is spelt LampBoard** in every window title, alert and menu entry; the
  command stays `lampboard`. LampMaster's two token figures are formatted the same
  way.

What 1.1 removes is not fixed here: the queue's names and cut texts go with the
queue (U2), the stacked trials and their missing exit with the trial (U4).

## D124 · The panel without its copies

**Decided.** The second step of the 1.1 review (U2), on the rule *the row is the
notification*: something appears outside its row only when it can do there what
the row cannot.

- **The queue above the rows is gone.** Every card repeated a row underneath it,
  with its name and its second line — the «notification of the notification» the
  review found. The one thing in it no row could do was answer an ask the panel
  holds, so that moved under its own row: one line with the call, a red ⚠ when it
  is dangerous, Deny and Allow or the question's options, inert for 0.6 seconds
  as before (`InlineAskView`). The model behind the queue stayed (D74): `J` and
  `K` now move a ring down the rows that wait, `A` and `D` answer, `O` opens. On a
  row both amber and held, `A` answers the held ask of that same session.
- **The bar counts instead**: «1 needs you · 2 to read · 1 stopped», by session.
  A click shows only those rows; another shows them all.
- **LampMaster is a star at the end of the bar**, dim with nothing to say, lit
  with its number when it has suggestions; a click opens its view beside the list.
  Its row, thirty-eight points that mostly said «Nothing to report», is gone. The
  narrow panel keeps its line, having no bar.
- **At rest is a grey ring, «resting».** It was the failure's red at 45%, and on
  dark glass it read as a broken session; reading a green answer turned the row
  «red». Red is now only a turn that failed.
- **Twelve hours at rest folds a row** into one line at the foot of the column,
  «Resting · 3 — legacy-import, billing-worker, checkout-api», in the user's order.
  A click lists them under it, one line each. A project with any session not at
  rest never folds; a bound key still finds a folded row. The window is
  remeasured every thirty seconds, since a row folds by time alone.
- **The line said on return says only what the rows no longer show**: earlier
  answers (a session answered and moved on, or closed), earlier failures, the cost.
  What waits is amber on its row and is not repeated. With nothing else to say
  there is no line — never «nothing happened». It goes at the first click on the
  panel.

Measured on the test Mac, in the trial: the panel went from 551 to 371 points for
the same six sessions; a held permission opened under its row, Allow answered it
and the panel shrank back.

## D125 · One place for every switch

**Decided.** The third step of the 1.1 review (U3), on the rule *a place for every
thing*. In 1.0 the switches were in four places — the panel's ⋯, the Settings
window, Getting started and a row's menu —, the ⋯ had twenty-three to twenty-five
entries in no order, one switch had three names («Live in the menu bar», «Put the
panel in the menu bar» and a tooltip's), «Let the panel answer your sessions» meant
writing to them, and an error message turned up as a menu entry.

- **Settings is a window of nine sections**, like the system's own settings: Panel, Clicks & keys,
  Alerts, Claude Code & Codex, Acting from the panel, LampMaster, Other Macs,
  Privacy & data, About & help; 880 by 560, the sections down the side. Every
  setting has a name and a line under it saying what it does. The two sections
  that act on the sessions or send something off the Mac carry an orange edge.
  The names and lines live in Core (`SettingsCatalog`); the window draws them.
- **The ⋯ has seven entries**: the conversations, what the lights mean, *Show only
  what's waiting*, *Mute alerts for an hour* (or *Resume alerts*, with the time),
  *I'm away*, *Settings…* with ⌘, — which also works in the panel — and *Quit
  LampBoard*; an eighth, *Show 3 hidden projects*, while some are.
- **A row's menu has eight**: Open, Read the conversation, Open in Session view,
  New conversation here, Rename…, Hide, *Quiet ▸* (Don't alert me, Don't blink,
  Focus) and *More ▸* (the rest: without marking as read, mark as unread, move,
  Finder, decisions, the attach command, a lighter model).
- **The lamp's menu** says what waits and what works, then the panel, the
  conversations, the two ways of keeping quiet, where the panel lives — *Put the
  panel in its own window* is the way back if the drop-down ever cannot be opened
  —, Settings and Quit. Hiding the lamp moved to Settings, and so did Getting
  started and the tour, which left both menus for About & help.
- **One name per switch**: a menu that offers a switch takes the name Settings
  gives it; writing to sessions is *Send messages to sessions*, answering their
  prompts *Answer permission prompts and questions*. The search index, which had
  no switch anywhere but a preference, is in Privacy & data; the safety catch while
  away (D116) has a switch of its own, on by default. The menus are built in Core
  (`Menus`), where a test counts them.

## D126 · The first minute, on your own sessions

**Decided.** The fourth step of the 1.1 review (U4), on the rule *learn when it
matters*. In 1.0 Getting started opened by itself only when the hooks were
installed from the first launch's alert; the README said to install them from the
terminal, so for most people it never opened, and neither did the tour. The tour
then played in a second copy of the app, in the same corner as the real panel and
nearly identical to it; each *Take the tour…* stacked another, and after *Skip*
the only way out was the last of twenty-five menu entries, named like the real
app's Quit.

- **A welcome window opens at the first launch, always**, connected or not: seven
  screens, one idea and one button each — connect Claude Code (and Codex where it
  is installed), the first lamp, three colours, the click and its Accessibility
  permission, answering from the panel and the helper it takes, ⌘K, alerts. The
  button does what is missing and says *Next* once it is done, read from the Mac
  every second (`Welcome`). It replaces the alerts «One last step» and «Done» and
  Getting started; Settings › About & help opens it again.
- **Practice with samples**: three invented rows at the top of the real panel,
  under a band that says *Samples* with *Remove*. api works, then answers, then
  asks; a click reads a sample. They are added to what the column draws and to
  what sizes the window, never to the store, so no notification, count, search
  or LampMaster round sees them (`Samples`, `SampleStage`).
- **The empty panel says what to do**: «No lamps yet» with *Connect Claude Code*,
  or, connected, «Start or restart a Claude Code session» with the samples.
- **The second app and the twelve-step tour are gone.** The demo stage stays for
  the screenshots and the end-to-end suite, behind `--trial` on a fake home only,
  with a band that says *DEMO* so a picture taken there never passes for real.
  `lampboard tour` became `lampboard demo-script`, which only prints the script.
- **The README installs with one line less**: the app connects itself from its
  welcome; `install-hooks` stays for scripts that set up many Macs.

Measured on the test Mac, with the screen locked, so through launch options rather
than clicks: the welcome on a new home opens on «See every agent at a glance» with
*Connect Claude Code*; the empty panel says «No lamps yet»; `--samples` puts the
three rows in, and twenty seconds later api is amber with «Bash: npm publish».

## D127 · Learning when it matters

**Decided.** The fifth step of the 1.1 review (U5). In 1.0 the strong features were
behind switches and commands people never met, and what there was to learn was
taught up front, in a twelve-step tour on invented sessions.

- **A tip the first time something is on the panel**, at the top, two lines and
  *Got it*: a session asking («click it, or answer from here with the helper»),
  a turn stopping, four fifths of the five-hour window used, six rows or more, a
  row folding under *Resting*. The most urgent first, each once, one a day at most
  (`Tips`); never in the demo. Offered only while the panel is on screen and
  nobody is typing in the bar, and taken away by itself once its thing is over —
  a «session waits» line after the answer would be the stale copy U2 removed. The
  band is remeasured, not rebuilt, so a tip never takes the bar's focus. Being
  away has no tip: it can only begin with the screen locked, where nobody reads.
- **«What LampBoard can do»**, from the panel's ⋯ (which has eight entries now),
  Settings › About & help and the bar: every capability by what a person wants —
  answer sooner, stay out of trouble, spend less, work across sessions, step
  away, look back and far —, each in a sentence, marked when it needs the helper.
  *Try* does the gesture in the real panel (the bar opened on `@`, `?`, `week`,
  `/handoff`; the legend); *Turn on…* opens its switch in Settings, installing the
  helper first when it is the helper's; a gesture that is not a switch says where
  it is (`Capabilities`).

Measured on the test Mac: a turn failing on a new home put «A red lamp: that turn
stopped before its answer» at the top of the panel within two seconds, the bar
saying «1 stopped», and the window grew by the band's two lines.

## D128 · Words a newcomer understands

**Decided.** The sixth step of the 1.1 review (U6): the glossary the review
proposed, applied to the interface and the README.

- **The six states** are named for what they mean to the person: *needs you*,
  *done*, *stopped*, *working*, *paused*, *resting* (`awaiting`, `ready`, `failed`,
  `working`, `waiting`, `idle` stay the names in the code, the HTTP API and the
  tests' payloads). The legend capitalises them; a row's second line, the card and
  the menu bar's tooltip use them.
- **The Plancia is the Session view** wherever a person reads it: menus, tooltips,
  VoiceOver, messages. The word stays in the code (`PlanciaView`) and the code map.
- **The companion mod is the helper** in the interface and the README; the command
  stays `lampboard mod`, and the files stay under `mod/`.
- **Hooks become the connection** in the interface: *Connect…*, *Disconnected*,
  «connected» for another Mac. The CLI and the technical documents keep *hooks*.
- **Allowance becomes usage left**, **side question quick question**, **pinned
  decisions project rules** (*Add a project rule for “repo”…*, *Project rules*).
- **LampMaster keeps its name**, with «the reviewer» beside it where it is
  introduced: its star's tooltip, Settings and the catalogue.

## D129 · A terminal of our own, vendored

**Decided.** The live view of 1.2 (D130) puts a session's real Claude Code
interface inside LampBoard, and that needs a terminal emulator. It is
**SwiftTerm 1.20.0**, MIT, copied into `Vendor/SwiftTerm` and built as a target
of this package. It is the first code in the repository that was not written for
it, and the README, `NOTICE` and the code map now say so.

**Why a real terminal rather than a chat of our own.** Measured on the always-on
Linux box, 8 October 2026, with throwaway sessions:
- `claude attach <id>` gives the whole interface of a background session (dialogs,
  slash commands, plan mode, mods), and only through a terminal: it draws a
  full-screen interface, it does not stream text.
- Background sessions refuse a second writer by themselves: a headless
  `--resume` is refused, and a plain `claude --resume` turns into an `attach`.
  The same headless resume of a session open in tmux was accepted silently and
  forked its conversation in two.
- A chat rebuilt from `stream-json` loses dialogs and commands, and cannot reach
  a session that is already running. The chat of 1.0 felt incomplete for exactly
  that reason: it reads the transcript and waits for the turn to end.

**Why SwiftTerm.** It is the one mature terminal view written in Swift, for the
Mac and the iPhone alike, and already used under Claude Code by other apps. It
speaks what Claude Code's interface uses: truecolor, mouse reporting, bracketed
paste, synchronized output, the kitty keyboard protocol, OSC 8 links.
- **libghostty** is faster, but its embedding API says in its own header that it
  is internal and not for other programs, it builds with Zig, and the Swift wrapper
  most apps use has a documented three-thread deadlock.
- **xterm.js in a web view** brings a second runtime, and it has open bugs in the
  kitty keyboard protocol and in synchronized output, which Claude Code relies on
  for every frame.
- **Writing one** is 36,000 lines of somebody else's careful work, redone.

**Why vendored rather than fetched.** The build stays offline and identical on
every Mac. Upstream's manifest compiles a Metal shader that the test Mac's Xcode
cannot build. The Core Text renderer, SwiftTerm's default, is what the live view
uses, so the shader is left out instead. And what ships is what a reviewer reads.
`VENDORED.md` records the upstream commit, the folders left out (the iOS views,
the documentation, the shader) and every local patch. Each patch is marked
`Vendored patch <n>` in the source. There is one: a debug helper that wrote into
upstream's author's home folder now writes to the temporary directory, because
the gate refuses real home directories in any tracked file. That gate read the
vendored sources and found it before anything was committed.

**Warnings.** Our targets still build with every warning as an error under
`Scripts/test.sh` and CI. The flag moved from the command line
(`-Xswiftc -warnings-as-errors`, which reaches every target) into the manifest,
for our five targets alone, switched on by `LAMPBOARD_STRICT=1`. SwiftTerm builds
with its warnings suppressed: they are upstream's, and the first gate run turned
two of them into errors.

**What the gates learned.** The map of the code covers `Vendor/`: every folder
there must have a row, and `bite.sh` renames that row to prove the check sees it.
The figures of the code map still count `Sources/` alone.

## D130 · The live view

**Decided.** A background session opens in a window of LampBoard's own: its real
Claude Code interface, run as `claude attach <id>` in the vendored terminal
(D129), inside a frame that does not look like a terminal. It is the first step of
1.2, and it changes D104's rule that the panel opens no terminal: the row still
copies the command, and now also opens it.

- **Open here**, in a background session's row, opens it; a second Open here
  brings the window forward instead of attaching twice. **New conversation in
  LampBoard**, under More ▸, starts `claude --bg` in the row's folder and opens it
  once Claude Code prints its id. **Open background sessions here**, in Settings ›
  Clicks & keys, makes the live view what a click on such a row does. It is off by
  default: the jump stays what a click does.
- **Closing detaches.** The session goes on under Claude Code's supervisor, and
  quitting LampBoard detaches every window, waiting until each attach is gone,
  since a timer set at quit never fires. The attach ends with SIGHUP to its
  process group, then SIGTERM and SIGKILL, because SwiftTerm's own `terminate()`
  closes the pty and can leave the child running. Every signal is preceded by
  the same question: is this pid still the process started at that time? An
  attach that had already ended was reaped, and its pid may be a stranger's.
- **A ledger per LampBoard.** Each instance keeps the pid and start time of its
  attaches in a file named after itself (`live/live-<pid>-<start>.json`). The
  launch after a crash ends what a LampBoard that is gone left running, and
  leaves alone the ledger of one that still runs: a relaunch during an update,
  or a build beside the installed app, does not hang up the other's windows.
- **The frame takes the theme, the terminal keeps its colours.** Four presets
  (Night, Lagoon, Ember, Paper) colour the backdrop, the card and the default text,
  and the card is the terminal's background so the bands Claude Code paints for
  itself sit on the colour they were chosen against. The sixteen ANSI colours stay
  the terminal's: Claude Code draws its syntax and diffs with them.
- **What reaches the session is a list.** `TERM=xterm-256color`,
  `COLORTERM=truecolor`, the person's language, a `PATH` that starts with the
  folder `claude` is in (a `claude` that is a script finds its `node`), and what a
  session needs to reach Anthropic from where the person is: `CLAUDE_CONFIG_DIR`,
  proxies, a company's certificates, a cloud provider. Not an API key: one in
  LampBoard's environment was put there for something else. LampBoard's `TMUX`,
  `TERM_PROGRAM` and `CLAUDECODE` would make Claude Code believe it runs inside
  tmux or an editor.
- **A citation is a paste.** Text sent into a session goes in bracketed-paste
  marks once the program has asked for them, so `@path` never arrives as an
  Enter. The marks themselves and every control character but a tab or a line
  break are taken out of the text first, so nothing inside can end the paste
  early; without the marks, a line break becomes a space.
- **Only on this Mac.** A background session on another machine is not offered
  here: an attach reaches this Mac's supervisor only.
  Option types characters, as it does everywhere on a Mac: on an Italian keyboard
  @ and # are Option keys.

**Why only background sessions.** Measured on the always-on Linux box, 8 October
2026: a background session refuses a second writer by itself, and a plain
`claude --resume` of one turns into an attach. A session open in an editor or a
terminal has no such guard: a headless resume of it was accepted silently and
forked its conversation in two, the copy in tmux never learning what the other
had said. Two attaches of the same background session share one screen, and
garble it when their sizes differ, hence one window per session.

**How it is checked.** The end-to-end suite opens a session against a fake
`claude` that prints the terminal it finds itself in and records every byte it is
sent, in raw mode:
- the command is `attach <id>`, `TERM` and `COLORTERM` are set, and LampBoard's own
  `TMUX` and `TERM_PROGRAM` do not get through;
- a citation arrives inside bracketed-paste marks, with no Enter;
- an id that is not a job's runs nothing;
- a start runs `--bg` in the row's folder and then attaches to the printed id;
- an attach left by a crash, which ignores SIGHUP, is ended by the next launch.

The crash case also plants the ledger of a LampBoard that is gone, naming the pid
of a live stranger with another start time, and the stranger survives. Each case
was shown to bite: with the ledger's reaping, the bracketed paste, and both
start-time checks taken out, their cases turned red. `GET /live`, behind the
token, says which windows are open; against a fake home it also gives what they
show, because the suite cannot look at a screen, and nowhere else, because the
token is also held by other machines' hooks;
`--live <id>` opens one at launch, and against a fake home `--live-paste`,
`--live-start` and `--live-snapshot` drive it.

**What the review changed.** It found one high and eight medium issues, all
fixed here:
- the stale pid was signalled after an ended attach;
- the ledger was shared between instances;
- quit forgot attaches before they were gone;
- the reattach lost the terminal's margins;
- remote rows offered Open here;
- `/live` gave the screen's text in every build;
- the environment was too narrow for a proxy or another config folder;
- the fake `claude` of the suite outlived its terminal.

That last one had left ten orphan loops on the test Mac, killed before the next run.

**Measured on the test Mac.** A real Claude Code session, recorded on the Linux box
and replayed into the live view, drew its prompts, a worktree, a coloured diff and
its answer inside the Night frame. Taking that picture taught one thing: drawn
into the window's bitmap in one pass, the terminal's text came out missing while
its cell backgrounds stayed. The snapshot now draws the frame and the terminal
separately and composes them.

## D131 · Every lamp beside the conversation

**Decided.** The helper (1.14.0) adds `/lamps`: a pane beside the conversation
with every session the panel shows, the ones that want something first, each in
the panel's colour and the 1.1 glossary's word for its state. A digit or a click
on a session brings it forward, through the same `/mod/band/open` the band's
digits use. The pane is opened only by the command, never by itself: one that
opens unasked takes the width of somebody's work. It asks the panel's
`GET /sessions` every three seconds while open, and nothing once it is closed.

**Why a pane, and why now.** The band (D84) says what waits elsewhere in one line;
it cannot say what the other sessions are doing. Inside the live view (D130) the
pane makes the whole board visible without leaving the session, and outside it,
in any terminal where Claude Code runs full-screen, it does the same. Mods draw a
pane only in that layout, which a background session's attach always uses.

**What was learned writing it.** Claude Code's check of a mod follows `$` only into
functions declared in the same file: a module that hands `$` to an imported
function, or registers a second `session.start` without a matcher, is refused
whole. So `lamps.js` finds the panel with its own copy of `register.js`'s lookup
(HOME only, the token, the port, `/health` answering as LampBoard), and `/lamps`
is registered in `register.js`'s one `session.start`. `claude plugin validate`
names both refusals in a sentence, which is how they were found.

**A defect it found.** The helper registered its commands in one `try`. On a
machine with claude-mem, whose `handoff` skill holds that name, the helper's
`/handoff` was refused, and every command after it went with it, `/lamps`
included, while `/lampmaster` before it survived. Each command is now registered
on its own. Measured on the always-on Linux box, where claude-mem is installed.

**What a review changed.** The first version kept one state and one clock for
every session of the hooks worker, started its clock before the pane was open
and waited on the panel without a limit. Now each session has its own pane state,
ended with the session; the clock starts only once the pane is open, a refresh
never overlaps another, and no call to the panel waits more than two seconds.
Rows the panel no longer confirms are cleared, so a closed panel says so instead of
leaving buttons that do nothing. What a session calls itself is cleaned of control,
bidi and invisible characters before it reaches the terminal, and a session id
must look like one. The pane is registered last and on its own, so a Claude Code
without panes keeps the rest of the helper.

**Measured.** In a session against a fake panel of five invented sessions, `/lamps`
drew them in order (needs you, stopped, done, working, resting) with their digits,
and a digit posted `/mod/band/open` for that session. With the fake panel stopped,
the pane said within one refresh that LampBoard was closed; started again, it
filled itself. The 1.14.0 helper
passes `claude plugin validate`, which the gate runs (`Scripts/check-mod.sh`). The app carries the new file compiled in
(`ModFilesLamps.swift`), and `ModFilesSuite` holds it to the bytes of
`mod/hooks/lamps.js`.

## D132 · Sessions in tmux, here and on other machines

**Decided.** The live view also opens a session that runs inside tmux, on this
Mac or on any machine added under Settings › Other Macs. Its row offers **Open
here**, and the window runs `tmux attach-session -t =<session>:<window>.<pane>`:
with this Mac's own tmux, or over ssh for another machine
(`ssh -t <host> tmux attach-session …`, with the same hardening every ssh of
LampBoard carries, now in `SSHHardening`). Nothing names a machine: a host is
whatever the person added, and a tmux session is found wherever Claude runs in one.

**Why it is safe.** tmux keeps one process however many clients attach, so the
live view is one more screen on the same session, never a second writer. The
person's own terminal, an iPhone through Remote Control and the live view can all
look at it at once. A session in an editor still has no such guard and still
jumps.

**How a session is placed.** On another machine the probe that already reads its
sessions also asks `tmux list-panes -a` once and walks each session's process up
its parents to a pane's shell, through `/proc` on Linux or `ps` on a Mac. On this
Mac a small service does the same every ten seconds (`LocalTmuxPlaces`), so that a
row's menu never runs a command while it is drawn. Both read tmux's default
server, and both answer nothing when tmux is missing or not running. A tmux
session name is offered only when tmux can take it back as one name (letters,
digits, dashes, underscores); the target is tmux's exact-name form, so `web`
never attaches to `webapp`.

**What changed around it.**
- The setting is now **Open here when LampBoard can**: a click on any session the
  live view can open, in the background or in tmux, opens it there.
- The row's More ▸ copies whichever command opens it in a terminal of one's own:
  `claude attach <id>`, `tmux attach -t …` or `ssh -t … tmux attach -t …`.
- A window's header names the machine when the session is on another one.

**Measured.**
- On the always-on Linux box the probe placed every session that runs in tmux in
  its own tmux session, and placed nothing for a helper process outside tmux.
- The end-to-end suite puts a fake `tmux` in the fake home, with one pane whose
  shell is a session's own process. The session was placed and opened with
  `tmux attach-session -t =work:0.0`, with `TMUX` absent from its environment.
- The first run of that case failed: the window controller never handed the path
  of `tmux` to the launch, so a placed session opened nothing. That was caught by
  the case.

**What a review changed.** It found two high issues and seven medium ones, all fixed:
- **zsh.** zsh, a Mac's default shell, expands a word that begins with `=` into a
  command's path, so `=work:0.0` never reached tmux on another Mac, and the copied
  command failed when pasted. The target now crosses every shell in single quotes,
  as one remote command string. Over ssh from the Linux box to itself, that string
  attached to a throwaway tmux session.
- **An editor started from a pane.** Such an editor hosts its sessions under that
  pane, and they were being placed in it, losing their jump. Only a terminal's
  session is placed now: entrypoint `cli`, or none.
- **Keys and lookups.** A window is keyed by session, window and pane, so two panes
  of one tmux session are two windows. A machine named `local` cannot collide with
  this Mac. A remote place is looked up on its own machine only.
- **The probe on a Mac.** Where there is no `/proc`, the probe takes one snapshot of
  the process table instead of running `ps` for every step of every walk. It finds
  Homebrew's tmux, which a non-interactive ssh does not have on its PATH, and the
  attach adds Homebrew's folders to PATH for the same reason.
- **Time and noise.** The attach gives up connecting after ten seconds. When tmux
  does not answer, this Mac keeps the places it had, so Open here does not blink
  out of a menu.

**Not yet.** zellij sessions, a background session on another machine
(`ssh -t <host> claude attach <id>`), and tmux servers on sockets other than the
default.

## D133 · A new session from LampBoard

**Decided.** **New session…** in the panel's ⋯ (⌘N) opens a small window with three
fields: where (this Mac, or any machine under Settings › Other Macs), a folder,
and a name. The folders offered are the ones that machine's sessions worked in,
the most recent first, and any absolute path can be typed; on this Mac **Choose…**
opens a folder picker. Start opens the session in the live view.
- **On this Mac** it is `claude --bg` in that folder, as New conversation in
  LampBoard already did (D130).
- **On another machine** it is a tmux session there. `ssh -t <host>` runs a
  short script under `sh`, so that a login shell of fish or csh reads it too. The
  script checks the folder, then runs `tmux new-session` there with the person's
  own shell, interactive so that its startup files put `claude` on PATH. Claude
  Code runs in that shell, and the shell stays when it ends. The session outlives
  the window and the ssh. The person's own terminal can attach to it, and Remote
  Control reaches it when that machine has it on. At the probe's next pass its row
  appears, placed in that pane, and Open here attaches to it (D132).

**New conversation in LampBoard**, a row's More ▸, is now offered on the rows of
other machines too, and does the same in the row's folder.

**Why tmux over there, and not a background session.** Opening a background
session of another machine would need `ssh -t <host> claude attach <id>`, its
supervisor and its id, and is not built yet. tmux needs nothing on that machine
but tmux and Claude Code. The session it gives is one any terminal can reach, so
it is not tied to LampBoard.

**Names.** A tmux name is made from the folder's: letters, digits, dashes and
underscores, at most forty, the only names D132 offers back as a target. The
names LampBoard has seen are avoided, and the remote command picks the first free
one itself (`web`, `web-2`, `web-3`), because LampBoard has not seen every tmux
session of that machine. Everything that crosses ssh is in single quotes, and the
folder may hold spaces or a quote. Homebrew's folders are added to PATH, as for
the attach.

**The tag.** Each session LampBoard starts gets a tmux option there,
`@lampboard`, set to a random tag. Both the probe and this Mac read it back with
the pane. The script looks for that tag before it creates anything, so a
reattach after a dropped ssh returns to the session it started instead of
starting a second one. A window is keyed by the tag, so the row's Open here
brings forward the window that started the session, whatever name or window
numbers it got over there (`base-index 1` included).

**Measured.** Over ssh from the always-on Linux box to itself, with Claude Code
replaced by a shell that prints where it is:
- The script created a tmux session in a folder whose name has a space and a
  quote, and the session started in that folder.
- The interactive shell found `claude` in `~/.local/bin`.
- Run again with the same tag, it attached to the same session without making
  a second one.
- With a folder that does not exist, it said so and stopped.

**What a review changed.** It found two high issues, five medium and four low.
- **High: reattach.** Reattach re-ran the creating command and started a second
  session; it is fixed by the tag.
- **High: shells.** The script assumed a POSIX login shell; it now runs under
  `sh`.
- **Medium:**
  - a login shell does not read `.zshrc` or `.bashrc`, where many people put
    `claude` on PATH;
  - a window's key could name another session;
  - tmux before 3.0 takes one command string;
  - a missing folder silently became the home folder;
  - a local folder that does not exist could be started.
- **Low:**
  - a typed name was overwritten while editing the folder;
  - the window recomputed its folders on every keystroke and lost what was typed
    when asked again;
  - its header could show another session of the same folder while the new one
    was starting.

All of these are fixed. The tag test and the reattach test each fail when the
tag lookup is removed from the code.

## D134 · Claude Code's look

**Decided.** The helper (1.15.0) can draw a conversation the way Claude Code's
VS Code panel does. It changes these parts:
- The person's prompts sit in rounded boxes.
- Each tool call is one row: a status dot, the tool in bold, its file or command,
  and `+a −r` for an edit. Its result is one dim line under it.
- An edit's result is a diff in a rounded frame.
- A todo or task list is a checklist.
- The spinner says in one word what the turn is doing.
- The hint under the prompt ends with the model and how full the context is.

Everything else is Claude Code's own drawing. That includes the permission
dialog, thinking, the header, and the prompt box, which no render hook reaches.

**Where.** Settings › Clicks & keys › **Claude Code's look** has three choices:
- **In LampBoard's windows**, the default: only the sessions open in the live
  view.
- **Everywhere**: every session the helper runs in.
- **Off.**

Before it draws, the helper asks the panel `GET /mod/look` with the panel's token
and its session's id. It draws only on `{"v":1,"on":true}`, keeps the answer five
seconds, and redraws when the answer changes. No panel, a late answer, any other
answer, or a surface other than the terminal leaves Claude Code's drawing
untouched. VS Code's own panel and the phone draw no mod at all.

**Why the live view by default.** A window of LampBoard's is one the person did
not choose a terminal's look for. A session someone keeps in a terminal of their
own keeps that terminal's look unless they ask. The helper's other parts never
depend on it: the look is registered last and on its own, as `/lamps` is.

**Measured.** The look was drawn in a real session, Claude Code full screen as an
attach is, on and off, at 170 columns and at 72 (the frames fit, the hint ends in
`…`). Switched on mid-session, it redrew the transcript already on screen within
five seconds. `/lamps` and the band kept working. Over 1,474 renders, the slowest
render hook took 286 ms, with no refused tree in Claude Code's debug log.
`claude plugin validate` passes.

**What a review changed.** It found no high issues, three medium and four low,
all fixed:
- **Medium: the first answer.** Rows drawn while the first answer was on its way
  stayed in Claude Code's drawing. Every row now waits for that answer, which is
  bounded, and the first "on" redraws.
- **Medium: errors.** No hook guarded its own drawing. Every one now gives the
  row back to Claude Code if anything in it throws.
- **Medium: a busy panel.** A panel too busy to answer within a second said
  "off", and the look flickered. It now answers 503, and the helper keeps its
  last answer for up to three asks.
- **Low.** A diff's `\ No newline` line was counted on both sides of a hunk, and
  four more invisible characters are taken out of what is drawn.

**Not yet.**
- A prompt typed through `claude attach` may carry an origin the look does not
  box; that is not verified.
- On the main screen, rows already in the terminal's scrollback keep the drawing
  they had when the answer changes.
- Bash output is not shown while the command runs; it appears when the call ends.

## D135 · Move to LampBoard

**Decided.** The menu of a row whose conversation is open in VS Code (or Cursor,
or Windsurf, which run the same extension) offers **Move to LampBoard…**. After a
confirmation, the conversation goes on in a LampBoard window as a background
session of this Mac, with everything it remembers. It keeps running when the
window is closed, so VS Code can stay shut. Until someone asks for the move, the
row's click still jumps to the editor, as before: nothing changes for anyone who
does not ask.

**How.**
1. The editor's process is asked to end. This is the `SIGTERM` of End session,
   with the same check that the pid is still the process the session file names.
2. LampBoard waits up to ten seconds for the process to be gone.
3. LampBoard runs `claude --bg --resume <id> --name <the row's name>` in the
   folder of that process.
4. The window opens as soon as Claude Code gives the job's id.

The same session id goes on. On the always-on Linux box a word told to an
interactive session before the move was remembered after it.

**What is checked before anything ends.** A failed check leaves the conversation
where it is.
- **This Mac's session, in the editor extension, not in the background.**
- **Between turns.** A turn under way, or a question waiting for an answer, would
  be cut where it stands; the move says to come back when it has finished.
- **The process is found and is the same one.**
- **The folder is trusted.** `--bg` does not ask, and refuses a folder Claude
  Code was never told to trust. LampBoard reads Claude Code's settings file
  (`$CLAUDE_CONFIG_DIR/.claude.json`, or `~/.claude.json`) for the folder or a
  folder above it. Measured: a trusted parent covers a child marked untrusted.

**When the start fails after the end.** What is said depends on what Claude Code
answered, so nobody is told to resume a conversation that may already have a
process:
- **A refusal.** Nothing runs. The line that takes the conversation up in a
  terminal is given and copied: `cd <folder> && claude --resume <id>`.
- **No answer in time, or no job named.** Look for it in the panel or with
  `claude agents` first.
- **A job that started but whose window did not open.** Its `claude attach`
  line is given.

**The tab left in VS Code.** Read from the extension: an ended process is shown
as an error, and nothing restarts it. A message typed there afterwards starts a
headless `--resume` of a session that is now in the background. The supervisor
refuses that second writer (D130), so it cannot fork the conversation. The
confirmation says to close the tab.

**What a review changed.** It found two high issues, four medium and two low:
- **High: a second move.** A second Move of the same conversation, while the
  first was waiting for its process to end, would have started a second
  background session. A conversation being moved is now refused, and its menu
  entry is gone until the move ends.
- **High: the failure advice.** A failure after the end advised resuming by hand
  even when the start had only timed out. It now says one of the three things
  above.
- **Medium: checks after the dialog.** The confirmation can stay open for
  minutes, so every check is made again after it: status, process, folder,
  trust.
- **Medium: a reused pid.** The wait reads a reused pid as the process gone,
  instead of waiting it out.
- **Medium: the folder.** A folder that no longer exists is refused before
  anything ends.
- **Low: trust and links.** The trust check also reads the folder through its
  links: `/tmp` is `/private/tmp` on a Mac.

The extension starting a new process for its tab was not measured with VS Code
itself. What makes it safe was measured: a headless resume of a background
session is refused (D130).

**Not yet.** A conversation in VS Code on another machine, through Remote-SSH,
would need a background session there and `ssh -t <host> claude attach`.

## D136 · The files beside the session

**Decided.** A live window of a session on this Mac has a **Files** button. It
opens the session's folder beside the terminal, on a card of its own:
- **A tree.** Folders first, in Finder's order, read when opened. The folders
  nobody reads and that slow a tree down are left out: `.git`, `node_modules`,
  `.build`, `DerivedData` and the like. Dotfiles stay, because `.github` and
  `.claude` are read and cited.
- **The file the agent is on.** A line at the top names the file a Read, Edit or
  Write is working on, from what the helper already reports. A click opens the
  tree down to it and shows it.
- **A preview.** Text up to a megabyte, read-only: the session is the one that
  edits. When the file changes on disk, the preview reads it again and keeps its
  place, so what it shows is what the agent just wrote.
- **⌘L, or Cite.** The file, or the lines selected in the preview, reaches the
  session's prompt as `@path#La-b`. The path is relative to the session's folder,
  with a space escaped by a backslash: measured, quotes do not work, `\ ` does.
  It arrives as a paste, never with an Enter, so nothing is sent until the person
  sends it.

**Why read-only.** An editor beside an agent that edits the same file is two
writers of one file. The preview shows the agent's work and lets it be pointed
at; changing it is asked of the session.

**Measured.** The end-to-end suite opens a session's window with a `README.md`
in its folder, opens the files with that file in the preview, and reads both
the folder and the file back from `GET /live`. In the window's picture, the tree,
the preview and Cite ⌘L sit on their card beside the terminal.

**What a review changed.** It found five high issues and four medium ones, all
fixed:
- **Reading on the main thread.** A file that is not text, or is over a
  megabyte, was read again every second. A large one was read whole before the
  limit applied. Now only a regular file is opened, at most a megabyte plus a
  byte is read, and a file that changes nothing is not read again.
- **Listing while closed.** The panel listed the folder even while closed.
  Nothing is listed, read or checked until it opens. A folder shows its first
  two thousand entries.
- **A brief gap in the row.** The session's row being read again for a moment
  took the tree away. The window now keeps the folder it had: a window's
  session does not change folders.
- **The selection after a re-read.** The selection was kept by its offsets
  after a re-read, so ⌘L could cite lines nobody chose. A re-read now clears it.
- **Medium.** A folder closed is read again when it opens, with the outline told
  so. The lines of a selection are counted in one pass with no copy. A citation
  escapes only what was measured, the space.

Opening the files of a session working in the home folder lists the home
folder, and macOS may ask LampBoard for access to Documents or Desktop; it
happens only when someone opens the panel.

**Not yet.**
- The files of a session on another machine.
- Editing in the preview.
- Line numbers beside the preview.
- A file name with `#` is cited as it is; whether Claude Code's prompt reads it
  whole is not measured.

## D137 · The sessions resting on other machines

**Decided.** A session on another machine becomes a row as soon as that
machine's probe reports it, not only when it first speaks through the tunnel.
This Mac's sessions have always been found from their files; the other
machines' now follow the same rule, from what their probe sends. The row starts
idle, named as Claude Code names the session there, and the first hook replaces
what it says.

**Why.** Found on 1.3.0, the day it shipped, by its first user. The update
restarted LampBoard, and the three sessions resting in tmux on the always-on
Linux box were missing from the column until each did something. Only the one
at work showed. Open here, the point of 1.3 for those sessions, needs the row,
so it could not reach them.

**Which.** The same as for this Mac:
- a terminal's session (entrypoint `cli`, or none), not one in the background;
- with a conversation in it, so not a helper process such as claude-mem's
  observer: its transcript there holds anything at all;
- only while Settings shows sessions started in a terminal.

An editor's session on another machine still arrives through its own hooks and
windows. A row that already exists is left as it is. One the probe no longer
reports is removed by the rule that already removed them.

**When.** With each fresh answer from that machine, never in the five-second
pass. Between answers the list is up to twenty seconds old, and a session that
has just ended would come back from it as a ghost. Only for a machine still in
Settings.

**What a review changed.** It found one defect and one gap, both fixed:
- **A ghost row.** A session that had just ended came back from the cached
  list for up to twenty seconds; now the adoption runs only on a fresh answer.
- **A missing filter.** The rule that keeps service processes out of the column
  locally (`deservesTrafficLight`) is now applied here too.

**Measured.** On the Mac, after the restart, the panel's rows from the Linux box
were one of four: `/sessions` listed only the session at work. The domain suite
holds the rule. Its cases fail when the conversation check, or the service-process
check, is removed.

**What 1.3.3 changed.** In 1.3.1 "a conversation" was read as "a context can be
read from its transcript's tail". The same evening the Linux box rebooted and
resumed its sessions. Their transcripts then ended in the system records of the
resume, with no reply in the tail the probe sends, so no context could be read.
Five of seven sessions were again missing; only one that had worked since then
showed. The probe now says whether the transcript holds anything, and that is the
rule, as it is for this Mac's sessions. The case for a resumed session fails with
the old rule.

## D138 · Keys and a way back to the live window

*Amended by D194: LampBoard is a regular app, with ⌘Q, unless it is taken out of the
Dock; then this holds as written.*

**Decided.** LampBoard has a main menu: LampBoard (Hide, Quit by click), Edit
(Undo, Redo, Cut, Copy, Paste, Select All) and Window (Minimize, Close, Bring All
to Front, and the open windows). While a live window is open, LampBoard has a Dock
icon and a place in ⌘Tab, and the menu shows as the menu bar. Clicking the Dock
icon brings every live window forward. With the last live window closed, it is a
menu-bar app again.

**Why.** Reported by the first person to use 1.3 with their hands. Copy and
paste did not work in the live view. A window left behind another app could not
be brought back except by choosing Open here again. Both had one cause: an
accessory app with no main menu.
- **The keys.** AppKit sends ⌘C and ⌘V to the main menu, whose items send
  `copy:` and `paste:` to whatever has the keys. With no menu, they reached
  nobody. The same was true of every text field in LampBoard's other windows.
- **The way back.** With no Dock icon, ⌘Tab and the Dock had nothing to offer.

**No ⌘Q.** A ⌘Q meant for another app, pressed while LampBoard has the keys,
must not quit the panel that holds the lamps. Quit stays in the panel's ⋯ and
in the menu, by click.

**Measured.** The end-to-end suite presses ⌘V in a live window, with a known text
on the pasteboard. The menu took the key. The text reached the session as a
bracketed paste. While the window was open LampBoard had its Dock icon, and the
menu held ⌘C, ⌘V, ⌘A and ⌘W and no ⌘Q. On the test Mac the screen is locked and
no window can be key, so the menu's action was handed to the terminal, where a
key window sends it. With the menu not installed, the case fails.

## D139 · No card for an ask the mode decides

**Decided.** The panel shows Allow and Deny only for an ask a person would have
been asked. Claude Code's `ask` means "put it to the mode's decider": the dialog
in `default`, `acceptEdits` and `plan`, but the classifier in `auto`, and nobody
in `dontAsk` or `bypassPermissions`. A session's hooks report its mode
(`permission_mode`), and the panel keeps the last one each session reported. An
ask from a session in one of the last three modes is answered `ask` at once, so
its own decider decides, and no card appears. A session whose mode has not been
heard yet is treated as before. A subagent's signals count too: a subagent runs
in its session's mode unless its definition says otherwise, and in 1.3.4 a
session whose turn waited on a subagent sent the panel no signal of its own
after a restart, so its mode was never heard (fixed in 1.3.5).

**Why.** Reported by its user the morning after 1.3: a session in Auto showed a
card with Deny and Allow for a Bash call, though the session itself asked
nothing. Worse than the false card, the call waited for the panel up to its 55
seconds before the classifier was even consulted.

**Measured.** The end-to-end suite has a session report `auto` through a hook,
then asks: the answer is `ask`, signed, within three seconds, and nothing is
listed. The domain case for the rule fails when the mode is ignored.

## D140 · A click finds the live window

**Decided.** A click on a row whose session is open in a live window brings that
window forward, before anything else a click does. In a project row the most
urgent member with a window is the one raised. With no window open, the click
does what it did.

**Why.** Reported by its user the morning after 1.3: a session of another
machine opened with Open here and left behind another app could be found again
only by choosing Open here once more. The Dock icon of D138 was there, but a
click on the session's own row is where anyone looks first.

**Measured.** The end-to-end suite runs without the panel, so the rule is a
function of its own (`LiveClick`), held by the domain suite. Its case fails when
the rule finds no window.

## D141 · A session Claude Code says is busy

**Decided.** Claude Code writes in each session's own file whether it is `busy`
or `idle`. A row the panel knows only as idle turns working when that file says
busy: on this Mac from the file, and on another machine from the probe, which now
sends the field. Nothing else changes: a row that waits for a person, has an
answer, failed or is paused keeps what it says, and no row is made from it.

**Why.** Reported by its user the morning after 1.3, on a session in VS Code
"working intensely" while its lamp was off. Its turn had started a subagent and
was waiting on it. The subagent's signals are not the turn's, and the update to
1.3.4 had restarted LampBoard, which adopted the session from its file as idle,
since nothing told it otherwise. From then on, nothing did. Claude Code's own
file said busy all along.

**Measured.** On the Mac, the session's file said `"status":"busy"` from 07:48
while its transcript stopped at 07:52 and a subagent's transcript moved by the
minute. The domain suite holds the reading of the field and the rule. Its case
fails when the rule lights no idle row.

## D142 · VS Code's colours in the live view

**Decided.** Two more themes for the live view, **VS Code Light** and **VS Code
Dark**. Each has a frame like the editor's chat around the session and VS Code's
own sixteen terminal colours, Light+ and Dark+. Beside them in Settings ›
Clicks & keys › The live view:
- **Font**: any fixed-width family on this Mac, or the system's.
- **Line spacing**: from 1.0 to 1.5 times the font's.

**The exception to D130.** The other themes leave the sixteen ANSI colours to
the terminal, because a palette chosen for a frame can make Claude Code's own
colours unreadable. These two bring a whole palette instead: the one Claude Code
already looks right on in VS Code's terminal. Choosing another theme puts the
terminal's palette back.

**What cannot be done.** The editor's chat sets its text in a proportional font
and lays it out as a page. Claude Code in a terminal draws on a grid of cells
(boxes, columns, a spinner), and a proportional font would pull it apart. So
the window can take the chat's colours, any fixed-width font and some air
between lines, but not its typography. A chat view of its own, reading the
conversation and writing to the session, is a larger project, left for later.

## D143 · The helper beside the hooks

**Decided.** At launch, with the helper on here, a machine under Settings ›
Other Macs that has LampBoard's hooks and no helper gets the helper, as one with
an older helper already did (B1). Its sessions then have the band, `/lamps` and
Claude Code's look, reaching this panel through the tunnel the hooks already
use. A machine without the hooks is left alone, as is a newer helper.

**Why.** Its user saw none of 1.3's look in a live window of a session on the
always-on Linux box. The helper runs where the session runs, and that machine
had been connected before the helper could go there (B1 installs it with the
hooks). Nothing would ever have brought it.

**Measured.** The domain suite holds the rule. Its case for a machine without
the hooks fails when the rule installs there.

## D144 · Like my VS Code

**Decided.** A third VS Code look, **Like my VS Code**, reads the colours of the
VS Code on this Mac each time a live window is drawn. It reads:
- the profile in use: the one whose editor background is the one VS Code last
  drew, from `themeBackground` in its own storage;
- the profile's colour customisations, the ones scoped to the theme in use over
  the general ones;
- the colour theme's own file, from VS Code's bundled extensions or the
  installed ones, following its `include` chain.

What it takes from them:
- **The card:** the chat's background, the side bar's, falling back to the
  editor's.
- **The text:** the side bar's foreground.
- **The terminal:** the sixteen terminal colours when all are said.
- **The font:** the fixed-width sibling of the chat's font when this Mac has one
  (`Atkinson Hyperlegible` → `Atkinson Hyperlegible Mono`), unless Font is set.

Without a VS Code to read, VS Code Light stands in.

**Why.** VS Code Light copies VS Code's default Light+ colours, whose background
is white. Its user's VS Code is customised: the chat sits on `#D6CDB8`, and next
to it the live window was nearly white. A preset cannot match every person's
editor; reading it can.

**Measured.** The domain suite parses settings with comments, trailing commas and
a URL in a string. It holds the order: the profile over the theme, a theme-scoped
customisation over a general one. Its case fails when the theme is read before
the profile. On its user's Mac, the same steps written in Python found the right
profile, `#D6CDB8` and `#22201C`, and all sixteen terminal colours.

## D145 · Fixed-width fonts, measured

**Decided.** The live view's Font list holds every family on this Mac that
draws `i`, `W`, `m` and `.` at one width, as well as those that declare
themselves fixed-width. Nothing else changes: a proportional family is still
left out, since Claude Code draws on a grid.

**Why.** Its user installed four reading fonts to replace the terminal-looking
ones: Atkinson Hyperlegible Mono, IBM Plex Mono, Monaspace Neon and Argon, and
iA Writer Mono. iA Writer Mono did not appear. Measured on that Mac: its four
widths are equal (7.20 points at 12), but its files do not carry the flag macOS
lists fixed-width fonts by.

**Measured.** On that Mac, iA Writer Mono and Menlo measured four equal widths,
Helvetica and the proportional Atkinson Hyperlegible did not. Each of the five
families has a real Bold face, which the terminal uses for bold text. The
domain suite holds the rule, and its case fails when unequal widths pass.

## D146 · Letter spacing

**Decided.** Settings › Clicks & keys › The live view › **Letter spacing** sets
the width of a cell from 85% to 100% of the font's own advance, 100% by default.
Below 85%, the wide letters (m, W) touch their neighbours.

**Why.** Its user, comparing the live window with VS Code's chat beside it,
asked for letters spaced more like an ordinary font. A fixed-width font gives
an `i` the room of an `m`, and that room is what reads as a terminal. Two
answers go together:
- **A tighter cell**, this setting.
- **A font that heals its texture:** Monaspace's contextual alternates let a
  narrow letter lend room to a wide neighbour within the grid. SwiftTerm shapes
  its runs with Core Text, which applies them by default.

**How.** SwiftTerm sizes a cell by the advance of `W`. A local patch, `Vendored
patch 2` in `Vendor/SwiftTerm/VENDORED.md`, multiplies that width by a
`characterSpacing` set beside upstream's `lineSpacing` and applied the same way.
At 1 it changes nothing.

**Measured.** The domain suite holds the range, and its case fails when the
floor is lowered. The setting has not been looked at on a screen yet; its user
looks first.

## D147 · The chat

**Decided.** A live window has two views, **Terminal** and **Chat**, switched in
its header. The terminal is the default, and nothing about it changes. The chat
shows the session's conversation the way an editor's chat panel does: the
person's messages in bubbles, the replies as set text with their markdown, each
tool call as a row with its result, a diff as a diff. There is a box at the
bottom to write in. Settings › Clicks & keys › The live view › **Open on the
chat** makes the chat what a window opens on. Off by default.

**How it works.** The chat draws; the terminal stays the session's one writer.
- **Reading.** The chat reads the session's transcript, which Claude Code writes
  line by line. A session of this Mac's is read from its file, polled where it
  was left. One on another machine is read over ssh, with `tail -F` on its
  transcript there: the last 800 lines, then each new one.
- **Writing.** A message from the box goes into the terminal as a paste followed
  by Enter, the same as typing it.
- **Dialogs.** A permission, a question or a menu is the terminal's. While the
  session waits for one, the chat says so and offers the terminal.
- **Looks.** The chat takes the window's colours. Its messages are set in VS
  Code's chat font when this Mac has it, the system's otherwise.

**From Clarc.** The message views and the line decoder are Clarc's (Apache 2.0),
vendored with their licence and five local patches (`Vendor/Clarc/VENDORED.md`).
Every client found starts a `claude` of its own and draws that. None draws a
session already running elsewhere and writes to it without becoming a second
writer, which is what this needed. Clarc's views had already met real
transcripts. Its message list was not taken: it needs macOS 15, and LampBoard
runs from 14.

**Measured.** The end-to-end suite writes a transcript as Claude Code writes it:
ISO dates with fractions, a reply in markdown. It opens the session's window on
the chat and reads both messages back. It sends a message from the chat and finds
it in the terminal, Enter after it. The case fails when the dates are read
Foundation's default way: every line is then dropped. The window's picture showed
the bubbles, the bold and the box, in VS Code Light's colours.

**What a review changed.** It found four high issues, six medium and eight low.
- **High: Send at a dialog or a shell.** Send went out at any moment. At a
  permission dialog its Enter would have approved the dialog's default; with
  Claude gone, it would have run in the shell left behind in a tmux pane. Send is
  now allowed only while the session's row says Claude is there and waits on no
  dialog, and the terminal is still attached. A message that could not go is
  kept in the box.
- **High: a transcript not written yet.** A new session's chat stopped at "not
  there yet" for good. The file is now looked for again until it appears, and
  read again from the start when it shrinks or is replaced.
- **High: opening a remote chat.** The whole transcript was decoded once per piece
  that arrived, on the main thread. Rebuilds are now gathered into one per burst,
  and the line buffer reads its bytes once.
- **High: a dropped connection.** The chat froze without a word. Now it says so,
  connects again less and less often, and connects again when the terminal is
  reattached.
- **Medium.**
  - Quitting stops every chat's ssh, and the remote `tail` ends when the
    connection's input closes.
  - The keys follow the view shown: the chat's box, or the terminal.
  - A link in a reply opens only for `http` and `https`.
  - Autoscroll follows the last message, not the count.
  - The licences travel inside the app, and the notice names Clarc's owner as
    its licence does.
  - Clarc's diff view and its `git` helper were left out: nothing reached them,
    and a path from a transcript is never handed to `git`.
- **Low.** Enter is sent a moment after the paste's closing mark, not in the
  same write. The chat is published only when what the window knows changes.

A second end-to-end case has the session wait on a permission, then sends from
the chat. The chat says the session asks, Send is off, and nothing reaches the
terminal. With the gate removed, the message reached the dialog with its Enter,
and the case failed.

**Not yet.**
- A reply appears line by line as the transcript grows, not letter by letter as
  in the terminal.
- A file named in a tool row is not opened from the chat.
- After `/clear`, the chat stays on the conversation it opened with.
- A message cannot be forked or edited, as Clarc can.
- A theme changed in Settings reaches a chat already open only when its window
  is opened again.

## D148 · Custom colours

**Decided.** Look › **Custom** shows two colour pickers in Settings, Background
and Text. The card is the background picked, and the window behind it is a
shade darker. The theme is dark or light by the background's brightness. The
chat follows both colours; the terminal keeps its own sixteen.

**Why.** Its user asked for a colour picker beside the presets: a preset never
matches every editor, and «Like my VS Code» only matches VS Code.

**Measured.** The domain suite holds what is made of the two colours.

## D149 · The Hub in the Plancia's place

**Decided.** ⌘⇧L steps down column → panel → Hub. The Hub is one dark window
in four columns that resize and hide from icons at the top: the sessions, the
open conversation with its composer, the project's files, and an open file or a
shell in the project's folder. It takes the Plancia's place as the deepest view
(amends D79); the panel and the column stay as they are.

**Why.** The Plancia showed one session beside the list and sent nothing. The
LampBoard 2 proposal (10 October 2026) asked for one place to read, answer, stop
and quote every session, born anywhere, the way the Claude app's Code tab does
for its own sessions.

**Measured.** The E2E Hub suite opens it on a session, reads its transcript and
shows its columns. Its look was rebuilt on the proposal's mock after the person judged
the first version unacceptable: the mock rendered with Playwright beside the
window photographed on the test Mac, one difference at a time.

## D150 · The Hub's sessions are the panel's rows

**Decided.** The Hub's first column is the panel's own `PanelRootView`, row for
row: the person's order, one block per project, R for another machine, the ring
with the model's letter, the time, the second line. In the Hub it has no tip,
no allowance strip and no footer. LampMaster is a row above them with its own
lamp.

**Why.** The person: someone who stays on the compact panel must lose nothing, and
someone who opens the Hub must find the same rows in the same order. A sidebar
regrouped by state duplicated the rows that wait and hid the rest.

**Corrected on 29 November 2026.** Since 2.5.1 the Hub draws the panel's rows as the
approved mock's projects, with views of its own (`HubMockBlock`), fed by the panel's
own column, state and actions. Redrawing lost what the panel's views carried: every
card on hover, the blink, a hidden project's light, the marks, the modifiers, the
drags, the spoken labels. They are back, and the rule is: **at rest the column is the
mock's; whatever depends on a condition is the panel's and shows while it holds**
(second lamp, count, sub-agents, cache minutes, conflict, focus, unread, muted, lamp
shapes, context's ring), and whatever does not show at rest is the panel's outright.
What differs on purpose: a click opens the project's page, and a double click or
Return its most urgent conversation; a project is named as its page is, its only
conversation's title on its line; a grip shows on hover; every project keeps its row,
filtered or at rest, and only conversations fold under Resting; LampMaster has no row:
«Search or ask…» and «+» open it. (Since D195 a project is a heading, the marks are on
its conversations' lines, and there is no Resting line in the Hub.)

**Tests** ask the views drawn (`HubColumnE2ESuite`), because the units had stayed
green while the column lost all of it.

## D151 · LampMaster as a chat

**Decided.** LampMaster's row opens its own conversation in the Hub's second
column, drawn like the others; its proposals are cited into a session with a
click (D155), never sent by it.

## D152 · Trust: signed commands, a wake and a collection

**Decided.** The panel holds an Ed25519 key (Keychain; a file under a fake home)
and writes its public half to `~/.lampboard/panel-key.pub`. Every command the
Hub sends a session (`submit`, `abort`, `command`, `model`, `effort`, `stream`)
is a signed envelope: canonical payload, one session, sixty seconds, one nonce.
The panel leaves a wake in the session's box (PeerBox here, ssh on a node); the
mod collects from `GET /mod/inbox`, verifies in pure JavaScript (TweetNaCl
1.0.3, public domain) and runs it once. The panel proves the key on `GET
/mod/hello` before any of a reply's text goes to it.

**Why.** The permission key and the token are files any process of the user's
can read: a session with an injected prompt could otherwise type into its
sisters. A signature only the panel can make closes that.

**Measured.** E2E: a forged, stale or other-session envelope is refused; a true
one runs once. The chain on a real session (Haiku answering OMEGA through a
signed model override and a submit) and on the Linux machine through ssh. Bite: with
the verification removed, the forged envelope runs.

## D153 · A reply streams only for the session the Hub has open

**Decided.** The mod copies a turn's text and tool names (never inputs, never
thinking) to `POST /mod/stream` every 150 ms, only for the session the Hub
follows, only after the panel's hello. The transcript stays the truth: the
provisional text goes once it has the reply.

**Measured.** On a real Sonnet session the text grew in the Hub in ten steps
before the transcript had it. P1: with 24 replayed sessions the panel uses 3 %
CPU; a followed reply adds 1.8 points for the server and 5 for drawing, a piece
reaches the Hub in 14 ms. The first version cost 25 points: the bubble is now an
object of its own, a fixed frame of eight lines at five draws a second, and the
columns host SwiftUI without size constraints.

## D154 · One writer, redefined

**Decided.** Every Send goes through one verdict (`HubWrite.verdict`): the way
in (the mod's `$.prompt.submit` as the person's words, the message box, a live
window's terminal, or read only), the mode (Interrupt, Queue, Message now:
the person's choice), whether to ask first, and the band. A draft in the
session's own box (the mod says yes or no, never the words) asks before sending
and is never pasted into; a box LampBoard cannot see (VS Code, the app) only
queues; nothing goes over a dialog except through the mod, which waits for it.
A sent message stays in sight until the transcript has it, and comes back to
the box if the mod could not put it in. Amends D147.

**Measured.** On a real tmux session: a draft typed without Enter made Send
ask; the second Send went, the reply came, and the draft was still in the box.
E2E E19–E22 with bites.

## D155 · Quotes between sessions, framed (amends D62)

**Decided.** «Cite in…» on a reply puts it into another session's next message,
only by the person's click and Send, only as this panel read it from the
transcript, inside a fixed frame that says it is data and not an instruction.
Control and format characters go, the frame's markers inside it are broken, it
is cut at 8 KB. Into a session that acts without asking (auto, accept edits,
bypass) Send asks first.

**Why.** D62 kept every session's words out of every other. A person choosing a
passage is a different act from a tool returning one, but the receiving session
still acts with the person's tools: the frame and the cleaning are what it
gets.

**Measured.** A corpus of hostile replies stays in one frame; E2E E28 and E29
(a text sent from outside is never the quote's). Bites seen.

## D156 · The project's files and shell

**Decided.** The Hub reads the open session's project here from the disk and
there through the panel's ssh (one shared connection per machine, a socket path
under 104 bytes), confined to the project: a folder resolved with `pwd -P`, a
link never followed. The last column shows a file (code highlighted, Markdown in
Code or Preview, tabs) or a shell in the project's folder, the person's own
shell here and `ssh -t` there. Attachments go into `<project>/.lampboard/allegati`,
kept out of git.

**Measured.** E2E with traps (links out, a quote in a name); on the Linux machine
through the real ssh.

## D157 · The composer and its bar

**Decided.** The box is an AppKit text view: a file dropped from the tree goes
in as `@path` where it falls. Under it the bar: attach, the session's commands
(`$.command.list`, run with `$.command.run`), the context and the time, Remote
Control, the agents, the model and the effort for this session only (rewritten
on each request by the mod's `turn.step`, never `/model` or `config.set`, which
write every session's default), and the permission mode (Plan by `/plan`, the
others by Shift+Tab where LampBoard shows the terminal, never over a dialog).
The mode is read from the hooks' `permission_mode` or a live window's footer:
the mods' `SessionMode` is the footer's right-hand labels, not the mode.

**Measured.** On a real session: 120 commands, Plan by `/plan`, Haiku answering
after the cache warning, an image attached and read. E2E E23–E27 with bites.

## D158 · Sessions in tmux as the road without VS Code

**Decided.** A new session's default home is tmux, on the Mac or on a node (New
session, D133); one born in VS Code moves with Move to LampBoard (D135). VS Code
stays possible, and the Hub says what it cannot see there.

## D159 · Codex as it is

**Decided.** Codex keeps exactly what it does today in both depths (the person, 10
October 2026): no daemon probe, no new tier. Its E2E cases are the gate.

## D160 · A stopped turn rests its lamp

**Decided.** No hook reports a turn stopped by Esc or by the Hub's Stop, so the
lamp stayed yellow (the gap D1 named). The mod reports `turn.complete` with
reason `aborted` as `stopped`, except the turn the Hub's Interrupt replaces;
the panel rests the row from that moment unless the session said anything
since. It is the one colour the mod gives (an exception to D65: no hook says
it, so nothing arrives twice). A refusal is not coloured: it is not among
StopFailure's errors and arrives with a Stop in uncertain order.

**Measured.** On a real session: Stop cut a story mid-sentence and the lamp went
to rest; Interrupt kept it working until the new reply. Found there: the abort
returns before the turn ends, so the replaced turn is known by its id. Bites on
the moment and on the receiver.

## D161 · The Hub measured as it is used, and nothing heavy on the main thread

**Decided.** After 2.0.0, the person opened a project's tree and its README, and the
Hub showed the spinning cursor at every move, then stopped opening windows at
all (10 October 2026). A sample of their own process found the main thread held
in SwiftUI's text layout: the README was one `Text`, measured several times on
every layout pass, and git's status, republished every three seconds even when
unchanged, started the measuring again. The fix is a rule, not a patch: in the
Hub nothing proportional to a file or a conversation runs on the main thread or
in a view's body.

- A file is drawn by an AppKit text view (TextKit 1, layout only of what is in
  sight), made once off the main thread: Markdown cut into blocks in the core
  (`MarkdownBlocks`), code highlighted by Clarc's highlighter (vendored patch 8:
  off the main actor, its results kept). Lines are numbered in a margin the text
  view draws itself: AppKit's ruler floats over the content since macOS 14 and
  covered the code. A line past 2,000 characters wraps.
- The files model publishes only what changed, asks git one question at a
  time, pauses when the Hub closes, and reads the tree and the open file again
  when git or the session's tools say they changed.
- The transcript is decoded off the main thread; the conversation draws its last
  twelve messages whole, the earlier ones a click away, twenty at a time. A lazy
  stack opened at its end over hundreds of replies stayed blank.

**Measured.** A watch on the main thread (`MainThreadWatch`, a fake home or the
debug log only) times how long it goes without answering; `hub-stress.sh` runs
twenty steps of real use on this repository (README of 109 KB, decisions of
350 KB, a conversation of 600 messages, a megabyte of Markdown, a one-line JSON)
and fails a step past 400 ms. On 2.0.0 ten steps failed, two never answered.
Now, in a release build, the worst is opening the heaviest conversation (about
300 ms, once). `hub-look.sh` photographs what is drawn; an end-to-end case
checks the text is in sight, inside its window and as wide as its column when it
wraps, each of which failed once while the numbers looked fine.

## D162 · The session's own terminal at the Hub's centre

**Decided** (11 October 2026, after 2.0.1). The Hub's centre is the chosen
session's own terminal: LampBoard's terminal (D129) attached to its tmux, here or
over ssh (D132), or to its background job (D130). The chat rebuilt from the
transcript, its composer, its command bar and sending through the mod are gone
from the Hub. This amends D147's chat for the Hub and replaces D153, D154 and
D157.

**Why.** 2.0 rebuilt Claude Code's interface beside a session and wrote into it
through the mod. It was fragile where it mattered:
- after every restart of LampBoard no session took a command until its mod spoke
  again;
- a send that did not arrive had no deadline;
- the slash list was often empty;
- every model, mode and dialog was an imitation to keep up with.

D129 had measured the answer before 2.0: only a terminal gives a session's whole
interface. Whoever holds the terminal holds the session.

**How.**
- One terminal per session, shared by the Hub and the live view's windows, which
  move between them without a second attach.
- The Hub keeps its last four chosen sessions attached, so going back is instant,
  and leaves the rest. Closing the Hub detaches; the sessions go on.
- A session LampBoard has no terminal into (VS Code's panel, the Claude app) is
  read from its transcript, with Move to LampBoard (D135) and the way to its own
  window. It is never written to.
- Open here, a new session and Move to LampBoard open in the Hub when it takes
  them.
- A file dropped on a session keeps its own type (`ProjectAttachments`) for a
  session on another machine, where a path of this Mac means nothing.

**Measured on the test Mac, with real keys and clicks** (`term-hands.sh`,
`hub-term.sh`, posted to the window server): Claude Code in this terminal passes
29 steps:
- typing, accented letters and Option characters of an Italian keyboard;
- `/` with its completion, `/model`, Shift-Tab round the modes;
- ⌘V, `@file`, a second line, Esc stopping a turn;
- a permission answered in the terminal, an image pasted with Ctrl-V;
- the wheel, a selection copied, a resize reaching tmux;
- a restart of LampBoard reattaching to the screen it left.

In the Hub, 23 steps pass with two real sessions and one from VS Code:
- the keys follow the chosen session, and each session has one tmux client;
- out to a window and back;
- closing detaches both sessions and both go on.

The main thread's longest wait was 184 ms. At rest the CPU was about 1% with the
terminal open and about 2% with the Hub open.

A file dropped on the terminal is typed as its escaped path, and text dropped
(`@path` from the Hub's tree) as it is, both as one paste (vendored patch 4):
SwiftTerm took no drops, and Terminal's users drop images into Claude Code.

SwiftTerm's vendored patch 3 came out of that run. Option-arrows and
Option-Delete move and delete a word, and Command-arrows and Command-Delete
reach the line's ends, as Terminal sends them. Option itself still types
characters (D138).

## D163 · Projects, and sessions started from LampBoard

**Decided** (11 October 2026). The Hub keeps a list of projects:
- the ones the person attached, a folder on this Mac or on a machine of Settings ›
  Other Macs, with or without a session (`~/.lampboard/projects.json`);
- then the folders the sessions are in.

From a project, LampBoard starts a session in tmux, takes a past conversation up
there, or starts a background session on this Mac. New session (⌘N) and Move to
LampBoard end in tmux too. Without tmux on this Mac they go to the background, as
before. Starting a session no longer needs another terminal or VS Code.

**How.**
- LampBoard chooses a new conversation's id (`claude --session-id`), so its
  terminal is at the Hub's centre at once and its row comes at its first word,
  before any transcript. The rule that a process with no conversation earns no row
  stays for the processes nobody asked for.
- On this Mac a script makes the tmux session, under a tag found again rather than
  started twice, and prints where it sits; on another machine D133's script does
  the same through the ssh terminal itself.
- tmux's status line is off in the sessions LampBoard makes: the Hub says what
  the session is.
- A session whose process runs inside tmux keeps its own folder, whatever editor
  window contains it (amends D25 for them). tmux's server is among its
  ancestors, and no editor is. On 2.1.0 a VS Code window open on the home folder
  claimed a project started from the Hub: its row, its files and its shell were
  the home folder's.
- **One writer.** A past conversation is taken up only when no process holds it,
  by either way of knowing:
  - its session file;
  - a running process's start time.

  A conversation open in VS Code is refused, not forked.

**Measured on the test Mac** (`hub-projects.sh`, a real session):
1. A project attached, a session started there: its terminal at once, its row
   before its transcript, a turn in the transcript of the chosen id.
2. Taking it up while it ran was refused.
3. Ended, then taken up: it showed the conversation so far, and the next turn went
   into the same transcript, one file, no fork.

## D164 · LampMaster as a session, with hands

**Decided** (11 October 2026). LampMaster is talked to, not only read: it is a
Claude Code session LampBoard starts in tmux, in its own folder
(`~/.lampboard/lampmaster`), and shows on its row in the Hub. Its conversation is
there, with its hourly cards a click away.

**Hands.** Its folder's `.mcp.json` gives it a server only it loads, `lampboard`,
with six tools:
- `sessions` and `read_session` read;
- `send_to_session`, `stop_session`, `start_session` and `open_in_hub` act.

The panel answers them only for the session it started as LampMaster, and only
with the key of that start, which LampBoard writes into the folder's `.mcp.json`
(owner-only): a session id is no secret, it is in `ps`. Every tool that acts is an
`ask` rule in the folder's settings, so Claude Code asks the person each time,
whatever the mode. Its auto mode ran one without asking (measured, 12 October
2026), and the folder also turns off the mode that asks nothing. The click stays
theirs, as D61 wanted.

A message goes only into a session in tmux, at rest, with an empty prompt, and
only while Claude Code, not a shell it left behind, is the pane's foreground. An
empty prompt is told by tmux's cursor, which a grey suggestion does not move.
The cursor is checked again by the script that pastes, at once, so a person who
starts typing in between is never mixed into. The message arrives marked as
LampMaster's.

**Starts, once.** A conversation being started is refused a second start for up
to ninety seconds, until it speaks: before that, no process shows it.

**The person's own memory.** LampMaster is Claude Code with the person's own
setup: their MCP servers and plugins are there as in any session. Nothing in
LampBoard names one.

## D165 · One place for a session: the Hub; the windows before it are gone

**Decided** (12 October 2026, after 2.1.1). Every way into a conversation now
leads to the Hub (D162), and the surfaces that came before it are gone:
- the extended chat window, with its composer and the mailbox it wrote to;
- the Plancia (D79) with its Thread, Activity and Cost tabs;
- the live window's Chat tab (D147) and its Files pane (D136);
- dictation, which lived in those composers.

**Why.** The person, using 2.1.1 from the Hub, found «Open here» opening a chat
interface that made no sense any more, next to «Read the conversation»,
«Open in Session view» and «New conversation in LampBoard»: four names, three of them
for the Hub and one for a window 2.1 had no reason to keep. A row's menu said
where it led in words that meant nothing any more.

**How.**
- **A row's menu** starts with **Open in the Hub**, for every row, here or on
  another machine. Below it, in this order:
  - **Show in VS Code** or **Show in the Claude app**, for a session LampBoard
    has no terminal into;
  - **Move to LampBoard…**;
  - **Start a new session in this folder**;
  - **New conversation in VS Code**.

  ⌘+click opens the Hub. The ⋯ menu and the lamp's say **Open the Hub**.
  `lampboard chat <n>` opens the Hub on that row.
- **Text proposed to a session** waits in its terminal in the Hub, never sent,
  for the person to read, change and send with Enter (D85):
  - a handoff;
  - a LampMaster card's question;
  - `@name message` from ⌘K.

  Where LampBoard has no terminal into the session, a handoff and a card are
  copied, and `@name message` goes into the session's own box (D81).
- **LampMaster's star** opens LampMaster in the Hub (D164).
- **A project's menu** starts sessions one way, in tmux. Its two entries are
  **Start a new session** and **Resume a past conversation…**: «in the
  background» read as nothing.
- **Attaching a project on another machine** browses that machine's folders
  over ssh.
- **The panel's foot** has a Hub button.

**What is lost.** Dictation (system dictation into the terminal is untried),
the Plancia's per-turn cost and tool timeline, citing a range of lines from the
live window's files, and writing from a chat box to a session in VS Code. The
Hub reads such a session and offers Move to LampBoard.

**Also fixed in this round.**
- **The usage bars.** A session on another machine reports its own default
  account, which is that machine's: its rate-limit windows had replaced this
  Mac's account's bars, and the two accounts' bars showed the same figures. Now
  only this Mac's sessions speak for this Mac's account.
- **The run-out forecast** reads «out 19:41»: «~19:41», in red, read as a
  negative countdown.
- **A file dropped on a session on another machine** is copied into the
  project's attachments there and cited, since a path of this Mac means nothing
  over there (SwiftTerm patch 4's drop handler).

## D166 · Move to LampBoard from another machine; a conversation open twice is said

**Decided** (13 October 2026). **Move to LampBoard…** works for a conversation
open in VS Code on another machine (VS Code Remote) as it does on this Mac
(D135). The Hub prefers a conversation's process in tmux when there is another,
and says so in red when a conversation is open in more than one process.

**Why.** The person opened an agent's project (a hidden folder of the home, on the
always-on Linux box) from the Hub and got its transcript to read, not its terminal. The conversation was
held twice: by its tmux session since 11 October, and by a VS Code window
opened on it that morning. The Hub took the VS Code process, which has no
terminal. Two processes writing one conversation fork it, and nothing said so.
Wellworld, open only in VS Code on that box, could be read and never moved.

**How.**
- **The remote move** runs a short script over ssh, piped to `python3` as the
  probe is (`RemoteMove`). It ends the VS Code process only while it is still
  the one its session file names: the same pid at the same start, clock ticks
  from `/proc` on Linux, `ps`'s start time in UTC on a Mac. A process that has
  ended but is not yet reaped counts as ended. Then the conversation is taken
  up in tmux on that machine, in the Hub. The probe has not yet seen the
  process go, so this one start skips the launcher's check for a second writer.
- It happens only between turns, after the same confirmation as on this Mac, and
  every check runs again after the dialog.
- **The Hub's terminal** for a conversation with a process in tmux is that
  process, whatever else holds it.
- **A red band** over the Hub's centre names every place a conversation is
  open, when there is more than one.

**Measured.** The script, against a process of its own: a start time that is not
its own leaves it running; its own ends it. This was run on the test Mac and on
the Linux box.

## D167 · Every colour of the terminal the person's; any name tmux gives a session

**Decided** (13 October 2026).

**Look › Custom** picks every colour the terminal draws Claude Code with: the
background, the text, the cursor, the selection and the sixteen ANSI colours.
Each ANSI colour is named in Settings with what Claude Code mostly paints with
it. **Start from…** fills them all from a preset, to change from there, and the
sixteen not yet picked are VS Code's for that background. In Claude Code's
«ANSI colors only» themes (`/theme`) every colour on screen is one of these;
its own themes add colours no terminal can change, and Settings says so.

**A tmux session's name is any name tmux gives one.** tmux takes no dot and no
colon in a name. Anything else is a name: a space, a quote, an emoji. It goes to
tmux as one argument here, and single-quoted over ssh.

**Why.**
- The person wanted to set all of the terminal's colours with colour pickers.
- Their session in tmux on this Mac opened in the Hub as a transcript to read,
  not as its terminal. The tmux session had been renamed
  `omni-ai-mcp-3 🔔`, and LampBoard took only letters, digits, dashes and
  underscores as a name.

**Measured.**
- The domain suite holds the custom palette and the name rule.
- A name with a space, a quote, an emoji or `$(…)` reaches tmux whole through a
  real shell.

## D168 · A session that keeps running, or one that ends; and End session

**Decided** (13 October 2026). A project starts a session one of two ways, each
named for what becomes of it:
- **Start a session that keeps running** is in tmux, here or on its machine. It
  outlives the Hub, LampBoard's restarts and updates (D162).
- **Start a session that ends when closed** is Claude Code in LampBoard's own
  terminal, with no tmux. It ends with **End session** or when LampBoard quits.
  Closing the Hub keeps it: its terminal is the session, and it is never
  detached as an attach is.

**End session…**, in a row's menu and as a button in the Hub's header, ends a
session wherever it runs:
- a session in tmux closes its tmux session, Claude Code with it, here or over
  ssh; one just started is found by LampBoard's tag;
- a temporary one closes its terminal;
- one elsewhere on this Mac is asked to stop.

The conversation stays on disk, to resume from its project. A tmux pane
LampBoard starts now ends with Claude Code and leaves a shell only when Claude
Code fails, to show why.

**Why.** The person did not want to find dozens of sessions still running with
LampBoard off, and asked to choose. There was no way to end a session from the
Hub. A pane kept a shell after Claude Code ended, so a session in tmux, once
started, never went away by itself.

**Measured** (`hub-end.sh`, real sessions on the test Mac):
- a temporary session outlives the Hub's closing and ends with End session;
- End session closes a session's tmux session and Claude Code with it;
- `/exit` leaves no shell and no tmux session behind.

## D169 · The permission mode of the sessions LampBoard starts

**Decided** (13 October 2026). A setting under **Acting from the panel**, named
**Permissions in sessions LampBoard starts**, picks the mode of every session
LampBoard starts or resumes. That covers a project's start or resume in the Hub,
LampMaster, and Move to LampBoard. There are three choices:
- **Ask, as Claude Code does** adds no flag. It is the default. (Since
  [D202](#d202--auto-is-the-permission-mode-of-a-session-lampboard-starts) Auto is, and Ask is said by name.)
- **Bypass on Shift+Tab** adds `--allow-dangerously-skip-permissions`: bypass
  joins the modes Shift+Tab cycles, but the session does not start in it.
- **Bypass: never ask** adds `--dangerously-skip-permissions`.

The choice travels with the start (`NewSession.Start`), so it reaches every
place a `claude` line is built:
- tmux here or on another machine;
- a session that ends when closed;
- the background start of a move.

A session's key does not depend on it. An unknown stored value reads as Ask,
never as a flag. A session already running keeps its mode.

**Why.** The person asked for it: bypass cannot be turned on from inside a session
that was not started with a flag allowing it. The middle choice gives them that
without starting every session with no prompts at all. The setting sits in the
section marked as acting on sessions, with a line saying what bypass lets
Claude Code do.

**Measured** (`hub-perm.sh`, real sessions on the test Mac):
- with Bypass, a session that ends when closed runs with `--dangerously-skip-permissions`;
- with Bypass on Shift+Tab, a session in tmux runs with `--allow-dangerously-skip-permissions`;
- with Ask, a session runs with neither flag.

## D170 · LampMaster finds a past conversation and opens it; a new conversation with it

**Decided** (14 October 2026). LampMaster gets what it needs to answer «where did we talk about X?» and act on it.

**Search.** A new tool, `search_conversations`, searches LampBoard's index of past conversations, on this Mac and
on the other machines. Each hit gives its title, folder, machine, last day and id. The tool only reads, so it is
allowed ahead, like `sessions`. Its instructions also tell LampMaster to use any memory tool the person has
connected. The product never names one.

**Opening.** `start_session` takes two more choices:
- `keepsRunning`: tmux, or the Hub's own terminal, ending when closed (D168);
- `permissions`: `ask`, `allowBypass` or `bypass` (D169). Left out, Settings decide.

The tool still asks the person before it runs, and the question shows those choices.

**LampMaster itself always starts in the mode that asks**, whatever Settings choose for other sessions. Its own
settings turn bypass off, so a bypass flag would have contradicted them.

**A new conversation.** **New conversation with LampMaster…** is in its row's menu and on a button in its header.
After a Yes, the running conversation ends and the next one starts with a new id. LampMaster's cards and rounds
stay.

**Identity.** The instructions say who LampMaster is, and that the folder it runs in is only its home.

**The trust question.** The first start asks Claude Code's question about trusting LampMaster's folder. Because
the folder allows three reading tools ahead, the arrow starts on «No, exit»: Enter ends Claude Code, and the
terminal is left at a shell. The header now says, in orange until the folder is trusted, to press ↓ and then
Enter. LampBoard does not mark the folder trusted itself: that question is Claude Code's to ask.

**Why.** The person asked LampMaster where a project had been discussed, then wanted it opened in tmux without
prompts. There was no way to start over after a mistake. On their Mac, LampMaster's folder had never been trusted,
so its conversation never started. A plain Claude Code reached over ssh sat in its terminal instead, and of
course did not know it was LampMaster.

**Measured** (`lampmaster-reach.sh`, real sessions on the test Mac):
- the trust note shows, and Yes starts LampMaster;
- LampMaster runs with no bypass flag, though Settings say Bypass;
- asked who it is, it answers LampMaster;
- asked where a codename was said, it calls `search_conversations` and names the folder;
- asked to open that conversation in tmux in bypass, it asks the person first, then resumes it with
  `--dangerously-skip-permissions`, in tmux;
- a new conversation ends the old one and starts a new id.

Found on the way: a conversation ended with End session within a minute and a half of its start still read
as being started, and taking it up again was refused. End now clears that.

## D171 · Claude Code is alive when it runs under the pane; a cut message says so

**Decided** (14 October 2026), from a report LampMaster wrote for the person.

**Liveness.** `send_to_session` used to decide whether Claude Code still ran from tmux's
`#{pane_current_command}`. Under `bash -c "claude …; exec bash -l"` Claude Code stays in the shell's
process group, so tmux names the pane `bash` while Claude Code runs. Sending was refused into five live
sessions on the Linux machine. The check now walks the pane's process tree with one `ps -A -o pid=,ppid=,args=`
and an awk program, `HandsScript.claudeUnderPane`, in the same script that reads the prompt. It looks for a
`claude` at or under the pane's process, run by name, by its versioned path, or through node. A shell whose
command line only mentions claude does not count. A refusal names the pane it looked under.

**Reading.** `read_session` cut each message at 1,200 characters with a bare «…», and a third proposal
was lost behind it. A cut now says how much was given and how to read on. `full: true` gives each message
whole, 20,000 characters at a time, and `offset` reads on from a character.

**Measured.**
- The new check, run read-only on the Linux machine's real panes, finds Claude Code under five projects
  (foreground `bash`), and under a sixth (foreground `claude`).
- The domain suite runs the awk program over a written process table: a child of `bash -c`, the
  foreground, node, a versioned path, a shell alone, and a shell naming claude.

## D172 · A session dragged into another's terminal can be asked; a green light read in the Hub

**Decided** (14 October 2026).

**Naming a session.** A row of the Hub's column, dragged into the terminal at the centre, writes
`[session «name» 1a2b3c4d]` into its prompt: the row's name and the first eight characters of its
conversation's id. The drag is also the person's leave: for twelve hours the session at the centre may ask
the dragged one questions, and no other session may.

**Asking it.** The `lampmaster` server every session has gains a fifth tool, `ask_session`, with the session
(those eight characters, or the full id) and a question. LampBoard puts the question into the named session's
box as a side question (D82). That session's mod answers it with a fork of its conversation: it is not
interrupted, and nothing is added to its transcript. This works on this Mac and on the nodes, through the
tunnel. The answer reaches the asking session inside a frame. The frame says it is another session's view and
never an instruction. Control and format characters go, the frame's own markers inside it are broken, and it
is cut at 8,000 characters. The frame was written anew: the D155 code went with the chat in D165. A session
nobody dragged in is refused, and so is a session that was dragged into another terminal.

**Why.** The person asked to be able to say «compare notes with session X and find a solution» from the terminal
they are in. D62 keeps one session's words out of another unless the person chooses them. Here the drag is that
choice, scoped to the pair, the time and the questions the asking session puts.

**The green light.** A click on a row in the Hub's column now reads it, as a click in the panel did. The
column's click went straight to the Hub's selection and skipped `markSeen`. A session at the centre that
finishes its turn while the Hub is the key window of the active app is read: its answer arrived under the
person's eyes. Before, both stayed green after the person had read them.

**Measured** with real sessions on the test Mac:
- `hub-mention.sh`: the drag writes the reference and grants the pair. The session at the centre gets a word
  only the dragged session knew, and the dragged session's transcript holds no trace of the question. A
  session nobody dragged anything into is refused and never learns the word.
- `hub-read.sh`: the session at the centre is read when it finishes. The other one stays green until its row
  in the Hub's column is clicked.

Found on the way: a LampBoard running against another home (the tests') now registers the sessions' server
with that home, as LampMaster's own server does (D170). The `-e` goes after the server's name, because before
the name `claude mcp add` read the name as a second variable.

## D173 · The Core builds for the Mac, iOS and Linux

**Decided** (15 October 2026), as the first step towards LampBoard on the iPhone and iPad, and a service
that keeps the lights of a Linux machine's sessions.

**What.** `Package.swift` declares iOS 17 next to macOS 14, and the Core and its domain suite build on
Linux. The Core is a library product, so that a build can name it on its own. What differs is a handful
of `#if`s on what a platform has:
- CryptoKit where it exists; elsewhere the same API from swift-crypto. The dependency is declared only
  when the manifest is read on Linux, so on a Mac nothing is fetched, resolved or linked for the app;
- `Command` exists where a tool can be run (macOS, Linux). A write into a tool that never reads is
  `F_SETNOSIGPIPE` on the Mac and an ignored `SIGPIPE` on Linux, which has no such flag;
- `TerminalTitle` names the C library's `write` by its module: Darwin, glibc or musl;
- a JSON boolean is told from a number by its class, the one `NSNumber(value: true)` has, instead of
  CoreFoundation's type ids, which only the Mac has. `is Bool` would not do: 0 and 1 bridge to `Bool`;
- on iOS the home folder is the app's container;
- the geometry files import CoreGraphics where it exists; Linux's Foundation has the same types.

One case stays on the Mac: writing a title to a real pty, whose path (`/dev/ttys…`) and terminal
(Ghostty) only a Mac has. The peer box fixture writes the process start time Linux checks, read from
`/proc`, and stops at a refusal instead of waiting for a connection that will not come.

**Why.** The iPhone and iPad app and the Linux service reuse the Core as it is: models, reducer, parsers,
remote scripts, signed envelopes. Measured before this change: 189 of 196 Core files compiled on Linux and
195 for iOS, and the exceptions were these.

**Proved by** two gates (docs/08-gates.md): `Scripts/test-ios.sh` in `test.sh`, and `Scripts/test-linux.sh`
where docker is, each with its bite. On Linux every domain case passes but the pty one.

**Discarded:** moving the geometry files out of the Core (they compile everywhere as they are); a
swift-crypto dependency on every platform with a condition on the product (the Mac would still resolve and
fetch it); ignoring `SIGPIPE` only in the test runner (the service needs it as much as the tests do).

**Signal to revisit:** a Core file that needs an `#if` on the platform's name rather than on what it has,
or a Linux build that needs a second package.

## D174 · The protocol the phone reads, written once

**Decided** (16 October 2026), as the second step towards LampBoard on the iPhone and iPad (§2.2 of the
plan): the Mac and the Linux service serve the same protocol, and whoever has only a Mac can use the app.

**What.** `Sources/LampBoardCore/V1/` holds the whole `v1` protocol, both sides of it:
- the messages: `hello` (protocol, `minClient`, version, start, **the age of the state**), `state` (a
  journal name, a number, the rows, `null` for rows never known), numbered events (a whole row, or a row
  gone), `events since <seq>` with pings, `transcript` (always saying how much it left out), the
  low-power `cmd` actions and nothing else, `push.register`, `devices` (action key only);
- the frame on a byte stream: decimal length, space, JSON, newline; 4 MiB at most; writes cut at 32 KiB;
- `V1Service`, the serving side of one connection, bytes in and bytes out, over a `V1Source` the Mac
  and the Linux service each provide; `V1MemorySource`, the reference source;
- `V1Client`, the reading side: it declares its state old after **2 × the ping interval + 5 s** without a
  message (E13), does not use a message that ends a longer silence, throws away what arrives on a dropped
  connection, and comes back with `since`. A hole in the numbers starts the connection again;
- the push envelope and the relay request (§2.8), client side only: X25519, HKDF bound to the source and
  the device, ChaCha20-Poly1305; a replay guard for the extension; a request refused before it leaves
  when its bytes contain what the envelope hides.

A row is the read endpoint's `SessionSnapshot` plus the phone's fields, its source and its owner, flat in
one object. The rules for adopting the sessions nobody announced moved out of the Mac's store into
`Node/LiveAdoption` and `RemoteAdoption.adopted`, unchanged, so the Linux service applies the same ones.

`ProtocolConformance`, a library run by the domain runner, holds every source to a contract written by
hand (`V1WireContract`) over a byte stream, with a frame reader of its own and requests written as plain
JSON: nothing in it goes through the Core's codec. Today it runs against the reference source in memory.

**Why.** A protocol written twice is two protocols. With one service over two sources, a rule — no gap at
the start of a stream, `hello` first, no action beyond the low-power ones — is true on both because it is
the same code, and the battery says so for each source over its own transport.

**Measured** in W0, not chosen: an ssh stream over a network that disappears is closed by neither TCP nor
ssh (S-H v2, six cuts in two hours); a 30.00 s silence at a 15 s interval is one lost ping, and a threshold
of two intervals raised false alarms on it; after a suspension the kernel hands over pings up to 45.7 s
late; a write larger than the channel's window is never sent (S-R).

**Proved by** the conformance battery and its bite: a field renamed in what a source writes turns the
domain suite red, named as missing and as unknown (`Scripts/bite.sh`). The domain cases run on the Mac and
on Linux.

**Discarded:** HTTP routes (the plan's first version: no LAN without Tailscale); a newline-only frame (a
writer that forgets to escape one desynchronises the stream silently); asking for the state and the events
in two requests (an event between the two answers is lost); a conformance suite built on the Core's own
types (a renamed key would rename itself on both ends and pass).

**Signal to revisit:** a source that needs a message the other does not, or a field that only one source
can fill.

## D175 · NodeLink: the phone's way into a machine, without a terminal yet

**Decided** (16 October 2026), as the third step towards LampBoard on the iPhone and iPad (§2.4 of the
plan): the app reaches a node, and later the Mac, through ssh, with two keys and a pinned host key.

**What.** `Sources/LampBoardNodeLink/`, a target of its own that the Mac app does not link:
- one ssh connection per machine, opened with Citadel's `SSHClient.connect(host:port:)` (the variant that
  takes a channel crashes in Debug, S-C);
- the host key judged before anything of ours is sent: `.pinned(key)`, or `.firstUse`, which a caller has
  to ask for by name and which hands back the key to pin. There is no "accept anything";
- the read key and the action key are two types, `ReadKey` and `ActionKey`, and so are the connections
  they open: a `ReadConnection` can only open `v1`; an `ActionConnection` can also run a command. A read
  key reaching for a command does not compile;
- the `v1` channel is an exec channel named `v1`: a node's `authorized_keys` forces `lampd v1-stdio` for
  the read key whatever it asks, and the Mac's server answers that name;
- every operation has a deadline of its own, raced against a timer, because cancelling a task does not
  stop a future deep in NIO (Citadel's `openSFTP` waits for ever against a forced command, E12). A
  connection that arrives after its deadline is closed, not leaked. No SFTP and no PTY yet (W8);
- every write is cut at 32 KiB: swift-nio-ssh does not split a write larger than the channel's window;
- `ChannelError.alreadyClosed` is the normal end of a channel the machine closed first;
- `V1Link` carries the Core's `V1Client` over channels that come and go: it writes what `connect` returns,
  feeds what arrives to `receive`, ticks the client, and opens a new channel when the client asks, which
  then resumes with `since`.

The package declares Citadel at the commit of 0.12.1 and the fork it depends on, `Wellz26/swift-nio-ssh`,
at `d88989f3d3bb` (its 0.3.7): 78 commits over Apple's 2022 tree from Citadel's authors and contributors,
the last two from the fork's owner (a NIO product for Mac Catalyst; no window adjust after a local close).
Read at that commit: no process, network or environment calls in the library; one known shortcut, a key
offered without a signature always gets `PK_OK`, the refusal coming at the signed request (S-R). swift-nio
is pinned to 2.104.0. swift-crypto is now declared on every platform, because Citadel needs it everywhere;
the Core still takes it on Linux only, and the Mac app reaches none of these packages.

**Why.** One client for every way in (§2.4): `v1`, commands, and later the terminal and files, over the
ssh the nodes already have, with `authorized_keys` doing the restricting. The rules are the ones measured
in W0, not chosen: S-C, S-R, S-H v2, S-C v2.

**Proved by** three gates (docs/08-gates.md): the domain suite's NodeLink cases on the Mac and on Linux;
`Scripts/test-nodelink.sh`, where docker is, which runs the `v1` conformance battery and the key bites
over a real OpenSSH in a container, against `V1ReferenceNode` (the reference source as a daemon on a Unix
socket and a thin `stdio` command, the shape `lampd` will have); `Scripts/check-app-links.sh`, which reads
the manifest as a Mac does and fails if the app reaches another package's product. NodeLink is also built
for the iOS simulator by `Scripts/test-ios.sh`.

**Discarded:** Citadel's `withPTY` for `v1` (it sends `shell`, then the command typed); vendoring the fork
now (pinning a read commit gives the same guarantee and keeps its history readable; to be revisited when it
needs a patch); trusting on first use by default; a read key and an action key of the same type with a
flag; Citadel's own reconnection (it reconnects without asking the `v1` client what it holds).

**Signal to revisit:** the fork moving away from what was read, a channel that needs a window larger than
128 KiB on a mobile network (S-C2), or a need for the terminal (W8).

**Amended at the end of W1 (review).** Pinning Citadel and the fork in the manifest left seven packages
under them — BigInt, swift-asn1, swift-atomics, swift-collections, swift-log, swift-system, swift-crypto —
pinned by nothing, because `Package.resolved` was still ignored as a build product from the days the
package had no dependencies. It is now committed, and `Scripts/check-pins.sh` (part of `test.sh`, bitten
by `bite.sh --pins`) compares it with the graph SwiftPM builds: measured on Swift 6.4, a pin removed from
the file is resolved to the newest version without a word, even with `--only-use-versions-from-resolved-file`.
The same review found that a `V1Link` stopped while a channel was opening, or while an attempt was
failing, came back to `live` or `waiting` and kept the late channel open, and that its clock could start
after `stop`: a stopped link now stays stopped, and closes what arrives late. The client of D174 passes
over what a newer source adds — a kind of reply, an event kind, a refusal code — instead of dropping the
connection, which a source one version ahead would have turned into a reconnection every few seconds for
as long as the app was not updated; an unknown event's number still counts. And the push envelope's
replay guard is keyed on the pair whose key opened it and on the source's journal: keyed on the content's
own `source` and number, one paired source could silence another by naming it with a large number, and a
source restarted with nothing kept would have had every notification after it dropped as a replay.
The service now also bounds what it does not trust a source with: a transcript is cut to what was asked
whatever the source hands over, a name is bounded in bytes as well as in characters (one character can
be four kilobytes), and an id never starts with a dot, so `..` is not one.

## D176 · The terminal over ssh, the size rule of Q7, and the lights of a machine without `v1`

**Decided** (16 October 2026), as the fourth step towards LampBoard on the iPhone and iPad (§2.4, §2.7 and
W8 of the plan, brought forward for the first TestFlight build): the app opens a terminal on a machine,
shares tmux's window size with the Mac by the rule Q7 chose, and shows the lights of a machine that does
not serve `v1` yet.

**What.**
- `NodeTerminal`, in NodeLink: `pty-req` (`xterm-256color`, columns and rows) and `exec` of a command on a
  channel of its own connection, opened on a bare `NIOSSHHandler` and held to the host key the action
  connection accepted. `ActionConnection.openTerminal` is the only way to one; a `ReadConnection` has
  none. Bytes in and out in pieces of at most 32 KiB, `window-change` for a new size, the machine ending
  the channel first as the normal end with the command's exit status, a deadline for every step.
- `TmuxSizeRule`, in the Core, pure: the exact tmux commands. The phone attaches with a new client
  (`sh -c` printing its own pid in an invisible OSC, then `exec tmux -u attach-session -t '=<name>'`), which
  tmux makes `latest`, so the window takes the phone's size at once. In the background its own client,
  found by that pid, gets `refresh-client -f ignore-size` **and** `detach-client` in one call. The iPad that
  watches attaches with `-f ignore-size`, and takes the size by dropping it. Never `resize-window`, never a
  change to `window-size`. `TmuxClientMark` takes the pid out of the bytes; `ActionConnection.attachTmux`,
  `releaseTmuxSize` and `takeTmuxSize` put the two together.
- `V1ProbeReading` and `V1ProbeSource`, in the Core: one read-only command that runs the Mac's own probe
  (`RemoteProbeScript`, read back by `RemoteSessionsDecoder`) and `tmux list-sessions`, and a `V1Source`
  that makes rows from it by the Mac's rules for a remote session nobody announced (`RemoteAdoption`,
  D137, D141): working when Claude Code's file says busy, idle otherwise, the context of the transcript's
  tail, `tmux:<session>` when tmux holds it. Each row carries `stateBasis: sessionFile`, the one new field
  of the row: amber, an answer to read and red come only from hooks, so a row read this way never shows
  them, and says so. A machine that stops answering keeps its rows, unreachable, with the time of its last
  answer. `ProbeLink`, in NodeLink, looks every 20 seconds through the action connection and serves the
  source to a `V1Link` from memory (`LocalV1Channel`), so the app reads these rows through the same code as
  any other source's.

**Why.** The first build on a phone needs the terminal and the Linux machine's lights before `lampd`
exists (W4). The terminal cannot use Citadel's `withPTY`, which sends `shell` and types the command into
it, nor its `connect(on:)`, which crashes in Debug (S-C). Q7's commands are the ones S-D measured on tmux
3.4 and 3.7c: with three clients `ignore-size` alone leaves the Mac as narrow as the phone (B2), and only
the detach gives the window back. The probe is the one the Mac already runs on its nodes; a second reading
of the same files would be a second rule.

**Measured** on Linux, over a real OpenSSH 9.6p1 and tmux 3.4 (Ubuntu 24.04, the Linux machine's
versions): 10 MiB byte for byte on the raw channel, 1 MiB written whole, the read key's PTY refused, `exit 3`
as a normal end with its status; through tmux the pane's text with `❯` intact, a key reaching the pane,
`window-change` resizing the window, no client left after a close; with a Mac at 200 columns, an iPad at 120
and the phone at 45, the phone wins on attaching, `ignore-size` alone leaves the window at 45, the rule
gives it back to 200, the watching iPad's keys change nothing until it takes the size. The same eight cases
passed against the W0 fake node (`lbprobe-nodo`) as against the gate's own node. On the test Mac the look
first failed its own promise: Apple's `python3` wrote its library's bytecode into `~/Library/Caches`, so the
probe runs with `-B`. Through tmux the screen is
tmux's (E7): the comparison of a whole screen with `capture-pane` stays the W0 probes' (S-C, S-S, with
SwiftTerm on Linux), because the vendored SwiftTerm does not build there.

**Proved by** the domain suite (the rule's scripts run under `/bin/sh` against a stand-in `tmux`, the
probe command run against a made-up home that it must leave untouched, the source's rows, events and
silences, the link over it) and `Scripts/test-nodelink.sh`, which now starts a second node with the Linux
machine's versions. Four more bites in `bite.sh --nodelink`: a byte lost from every piece of the terminal,
a read key's line that lets a PTY open, the background rule without its detach, a look at the lights that
writes in the home.

**Discarded:** `resize-window` (the window stays `manual`); `ignore-size` without the detach (B2); the
phone's client found by its tty name (it is not known before tmux starts; the pid is); a terminal on the
action connection's own Citadel session (its handler is not reachable without `connect(on:)`); reading
the transcripts to guess amber (the miniature carries no content, and a guessed amber is the lie D1
forbids); a field per unknown on the row (one basis says it, and the app words it).

**Signal to revisit:** `lampd` serving `v1` on the Linux machine (the probe source then gives way to it),
a tmux release where `ignore-size` alone gives the window back, or Citadel exposing PTY with `exec`.

**Amended after the first two TestFlight builds (16 October 2026).** "Working when the file says busy" was
half the truth. Claude Code writes `busy` for as long as anything runs for a session, its background agents
and tasks included, after the turn has ended. Measured on the Linux machine: a session whose turn closed at
06:49 (`end_turn`, `turn_duration`) still read `busy` hours later, with its agents at work. The Mac, hearing
its hooks, drew it blue (`waiting`); build 1 drew it yellow, and build 2, which read the turn from the tail
but threw the answer away, drew it resting. The probe sends each record's `stop_reason` and a system
record's `subtype`, and the row is now what the file and the tail say together
(`LiveSession.statusFromFile`): not busy is idle, busy with the turn closed is **waiting**, busy with the
turn open or with no turn in the tail is working. Blue is therefore known from the session file; amber,
an answer to read and red are still told only by hooks. The Mac's remote rows take the same blue when
Claude Code's busy lights a row they knew only as idle (`ReducerAction.busy` carries the status). Its own
sessions are read without their tail, so busy stays working there, and their hooks already say waiting.

**Amended after the third TestFlight build (16 October 2026).** The file's `status` is not a yes/no for
`busy`. Claude Code 2.1.300 checks it against four words and computes them in one place for an interactive
session: **`waiting`** when something waits for the person (a permission prompt, an MCP server's question, a
proposed goal, a sandbox's network request, a worker's request, any other dialog it opened); otherwise
**`busy`** while the turn runs or a background agent, teammate or workflow is at work; otherwise **`shell`**
while a background shell runs; otherwise **`idle`**. Its own list draws `busy` and `shell` as working and
`waiting` as blocked; the SDK writes `waiting` for `requires_action`. Measured on the Linux machine with build
3: a session whose turn ended with only a background shell running read `shell` for five minutes, the tail
ending in `turn_duration`; the Mac drew it blue, and build 3, which knew only `busy`, drew it resting.
`LiveSession` now keeps the word (`FileStatus`), and `statusFromFile` reads `shell` as **waiting** (blue)
whatever the tail, since Claude Code writes it only while no turn runs, and `waiting` as **awaiting**
(amber); a word not known yet is idle. The phone takes amber from the file because it re-reads the file at
every look. The row carries no question (the file has none), so nothing offers Allow or Deny for it: a tap
opens its terminal, where the person answers. The Mac does not take amber from the file
(`statusForAHeardRow`): its hooks carry the question and its way back, and a dialog the person closes fires
no hook, so an amber lit there from the file would have nothing to put it out. An answer to read and red
are still told only by hooks.

## D177 · A conversation compacted while idle goes back to rest

**Decided** (17 October 2026, 2.3.1). A row working on Claude Code's word alone (its session file said
`busy`, D141, and no hook has spoken for a turn since) goes back to rest when a compaction ends: the
`SessionStart` of source `compact` puts it at `idle`. Not green: no turn ran, so there is no new answer. A
row the hooks made yellow keeps it through a compaction, because a compaction inside a turn is a pause in it.

Beside it, a way back for any yellow nothing will end. When Claude Code's file has said `idle` for a minute,
the hooks have said nothing for a minute, the reading is newer than their last word and the transcript's
tail does not show a turn open, a working row goes to rest (`AppConfig.fileRestOutweighsWorkingAfter`). On
this Mac from the file, on another machine from the probe, which now sends `statusUpdatedAt`.

And the file's `busy` lights a row only while the tail does not show the turn ended, here as over ssh
(as the phone's branch already did). The summary a compaction writes is a `user` record nobody typed: it no longer counts as a
prompt when the tail is read.

**Why.** Reported on 2.3.0 by its user, the morning of 17 October: a session on the always-on machine
stayed yellow on the Mac, and a click did not clear it, while the phone showed it at rest. Its last turn had
ended at 08:39:58. At 09:33:47 Claude Code (2.1.296 in that process; 2.1.300 is the same) began compacting
it on its own: an idle conversation is compacted "before the prompt cache expired". The compaction takes the
turn guard, the guard is what makes the session `isLoading`, and `isLoading` is what Claude Code writes as
`busy`. So for 69 seconds the file said `busy` with no turn, and the probe lit the row. The hooks this
machine registers saw one event: `SessionStart` with source `compact` at 09:34:56, which the reducer ignored
by design. At 09:34:57 the file said `idle`, and nothing read that. `busy` could light a row and nothing
could put it out, and a click clears only the colours that are news.

**Measured.** In the session's transcript, `compact_boundary` (trigger `auto`, 68,939 ms) at 09:34:56, the
summary, the `SessionStart:compact` hooks' attachments, then «Compacted while idle, before the prompt cache
expired» at 09:34:57; its session file `idle` since then. In the binary: `compactConversation` takes
`turn.guard.tryStart()`, `isLoading` is `isQueryActive || isExternalLoading`, and the file's status is
`busy` when `isLoading`. Pre- and post-compaction hooks exist, but LampBoard registers neither. A compaction
appends 320 KB after the turn's end in that transcript, more than any tail read here, so a tail after an idle
compaction usually cannot see the turn close: the rest asks that it does not show one open, rather than that
it shows one closed. The suite holds the recorded morning, the mid-turn compaction, and the rest's minute
from both sides, and `bite.sh` breaks each.

**Discarded:** taking the file's `idle` at once. A prompt reaches the panel before its `busy` reaches the file,
and a reading in between would rest a turn that has just begun. Also discarded: letting the compaction rest
any working row whose hooks have been quiet, since a compaction inside a turn is itself quiet for a minute or
more.

**Signal to revisit:** a hook that says a compaction was idle, or a session file that says why it is busy.

## D178 · `lampd`, in the shade: the Linux machine's lights served from its own files

**Decided** (17 October 2026), as the first step of W3 of the mobile plan (ADR-65 of the node's register,
approved with E1–E5 on 15 October, and E10 as amended on 17 October): the Linux machine gets a service of
its own that serves the phone `v1`, before it takes any hook.

**What.**
- `LampDKit` and the `lampd` command (`Sources/LampDKit/`, `Sources/LampD/`): `NodeSource`, a `V1Source`
  whose rows are made from one look at Claude Code's files every five seconds. The look is the Core's own
  probe (`V1ProbeReading.command()`, `RemoteProbeScript`), run on the machine instead of over ssh, and its
  rows are `V1ProbeSource.rows(from:)`: the lamp of a row (busy, shell, waiting, idle, the turn, when the
  session last spoke) is decided once, for the phone's look and for `lampd`. `lampd` adds only what a
  machine knows of itself: a background session's job, and the person's choices.
- A numbered journal kept on disk (`NodeJournal`): a restart keeps its name and numbers, so a phone that
  held number 412 asks for what came after 412. A journal whose events outran the rows that include them
  starts again under another name rather than give a number twice.
- The person's choices about the rows (`RowPreferences`: name, mute, hidden, place, read, taken off), each
  with the date it was set, for the Mac 2.4's one-time merge (§2.12). A row taken off comes back when its
  session speaks after it.
- `lampd serve`, under `systemd --user` (`deploy/lampd/lampd.service`): `Type=notify`, `READY=1` once its
  Unix socket is bound and the first look done, `WATCHDOG=1` from the main loop alone; connections are
  served by threads of their own with bounded queues, so a slow phone never holds the loop; SIGTERM tells
  every connection `bye`. No network port, no hook: the 31000 stays the Mac's tunnel until W5.
- `lampd v1-stdio`, the command a read key's line forces: it carries bytes to the service's socket, and
  with the service stopped it reads the files itself, with the same `NodeSource`, for as long as the
  channel lasts. `hello` gains `mode` (`live` or `files`): the phone keeps its lights with the read key
  alone, says "reading files", and never asks for Face ID. A client one version behind ignores the field.
- `lampd devices add|list|revoke`: the phone's two keys as two lines of `authorized_keys` ending in
  `lampboard-device:<id>:read|action` — the read key `restrict,from=…,command="…/lampd v1-stdio --device
  <id>"`, the action key `restrict,pty,from=…`; `from=` is the tailnet and the machine's own networks
  unless given. Every other line is given back byte for byte, and a rewrite that would move one is refused.
- `lampd status`, `doctor`, `usage`, `look`, `replay`; `Scripts/lampd-install.sh` installs the static
  binary, the units marked with their commit, and the contract's runner.
- The wire contract names `awaiting` among the statuses: it is the word the read endpoint writes for
  amber, and the contract said `blocked`, a word no source writes. The reference fixture never had an
  amber row, so nothing had noticed.

**Why.** The Mac's tunnel to the Linux machine drops several times a day, and with it every event of that
machine's sessions (ADR-65's measure); the phone, meanwhile, reads the machine every ten seconds over ssh
with the action key. A service on the machine itself, reading the same files with the same rule, serves the
phone at once, through a key that can do nothing else, and is the place the hooks will reach in W5.

**Measured** in a container with the Linux machine's versions, behind a real OpenSSH (`Scripts/test-lampd.sh`):
the conformance battery passes against `lampd v1-stdio`; on three frames of recorded session files `lampd`
and the phone's look give every session the same lamp; the read key gets `v1` and no terminal, another
network's phone and a revoked one stay out, the house's lines are untouched; with the service stopped the
read key still gets the same lights, `mode: files`; the recorded hook flows reduce to the golden files the
Mac's end-to-end suite holds the app to; the app's Core of commit `0cb9a9c` reads `lampd` and still looks
over ssh. Under `systemd --user` with the unit as installed (`Scripts/test-lampd-watchdog.sh`), a loop stopped
on purpose is restarted in 38 s with `WatchdogSec=30`, the age in `hello` climbing meanwhile; a stop with a
phone attached takes 58 ms and the phone is told `bye`.

**Discarded:** a reader of the session files written again in Swift (the copy that drifts; the probe's
Python is the Core's and already runs on every machine with Claude Code); `v1-stdio` exiting 69 without the
service (E10 as first written: the lights would go out with the service); the heartbeat on a thread of its
own (S-G v2: a frozen loop is never restarted); writing the phone's lines from the phone (R2: trust goes from
the owner, and from W5 from the Mac).

**Signal to revisit:** the tee of W5 (`lampd.socket` on the 31000, the route table, `/mod` read), the push
relay of W4, a new word in Claude Code's session file, or a transcript of hundreds of megabytes read for
`transcript` (the window is 64 MB).

## D179 · A device's actions on a machine, written once

**Decided** (17 October 2026), as the third step of W3 of the mobile plan (§2.6, §5.3 «Actions, once»):
the panel's actions on another machine — New session, Resume, End, Move, Projects, Browse, the project's
files and shell, attachments, `@name`, a background session's attach — are asked by the phone with its
action key, each built by the Core and none by the app.

**What.**
- `NodeAction` (`Sources/LampBoardCore/Live/NodeActions.swift`): the actions by name (`new-session`,
  `resume`, `end`, `move`, `browse`, `peer-send`, …, the names the Mac's bridge takes in W5), each with its
  arguments checked and its one `sh -c` built from the scripts the Mac already runs over ssh (`NewSession`,
  `RemoteMove`, `RemoteFolders`, `RemoteProject`, `RemotePeerScripts`, `RemoteTranscripts`). A value that is
  not what it should be gives no command. Starting in Bypass is refused until the person turns it on where
  it is kept (the Mac writes it into `lampd` in W5, D169).
- Resume refuses a conversation a live process holds, checked on the machine by its session file and the
  process's start (R5-3): a second writer forks a conversation.
- `RemoteEnd`: End from a device that knows the conversation and not its process. The session file is read
  there; a pid reused since it was written is another program and gets nothing; a tmux session is closed only
  when one of its panes holds that process.
- The Move's lock: `~/.lampboard/moving/<id>`, made with `mkdir` on the session's machine, held from the end
  of the editor's process to the take-up in tmux; a second Move meanwhile is `locked` and ends nothing; a
  lock older than five minutes is taken over. The Mac 2.4 checks the same folder (W5).
- `BackgroundAttach`: `claude attach <job>` under a lock file held by the process that waits for it, so a
  second window or device is refused and no lock outlives its holder.
- Attachments by SFTP, into the project's `.lampboard/allegati/` made and resolved by the same script the
  Mac's copy uses, the file created with `SSH_FXF_EXCL`: never over one already there.
- `lampd projects list|attach|detach`: the machine's projects kept by `lampd`, in the Hub's file shape.
- The probe reports each session's `procStart`. It never had: the Mac's «Move to LampBoard…» from another
  machine found no start, and said «Nothing to move» every time since D166.

**Why.** One rule per action, wherever it is asked from: the Mac's remote scripts already hold what ending,
moving and attaching must check, and a second copy in the app would drift from them as the probe's first
copy did. Where a device needs more than the Mac did (a process it cannot see, two devices at once), the
rule goes into the Core, so the Mac 2.4 gets it too.

**Measured** on the fake node behind a real OpenSSH (`Scripts/test-lampd.sh`, `ActionChecks`) with a fake
`claude` that writes its session file as the real one does: every action as the app takes it, and the bites:
an attachment over a file already there, a message written twice, End closing a tmux session that does not
hold the conversation, End signalling a reused pid, a second Move past the lock, a Resume of a held
conversation, a second `claude attach` — each turns its check red.

**Discarded:** actions run by `lampd` itself (`lampd act`): no use on a machine without it, and the phone's
fallback reads such machines; a search of the process list for a running attach (two that arrive together
both find none); copying attachments through a shell's standard input (Citadel's exec has no end of input).

**Signal to revisit:** the Mac's bridge (W5), which takes the same names; a Claude Code that writes its
session file otherwise; an editor's process that no longer ends on SIGTERM.

## D180 · The Mac as a source for the phone: an ssh server inside the app

**Decided** (18 October 2026), as the groundwork of W5 of the mobile plan (§2.4, §2.6, §6.2; Q6, Q7, Q17): the
Mac serves its own sessions to a paired iPhone or iPad the way a node does, the same `v1` from the same Core,
through an ssh server that lives inside LampBoard and opens nothing else.

**What.**
- `LampBoardMacSource`, a target without AppKit, built and tried on Linux as well as on the Mac:
  `MacV1Source`, the column as `GET /sessions` already publishes it, numbered into a journal of the run and
  served by `V1Service` (one protocol, two sources); `MacSSHServer` on swift-nio-ssh, the fork and commit the
  phone's client runs (S-R): its own port, kept between launches; only P-256 keys paired with this Mac, read
  again from `~/.lampboard/mobile/devices.json` at every login, so Forget locks a device out at once; the
  `pair` account with a one-time code of twelve characters, two minutes, used once, closed after three wrong
  ones; every refusal from one address held longer than the last; TCP keepalive 10 s then 3 × 5 s (E14).
- `MacPolicy`, the whole rule in one place: the read key opens `v1` and nothing else; the action key opens
  `v1` (the devices are a `v1` message) and, **only while «Terminal and actions from iPhone & iPad» is on**
  (off by default, Q17), a terminal after a `pty-req` and the named actions. A shell, a subsystem but `v1`, an
  exec line `MacRequest` cannot read: refused, with nothing run.
- The PTY bridge: `forkpty` and `execve` of exactly the command the Hub runs, in the app's context (the PATH
  with Homebrew, the app's permissions); tmux always with `-u` — the app from the Dock has no `LANG`, and
  without it tmux writes a tab, a ❯ or an emoji as `_`, which broke the background rule's own reading of its
  clients before it broke a screen. `window-change` resizes; the channel closing hangs the client up. The
  background rule of Q7 is a named request (E14): the phone's own tmux clients, by the pids of the bridge's
  children, get `ignore-size` and are detached.
- Named actions are `NodeAction`, the node's, built on the Mac from a name and checked arguments
  (`MacActionCall`): New, Resume, End, Move of the Mac's VS Code, Browse, files, git, the mailbox. `projects`
  stays a node's and attachments wait for SFTP. Bypass from the start is refused until the Mac's own setting
  allows it (D169).
- A background session is never attached twice: `MacAttachLedger` holds who has each job; a job the Hub has
  open is shared with the phone (its screen, its output, the phone's keys into it), and one a phone holds is
  not opened by the Hub.
- The Move's lock (D179) on this Mac too: the panel's own Move takes `~/.lampboard/moving/<id>` as a phone's
  does through the bridge, and a Move from the panel to another machine takes it there and lets it go once
  the conversation is taken up.
- Settings › iPhone & iPad (orange-edged, D125): devices with their fingerprints, Forget and Forget all, the QR
  code (`lampboard://pair?…`: the Mac's name, never its host name, the host key, addresses, port, code) and
  the switch. The person confirms each device on the Mac, with its keys' fingerprints. Bonjour announces
  `_lampboard._tcp` with a short fingerprint; the server listens only while a device is paired or a code shown.
- A remote row's badge is its machine's initial, not `R` (the person's yes of 17 October, L.C5).
- The app links swift-nio-ssh, swift-nio and swift-crypto through this target alone; Citadel stays out
  (`Scripts/check-app-links.sh`).

**Why.** The person asked for an app that someone with only a Mac can use (Q14 and their note of 15 October): the Mac is a source of the
first rank, and the person who has only a Mac must not have to turn on Remote Login, which opens every
account of the Mac with a password to the network and runs commands outside the app's permissions (§2.6).
One server, written once against the same `V1Service` and the same `NodeAction` as the node, leaves no rule
true on one source and false on the other.

**Measured** by `MacSourceTests` (67 cases, on Linux and on the Mac) with a phone made of NodeLink: the
conformance battery in memory and over a real ssh, every door of the server tried with the wrong key,
sixty connections of random bytes before authentication, 10 MiB byte for byte through the bridge, the
attaches counted; by `MobileE2ESuite` against the app itself (the battery included); eleven bites in
`bite.sh --macsource` and one in `--links`.

**Discarded:** Remote Login (above); `v1` over HTTPS with a pinned certificate (S-R made it needless); the
bridge's bytes inside `v1` (S-S: a session channel and `window-change` suffice); Foundation's `Process` for the
bridge's short commands — on Linux it left a tmux client a zombie nobody reaped, so `posix_spawn` and
`waitpid`, with output to a file a tmux server may keep open without holding anyone up.

**Left for the rest of W5, with their seams:** the relay client for the Mac's rows (`MacSourceActions.register`
says «no notifications yet»), presence in `lampd` (Q8), the tunnel on 31001 and `lampd` in tee, the read state
and the preferences written into `lampd` (`MacRows` names a node's rows as the node's, owned by the Mac until
`nodesWithLampd` says otherwise), the phone's keys carried to the nodes, the iOS app's side of pairing.

**Signal to revisit:** a phone that cannot reach the Mac's port (a firewall the person runs); Bonjour names
that leak a person's name; a background session shared by two phones at once.

## D181 · `lampd` holds the hooks' port in tee, and hears what the Mac hears

**Decided** (18 October 2026), as `lampd`'s part of W5 of the mobile plan (§2.3, §2.9, §2.12; ADR-65 point 3,
E1–E3). On a node, the hooks' port — the one in `~/.lampboard/port`, 31000 on the always-on machine — is bound
by systemd for `lampd` (`deploy/lampd/lampd.socket`, loopback only, enabled by `Scripts/lampd-install.sh
--tee`) and `lampd` hears every hook and every report of the mod in tee:
- **Read and passed on.** `/signal` and `/mod` are read with the Core's decoders and reducer — the same
  functions `HookReplay` plays for the parity with the Mac — answered at once, and passed on after to the Mac's
  tunnel, which now listens on the next port (`MacNodeLink.secondaryPort`). Each event passed on carries
  `X-LampBoard-Event: <tee>-<n>`, so the Mac 2.4 can drop one it took twice during a switch (E3). With nobody
  on that port the hook is still heard: the Mac away is not a fault.
- **One owner per route.** `HookRoutes.table` gives every route the Mac's `SignalServer` serves one owner:
  served (`/health`), read and passed on, passed on and observed (`/check` held up to 65 s, `/question` 30 s),
  passed on byte for byte (`/sessions` and the mod's routes), refused (`/new`, `/open`, `/chat`, `/next` and the
  Mac's own clients' routes: R2, stricter than before, when the node's token reached them), not found
  (`/watch`). An unknown route is refused and logged. `Scripts/check-lampd-routes.sh` reads the routes out of
  `SignalServer.swift` and the mod's hooks and is red while one has no row.
- **The token adopted.** `lampd` reads `~/.lampboard/token` at each request and never writes one: a token of
  its own would put out the colours of every session started before the switch. As on the Mac, a hook with a
  wrong token is refused and one without is heard; the mod's reports need it.
- **Heard rows.** A row any hook spoke for takes its colour from the hooks (`stateBasis: hooks`, new): green
  with an answer to read, red, amber with its question. It keeps from the file where and what it is. A row no
  hook spoke for keeps the file's rule unchanged, so the gate «one rule for the files» still holds. The files
  keep two words (D177): their `busy` lights a row the hooks left at rest, and their `idle`, a minute old with
  the hooks as quiet and no turn open in the tail, rests a yellow nothing will end — a compaction Claude Code
  ran by itself while nobody typed, whose only hook says nothing of a turn. The defect the plan carried into
  W5 is closed on the node by the same rule as on the Mac.
- **The question the Mac holds** (D80, M9). While the Mac holds a `/check` or a `/question`, the row is amber
  with its text and `heldByMac`, and the push leaves as soon as the amber has lasted the planner's four seconds
  — no longer the 30 s measured in W4. The Mac's answer goes back to the mod untouched; with no Mac the answer
  is an unsigned `ask`, which the mod reads as its own dialog. Nothing on the node answers a permission (R3, R4).
- **The Mac on its own connection** (`lampd mac-link`, `MacNodeLink`). The tunnel's ssh runs it: a beat every
  0.3 s saying whether the service serves from a fresh state (a service whose last look is older than three
  intervals is not serving: the machine's known failure), the node's choices when they change, and the Mac's
  lines down — presence, settings, a panel's low-power change, the migration — handed to the service or, while
  it is down, carried out on the files (`mac.json`, `preferences.json`), so a restart loses none.
- **The Mac at the desk keeps the phone quiet** (Q8, «no double notification»). A fresh `here` counts while
  `lampd mac-link` was seen in the last minute and the Mac said it in the last ten (`MacNodeLink.linkGrace`,
  `presenceStaleAfter`; the Mac repeats it every minute, `presenceRefresh`). Then the planner sees a present
  pseudo-device: nothing rings, an amber stays unannounced and rings when the Mac goes away. Away, asleep,
  never heard, or silent too long: the phone rings.
- **Settings and the migration.** The Mac's permission mode, *Send messages* and palette are kept and served in
  `hello.settings`; the panel's choices about the node's rows are merged once with `RowPreferences.merged`,
  the node's value winning a tie.
- **The way back.** `lampd release` closes the port, stops the socket and its retry timer, and leaves a file
  that keeps the port the Mac's until removed; the Mac's tunnel takes the port back by itself. Without
  `--tee` nothing changes from W3 and W4: the socket's unit is installed and left off.

**Why.** The plan's §2.3: the node's notifications cannot wait 55 seconds behind the Mac's hold, the red and
the question exist only in the hooks, and every hook must still reach the Mac. A tee keeps both: nothing the Mac
sees changes, and the node hears it first.

**Measured** on the fake node (`Scripts/test-lampd.sh`): the port bound on `127.0.0.1` only; a hook with the
pre-existing token heard and passed on named; a wrong token refused; `/new` and `/chat` refused and never
passed on; the Mac at the desk: an amber sent nothing; away: it rang; a question held eight seconds by the
Mac's end made the row amber with «Bash: npm publish» and the push left while held; the idle compaction's flow
reached the Mac's end exactly as sent; `lampd release` gave the port back. The flow is synthesized from the
shape measured on the always-on machine for D177 (the hooks of an idle compaction: a `SessionStart` of source
`compact` after the turn's `Stop`; one inside a turn), not recorded from a live compaction, which comes on
Claude Code's schedule (54 minutes after the turn in the recorded morning).

**Discarded:** `lampd` binding the port itself in production (a crash would lose the hooks of its restart;
the socket keeps them queued, E1); restarting nothing when the socket comes up later (a running `lampd`
cannot be handed a socket started after it, so the retry restarts it once; its phones resume by number).

**Signal to revisit:** two accounts on one node whose ports are next to each other (the next port is the other
account's); a Mac that never repeats its presence; a mod route the table refuses that the node turns out to need.

## D182 · The Mac beside a node's `lampd`: one owner per row, presence, choices both ways

**Decided** (W5 of the mobile plan, §2.3, §2.4, §2.6, §2.9, §2.12; D181 is `lampd` in tee).
- **The tunnel's own connection carries the link.** The ssh that holds the reverse forward runs `lampd
  mac-link` on the node instead of nothing (`MacNodeLink.remoteCommand`); where `lampd` is not installed the
  command waits in silence and the tunnel is the one it was. Heartbeats come back every 0.3 s on ssh's output;
  the Mac's lines (`MacToNode`) go down its input. No second connection, no port, nothing new on the node.
- **The port.** `~/.lampboard/port` and the hooks keep the uid's port. The tunnel binds the next one while
  `lampd` holds the hooks' port (its socket bound before the connect, or three healthy beats), and the hooks'
  own again at the first beat that says `lampd` is not serving, or after two seconds of silence — only when
  that port is free, which with systemd's socket means `lampd` gave up (`TunnelPort`, E2). A tunnel asked to
  move asks the node again and moves only if the answer differs: no restart loop on a socket held by systemd.
  Each beat also says whether the hooks' port is `lampd`'s (`hooks`, found at integration): held in tee, or
  wanted — `lampd.socket` enabled by `--tee` and never released — while the tunnel still holds it, so the
  tunnel steps aside and the socket's retry takes the port. A `lampd` serving without it — in the shade, or
  after `lampd release` — still owns its rows, but the tunnel stays on, or comes back to, the hooks' port,
  which nobody else would hear.
- **What `lampd` forwards** carries `X-LampBoard-Event`: the same event taken twice is answered `already
  taken` and counted once (E3); a route of the Mac's own — `/next`, `/open`, `/new`, `/chat`, the asks' list and
  answers, LampMaster, the Hub — forwarded by a node is refused (R2, «il nodo non comanda il Mac», on the
  Mac's side as well as `lampd`'s).
- **D48 with `lampd` present rewrites nothing**: `lampd` adopted the token for the hooks' port, and a repair
  over it would put out every live session's colours there.
- **One owner per row (§2.9).** While a node's `lampd` answers, its rows are its own (`MacRows`, `owner`), and
  the Mac's relay client sends neither their alerts nor their counts (`PushOwnership`). A node without a
  healthy `lampd` keeps the Mac as owner, as for the public with nodes over a tunnel.
- **The Mac as the relay's client** (`MacPushes`): `PushPlanner`, the rule `lampd` follows, over the rows it
  owns; registrations and the envelope key `0600` in the paired devices' folder; the relay's last word in
  `hello`.
- **Presence (Q8).** At the Mac every device counts as in hand: nothing rings on the phone, the panel shows
  and rings; a row still waiting when the person leaves rings then. Away (the menu, or the screen locked three
  minutes, D114) and asleep are told to every node's `lampd` at once and at each new link. Before the Mac
  sleeps: one alert when something waits («The Mac is going to sleep; 2 sessions are waiting for you»), and
  the Live Activity pushed with its stale date now, grey.
- **Ask at once when away.** While the person is away, an ask or a question the mod proves goes back to its
  dialog at once, signed, instead of waiting 55 s on a panel nobody sees (D80 unchanged at the Mac): the dialog
  is in the terminal the phone reaches, and the node's amber starts without the Mac's hold.
- **The person's choices both ways (§2.12).** The panel's renames, hides, mutes and reorders of a node's rows
  go to its `lampd` as `v1` commands, found by difference so every path of the panel counts; read, unread and
  taken off go as they happen. The node's choices come back and change the panel, and become the baseline,
  so nothing echoes. A read is applied once, and never to an answer newer than the one read. Once per node
  the panel's own copy is merged in; the panel kept no dates, so its values carry `.distantPast` and the
  node's own — written from the phone — always win where they exist.
- **The Mac's settings for the phone** — the permission mode new sessions start in (D169), *Send messages*
  (D172), the palette — in its own `hello` and written to every node, so the phone offers Bypass from the start
  and `@name` on a node only as the Mac allows.
- **Keys carried to the nodes at pairing (§2.4).** The confirmation offers «Also on <node>» for each node with a
  healthy `lampd`, ticked; after the yes the Mac runs `lampd devices add` there over its own ssh (an argument
  list, no shell) and hands the phone, in the pairing's reply, the node's address and the host keys of its
  own `known_hosts` (a revoked line never): trust carried, not guessed. Forget revokes the device on each node.
- **The same device pairing again** with both its keys (the phone forgot this Mac, not its keys) is the same
  device: after the code and the person's yes it keeps its id and the nodes its keys were carried to, under the
  name and capability it gives now, and the reply hands those nodes back without a second `lampd devices add`.
  One key of a device beside a new one is still refused.

**Why.** Each rule is the plan's (§2.3 points 2–4, §2.9, §2.12) made a function in the Core, so the gate bites
it without ssh or a clock: a Mac and a node both ringing for one amber at the desk was the cost W4 accepted
until this decision.

**Measured** by `MacNodeSyncSuite` (domain, Linux and Mac), `MacPushesSuite` (Mac source, Linux and Mac),
`NodeLinkE2ESuite` and the away case of `PermissionE2ESuite` against the real app; eight bites (six in
`--swift`, two in `--macsource`). The end-to-end path through a real `lampd mac-link` is the integration's.

**Discarded:** a probe every 0.3 s over a new ssh each time (a process and a handshake three times a second
per node); a second ssh for the link (a second thing to keep alive and to fail separately); dating the panel's
choices at the migration (it would undo what the person did on the phone since).

**Signal to revisit:** a node whose ssh refuses a command with `-R` (a `ForceCommand`); two Macs paired with one
node (each would be an owner of nothing and both would say presence); a phone that read on a node while the
Mac slept and the panel's green still on after the wake.

## D183 · A remote session stays in the folder it started in, wherever it goes

**Decided.** Without an editor window over there that contains the hook's `cwd`, a
row on another machine belongs to the folder its session file names, written once
at start, whether the `cwd` is below that folder or outside it. Until now the
file's folder held only a `cwd` below it (D51); a `cwd` anywhere else became a
project of its own, named after wherever the session had stepped.

**Why.** Found on 4 November 2026: a session started in its project's folder, with
three others beside it, stepped into a data folder under `~/.local/share` to read
what it was analysing. The phone, whose rows `lampd` builds from the session files,
kept it in its project with the other three; the Mac opened a fourth project named
after the data folder, with one conversation in it. The person reads the project
as where the session was started, and so did one of the two screens: the rule
that disagreed was the one with the condition.

**Measured** by `RemoteWorkspaceResolverSuite` (a `cwd` under `~/.local/share`
belongs to the file's folder), on Linux and the Mac, and by one bite in `--linux`
that puts the condition back.

**Discarded:** trimming the `cwd` to some ancestor (D51 already discarded the guess
about how deep a project is); keeping the condition and teaching `lampd` the same
(the phone was the screen that was right).

**Signal to revisit:** a session whose Claude moves on for good to another project
and is still listed under the first; an editor window over there that contains the
wandered `cwd` still claims the row first, as in D51, and a row found there under
the wrong window would say this rule is needed for windows too.

## D184 · The person moves a session to another project; a `cd` never does

**Decided.** D183 keeps a session in the folder it started in, wherever its `cwd`
goes. When the person means a move, they say so on the machine the session runs
on: `lampd move -- <folder>` from inside the session (asked of Claude in plain
words, "move yourself to that project"), or `lampd move --session <id> -- <folder>`
from anywhere on that machine; `--back`, or a move to the folder it started in,
takes the move away. The move is one file per session, `~/.lampboard/moves/<id>`,
holding the folder (`SessionMoves`). The probe every screen reads a machine with
reports it as `movedTo`, and `RemoteWorkspaceResolver` puts a moved session in
that folder, or in the editor window over there that contains it, **before** any
window is asked about the `cwd`. The session's `cwd` is never rewritten: its
transcript is filed under it, and that is where a resume starts.

The Mac resolves a row it found again only when its session was moved, or was
and is no longer (`mayRehome`); every other found row keeps its folder, as
before. `lampd` reads its own files with no host, and the resolver now takes a
file without a host as the reading machine's own: without that, `lampd` never
found a session's file at all, and a move made there would have moved nothing on
the phone.

**Why.** Asked for by the person on 4 November 2026, the evening D183 was
installed: the same rule that keeps a session where it started when its Claude
steps into a data folder would keep it there forever. A `cd` is the work; a move
is the person's, and it has to be possible to say.

**Measured** by `SessionMovesSuite` (the file written, read and taken back; the
session found among a command's ancestors), `RemoteWorkspaceResolverSuite` (a
moved session before every window; a found row resolved again only on a move),
the probe run under `python3` in `RemoteActivitySuite`, and `lampd`'s
`SmallSuites.moves` (the command, and the phone's rows following a move); four
bites, three in `--linux` and one in `--lampd`.

**Discarded:** a choice kept on the Mac, in the row's menu (the phone would not
follow, which is the disagreement D183 was about); rewriting the `cwd` in Claude
Code's session file (not ours to write, and the transcript is filed under it);
moving on the hook's `cwd` after some time spent elsewhere (a guess, and D183's
data folder would have moved by it).

**Not yet:** a session on the Mac itself, which the Mac places from its own
files and hooks, does not read the moves; a "Move to project…" entry in the
row's menu, which would write the same file over ssh.

**Signal to revisit:** a move asked for and not seen on one screen after its next
look; a session moved by mistake by a Claude that ran `lampd move` unasked.

## D185 · Skip permissions is chosen at each start, where the start is asked for

**Amended by [D202](#d202--auto-is-the-permission-mode-of-a-session-lampboard-starts)**: a form's box is now a
choice of the mode, with Skip permissions among them; the menus keep theirs.

**Decided.** Wherever the person starts or resumes a session on the Mac, they can
choose there, for that session only, to skip permissions
(`--dangerously-skip-permissions`):
- **New session…** has a **Skip permissions** box, with a line saying what it lets
  Claude Code do;
- a project's menu in the Hub has **Skipping permissions ▸** with both of its
  starts, the one that keeps running and the one that ends when closed;
- **Resume a past conversation…** has the same box beside Cancel;
- a row's menu has **Skipping permissions ▸** with its start and its fork (D186),
  and a conversation's line offers **Fork, skipping permissions**.

The box starts as Settings say (D169). Ticked is bypass. Cleared is Settings'
mode, except that Settings' bypass becomes Ask: a box the person cleared means
"ask me" (`NewSession.Permissions.chosen`). Every way a start runs carries it,
because the choice travels in `NewSession.Start` as before: tmux here or over
there, a session that ends when closed, the background start here.

**Why.** Asked for by the person on 4 November 2026: D169's setting is one choice
for every start, and the person wants bypass for one session without turning it
on for all of them, or the reverse.

**Measured** by `LiveLaunchSuite` (ticked bypasses under any setting; cleared
never does) and `MenusSuite` (the submenu, with the fork's own command).

**Not yet:** the phone's starts, which keep the Mac's setting and its own
refusal of bypass (D179).

## D186 · Fork a conversation, and take it up from there

**Decided.** A row holding one Claude Code conversation, and each conversation's
line in an opened project, offer **Fork this conversation**. It starts a new
conversation that begins as a copy of that one, in tmux, in the Hub, in the folder
the original's transcript is filed under:
`claude --resume <original> --fork-session --session-id <new id>`. The new id is
LampBoard's, as for a new session, so its row and its terminal are known before it
says anything. The original is not touched: it may go on running beside the fork.
A conversation held by the Claude app is not offered; the phone does not ask for
forks through the bridge.

**Why.** Asked for by the person on 4 November 2026: to try another direction
from where a conversation stands, without losing the one that got there.

**Measured** by `LiveLaunchSuite` (the line, the id written only when it is one,
no fork of itself) and `MenusSuite` (where the entry sits, and only where there is
one conversation to fork).

**Signal to revisit:** a Claude Code that refuses `--session-id` beside
`--fork-session`; a fork started in a folder other than where its original's
transcript is filed, which Claude Code would not find.

## D187 · Choose the account a session starts in

**Decided.** «New session…» has an **Account** menu, and a project's menu in the
Hub has **As <name> ▸** with its two starts, for each other Claude Code account on
this Mac. An account is Claude Code's own way of keeping several apart: a
configuration folder of its own, named in `CLAUDE_CONFIG_DIR`, with its own login.
LampBoard looks for it as `~/.claude-<name>` on the machine the session runs on and
offers the folders that carry the marker `Scripts/claude-account.sh` leaves.

That script makes the folder by linking every entry of `~/.claude` except the
login, and always `projects` and `sessions`: one set of settings, hooks, skills
and history, two logins. Its `~/.claude.json` is a copy of the default one without
`oauthAccount` and `primaryApiKey`, so MCP servers, trusted folders and onboarding
carry over. The person signs in once:
`CLAUDE_CONFIG_DIR="$HOME/.claude-<name>" claude auth login`.

The line a pane runs becomes
`test -d "$HOME/.claude-<name>" && env CLAUDE_CONFIG_DIR="$HOME/.claude-<name>" claude …`,
and the script that makes the tmux session stops first, saying so, when that
machine has no such folder: Claude Code would make an empty one and ask to sign
in as if the account were new. A start in another account never falls back to a
background job here, whose supervisor lives in the default folder.

**Why.** Asked for by the person on 13 November 2026: each project works on one
account, chosen when its session starts. He chose a folder per account over a
long-lived token per account, so that Remote Control and the claude.ai connectors
keep working in every account.

**Measured** by `StartChoicesSuite` (the line, the account kept when the mode
changes and the other way round, the check in both scripts, names refused, only
marked folders offered) and `Scripts/test-claude-account.sh` (22 checks in a home
of its own; red on a link Claude Code replaced and on a history of the account's
own). On the test Mac with Claude Code 2.1.303: a session in a made account ran the
default folder's Stop hook and filed its transcript under `~/.claude/projects`; a
bare folder ran no hook and kept its transcript to itself; the same conversation
was then resumed from the default folder.

**Not yet:** the accounts of another machine, which are taken to be named as this
Mac's; a row that says which account it runs in; resume and fork in another
account; the phone's starts. Two different logins were not tried on the test Mac,
which has one test login.

**Signal to revisit:** `check` finding a link replaced by a file (Claude Code
writing settings by rename), or a Claude Code that keeps something per account
under a name this script links.

## D188 · Every start offers the same choices

A session starts from six places: the panel's ⋯ (**New session…**), a row's
menu, the menu of a conversation under a row, a project's menu in the Hub, the
sheet that attaches a project, and the one that resumes a past conversation.
Each now offers the same three choices, together: kept running in tmux or ended
when its terminal closes (D168), skipping permissions (D185), and the account
(D187).

A menu offers them in one shape, built once in Core (`Menus.starts`): its own
starts; **Skipping permissions ▸** with the same; **As <account> ▸** for each other
account, with the same and **Skipping permissions ▸** inside; and **New session
here…**, the form with that machine and folder. A form draws them with one view,
`StartChoicesForm`. The form also browses another machine's folders over ssh, as
attaching a project did, and opens from the Hub's toolbar too, with ⌘N.

A row's start is now the Hub project's two, "keeps running" and "ends when
closed", in place of "Start a new session in this folder". Resume and fork take
an account: the history is one folder for every account, so any of them can take
a conversation up.

**Why.** Asked for by the person on 13 November 2026, after 2.4.6: the project's
menu offered **As personal ▸** (an account) but no way to skip permissions in it, New session
was only in the panel's ⋯ and could not browse the other machine, and the views
disagreed on what a start could be.

**Measured** by `StartChoicesSuite`: one shape wherever a menu starts a session; a
walk of the whole tree checking that every start does what its place says and
that none comes twice; a row's menu carrying the same shape with its fork.

**Not yet:** the phone's starts; a row that says which account it runs in.

**Signal to revisit:** a start place added without `Menus.starts` or
`StartChoicesForm`.

## D189 · A remote row its hooks made first is named by the probe

A session on another machine gets its row in one of two ways. Either the probe
finds it before it says anything, and adoption names the row as Claude Code
names it there (D137). Or it speaks first, and its hooks make the row. That row
had no name, and the title read that names a local row finds nothing, because the
transcript is on the other machine. A session started there and busy at once
stayed nameless: one more row called after its folder among the project's others.

Now, each time a machine's probe answers, every row on that machine without a
title takes the name its probe reports (`RemoteAdoption.names`). A row that has
a title keeps it, and a probe names only its own machine's rows.

**Why.** On 18 November 2026 `shop-explorer`, started in tmux on the
Linux machine and working from its first second, was the only one of seven Shop
sessions the person could not find on the Mac. `shop-strategist`, started
the same way, had its name because LampBoard had restarted since and adopted it.

**Measured** by `LiveAdoptionSuite`: the unnamed row is named, a named one keeps
its title, another machine's probe names nothing, and a blank name gives none.
`bite.sh --linux` keeps the named rows instead and demands the suite fail.

**Not yet:** a session renamed on the other machine after its row was named
keeps the first name.

**Signal to revisit:** a remote row shown by its folder while its machine's
`~/.claude/sessions` file has a name.

## D190 · The cap on an opened project leaves out only conversations at rest

An opened project shows at most six conversations, so that one project cannot
grow the panel past the screen, and a line under them says how many more there
are. Those six were the first six opened. A seventh got no line of its own
whatever it was doing, and the line saying how many were left could not be
clicked. The only way to reach the seventh was the project's own line, which
opens the most urgent conversation but looks like a folder.

Now the cap leaves out only conversations at rest, the last opened first
(`RowSession.shown`). A conversation that works, waits or has an answer always
has its line, in the row's order, even past the cap. The tail line opens the
rest, reads «show fewer» once it has, and the choice is remembered like the
project being open.

**Why.** On 27 November 2026 the person could see `shop-strategist`, waiting
on work it had started, only by clicking Shop's first line. It was the
seventh of seven agents in that project.

**Measured** by `RowSessionsSuite`: seven conversations with the waiting one
opened last keep it among the six, opened in full they show seven, and seven at
work past the cap all keep their lines. `bite.sh --linux` lets the cap hide one
at work and demands the suite fail.

**Not yet:** dragging a conversation inside a capped project moves it by the
lines shown, so a drag across a line the cap left out lands one place off.

**Signal to revisit:** a conversation that is not at rest absent from its
opened project's lines.

**Since 29 November 2026** the cap has nothing left to do in the Hub: folding leaves out
the silent ones only, and opening shows all of them as slim lines (D195).

## D191 · One place for what waits on the person: the Registro and its brake

Questions buried at the end of long turns, problems announced once and never
again, and work that says "done" with nothing to show had no place of their own.
A question at the bottom of a turn was a green row: the person looked, the light
went grey, and the question was gone. Now they have one place, the Registro, kept
by `lampd` in an append-only file, and the brake comes before any autonomy.

- **The Registro** (`Registro/` in the Core, `RegistroStore` in `lampd`): items
  that change only by events. A question carries its proposal and a deadline; a
  problem is a state with a probe and five phases, and it closes by itself when it
  recovers; the same failure is one item with a counter, reopened within a week;
  the same write is one write; an item belongs to a project and its role, or to a
  conversation with the chain of its ids, so `/clear`, a fork or a rotation keep it
  owned. A free message in the conversation makes a question "maybe answered" (amended by D196: it
  touches no declared item) and
  closes nothing.
- **The deadline** runs only a frozen act — typed parts, preconditions, a hash —
  whose class a rule gives, never the agent's label: a bundle is its worst part, an
  unknown step is irreversible. It counts from when the person saw the item, runs
  only where the project switched it on and once the brake exists, and only if the
  conversation has not moved on and every precondition still holds.
- **The director as the filter** in an Org chart team: a role's questions and
  steps for the person go to the director as `blocked`; a step only the person can
  take reaches them after the director's thirty minutes, with its note.
- **The brake**: `lampd guard` answers Claude Code's `PreToolUse` hook, so it holds
  in bypass mode too: STOP holds everything; root, store review, a message out, a
  payment, a key changed are the person's; away, a destructive command waits
  (D116). `lampd stop`, `resume`, `away on|off`; `lampd item` (or `voce`) to write, `lampd
  inbox` to read.

**Why.** ADR-69 of the node's register, ratified on 28 November 2026, after a week
in which nineteen problems announced in sessions and eleven in automatic runs went
unseen, and the person works 94% of the time with permissions skipped.

**Measured** by `RegistroSuite`, `RegistroTeamSuite` and lampd's `RegistroStoreSuite`.
`bite.sh` runs a deadline that ignores the class, a free message that closes the
question, a guard that lets root through and a role that bypasses its director,
and demands each suite fail.

- **The Inbox on the Mac**: `lampd` sends it up the tunnel's link when the file
  changes and once a minute; the Hub shows it as its first row and as a page,
  every machine's together. `inbox` over `v1` for the phone.
- **The net over the transcripts** (`lampd collect`): the directives' blocks, and
  a question left at the end of a conversation nobody answered. Over the Linux
  machine's real transcripts of a week it found two such questions; with the
  first version, which also counted questions the person had answered, it found
  fifty-eight in six hours.

- **Told on the phone**: with `registro` on, every two minutes what entered Needs
  you or Broken since rings, once, as a summary — the kind the app already shows —
  never while the person is at the Mac. One notification per item replaced in place
  needs the relay, not changed tonight.
- **Answering from a device**: `RegistroAction` — seen, an option, words, tomorrow,
  done, clear, accept unverified — from the Hub on the tunnel's link and from the
  phone as `v1`'s `item`, the action key only. Choosing an item marks it seen, and a
  deadline counts from there. The answer is in the Registro; carrying it into the
  agent's conversation with a receipt is the next step.

- **Answering from the phone**: a hold or a swipe on an Inbox row offers the same
  gestures, sent as `lampd item` over the action key (`NodeAction.item`), each word
  quoted; an action without what it needs is refused before ssh.

- **The minimal executor** (P9, `ActRunner`): with `executor` on and the project
  named in `deadlines`, a fallen deadline whose frozen act the rule calls reversible
  runs its commands, after each precondition's own check exits 0; a part that fails
  makes it «to check». Without a check, a precondition does not hold, and an act
  with none does not run. Never for a parked item, one the person wrote about in
  the conversation, or a step that is theirs; never `lampd` itself; nothing a shell
  would expand. Each run is claimed in the Registro before it starts and STOP is
  read again, so a run cut short is «to check» and never runs twice. Off.
- **The director's digest** (`lampd item digest`): a project's changes of class
  since the last one, with a fingerprint taken before any model is called; nothing
  new, exit 3, no wake.
- **The rotation's note** (`lampd handoff`): Paperclip's session handoff, ported
  with attribution (`Ported/PAPERCLIP.md`, `NOTICE`): 24 KB at most, the newest kept.
- **Rotation** (`lampd rotation`, §9): past 150k, cold after 55 minutes, or new
  instructions, only between turns; lampd decides and the waker starts the fresh
  session from the handoff (D179). Without a note, no rotation (exit 4).
- **Not asked twice** (P16): a question the person answered, asked again with the
  same identity, is not asked again; `lampd item new` gives the answer back.

- **The item's page has a way forward** (28 November 2026: «I don't understand what
  I should do with this list if there is no call to action to resolve, only one to
  postpone»). An open item in Needs you or Broken always has a button that moves it
  forward, or says there is nothing to do; Snooze is never the only one. The page is
  one value in the Core (`ItemPage`), drawn by the Hub and the phone. An agent writes
  what it needs in fields of its own — the step, why, the link, the check — never read
  out of prose. «Give to…» reaches the agent's conversation, once, with a claim, and
  the item leaves only when it is there; a problem stays until its check passes,
  whoever it was given to. «I did it» runs the item's own check; without one the
  person's word closes it and the page says so. A refused action says why. Conservative
  readings of the mock: no button that does nothing («Owner gone» disabled), no «I did
  it» on a question, Reply… kept on a step with no options, Snooze… on a broken item
  that asks a gesture, and a broken item given to an agent is not closed.

**Reviewed** the same night by a second reader, in the code: fifteen findings,
all corrected with a case each — a reply read in a later pass that left the
question standing, a payload that could outgrow the Mac's link, an Inbox kept green
from a link gone quiet, an answer said sent when nothing went, a problem closed on
a word, keys shared across projects, root after a newline, a guard that blocked a
`grep` and LampMaster's own tool, an agent able to lift STOP.

**Not yet:** carrying an answer into the conversation; problems told in free
text (only the blocks are read); the hook installed in the projects; the executor
that carries out an act; LampMaster's row as «Search or ask».

**Signal to revisit:** an item the person had to find in a transcript; a deadline
that ran an act the person would not have run.

## D192 · The agent is chosen when a session opens

**New session…**, **New session here…** and **Attach a project** (with a session
started there) ask which agent to start, before anything else. The choices are
Claude Code, as always and first; the known agents Codex, opencode and
Antigravity (`agy`), each only where that machine has its program installed; and
any command the person configured, a name and a command line: in Settings on this
Mac, in `lampd`'s configuration on another machine. Another machine says what it
has with `lampd agents`, asked over ssh in the person's login shell when a form
names it; until it answers, it offers Claude Code alone.

Every agent starts the same way: its interactive program in a tmux pane in the
folder, in the person's own shell, and the Hub's terminal shows it. The account
and Skip permissions are Claude Code's and are not offered for another agent,
which also always keeps running in tmux: its row is its tmux session's. The start
tags that session with the agent and an id LampBoard chose (`@lampboard-agent`,
`@lampboard-session`); this Mac's tmux round and another machine's probe find it
by them. The row is open while the session is there and goes when it ends; it is
named after its agent, and its lamp rests. Nothing paints working, waiting or
ready from a pane. The one exception is opencode, whose state is read from its
own `opencode.db` (opencode 1.x): working while an answer streams or a tool
runs, done when the run closed `succeeded`, stopped on `failed`; older versions'
JSON files are not read. Resume takes up Claude Code's conversations, and says so.

On this Mac a Codex session gets its row from the Codex probe, as before, and no
second one. The phone's bridge to the Mac starts a known agent by name and never
takes a command line from the phone.

**Why.** Asked by the person on 28 November 2026 (r5.3 §21 of the plan): the Hub
opened only Claude Code, and the person works in more than one harness. The
product stays generic: known agents, plus any command, with no personal agent named.

**Measured** by `SessionAgentSuite`: the roster and the answer of `lampd agents`
taken on no trust, each agent's line and tags, a command's own quotes run through a
shell, a tagged pane as a row, opencode's state from fixtures and from a real
database under the probe, and a real tmux tagging a start. On a node behind
OpenSSH, by `ActionChecks`: listed where installed, started in tmux by `lampd`'s
own action, its row open, and gone with its session. On the Mac, by the Hub's
end-to-end case: opencode started in tmux as itself, its row open and named, gone
when its pane goes.

**Not yet:** the phone's New session; a role of a team with its agent; a state
reader for Antigravity or a person's command; Codex's row and terminal joined on
this Mac; End session for another agent's row.

**Signal to revisit:** a row of another agent that lies about its state, or an
agent installed that the form does not offer.

## D193 · One name per action, and one menu per thing

An action has one name on the Mac, the phone and in Settings, in sentence case,
written once in `ActionNames`; «…» is part of it exactly where something more is
asked, a question included. A project has one menu and a conversation has one, as
data (`Menus.project`, `Menus.conversation`): what is done to one conversation is
in its own menu, and what is stored by folder or starts in the folder is the
project's. An entry that cannot be chosen now says why in its own words, because a
menu shows no tooltip. What cannot be taken back is last, after a divider, and
asks; *Remove this row* does not, because the row comes back with its session's
next signal.

The names that changed: *Launch at login* is *Open at login*; *Other Macs* is
*Other machines*; *Acting from the panel* is *Acting on sessions*; *Mute all
alerts* is *Mute alerts*; *Remove from Projects*, *Disconnect* and *Forget* ask
first, and their names say so. On the phone *Legend* is *What the lights mean*,
*Start a new session in this folder* is *New session here…*, *Remove from the list*
is *Remove this row*.

**Why.** On 28 November 2026 the same action had up to three names, a project had
three menus (the longest of twenty-five entries, whose *End session…* ended the most
urgent conversation unsaid), and the phone's words were its own. Asked by the
person: every menu item by item, coherent with the way the app works now, nothing
good lost.

**Signal to revisit:** an entry looked for where it is not, or a second name for an
action in a table of `ActionNamesSuite`.

## D194 · LampBoard is an app, the Hub is its window, the lights are what it minimises into

**Decided.** LampBoard is a regular Mac app. It is in the Dock and in ⌘Tab from its
launch to its quit, with a menu bar. Opening it, from the Dock, Finder, Spotlight or
`open -a`, opens the Hub, as it was left: the conversation or the project, the size,
the columns, full screen. *Show lights only* (⌃⌘L) puts the Hub away into the lights,
where one click on **Open the Hub** brings it back. Closing the Hub ends nothing. The
lights stay, in their two forms, and the floating ones step aside while the Hub is on
screen. *Show LampBoard in the Dock* (Settings › General, on) gives the accessory
back when it is off.

This supersedes the parts of **D138** that made LampBoard regular only while a window
was open and left it without ⌘Q, and the part of **D40** that kept the menu bar's lamp
off until it was asked for. Out of the Dock, both hold as they were written.

**Why.** Since D162 a session is read and driven in the Hub, and D165 left it as the
only place. The app still opened on the column of lights, and the Hub's door was one
glyph at its foot. The person: "the Hub is the main view, which can be minimised into
the lights"; and "the app must become an app like the others".

**Who opened it** (`LaunchKind`), because only a person's launch may change what is in
front:
- the login item, by macOS's own mark in the launch event;
- an update, by a mark the updater leaves as it quits, good for five minutes;
- a launch behind the person's work: LaunchServices started it and it is not active.
  Measured on macOS 27: `open -a` finds the app active before
  `applicationWillFinishLaunching`, and `open -g` and a login item never active;
- else the person, a terminal included, where nothing puts it in front.

The person's launch opens the Hub. Every other one restores what was there — the Hub,
minimised, or only the lights —, asks nothing, and does not take full screen, which
would move them to another Space; the Hub takes it when they come to it. LampBoard
never activates itself at a launch: macOS already did, or the person did not ask.
Where the Hub was is written as it changes, so a crash comes back as a quit does.

**The floating lights** (`LightsRule`). Aside while the Hub is on screen on this Space;
there when it is closed, minimised, hidden (the panel cannot be hidden with the app) or
on another Space. Asked for (a click on the lamp, the shortcut from any application,
*Put the panel in its own window*) they come over the Hub and go when the person looks
elsewhere, as the menu bar's panel does. A quarter of a second settles a change, so a
change of Space is one change. At a launch with the Hub they are not shown first.

**The menu bar** is data (`AppMenus`): its entries, words and keys, what each says now
and why it cannot. Session and Project are built when opened, from the chosen
conversation's and project's own entries in their order; what cannot be done is there,
disabled, with the reason under it. Chosen, an entry looks again: if the conversation
is no longer the chosen one, it does nothing. Every key LampBoard answers is in one
table (`AppShortcuts`), which Help › Keyboard shortcuts shows and a test reads for
collisions. Every key of the menu bar holds ⌘, so nothing typed into a terminal, Claude
Code or the panel's queue is taken.

**⌘Q** quits, and asks only when something ends with it: a session that ends when
closed (D168), a shell of the last column with a program running, a shell on another
machine, where LampBoard cannot look. A signal, a Mac shutting down and an update ask
nothing; the update's own question says what it ends. While the panel holds the
keyboard and another application is in front, ⌘Q does nothing: it was meant for that
application, which is D138's reason, kept. In front is `NSWorkspace`'s word, since
`NSApp.isActive` says yes then (measured with a real key).

**CHOSEN.**
- The lamp in the menu bar is on unless switched off. Its switch stays, since hiding it
  was something a person could do; without a Dock icon it cannot be switched off.
- macOS does not relaunch LampBoard at login on its own (`disableRelaunchOnLogin`).
  Open at login does, and carries the mark that says so; a second, unmarked way would
  be read as the person.
- A click on the Dock with the Hub on screen brings LampBoard's windows forward in the
  order they had, as macOS does, rather than raising the Hub over Settings.
- The Hub's *Show lights only* keeps the terminals attached, as minimising does. With
  no other window of LampBoard's on screen the app then hides itself, and the keyboard
  goes back to the application before it; measured, an app whose only window is
  ordered out stays in front with nothing to type into.
- A notification's click lands in the Hub, on its conversation, read. Before, a
  session of VS Code raised VS Code; the Hub offers that with ⌘↩.
- "Keep them in tmux" is not offered at quitting: a session already running in
  LampBoard's terminal cannot be put in tmux without ending it.
- *Check for updates…*, *Show only what's waiting* and the rest keep the names they
  have elsewhere (one name per action). Close is in File, as on every Mac app.
- Closing a window that holds a session that ends when closed puts its terminal back in
  the Hub. It ended the session, without a word, which D168 never said a window does.
- The regular app's alerts raised by nobody's gesture (the menu bar full at a launch,
  the port taken) wait until the person comes to LampBoard: in front they would take
  the keyboard, and behind them macOS bounces the Dock icon.

**A test's instance** — a fake home, another port, no panel — is *quiet*: never in the
Dock, never in front, nothing restored. `--presence regular` or `accessory` asks for
the other two. Only `Presence` activates the app or sets its policy, and a gate reads
the sources for that.

**Measured.** `AppLaunchSuite` and `AppMenusSuite` for each rule; `AppShellE2ESuite`
on the real binary, as a regular app on a Mac with a screen; a bundle opened by
LaunchServices on the test Mac for what a spawned binary cannot show: `open -a`,
`open -g`, a login item's event, the frontmost application before and after.

**Not yet.** A URL scheme. Moving a running session into tmux. A real log in, with the
login item registered: the test Mac's account was not logged out for it.

**Signal to revisit.** The keyboard found in LampBoard without a gesture; lights that
flicker, or that are nowhere; a menu entry that did something to a conversation other
than the one on screen.

## D195 · A project is a heading, and a light belongs to a conversation

**Decided.** In the Hub's column a project is a heading of 28 points that says only what
is true of the project: its folder and name, a team it has stopped, one coloured mark
from its sessions, how many living ones are silent while they are folded, an org chart,
its machine. Conditions of the project that hold are there too, small: alerts off, a
machine that does not answer. No lamp, no second line, no time, context, cache, unread,
conflict or sub-agents: those are a conversation's, and are on its line.

- Every conversation that is not silent has its line under the heading, folded or not.
  Folding leaves out the silent ones; open, they are slim lines. The chevron is there only
  when there is something to fold. The team's director is first; the others keep the
  person's own order, which a drag changes.
- The mark: red (failed) and orange (needs the person) win over everything, both when both
  are there, each with its number; else the most urgent alone, in `urgencyRank`'s order:
  green, yellow, blue. The Inbox's counts are in the heading's card and on the project's page.
- «Resting» is not in the Hub: a project at rest keeps its place in the person's order.
  «No session · N» at the foot, folded and remembered, holds the projects with no living
  session, in the order they were attached; they are not dragged among themselves.
- «Living» has to be true. A project on a machine that does not answer, or was not asked
  yet, is never under «No session»: it keeps its place in the list, with a «?» when the
  machine was asked and did not answer. On this Mac a session killed without a
  `SessionEnd` loses its row at the next read, five seconds; the last one alive kept it
  for twelve hours, because an empty read is never believed, and now goes when its own
  process is known to be over.
- With «Only what's waiting», what does not wait folds too and the note says how many; no
  project leaves the list. Samples are headings that a hand cannot move and write nothing.
- A project is dragged by its heading, to any place of the list; dropped on a terminal, one
  of a single conversation still asks it. A heading's click, two clicks, ⌘, ⌥ and ⇧ do what
  they did on the row (D150), and its card on hover is the project's.

**The panel reads the same way**, in the menu bar and floating, by the same rules
(`ProjectColumn`), at its own measures: a heading of 22 points, the two-line row (33) of
every conversation that is not silent, the silent ones behind the chevron as slim rows of
20. It has no team mark. «Resting» stays at its foot and folds the projects whose every
session has been silent for the panel's own twelve hours, their names in its card; the
projects with no session are not there; the narrow panel is as it was. A heading's click
opens the project's page in the Hub, brought forward; two open its most urgent
conversation, and the panel, which drops a second click everywhere else, lets that one
through. Under the menu bar's icon the first click waits for a second, because the Hub
taking the keys puts the panel away. Alone under its heading, a conversation's grip still
moves its project. The cap of six (D190) is now only the narrow panel's. It is taller, as
the person accepted; its height is what it draws, never past the screen, and then it scrolls.

**Why.** The person, on 29 November 2026: approved as mock version 15, and the marks as
version 17. A row that was a project and a conversation at once said one's light and the
other's name. And dragging projects among themselves did not work. Reproduced with a
real mouse on 2.6.0: a project of several conversations carried a type declared nowhere,
and a provider of that type alone starts no drag; one at rest or filtered was not a place
to drop on; and the place was an index counted over the rows drawn and used over a list
with the resting ones in it.

**Measured** by `ProjectColumnSuite`, `HubColumnE2ESuite` (the drag through the column's own
drop, and the panel's headings), and a real mouse on the test Mac: six projects dragged onto another, every one
landing under the accent line, the order the same after a relaunch.

**Signal to revisit:** a conversation that is not silent with no line; a project with a
living session under «No session»; a project that a drag does not move.

## D196 · The person's words go where the page says, and what did not arrive is said

**Decided.** Where the words about an item go is one function, `ItemReach.route`, asked
at the moment it is needed by everything that says it or does it: the page, `item show`,
the courier of answers and undos, the push. Its answer is the item's own conversation;
with none, its role's; with neither, the project's director's; an owner that is gone,
whoever its items passed to. It is running, at rest, started by the executor, or nobody,
with the reason.

- `item new` without `--session` takes the conversation it is run in
  (`CLAUDE_CODE_SESSION_ID`), when that conversation is in the project's folder and no
  other answers for that role.
- An answer that does not arrive is said as what it is, and comes back in front of the
  person as *Your answer did not arrive*, with one push: after ten minutes with nobody to
  send it to, or refused; after an hour for a conversation that is not running; after six
  for one the executor starts. They answer again, open or resume the conversation, or put
  it away. The history says *delivered*, to whom and when, or *not delivered*. What was
  answered before and never carried goes now, inside its two weeks, saying when it was given.
- Read is delivered: the conversation the answer goes to that reads it with `item show`,
  or with `item new` asked again, has it; so has an agent that resolves the item after it,
  and a director started with it in its digest.
- A message in a conversation touches no declared item, and *maybe answered* is gone. A
  transcript does not say who typed: a prompt the person types and one a script types into
  the same terminal are both `origin: human, promptSource: typed` (measured, 60
  conversations of 29 November 2026). So it still closes the questions the net caught in
  that conversation, as *a message came into its conversation after it*, never *you*; and
  it still holds back a frozen act, which is the safe side of not knowing.
- *If you do nothing* says the agent's own words, the act, the deadline, or nothing. The
  fixed *Nothing happens: it waits for you* contradicted titles that said what would happen.
- *I did it* with nothing to check it is the person's word, and they take it back within a
  week: the item opens again. *By you* is only for the person's own devices; what
  `lampd item close` closes carries its agent's name, or *from the command line*.

**Why.** On 29 November 2026 an answer given at 09:20 had not left two hours later: the
item named a role and no conversation, the page resolved the role and said where the
words would go, and the courier looked only at the item's own conversation, so it waited
for ever under *answered*. Most of the open items were the same. The proof is end to end:
the real binary, a session's box, an item filed for a role, an answer down the Mac's link.

**Signal to revisit.** An answer said delivered that its agent never saw; an answer
brought back for a conversation the person keeps closed on purpose.

## D197 · An item is a conversation, and only a word or a check closes it

**Decided.** What the new Inbox needs is in the Registro, and [docs/10](10-inbox-payload.md)
is its contract. Every item, of every kind there was, asks one of three things (decide, do,
know), derived and never stored, and stands in one of three views (to do, waiting, done),
worked out in Core. It carries its steps, the pictures it asks for, how long it takes, when
not to do it, a decision already taken, the other signs of the same cause, and who could
take it. It has a conversation, the person's words and the agents', with pictures.

- **The trip says what is proved.** *Delivered* is the box taking the message whole. *Picked
  up* is our message in the transcript and the agent's work after it. A stage with no proof
  is not drawn, and each message has its own.
- **Time closes nothing.** An answer stays with its agent until the agent resolves it, its
  check passes, or the person closes it on their word. Two hours after it was picked up the
  agent is reminded, once, while its conversation runs; a day later the row says *no word
  back*, is folded, and is still there. The turn's closing words are kept in the
  conversation, as read from it: they close nothing.
- **The six seconds are the app's**, with the words kept as a draft.
- **Pictures**: PNG, JPEG, GIF, WebP, HEIC, told by their bytes; 4 MB each, four to a
  message, `0600` under the state folder, refused under 5 GB free, kept ninety days after
  the item is done.
- **The format warns.** A title of more than ten words, a choice with no options, a task with
  no steps, no word on what happens if it is left, a machine's time or an id: the item is
  accepted, marked, and its agent told. `"itemFormat": "enforce"` refuses it.
- **The language** is a preference with its date; `system` is what the Mac says it is, and
  with no Mac heard none is asked for.
- **Nobody speaks as the person.** The new verbs are behind the guard; a device said from
  inside a conversation is refused; the courier names no command the guard denies where the
  agent works.

**Why.** Approved by the person on 29 November 2026 on a mock, after an answer that never
left and an Inbox of twenty-eight items of which none said what came of it.

**Signal to revisit.** Waiting filling with *no word back*; a picture somebody looks for
after ninety days; an agent refused a true alarm by its format.

## D198 · An agent settles an item only after the person's words

**Decided.** `lampd item resolve --item <id> [--result <line>]` is how an agent says that what
the person told it is done. The guard lets it through, and nothing else changes in the
guard. The limit is in the engine: resolve is taken only on an item that is open or waiting
and whose last words are the person's.

- **The rule.** *The person spoke last* becomes true when they answer, write in the item's
  conversation, give it to an agent, or undo it. It becomes false when the item is asked:
  when it is created, when it opens again as a new episode, when it is written again with its
  identity while open and **what it asks changed**, and when an agent writes `item say --back`. It becomes false too when the person
  takes their answer back or opens the item again, and when it is settled. An agent's reply
  without `--back` changes nothing: an agent that replies first can settle after.
- What it asks is its question, its options (id, words, only-you), its steps (words, command,
  link, who) and its pictures, with case, spaces and punctuation left out. Numbers count. The
  detail, a line under an option and the order of the options do not, and what a writing
  leaves out is as it was: the same words from a check that runs every hour ask nothing new.
  The row and the page carry what it asks now (D200).
- A problem is never settled by a word, and an item closed already is refused. Each refusal
  says why; a question of its own an agent takes back with `item withdraw`.
- A message typed in a terminal is not the person's word on an item: nothing says who typed
  it (D196). The one exception is D199's.
- **Done says which it was**: *verified by the check*, *says <agent>*, *on your word*. They
  are never drawn alike, and each can be opened again. The line shown is `--result`; with
  none, the closing words of the agent's turn.

**Why.** Only a word or a check closes an item (D197), and the guard denied the word. The
person allowed it on 29 November 2026, as relayed by the session that asked them; the
proposal was this narrowing.

**Signal to revisit.** An item settled that the person had not settled; an agent refused
where the person had spoken.

## D199 · What the person writes in the conversation opened from an item is their word on it

**Decided.** The Hub knows which keys the person pressed in its own terminal, which no
transcript does. When they send a line there, in the conversation they opened from an item,
the app says so (`spoke`: the item and the device, no words). It counts as the last word for
an agent's resolve (D198), is drawn as *you wrote in the conversation*, holds back the item's
act, and has no trip, because nothing carried it. It closes nothing and opens nothing. The
guard denies it to agents, and from inside a conversation it is refused.

With it, three things the approved mock has:

- **The same visit** (`--with`, at most three): told by either item, dropped when the other is
  done.
- **After the window**: `--not-between "15:00-22:00 after the final"` has a label, and the
  moment the window ends is worked out in Core for the Mac and the phone: in the window's own
  zone, said in the person's. An hour the clocks skip is the moment after it, and one that
  comes twice is the second.
- **The language from the phone**: the `cmd` the other preferences use, with no Mac needed.

**Why.** Without it an item settled in its conversation, as the mock has it, could never be
resolved by its agent.

**Signal to revisit.** A `spoke` for a line the person did not press: the app that sent it is
wrong, and the resolve after it was not theirs to allow.

## D200 · An item asked anew is the new question, and an old answer is not its answer

**Decided.** When an open item is written again and what it asks changed (D198), its row and
its page carry the latest question, options, steps and pictures, and it has a new version.
What it asked before stays in its conversation, with the time it was asked.

- An answer says which version it read. One to an earlier version is refused, with the reason,
  on every road; its words are kept in the conversation as *answered what it asked before*,
  once, sent nowhere, and are no word to settle on.
- An app of 2.6 knows nothing of versions. From the second version on, a row's option ids
  carry it (`a@2`), so its press says which row it read; a plain id is the first version's.
  The agent always gets its own id. Words alone with no version are taken: the message the
  agent reads names the question as it is now.
- An answer already given keeps its own stage in the conversation, and if it arrives after,
  its arrival is its own. The person's words with an agent were about the question before: it
  is their turn again.
- The frozen act, the deadline and *seen* are the new question's: nothing agreed to for the
  old one runs for the new.
- An answered item written again within two weeks: with other **options, steps or pictures**
  it is asked anew, in the same item, its new version, and the earlier answer stays in the
  conversation with its stage. With other words or numbers only, the answer stands (§3.5), so
  that a title with a counter does not ask the person at every run, and it says what it
  answered: `item new`, `item show` and the courier's message carry *Answered on 28 Nov to:
  «…»*, for the agent to tell whether that was its question. One that was not asks with
  another `--identity`.
- Only lines written by this `lampd` (`edition`) ask anew: the Registro's old lines read as
  they always did. A problem asks nothing with options: its line is only the latest.
- Coming back within the week, an item keeps its conversation; the words of the last episode
  are not the trip of this one.

**Why.** A change counted as asked again (D198) while the page still showed the first
question: the person would have answered one question and the agent read another.

**Signal to revisit.** An adapter whose title has a counter, asking anew at every run.

## D201 · The Mac's Inbox: three views, and an item is a conversation

**Decided.** The Hub's Inbox is the mock the person approved on 29 November 2026: To do
(*Decide*, *Do*, *Nobody is on it*), Waiting (*Did not arrive*, *With an agent*, *Waiting for a
check*, *Later*, *No word back* folded) and Done. What it lists and what an item offers are in
Core (`InboxList`, `InboxItem`), for the phone too, and are tested without a screen: in every
state, each button drawn is a verb its machine takes on that item now.

- **The badge is all of To do**, on the column and on the Dock, and the red number on Waiting
  is only what did not arrive.
- **The six seconds are this Mac's.** What was pressed is written down when it is pressed, in
  `~/.lampboard/inbox-drafts`, `0600`. A crash sends nothing: words are back in their field, a
  choice is kept, and nothing leaves by itself. An answer whose question changed while it was
  held stops and gives its words back (D200); so does one its machine refuses.
- **Words are a message** (`say`); an answer where that is all the machine takes. They hold a
  frozen act at its deadline, as an answer does; so does a line in its conversation (`spoke`),
  and so does opening the item again. Asked anew, it stays held: the person has spoken on it.
- **What a gift says goes with it**: in the item's conversation, with the gift's own stage, and
  in what the agent reads. An agent cannot write it (`lampd item give` from a session).
- **A joined item is a sign** of the one it joined, and no row of its own, in *Done* either.
- **The same visit has a name** (`--with <item>="to Vercel"`), and an item up to three
  addresses (`--link`, repeated). An address is drawn as one; a pull request is a button.
  Shipped and not seen working is *Check*, not *Problem*.
- **An option that left can be changed before its machine has said so**: the link is in order.
- **Nobody to write to, or no link**: the words are kept here and said to be, with *Send it
  now* once there is somebody.
- **The conversation opened from an item** has the item over it. `spoke` is sent for a line
  typed with keys this window passed on to that terminal, while it is attached. A line with a
  paste, a drop, the phone's bytes or a proposed text in it is not told; nor is a Return with
  nothing typed, nor one into an attach that ended or an ssh still asking.
- **VoiceOver reads the list, then the item**, never line by line across the two.
- **A `lampd` that does not place its rows** is placed here from their sections, and what it
  does not take is said. The machine that keeps an item says what it takes; with several, each
  its own.
- **The language** is kept with its date, told to each machine once it has said its own, and
  taken from the machine that chose last: the phone's choice reaches this Mac and the others.

What the mock does not have and the Inbox had is in the page: the frozen act whole, the
proposed role, notes, *Split*, *Run it now*, *Clear all*; the live state, the timeline and the
account are in Details; the last check is the lead's tooltip, in red over the list when nothing
can check.

**Why.** An answer that never left, twenty-eight items of which none said what came of it, and
a page that could not be answered in words (D196, D197).

**Signal to revisit.** A draft found again that nobody wrote; a `spoke` for a line the person
did not press; somebody looking for a thing of the old page that is under Details.

## D202 · Auto is the permission mode of a session LampBoard starts

**Decided** (29 November 2026). A session LampBoard starts, resumes or forks begins
in Claude Code's Auto unless the person chose otherwise. It amends D169 and D185.
**Permissions in sessions LampBoard starts** has four choices:
- **Auto** passes `--permission-mode auto`. It is the default.
- **Ask** passes `--permission-mode manual`, Claude Code's word for the mode that
  asks. It used to pass nothing, and nothing is whatever that machine's settings say:
  bypass where they say bypass, Auto where they say nothing (Claude Code 2.1.283 and
  later). Allow rules still allow without asking, and the words on screen say so.
- **Bypass on Shift+Tab** and **Bypass: never ask** pass what they passed. The first
  starts in Claude Code's own mode, and no longer claims to start asking.

**What is stored is the person's.** Only Settings' picker writes `sessions.permissions`,
when a choice is made in it; nothing registers a default, migrates it or writes it at
launch. So a missing value is a choice never made and reads as Auto, and a stored `ask`
is a choice made and stays Ask. Someone who never opened that picker finds Auto there;
someone who chose finds their choice. A value nobody knows reads as Ask, never as a
wider mode.

**One start.** The forms (New session, Attach a project, Resume) choose among the same
four, beginning with Settings', in place of D185's box: there, bypass is still called
**Skip permissions**, and the choice is for that session only. A menu keeps **Skipping
permissions ▸**, and has **In Auto ▸** beside it where Settings start in another mode;
where they start in Auto, its own starts are that already. LampMaster's `start_session`
takes `auto`; LampMaster itself still starts in Ask, now said by name. A start whose
code names no mode starts in Auto (`NewSession.Start`), and a tmux start on another
machine always carries one: it used to leave it out when nothing was chosen there.

**The phone** starts, resumes and moves in the mode the Mac stored, Auto where it does
not know it. Bypass is never its default: it is picked there, where the Mac allows it.
Before, its resumes and moves passed nothing.

**Never a start broken.** A Claude Code that does not know a mode ends before it
starts. So what starts it first reads `--help` of the `claude` about to run, on that
machine and in the person's own shell, alias and PATH included, and passes the flag
only where `--permission-mode` lists the mode (`StartLine.swift`). Not listed, no
answer, or a shell the check is not written for (it is written for bash, zsh, ksh and
fish): it starts without, and one line in its terminal says that LampBoard could not
see that this Claude Code offers the mode. A background start has no terminal yet, and
the line is in LampBoard's log. The answer is not kept: asking costs 0.08 s on the
Linux node, in a shell that starts anyway, and an answer kept would need the same shell
to know which `claude` it is about, or be wrong after a downgrade and break the start.

**Auto refused later.** Anthropic's page on permission modes says that a session whose
account, model or settings do not allow Auto starts in Manual, and that after 3 blocks
in a row or 20 in all Auto pauses and asks. Both end in Claude Code's own dialog, and
the notification of that dialog is what turns the row amber, whatever its mode says:
the Hub, the node and the phone read that one status. A refused Auto reports `default`
in its hooks, so the panel's card may answer its asks again. A paused one still reports
`auto`, so the panel puts up no card (D139) and the answer is given in its terminal.

**Not part of it.** A task of the Registro runs with the permissions its plan gives it
(`acceptEdits` and a short list of tools, D191). Another agent (D192) has no mode of
LampBoard's. The commands offered to copy are the person's to run as they are.

**Why.** The person, 29 November 2026: Auto is the default unless they ask to skip.
They work in many sessions at once and do not want to sit by each one's prompts.

**Measured** by `StartModeSuite`: every line run for real in bash, and in zsh and fish
where the machine has them, with a `claude` that offers the mode, one older whose help
says "auto" elsewhere, one whose help fails; here, over there, ending when closed, in
the background; the pane's shell left after a failure. `claude --help` of 2.1.332 read
by the same check. `Scripts/test-lampd.sh` starts one in a real tmux pane over ssh.

**Not measured:** a real session refused Auto by its account, and one paused by its
blocks. What Claude Code does there is its documentation's word, and its 2.1.332 says
the same ("falling back to default"). A turn Auto's own check stopped for want of a
verdict ends as a turn does: whether its row should read otherwise needs one seen.

**Signal to revisit:** a start that shows the line on a Claude Code that has Auto (the
help changed its shape); a row green over a session that Auto stopped.

## D203 · The iPhone's Inbox: the same three views, and nothing sent twice

**Decided.** The iPhone and the iPad draw the Inbox of D201 as the phone of the same mock, from
the same Core (`InboxList`, `InboxItem`): one at a time on an iPhone, list and item side by side
in a wide window. What the phone adds is what a phone needs.

- **The way there is looked at when it is pressed**, and Face ID asked then if it has to be:
  the person is there, and what leaves six seconds later goes on a link known to be up. The
  machines are read again at once, so that a question that changed, or an answer given from
  another device, stops the held one and gives its words back.
- **A press is written down before anything else.** Killed in the six seconds, nothing was sent
  and the words are in their field. **Put away in the six seconds, the words go**, in the time
  iOS gives; if iOS takes it back first they are kept, and said to be. What is kept never leaves
  by itself.
- **What may have arrived is never sent again unseen.** An action is asked once. Written down as
  leaving before it leaves; if the link goes, or the phone dies, it is kept as *it may have
  arrived* and looked for in the conversation, by the messages that were not there when it left,
  never by a clock. Found, it is the machine's; not found by a read asked after, it is not sent,
  and one press sends it.
- **An answer the machine did not take is said.** A second answer to an answered item is
  accepted by `lampd` and changes nothing: the phone sees another answer in its place, says so
  and gives the words back. A refusal's reason reaches the phone (`2>&1`), where it read *the
  machine did not take it*.
- **Pictures** are chosen with the system's own pickers, dropped or pasted. A photo (HEIC, JPEG)
  is made again as a JPEG: an agent can read it, and its place and date stay on the phone. The
  caps are said before anything is sent. They go up by SFTP into a folder of their own and
  `lampd item attach`, which checks them.
- **A notification opens its item** (`PushContent.item`), and an agent's reply rings once, with
  its words; a source one version behind opens the Inbox.
- **A machine that does not answer keeps its rows**, said to be old; the composer says before
  anything is written that it will be kept.
- **`spoke`** is sent for single keys typed in the app's own terminal. Several letters at once (a
  paste, a completed word, dictation) cannot be told apart and are not told.

**Why.** A phone is put away in the middle of everything, and its link is the one that goes.

**Signal to revisit.** A message found twice in a conversation; a held answer lost to a phone
that was put away; somebody asking where an answer under a row of the list went (a long press).

## D310 · A project's page on the phone has no tab of its own

**Decided.** On the iPhone and the iPad a project's team, goal, caps, usage and recurring work
are read on a page opened from the project's name in Sessions. The tabs stay three. From there a
person reads, stops, pauses, runs, raises and answers; a team and its settings are made and changed
on the Mac (the owner's choice c4, 29 November 2026).

A name is drawn over a project's row in Sessions only where the project has a page; the row under
it is the same, and opens what it always opened. The row's menu has the way in too.

**The road.** A paired machine answers these pages over v1: `crew`, `spend` and `goal`, read by
either key, are its own desks' answers (`CrewDesk`, `SpendDesk`, the goals' store), the same the
Hub's pages ask on the Mac's link. What is done goes by the action key to `lampd ask`, one ask as
JSON, where the machine's `Caller` refuses an agent's shell. A way in is drawn only over a project
the machine says has a team. The demo's invented project is still asked for only by a test or a
picture (`-demo-project`).

**Without a road**, drawn off with why: the sign-in page, clearing an error, Pause all, a role's
proposal (answered in the Inbox), recurring work (not merged here yet).

**Signal to revisit.** A page nobody finds.

## D311 · One set of facts under the phone's pages

**Decided.** What the pages say is made from `Pocket`'s plain facts and from nothing else. The
machines' answers become those facts in one place, so the phone has no second wire for what the
Mac already asks, and a page can be checked on Linux without a machine.

**Signal to revisit.** A page that reads a wire by itself.

## D312 · The face is asked each time for what is the person's alone

**Decided.** Raising a cap, adding a role and setting the goal ask Face ID at every press (c7; the
goal is the person's, as its command says), also inside the five
minutes the action key is reused; refused, nothing leaves the phone. Nothing else on these pages
asks it beyond what the action key already does.

**Not measured.** The device's own asking: only the demo's is drawn. What lampd receives is the same either way.

**Signal to revisit.** A machine that must see the yes itself.

## D313 · Pausing a role at work is asked first; Stop is one press

**Decided.** A pause stops the run, so a role with a run is paused after a question (c5). Stop says
what it does and is not asked twice. The approved page of the phone draws no question: the choice,
made with it, is followed.

**Signal to revisit.** A run lost to a pause that was pressed for another.

## D314 · On the phone too, what is not known is not nought

**Decided.** A cap whose spending nobody counted has no bar and says so; a limit not read says «not
known»; runs without a count are listed as unknown, not free; a sum with no price for part of it is
«at least». A share is never rounded up to 100% before it is there. A time is shown as next only by
a machine that starts things by itself.

**Signal to revisit.** A nought on screen for something nobody measured.

## D206 · One question from one turn is one item, and the first answer is its answer

**Decided.** A question reaches the Registro by more than one road: the executor reads it
in a run's result, the net reads it again in that run's transcript, the agent may also have
written it with `lampd item new`. A later reading of it is not a second asking, and it
takes back no answer.

- **The same turn** is known by the provider's id of its message, which the run's stream
  and the conversation's file both carry: one write, whichever road comes first. Where the
  id says nothing, words read in the same conversation that were said before the answer are
  the words it answered. A fork's copy of the conversation is the same message. Said after it, one second or a day, they are a new question. A
  task that asks by a road that came second still waits on that item.
- **What was asked with `lampd item new`** is judged as it stood when the turn's last words
  were said, not when the net reads them: answered in between, it was asked all the same.
  The same words in a block are not a second question either.
- **Another conversation's** same words, while the first one's answer is on its way, are a
  question of their own: that answer still goes.
- **A second answer is refused**, and says the first: *already answered "Blue" from Mac:
  that answer stands*. The check and the write are one step (`ItemDesk`), so of two devices
  that press together one is told; the command, the Mac's link, the phone's `v1` and its
  action key all go through it. The phone reads only what a command prints, so there the
  reason is printed too. A push has no answer to give. The same answer from the same
  device is a retry and is taken as done. An answer the page says did not arrive is given
  again, as before (D196). An answer to a closed item, to a problem, or with an option the
  item no longer has, is refused too instead of being dropped. The refusal carries its
  code, who settled it and what was answered, and the words refused are kept in the item's
  conversation, sent nowhere (A-A11).
- **Another write under a used `--idempotency`** is refused with exit 1 and names the item
  that has the key. The same write (kind, title, step and options; its dates are not
  compared) is still the same item, with exit 0.
- **An open question asked again with other options** (same `--identity`) is the new one:
  the old is withdrawn and the same item opens again with them, put off or not. Its options
  have ids of their own (`a@2`), so that a press on a page read before is refused; the agent
  always reads its own id (`a`).

**Beside D200**, which counts the versions of what an item asks. Both hold:

- An open question with other options is D200's new version, in place: `lampd` writes no
  withdrawal for it any more, and the row says the option's number. It comes back if it was put
  off. What 2.6.2 left (the number in the item's own options) is read as it was left; the same
  question asked again asks nothing, and the next version is past that number, so that a press
  on the page 2.6.2 drew is never the next question's.
- Answered, then asked with other options, steps or pictures: asked anew (D200). With other
  words only, the answer stands. Either way a later reading of the words of before opens
  nothing and takes nothing back.
- An answer to what the item asked before is refused before it is written and while it is
  written, and when the last answer did not arrive too; its words are kept.
- **On its way** is D197's: another conversation's same words are a question of their own until
  the answer is settled by the agent that has it, not only until it arrives.
- An answer's retry carries the same pictures. Another picture is another answer.

**Why.** The loops bench of 29 November 2026, on 2.6.1: a director's question answered one
minute after it was asked was lost 6 times out of 6, the item opened again as ×2 and the
answer gone; the same answer at seven minutes always arrived. Two devices' answers both
exited 0. A write under a used key was dropped with exit 0. A question put off and asked
with other options stayed hidden.

**Measured** by `AnswerOnceSuite` and lampd's `OneAnswerSuite`, the second with the real
binary; `bite.sh` breaks each rule. The bench's own scenarios, real `lampd` under systemd
with a fake agent, before and after.

**Not part of it.** Two conversations of one project that ask the same words in a block
while neither is answered are still one item, owned by the first. A run that writes with
`lampd item new` and repeats the words in a block of the same turn files both.

**Signal to revisit.** A question seen twice from one turn; an answer refused on a page that
offered it.

## D207 · Work nobody will pick up is one signal per project

**Decided.** The assigned-work invariant's absences are one problem per project
(`<project>:absence`): failing while there is any, passing, and so closing, when there is
none. Its detail names the first three; the project's team page lists them as they are now.
A `blocked` item with no reason of its own is an absence only when nothing will look at it:

- with an Org chart director that `lampd` starts, and whose last run did not fail, it is in
  that director's digest and waits for it. A director that keeps silent is already one
  problem of its own, *Director not responding*;
- with the director's note it is answered, and no absence;
- with no director, or one whose last run failed or was cut short, it is one: nothing starts
  that director again by itself.

The one problem per item that 2.6.1 wrote gets a passing check, and closes. What the executor
says of a role's own run (D215) is a signal of its own and is nobody's work: it is not counted.

**Why.** On the same bench, 500 blocked items made 500 cards, 4,760 of the Registro's
6,260 lines were their checks, and an item its director had settled stayed broken.

**Signal to revisit.** A blocked item nobody looked at for a day with no signal; a signal
that stays with nothing under it.

## D208 · On a node, an ask of a session in Auto is nobody's to answer

**Decided** (29 November 2026). `lampd` keeps the mode each session's hooks last said,
as the Mac does (D139). A `/check` of a session in `auto`, `dontAsk` or
`bypassPermissions` gets the unsigned `ask` at once: its own decider decides. The Mac is
not asked, the row does not turn amber, nothing is written in the journal. A mode not
heard yet, and the modes that ask, are as before. A question the agent puts (`/question`)
is the person's in every mode.

**Why.** The Mac answered such an ask at once, and the node did not know it: it turned
the row amber with the command's text until the answer came back. On the phone's terminal
the question came up and went at every command. Measured on a session in Auto with
subagents: 779 ambers in 47 minutes, every one shorter than fifteen seconds, none of them
a person's; and each command waited the round trip before its classifier was asked.

**The limit** is D139's: a subagent whose definition gives it a mode of its own is judged
by the last mode its session reported. A wrong guess ends in the session's own dialog,
whose notification turns the row amber.

**Signal to revisit:** an ask a person should have seen in the panel, sent to its terminal
because the mode kept was old.

## D210 · The engine's rows are in SQLite, in `lampd` alone

**Decided.** Runs, wakes, roles, deliveries, requests, products, costs and routines are rows
of `engine.db`, a SQLite file in `lampd`'s state folder. SQLite 3.54.1 is vendored as its
amalgamation (`Vendor/SQLite`, public domain) and built as a C target. It is in `lampd`, not
in the Mac app, the phone or the Core. The Registro stays `registro.jsonl`, and its shape and
the `v1` payloads do not change.

WAL, every commit synced, foreign keys on, one writer at a time that takes its place before
it reads. A state moves by compare-and-set, and the writer that lost is written down.

**Why.** A run's end writes ten things that must be so together. Over files, each with its
lock, a killed process leaves some of them: an answer marked delivered by a wake whose run
was never read was one (29 November 2026).

**Discarded.** Files of lines with a lock and a transaction log of our own: it is a database
written again, and unproved. The system's library: the Static Linux SDK has no
`libsqlite3.a`, and a dynamic one is what `lampd` must not have. The Registro in the same
file: agents, adapters and an older `lampd` read and append its lines.

**Signal to revisit.** A `lampd` that must read its rows from two machines.

## D211 · A store that cannot be opened stops the engine, not the lights

**Decided.** A store that is damaged, not `lampd`'s, with a step this `lampd` does not know,
or with a step edited after it was applied, is not opened, not repaired and not written. No
task starts and no wake is let go; `status` and `doctor` say why. The service goes on: rows,
hooks, notifications and the Registro do not come from it.

The store is read whole when the service starts and before a migration. A migration is made
after a copy of the file, each step in one transaction.

**Why.** Refusing to start the service for the engine's sake would put out the lights of
every session on the machine, for a file they do not read.

**Signal to revisit.** A light whose colour comes from the store.

## D212 · The steps of the schema have a number per lane, not a line

**Decided.** Each lane of the parity work has ten numbers and a file of its own. A step is
applied when it is known and not applied, in the order of the numbers, whatever was applied
after it. It depends on the contract's tables and on its own lane's, and on no other lane's.

**Why.** Five writers adding to one line of versions either wait for each other or renumber
what one of them has already run.

**Signal to revisit.** A step that must change another lane's table: it is the contract's,
and has a number under ten.

## D213 · The files of before are written after every commit, until going back is given up

**Decided.** `tasks.jsonl` and `task-runs.jsonl` are read in once, and from then on written
after each commit in their own shape, through the outbox. An older `lampd` put back finds
them current; what it appends is read in when the newer is back. docs/11 says what survives
and what does not.

**Why.** An update of `lampd` is a file replaced on a running machine, and its undoing must
be the same.

**Discarded.** Reading them in and leaving them as they were: the older one would start
again a task already done.

**Signal to revisit.** A release after which nobody would put back one from before: the two
files are then left, by a decision of its own.

## D214 · A state is a table, and what is not in it is refused

**Decided.** Run, wake, piece of work, role, delivery, request, product, cost, routine and a
routine's run each have their states, their events and one table in the Core, and every pair
has one answer: it moves, it changes nothing, or it is refused. docs/11 carries the tables,
and a check reads them against the code, and the columns against the file.

Three differences from Paperclip, for one person on their own machines:

- a Stop of a run that was launched and not yet claimed is a Stop (`stopping`), since the
  unit may be alive; theirs cancels it from `queued` only;
- a piece of work has named events and not any status after any other, so that «who may say
  done» has a place to be refused;
- a cost event is replaced by another that names it, never changed.

**Why.** Five lanes write the same states. A pair nobody thought of must be refused and said,
not allowed by a missing `if`.

**Signal to revisit.** A refusal in `casLosses` or in a lane's log that a person had a reason
to ask for: the line is missing from its table.

## D220 · A control that does nothing is drawn not active, with its reason, or is taken out

**Decided.** No control, sentence, menu, `--help` line or document promises an effect that
does not exist. Of the team pages' twenty-four that did:

- **Not active, in its place** (`HubInactive`, `TeamStanding.Inactive`): a role's agent, when
  it wakes, how it runs, its permissions, its cap and its machine; the project's account,
  fallback and weekly budget; the manager's digest timer and fresh start. The kept value is
  drawn dimmed, takes no click, and the plain reason is beside it. Nothing is rewritten: what
  a team's files say and nobody edited stays in them, byte for byte (`TeamMerge`): keys
  LampBoard has no name for, comments, order. A team's scripts and pictures are never
  written; a *Change team…* had written them empty.
- **Taken out**: *Interview me*; the tick boxes of *How it works* that were not so (a wake on
  your words, one mailbox, progress only in the Registro are unticked or said as they are);
  the promises New project wrote into `CLAUDE.md` (parking at 80%, what a limit does).
- **This Mac** has no lampd and keeps no Registro: its sheets, its *How it works* and its Rules
  say that nothing follows what is written, and no rule there is ticked.
- **Made true**: *Goal* is a field of New project, written as `CLAUDE.md`'s `- Goal:` line,
  which the project's page reads; a timer in a role's file silences no absence; the viewer's
  links say *Open CLAUDE.md*, because it does not edit.
- **Said as it is**: *Run now* leaves the manager a wake, taken where lampd's `executor` is on
  and `teams` names the project; a chosen manager's conversation gets its items, and lampd's
  first wake still opens another; what agents decide alone is an instruction in `CLAUDE.md`;
  a template's unowned skills and its tasks are named as having no effect.

**Why.** On 29 November 2026 the person asked for parity with a product whose controls work,
and an inventory of ours found twenty-four that wrote keys nothing read. A control that
answers a click with nothing teaches that the others may do the same.

**Signal to revisit.** A setting here that gains a reader: its control comes back in the same
change, with a case from the gesture to the effect.

## D221 · A proposed role is written before its yes is said

**Decided.** *Add*, in the team column or in the Mac's Inbox, writes the role into the team's
folder first and answers the proposal after. A role that could not be written leaves its
proposal open, with the reason; one written whose yes did not go is not written twice. The
option itself says what it does (`RoleProposal.addDetail`): only the Mac writes one today, and
a yes from another device is refused with the proposal open (D223; until 2.6.1 it closed the
item and no role was written).

**Why.** The yes was said first, so a write that failed closed the proposal with no role, and
nobody was told.

**Signal to revisit.** The node writing the role on the yes: then every device's yes is the
same, and the Mac must stop writing it.

**Superseded by D234** (29 November 2026): the node writes it. The Mac's *Add* sends the answer
and nothing else.

## D222 · A key nothing reads cannot be set by an app, and every other has a reader and a case

**Decided.** A lock, a list, a drive and a scan.

- **The compiler.** A key of a team nothing reads is `internal(set)` in the Core, and no
  public initialiser takes one: a page, a helper, an alias, a key path or a file added
  tomorrow, on the Mac or the phone, does not compile. The Core carries what a file or a
  proposal says, from a short list of lines.
- **The list**, `Contracts/team-keys.json`: each key with what reads it, the case that goes
  red when it stops, and, where lampd alone reads it, the sentence said on a Mac that has
  none (`TeamStanding.ThisMac`).
- **The drive** (`TeamKeysSuite`, in lampd's suite): each key of the model is changed, written
  as the app writes it, applied by lampd and read by its engine with a fake launcher; a key
  that acts must be seen to (`seen`: where a question goes, whom a wake is for, what it runs,
  whom a gift reaches, where a leaving role's items go, who is told of silence), and a key
  that nothing reads must change nothing but its file. A key with no drive is red.
- **The scan**, the second line: *Every control of the team pages has a reader*, holds both, and reads every
  Swift file of the apps for a control that does nothing: an empty body, a constant binding,
  a state no line reads, a preference only its own pane reads. It runs nothing: it cannot
  see a closure that calls a function that does nothing, a state read only to draw itself,
  or a reader that is there and does nothing (the drive sees that one, for a team's keys).
  An effect neither the drive nor the cases look at is seen by nobody.

Every sentence of the team pages is said for who holds the team (`TeamStanding.Place`): a
machine's lampd, or nobody, as a folder of this Mac.

**Why.** The first gate read five files by name and knew five kinds of control; a verifier
planted seventeen and twelve lived. And what lampd does was promised, on the same pages, to a
team of a Mac that has none.

**Signal to revisit.** A key that gains a reader: its setter opens in the change that brings
the reader. A control that does nothing in a way none of the three sees.

## D223 · Changing a team writes only what changed, and never a file it did not read

**Decided** (29 November 2026). *Change team…*, *+ Add role*, *Add* on a proposal and the
settings of *How it works* write over the files a team came from (`TeamMerge`): a key edited
is the only line that changes. Keys LampBoard has no name for, comments, order, quotes and
line ends stay. A file whose bytes are the same is not written, so its date and mode stay;
one that changes keeps its mode. A team's scripts and pictures are not sent and not written,
and `lampd team apply` does not write one over with nothing either, whichever Mac sends it. A
skill's own `owner` is its own: only a project's owner and a task's assignee pass to the
manager when their role leaves.

**Why.** A team's reading keeps the text of `.md`, `.yaml` and `.yml` files and holds every
other file of the folder as an empty text, because nothing there reads it. The sheets wrote
back all they had read under `skills/` and `projects/`. From 2.5.0 to 2.6.1 each of those
writes left every script, picture and other file there at **zero bytes** and mode 644, on this
Mac and on a machine; rewrote `TEAM.md`, each `AGENTS.md` and the sidecar without the keys and
comments LampBoard does not know; and changed a skill's `owner` that was no role.

**Which teams may be hurt.** A folder with a `TEAM.md`, whose `skills/` or `projects/` hold a
file that is not `.md`, `.yaml` or `.yml`, and whose team was written with one of those gestures
by 2.5.0 to 2.6.1. A team only made from a template has no such file. Other files under `agents/`
and the rest of the project were never touched. To look, changing nothing:

```sh
find <project>/skills <project>/projects -type f -size 0 ! -name '*.md' ! -name '*.yaml' ! -name '*.yml'
git -C <project> log --oneline --stat -- TEAM.md .lampboard.yaml agents skills projects
```

An empty file listed there that should not be empty is one of them; git, where the folder has
one, has it as it was (`git show <commit>:<path>`). Without git, or a backup, its content is gone.

**A yes to a proposed role is the Mac's.** Only the Mac app writes a role into a team. A yes
from the phone, a v1 device or a terminal closed the proposal, and no role was written: it is
now refused, with its reason where the device reads it (the iPhone reads the command's
standard output alone), and the proposal stays open. *Not now* is taken from anywhere.
Until D234, with which the node writes the role and every device's yes is the same again.

**Signal to revisit:** a file of a team whose bytes or mode changed and nobody edited it; the
node writing the role itself, when every device's yes can be taken.
**Signal to revisit.** A refusal in `casLosses` or in a lane's log that a person had a reason
to ask for: the line is missing from its table.

## D215 · Why a run failed is read from what Claude Code says in fields, then in words, and otherwise not at all

**Decided.** A failed run has one class of a closed list, and the family it belongs to, kept
apart. The structured fields decide first (the assistant record's `error`, `api_error`,
`api_error_status` and `api_error_code`, the rejected window of `rate_limit_event`, the
result's own), the words second, and a failure neither names is `unclassified`: a class of
its own, one problem of its account with the evidence, taken back by the next run that passes.

- **A result that says success is a success**, whatever the process exits with or is killed
  by after it. Paperclip's rule empties the error and still wants exit 0.
- **The words are the provider's.** Not what a model said, where the result repeats it; nor
  what `error_during_execution` carries but Claude Code's own sentences: 2.1.332 puts in its
  `errors` a diagnostic and every error logged while it ran, tools' and MCP servers' included
  (read in the binary). Standard error and plain output are read only of a run that had done
  nothing, ended by itself and whose records say nothing. Paperclip reads them all. A real
  class missed this way is `unclassified` and surfaces; a tool's «401» signs nobody out.
- A window that only warns takes back no refusal of another. A result with no text is the
  assistant's words, as in Paperclip. A clock with no zone beside it is the machine's own.
- **A 429 alone is neither a throttle nor a limit**; the window's refusal, or the words, say.
- **The order** is not Paperclip's, which has login before all: the result's own stop (turns,
  dollars, shape, start-up) and the conversation's errors come first, because they are the
  result's and a login is read in words. The cause puts the provider's status before the family.
- A run its cap stopped says who asked on its row (`stopBy` is `budget`), in the write of its
  end; one a person asked to stop first keeps theirs, and one that ended by itself past its budget
  was stopped by nobody. A signal with no name is nobody's either.
- A success past its token budget is still «over budget»: the budget is the person's, and it is
  no exit.
- A limit that names its reset is waited for. One that does not is the person's, as Paperclip
  has it: one item an account (`executor:account:`), with a link, and nothing is tried again.
- **No failed task is silent.** One that holds nothing leaves one problem, of its role or of the
  task, with its class and its cause, taken back by the next run of it that passes.
- A signed-out account's item has the address to open, on the provider's own site over https
  and nowhere else, or the command. Paperclip takes any address the process printed.
- The category of 2.6 stays as it was for whoever reads it; `code`, `family`, `source` and
  `cause` (a closed token, never a message's words) are beside it. A value of a later version
  reads as `unclassified`, never as a line lost.

**Why.** Of 78 real errors of one machine both this and Paperclip named 18. All 78 have their
class now; the fields alone decide 77, the words alone 78.

**Signal to revisit.** An `unclassified` that a person can name at sight; a class that the live
capture of Claude Code's failures (not made: it costs tokens) shows printed another way.

## D216 · A run's process leads a group, and the run is over when nothing of it is left

**Decided.** A run is started at the head of its own process group, with a mark in its
environment; what it starts is found by either, so a tool's shell in a session of its own is
found too. It is stopped whole: the reason is written first, then SIGTERM, twenty seconds,
SIGKILL.

- Five seconds after the stream's last record, or after the process's own end, what is left is
  stopped, and the row names it. A turn that begins after a last record takes it back.
  Paperclip waits for a pipe a child holds, with no end; here a run whose process is gone is
  over, since nobody is left to say a result.
- Thirty minutes with no output and no work of its own (CPU, disk, processes) is inactivity,
  for every adapter. Paperclip has it for one, and a run that waits on something elsewhere (a
  long sleep, a check on another machine) is stopped by it: a task, or a team, that waits so says
  `inactivitySeconds`, 0 for never.
- A task, or a team's wake, may say how long it takes (`timeoutSeconds`); 0 is no end. The
  hour stays when nothing is said: Paperclip's is none, and here nobody watches a run.
- Its own process is reaped last, when nothing of it is left: until then its number, and its
  group's, are nobody else's to be signalled by mistake.
- SIGTERM to `lampd task exec` stops the run and writes its end, from before the run is claimed:
  by a signal handler, since a dispatch source is registered later and what came meanwhile is lost.
  A stop of the unit is asked of it alone, and what is left when it is gone goes at once
  (`KillMode=mixed`). A run's own process dead of SIGTERM, with nobody here having sent it, waits
  half a second to hear whether the same was asked of `exec`.
- Whoever runs a run holds a lock that the kernel lets go when it dies: a run that says «started»
  and whose lock is free is lost, at the next reap and before a resume, with one problem that
  says so. One with no lock (an older `lampd`) waits for its time, as before.
- A `lampd task run` left in the background by a run carries its mark, and is stopped with it.
- Output is read as it comes and not kept: four megabytes of each stream, a line of sixteen
  dropped whole. What a run has spent is written beside it as it goes, so that a run killed
  outright still counts.

**Signal to revisit.** A process that clears its environment and leaves its group; `exec` killed
outright where no unit holds it, which leaves its run alive (no parent-death signal); a run whose
work is done by a process elsewhere and looks idle.

## D217 · A dead session is replaced inside the run, once, and only when nothing was done

**Decided.** A run that was to go on from a session which does not exist, which the provider
refuses for ever, or which holds an image it cannot read, starts again by itself on a fresh one:
the same task, whole, told it remembers nothing, with the time that was left. Once; and not when
a model had answered, because then there is work to repeat. It is one run, and its row says
which session it replaced.

- It is not a retry: the first start did nothing, and no later run, wake or lane is spent.
  Nothing else starts again by itself.
- The session of a run that ended at its turn limit, or on a dead or poisoned session, is not
  resumed by the next; a fresh one starts, from its handoff where there is a transcript.
- The text added to the system prompt (`appendSystemPrompt`, 32 KB at most, refused and never
  cut) is given at every start, a resume too, and a session given another is left for a fresh
  one. Claude Code 2.1.332 records it at the first request and sends the record whatever a later
  start passes, until it compacts (read in the binary, not run). Paperclip does not pass it on a
  resume: after a compaction it would be gone.
- An id that is not Claude Code's (a UUID) never reaches `--resume`: a title would be searched for.

**Signal to revisit.** A fresh start that repeated work; a session dropped that was sound.

## D218 · What a run cost is said with who it is owed to

**Decided.** A run's row has a receipt for each model when every one of them says its price, the
model's name («mixed» for more than one), whether the count is the whole, and who is owed: the
person's own key, a cloud's meter, or the plan. Under a plan the dollars are the list price of
what the plan includes, and are said so. The key Claude Code says it signs with wins over what
is in the environment. A counter that is no number makes the count partial, never a zero.

**Signal to revisit.** A plan's dollars read by anybody as money spent.

## D219 · Credentials are out of a run's words before anything keeps, cuts or shows them

**Decided.** A run's text, its failure, the items of its words and of a turn's, and a handoff go
through `SecretRedaction.text` first, and are cut after. Out go the values the process was given
under a name that says secret, in every form they are written; what a name says is a secret; what
is one by its shape. A link signed for one operation stays usable.

- Not every value under a name nobody knows, as Paperclip has it for diagnostics sent away: here
  they are the folders and settings of the person's own machine, and what is kept stays on it.
- Home folders are not masked: they are the person's, and a path that is masked does not open.

**Signal to revisit.** A credential of a shape that is not on the list; a report nobody can read.

## D235 · What is asked and how it left is counted, without its words

**Decided.** `lampd item stats` counts, off the events: asked, said again, opened again,
answered, settled, rejected, withdrawn, given, left to expire, reversed, and answered against
the proposal — by kind and by agent, for a project, a role, a date on. `--rules` counts by the
kind of work an agent names on an item (`--rule routing.assign`).

- The audit holds kinds, actors, reasons and counts: never a title, a word, an id, a device.
  A conversation is its project's name.
- What a rule put away, or a term that passed, is **expired**: never counted as the person's no.
- A command line outside a conversation is the person's, as the item's own page says; an agent
  in its conversation writes its own name there, and what it puts away is **withdrawn**: no yes
  and no no of the person's.
- A reversal is an undo, or an answer other than the proposal. It is a number: nothing lowers
  an agent's autonomy by itself.
- It writes nothing, and nothing is sent anywhere.

**Why.** Autonomy is lost by kind of work (§8 of the plan), and there were no numbers to say
on which.

**Signal to revisit.** A kind of work named once, by every item: names instead of a list.

## D236 · The agents' manual is in the binary, and in every run the executor starts

**Decided.** `docs/09` is the manual; `lampd` carries it word for word (`Scripts/embed-skill.py`)
and writes it as a skill, one read-only folder a version, under `~/.local/share/lampboard/skill/`.

- A run of Claude Code gets the folder (`--add-dir`) and, after a **fresh** run's instructions,
  the twelve-line contract. A conversation taken up again is told nothing twice and keeps the
  version it started with. Another agent gets the folder in `LAMPBOARD_SKILL`.
- A headless run may call `lampd item new|probe|say|resolve|withdraw|note|show|list|prior|stats`
  and `lampd skill` without a permission: with no shell it could not ask, whatever it was told.
  None of the person's own verbs is there.
- `references/commands.md` is the argument table itself, without the person's verbs; every
  `lampd …` in the manual is tried against the real parser by a test.
- A manual that cannot be written is said on standard error, and the run goes on.
- A conversation somebody opened by hand is told nothing: a project that wants the line at its
  start installs `lampd skill hook` as its `SessionStart` hook. Nothing installs it by itself.

**Why.** No agent `lampd` started knew how to reach the person unless a project's own file said
so (29 November 2026), and the tools it was given could not have called it.

**Signal to revisit.** A fresh run that pays for the contract and never needs it, by the tokens.

## D237 · A request has a shape, and its answer is one write with the Registro's

**Decided.** The five kinds of docs/11 are read and checked in the Core, every problem told at
once. `lampd item new --request` writes the item as any other and, in one transaction of the
store, the request beside it; `item respond`, `item skip` and `item dismiss`, the person's
verbs, move it and post what the Registro has to say in the same write.

- **The Registro keeps its shape** (docs/10). Where no form is drawn the item carries the
  request in plain words, and its plain choices as options: a single choice, or a yes and a no
  that needs no reason. A press there answers the form. A **word** there closes the item, as a
  word does, and is `answered_in_words`: never read as a yes or a no.
- A request left — skipped, cancelled — is told to its agent as an answer is, by the same road,
  so that it arrives and is not asked again. Set aside (`dismiss`), it stays open and
  answerable: it leaves *To do* because the last word is the person's, and nothing is Done.
- A newer form or confirmation of the **same owner**, kind and subject takes the older's place
  (`parallel` keeps both). Another agent's, another kind's or another subject's is not touched.
- Only the person resolves a request: `lampd guard` refuses the three verbs, and so does
  `lampd` from inside a conversation. Who else may is A-I20's, and a decision of the owner's.
- **Closed with its task.** A request filed by a run carries that run. When the task it was for
  ends, what it still asked goes to the Expired place — not to Done, where only a word or a check
  sends — each with its line, and opens again. A question overtaken by a newer word of the
  person's on it (*said*, or written in its conversation; never a transcript that grew) is
  history: it holds nothing, comes back to To do only with its agent's `--back`, and may be
  answered after its task is done. A cancelled task closes history too. Nothing new is asked for
  a closed task.
- **What it is about.** A request may name a file, a commit, a page or a thing (`target`). `lampd`
  reads a file's and a commit's version when it is asked, never as the agent says, and again when
  it is answered: moved, the answer is refused with both versions, the request expires with the
  verdicts given, and its agent is told to ask anew (D277). One that cannot be looked at is neither the
  same nor another: nothing is decided. A page and a named thing are as their author says.
- A yes to a confirmation or a list waits for the run that asks to end; a no never does.
- A verdict that stands is not changed by a second one, and the second is refused with what
  stands: a person told «said already» takes it for written. So is whatever comes after the end
  and is not that very answer.
- A length is counted as Paperclip's is, in UTF-16 units.
- The phone and the Mac read a form beside its row (`facts.request`, versioned, docs/10) and
  answer it in the desk's own step, the one the terminal takes; what is slow in it — a form's
  patterns — is done before the step. An app that knows no forms reads what it always read.
- A pattern never runs in `lampd` or in an app: a child is killed at its second, four at most.
- One form, theirs has two it compares: a second one beside it is refused, so nothing can hide
  a question that is needed. An address that a device does not open is refused, where theirs
  takes paths and fragments of its own site.

**Why.** A question with one flat list of options made agents ask one thing a turn, and made
the person read a list of nine folders as prose.

**Signal to revisit.** Requests answered in words more often than in their shape: the form
does not ask what the person wants to say.

## D238 · What the work made is on its item, by the executor too

**Decided.** `lampd item product` is the agent's verb for the seven types of docs/11; the end of
a run started as a unit puts on its item the files it wrote in its folder and the pull requests
its text names, with the run they came from.

- A product is of an item. A run that carries out no item and wrote none leaves none: no item
  is made for it, so that nothing asks for the person's eyes that did not.
- The same provider and external id on an item is one product, brought up to date; another type
  under the same id is refused. What an update does not name is kept; what it says is nothing
  is emptied.
- An agent asks for a review and says how it ended; it does not approve its own work, and a
  state is moved by the table, never patched.
- A file is a path inside a folder on its machine: absolute, home and `..` are refused.
- A file is delivered from the run's own folder (`item deliver`): summed, kept to 2 MB, written in
  one transaction and read back; the same bytes on an item are the same product. What changed in
  a commit is counted by git on this machine.
- **One primary a type on an item**, as Paperclip's: step 60 of the store's schema moves the
  index there from the contract's one an item.

**Why.** «Ready to try» was the agent's word, and what a task made was in its text.

**Signal to revisit.** A run whose files nobody opens, by the dozen: an artifact an item is
then noise.

## D239 · A run reads and writes its own project's items, and nothing of the person's

**Decided.** The executor tells a run's process whose it is (`LAMPBOARD_RUN_PROJECT`, and the
role of its team). Inside one, `lampd` takes a command on an item of that project, or given to
that role; every other is refused with the reason, and so is `item list`, `stats` or `prior`
with no `--project`. The rest of `lampd` is refused whole, by a list of what a run may call and
not of what it may not: a verb added tomorrow is not a run's until somebody says it is. So a run
reads no other project's Inbox, Today or transcripts, and starts, resumes or carries out no
other run. Its own hooks (`guard`, `skill`) run inside it whoever it is.

- It signs with its own name, its own role and its own conversation. Nowhere does an agent sign
  as the person.
- A newer question takes the place of an older one only when whoever runs `item new` owns both:
  its conversation is read from what the nearest agent's program gave its child, its role from
  its run, never from `--session` or `--role`.
- The person at a terminal, the Mac and the phone carry no scope and keep what they have.
- A conversation somebody opened carries none either: what it may do is as before.
- Whose a run is, is read as D232 reads who runs a command: the unit in the cgroup, whose task
  the ledger knows, else what the executor told the run's program, in this process or in any
  above it, the outermost first. A command that cleans or changes its own variables is still under a program that was told. A
  unit whose task is not known owns nothing.
- It is a fence, as D232's: a program of the same account can write the same files, or ask
  systemd to start it elsewhere. What it stops is a run acting on another's items in passing.
- The person's verbs on a request are refused to an agent by the same reading (`Caller`).
- A conversation taken up again keeps its version of the manual only while the words on disk are
  that version's, all of them.

**Why.** The first run with the manual could list and settle every project's items (29 November
2026, a verifier's real run).

**Signal to revisit.** A director that has to act on another project's item by its work.

## D275 · A choice with effects: typed, signed, and shown before it is made

**Decided.** An agent may propose a decision (`item new --request`, kind `decision`): one to
eight options, each with up to ten effects `lampd` does itself when the person chooses it. Six,
and no other: say on an item, make a task for a role, set a piece of work's status, give an item
to a role, stop a tree of work, let a task go on without something it waits for. No shell: what a
command does stays the frozen act's.

- What each item it names was is written when it is proposed, and the whole is signed with a key
  of this machine's (0600 in a 0700 folder, made once, never made where a signature is verified):
  altered in the file, nothing of it is done.
- Its proposer may do each of them then, and no more than fifty of one agent are open. It stands a
  week unless it says, and thirty days at most.
- An option that stops work says that it destroys, and is chosen only where its form is drawn. On
  a plain page what each option does is in the words.
- What an effect says is signed with the proposer's name: the person let it be said.
- A bundle (`--bundle`) is up to fifty of them of one visit: all written, or none.

**Why.** The only thing an item could do was one frozen command; a tap that gives work to a role
or lets it go on had to be an agent reading an answer and doing it.

**Signal to revisit.** A decision whose effects are all «say»: a question was enough.

## D276 · Each effect is done once, with its rights read there, and says what came of it

**Decided.** The choice is written first; then each effect is one transaction of the store, with
the rows it changes, its Registro lines and what came of it. In it are read the rights of the
proposer (its project and role, the role's state, STOP) and the items as they are: strict, and one
moved, it is skipped. One that fails stops no other. The answer reaches the agent at the end, with
«1 of 2 done» and why.

- Killed between any two, the round (after a minute) or the person's own retry does the rest, and
  nothing twice: two hundred kills at every point are a case.
- An item an earlier strict effect of the same choice changed is not held to have moved.
- A run at work is not stopped here: it is named. Its Stop is the executor's (D240).
- A task let go on is made ready and not started.
- Set aside by the person it is a no, and counts as one; its agent is told.

**Why.** An effect done twice is worse than one not done, and a person told «done» reads no logs.

**Signal to revisit.** Stopping a tree that mostly says «still running».

## D277 · A choice nobody made expires, with why, and is not Done

**Decided.** Its time came (`lapsed`), or every item its strict effects name is done since, or one
is cancelled, withdrawn or gone (`stale_target`): it goes to the Expired place, nothing is done, and
the question opens again in words. Lenient effects stand. Its agent is told only when it asked to
be (`tellsOrigin`). Looked at by the round, in pages of a hundred.

- What an asked thing became is shown beside the row before the tap (`changed`, and `changed` in
  `bound`), and closes nothing. A request whose thing moved expires when the person answers it,
  and only then is its agent told, once: with no answer refused, the question is the person's.

**Why.** An agent told of every edit of its own file is noise; one never told waits for ever.

**Signal to revisit.** Rows that say «changed» for days.

## D278 · Sent back for changes is neither a yes nor a no

**Decided.** A confirmation or a list may be answered `revise`, with what to change. It stays the
person's question: its agent has the note as a word of theirs, makes the changes and sends the same
question again (`item resubmit`), in a new version, bound to what it is about then. It is asked once
at a time; a yes or a no may still come. A note's written-out line breaks are breaks.

**Why.** A no with a reason closed the question, and the next one had another id and no history.

**Signal to revisit.** A question sent back more than twice.

## D350 · Put away is not an answer, and it ends when the thing changes

**Decided.** `archive` takes an open item out of every list and of the badge; it stays open, its
agent is not told, and it is found in Done, under Archived (c1: no fourth view). It comes back by
itself when what matters of it changes: its question, options, steps, pictures, deadline, act,
whether its problem is there, or its agent writes to the person. Never for being said again, seen,
given, or written on by the person. Put off (`snooze`) ends the same way, and a day that has passed
is refused.

- What matters is worked out from the events when they are read (`fingerprint`) and stored nowhere.
- Words of the person's that did not arrive are never away with it: they stay in Waiting.
- No Inbox carries it, so an older app does not show it in To do; it is asked by the page.
- Only a device of the person's puts away: a conversation is refused, whatever device it names.
- On a screen it goes at once and leaves after five seconds, with Undo in its place; one refused,
  or with no link, is back alone and says why (A-U15).

**Why.** Clearing was closing: a thing not for today had to be answered, or stayed in front.

**Signal to revisit.** Items that come back for a change nobody cares about.

## D351 · Ninety days with nothing new: put away by itself, and its agent told

**Decided.** The round archives an open item ninety days after the last thing that mattered to it,
a hundred at once, and tells its agent that it is not answered. Said on its page from thirty days,
with «Keep it here». Never a problem, a blocked or proposed thing, one with a deadline, put off,
with an agent, or kept.

**Why.** What nobody answers in a season hides what was asked today; closing it would be a «no»
nobody said.

**Signal to revisit.** One brought back by hand more than rarely.

## D352 · Withdrawn by the person, and one menu to close

**Decided.** `withdraw` closes a question for everyone, as no yes and no no (`CloseReason.withdrawn`):
its agent is told, with why, in the same write; opened again, it is told that too. Not where an
answer is owed (a role, a step only the person can take): the menu says what to do instead. The
Mac's page has one menu, «Close…», with archive, not now, give, what «More» held, and withdraw;
«Not now…» and «More» are there and not twice. An older `lampd`, and the phone, keep the buttons.

- A gift says who had the item when it was read (`holder`): the first stands and the second is told.
- `decide_by` says by when, by the person or by an agent; the person's stands, both are kept.
- `unread` is a mark of its own: the first time it was seen stands, for a deadline counts from it.

**Why.** Close, put away, take back and put off were four places and three words.

**Signal to revisit.** A menu longer than what is asked.

## D353 · The badge counts what is asked now

**Decided.** Out of the badge, of every count and of the lead, and still there: what has nothing new
(a month unchanged, a week with nobody on it, most of its own time gone), folded at the foot of To do
with why on each row; and an account that waits for its limit, in Waiting, «Goes on by itself».
«Withdraw all of these» lists first, leaves what needs an answer, and says who closed one first.

**Why.** A number that counts what cannot be done today is not read.

**Signal to revisit.** A question found late in the fold.

## D354 · The list: groups, filters and order are the person's, and it does not move under the hand

**Decided.** To do is grouped by what it asks (first «Decide now», what has a deadline) or by six
other things, ordered by deadline, urgency and age, filtered by project, source, agent, urgency and
words: each filter a chip, all remembered on this Mac, and none of them in the badge. Mine,
Unassigned and Company are one list with the group «Nobody is on it» (c3). Fifty rows are drawn, then
fifty more. The order is held while the person works on it (`OrderPin`). Letters: `a` `y` `e` archive,
`u` unread, the arrows move and fold; `d` is done as it was.

- What an agent or a rule settled without the person is told once over the list, for a week, and
  put away by a press; what the person did themselves, on any device, is not.
- A source is worked out from what an item is (`AttentionSource`), so old items have one.
- Somebody's work that is stopped is in Waiting, asked by the page, and not counted.
- Done › Runs is a page of Done (`view` `runs`), the runs that went wrong as rows. An item that
  deferred tasks wait on says «holds N tasks» and comes first after the deadlines.
- lampd's card of what holds blocked work (`attention:blocker:<work>`) is drawn on its work's own
  row when there is one, with its count, and is the row when there is none. What comes with a lead
  (`facts.obligation`) is not a row of its own while its lead is in the list: counted once.
  The screens say it in the mock's words (`InboxList.comesLines`): work a failed run blocks
  «waits for it», «Blocker, goes on when it passes»; lampd's own words stay as they are. A failed
  run or a role error shows «What the machine said» open under its buttons, secrets hidden.
- The agents that may put away and the proposal to put away several wait for their engines
  (integration notes): nothing of them is drawn.

**Why.** Sixty items in one order are one long row to read.

**Signal to revisit.** A filter left on and forgotten.
With nothing held for it and nothing run since, a card goes at its reset: what it said is no longer
true. While a limit met after a run that went well holds, it stays.
The key is claimed in engine.db (step 85, `quotaCards`): what is open is read and the new one
written in one transaction, so two that meet the limit at the same moment write one card. A card
that closes frees its key.

## D395 · What a role's runs may do is the person's word, kept by `lampd` and read from nowhere else

**Decided.** A grant (`lampd grant`) says of a role its permissions, the folders it may work in
besides its own, which of its account's MCP servers it has, and whether it can write only in its
folders. It is a row of `lampd`'s own store. No file of a project says any of it (D226), an agent
that asks is refused, and one that cannot be read is none.

- With no grant a run is what it always was: edits accepted, five tools, nothing skipped.
  Paperclip bypasses by default; here bypassing is given, to a role, by the person. Given, it is
  asked of Claude Code as it is and never made a list of tools on the way.
- A folder that is the home, above it, or holds what decides what an agent may do (`~/.claude`,
  `~/.ssh`, `lampd`'s own) cannot be given.
- **Its skills and its instructions make a bundle** named by its content. The skills are copied,
  so that a folder changed later changes nothing that runs; a link out of a skill is not copied.
  Another bundle than the conversation's starts a fresh one. A skill that is not there is said and
  fails nothing.
- **Its MCP servers** are written, for its one run, in a file only its account reads, strict: the
  named ones and no other. Nothing said is all its account has, as ever.
- **Confined**, it starts in bubblewrap with a root made for it: the system to read, its folders to
  write, its account. Where there is no bubblewrap it is not started, and says why. The network is
  left as it is, and `lampd`'s own state is not there: what it raises is in its last words.
- The grace of a stop holds inside: no namespace of processes and no session of its own, unlike
  Paperclip's, whose death is at once.

**Why.** A role that may do nothing but edit does not work; one that may do all because a file in
its own folder says so is nobody's decision.

**Signal to revisit.** A program of the same account that writes the store: this is a fence.

## D396 · The person may speak to a run while it goes, when its task says so

**Decided, in part.** Which engine (E33: the CLI, or Paperclip's ACP lane) is the owner's to say, and he
has not said it: staying on the CLI is proposed, not ratified. What is built here is on the CLI because it
is the engine there is, and steering stays off. Paperclip's ACP cases wait for that word, none refused.
A task that says `steer` has its instructions
as the first message of `--input-format stream-json`, and its input stays open. `lampd task say`
puts a message by; the run's `exec` writes it, and it is delivered when Claude Code says it again
with its id (`--replay-user-messages`), by nothing else. `--now` interrupts the turn it is in, and
leaves what is queued in line. When a turn is over with nothing written after it, the input is
closed and the run ends.

- A message is the run's or is told at once that the run is over: whoever says and whoever runs
  take one lock. What nobody took is on the row and kept for the role's next run.
- The person's alone, and off unless the task says it: how 2.1.332 takes it was read in the binary,
  and was not run.
- The run's row says what it was waiting for when it was stopped.

**Signal to revisit.** A live run: the echo, the interrupt and the end of input, seen.

## D397 · A check to come is a row, and nobody looks at it until the brakes are in

**Decided.** An item may have one monitor: when to look again, how many times, until when, and what
is done at its end. A sweep takes up what is due, one sweep alone, for five minutes, and asks its
caller; put off, it waits from thirty seconds to an hour; held, it is parked until the hold changes.
Set again while it was looked at, the new one stays.

- **Nothing calls the sweep**, and a case says so: a check wakes an agent, and that ships with its
  brakes.
- A watchdog is a role that only checks. Its mandate comes first; whatever is asked beside it is
  fenced after it and takes nothing away. A stop is looked at once: the same leaves, states, waits
  and runs are the same stop.

**Signal to revisit.** A monitor somebody needed and that did not fire.

**Set by a verb.** `lampd item monitor --item … (--at | --in) [--note] [--service] [--max] | --clear` keeps a monitor: a role's run on its own role's items (whose it is read from its unit's task in lampd's store, never from what it says), the person on any; who set it is lampd's word, not the asker's. Nothing sweeps them yet: the brakes come first. A monitor the person set is the person's: a role neither replaces nor clears it. `--in` is whole seconds, a minute at least; `--max` a whole number; a time that is no time is refused.

## D250 · A run's log is a file that says by itself how it stands

**Decided.** Each attempt of a run has a file, `task-logs/<execution>-<n>.ndjson`, a second
attempt another. A record is one whole line of the process, numbered from 1, and its newline is
the proof that all of it was written: what has none is never served. The writer holds the file
while it writes it and ends it with a record that says so; so a reader knows, from the file
alone, whether it is live, complete, or ended without a last word. `runLogs` is an index; a log
is read with no store.

- A record is at most 8 MiB. Of a longer line its beginning is kept, the rest is counted, and
  four KiB at the cut are left out, because they may be half a credential. Paperclip keeps 64
  KiB of a chunk, its two ends.
- Lines are cleaned whole, before they are written. A line the process has not ended is put in
  the log after a moment of quiet, up to its last whole word, and again when it is whole.
- A page is whole records; each says where to go on from, and is at most 4 MiB of the file, 256
  KiB of text and so many entries: a search through a long log is many small answers.
- Thirty days after its last word a log is removed. A log that is held is never removed.

**Why.** The unit, `lampd` and the machine may each stop at any byte. A state kept anywhere but
in the file would be about another moment of it.

**Signal to revisit.** Logs that fill a disk before thirty days: there is no cap on their size.

## D251 · A log that cannot be written delays the run for a minute, and then counts what it loses

**Decided.** When the file does not take a record the process is held up, as its pipe fills; after
a minute the run goes on and the lines are counted. As soon as a record fits, it says how many
lines are missing there and why; the numbers have no hole. The end of a run waits three seconds
for a write under way and then leaves it: the size and the hash are not known, and nothing is
written after. What is written is synced within a second.

**Why.** A run is the person's work and its log is about it. To wait for ever is to lose the work
for the log; not to wait is to lose the log of every run on a disk that hiccups.

**Discarded.** A sync at every record: 200 MB of small lines would take the disk for minutes, and
what it protects from is a power cut, where a second is what is lost.

**Signal to revisit.** A run whose missing minute was the one that mattered.

## D252 · Quiet is counted from what the run wrote, by the machine that runs it

**Decided.** A run is quiet from its last byte, a whole line or not, else from its start. Its age
is counted by the machine's own clock when it answers, and travels as seconds; no reader
subtracts anything from a clock of its own. Five minutes is suspicious, fifteen critical
(Paperclip: one hour and four). What the person says is an event of that run, with who said it:
wait until a moment, or not a problem; it dies with the run. Of several waits the last counts,
also when an earlier one was longer. An agent does not say it, about itself or another.

**Why.** Paperclip's thresholds are for a company's agents; here one person waits. The last wait
is what they mean now.

**Signal to revisit.** A quiet run nobody noticed, or one that was raised while it worked.

## D253 · A silent run is folded only when its process is proved its own, and nothing folds yet

**Decided.** A run that closed its work and went silent ends well, with both its moves in one
transaction. Its process is signalled only if its number, its start, its boot and its namespace
are the run's; another boot is proof that it is gone, another namespace is proof of nothing. It is
not wired: who closed an item is known only with the item's checkout (E-Q15), and the unit's own
end still writes its row over (E-Q1). The identity is recorded for whoever sweeps the runs (lane 2):
an agent's process that is alive is a veto, and one that is dead is no proof that its run is over,
because the unit may be writing its end.

**Why.** A kill by number alone is a kill of whoever has it now.

**Signal to revisit.** E-Q1 and E-Q15 in: the round calls `RunFold.scan`.

## D254 · The runs travel over v1 as three more requests, and old apps see nothing

**Decided.** `run.live` and `run.log` with either key, `run.quiet` with the action key; the Mac
runs `lampd task live`, `log` and `quiet` and reads the same JSON. No message that existed
changed. A source that predates them answers `unknownOp`; an app that predates them never asks,
and passes over a reply it does not know. A state, a kind or a level that a newer `lampd` adds
reads as one that says nothing.

**Signal to revisit.** A reader that polls more than it should: there is no push of a log.

## D240 · A cause is a wake, and a digest is only what it reads

**Decided.** Each thing of class in the Registro — a blocked item, a problem broken or back,
an answer, a gift — is one wake with a key of its own, written before anything runs. What a
run reads is made when it starts, from the Registro as it is then, and every wake whose cause
is in it is that run's. The fingerprint of the digest decides nothing any more.

**Why.** «The same digest as the last run» was asked of the digest a run had *left*, so what
came while a director worked, and what came under STOP, was dropped as already read (bench of
29 November 2026: I1, W2, X2, none of three).

**Discarded.** Keeping the fingerprint and taking it at the start: it still folds two causes
that read the same.

**Signal to revisit.** A cause whose key changes while nothing happened: a wake too many.

## D241 · Delivered by a run that ended well, and nothing else

**Decided.** A wake, and the answer or the gift it carries, is delivered when the run that read
it ended well. A run that read it and did not gives it back. Given back, it asks for no run of
its own while retries are off: it goes with the next cause, or when the person says so.

**Why.** Marked at the launch, an answer whose run met a 529 was gone and shown as delivered
(Q4).

**Signal to revisit.** A person's answer that waits a day for another cause: then retries are
what is missing.

## D242 · Nothing is tried again by itself; a start that never was is not a retry

**Decided.** Whether, when and in which lane a run is tried again is `RetryPlan`; that it is
acted on is `RetrySwitch`: a word in lampd's own store that no verb, no socket and no
configuration writes, and every brake built (`RetrySwitch.built`, a list in the code). A case
is red if either alone turns it on. With the switch off the plan is noted in the run's events
and nothing is scheduled.

A run in which nothing was spawned — the process killed between the row and `systemd-run`, a
unit gone before its exec claimed it, STOP pressed in between — has not been tried: its wakes
go again by themselves, at most six times in an hour.

**Why.** A 529 that retries is the first thing lampd would do that spends money with nobody
asking; its brakes (E-T9, E-R19, E-Q3, E-B1, Stop) come in the same release. A start that
provably never happened is the one the person, or a rule of theirs, asked for.

**Signal to revisit.** The release that ships the brakes: the list is filled there, with the
gesture that writes the word.

## D243 · The end of a run is read from its unit, and a Stop is done when the unit is gone

**Decided.** A live row is compared with systemd: a unit it does not have, or another boot of
the machine, is proof; no answer is none. With proof the run is ended — from the result it
kept, when it kept one. Without proof, past any end, it is `unknown` and the person's. A Stop
is written first, with who and why; a second one is the first; it is called done when the unit
is gone and the end is written, and «not proven yet» otherwise. `SIGTERM` is noted by the
unit's own process, which writes its end: cancelled when a Stop was written, interrupted when
none was.

**Why.** A machine that died in the middle of a run left it «started» for seventy minutes and
then unknown (S1b); nobody could stop a run at all (X1).

**Signal to revisit.** A host without systemd.

## D244 · What something else runs is a run too, and an older lampd does not see it

**Decided.** For a role that lampd does not run itself, `lampd team wake` hands over a run whose
unit is `external`; `lampd team done` ends it. It is not looked for in systemd, and its line is
not written to the older files.

**Why.** Told of it, an older `lampd` put back would find a run with no unit, call it lost, and
refuse to wake that director again.

**Signal to revisit.** The day every role is lampd's own.

## D245 · The prompt is made at the claim, and the task keeps its own words

**Decided.** An execution's `spec` holds what it was asked. The digest, the answers, the handoff
note and the session are put together by the unit's exec, when it claims the run, and kept
nowhere. A conversation that is gone is handed over once, at the start that finds it gone.

**Why.** A task resumed hours later read the digest of hours before, and one resumed three
times carried three prompts, each inside the next.

**Signal to revisit.** A person who needs the prompt of a run that is over: it belongs in its log.

**A fresh session, 30 Nov (E-E12, lane work's yes).** A director's wake with no session to resume is told, after who it is, that it is a new conversation, and given what is left of the one before quoted as data (whole, or a pointer when longer than a preamble may be); a resumed one gets neither, and a role that is not the director still has no NOTE lines.

## D246 · An answer's trip is a row, made from the answer that is already there

**Decided.** Each of the person's words on its way — an answer, an undo, a message, a gift — is
a row: claimed for thirty seconds, fenced by its generation, five errors at most, none spent
by a conversation that is not running. The row is derived from the Registro's event, which is
the durable cause, and not written with it. The Registro still says «delivered» when a box has
taken the message whole, as the pages show it; the row says it when the conversation's own
transcript has our words, or when a run that read them ended well. A conversation that ended
before taking them gives them back, and so does one at rest for a minute that has nothing of a
claim whose process died. Written and not proven, they are never written again while that
conversation's process lives.

One answer has one road: a run that reads it claims the row, and the courier writes nothing;
the courier claims it, and the wake that waited to carry it is let go.

**Why.** A claim left by a killed process stranded the answer for good; one marked at the
launch was lost with the run. And one answer said twice to an agent at work is an order given
twice.

**Discarded.** The row written in the answer's own transaction: every place that answers would
have to open the store, and a store that cannot be opened would hold the answer back (D211).

**Signal to revisit.** A Claude Code that answers a box: that is a better proof.

## D247 · A line of before never takes a run out of its end

**Decided.** An imported line, or any write of a whole row, that says another state for a run
that has ended changes nothing and is kept in `casLosses`; so is one that calls unknown a task
whose runs have all ended.

**Why.** With its file's disk full, a run ended well only in the store; an older `lampd` put
back reaped it, and its «lost» was read over the end.

**Signal to revisit.** None known.

## D248 · What the executor says of a role's own run wakes nobody of that role

**Decided.** A problem, or a held task, that the executor writes of a role's own run is read by
that role with the rest, and is no cause of a run. Of another role's run it is, as it was. The
person's answer to it always is.

**Why.** A director whose run failed would be woken by «its run failed», for ever, with the
retries off (found when lane 1's items met lane 2's wakes). The same for a run past its cap.

**And who asks is who asks (D232).** A wake is the person's when `Caller` reads a person, and a
role's when it reads an agent, whatever `--trigger` calls it: an agent's asks for nothing new
(`role_asked`), is slowed by the throttle, skipped with nothing to read, and is its own role's
alone, as its unit says. What the person stopped is lifted by the person's word and by nothing
else: no other cause takes it up, no resume by an agent or by a raise, no `team-wakes.json`. An
agent neither ends a run nobody can prove nor starts a retry before its time; and the verbs
through which somebody speaks as the person (`mac-link`, `v1-stdio` with the action key, a
device's key, `resume`, `away`) are refused to it.

**Why.** With `CLAUDECODE` set, `team wake --trigger message` lifted the Stop of the person who
had just stopped it, and one director ran twenty times in seventy-three seconds.

**Signal to revisit.** A failure that the role could have repaired, and nobody told it.

## D249 · One run, whoever holds it: whose Stop it is says what its wakes wait for

**Decided.** A role's pause, its end and a cap stop a run as a Stop, written first, with `stopBy`
`role` or `budget`; the person's comes before both. What the run had read is given back and waits
for whose Stop it was: the role, the cap, the person. A wake admitted again after a raise is the
work that goes on, and the cap's own claim on that run is given up, so one raise starts one run.

A start admitted behind another run of its role, or with only others' holds in the way of a cap,
is `queued`, not refused: it goes by itself. A person's queued run goes whether or not its
project's teams are on. The role's files are its system prompt, whole or not at all; the goal is
in what a wake reads, so that a figure of it that moves begins no new session.

**Why.** Told by SIGTERM alone, a pause looked like a machine going down and left the task
unknown; and a raise started the stopped run and the wake it had given back, two runs for one
cause.

**Discarded.** A cap over a role refused at the start because its role is paused by it: what was
asked would be lost for the raise.

**Signal to revisit.** A role that should run two things at once.

## D230 · A role has a life and several holds; STOP is a hold that is read, never kept

**Decided.** A role is asked for, prepared, tried, ready, paused and back, ended
(`RoleLifecycle`, Paperclip's table). It can be held for several reasons at once: each is
lifted by whoever put it, and the role goes on only when none is left.

- **A result that says success is a success**, whatever the process exits with or is killed
  by after it. Paperclip's rule empties the error and still wants exit 0.
- **The words are the provider's.** Not what a model said, where the result repeats it; nor
  what `error_during_execution` carries after work, where what it ended on is on its last record;
  before any, Claude Code's own sentences alone and whole, since a tool's may begin the same
  («Credit balance is too low (OpenAI)»): 2.1.332 puts in its `errors` a diagnostic and every
  error logged while it ran, tools' and MCP servers' included (read in the binary). Standard error and plain output are read only of a run that had done
  nothing, ended by itself and whose records say nothing. Paperclip reads them all. A real
  class missed this way is `unclassified` and surfaces; a tool's «401» signs nobody out.
- A window that only warns takes back no refusal of another. A result with no text is the
  assistant's words, as in Paperclip. A clock with no zone beside it is the machine's own.
- **A 429 alone is neither a throttle nor a limit**; the window's refusal, or the words, say.
- **The order** is not Paperclip's, which has login before all: the result's own stop (turns,
  dollars, shape, start-up) and the conversation's errors come first, because they are the
  result's and a login is read in words. The cause puts the provider's status before the family.
- A run its cap stopped says who asked on its row (`stopBy` is `budget`), in the write of its
  end; one a person asked to stop first keeps theirs, and one that ended by itself past its budget
  was stopped by nobody. A signal with no name is nobody's either.
- A success past its token budget is still «over budget»: the budget is the person's, and it is
  no exit.
- A limit that names its reset is waited for. One that does not is the person's, as Paperclip
  has it: one item an account (`executor:account:`), with a link, and nothing is tried again.
- **A setup that is wrong holds its task** with one item of its role and its remedy (a model the
  account has not, an account's folder that is not there, a program missing, a version too old, a
  tool the provider does not take): the next try would fail the same way. A run that passes takes
  it back. An account's folder that is not there is not made by starting Claude Code in it.
- **What a run moved is read from what it left**: items, files, tools that do something. A run
  that only planned says so (`plan_only`); nothing is started by it. Paperclip counts every event
  of a run as an action; here a tool that only reads, or was refused, is none.
- **No failed task is silent.** One that holds nothing leaves one problem, of its role or of the
  task, with its class and its cause, taken back by the next run of it that passes.
- A signed-out account's item has the address to open, on the provider's own site over https
  and nowhere else, or the command. Paperclip takes any address the process printed.
- The category of 2.6 stays as it was for whoever reads it; `code`, `family`, `source` and
  `cause` (a closed token, never a message's words) are beside it. A value of a later version
  reads as `unclassified`, never as a line lost.

**Why.** A stored copy of STOP can be late, and a late STOP is the defect STOP exists to
prevent.

**Signal to revisit.** A role that starts under STOP, or stays still after it with no hold
shown.

## D231 · A role's environment is tested by what its run would be, and copies nothing

**Decided.** `lampd role test` looks at the role's folder, its agent's program, its version
and the names of the sign-in variables, then asks the agent to say hello.

- The hello is the run's own: its environment (systemd's for the user, and over it what the
  executor sets, taken from the running service and not from the shell that asks), its
  folder, its account, and for Claude Code its command line, made by the run's code. What is
  said of the sign-in is what that agent was given. What could not be had as a run has it is
  said, and the test is then no pass. Its first form told of a key and of Bedrock the agent
  never received (29 November 2026).
- The program is found as the run finds it; the role's settings choose neither it nor its
  loader, shell start-up or proxy. A relative folder of the PATH is skipped.
- A check and a log hold fixed words, an exit code and an error's type: never what the agent
  printed, which can be a key. Paperclip copies the first line of Codex's and opencode's
  output into their checks; here it does not.
- **No credential file is opened**: Codex's `auth.json` is looked for by its size, and no key
  is written to a file for a test. An agent whose configuration holds its keys beside its
  model is not read for it.
- Antigravity's hello is skipped and said so: how it answers without a terminal is not known.
- A person's own command is looked for and not started: started with no task, it would do its
  work.
- The hello spends, so STOP holds it and `--no-hello` leaves it out.

**Why.** A role found broken at its first wake costs a wake and an item; a test that leaks a
key costs the account.

**Signal to revisit.** A test that passes for a role whose first run cannot sign in.

## D232 · Who asks of a role is the person, and that is read, not declared

- It is not a retry: the first start did nothing, and no later run, wake or lane is spent.
  Nothing else starts again by itself.
- The session of a run that ended at its turn limit, or on a dead or poisoned session, is not
  resumed by the next; a fresh one starts, from its handoff where there is a transcript.
- The text added to the system prompt (`appendSystemPrompt`, 32 KB at most, refused and never
  cut) is given at every start, a resume too, and a session given another is left for a fresh
  one. Claude Code 2.1.332 records it at the first request and sends the record whatever a later
  start passes, until it compacts (read in the binary, not run). Paperclip does not pass it on a
  resume: after a compaction it would be gone.
- The conversation the provider refuses for ever is moved out of the account's projects into
  `lampd`'s trash, and kept. Paperclip deletes it. A link is left alone.
- An id that is not Claude Code's (a UUID) never reaches `--resume`: a title would be searched for.

- Nothing is granted: Paperclip lets an agent with a grant resume another; here none.
- It is a fence, not a wall: a program of the same account can write the same files, or ask
  systemd to start it elsewhere. What it stops is an agent lifting its own hold in passing.

**Why.** An option that says «I am the person» is one an agent can write.

**Signal to revisit.** A hold lifted, or a role approved, that the person did not ask.

## D233 · A run is over when systemd says its unit has no process

**Decided.** Pausing and ending a role asks systemd to stop each run's unit, writes down
first why (`roleStops`: the run, the holds the pause began with), and goes on only when the
unit is said inactive. What systemd does not say is not an end: the role stays pausing, with
the reason, and the round asks again, 2 s doubling to 60.

- A pause stops its role's runs alone, never those below it. An end also stops those of the
  roles it leaves with nobody to answer to; they are not ended.
- A start whose launch timed out, and a run given up for lost, are asked too.
- A role that leaves by «Change team» is ended after the change is written. Its folder is
  moved, as before, never deleted.

**Why.** A role removed while its process went on working was the defect: the process had
nobody above it and nobody saw it.

- A token begins at a letter of ours and after the escape of a line in JSON, whose letter is not
  its own: a run's output is kept for thirty days. A header's value, the password of an address and
  of `curl -u`, and a password beside its name are out too; Paperclip keeps those. Not found: a
  token cut across two lines of standard error.

- What follows `Authorization`, under any name that holds it, with a colon or without, quoted or
  not, and what follows `Bearer` alone, is out; a quote that closes wrong closes nothing, to the
  end of the text. Every call of Paperclip's own cases is a case here (2272, in
  `Ported/paperclip/cases/redaction.jsonl`); where ours answers another thing it is named with why.
- **A log written before this** keeps what its rule left: a Bearer with no Authorization before it,
  a quoted or colon-less one, a secret's name in capitals or single quotes before a quoted value, a
  token at the start of a tool's line or stuck to a letter of another alphabet, a password in an
  address. Nothing rewrites it; it goes at its thirty days.

**Signal to revisit.** A credential of a shape that is not on the list; a report nobody can read.

## D234 · A yes to a role proposal is carried out by the node, once, as it was asked

**Decided.** «Add», from the Mac, a phone or `lampd role approve`, is one answer in the
Registro. The node that keeps it makes the role: the hire is a row (`roleHires`) taken with
the proposal as it was when the yes came, then the role's files, its life, its name in
`teams.json`, one hello, ready. Each step found done is not done again; a hello that was
begun and cut short is not begun again by itself.

- **Only the role's own `AGENTS.md` and the sidecar are written**, the sidecar added to as it
  stands, and only when the team read back is the old one with that role and no other change.
- The role's life begins before its name is in `teams.json`: a role nobody tried never stands
  as one of before.
- **A failure opens the item again with the reason**, and the next yes is another try. A role
  whose test failed stays in the team, not startable.
- In an org chart a role's proposal waits for its director, and is not the person's; the
  director's, word for word the same, is another item, and only a yes to that one makes a role.
- STOP holds a yes before anything is written; the round carries it when STOP is lifted. The
  hello is spent on the person's yes, once.
- **An agent answers no proposal**, by any verb or road (`ItemDesk` asks who it is, as the
  command does), and adds no role to a team that is there
  (`team apply`). Paperclip lets an agent with a grant hire without approval; here none.
- **The same words are one proposal** whoever says them, where Paperclip makes «Sam 2» for
  another run: one person reads both. Other words for the same role are refused while the
  first is open, and are another item afterwards: a new proposal never takes the place of the
  words the person read.
- A yes said before this machine first looked is not carried: it was the Mac's to write.
- **A passed test is worth the same again** (`roleProofs`) while everything it used is as it
  was: environment, program, account, its sign-in file by time and size, folder, words, under
  a key of the machine's. A credential that cannot be named makes no proof.
- **A role's end closes its caps in the same write** (T-L18). A life begun again under its name
  finds them open and off: Paperclip's next agent has another id, here the name is the id.

**Why.** The Mac answered first and wrote after, so a phone's yes added nothing and a refused
write lost the proposal.

**Signal to revisit.** A role written twice, or one ready that never said hello.

## D255 · Every receipt of a run is kept, and what is charged is read from all of them

**Decided.** What says what a run took — its kept result, the last checkpoint, what its
process was seen to spend, its session's transcript — is a receipt, kept in `costReceipts`
and never changed. What is charged is one pure reading of all of them (`RunAccount`): the
first whole one fixes who is billed and how, a later one of the same source that counts at
least as much takes its place, a partial one is a lower bound until a whole one comes, and
one that says something else is a **debt**: kept, shown, charged by nobody. The events are
then made what it says; the one before is superseded, and is in no total. The sums are made
from the events each time: there is no stored counter to be left behind by a kill.

**Why.** Paperclip reaches the same figures by the order of its writes, and needs locks,
fences and a spool for it. Read from everything at once, the order a receipt came in, and
how often, change nothing.

A split per model is used when it adds up to what was billed: what is over the parts is a part of
its own (`unattributed`), one part with no price is the rest, anything else is one part, `mixed`.

**Discarded.** Adding the difference as an event of its own: two ways to say the same total.

**Signal to revisit.** A debt that a person cannot settle by looking at it.

## D256 · What a plan includes is worth what it is worth, and is owed by nobody

**Decided.** A run on a plan keeps the dollars Claude Code says, and a conversation's tokens
the list price of their model, under `subscription_included`: shown as what it is worth,
never added to what is owed. Owed is everything else that has a price, unknown billing
included. What has no price is counted as such beside the sum, never as zero. Which of the
two an account is comes from the run itself, then from what the person registered; never
from its use. A model with no card has no price.

**Why.** Paperclip shows $0.00 for a subscription and LampBoard showed the dollars as spent;
both are wrong, and a cap over either counts nothing or the wrong thing.

**Signal to revisit.** A provider that bills a plan by the dollar.

## D257 · A message is its id, and a run's messages are its receipt's

**Decided.** A team's conversations are read from their transcripts, only what is new, a
message counted once by Claude Code's own id wherever it is read. A headless message is not
counted by itself: it is kept aside, and belongs to the run of its session, whose receipt
has it already; a run that left no receipt is charged from them. One no run explains is
counted after two hours, when none can claim it. Which is headless is what the record says
of itself (`entrypoint`), not the clock.

A record that does not say how it was made is a run's when one of its session was going then, or
one of the project goes now; the person's otherwise. A copy of a run's message, in whatever
session, is the run's; counted as nobody's before that was known, it is given back.

A hello of a role's test is paid too. The caps over its role are looked at in the write that begins
it (`costHellos`), so at a cap it is not asked: the hire waits and its item says why, and
`lampd role test` says it. What it took is an event of the kind `hello`, the role's and the
project's; its conversation is in that event. One with no last word, or cut before it, is a spend
nobody knows, in the figures and in the gaps. A role hired again under a spent cap is told of it in
the write of its yes: it stands held, not ready.

There is one reading of what was spent. The team's page (`TeamSpend`) is `lampd costs --period 7d
--by role` from the same events: it counts nothing, keeps nothing, and cannot say another figure.

**Why.** Counting both a run's receipt and its transcript is the double count; telling them
apart by time breaks when the clock goes back.

**Signal to revisit.** A transcript whose records do not say how they were made.

## D258 · A cap's hold is what the cap sees, and nobody stores it

**Decided.** A scope is held while its cap is reached: read from the ledger and the runs that
go on, each time. The incident is what was said about it, and the stop what was asked: rows.
So a raise, a cap put off, a correction or a new week lift the hold by themselves and can
lift nothing else; a person's pause, STOP and a project's stop are somebody else's words and
are not touched. A cap over a role tells that role's keeper, in the same transaction, to put or
take away its own `budget` hold (`RoleGate.budget`), so that the role pauses and stands again
by it: what starts work reads the cap, not the hold. `keep` leaves it stopped and closes the card; the same cap in the same
window does not ask again.

**How far past it, by construction.** Before it spends, a run is given a slice of each cap over
it in tokens or dollars (`budgetReservations`): what it used and its share of what is left, never
more than is left, in one write. It counts what it spends itself, line by line, and stops at the
line that passes its slice unless the store gave it another; a new slice is asked for by another
thread when half of one is used, and only the store gives it. What all slices hold together is
never past the cap, and a run passes its own by one line at most, so what `lampd` reads of N runs
under a cap of A is **less than A + N × the largest line**, at any load, in tokens and in dollars
(a line is a model call's usage). That is by construction. What the runs *spend* is that and what
each prints between the line that stops it and its end. In time too: at the line that passes its
slice, and while it asks the store for another, the run's processes are frozen (SIGSTOP) and let
go only to read on or to end; its writes for the others are made by another thread. So what is
spent past what was read is what each had printed and not yet been read, and its call in flight:
**A + 2N lines** at any load (ten real runs, a line every 50 ms, load 27: 1300 of 1000, where 8050
were spent before). A cap lowered while runs go is obeyed at their next line: no slice of before
passes it. Nothing is cut from a run's slice from outside it: what the others hold and do not use
they give back at their next line, asked by the same signal, because only they know exactly what
they read (cutting the slice of a run that seemed quiet let three runs read 3816 under 2844,
30 November). One whose room is held by runs at work, thinking, or killed holding a slice, waits
ten seconds, then stops with the held-room card (a hard incident below the cap): its task waits, and goes on when the room is
given back, or at a raise. A confined run is in a session of its own: it is frozen through its
process table (lane run, at the merge); until then its bound is in lines read only. A run cut short is charged what was seen of it at the card's
price in dollars too, as a lower bound: a cap in dollars and the reports see its dollars. A run whose
slice is used while the others hold what is left waits for them a while (ten seconds), and stops if
they do not use it. Dollars nobody can price under a cap in dollars stop the run at that line,
unless the person let unpriced usage pass. A cap that cannot be looked at stops what it is over
(fail closed): a store that cannot be written gives no slice. A cap written while runs go is seen
at their next line, by a file that changes once the write is committed. A hello holds its share
as a run's first slice does; work admitted with nothing of its own holds at least a twentieth of
the cap. An account's percent has no such bound: it is read, not counted. Before 30 November a run
was looked at line by line by store writes, and the store was slower than the lines: ten real runs
reached 4150 to 7450 of 1000.

**Every road that starts an agent passes the caps, or is refused.** `lampd task start` of an
agent's is its own role's, under that role's and its project's caps; an agent whose role is not
known starts nothing. `lampd task run`, which keeps no row and no ledger, is the person's only, and
only where no cap counts.

**What is a fence.** A cap is changed by the person's verb, by the answer of its card, and by
nothing else of `lampd`'s: the verb, the desk (from a terminal, the Mac's link or a phone's
command) refuse a caller that is an agent (`Caller`, D232); a card is written by `lampd` once,
under an identity nobody else may use on any road (`ItemReserved`), and an answer is taken only
if the card says what `lampd` wrote and the amount is one it offered (the incident keeps both).
It is a fence against an agent that does not set out to break it. A program of the same account
can still write `engine.db` or `registro.jsonl`, open the service's socket, take the variables
away and leave its parents (`setsid -f`): nothing in `lampd` prevents that, and nothing says it
does. A cap whose card was put away, answered in words or rewritten asks again.

**Why.** T-B13: the budget's release must never be the person's resume. A hold nobody stores
cannot be lifted wrongly, or left behind by a kill.

**Discarded.** Paperclip's `pauseReason = budget` on every scope.

**Signal to revisit.** A hold that must outlive the reason for it.

## D259 · A cap is in tokens, dollars owed, worth, or percent of an account's window

**Decided.** Four units. Tokens are the four counters together. Owed leaves out what a plan
includes; worth does not. Percent is the account's own window as it was read from the
account, and is unknown when it was not or its reset has passed: unknown opens nothing and
closes nothing. Windows are the person's week and month in the zone they had when they set
the cap, all its life, or rolling. Warning at 80% unless said: one card a window, that
stops nothing. Usage with no price stops a cap in dollars unless the person lets it, and
never one in tokens.

A cap is over what the machine knows: a project, a role or an account it has never seen is
refused. A figure nobody knows is said «not known», and is null in JSON; a part of the whole is
«at least». What was read of an account and reached its cap stands until its own reset when it
can no longer be read. What a cap counts is its window and what is dated up to one window after
now: a clock that went back frees nothing, and one a month ahead holds a five-hour cap five hours,
not a month. A report of a window (`--period`, the team's page) counts the same: one figure. A live run billed nobody knows how counts as owed, at the list price.

**Why.** Paperclip's caps are in billed cents and count nothing on a subscription.

**Signal to revisit.** A provider whose window is not a percent.

## D260 · What a cap stopped goes on once, by the person's raise and by nothing else

**Decided.** A stop and its going on are one row (`budgetStops`), written before anything is
stopped. The person's raise — the card, the verb, or a cap set past what was spent — marks
what that cap stopped; the next round starts each once, through the executor's own resume,
which refuses a second. Not what a person stopped, before the raise or after; not what a
person's pause or STOP holds, which waits for it; not what went on by hand. A window that
ends lifts the hold and starts nothing. Of a role's own wakes only the last goes on. A start
that did not answer is not tried again; one that failed ran nothing, and is, three times, a minute
apart; so is one whose dispatcher died before its unit, once it is lost (`task exec` claims its run
before it starts anything, and no lost one). What the account's window or another's hold refuses waits, with the raise's word. A run
stopped anew begins anew, and «keep stopped» takes back what a raise had let go on and that did
not go yet. A role or a project that ends takes its incidents, its
cards and what was stopped of it along: hired again under the name, it is another's. What a cap in
the way holds is that cap's to let go: by the person's raise of it, not
by its window's end. What a window's end left waits for `budget raise` on its incident, or for a
cap set higher.

**Why.** Nothing starts by itself before its brakes; the raise is the person's word that it
should.

**Signal to revisit.** The automatic resume at a quota's reset (E-L4): it uses this row.

## D261 · Each account's windows are read with its own sign-in, and kept apart

**Decided.** The executor reads the windows of the account a run would use: its folder's own
sign-in and nothing else, kept in a file of its own for ten minutes. The default account is
the machine's own sign-in too: the figures of another account hosted on the machine are not
taken for its.

**Why.** A team on a second account was `unknown`, and a machine signed out took the first
hosted account's percentages for its own.

An account is its folder's name in the home, and its name with where it is outside of it: two
folders of one name are two accounts and two files.

**Signal to revisit.** A provider with no such endpoint.

## D339 · Two runs in one folder go in together and are told, unless the person says one at a time

**Decided.** As theirs on a folder of the person's own machine: with nothing set (`auto`) or
`allow`, a second run goes into a folder somebody works in, and is told who is there and to
coordinate through commits. Set to `serialize` (`lampd folder set --together serialize`, of the
machine's projects, a project, a folder or a task) it waits, queued: not refused, not charged, its
wakes kept, and it goes when the one before ends, the earliest first. A run that asked to be alone
is waited for by every other. A folder is the top of its checkout, by its bytes; one of no
repository is everything inside it; a worktree and a submodule are folders of their own.

**Why.** One at a time by default was built first and turned eight cases of four lanes red that run
a team's roles side by side in one folder (E-B3's three roles, E-Q2's hung launch). Theirs never
locks a local folder. The wait is the person's to ask for, and with worktrees (D344) nobody shares.

**Signal to revisit.** Two roles that undo each other's edits: then `serialize`, or worktrees, by default.

## D340 · A holder silent for an hour holds nothing, unless its process is there

**Decided.** As theirs, sixty minutes; a process proven alive holds for as long as it lives. What
something else runs (`external`) holds nothing: nobody here can say when it is over.

**Why.** A dead holder must park nobody for ever; a quiet one must not be overtaken.

**Signal to revisit.** A run of hours with no output whose process nobody recorded.

## D341 · A task's worktree is taken up as its last run left it, or left as it is and another is made

**Decided.** The same commit, the same changes not committed, nobody inside, nothing half done,
the branch written down: it is taken up, its own work and all. Anything else is left exactly as it
is and said, and the task has another worktree, whose run is told where the old one is. On another
branch, or of another repository, nothing runs: the person is told. Work a run left that nobody saw
end is not gone on from. What it begins from is what is here: nothing is fetched.

**Why.** Paperclip resets an unstarted worktree to its base, moves a branch forward, and can put a
dirty one aside: each writes over a folder that may be somebody's.

**Signal to revisit.** A task that has three worktrees.

## D342 · What this engine made and wrote down, and nothing else, is taken away, by the person's word

**Decided.** A worktree's line is written before git is asked; git keeps the engine's mark as the
reason it is locked, which is the proof it made it and what keeps `prune` off one on a disk that is
not there. Nothing is taken away by itself. `lampd folder remove` is the person's: never forced, and
refused with every reason there is: a change, a file git has not, ignored ones too, a commit no
remote has when asked now, a stash of its branch or of nobody's, something half done, a process in
it, a live run, another disk, another mark. Its branch stays. A folder, a branch or a worktree that
was there is never taken over: another name is.

**Why.** Folders of people. An ignored file may be the only copy of a key.

Amended after verifier three found a commit lost: a commit only the worktree's own HEAD has been at
(one made on no branch, one a rebase left) keeps it, as theirs (`unique_reflog_commits`). The
removal looks before it touches anything, moves the worktree aside (`git worktree move`), marks it,
looks again there with no run let in, and asks git unforced; refused, it is moved back and marked.
And whatever the reflog says (none kept, or expired): a commit `git fsck --no-reflogs --unreachable`
finds keeps it when it was written since the worktree was, as theirs' `unreachable_base_objects`: by
its object file's change time, which nobody sets back (a commit's date is its author's word), its
pack's for one in a pack, and kept for one in none. An older one (an amend in the person's own
checkout) is no work of its. More than 2000 such commits, or a HEAD that has been at more than
2000, keeps it too.

**Signal to revisit.** Twenty worktrees that all say they may go.

Amended with lane agents: a run never works in a folder of keys or of lampd's and Claude Code's
own (`~/.ssh`, `~/.gnupg`, `~/.aws`, `~/.kube`, `~/.docker`, `~/.config/lampd`,
`~/.local/state/lampd`, `~/.claude`), wherever a link points from, at the launch and at the last
look, whoever caused it; and a folder that was another the last time the same task, or the same
role, was given it is refused. The list becomes lane agents' `SpecGate.protectedRefusal` when the
two meet.

## D343 · Nothing a repository's own settings name is run when its folder is made ready

**Decided.** Hooks, the file watcher and the filters of the repository's own configuration are off
for git when `lampd` asks it, and a remote is not asked where that configuration names a program.

**Why.** An agent can write them, and `lampd`'s service is not in its run: a hook it left would run
as the person.

**Signal to revisit.** A repository whose filters are its own and not the machine's: its files come
out unfiltered in a worktree.

## D344 · Every task in its project's folder, until the person says worktrees

**Decided.** The machine, a project, a folder or a task is set with `lampd folder set`, by the person
alone. With nothing set a task works where it always did. A role's own files stay in the project
(`agents/<role>/`, under git): no separate home (E-K6), so what waits for it is the role's one run at a
time (E-T17). What makes and unmakes a dev server is the project's own (E-K7).

**Why.** A worktree by default would move every team's work out of sight the day it is installed.

**Signal to revisit.** The person asking for worktrees twice.

**Superseded in part by D411 (1 December 2026, the owner).** What this entry said of a role's home (E-K6),
of what waits for it (E-T17) and of a dev server being the project's own (E-K7) no longer holds: they
are built as Paperclip has them, off until a project configures them. The rest of D344 stands.

## D262 · An agent is one entry of the registry, and what it does not take is refused

**Decided.** The executor runs the agents of one list (`AgentRegistry`, `Agents.builtIn`):
Claude Code, a command that speaks the contract, a program, an address, Codex. Each says what a
spec may ask of it, its settings, its session's shape, how it is tested; another is one entry and
one runner. A folder of the person's, `~/.config/lampd/agents/<type>/agent.json`, adds one that
speaks the contract, and never takes a name of `lampd`'s own.

- What an agent does not take (Codex has no turn limit, a program no session) is refused by its
  field's name, before anything starts. Only a team's wake, which says the same to whichever agent
  its role has, leaves it out.
- **Which agent runs a role, and a folder's agent, are the person's to let** (`lampd agents allow`),
  kept in the engine's store and not in a file an agent writes: the role's file and `teams.json` say
  what is wanted, and what is wanted and not let is not run. A grant is of the agent, the executable
  and what is in it, its settings and its account; a folder's is of every file in it, links refused.
  What changes after is not run, neither at the wake nor where the unit starts it, and one item asks
  the person. Which model, how many turns and tokens, are not of a grant.
- With no grant a role is run by Claude Code, whose tools are the same short list as ever. A role let
  to Codex is not run by Claude Code because its file says so.
- The directors `teams.json` had an adapter for at the first round after this came are let as they
  were. What is written there later is asked.
- A director's own file is read when `teams.json` says no adapter. Before, a director of opencode's
  was run by Claude Code and nobody was told.
- A session is gone on from only by the agent whose it is. A folder's label is nobody else's name.
- An adapter's name nobody knows is read and kept in a row, and refused where it would run. An older
  `lampd` counts such a row as a line it cannot read.
- A link is read once where it leads: the file found there, by its device, inode, size and time
  before and after its digest, is the one compared with the grant and the one started, never the link
  again (a link flipped between the check and the start ran the other file, 22 runs of 40).
- **What a grant does not cover**, said where it is given: what the program reads when it runs from
  outside what was let, a file it sources by its path or a program it calls, runs as it is then.
- It is a fence, as D232's: a program of the same account can write the store's file.

**Why.** The first form held a folder's `agent.json` as trusted as `teams.json`; a verifier's agent
wrote itself one, named it in its own project's file, and was run outside its sandbox (29 November
2026).

**Signal to revisit.** A capability refused that the agent has come to have.

## D263 · Codex is run in its sandbox, with the person's own sign-in, and judged by its events

**Decided.** `codex exec --json`, the instructions on standard input, `workspace-write` with the
network unless the settings say otherwise. Paperclip leaves the sandbox out by default; here it is
left out only when the person asks (`bypassSandbox`).

- **What a spec carries is a closed list**: five settings, each true or false, a model's name, an
  effort of its table, a UUID. No word of a spec's own reaches the command line. The first form had a
  list of what was refused (`extraArgs` with three words in it), and seven of nine went around it: a
  TOML escape, `writable_roots`, `--add-dir`, a profile, an MCP server, `notify`, and any program.
- **An agent starts Claude Code, or Codex with no setting that widens it and no account of its own.**
  A command, a program, an address and a folder's agent are the person's to start (`SpecGate`).

- **A turn Codex says is completed, with a last message, is a pass**, whatever the process exits
  with after it (D215's rule; Paperclip wants exit 0). An error it went on from is no failure.
- Its error is read from its own `error` and `turn.failed`; its standard error and its plain words
  only when it said none, except a lost sign-in. What the agent wrote is never read for a reason, nor
  a line about a tool or an MCP server for the account's sign-in.
- A process that dies in the middle of a turn is `harness_crash`, transient, its thread kept. A run
  that stood still or ran out of time leaves no thread to go on from.
- Only a UUID is resumed: Codex takes a name too, and would search for it. A thread that is no more
  is replaced once, in the run, when none had begun.
- **Its home is the person's own** (`CODEX_HOME` when the account has a folder). Nothing copies
  `auth.json`, and no run opens it. Two runs that spend one refresh token end in one item for the
  account, with `codex login`.
- Its shell is given variables by name, secrets left out but the run's own token.
- Codex 0.153.2's sentences are in the tables, read in the binary; no real run has been made here:
  the account is not subscribed.

**Signal to revisit.** The first real run: a class that is `unclassified`, a flag refused.

## D264 · A program is judged by its exit, an address by the contract

**Decided.** `process` runs any program: its exit is all it says, so 0 is a pass even in silence, and
what it printed is the run's text. `http` sends one request and reads the contract in the answer; an
endpoint that only takes the work says so in its settings (`answer: accepted`), and then 2xx is the
pass: it answers later by an item of its own, from where it is. Anything outside 2xx is a failure.

- A setting that would be a secret is refused, since a spec is kept in plain text: a program's comes
  from where it runs, a header's from a file (`headerFiles`), read at the request.

**Signal to revisit.** A 2xx that did nothing.

## D265 · An agent's address is resolved once, and only what was approved is dialled

**Decided.** Public addresses need no leave. A private one is asked only when the person named its
whole origin (`agentOrigins`), and a link-local one never. The name is resolved once, every address
it has must be allowed, and `curl` is given those (`--resolve`): no second resolution, no redirect,
no proxy, none of the person's `.curlrc`. Whoever answered must be one of them.

- Nor where a cloud keeps a machine's credentials on no link-local network, whoever named it. A
  header that says where the request ends, or to whom it is, is not a setting's.
- An address two readers could read two ways (a user, a backslash, a percent in the host) is refused.

**Signal to revisit.** A `curl` that follows something it was told not to.

## D266 · A wake is data too

**Decided.** The spec of a woken role carries `wake`: a version, the project, the role, the items
with why each is there, the digest. Every agent reads the same; the words are still in
`instructions`. A reader takes what it knows, and an entry it cannot read is left out.

**Signal to revisit.** An adapter that parses the words.

## D267 · A run's token is of its run: the unit's, or of what is below its process

**Decided.** What a run may call, and for whom, is D239's list. A token says besides that a write
comes from inside the run it names. The unit makes it as its run starts, random, told to the run's
process alone (`LAMPBOARD_RUN_TOKEN`); the store keeps its digest, whose it is and the process that
made it, and it ends with the run or in two days. A write of `lampd item` in a run carries it, and it
is taken only in that run's unit or below that process: one lifted from another run's environment, or
used anywhere else, is refused, and so is a write without one where one was given.

- Where the cgroup does not say which unit it is, the run is the live one whose process is above, by
  its number and its start, before anything the environment says. In a user's namespace of somebody's
  own making, with neither to be read, nothing is its own.
- A device is the person's: no verb of a run takes one, nor an agent's anywhere. From the command line,
  `--device` is to be taken only through a door, until devices sign what they ask (written, and **not yet
  required**: it waits for the person's word on a terminal with no door, a tmux pane, and for a door the
  suites can show with the real binary): a login server running as root (real and effective uid 0),
  the system's own program by its path (OpenSSH's, `login`, Tailscale SSH's), owned by root and
  written by nobody else, whose shell says it came from another machine: never loopback, the server
  itself, or any of this machine's own addresses (a link named sshd to root's python, run by the
  person's account, is none: verify3). That is the phone's road (`lampd item … --device phone` over ssh). The
  person's item verbs (answer, respond, skip, dismiss, did, undo, change, settle, run, split, retry,
  tick, reopen, join, spoke) are never an agent's, by any road (`item respond --from-word` is an
  agent's own answer). **The door is a fence, not a wall**: an agent that can read the person's ssh key
  can log in to this machine's own address on the network and come through it. The wall is the phone's
  signature. No variable opens it, in any build: a suite shows the door by the
  process tree it is handed, and the real binary's refusal.
- Who speaks is one `Caller`, fail closed: an agent's variable or lampd's own words to a run
  (`LAMPBOARD_RUN_ID`, `_PROJECT`, `_ROLE`, `_TOKEN`, `_MARK`), a run's unit, an agent's program above,
  a user namespace of its own, a cgroup hidden from it, a `/proc` that cannot be read, a unit of the
  user's manager (a service, `lampd.service` included, or systemd-run's scope): each alone is an agent.
  So is a pane of a terminal server (tmux, screen, zellij): anybody of the account can type there, a
  run included (verify6: a role's unit asked the person's tmux for a window that lifted their Stop);
  and a chain of parents that reaches the machine's first process or the user's manager with no
  login of the system's on the way (`setsid -f`, `env -i`). The person's own verbs come from a login
  of theirs, the Inbox or the Mac; from tmux they are refused, and the refusal says why. A chain of
  parents read to its top, however long (seventy waiting shells hid an agent from a walk of 64), or
  it is unknown and nobody's; a hop that cannot be read is the same. A user namespace is told by its
  own map, which a /proc mounted inside it cannot change (`unshare -Upf --mount-proc`). Root's sshd
  is known by its name, its root uid and the system's file by that name when its link cannot be read
  (OpenSSH 9.6 hides it from the account). **Still a fence**: an agent that can start containers
  can do anything root can, and a container's own first process ends a chain as the lane's test
  containers do; the wall is the person's signature on their verbs (the «firma» question). Every
  file of `/proc` is read only when the kernel's proc filesystem holds it (`fstatfs`), a process's
  `stat` only when its first word is that pid, and what /proc says of this process's parent only when
  `getppid()` says the same (verify7: `unshare -Urm` and a tmpfs over /proc named a run's exec as the
  parent, with the exec's pid and start read from `runTokens` in the store, which a run can read: the
  numbers are no secret, only the kernel's word on them counts).
  What lampd does it does inside itself, never through its command line. Still a fence: the same account
  can rewrite the binary itself; the wall is the person's signature.
- Paperclip signs a token with the server's key. Here the agent is of the same account and could read
  the key; a random token leaves nothing to read.
- **What stays a fence**, as D232's: a program of the same account can write the same files, ask
  systemd to start it in a unit of its own, or put files of its own over `/proc` in a namespace it
  made. What is stopped is a run that writes as another, or as the person, through `lampd`.
- A setting never sets it, and it is out of every text that is kept. A run whose token could not be
  made runs without, and is refused nothing for it.

**Why.** The first form took a token wherever it was, and held what a command signed against it but
not the person's verbs: a run answered its own question as the person (29 November 2026).

**Signal to revisit.** A run refused for a token it was not given.

## D268 · What an agent has left, and whether it works, is asked of the agent itself

**Decided.** Codex's windows come from `codex app-server` (`account/rateLimits/read`), which starts no
turn; they are kept ten minutes, a file an account, and the executor's caps read them as Claude's.
Paperclip falls back to the web with the sign-in's token: that file is not opened here, so what the
app-server does not say is unknown, and both cumulative caps apply.

- **A spec is tried before it is used**: `lampd agents test --spec f` looks at its folder, its program
  or its address, and says hello with the run's own words, made by the run's code. A program, an
  address and a folder's agent are looked for and not started. Nothing tries them on a timer.
- The models an agent is known to have are said, in order; another name is passed as it is.

**Why.** A role found broken at its first wake costs a wake and an item.

**Signal to revisit.** The app-server's method renamed; a hello that is wanted every day.

## D279 · What no app draws says on its own page how it is answered

**Decided.** A request with no plain button — a list, verdicts, a form of several questions, proposed
work, a decision that destroys or wants words, a yes or no that needs its reason — ends its page
with the commands that answer it, whole for a choice, with «…» for what the person writes. Said in
words, it is answered in words, as ever. The sentence goes when the forms are drawn.

**Why.** An item in To do that no device can answer is an interruption with no way out. Refusing to
file one would have taken from the agents the five kinds for as long as no form is drawn.

**Signal to revisit.** The first form drawn on the Mac and the iPhone.

## D285 · An answer is the person's, an agent writes it only from their own word

**Decided.** An agent may write a yes, a no or a list's choice as the form's answer when it is the one
that asked, with the id of the person's word: theirs, from a device of theirs, on this very item,
after it was asked, and the last they said there. The word is kept beside the answer and said («In
your words»). Any less is refused, and what a list checks by default is not an answer. The rule that
would let an agent answer another's request is written (`ResolverPolicy`) and no road uses it: where
nobody says, a request is the person's.

- A word in a session, an answer, a picture, a word that was kept or taken back is none.
- What is said of them by another road after is refused; the person answers as ever.

**Why.** A plain «yes, the second one» left the card open, or the agent closed it with no trace of what
it read as a yes.

**Signal to revisit.** The person undoing answers written from their words.

**Retracted, 29 November.** A verifier had an agent write the person's yes from their "No, absolutely not.": the
word is provenance, not a credential, and no check of ours can read a yes in it. The road is out
(`item respond --from-word` is no verb); no agent writes an answer. Whether one ever may is the owner's
question, with A-I20's.

**Amended, 30 November.** The person's yes is for exactly the words, options and effects they were shown:
`item new --request` takes no words of its own beside the request's; a decision's page says what each
option does before its author's words; a request sent again is a new version on its own item, and the one
sent back is over. A choice is signed in the step that takes it, and a row without that proof is not
done. Every verb that answers or acts for the person asks who calls (`PersonVerbs`), a fence until the
person's commands are signed by their device. A role's rights are read at each effect and fail closed.

## D286 · A question is asked once, with what was said since read, and taken back by who asked

**Decided.** The same key hands back its first request only to the agent that asked it; not when what
it was about moved since it was answered, nor when a newer of the same agent waits. A question
asked past a word of the person's that conversation has not read is refused with that word, which
is then read; a yes or a no waits for nothing. An agent takes back its own request, or one given to
it, with why; not once its effects are being done. A request that says so is over with the person's
word on it.

**Why.** Each was a way to ask twice, to be answered late, or to take another's question away.

**Signal to revisit.** Agents refused for a word they cannot find.

## D287 · A delivered text is read as it was, and a word on a passage is a word on its item

**Decided.** A Markdown file an agent delivered has a review: a revision each time its bytes, its title
or its run are others, kept by their sum. The person's comment on a passage is a word of theirs on the
item, with the passage quoted, so it reaches the agent as every word does; it sits on the newest
revision that still has the passage. Locked, other bytes are a conflict. `lampd item review` until a
screen is there; a comment from inside a conversation is refused.

**Why.** Comments beside the text, in a place of their own, would be read by nobody.

**Signal to revisit.** Comments whose passage is always gone by the next revision.

## D288 · A file an agent puts before the person comes from its own work's folder

**Decided.** A file that is delivered, bound to a question or read for its review is read by `lampd`, with
the person's rights. A run's comes from its task's folder; where the task is not known, and from a
conversation, from a folder of its project, by name, nothing hidden but a worktree. The home folder and
what holds it are nobody's; a hard link, a link out and a file exchanged while it is read are refused. The
person's own hands are not bound.

**Why.** A verifier had a run of one project deliver a private key from the home folder, and another bind
one to a question: the bytes were kept, to be read back. An agent may have been given fewer rights than
`lampd` has, and would have borrowed them.

**Signal to revisit.** Work that has no folder of its project's name.

## D345 · A request is answered on its card, and a card is the engine's form

**Decided.** On the Mac an item that asks with a form is drawn as one: questions together, a yes or
a no in its agent's words, a list, verdicts, work proposed, a choice with effects. What is marked is
kept on this Mac as it is marked, by item, and nothing of it leaves by itself. What leaves is one
`respond` in the form's own shape, held six seconds as every press is; verdicts of a part of a list
go at once, for the rest of the card stays. Judged by `lampd` alone: the card says what is missing
before it is sent, and a pattern it cannot run holds nothing back. One question with a short list
and nothing to write stays a press on its option, with its key and its Touch ID: a form there would
be two presses for one. A reader that does not know a form's shape or kind draws the item as ever.

**Why.** A decision with a destructive option, or with words it needs, had no button anywhere.

**Signal to revisit.** Forms sent back by `lampd` for something the card could have said.

## D346 · A card says what its machine does, and no more

**Decided.** A yes to work proposed says «Say yes to 5 tasks», and that its agent is told which
ones, until `payload.can` says `tasks` and `lampd` makes them itself; then it says «Create 5 tasks».
What moved under a question turns its yes off, and the button there asks its agent again, in words.
Nothing of the mock whose verb no machine has is drawn.

**Why.** A button named for an effect that does not happen is believed once.

**Signal to revisit.** The engine's side of A-I08.

- A card `lampd` wrote itself with one step (try a run once more, go on, test a role) has that
  step as its button, in the mock's words: `item step` runs it as the person, by the command
  line's own functions; the step's words are never a line of shell, and a step of anybody else's
  stays a command to copy. The run that starts takes the card away, as a newer run always did.
- Amended after verifier four (S1, S2). `author` and `source.via` are words anybody writes with
  `lampd item new`; a card is `lampd`'s only by its seal, `stepProof`, made with the decisions' key
  over the card's id, step, project, role, identity, author and road. A step without it, or a card
  changed after it, is a command to copy. Pressed, it runs only a task of the card's own project and
  role. «Try now» (`lampd role test`) is a command to copy until a hello's cost is counted against a
  cap (`HelloCosts`, p-hire): a press would spend a hello no cap looks at. What stays a fence: the
  key file in lampd's state folder, as for decisions; a run that can read that folder can seal.
- «Drop it», approved by the owner on 30 November: a sealed card whose step names a task offers
  it beside the step. `item drop` is the person's; it marks the task `dropped` with who and when in
  one write, starts nothing, closes the card, and every road that starts a task refuses it after.
  A run on its way is not dropped under: it is stopped first, or let end.

## D347 · What ended without its answer is not drawn as done

**Decided.** Skipped, withdrawn, replaced, closed with its task, changed under it, expired, set
aside, a choice done in part: each has its own word where the kind was, in a box that is not green,
and the newer question to open where there is one. The answer of a request is not «changed»: its
row takes no other. A question the person's newer words overtook, or that they set aside, is nobody
being late: it has no «No word back».

**Signal to revisit.** A person who looks for an answered question under Done and finds «Skipped».

## D348 · A choice that stops work is opened, and its word typed

**Decided.** A destructive option opens first; its words are needed where its author says so, and
`stop` is typed before its button can be pressed. How many tasks it stops is not in the word: the
row does not carry what is under an item.

**Signal to revisit.** The number in the facts of a decision.

## D349 · Choices that come together go together

**Decided.** Open choices of one visit, each with nothing to write and nothing to stop, are one box
on the page of any of them: each is marked there, and all leave only when all are marked, one answer
each. With words to write or work to stop in one of them, the box is a list of doors.

**Signal to revisit.** Visits of which half was wanted at once.

## D315 · An account's limit is read from how its runs ended, and holds its work

**Decided.** The limit of an account is in the rows of its runs: the last ends of a day, whoever's
role. Until the reset, and a second, nothing of lampd's own starts on it: a wake is held, a queued
run waits. What the person asks for after it was met starts. A success on the account, a day of
age, a newer word of billing, a window read since with room, another account: each ends it. A limit
that names a model holds that model alone. A cap that refused a run is asked again every ten
minutes: at every look it wrote a run each time (60 rows in 21 minutes, measured).

**Why.** Each role found the spent window by itself, one failed run each.

**Signal to revisit.** A provider whose limit outlives a success.

## D316 · A window with no reset said comes back in an hour, and that is said to be a guess

**Decided.** «You've hit your 5-hour limit» with nothing after it is a window, and a window comes
back: an hour, estimated, on a card of its own. Credits, billing and a model's own limit are the
person's. A bare 429 is a throttle, and a retry's.

**Why.** It sent the person to review a bill that was paid.

**Signal to revisit.** The structured reset, when every record has it.

## D317 · One card per account and reset, closed by work that goes well

**Decided.** The card's identity is the account and the reset, to five minutes: what a window says
and what the words say are seconds apart. It closes when a run started after it ends well and no
limit was met since; the reset alone closes nothing.

## D318 · A failure is told when it is over, not while it is tried again

**Decided.** A run whose successor is written leaves no card. Tried enough, one card says how often
and the last cause, and that an answer it carried has not been read. Off, as it comes, every failure
is told as before.

**Why.** Paperclip shows an alarm 25 seconds into a retry that ends well.

## D319 · Six automatic starts an hour for one piece of work, and the seventh waits

**Decided.** Every start made because an earlier one did not end well counts, whatever asked for it:
the plan of retries, a machine that restarted, a start that never was, an agent's retry, recovery.
The piece of work is the role's, for one item, or the task. At the cap the next waits until the
oldest leaves the hour; it is not given up. Read in the end's own write. Ten repairs a minute for
the whole machine, asked at the launch.

**Why.** Theirs gives the retry up, and leaves it uncounted until the sweep has continued once.

## D320 · The machine's brake counts every run nobody asked for

**Decided.** Paperclip's brake, one for the machine, kept in one row and turned at each look and at
each launch. Automatic is whatever is not the person's, not recoveries alone. Five runs in a row that
cannot reach the provider open it, as their sandbox's refusals do. What it holds stays queued. The
person's runs never ask it. It works with the retries off: it starts nothing.

**Signal to revisit.** A second machine whose brake should be the same.

## D321 · How many at once: twenty a machine, and the caps the person says

**Decided.** `lampd task cap` says how many runs go at once: of the machine, a project, a role, an
account. Never said is twenty for the machine and no limit for the others; «none» is no limit, said.
The live rows are the count, read in the launch's own transaction. The person's runs count and wait
as any other.

## D322 · Trying again is a receipt and its run in one write

**Decided.** `lampd task retry` names the run that was seen. The receipt and the run it makes, or the
countdown it ends, are one transaction: the same run seen is the same answer, whoever asks. Refused
with its reason: newer work, a run that goes, one that ended well, one nobody can prove ended. An
agent may when the person said its role may, from that role's own run (its cgroup), three times a day
a task; its retry is never the person's. The brakes are built and `RetrySwitch.built` still names
none: the release that ships them says so, with the person.

**Why.** Two phones that press Retry are one run.

## D360 · A failed run's card waits for the retries, carries the one step, and goes with a newer run

**Decided.** While a run's retry counts down, nobody is told (D318). Once the retries are spent,
one card per piece of work (the role, or the task) says how often it was tried, with the step
`lampd task retry --id`. A newer run of the same work takes it away, at the next look, as a rule's
recovery: the newer run is the answer now. Another task's run does not.

## D361 · A run nobody can prove ended has its card until it is resumed

**Decided.** The card «ended and said nothing» stays while nothing is done, and goes when a newer
run of that work starts. Nothing starts one by itself (D243).

## D362 · A role in error is one card with its reason

**Decided.** The card's key is the role. A new reason closes the old card and opens another; no
error closes it. lampd writes it from the role's own row, at each look.

## D363 · One obligation, one card

**Decided.** Paperclip's rule, as they ported it: a lead by rank (a budget stop, an approval, a
failed run, the blocked work), one placement for its members, evidence after its lead, a hide that
is the lead's. The screens fold; the engine keeps every card.

What holds blocked work up is walked to its leaves, eight deep at most and never round a cycle:
one row per terminal blocker, with the work it holds through others too, the heaviest first; no row
while any branch has work going; a blocked item is never named as its own blocker. lampd reads it from
the store at each look: `work` for where each stands, part C's `workLinks` and lane requests'
`workWaits` for what each waits on, a run's row for work going, the Registro for what the person
has in hand. One card per terminal blocker, «holds N»; a table that is not there is said, never
taken for «nothing waits».

In the Inbox lampd joins its own cards: a role's failed run leads the «holds N» cards of the same
project and role, which are «Blocked by this run». Paperclip ties a run to the issues its own issue
blocks; a lampd run belongs to a role, so the role is the tie. Each row of the obligation says it in
`facts.obligation` (docs/10); an item an agent wrote joins nothing, whatever key it carries.

## D364 · Only the newest ordinary confirmation of an item is asked

**Decided.** For one item and one addressee. A settled newer one hides the older; a cancelled or
failed one does not. A gate of one action and a quality review are independent both ways. A request
here has no work item of its own: the asker is the role that wrote it, in its project. lampd leaves
the older out of the Inbox it builds.

In lampd the asker is the role that wrote it, on one `subject`, as a newer request takes an older's
place (A-I12): a confirmation written `parallel` is never folded, and what makes one governed (a tool,
a secret, a connection) or a quality review is read in its payload as written.

## D365 · A card's excerpt is its words, not its markdown

**Decided.** 159 characters and three dots, as theirs; `#`, `-`, `_` inside a word stay.

## D366 · Old cards move, never vanish

**Decided.** Nobody's for seven days: to everyone. Required and a month unanswered: to the
project's director, else to everyone. Thirty days with no change: stale. Its gate stays closed.

## D367 · The runs that went wrong, a hundred a page

**Decided.** Failed, timed out or held by a limit, the newest first, each with why and what came
of it; the cursor is the moment and the id. `lampd task history` says it.

A badge reads `lampd inbox --counts`: how many need you, are broken, are to know and are
not seen, and none of their words. What could not be read is named, and the counts are then «at
least». A list read at once is bounded: a hundred tasks, two hundred runs, and it says there is more.

## D368 · An agent never puts away the person's cards

**Decided.** Paperclip's policy is open by default. Here it is disabled, and nothing writes another
mode. A proposal to archive pins each card's version, and nothing is archived when one has moved.

**Why.** An Inbox an agent can empty is one the person cannot trust.

**Taken back.** By D420 (1 December 2026, the owner's word). The text above stays as it was decided.

## D369 · One key for a quota card, whoever meets the limit

**Decided.** A window read at its end (lane 4's park) and the provider's own words write the same
card: the account and its reset, to five minutes (D317). A park with no reset keeps the account's.
With nothing held for it and nothing run since, a card goes at its reset: what it said is no longer
true. While a limit met after a run that went well holds, it stays.
The key is claimed in engine.db (step 85, `quotaCards`): what is open is read and the new one
written in one transaction, so two that meet the limit at the same moment write one card. A card
that closes frees its key.

## D398 · The person stops a run from the Mac, over the Mac's own link

**Decided.** A line of the Mac's (`MacToNode.stop`, a task's id and why) asks `lampd mac-link`
to Stop that task's open run, as `task stop` does (E-X1): written first, then its unit, and said
done only when nothing of it is alive. It is the person's alone: `mac-link` is refused to an agent
at its start, and each Stop asks the one `Caller` again; what cannot be shown to be the person is
refused and nothing moves. What became of it is said back (`NodeToMac.stopped`: stopped,
stopping, never, nothing, refused), so the page never shows «stopping» for nothing. The run's row
says it was stopped by the operator, named «the Mac», with the person's reason.

**Why.** The run page on the Mac (lane ui-recurring) had no road to stop a live run but a terminal.

**Not yet.** The door of D307 (a login from another machine above, a program of the system's)
comes with lane agents' `Caller`; the case already goes through such a door, and the refusal
without one is added when it lands.

## D280 · What is taken from Paperclip is a line of a register, and what is refused too

**Decided.** `Ported/paperclip/register.jsonl` holds one line for each behaviour of theirs that
was weighed: taken, refused, or left for later. A line says how it was taken, names the
declarations it comes from with the hash of what each does at the commit last looked at, every
case of theirs in its scope with what became of it (the same, adapted, not ported and why, for
later, or *unknown*), and our own symbols and cases. `Ported/PAPERCLIP.md` is written from it. No
body of theirs is in it: names, paths, titles and hashes.

- A link nobody could establish by machine or by reading is *unknown*, and is counted.
- A line whose code is on a lane's branch says so (`on`), and stops saying so when the lane
  arrives: `Scripts/paperclip-register.py arrived`, or the gate is red.
- A case says what it ports in a comment beside it (`// theirs: path › describe › title`), a file
  in its header; `paperclip-register.py scan` writes both into the register.
- A word of the private list is three dots in the register, in a path of theirs too: the mirror
  tells the one name that fits.

**Why.** A line number rots in a week, and a table written by hand said thirteen files of some
hundred and forty. What was refused is followed as what was taken: a refusal may stop being right.

**Signal to revisit.** A line that takes longer to write than the case it is about.

## D281 · The gate reads the tree, and says when it did not look at the hashes

**Decided.** *What was taken from Paperclip is in the register* is red when a ported file or a
case naming theirs is in no line, a line names a symbol or a case of ours that is gone, a line is
gone, a disposition is empty, a refusal has no reason, or the table is not the register's. It
needs no network and no mirror. With `PAPERCLIP_MIRROR` set it also holds every hash against the
commit its line was last looked at; without, it says *not looked*, beside what it did look at.

**Why.** A gate that fetches is a gate that is skipped. And a hash nobody compared is not one that
matches.

**Signal to revisit.** The register's own counts being wrong while the gate is green.

## D282 · Upstream is followed by what a declaration does, not by its files

**Decided.** `Scripts/upstream-watch` compares two commits of a mirror it only reads, declaration
by declaration and case by case, on the syntax tree without comments, formatting, types on values
or the names of locals. It finds what changed, moved, was split or went, new cases beside those we
follow, and new exports beside what we took. It says what it cannot read and what it cannot see.
`lastLooked` goes on only when every finding has a disposition with a reason; what is to be taken
stays open on its line. Its parser, one package of npm, is pinned by version, by the lock's sha512
and by the digest of the file it loads; the product does not have it.

Nothing is switched on: `deploy/upstream-watch` holds a weekly unit nobody installs. At most one
item a week, none when there is nothing to decide.

Who reads a finding is decided by `triage`. A fact closes it, with its reason: we have not built
that, it speaks of a case we did not take, nothing outside its file names it, or our code answers
the same. An agent reads the rest and proposes. The person reads four things: we now differ, an
expectation changed, a refused thing changed, a new capability near ours. What a fact or an agent
closed is listed, and one line opens it again. The judge (`judge/`) runs their tests on their code
with each call of sixty functions written down, gives the same inputs to ours, and says where the
answers part; `known.json` holds where they did when we took it, so that what it reports is new.

**Why.** Their repository moves by seventy commits a day. A week of it (19 to 26 November,
346 commits) is 374 findings in 169 groups, 46 of them in what was taken; read at random,
two in five ask for nothing, and they cost a line each. Triaged, that week is 4 lines for the
person, 53 for an agent and 245 findings closed. Whether ours now differs is asked of ours: the
recorded calls confirmed 249 cases the register said the same, and refuted eight.

**Signal to revisit.** A change of theirs that mattered and was in no report.

## D400 · Agents answer one another's requests across projects, by each request's rule

**Decided.** The agents of one machine are one company, as Paperclip's are, so a request of one
project may be answered by a run of another. Each request says who may answer it: `anyone`,
`not_creator` or `human_only` (Paperclip's three). If it says nothing it is the person's: theirs is
`anyone` by kind, but here every kind is the person's until the request asks otherwise. What
`lampd` carries out (a `decision`), a review the project requires, and a bundle are always the
person's (governed). A cap of the person's, per project or for all, narrows a request and never
widens it. The requested and effective policy, where it came from and why are kept on the row when
the request is asked, and nothing changes them after. An agent answers with `lampd item reply`, and
only from a run `lampd` started: its role and its run come from `RunScope` and the run's token,
never from what it writes. The person changes the cap with `lampd answers cap`, and no agent does,
by any road `Caller` sees. A request may be addressed to one role of this machine. Then only that
role or the person answers it, and it waits in the person's Waiting, not in front of them. It is
refused when it is addressed to the asker itself, to a role that is not there, to one that is paused,
or when it is governed. It is cancelled (`addressee_deleted`) when its role is removed, and it is the
person's again while that role is paused. Never an agent's: money, permissions, the person's own
files, or a step only they can take.

**Why.** The owner asked for parity with Paperclip here (30 November): agents talk across projects,
and the request says who may answer it.

**Signal to revisit.** An agent answering requests whose answer it could not know, or the person
finding answers in their Inbox that no agent should have given.

## D401 · Where an agent's files may come from is a setting of the person's

**Decided.** The rule of D288 stays on. A file an agent delivers or asks about comes from its run's
folder or its project's registered folder. It may also come from a list of places the person allows.
That list starts with `~/_input`, where this machine's deliveries to the person's Mac go. The person
adds and removes places (`lampd places add|remove -- <folder>`) and may turn the rule off
(`lampd places off`). Off, a file may come from any folder but the home folder itself, one above it,
and the folders programs keep for themselves. The home folder, a folder above it and a hidden folder
are never places. A rules file that cannot be read is the strictest rule: no places, and every
request the person's. Only the person changes the setting. A project's folder is its team's folder,
named by the project's key; failing that, the one folder attached with its last name, and none when
two are (verifier four: another client's folder of the same name is not this project's). Below a
project's folder, a hidden file or folder, and a name that looks like a key or a password (`.env`,
`id_rsa`, `*.pem`, `*password*`), are not handed over by an agent; below a place of the person's,
they are.

**Why.** The owner often asks sessions on another machine to save files for them in a folder of
theirs. The registered-folder rule refused those files.

**Signal to revisit.** A place that turns out to hold what no agent should hand over.

## D402 · A run answers at most twenty requests of other tasks

**Decided.** Paperclip's per-run cross-issue cap, for answers: a run answers at most 20 requests that
are not of its own task. Its own task's requests and the person's answers do not count. One answer
takes one place, once. The count and the answer are taken under one lock, so two answers at once
cannot pass the cap. Past it, or when the count cannot be read, nothing is written, and the refusal
names the boundary, who can act and what to do (end the run, answer in the next one). There is no
week of logging first, as theirs had.

**Why.** An `anyone` request is not a licence for one run to answer every request of the machine.

**Signal to revisit.** Runs that need more than twenty answers and are always stopped by the cap.

## D403 · A session's own question is an Inbox item too, and leaves it once answered

**Decided.** When the hooks' port of `lampd` hears a session's `AskUserQuestion` (the companion mod's
`/question`), it files the same question as an Inbox item of the session's project, owned by that
session, as well as passing it to the Mac as before. The same question again is the same item. A
session that is not heard, so has no folder, files nothing. When the session goes on (a tool ends,
the person writes, the turn stops or the session ends), each of its questions leaves the queue. One
still open closes as seen in the conversation, with no answer of the person's made up. One the person
answered in the Inbox is settled, after its answer was carried to the session as any answer is.
Nothing on this machine answers the session's dialog: the mod trusts only the Mac's signature.

**Why.** The owner wants one queue of questions (30 November), and does not want an answered one to
stay in the Inbox as waiting.

**Signal to revisit.** A question answered in the Inbox while the session's own dialog still asks it.

## D404 · A team's roles start by themselves on the person's word for that team; a role's clock is theirs

Proposed by the wake lane (agent), 1 December 2026, for the alpha; the owner ratifies. It takes up
D333's and D335's «signal to revisit» (the owner's yes) and leaves D242 as it is.

**Decided.**
- `RoleSwitch` is a word for each team (`rolesRun:<project>`), written by the person alone:
  `lampd team roles --project p on|off` (refused to an agent, `PersonOnly`) and the team page's
  «Roles start by themselves». No update, configuration or agent writes it. On, it also turns
  lampd's engine on for that project: `registro`, `executor` and the project in `teams`, the rest
  of the configuration as it was. The Registro's loop reads the configuration at each round, so
  no restart is needed.
- With the word on, every role of the team is woken by what is its own: work given to it, by the
  person or by another role; a comment of the person's on its work (`issue_commented`, new here);
  an answer to its question or its proposal; what it waited for, done; its parts, done; a stall of
  what it waits for; its clock. What follows from the team's work is not a retry: retries stay
  behind `RetrySwitch` and its brakes (D242).
- A role's clock (E-W21, T-R28) is kept in lampd's store, never in the team's folder, so that no
  role gives itself more: `lampd work timer` and the role's Settings («Wakes»). Its knobs are
  Paperclip's and each acts: every, only with work of its own (a ring with none is a skip with its
  receipt, and no model is asked), woken by anything else, runs and cents a UTC day (held until
  the next UTC midnight, whatever woke it; zero is never). The interval is claimed once. The
  clock is the engine's deadline, armed, not polled. A director's clock rings with the word off.
- What a timer wake carries: the role's standing checks (T-R18), as their guidance.
- `maxConcurrentRuns` is not a knob: a role has one run at a time here (E-Q3's).
- `wake`/`every` in the team's sidecar are what a team suggests, and change nothing by themselves;
  `lampd team live` says the clock lampd runs («every 15 min», «no clock»), the file's as «suggested».
- A role's wake while its team's roles do not start is kept, held `roles_off`, never skipped, and
  goes on the word (G1); the card of open work nobody will pick up names that cause and the
  command (G12). `lampd agents allow` lets any role of the team, not its director alone.
- A run whose share does not fit in what is left of its cap gets the held card («Raise it to … /
  Keep it waiting»), kept while it does not fit (G7).

**Why.** The owner wants a team that really runs (1 December). In 3.0 only the director ever
started, and no role's clock ever rang, director included (audit of 3.0.0, facts 2 and 3).

**Signal to revisit.** A team that spends more in a night than its caps say: then the brakes of
D242 come first.
## D405 · Claude Code runs on ACP by default; the command line is said

**Decided.** By the owner, 1 December 2026 (E-E33, option B): every Claude run starts on the Agent
Client Protocol, through the bridge `claude-agent-acp` pinned at 0.107.3, unless the person sets a
role to the command line (`lampd role engine`, the Mac's role page) or a spec says it. One engine is
never put in the other's place: an ACP that cannot start ends its run as one that could not start, and
says how to choose the command line. `Scripts/lampd-install.sh` installs the bridge into
`~/.local/lib/lampd/acp`, its npm hash checked against the pinned one (a lock that names another is
refused before anything is fetched, and `npm ci` checks every other package); when that fails, it
says so and how to run Claude on the command line. The Mac installs no part of lampd. `LAMPD_CLAUDE_ENGINE=cli` in lampd's own environment makes the
command line the machine's default (a run cannot set it). `lampd task acp` stands between the run and the bridge: the
bridge is given the very words the command line would have been given (a word it cannot take refuses
the run), runs the person's own `claude`, and its raw messages are printed as the command line prints
them, so usage, receipts, rate limits, the log and Stop read them unchanged. A message said now is
steered into the running turn; `lampd task cancel-turn` ends a turn and the run goes on. Every ask
for permission is refused, as the command line refuses it with nobody there; a mode the session says
that is not the one asked ends the run. A role that writes only in its folder is confined on ACP as on the command line,
with lampd, the bridge's package and node read only (theirs leaves ACP unconfined and asks for the
command line). A run's budget counts its sub-agents' spend on either engine: Claude Code writes them
beside the conversation the same way.

**Why.** Steering a turn, cancelling one, typed rate limits: what Paperclip's default lane has.
A tool the bridge's session has and `-p` has not (EnterPlanMode, ExitPlanMode, SendToProject,
SendToProjectContext) is taken away: nothing more on ACP than on the command line.

**Not built, by the owner's word (1 December).** Paperclip's approve-all for the asks of an ACP run:
they are refused, as on the command line. A warm agent kept between runs: Paperclip keeps none by
default either. The confinement of a role on ACP stays.

**Signal to revisit.** A bridge version that changes what `session/set_mode` takes, or a run refused
for a word of the command line that the bridge could have been given.

## D289 · A task that needs the person's review is not done without it

**Decided.** A task may say which of its outputs the person reviews (`lampd item require`, one to ten,
each with a key). A card of a review is a yes or no, or a verdict each, about a file or a commit at its
version, never the plan; `lampd` writes in it what is required, keeps it beside its sisters and lets no
word overtake it. One card waits for a key, ten for a task; the same card asked again under another key
is the one that waits. Work is not moved to done, by a run, a choice or an agent's resolve, while any is
wanting: missing, waiting, not approved, or stale because the file changed or the requirement did. An
agent may ask for a review and say it again; only the person changes or takes one away, and a task that
is done is opened again before it asks. Only the person's own verdict counts. A yes is never a
permission to publish.

**Why.** A task that needed the person's eye on its copy closed because the file was there.

**Signal to revisit.** Reviews asked and never given, holding work that is otherwise finished.

**Amended (3 December, the first-task journey).** Asked for and never put to the person, a review
held work in review that the person could neither approve nor close. A review the person must give
is now a way into review (A-M07) only once each thing it asks waits on a card of theirs; Paperclip
counts no requirement at all. The person's Approve and Close on work whose review is wanting are
refused in their words, each thing by its name, and Close never settles in the Inbox what the
engine keeps in review.

## D380 · A role that only checks

**Decided.** A role's settings in the sidecar may say `check: true` (E-M6). Such a role looks at
work said to be over and says what it found; it does no work itself. The team's files refuse
it as the director or the chart's head, with anybody reporting to it, as a starter task's
assignee or as a project's lead. An agent gives it no work; the person may hand it something
to look at. `role may --assign` is refused for it. The team as it travels says it (`check`).

**Why.** Paperclip's watchdog is a second agent with a fixed mandate that cannot approve or
wake itself. A role that also gave work would check its own.

## D381 · What a role that only checks may do: say and ask

**Decided.** By `lampd item` it may say (`say`, `note`), read, and ask the person with an item
of its own (`new --kind question|blocked`, under its own name, caused by nothing). It gives,
settles, takes back, reopens, joins, puts off, writes for another and declares gone nothing,
each refused with what it may do instead. Enforced at the write (`RoleAssignDesk.checkRefusal`),
not by its prompt, and before anything else of the item is looked at (`attach` too). Not `note`:
a director's note takes an item out of the director's digest, which is settling it. It is read
from the run's unit or conversation as D272 reads who asks; one written into the folder by hand
and not in teams.json is nobody's (D270).

**What holds today.** At this tip lampd starts no role but the director (lane work's `rolesRun`
is not merged), so these refusals have no run to hold yet: they hold for a run of the role once
lampd starts one, and for a conversation known as the role's. A conversation the person opens
by hand is not the role's, and is held only by what holds every agent. Which run is which role
is read from its cgroup's name, which a run can make for itself: a fence, until lane agents'
proof of a run (`RunScope.proved`, p-codex 3f6badf3) is given to `RoleAssignDesk.provedRun` at
the merge. With it, a run is the one its own processes prove; a unit named and not proved is
nobody's (`.stranger`), and is not taken for its conversation either.

## D382 · What wakes a role that only checks

**Decided.** The person's «Run now», or a wake asked of it and waiting in its ledger
(`team wake --trigger message`). No timer, no digest, no blocked item wakes it, and the team's
files refuse `wake: timer` on it. Nothing wakes it by itself while the watchdog's own switch
does not exist (A-M12). Its wake is told `TaskWatchdog.prompt` (lane run, p-run
`LampBoardCore/Watch/TaskWatchdog.swift`): lane work and run put the prompt in that wake,
reading `RoleSettings.check`; this lane gives the field and the refusals.

## D383 · Whether a role only checks is the person's, and a restore keeps it

**Decided.** `check` is a limit as a permission or a cap is (D270): changed on the disk with no
run, it is asked of the person (D271), and until they keep the change a role that only checked
still only checks; a restore keeps it as it is now, both ways — no role that
only checks becomes one that works by a restore, nor the other way.

## D384 · The watchdog's mandate, service and scope are not all here

**Decided.** A-M10 (the mandate's text and its renderer) is lane run's `TaskWatchdog`. A-M12 (the
service: one review item per watched work, the tick in the round and after each write, the
wake key) sits in the round and in the items' and tasks' writes: lane work's and run's, with the
role kind of D380 as its agent. A-M13 (scope at the write): what a role that only checks may
write is enforced here (D381); that it acts only inside the tree it watches needs the tree
(A-M11) and the service's own record (A-M12), and is theirs.

## D270 · A team's files have one door, what was read is what is changed, and it is the person's

**Decided.** `lampd` writes a team's files — `team apply`, a hire, `role write`, `role
remove`, a restore — through `TeamDesk` alone: one lock, the files read, compared with what
the writer read, checked as a team, written, and kept.

- A writer says what it read: the whole team's token (`team apply --expect`), each file's text
  (`base`), or one file's token (`role write --expect`, required for a file that is there).
  Another by now, nothing is written: exit 3. A token is under this machine's key.
- **Every change is kept**: who, when, from where, each file before and after, and what of
  which role changed (`team history`, `team diff`). Paperclip keeps the last content only; here
  each, and `team restore` puts back any of them, as one more change. The row is written before
  the files and finished after: a save cut short is whole or taken back.
- What somebody else changed on the disk is kept too, with nobody's name. What cannot be read —
  a folder too deep, a file or a folder closed, a link, a name that is no text — is one of the
  files, told by what it is: it stops nobody, and it is a change like any.
- **Nothing is lost.** What a save writes over or takes away is kept first, whole, beside the
  store (`team-kept`): text in the history, any other bytes and their mode as a file. What
  cannot be kept is not taken away, and a save that fails puts it all back; what it could not
  is said by its name, in the answer and in the history, where a save that came to nothing is
  shown as that. A name no program here can read is left as it is, and said.
- **A restore gives no role more than it has.** The sidecar it puts back keeps each role's
  permissions and cap, and the team's budget, as they are now; a role that comes back by it
  comes back denied. When that cannot be written, nothing is put back.
- **What is registered is what was asked.** A yes registers its role; a restore or a put-back,
  the roles that were roles by the person's word. A role written by hand into the folder is in
  no list, has no life, takes no work and is started by nobody: it is said, as nobody's.
- A change of the agent, of how it runs, of the permissions, of the machine or of the account
  sets a role being prepared, tried or started again back to the beginning of its phase. One
  that stands goes on.
- A role's cap in the team's settings, changed there, is the cap that holds from then
  (`RoleCaps`). A restore changes no cap and nothing of what a role may do.
- **An agent changes no file of a team that is there**, nor registers what it wrote by hand:
  not its own words, not another's, not a skill, a cap, a permission, an account, a director.
  Paperclip lets an agent edit a peer within its grants; here none is given (D232). An agent's
  `team apply` of the folder as it stands is refused while anything in it was written by hand
  and not kept by the person.

**A fence and a wall.** The verbs, and what they refuse an agent, are a fence: a program of the
same account can write the files, the store and `teams.json`, or speak to the service's socket.
Closed with the rest of `lampd`'s roads: `resume` (STOP and a project's stop), `mac-link`,
`v1-stdio --role action`, `devices add`. What is a wall is kept where a file of the team cannot
reach it: holds, caps in force, what a role may do, the history. What goes round the fence is
seen (D271).

**Why.** Two editors overwrote each other and nobody could say who had changed a role; an agent
could raise its own cap with one command.

**Discarded.** A guard on every Write and Edit of the team's folder: it holds in Claude Code
alone, and the person's own conversation edits these files at their word.

**Signal to revisit.** A change of a team that is in no history, or a save refused that nobody
else had touched.

## D271 · What a run changed of its team is asked of the person, and holds until they say

**Decided.** Each round looks at the teams' files. A change nobody saved, made while a run of
the team's was going, is one item: what changed, by which run as far as it is known, *Keep it*
or *Put it back as it was*. No default, no deadline, and no agent answers it. With no run going
it is the person's own editing: kept in the history, and not asked — but a change of what a
role may do or spend, of its agent, its machine, the account, the budget or who leads, which
is asked all the same, by nobody's name. A run is a run of the team's roles or any run whose
folder is the team's, below it or above it. Starter work under `projects/` is work, and is
not put back. The change is on the disk meanwhile, and is in force.

- Put back, a later change of a run's to the same files goes with it while it is still asked.
- **A limit:** what is changed and undone between two looks (two minutes) is not seen, nor is
  what a run read meanwhile. A run that is no run of the executor's — a conversation of an
  agent at the person's own terminal — is not told from the person. The team's page says it,
  with when the files were last looked at (`TeamLive.filesLookedAt`, `TeamLive.filesLimit`).
- What a save took away is kept open to the person (its folders u+rwx), and comes back with its
  own modes.

- Put back only while the files are as the run left them; changed since, the item opens again.

**Why.** Paperclip gives a run a copy and holds its edits aside. A role here works in the
project's own folder, so the edit is made before anybody can hold it.

**Signal to revisit.** A person asked about what they wrote themselves.

## D272 · Who may be given work, by whom, and why it waits

**Decided.** An item is given to a role that stands, works or is paused, under managers that
are there. Not to one that ended, waits for a yes, is no role, answers to one that ended, or
whose life cannot be read: refused to everybody, with what to do. One that is over, and those
it leaves with nobody to answer to, are not started either (`RoleGate`).

- **The person may give work to a role that is paused; an agent may not.** Nor hand work back
  to who handed it down while that is open; nor, in an org chart, give it to a role that is
  neither below it nor its manager, until the person says `--assign project` or names the
  roles; nor in another project.
- Seven of Paperclip's eleven switches of one role on another's items, on until the person
  turns one off (`role may --deny`), each refusal naming the setting. Four are not here: no
  agent configures a role, and an item's words have no mentions.
- Back to who wrote the item itself is an answer; back to who wrote what it is part of is a loop.
- Which role asks is read from the run's unit, then from its conversation, read below the
  outermost agent above it: what a command clears or changes of its own variables does not
  make it another. An agent that is in a conversation and is no role is held by what holds
  every agent, and by no switch; one in no run and no conversation that can be read is nobody,
  and does nothing to a role's items, nor writes one, nor proposes.
- A gift is read once, into a role of the item's project, `project#session` of a conversation
  of it that is known, or you; anything else is refused. A role's own conversation is the role:
  every rule is asked of it. Sent again to another is given to that one.
- `item gone` of a role that is there, or a conversation that is, and `item relink` of a role's
  conversation by another, are the person's: an agent does not take items by them. An item it writes says whose it is:
  a claim, not a gift. A fence, as D232's.
- **Given, it wakes the role once, or says why it waits** (`AssignmentWake`): the key is the
  item and the moment it was given. *The seam:* lane work wakes by that key, and looks again at
  what waits when the role goes on; `RoleAssignDesk.given` is the function. A hold nobody but a
  cap put is passed to the manager; the person's own is not.
- The page offers first the role it is suggested to, that handed it, or that last wrote in it,
  and none that takes no work.

**Why.** Work was given to names that nobody would ever start, and nobody said so.

**Signal to revisit.** A refusal the person has to work round by hand twice.

## D273 · A yes counts wherever it was said; words are what to change

**Decided.**

- **The person's yes to a role's own proposal, on its way to its director, makes the role.**
  The director filters what reaches the person; what the person has read and answered needs no
  filter, and an answer of theirs is never lost. Its director's own words of the same proposal
  are closed when the role is ready. No agent says that yes.
- **Words on a proposal are what to change** (`role revise`): neither a yes nor a no. Its
  proposer proposes it again, other words, as another item with what was asked beside it. The
  same words again are refused with what was asked. Paperclip replaces the payload of one
  approval; here an item never becomes other words than those the person read (D234).
- A proposal's answers and what is read of it are its own: no option and no description of its
  writer's takes their place.
- A role that may not propose does not under another's name or under none: whoever runs the verb
  is read as D272 says. A proposal is taken back by who wrote it, its role or its conversation;
  no agent marks one read, puts it off, gives it away, or speaks on it as a device.
- The team's files changed between their reading and the role's writing: nothing is written
  over, and the next round carries the yes.
- **The cap it was proposed with holds from the yes**, the person's, in the write that begins
  its life; a cap the person set before stays.
- What a yes does is the item's own steps, ticked by the machine alone. A yes cut short after
  its role was ready is found ready; one said not ready and made ready since by the person's
  retry is closed as ready. A draft is finished once, however many finish it at once.
- The person's own program is told of a role that became ready (`onHired` in `teams.json`), on
  standard input, once, with 30 seconds; what came of it is said by its exit code. Cut short
  while it was told, that what came of it is not known is said, and it is not told again.
- A team's account is a folder of the person's map (`team account`); one with none is said, and
  its roles run on the default account.

**Why.** A yes given on the item the person had in front of them made nothing; «yes, at half
the price» closed the proposal as a no; a cap agreed to was read by nobody.

**Signal to revisit.** A person who answers a proposal twice.

## D274 · A role is tried, drafted and copied before it is one, and taken off the books when it cost nothing

**Decided.** The person's, from any of `lampd role`'s verbs; no agent.

- `role test --draft -`: settings that are not saved, over the role's or the team's, kept
  nowhere; a key said for it is the test's alone, and only a variable that signs in is taken.
- `role draft`: a name and what is known so far, changed by what is said against its revision,
  tested, dropped, or finished: frozen, proposed by the person and said yes to at once, by the
  road every yes takes (D234). It is a row and no role: nothing holds it because nothing runs.
- `role duplicate` is a draft with a role's words and settings, and a name of its own.
- `role purge`: one that ended or was refused, is in no team, and spent nothing. Its spending
  is never taken away, so one that spent stays, ended. Its folder stays where it was moved.
- `terminate`, `purge`, `remove` and `team restore` want `--yes`.
- `role resume --project p --all`, and `roles_resume` on the Mac's link: every role the person
  paused goes on at once — a team added paused among them; a hold of a cap, STOP and the
  project's stop stay, and are said. The person's alone.
- What a screen shows of a role — its badge, what may be done and why not — is made by `lampd`
  and travels with the team. The screens wait for their mock; so does a chart in two dimensions
  (the approved mock is a tree).

**Why.** Closing a sheet lost the role being written, and a mistake in it was found by its
first wake.

**Signal to revisit.** A draft nobody finishes or drops for a month.

## D331 · An item is in one run's hands, and the engine keeps one lock where Paperclip keeps two

**Decided.** `work.run` is the one hold on an item: written in the transaction that asks, by a
compare-and-set on the row read in it; let go in the same write that ends the run. Paperclip's
checkout run and execution run are one here, so there is no second look after a lost update.
A hold whose run has ended, or is not there, is taken over by its own role and said so. Where
an item stands after its run is what its agent said (`in_review`, `blocked`, back to be done);
a run in which nothing worked gives it back by itself. What is *done* is the Registro's word
alone: a piece of work follows the item it is (`CheckoutDesk.follow`), so there is one truth.

**Why.** Two roles on one item, or one role twice, is work done twice and paid twice; two
places that say «done» end by saying two things.

**Signal to revisit.** Two runs that must share an item.

## D332 · Who works is the process, and no team's work reaches another's

**Decided.** `lampd work take|release|review|block` is a run's alone. Which run is told by the
processes above whoever asks (the one its exec recorded, by its number and its start) and by the
unit it is in; a program that shed both is in no run and takes nothing. Whose work an item is
(`assign`, `depends`, `part`) is the person's word, or that team's director's from its own run.
What waits for what, and what is part of what, stays within one project, and never in a ring.

**Why.** A word, a variable or a file is written by whoever wants to; a wake across teams by a
trigger an agent can write was twenty runs in seventy-three seconds.

**Signal to revisit.** The person's verbs signed by a device.

## D333 · lampd runs the roles of a team only behind a word of its own, off

**Decided.** `RoleSwitch` (`rolesRun` in the store): with it off, as it is, lampd starts a team's
director and nobody else, as before; the receipts of the other roles' wakes are written and
wait. No verb, no socket and no configuration writes the word.

**Why.** An update that began to start roles would be something automatic switched on by nobody.

**Signal to revisit.** The owner's yes, with retries' brakes in.

## D334 · A role has a session for each piece of work, and a change of what it was begun with begins another

**Decided.** A session's scope is the role, and the piece of work the run is about. What a run
begins with — agent, model, effort, permissions, instructions, skills, connections — is kept as
fingerprints of its parts (`runConfigs`), with its folder; the next run of that session compares
them, and a change begins a fresh one whose events and prompt say what changed and never with
which value. Moments, ids of a run, paths and tokens are no part of it. A session an older lampd
began has none, and goes on until it has: Paperclip begins every one of them again, which on an
update would pay for each role's whole context at once. Of what an agent keeps for itself
(Claude Code, Codex) nothing is rotated by a count; of the others at 200 runs, 2,000,000
of input or 72 hours, or as the person says (`lampd work session`). The person's own word — that
run's session, or a fresh one — comes before all of it, once.

**Why.** One session for all a role does mixes its work, and one that goes on after its model or
its permissions changed does what nobody configured any more.

**Signal to revisit.** A role with an environment of its own (E-E): it is a part by then.

## D335 · What lampd causes by itself is written, and kept until it may start anything by itself

**Decided.** A piece of work whose blockers ended, a parent whose parts ended, a waiter of one
that is stuck on the person: a wake each, written once for that state, by the look. While
`RetrySwitch` is off it is born held (`automatic_off`) and rides with whatever else starts the
role; the moment the word is on, it goes. A role's clock is not even claimed. The wakes of the
roles that are not directors wait as `roles_off` while `RoleSwitch` is off (D333).

**Why.** A cause forgotten because nothing starts yet is work lost on the day it may.

**Signal to revisit.** Retries on.

## D336 · Where a piece of work stands is written again by the write that ends each run

**Decided.** One text an item (`workSummaries`): what is asked, what the last run did or what it
failed at, the files it named, the next step. The next run reads it whatever its session, and so
does a fresh session that has no transcript behind it. What a provider said of a failure is one
line of it, as everything another wrote.

**Why.** A session is lost, rotated or another's; the work is not.

**Signal to revisit.** A page for it on the Mac and the phone (the screens' lanes).

## D337 · What the person said waits behind a run as their own, and «now» stops what runs as a message's

**Decided.** A message of the person's to a role is a wake of its own, and stays theirs until
a run has read it: `lampd work edit` from the version they read, `discard`, `order`, `now`. Taken
back, a run that was only for it is taken back with it; a run already started has it, and says so
(`message_already_started`). `now` puts it first and stops the turn that runs with the source
`queued_message`: what that turn had read is told again with the new words, in the run behind it,
and not by itself a second time (`interrupted`). Only the person touches these, from their own
hands (`WorkCaller.person`).

**Why.** «Stop, do Y» with a Stop and a new wake is two gestures, and the first loses what was read.

**Signal to revisit.** A screen for it on the Mac and the phone.

## D338 · Given to another, the first's run in line is over

**Decided.** When a piece of work changes hands, the run of the one it was taken from that has
not started is cancelled (`item_reassigned`), its wakes about it are nobody's, and the new one is
woken at once; one that runs is stopped as the reassignment's. A run about it of anybody else is
left alone. An item given on a screen (`given`) is the same assignment, once for each gift.

**Why.** Two roles on one thing is work done twice.

**Signal to revisit.** Two roles meant to share an item.

## D323 · A block is not lifted before the run that takes it up

Paperclip lifts a block when its sweep continues the task, and puts it back exactly — its
time, its unblock owner, that the owner was told — when admission refuses. Here the sweep asks
for a wake and changes nothing else: the checkout of the run that takes the item lifts it. A
refused continuation has nothing to put back, and a kill between the two leaves nothing half
done. `blocked_with_live_run` is therefore no absence: the run has it.

## D324 · A wait is a fact that was looked at

An item that says it is blocked on a question, an approval, a review, a limit, a cap or a stop
waits only while there is one: an open question of its role, a window that opens at a known
time, a cap that holds, a run the person stopped. With nothing behind it, it is an absence,
and says what it claimed. A credential is the exception: only the person has one, and the block
itself is the question.

## D325 · A run, or a wake, is a path for its own item

The run of a role used to cover every item of the role, and what the team's page judged was
not what the round judged. Both read `RecoveryDesk.facts`, item by item: the runs that had a
wake about it, that carry it out, or that hold it. What `lampd` wrote itself is a notice: it is
work only once it is given to somebody, so an absence never breeds another.

## D326 · Not sure is alive

A run that systemd calls gone is ended; its work is taken up again by itself only when its own
recorded process is dead too — another boot, a number nobody has, a number somebody else has.
Where that cannot be told, the item is left and said. A run past any end and with no proof is
asked of the person, once for the version of its row, by a card only `lampd` writes; «it has
stopped» goes on with it, unless it is seen alive.

## D327 · What a run's end asks for is looked at once, after it

Not in the end's own transaction: a process killed between the two leaves it whole for the next
look, and `recoveryRuns` makes it once. A run that fails for its own fault is continued once,
told what was cut and which of its actions have an outcome nobody knows; that one failing too is
one card — the failure's own — with the cause and the next step. While retries are off nothing is
asked for, and what would have been is written beside the run (D242).

## D328 · With no brake put, recovery takes nothing up

The cap over every automatic road together (E-T9) is lane A's. Recovery keeps none of its own:
`RecoveryDesk.allowance` is put by whoever has it, and until then it answers «not now» to the
sweep and to a run's end alike. A switch that is on by mistake starts nothing.

## D329 · A card lampd writes wakes nobody by itself

Verifier six, on a real systemd with the retries off: a director whose run failed with a 529
started again at 19, 34 and 38 minutes, each time woken by a card of lampd's own — «Nobody will
pick this up» about its item, then about the failure's own card — through `problem_broken` and
`problem_back`. D248 kept out only what the executor writes of a reader's own runs. Now every
card lampd wrote itself (an absence, a failure, a director not responding, a cap) is read with
the rest of the digest, and the wake it causes is automatic: born held `automatic_off` while
nothing starts by itself, let go only when the retries are on, and then counted with the
automatic starts. Only the person's act, or the person's words, starts a run for it.

**Amended (verifier seven, at a5df85ba).** Two roads still woke a director with the retries
off: lampd's capture wrote a director's own «PROBLEM: …» as a card with the author `agent`, and
its `problem_broken` started the director again at 17 minutes; a cap's, a park's and a
rejection's card were written under the worker's name. «lampd's own» was read from the author
word. It is now read from the road the card came in by (`RegistroDigest.lampdsRoads`: the
executor and its caps, an absence, recovery, the director's silence, a budget, what cannot be
read, and the capture's `block` and `net`), whatever author it names. The person's answer and
what they gave go at once. A role's own card (`lampd item new` from a role's run) still wakes
its director: the switch is about restarts, not the team's own conversation. Two brakes keep that
from being a retry by another door. A card never wakes the role that wrote it, and one about an
item whose newest run of that role failed or was cut short is kept with the rest while nothing
starts by itself. Every start a role's card causes is counted under the hour's cap (E-T9,
`work.card` at its launch), so a role that keeps writing cards to restart its director meets the
cap; the person's own word waiting behind such a run lets it go.

Considered and refused: holding every wake but the person's act, an agent's card too. It would
stop the team's own conversation while the retries are off: no director would read its roles'
cards until the person spoke. About forty-five cases across five lanes stood on that loop, and the
switch was never meant to stop it. Refused by the coordinator, 30 November.

## D370 · An agent's run is in a registered project's folder, on the account it was given

**Decided.** A spec an agent hands `lampd task start|run` or `agents test` names a folder that is a
registered project's (`lampd projects`, or a team's in `teams.json`) or under one, read with every link
followed, and that folder, not the one it named, is where the run goes. Never the home or above it, never
a place of the person's (`~/.config`, `~/.ssh`, `~/.claude`, `~/.local`, `~/.codex` and the like) or of the
machine's (`/etc`, `/tmp`, …), whatever project holds it. No `configDir`, Codex's or Claude's: another
account is the person's to ask. Never a repository's `.git`, where its hooks live. It is asked again,
links followed, at every launch of an agent's task, start, resume, retry or recovery, and the run goes in
the folder found then: a folder made a link after its first run is seen (verify3). Which folders are
projects is the person's to say: `projects attach` and `detach` from an agent are refused. The person's
own spec goes where it says, except into a protected place: no run of anybody's, the person's own task,
a director's wake, an agent's, is launched in a repository's `.git`, the home or above it, or in or around
the person's or lampd's own places, read where its links lead at that launch (verify3: a person's task,
and a director's folder, swapped for a link to ~/.ssh). Lane D's folder gate asks the same rule
(`SpecGate.protectedRefusal`) with its own check that a task's folder is the one its earlier run had.

**Why.** The run's folder is Codex's writable root: an agent chose `~/.config/lampd` or `~/.ssh` and was
let write there from inside the sandbox, and Claude was started on another account's folder (verify2,
29 November 2026).

## D371 · A disk that cannot hold a run is a wait of its own, never a failure

**Decided.** A run that ends because the machine's disk is full, read-only or over its quota (ENOSPC,
EROFS, EDQUOT, SQLite's «database or disk is full») goes in a retry lane of its own, `storage`: looked at
again every five minutes, six times, while retries are on, and none of it spends the failure budget or
gives any back; then it is said once, as every lane's end is. The hour's and the machine's brakes count
it as a repair (T9, R19). It is read before E-T7's list, where a full disk was «not tried again»: a start
too long (E2BIG) stays there. A lane lampd does not know, written by a later one, is read as one that
counts nothing; an older lampd than this one fails on a row that says `storage`: a store is not read
by an older lampd (its backups are).

**Why.** Paperclip waits out a storage outage in its own lane, uncharged; ours had none, and a full disk
was the same as a payload too large.

**Signal to revisit.** Six looks that are not enough for a disk the person empties by hand.

## D224 · A role's block ends where YAML ends it, and a save must read back as the sheet

**Decided** (29 November 2026). Writing a team over its files (D223) cuts the sidecar and the
headers where YAML cuts them: a block is every line deeper than its key. A blank line or a
comment no deeper than the keys stays with the block it stands inside — a deeper line follows
it — and otherwise between two keys, where it is kept. Then a second wall: before anything is
written, the files are read back as the engine reads them, and every role, setting, report,
the shape, the account and the budget must be what the sheet says, the roles nobody edited
included. Otherwise nothing is written, and the sheet says which role would have changed.

**Why.** The merge ended a block at a blank line or a comment at the margin. Taking a role off
removed its lines down to that point, and the rest — `permissions: skip`, a cap — stayed under
the role above it, most often the manager; the team still checked and nothing was said. Found
by the third verifier on 29 November 2026.

**Measured.** A thousand teams written in every way the format allows, changed by the sheets:
with the earlier cut, 96 read back otherwise (each refused by the wall); with this one, none.

**The refusal's words** are the sheet's: the label and the value it shows (*Permissions: Skip
permissions*, *Cap: 4242 tokens a week*), the role's name, which role would be lost or gained,
and what to do: change it back on the sheet, or edit the file by hand. *Nothing was written*
is said only after a press; the list under the sheet says what would happen. A consult role
runs no tools: it has no permissions in the team, whatever was asked, and the sheets do not
offer them.

**Known, not changed.** Files the reader cannot open are refused before any save, as
they were: a flow map (`qa: {permissions: skip}`), a quoted key, a `---` inside the sidecar, a
comment after a value. A sidecar indented by two spaces everywhere reads as nothing, so every
save of it is refused.

**Signal to revisit:** a save refused that the person did not expect; a YAML form the reader
takes and the cut does not (a flow map over lines, a multi-line string with a key's indent).

## D225 · A schedule follows the clock on the wall, and runs once a day it is due

**Decided.** A cron with an hour of its own follows the clock on the wall. An hour the clocks
skip runs once, as soon as they have jumped; an hour that comes twice runs the first time
only. A cron on every hour follows elapsed time: it runs in both, and adds nothing for the
one skipped. A day of the month and a weekday both restricted are joined with «or», as cron
does. A zone is a name of the zone database, never an abbreviation. Ticks missed while
nothing ran are skipped unless the schedule asks for each, and then at most 25 run.

**Why.** Paperclip tries every minute: a daily run at 02:30 is lost one night in spring and
comes twice one night in autumn, and its server joins the two days with «and» while its own
preview says «or». A preview that is not what happens is worse than none.

**Signal to revisit.** Somebody who wants the second of the two hours.

## D226 · A file an agent can write grants nothing

**Decided.** What a team's folder says of permissions, tokens, accounts and skills is what the
team asks for. What it has is in `lampd`'s own state, written by the person's yes. Enforced:

- **No run reads the folder.** A gate of `check-docs.sh` fails when a file of `lampd` or of the
  Registro that is not one of those that check, show or write a team's folder reads it, or
  when anything takes a setting of a role from it. Today nothing does; the day somebody does,
  the answer is `lampd`'s state, not one more name in the gate's list.
- **A skill is judged by what is allowed.** Refused by `lampd team check` and `apply`, and by
  everything that keeps one: a header with a key that is not in a short list (what sets tools,
  hooks, a mode, a model, servers or the environment is said for what it is), or that is not
  plain keys, one a line, each once; a file outside a few folders and kinds, hidden, or that an
  agent reads by its name; another skill inside; a command run while the skill is read
  (`` !` ``); a reference to a file outside it. A package from outside with a script, harmless
  or not, is refused by what its own header says of its source.
- **An address is judged as bytes**, however it is written, and only what is given out on the
  internet is taken; a name must be one anybody may have. When something is fetched, every
  address the name resolves to is judged again, and git is held to the one that was.
- **The person's verbs.** `lampd guard` refuses an agent `lampd team apply`, `team install`,
  `team inputs --set`, and every `lampd skill` verb that keeps, changes or gives a skill.
- A secret has no default in a file, and a variable whose name says it is a secret is one
  whatever the file says. A link in a catalog is refused, even to a file inside it. An outside
  source is pinned by a whole commit or a hash, not by forty letters in an address, and a
  bundled team takes no other.

**Why.** The team's folder is the project's: the agents write there all day. The first audit
read only the keys it knew how to read, and `? allowed-tools` walked past it.

**Signal to revisit.** A run whose caps came from a file in its own folder; a skill people
really use refused for its header.

## D227 · A skill a team cites exists, or the team is refused

**Decided.** LampBoard carries the seven skills its templates cite, as text in the program,
adapted from Paperclip's catalog to `lampd`'s commands. `lampd team check` and `apply` refuse a
role that cites a skill that is neither the team's own, nor carried, nor kept by `lampd`. Where
it is not known which skills there are (the Mac reading a folder), nothing is said.

A schedule's edit changes what its sheet shows and nothing else; a declaration says only what
is not the default; a declared variable wins over a built-in of its name, as in Paperclip. A
number is read as one only when it is written back the same, so `007`, `1.0` and a commit of
digits stay texts. The YAML reader goes by unicode scalar and looks at each line once; a file
over a megabyte is said and not read.

**Why.** Four of the five templates cited skills that existed nowhere, and nothing said so. An
unclosed bracket over two thousand lines held `lampd team check` for forty-eight seconds.

**Signal to revisit.** A team on somebody's disk refused for a skill Claude Code has and
`lampd` does not know.

## D228 · What a person keeps is in `lampd`'s state; what travels carries no value

**Decided.** `lampd skill` keeps skills under its own state: the shelf, and every version's
files by their hash, written once. An origin is read and never written; an update is asked for,
looked at like the first time, and a hard stop at the origin does not come in with it. Only what
was made here, or copied, is edited and renamed; a role that has it follows its new name; it is
not removed while a role has it. A project's own skills are looked for in a few folders, and no
link is followed. From a repository, one commit is fetched into a bare repository of its own and
read blob by blob: nothing is checked out, nothing is run. A zip is read whole or refused.

A team's values are asked by name, set all or none in the project's `.env`, where git does not
look, and never shown. A team exported is its files with every value turned into a declaration
and its account left out; one installed is checked before a file is written, may not run a
command, skip permissions or bring a script, and is not applied until the person says so.

What a role was given is kept and is not given to any run yet: `lampd skill assign` says so.

**Why.** The project's folder is written by agents all day (D226), and a skill is text they obey.

**Signal to revisit.** A skill somebody needs that its header or a file keeps out.

## D229 · A routine's firing is received, and starts nothing

**Decided.** `lampd routine` writes the routines, their schedules and their runs in the engine's
store. The tick claims a schedule by compare-and-set on its next moment and receives a run for
each tick, in one transaction; who lost writes nothing. A run keeps its words, its values and the
names of its environment, never a value. Stopped, the tick is claimed, its run is skipped and
nothing is replayed. No timer looks: `lampd routine tick` is asked by hand, and no item, wake or
task comes of a run until the admission of lane 2 carries it out (`RoutineDesk.Dispatch`).

**Why.** The first thing that starts by itself ships together with its brakes.

**Signal to revisit.** The brakes are in.

## D295 · Recurring work in the Hub draws what the engine holds, and is off until a person turns it on

**Decided.** The Hub's Recurring pages (the approved mock 6, its link at the foot of the column)
read `NodeToMac.routines` and ask with `MacToNode.routine`, which `lampd mac-link` does through
the same `RoutineDesk` as `lampd routine`, with no right more, and answers by the question's own
name. `RoutinesWire.can` is the list of what that machine's `lampd` does: a control whose verb is
not in it is drawn off and says why; the lane that writes the verb adds it to `RoutineLink.can`.
What is made from the Mac is made paused. A run asked for is received: it is called running only
when its item exists (`item_created`). While no timer looks at the times, the list and the page
say that nothing starts by itself.

A machine that is silent about recurring work is not an empty list, and a store that cannot be
read is not one either. A question unanswered for eight seconds is said as unanswered, never as
done. «Pause all» is the machine's own, which remembers which it paused: «Resume all» turns on those
alone. An edit is one change of words and time against the revision that was read (D301). Only the
person asks from the Mac: `lampd mac-link` changes something only with a login of the person's
above it (D307), which the Mac's ssh is; an agent's own reads and changes nothing. The same holds
for the skills (D296) and a team installed over ssh. A key made anew
is shown once, and no list carries one. The clock's switch (D300) is not on these pages.

**Why.** Engines were once reported done that nothing called, and screens that nothing answered.

**Signal to revisit.** The timer is on.

## D296 · A machine's skills are read and changed from the Hub by `lampd skill`'s own functions

**Decided.** `NodeToMac.skills` carries the shelf's list, never a text; `MacToNode.skill` asks, and
`SkillLink` does it through the functions and the checks of `lampd skill`, answered by the
question's own name. No word of a question may read as an option; a folder of the machine is
reached by looking in a project, never by its path, and an address is read only when a person asks,
apart from the link's beats. A skill is looked at (`look`, `SkillAudit`) before it can be added, and
what stops it stops it there. A carried or fetched skill's text is changed in a copy. Opening a page
asks the network nothing: an origin in a repository is compared only on the person's press.

**Why.** A skill is text that agents obey (D228).

**Signal to revisit.** Versions are kept on a role (T-S05), a skill is tried (T-S14), a run is given
its skills (T-S10).

## D297 · New project asks how to start, and says which ways are not there yet

**Decided.** The sheet is the approved mock's: what it is (with a goal, written in CLAUDE.md where
the project page reads it), who runs it, and four ways to start. «Talk it through» and «Give it one
task» are drawn and off, with why: nothing in the engine carries an interview or a first task, and a
conversation that pretends to is not shown. «Take a ready-made team» looks first and writes after;
«Start empty» is as before, and what the old sheet had is under «More». A team is not added to a
project that has one until the engine merges them (T-F17, T-F23). The person's own templates are
folders of this Mac, written by `TeamExport` and judged each time they are read.

**Why.** The owner approved the four ways; a control with no effect does not exist.

**Signal to revisit.** The interview is carried (T-O03 to T-O13).

## D300 · Nothing of a routine starts by itself until the person turns it on

**Decided.** One switch for a machine, in `lampd`'s own state, off from the start: `lampd routine
clock on`. Off, `lampd`'s round does not look at a schedule, claims nothing and makes nothing; a
call from outside is written down as skipped and its sender is told that nothing started. Turned
on, every schedule goes on from that moment: what passed while it was off is not made up. Only
the person turns it, and only the person makes a routine, a schedule, an address, a role's timer;
who asks is read from the process (`RoutineAsker`), beside what the guard reads on the line. A
role may look, say what a standing check came to, offer once to repeat its task, and change the
words and the time of a routine that is its own, in one change with the line that takes it back.

On, with nobody to carry a run out, it is received and waits, and the page says so.

**Why.** The first thing that starts by itself ships with its brakes (D229); and a line of the
shell can be written in more ways than a pattern reads.

**Signal to revisit.** Lane 2's `WakeAsker` is here: it takes `RoutineAsker`'s place.

## D301 · A routine's changes are kept, its triggers are put away and never deleted

**Decided.** Every real change of a routine and of its triggers is one revision, with no secret in
it; an edit says the revision it was made from and an older one is refused; bringing one back
writes a new one and leaves the runs. A trigger that is removed is put away: Undo brings it back
and it goes on from now. A call from outside that comes back by an older revision has another
address and another key, shown once. A key is a file of `lampd`'s state that the account alone
reads, never a row.

**Why.** Theirs deletes the row and keeps the history apart; here one person asks «what was it».

**Signal to revisit.** Keys move to the system's credentials.

## D302 · A clock that went back does not stop a schedule

**Decided.** When a schedule last fired more than a minute after now, the machine's clock had been
ahead: what it waits for is worked out again from now. A moment a trigger had is one run for ever,
so nothing runs twice.

**Why.** A machine that started with a wrong clock would otherwise be silent until that clock's
year came. Theirs waits.

**Signal to revisit.** A schedule that ran twice, or not at all, around a change of the clock.

## D303 · A package from outside is judged by its letters

**Decided.** A path in an archive, a skill or a team is composed letters, digits and a few signs,
parted at the slash itself: no mark on a slash hides a `..`, no line break makes two files of one.
A command run while a skill is read is looked for in the bytes. A script is one by its ending,
wherever it lies. However a header says where it comes from it is from outside, and what nobody
here knows is a repository, pinned or refused; a carried skill's key is its own bytes' or
nobody's. A team's own skills are audited, body and files, by `team check`, `apply` and `install`;
a team from outside brings words alone, writes over nothing and through no link.

**Why.** The verifiers' reproductions on S06, F22, F28 and F30.

**Signal to revisit.** A package a person needs that this keeps out.

## D304 · Installing a team is a plan first, and it merges

**Decided.** `lampd team preview` works out the whole of it before a file is written: each role,
project and task with what it becomes here (made, renamed, skipped, used), the skills asked for,
the routines, the values it needs, and everything wrong. `install` writes that plan. Into a folder
that has a team the roles come beside the ones there, under `--under` or its head, renamed when
the name is taken; nothing there is written over (D306). `TEAM.md` and the account stay the folder's. A carried team
asks for what the program's own asks for; one from outside may not name a command, skip
permissions, replace a role, or set where, how or as whom its work runs. Its recurring tasks
become routines when it is applied, paused if nobody does them, if its file says so, or if the
person asked. A role's own install is a request to the person with the plan and the line that does
it.

A package with no file of ours is a chart when its roles report to one another, flat when not.

**Why.** Theirs. The old `install` refused a folder with a team and made no recurring work.

**Signal to revisit.** A role has a life of its own (lane 3): installed paused, it is held there too.

## D305 · Nothing is made of a first task before the person's yes

**Decided.** `lampd interview` keeps a first task's plan, its proposals and the decisions in lampd's
state. The run of that task, told by its own unit, is refused what makes work (`task run`, `team
apply`, `install` and `wake`, `routine new`, a skill) until the latest proposal has the person's
yes: by their hand, or by a message of theirs on that task, after it was asked, that a run of the
task brings. A plan is told by the hash of its words; other words need another yes, and a yes to a
later piece of work stands in for none. What was chosen of the plan is all that is approved. A
child never waits for the first task. A run of another task is not held, whatever its words say.

**Why.** Theirs. «Proposing a team is not hiring it» was a sentence on a screen.

**Signal to revisit.** The person's message is signed (the identity piece): until then it is told
by who wrote it in the Registro.

## D306 · What comes from outside is added, never written over

**Decided.** An install writes new files only, all or none, each listed in the plan and of a closed
list of kinds: the team's two files, words (`.md`) of its roles and projects, and skills as the
audit has them. Nothing hidden, no hooks, no servers, no settings, no file a program reads by its
name. The settings of a team that is there stay as they are: what a role that joins asked for is
said, and the person writes it. The values a team needs go at the end of `.env`; a name with a
value there is changed by the person. A skill's text is looked at as it is, composed, and without
its marks; what cannot be read is refused, save a picture's kind.

**Why.** A zip wrote hooks and servers and a person's role was written over; a `.env` with Windows
line ends lost its values; a mark on a sign hid a command.

**Signal to revisit.** A role's settings can be changed by a verb of the person's: an install may
then offer them one by one.

## D307 · The person is shown, not assumed

**Decided.** A verb of the person's (`routine clock on` and the other routine verbs of D300,
`team install`, `skill add` and its kin, `interview open`, `grant set|revoke`, `task say`) asks who
runs it from the processes above it, and what cannot be shown to be the person is an agent. An
agent's variable or program anywhere above, a role's unit, a user namespace or a cgroup namespace
of its own, a `/proc` that cannot be read: an agent. Above it there must be a door of the person's,
a login or a terminal whose program is the system's (root's, written by nobody else); a login from
this same machine is no door, nor is a tmux or zellij server. `routine tick` is nobody's in
particular: with the clock off it receives nothing and moves no trigger, and on it does what the
clock does. A team from outside brings a closed list of files: its two, each role's `AGENTS.md`,
each project's `PROJECT.md` and its tasks' `TASK.md`, and skills as the audit has them; a folder
on the way that is a link stops the write.

**Why.** Verifier three became the person with `env -u CLAUDECODE`, `env -i`, `setsid` and
`unshare`; a hand-run tick moved what was due with the clock off; `CLAUDE.local.md` and
`AGENTS.override.md` came in a team's folder.

**Signal to revisit.** Lane 2's `Caller` asks for the door too: `RoutineAsker` then is it. The person
working in tmux or zellij on the machine itself is refused and told to use a terminal or the Inbox:
if that is too much, a door the person names in lampd's own state.

**Corrected, 30 Nov.** A terminal window is no door: an agent can open one and run in it before the
person sees it (lane agents). The doors are a login over the network (sshd, tailscaled) from
another machine, and the console's `login`. `folder set|remove` join the person's verbs.

**Corrected again, 30 Nov.** A door is the system's own program called as its file is, and it runs
as root: a link named sshd to another program, or an sshd the account started itself, is none
(verifier three). A login from any of this machine's own addresses is from here.

## D308 · A first task is started and talked through by the person, on the record

**Decided.** `lampd interview start` is the person's: it makes the chief's first task, a
conversation of the Registro owned by the chief, an interview in lampd's state, and asks the
executor for its run with the brief and the person's words; where there is no executor, it says
the run waits. The role asks its questions once, in one go, with their options (`ask`); the person
answers each with one of them, or skips them, and that answer is their message on the task, which
is what the role reads and the gate counts. A proposal's rows say what each is. The person's yes
is for the latest version and what they chose of it; a change is a no with their words; later
puts it aside. The stage is worked out from those facts and written by nobody. The same verbs come
over the Mac's link as `InterviewAction`, and each asks who sent it (D307).

**Why.** Mock 7: the conversation that makes a project, and nothing made before the person's yes.

**Signal to revisit.** The progress of what is made after a yes ("making") is told by the run's
own items once the run carries them out (lane work).

## D298 · A project's first conversation is the machine's, and the Hub only shows it and asks

**Decided.** «Talk it through» and «Give it one task» are on for a project on a machine: the Hub
makes the project with one lead role, then asks its `lampd` to start the first task (D308) over the
Mac's link (`MacToNode.interview`), and opens the conversation. Its stage, questions and proposal
are read again every four seconds while the page is open, and are the machine's alone: the Hub
keeps only the person's own lines, as they were sent. A yes is for the version that was read; an
older one is refused in the machine's words. On this Mac, which keeps no first conversation, the two
doors are off with why. What the chief made after a yes is not listed here yet.

**Why.** The owner approved the four ways (c6); a conversation that pretends is worse than none.

**Signal to revisit.** The engine says what was made, or the chief's run is seen end to end.

## D299 · Stop on a recurring run is the run's task stopped, and nothing is drawn as stopped before the machine says so

**Decided.** «Stop» on a run going now sends the person's Stop of the run's task over the Mac's link
(`MacToNode.stop`, lane run's D334) and waits for `NodeToMac.stopped`. «Stopped» (and «it had not
started») shows the mock's toast; «stopping» shows the machine's own sentence, and the run stays drawn
as going; a refusal, or silence for eight seconds, is said on the page in the machine's words. The
button is on only where the machine's recurring work lists `stop` in what it does, which `lampd`
says only where it can stop a run (`RoutineLink.stops`), and only while the run has a task.

**Why.** A Stop that draws a run gone while its process still works is worse than no button.

**Signal to revisit.** The machine says a stopped run's end on the routine's own history.

## D290 · The Hub's team pages ask over the Mac's link, and an act is the person's by who runs the process

**Decided.** `MacToNode.crew` carries one ask with an id; `NodeToMac.crew` its answer, with the
same id. Reads come from the store, the Registro and the runs' own word (`CrewRead`); each act is
a verb the engine already has (`CrewDesk`): nothing is done there that `lampd role`, `task`,
`team` and `budget` do not do.

- An act is refused when an agent is above the process that carries it (`Caller`), whatever the
  line says of itself; the link itself is refused to one before. The role verbs of `TeamAction`
  are read the same way, where they had been the person's by their road.
- A field an ask has and this `lampd` does not know is not taken as less: nothing is done.
- An answer runs apart from the beats, and lines are written one at a time.
- The Mac waits a bounded time for an answer. None in time is said as not answered, the last
  reading stays with its hour, and nothing is shown as done. An older `lampd` answers nothing:
  that too is said.
- An ask about a run, a task, a message or a draft is of its own project and role.

**Why.** The pages needed thirty reads and verbs; thirty fields on the link would have been
thirty rights to check.

**Signal to revisit.** The Mac's lines signed as the iPhone's are.

## D291 · A role's page says what the engine says, and no more

**Decided.** The approved mock 4, copied, with these differences, each for want of an effect:

- «Send now», «Up» and «Edit» on a message, «Log in on lab», «Checks again», «Finished work is
  checked by», «Runs at the same time», «Where it may write», «Model», the automatic brake's
  note and «Clear the error» are not drawn: no verb of this base does them.
- «Restore» and «Put it back» were drawn off while a restore took away files that are not text
  (p-roles 7da5b8b5). With p-roles deb916bb they go: «Restore» puts back, as a new change, each
  file of this role that the change touched, one at a time, so no other role's file moves (the
  sidecar goes whole: what roles may do and spend stays as it is now, D270); the first refused
  stops the rest and says how many went. «Put it back» answers the change's question with
  `restore`, as the Inbox does. What a restore takes away is kept, and comes back whole with
  the change that had it. Under the list: when the files were last looked at, and what that
  look cannot see.
- «Not tested yet» is a state the mock has not: a role's test is the person's yes (D230), so one
  that waits for it is not «being tested».
- A role taken out leaves its reports to its boss, as the team's files do: they are not left with
  none.
- A draft is saved on its machine, where the engine keeps it (D274), and not on the Mac.
- Pausing a role that works asks first, because it stops the run; Stop is one press (choice 5).
- «Run now» and «Give it a task» are offered for the roles `lampd` runs: a word nobody would read
  is not taken.

**Why.** A control without an effect is a lie the person finds at the worst time.

**Signal to revisit.** Each of those verbs as it lands: `integrazione.md` names the caller.

## D292 · What the Mac writes to a team says what it was made from

**Decided.** `TeamApplyWire` and the pages' saves carry the files as they were read; a file changed
since is refused by `TeamDesk`, or, for a team on this Mac, by the same comparison here. A file's
save carries its token. The page says it, keeps what was typed, and offers theirs or mine.

**Why.** The second of two writes won, and the first was nobody's (T-L21).

## D293 · Usage is every machine's, asked when it is looked at

**Decided.** `MacToNode.spend`, as D290. Each machine keeps its own ledger and caps; the page adds
them, with what is missing of each, and says which did not answer. The figures are read again
every half minute while the page is open; the link at the column's foot moves when a machine says
its teams again, never at a tick. It is red only when a cap has stopped something and waits
(choice 2). A raise under what was spent is refused on the page and by the machine.

- What an account's limits are comes from the panel's own reading; what went through it, from the
  machines' ledgers.
- «Other costs», «Put away» and the Undo of «Keep it paused» are not drawn: the engine keeps
  neither of them.

**Signal to revisit.** A machine whose ledger takes more than a second to sum.

## D294 · Several lamps of a role are not a session's

**Decided.** A role has five lamps a session has not: being prepared (blue), paused (a blue ring),
not working (red), proposed (a dashed ring), leaving or a draft (a dotted one). They are drawn on
the team's chart and on a role's page, and nowhere a session is.

**Why.** A paused role shown resting was asked why it did nothing.

## D410 · Work is tried again by itself on the person's word, and only where every brake is built

Proposed by the recover lane (agent), 1 December 2026, for the alpha; the owner ratifies. It takes up
D242's «no verb writes the word» and leaves the rest of D242, and D328, as they are.

**Decided.**
- `lampd retries on|off` writes `automaticRetries` in lampd's store. It is the person's word alone:
  refused to an agent (`PersonOnly`), written by no configuration, no update and no round. Off as it
  comes. `lampd retries` says the word, whether it acts, and the runs that count down to their retry.
- The word acts only where every brake of `RetrySwitch.built` is in this lampd; the verb names those
  that are not. The five are declared built here, each with its cases: the hour of a piece of work
  (E-T9) and the machine's minute (E-R19) at every automatic start, how many at once (E-Q3), the
  budget before every start (E-B1), and STOP, all or a project's, which holds a retry that counts
  down until it is lifted. The wake lane kept D242 for retries (D404), so this lane declares them.
- With it on: the retry lanes (E-T1…T18), recovery's continuations (E-R4…R22), the handoff after a
  run that ended well and left its work in progress (E-R16, A-M08) with its repair ladder (E-R18),
  and the monitors' wakes (E-M4) go by themselves. With it off, all of them are written, held, and
  wait for the person, as in 3.0.
- Whatever the word: a run the machine's shutdown cuts is stamped `server_shutdown_interrupted`
  (E-R12); a process lost on another boot goes on in the restart lane, uncharged, and one lost on
  the same boot is a failure, charged. A quiet run whose own role closed its work while it ran is
  folded as ended well (E-M3). Monitors are swept at every look, never on work that is over.

**Why.** The rehearsal is the acceptance test: a night of failed runs must not sit waiting for the
owner (1 December). In 3.0 nothing wrote the word, so nothing automatic ever ran (audit of 3.0.0,
fact 3).

**Signal to revisit.** A night that spends more than its caps say, or a lane that starts the same
failing run more than six times in an hour.

## D420 · Agents may put away the person's cards, under the person's word

Decided by the owner, in the owner's own words, on 1 December 2026: agents must be able to archive,
or the owner ends up buried under cards of problems already solved. Not proposed by an agent.
It takes the place of D368, whose text stays.

**Decided.**
- An agent puts away a card of the person's with `lampd item tidy archive --item id --reason <why>`,
  and brings one back with `item tidy restore`. A card put away says who (`agent:project/role`, or a
  conversation), in which run, why, and by which road; the Mac shows it under Archived with its way
  back. It comes back by itself when it changes, and then no agent's name stays on it.
- The person's policy decides it, as Paperclip's: open (the default, theirs), an allowlist of
  `project/role`, or disabled. It is kept in lampd's store, said by `lampd item tidy policy` and by
  the Archived page of the Mac. Setting it is the person's alone (`PersonOnly`, and the Mac's own
  link); a name that is no role of a team here is refused. Every refusal is typed:
  `inbox_management_disabled`, `inbox_agent_not_allowed` (an allowlist without it, or an agent that
  nothing names, as their low-trust one), and for the card itself `inbox_card_not_open`,
  `inbox_card_already_archived`, `inbox_card_kept_by_person` (the person said keep),
  `inbox_card_of_another_project` (a run puts away its own project's).
- An agent may also propose up to fifty cards of one project, each with its reason
  (`lampd item tidy propose`). The proposal is a decision whose one effect, `archive_cards`, names
  them; its signed snapshot pins each card's fingerprint and its last activity. The person ticks
  which go, card by card; only cards that were proposed can be left out
  (`archive_selection_not_offered`). Chosen, the ticked ones are put away in one write, or, when any
  card of the set moved, none (`archive_proposal_stale`, naming which). The proposer's authority is
  read again at that moment (its role still in its team), and what came of it is told to the agent.
  Cards the person left out of an earlier proposal start unticked.
  A proposal is allowed under every policy, «Never» included: it puts nothing away by itself, and
  the person decides (the coordinator's word, 1 December 2026).
- `lampd item tidy candidates` is the gardening scan of the agents' skill: each open card in one
  bucket. A (its task is closed, its problem fixed) and B (nothing for sixty days) start ticked; C
  (quiet, with tasks waiting on it) is offered unticked; D is kept: what only the person can do, a
  deadline to come, a problem still there, a card kept, recent activity, and whatever could not be
  read.
- Work the person completes leaves their Inbox as theirs; work an agent completes is listed Without
  you, where the person sees it, and nothing is put away for them.

**Why.** Cards of problems an agent already solved stay in front of the person until the person
clears them one by one. A card put away is not decided and not closed: it says who and why, has its
way back, and returns when it changes, so the Inbox stays the person's to trust.

## D411 · A project's setup and services, and a role's home, as Paperclip has them, off until the person lets them

Decided by the owner, 1 December 2026, for the alpha. It supersedes the part of D344 that left E-K6,
E-K7 and E-T17 out; written by the workspace lane.

**Decided.**
- A project declares in its folder, `.lampboard/workspace.json`, the commands that make it ready
  (`provision`), those that undo it (`teardown`), the services a run reaches (a command, a port lampd
  gives or one it names, a health check: HTTP, TCP or none), and whether its roles have a home
  (`agentHome`). Nothing of it runs until the person lets that very file: `lampd workspace allow
  --project <p>`, or the team page's Setup box. The person's word is a row of lampd's store sealed by
  lampd, as a grant is (D262, D395); `lampd workspace off` takes it back. An agent's `allow` or `off`
  is refused, and the try is itself a fault.
- **These commands are code.** They run only as the person let them: the file is compared with what
  was let at every run, and a file changed since (by an agent or anybody), gone, or a row without its
  seal, runs nothing, and neither does the run: it ends unstarted with its cause, and the fault is red.
  They run under the role's grant and confinement: each is started as the run's own process would be,
  through the same wrappers (its folder, bubblewrap when it confines, lampd's secrets out of sight),
  with lampd's own variables and the parent's credentials taken out. A granted role where bubblewrap
  cannot be used is not started, and nothing of its setup runs: never unconfined.
- Around a role's run: the provision commands, then each service on a loopback port leased in lampd's
  store, checked until it answers (30 s, 90 s for a dev server, or what it says); the run is told
  where each is (`LAMPBOARD_SERVICE_<NAME>_URL`) and its words say so. At its end, before its end is
  written: every service stopped whole (its group and every process that carries its mark), proven
  gone, the teardown commands, every port given back and proven free. **Nothing is left running**:
  Paperclip's shared and reused services are not taken.
- Every command and service is a line of `workspaceOps`, with its output's tail, secrets out first.
  After a crash, the sweep of every look stops what a run that is gone left, gives its ports back,
  and says each. lampd stops only what is provably the run's: its process groups, what carries its
  mark, what is in its own systemd unit. A service that slipped out of all three (its own session, no
  mark, outside a unit) is said red and never killed. **Red**, on `lampd workspace show` and the team page: an agent changing the setup, a
  setup that failed or did not come up, a service left running after its run, a port that leaked.
- A role's home (E-K6), when the setup gives one: `$AGENT_HOME`, a folder of lampd's own with a
  working copy of `agents/<role>/` for each run, under a lock; what the run changes there is saved
  back at its end as a revision of the team's files (`TeamDesk`, by the role, from its run). A file
  somebody changed meanwhile is never written over: the copy is kept aside, and that is red. A copy a
  crashed run left is saved back by the next, first.
- A home another run still holds (E-T17): a queued run is put off 5 to 15 seconds, at most thirty
  times, uncharged, then ended with `agent_directory_busy`; a run that has its claim waits in its own
  process for up to thirty seconds.
- Not taken: Paperclip's login handoff (a signed ticket into a Paperclip instance that is itself a
  workspace's dev server): LampBoard has no sign-in of its own to hand over. The URL of each service
  is what the person and the run are given.

**Why.** The owner wants the alpha with every Paperclip feature agreed; a team that builds a product needs
its dev server up while it works, and gone after. The owner was told these commands are code: hence the
person's word, the run's own confinement, and nothing left behind.

**Signal to revisit.** A service a run needs between runs (a database that takes minutes to come up),
asked for twice: then Paperclip's shared services, with their idle stop, are the next step.

## D422 · A liveness finding is the person's at once; a silent run is a signal, not a card

Proposed by the recover lane (agent), 1 December 2026, agreed by the coordinator for the alpha; the
owner ratifies. It narrows G6's director window for one kind of card, and leaves G6 otherwise.

**Decided.**
- «Blocked with nobody to move it» (E-R13, E-R14) is found, not suspected: it is never «being
  checked», and it is in the person's Inbox, Broken, as soon as the walk finds it, whoever it names.
  G6's thirty minutes for the director do not apply to this card kind alone. It names its first
  candidate, and wakes nobody (a blocker that is nobody's names nobody: it is the person's to give).
- A run that writes nothing (A-M16) is suspicious at five minutes and critical at fifteen, on the
  role page and the run row, with Wait, Not a problem and Stop it. No card, no decision in the Inbox.

**Why.** Paperclip lists a liveness finding in the board's inbox with its owner and starts nothing
from it; its silent-run banner says «This signal is informational. Paperclip did not create or
assign a recovery task.» (dadbc495). The collaudo saw new cards missing from the Inbox for up to
forty-five minutes.

**Signal to revisit.** A director that the person finds doing what the card asked before they saw it.

## D423 · A run is charged its own share; tokens are the headline, the cache read apart; lampd's runs are lean

Proposed by fix lane H (agent), 4 December 2026, for row 37; the owner ratifies. It amends D259's
unit of tokens.

**Decided.**
- A run that goes on from a conversation is charged what it spent itself. Claude Code puts a
  conversation's running cost back on resume (its transcript's last `cost-state`), and its result's
  `modelUsage` and `total_cost_usd` count every earlier run again; lampd takes that `cost-state`,
  read before the run starts, off them (`SessionCarry`). A resumed run whose transcript says nothing
  is charged its own `usage`, the main chain: a lower bound, and no dollars of the conversation's.
- Tokens, wherever a figure is shown or a cap or a `tokenBudget` is held, are input, cache written
  and output. The cache read is shown apart, never weighted in: the dollars already price it at a
  tenth of the input, and in tokens it is the whole context read again on every call. Records keep
  the four counters as they were, so an old one reads the same, its headline counted this way.
- lampd starts Claude Code lean (`ClaudeSetup`): the project's settings and CLAUDE.md, the skills
  given by `--add-dir`, the MCP servers its role's grant names and no other, no sub-agent or
  workflow unless the grant names it. The person's user settings, plugins, skills, agents, rules,
  hooks, default model and permissions stay out. `settings.setup: full` on a team is the run as it
  was.

**Why.** Measured on 4 December 2026: on lista-spesa's three runs of one session the shown tokens
and dollars were 32–38% over what was spent; a first task that wrote one line was shown 1.6 M tokens,
84% of them cache reads; the same three-turn probe on Claude Code 2.1.337 had a first call of
52,091 tokens with the person's setup and 16,152 lean, $0.330 and $0.063.

**What lean takes away that a run may have used.** On this machine the user settings allow `Bash`
for everything and name `opus` as the model; lean runs have only what their grant gives, and Claude
Code's default model when the role names none. A role that needs more is granted it, or its team is
set to `full`.

**Signal to revisit.** A role that fails for a tool or a server its grant does not name, twice.
