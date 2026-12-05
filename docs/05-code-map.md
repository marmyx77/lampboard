# Code map

~340,600 lines of Swift across fourteen targets. For each file: what it contains, why
it exists, and **what you would break** by touching it.

```
Sources/
  LampBoardCore/  94,621 lines · 654 files  pure logic, zero AppKit; Mac, iOS, Linux
  LampBoardApp/    57,925 lines · 291 files   shell: AppKit, network, windows
  LampBoardTests/  55,086 lines · 298 files   3669 cases, instantaneous
  LampBoardE2E/    10,306 lines · 39 files   348 cases, the real binary
  ProtocolConformance/  679 lines · 3 files   the v1 battery, any source
  LampBoardNodeLink/  1,676 lines · 9 files   ssh to a machine: v1, commands, terminal
  LampBoardMacSource/  2,362 lines · 13 files   the Mac as a source: its ssh server, pairing, bridge
  MacSourceTests/   1,634 lines · 9 files   the server reached by a phone made of NodeLink
  V1ReferenceNode/    268 lines · 1 files   the reference source behind ssh
  NodeLinkCheck/    1,667 lines · 7 files   NodeLink, and lampd, against a real ssh
  LampDKit/         55,325 lines · 427 files   lampd: the Linux machine's service
  LampD/              1,078 lines · 6 files   lampd's command line
  LampDTests/         57,527 lines · 231 files   lampd's suite, on Linux
  TestKit/            466 lines · 5 files   minimal assertions
```

No file exceeds 800 lines. The limit the project sets itself is 800.

Three more targets were not written here: `Vendor/SwiftTerm`, about 36,000 lines,
the terminal emulator behind the live view, and `Vendor/Clarc`, about 4,600
lines, the message views and transcript reader behind the Hub's transcript, and
`Vendor/SQLite`, one C file, the store of `lampd`'s engine. They are
described at the end, under [Vendored code](#vendored-code), and none of the
figures above count them.

---

# LampBoardCore

No `import AppKit`, no I/O, no implicit clock: `now` is always a parameter.
Everything that **decides** lives here.

## `Config/`

### `AppConfig.swift` · 688
Every constant in the project. Port, paths, thresholds, excluded entrypoints.

`homeDirectory` honors `LAMPBOARD_HOME` and is the root of **every** path: it
is what makes the e2e tests possible without touching the real `~/.claude`.

> **Touching here** changes behavior everywhere. `sessionStaleAfter` (12 h) and
> `liveSessionPollInterval` (5 s) are tuned to real use with a dozen sessions:
> lowering the first makes live rows disappear, raising the second leaves dead
> rows clickable.

## `App/`

### `AppLaunch.swift` · 275
LampBoard as a regular app, decided (D194). `AppPresence`: in the Dock, out of it, or
a test's, from how the instance was started. `LaunchKind`: the login item, an update, a
launch behind the person's work, or the person. `LaunchPlan`: what opens on each.
`LightsRule`: when the floating lights stand aside for the Hub. `QuitQuestion`: what a
quit asks and when it asks nothing. `DockTile`: the badge and the conversations that
wait. `HubSelection`: what the Hub was on, as one line.

> **Touching here** changes what takes the person's keyboard. Every rule has a case and
> a mutation in `bite.sh`; what macOS does with them is `AppShellE2ESuite`'s.

### `AppMenus.swift` · 321
The menu bar as data (D194): its menus, entries, words and keys, what each says now and
why it cannot be chosen; `AppShortcuts`, every key LampBoard answers and where, with the
collisions a test looks for; Help's links.

### `SelectionMenus.swift` · 100
The menu bar's Session and Project (D194): the chosen conversation's own menu
(`Menus.conversation`) and the chosen project's (`Menus.project`), the column's own entries,
with what they cannot do now there too, disabled, saying why.

## `Menus/`

### `Menus.swift` · 274
The menus as data (U3, D125): the panel's ⋯ in the mock's order, with the
projects' entries where the Hub's forms can be reached, a row's, which starts with Open in the Hub, offers its starts and its fork (D186)
in the shape of `StartMenus` (D188), and has two more submenus — *Quiet* for the
ways of keeping it quiet, *More* for the rarer things —, and the lamp's, with what
waits, the panel, the two ways of keeping quiet, where the panel lives, Settings
and Quit. The App only draws what it is given (`MenuEntriesView`).

> **Adding an entry here** is adding it to a menu a test counts: the ⋯ had grown to
> twenty-five entries one reasonable addition at a time.

### `ActionNames.swift` · 101
One name per action on every device (D193): the words, and the same without «…» for
a sheet's title or the button that does it. `ActionNamesSuite` holds the table and reads every
menu against it; `Apps/iOS/Tests/ActionNamesTests.swift` reads the phone's.

### `ProjectMenus.swift` · 180
A project's one menu and a conversation's one menu (D193), and the Hub's «+»: the
same order wherever they are drawn. What is done to one conversation is in the
conversation's menu; what is stored by folder or starts in it is the project's.

### `MenuWords.swift` · 80
Why an entry cannot be chosen now, said in the entry; the questions before a project
leaves Projects, or a machine or a device is let go.

### `ColumnFootWords.swift` · 34
The Hub column foot's words: Routines (once «Recurring»), Made and Usage, each with its
SF Symbol and the identifier the UI tests find, and the away pill's two states.
`ColumnFootSuite` pins them.

### `StartMenus.swift` · 67
What a start menu offers, in one shape wherever a session starts from a menu
(D188): a project in the Hub, a row, a conversation under a row. Its starts
(`StartOffer`: kept running, ended when closed, a fork), the same skipping
permissions (D185) and, where Settings start in another mode, in Auto (D202), the
same again in each other account (D187),
then «New session here…». Each entry carries a `StartPlan`: what it starts, how,
in which account.

> **Touching here** changes every start menu at once, which is the point: a test
> walks the tree and checks each start does what its place says.

### `SettingsCatalog.swift` · 181
Every setting, its section, its group, its one name and the line saying what it
does: eleven sections, from General to About & help, the three that act on the sessions
or leave the Mac marked (iPhone & iPad since W5). The Settings window draws from it, and a menu that offers
a switch takes its name from here (D125).

## `Models/`

### `SessionStatus.swift`
The six states and the three properties governing their behavior:
`urgencyRank`, `clearsOnFocus`, `blocksDowngrade`.

> **Touching `blocksDowngrade`** changes which states resist a late signal.
> `failed` is deliberately outside it: the reducer handles it separately.

### `Harness.swift` · 172
Which coding agent a session belongs to, and — the reason the type exists at all
— **what that agent is unable to say**. One row shape for every harness; what
differs is what a row can promise. `cannotReport` is checked against each
vendor's published event list rather than guessed, and every consumer that would
otherwise infer a state from silence has to consult it first.

The rule it encodes: an absence is declared, never inferred. Codex publishes no
error event of any kind, so a Codex row never turns red and the card says why.
`agent` is another agent LampBoard started in tmux (D192): no hook, no transcript,
its agent's id in the row's `entrypoint`; it never waits and is never asked.

`command` is not an agent but a command run under `lampboard watch` (D70): it can be
neither waited on nor have subagents, has no transcript and no context, and no hook
can claim it — `named` never returns it, so its rows come only through `/watch`.

### `PendingAsk.swift` · 109
What a blocked session is asking for, as one line: `Bash: git push origin main`.

The allow-list is the design. `tool_input` is free-form and an `apply_patch`
carries the **contents of the file being written**; only `command`, `file_path`,
`path`, `url` and `description` are ever shown, and only as strings. Adding a key
is a decision about what may appear on a floating panel above a shared screen,
not a formatting tweak.

Exists for Codex and not for Claude Code, and that asymmetry is a finding: the
Claude binary builds its notification as `Claude needs your permission to use
${tool}` and carries no `tool_input` at all.

### `SessionState.swift` · 563
The state of one session. **Immutable**: every transition produces a new instance
through `replacing(…)`, which uses double optionals to tell "leave it alone"
apart from "clear it".

It keeps `baseStatus` and **computes** `status`. Read the comment on `status`
before changing anything here: it is the heart of the subagent correction.

> **Touching the computation of `status`** risks reintroducing green during
> background work. Coverage: `SubagentSuite`.

### `HubRows.swift` · 60
The Hub's own rules for the panel's rows: what a gesture on a heading does, how a line
moves as the Hub shows it (the director first), which session shows the context's
ring, the project's name, and where something dragged among what is drawn lands.

### `ProjectColumn.swift` · 266
The projects as headings (D195), for whichever surface draws them: which conversations
are silent and fold, the lines under a heading and their order, the list (the groups, the
ones whose machine cannot be checked, «No session», the hidden), what a heading says and
in what order, its coloured mark from its sessions, and its card.

### `HiddenZone.swift` · 33
Hide (the person's decision, 5 December 2026): the zone «Hidden» at the foot of the column,
below «No session», and what its closed header says, only a count: «Hidden · 1 waiting» (a
hidden project with a conversation that asks, or an Inbox item for the person) or «Hidden · 3».

### `ColumnLayout.swift` · 502
From state to rows: grouping, filtering, slots, hidden summary. A pure function.

`ColumnRow.sessionIdsToClear` is the delicate point — only the sessions in the
most urgent state.

`sorted` is the second one. Rows come out in the **user's order and nothing
else**: no state moves a row, which is what makes `open 3` worth binding to a key
and what keeps a row from sliding under the pointer — see
[D23](04-decisions.md#d23--the-column-does-not-reorder-itself). Urgency still
decides which session is a group's face and which one a click opens.

> **Touching the ordering**, remember two things: the row `id` has to stay stable
> across two computations, or SwiftUI rebuilds the rows and the panel flickers;
> and letting any state into `sorted` would silently break every bound key.

### `RowNames.swift`
The names the user gave to rows, by folder: read, renamed, bounded. A name is
what the panel shows and nothing that finds a window or a file ever believes it
(D26).

### `Codex/LsofOpenFiles.swift`
Which regular files a live process holds open, parsed from `lsof` **field**
output rather than columns, because a path may contain spaces and the column form
has already cost this project an afternoon elsewhere.

This is the evidence a Codex session rests on. A rollout on disk proves a session
existed; a process holding it open proves it is loaded now. An empty result means
"this call saw nothing", never "the session is gone": the caller has to keep those
apart or one slow `lsof` deletes every Codex row.

### `Codex/CodexHolders.swift`
Which process is holding one rollout open, right now. The scanner asks this of
every Codex process at once to draw the column; the click asks it of a single
file, because a Codex session leaves no session file naming its pid and the
descriptor is the only thread from a row back to a process, and from a process up
to the terminal tab it is typed in.

Two processes on one rollout give the **same** answer every time: the order `lsof`
prints in is not a promise, and a click that raised a different tab each time
would be worse than one that raised none.

### `Codex/CodexScanResult.swift`
`CodexEvidence` and `CodexScanResult`: what a probe found, and whether it found
anything. Values, and here rather than beside the scanner that produces them,
because what the panel **decides** about them has to be testable without a disk.

### `Codex/CodexAdmission.swift`
The decision that used to be one line inside the store:

```swift
guard case .observed(let evidence) = result else { return }
```

The right rule — a probe that could not answer is not a session that ended — and
nothing was watching it. Deleting the line left the suite green, because
producing an unavailable probe in a test would have meant making `lsof` genuinely
hang. Now it is a value handed to a function, and the case that covers it simply
says `.unavailable`. `nil` means "we did not get to look"; `.observed([])` means
the conversations are over, and the two must never be spelled the same.

### `SessionProcess.swift`
The process a Claude Code session runs in.

Claude Code writes one file per running session in `~/.claude/sessions`, named
after the process id and carrying the session id beside it. That is the only
place on this machine where the two are stated together: the process holds no
descriptor on its transcript and names nothing in its environment.

It carries the start time because process ids are reused and those files outlive
what they describe — fifteen of them here, several naming processes that had
ended. Ending a pid because a file says so, without checking the pid is still the
same process, is how a panel comes to kill something nobody asked about.

Codex has no equivalent, and that is a fact about Codex: one shared daemon serves
every conversation, so no process belongs to a single one.

### `Codex/CodexApproval.swift`
Who answers when Codex asks for permission.

Codex publishes `PermissionRequest` for a tool call that needs approving, and the
event never says **who** approves it. With a reviewer of `auto_review` the answer
arrives by itself in a few hundred milliseconds and nobody was waiting, while the
row blinked amber for as long as the *command* ran — amber only lifts at
`PostToolUse`. Measured in one audit: 6.0 s, 6.4 s and 31.0 s.

The reviewer is not on the wire but it is in the rollout, whose path the event
carries. It changes during a session, so it is read per request. An unknown value
or a rollout that does not say produce `nil`, which shows the request: a false
amber costs a glance, a swallowed one costs a stopped turn nobody knows about.

### `Codex/CodexTrust.swift`
Whether Codex will actually run the hooks it has registered.

The state this exists for is one a person meets and cannot diagnose: the hooks are
in `hooks.json`, `status` says registered, and the row stays silent. Codex will
not run a hook it has not been approved for, and **when it declines it says
nothing**.

It does record the approval, one entry per event, in `~/.codex/config.toml`. The
key carries the path of our hooks file and the event name in snake_case, so "is
there any record of approval for this event?" can be answered exactly. The hash
beside it cannot: eight plausible inputs were tried against a real entry and none
reproduces it, so a record means the approval **happened**, not that it still
holds. Running the installer twice was measured to produce a byte-identical file,
so a reinstall costs no trust; changing the events, or the hook script's path —
which is what renaming this project did — does.

Three answers, and the third is the one that was missing: **approved**,
**never approved** (this hook will not run, and that is certain), and
**unreadable**, which is never reported as either of the other two. That last
distinction is not theoretical: the installer told a person with no Codex
configuration that everything was already trusted, because the list of events
awaiting approval is empty in both cases.

### `Codex/CodexSessionMeta.swift`
What a Codex rollout says about itself in its first line, and the **only** place a
scanner-found session may take its folder from. This is the replacement for a
security property rather than its removal: the old bound on the unauthenticated
`/signal` route was a Claude Code window lock claiming the folder, which a machine
running only Codex does not have. Reading the folder out of a file a live process
is holding open keeps the bound.

Fails closed at every step. A first record that is not `session_meta`, a relative
`cwd`, an empty id: nothing at all rather than a row pointing somewhere plausible.

### `Codex/CodexSurface.swift`
Which Codex a session runs in, read from the executable behind its pid. Better
evidence than the rollout's own `originator`, which has been seen as four
different strings in one week inside a format its own documentation calls
unstable. Matches on path **segments**, so a folder called `ChatGPT.app` in
somebody's home cannot make a terminal session claim to be the desktop app.

`commandLine` deliberately promises nothing about focus: the same Homebrew binary
runs in Terminal, Ghostty, tmux and VS Code's integrated terminal.

### `PlanciaHeader.swift` · 36
The line of facts a session's header shows (D98): machine, surface and agent, the model by its name,
the context against its window, the cost — what is not known left out.

### `PanelMetrics.swift`
How tall the panel has to be to draw what it is drawing, in Core **because it bit
twice**. The window sized itself from one formula while the column laid the rows
out with another, and the two agreed right up until a project could be opened:
then they differed by the padding a block adds, the window came up short, and the
last row was cut in half. The first repair corrected one of the two formulas,
which is how the same defect arrived a second time.

Nothing caps the column here. A ceiling of twelve rows was the first answer and it
was wrong twice over: it hid the rows under an opened project, and there are
people with twenty sessions open. The screen is what bounds it, and that is the
caller's business.

The bar at the top of the wide panel (D77) is counted too: a padding, its field,
and while something is typed its results and LampMaster's answer.

A wide row is taller than a narrow one by its second line (D76), and the block
height uses it wherever the panel is wide.

The queue above the rows (D74) is counted here too, card by card with its «more»
line and the padding above it: drawn above the rows, an uncounted queue would push
the last project off the end.

### `ShortSpan.swift`
How long ago, in one number and one letter, and **never more than two digits**.

The ceiling is the design. This field shares one line with the name (240 points when it was set, 340 since 0.6) and
holds layout priority over it, so every character it takes comes off the name on
that row alone. It replaced a clock time, `14:49`, and a date, `22/07`, and width
was only half the reason: a clock time has to be **computed** against the current
time before it means anything, while `3h` is read.

Minutes run to 99 before the hour takes over, because `90m` and `1h` are the same
fact and the one with the digits says it more precisely. Between one hour and ten
there is a decimal, `1.7h`, since `1h` covers everything from one hour to two, and
on a session you are deciding whether to interrupt that is the difference that
matters. At ten it stops: `10.5h` is three digits.

### `GitIdentity.swift`
What repository and branch a session is working in — one value, because the three
facts only mean anything together: a branch with no repository names nothing, and
the worktree flag is a statement *about* the repository name.

**Resolved by the hook script, never here.** The app must not read under a
session's working directory: macOS gates Desktop, Documents, Downloads and network
volumes as separate grants, so a `<cwd>/.git/HEAD` read from the app pops a
folder-access prompt the first time a session appears under any category not yet
granted, and on a poll it recurs rather than asking once. The script runs in the
user's own shell, under the terminal's grants, and ships three headers.

Read at a session start **and** at the end of each turn. The start alone is not
enough: a brand new session has written no transcript yet, so its start earns no
row (D44) and the identity goes in the bin with it — only a resumed session would
ever show a branch. `Stop` rather than `UserPromptSubmit` for the turn, because
that one sits between the person pressing enter and Claude starting.

### `RowSession.swift`
The conversations inside one row, told apart. A project can hold several sessions
at once, and grouped they were identical in every field the panel draws: same
window label, same entrypoint, same folder, same slot, differing only by a UUID
nobody sees. `members` gives each one a position and a name.

Ordered by **when it was first seen**, never by urgency: the column does not
reorder itself (D23) and neither may the list inside a row, where the lines sit
closer together and a misclick opens the wrong conversation. Ties go to the id,
because sessions adopted in one pass share a timestamp.

`shown` is what an opened project draws: six lines at most, and only
conversations at rest are left out, the last opened first (D190).

### `AccountLimits.swift`
The account's allowance, parsed. Three bars: the five-hour window, the week, and
one model's own weekly cap — on the account this was written against, Fable 5.1.

Reads the `limits` array and **not** the named fields beside it. The same answer
carries `five_hour`, `seven_day` and about ten keys called `amber_gauge`,
`cedar_ember`, `juniper_tide`, `nimbus_quill`: unannounced buckets that will be
renamed without anybody being told. `limits` is the same information already
normalized, and it is what `/usage` itself draws.

The label of the scoped bar is **read** from `scope.model.display_name`, never
written here. A plan change has to move the label with it, or the panel would go
on naming a model the account no longer has.

Claude Code's free on-disk copy, in `~/.claude.json`, is deliberately not used:
measured on 20 September 2026 it said 0% and 6% while the account was at 9% and
15%, fifteen hours out of date. A number nobody can tell is stale is worse than no
number.

### `ClaudeAccount.swift`
Which Claude account a machine is signed in as, read from `~/.claude.json` — an
address and a uuid, neither of them secret.

It exists because the allowance strip was built on the unexamined assumption that
a person has one account. Measured on 20 September 2026 that assumption was wrong
here: this Mac is an organization account on a Team plan, the node the tunnel
reaches is a personal account on a Max plan, and most of the work happens on the
second one. A single unlabelled bar in that situation is not incomplete, it is
wrong (D47).

The uuid, not the address, is what decides two machines are spending the same
allowance. Without one on either side the answer is *no*: drawing a group twice is
a smaller failure than hiding a second account's allowance.

### `GovernorPlan.swift` · 96
The governor (D112): which sessions run one model lower until the window resets —
one step down by family, never the session in focus, expired entries dropped — and
the exchange with the mod, proven with the permission key and answered signed.

### `AllowanceForecast.swift` · 59
When the session window runs out at the last hour's pace (D111): a least-squares line
through the readings since the last reset, at least ten minutes of them and climbing,
or no forecast; the sentence only when it would run out before it resets.

### `AllowanceReport.swift`
One account's allowance and where it was read, plus the rule that collapses two
readings of the same account into one. The local reading is kept, because its age
is the one this app controls.

### `AllowanceLines.swift` · 64
Which limit each account's line shows (the session window, unless another is spent),
no line for a window that has not started, and a short name per account that stays
unique when two addresses share the part before the @ (U1, D123).

### `RemoteAllowanceScript.swift`
The Python that reads another machine's allowance, run there over ssh. **The
request is made on the far side** and only the answer crosses the wire: pulling the
token back would put a credential in this app's memory for the sake of three
percentages, and the node already has both the credential and a network. On Linux
the credential is a file at `~/.claude/.credentials.json`; the keychain branch is
there for a node that is itself a Mac. It also reads, on the node, the accounts
the Claude application runs Claude Code as there (`hosted`), and turns a node's
answer into reports.

### `AllowanceThrottle.swift`
What the strip does when Anthropic answers 429: the wait before the next ask
doubles from the ordinary interval up to twenty minutes, and the last reading of
each account stays on screen with its own age for up to half an hour instead of
the strip going empty (D54).

### `HostedCredentials.swift`
The accounts Claude Code is spending without having signed in itself. The Claude
application hands its own account to the Claude Code it starts — on this Mac or
on a node over ssh — as `CLAUDE_CODE_OAUTH_TOKEN` in the environment, and puts it
nowhere else: not in the keychain, not in the credentials file. The running
processes are the only place it can be read. Only Claude Code's processes are
looked at (they carry `CLAUDE_CODE_ENTRYPOINT`), each account once, at most four;
the token is borrowed exactly like the keychain one (D53).

### `ClaudeCredentials.swift`
The access token inside the blob Claude Code keeps in the keychain, and nothing
else. The blob also holds a refresh token; there is deliberately **no function
here that reads it**. Spending it could rotate the pair and sign the person out of
Claude Code, and an absent capability is a stronger guarantee than a comment
asking nobody to use one.

### `UpdateSwap.swift`
The script that finishes an update after the application has quit, as text.

Here, and not beside the installer that runs it, for two reasons. It has to be
**testable**: the swap is the one part of updating that cannot be exercised from
inside the running application, because it starts by waiting for that
application to die. And it must **not be a file**. The first version wrote
`swap.sh` into the same temporary directory as the staged application, and
`install()` deleted that directory the moment it returned — while the script was
still in its wait loop. By the time it reached the move, what it was moving had
been erased: the application quit, the swap rolled back, and nothing changed.
Deterministic, and shipped in `v0.1.0`.

Passing the body through `bash -c` removes the class of problem rather than the
instance: there is no script on disk to delete, and no question about whether
bash had finished reading it, so the script can clean the workspace itself as its
last act. `LampBoardE2E` runs this exact text against two fake bundles and checks
all three endings.

### `ReleaseVersion.swift` · `ReleaseFeed.swift`
The update check as a parser that says no. It reads the **redirect** the stable
download address answers with — the version is in it, and reading it costs no API
call and none of the sixty an hour an office shares (D50) — and keeps the API's
JSON as the fallback for a network that swallows redirects. Versions compare as three integers,
because `"0.10.0"` sorts before `"0.9.0"` and the tenth release would silently
stop being offered. The download URL is **pinned** to this project's own
releases: an answer arriving over HTTPS is still only an answer, and a field that
could name any host would be choosing the code that runs on a Mac where this app
holds the Accessibility permission. Drafts and pre-releases are published without
being offered, which is what they are for.

### `Transcript/TranscriptActivity.swift`
When a conversation last **said** something, which the file's modification date is
not. The comment this replaced claimed the transcript is the only file that moves
when a session does something, and that was measured to be false: three projects
untouched for days all read as active within the hour, because tooling around the
session had appended `last-prompt` and `bridge-session` records carrying no
timestamp at all.

So the answer comes from the last record that carries one. A record with no
timestamp is not a moment, whatever it did to the file, and a row that invents
activity is worse than a row that says nothing.

`turnIsOpen` reads the same tail for whether a turn is running: open after a
prompt, a tool call or a tool's result, closed after the model ended its turn.
The summary a compaction writes is a `user` record nobody typed and is skipped
(D177).

### `TranscriptPathPolicy.swift`
Which transcript paths the app will open: only those under `~/.claude`, after
`..` has been resolved and with the trailing separator that stops a sibling
directory from passing as a child. `POST /signal` still accepts a request with
no token (D7), and the path it names is opened for reading — measured before this rule existed,
a forged signal naming `/etc/passwd` produced a row holding it within a second.

### `PanelIssue.swift` · `PermissionWait.swift`
A fault the person looking at the panel can fix, as a value rather than a
sentence: which System Settings pane grants it, the line the strip shows, the
paragraph behind the button, and the `tccutil` cure for the records macOS keeps
per signature. `PermissionWait` is the one tick of the wait that follows —
granted, expired, or neither — with the tie resolved in favour of finishing the
click, because a permission granted at the last second was still granted.

### `RowOrder.swift`
The column's order as data: give newcomers a place (`absorbing`), move a row to
where the user dropped it (`placing`, `moving`) — translated from what is visible
into the full list — and read a slot off a position. It lives in Core because
deciding where a row goes is a decision, and decisions in the shell are decisions
no test can see.

### `TrafficLightState.swift`
The session dictionary plus the operations: `upserting`, `removing`, `pruning`,
`ordered`, and `session(named:)`, which also takes the eight characters LampMaster
names a session with when they name one only — a LampMaster card carries the short
form, and looked up as an id it opened nothing.

`pruning` applies to **every** state, `working` included. The exemption that used
to be there made yellows immortal, because `Stop` doesn't fire when you interrupt
a turn with Esc.

### `HookSignal.swift` · 274
The validated signal. `deservesTrafficLight` and `subagentDelta` are the two
questions the reducer asks it.

### `HookEventKind.swift`
The ten events registered by default, plus one decoded and registered only with `install-hooks --with-tool-events` (`PreToolUse`), and the five
`Notification` subtypes. An unknown event is not an
error: it is ignored, so the app doesn't break when Anthropic adds more.

### `WatchReport.swift`
What `lampboard watch` posts to `/watch`, bounded like the mod's reports, and the row
it leaves: yellow while the command runs, green on 0, red with `exit` and the code in
the message otherwise. Its session id carries its own `watch-` prefix, so it never
meets a real one, and an end whose start the panel missed still makes its row.

### `StopFailureReason.swift`
A **closed** set of ten causes. An unexpected value falls back to `unknown`
instead of propagating as a free-form string all the way to the row.

`hasUsableOutput` is true only for `maxOutputTokens`: there the text exists, it
is merely incomplete, so the row is green rather than red.

### `SessionOrigin.swift`
`.editor`, `.terminal` or `.background` (`claude --bg`, D103): the kind of place a row lives in, set by whoever
resolves the workspace and read by everything that treats a terminal row
differently (D25). Not on `Workspace`, which is the row's identity.

### `BackgroundJob.swift` · 81
What the Agent View keeps of a background session in `~/.claude/jobs/<id>/state.json`
(AV2, D104): its id, the summary Claude Code writes of it (`detail`), and what it
needs, kept only while `tempo` says it is blocked. One line each, control and
format characters turned to spaces, cut at 200. The id goes into `claude attach
<id>`, which the person pastes into a shell: letters, digits, dashes and
underscores, starting with a letter or a digit, or it is no job.

### `AwayLedger.swift` · 64
What happened while the person was away (D114), counted as it happens: answers per
session, failures, what each session's cost rose by; and the one line said on return,
with what still waits read from the column then.

### `FocusHold.swift` · 57
One session in the foreground (§5.3, D110): whether a notification may go out now,
what waits — once per session and kind — and the one line said when the focus comes
off, the most urgent kind first, with only what is still so.

### `Workspace.swift`
`Workspace` plus `PathNormalizer`. Path comparison is **component by component**,
not by string prefix: without that, `/dev/project-old` would come out as inside
`/dev/project`.

It deliberately does not resolve symlinks: `cwd` and `workspaceFolders` come from
the same source and are already consistent.

### `PanelHome.swift` · 45
Where the panel lives: a window of its own, or under a lamp in the menu bar.

The column is the same column in both, drawn by the same view from the same
rendering; what changes is where the window sits, what it floats above, and
whether looking elsewhere puts it away. That last one is the whole of the
difference: a drop-down closes when you click elsewhere, and that is what makes
it a drop-down rather than a window hanging off an icon.

Whether the lamp is in the menu bar is a **separate** switch, because somebody
who keeps the panel floating all day may still want the lamp for the moments the
panel is behind a full-screen window. Only one direction is forced: a panel that
lives up there needs the lamp, because nothing else could bring it back.

### `NotificationText.swift`
What a notification says (5.6): for a waiting session the command or question, for
a failed turn the reason, for a finished one the first line of the answer without
Markdown's marks, cut at 160 characters where it says so. Never the last message
for a waiting session: a `Notification` payload carries none, and the row still
holds the previous turn's reply. Also the menu bar's `wanting · working` counter.

### `SpokenAlert.swift` · 24
The voice (D117): whether a waiting session is also said aloud (asked for, the
screen unlocked, a minute without a key) and the sentence, the row's name flat and
cut at forty characters.

### `MenuBarSummary.swift` · 123
What the lamp shows, computed from the `ColumnRendering` the panel draws rather
than from the state behind it.

Grouping, the filter and the hidden set all change which rows a person can see,
and a lamp computed from `TrafficLightState` would answer for rows the column is
not showing. Then the two disagree, and the one that is wrong is the one with no
room to explain itself. Hidden rows count, for the reason D4 gives: a hidden
project is not a forgotten one.

It blinks for exactly the three states a click clears — the three that mean
*there is news here nobody has taken in*. Yellow and blue never blink, because a
signal that is on for most of the day is not a signal.

### `TooltipPlacement.swift` · 57
Where a card explaining something in the panel goes: beside the panel, never over
it (U1, D123). On the right when it fits, else the left, else under, else above;
only its height follows the pointer.

> **Anchoring it to the pointer again** brings back the clipped card: the pointer is
> always inside the panel, so a card that turns left lands on the panel's own rows.

### `MenuBarPlacement.swift` · 66
Whether the lamp the system agreed to show is a lamp anybody can see.

`NSStatusItem` has no way of failing: on a full menu bar it hands out an item,
reports it visible, gives its button a window with a frame, and draws nothing.
Measured — twenty-six items in one process, twenty-six visible, none on screen,
frames marching leftward from the notch to −345. So the question is answered from
geometry: is that frame inside `auxiliaryTopRightArea`, the strip the screen says
status items live in.

Three answers and not two. The frame is `(0, 0, 28, 0)` on the turn the item is
created and settles three tenths of a second later, so *not yet placed* is its own
verdict — read as a refusal it would move everybody's panel out of the menu bar on
every launch. See [D41](04-decisions.md#d41--a-home-you-cannot-be-brought-back-from-is-not-a-home).

### `PanelPlacement.swift`
Where the panel hangs, and why it hangs from the **top**.

A column grows downward as sessions appear, so one of its horizontal edges has to
be the fixed one, and it is the top: the eye goes to a known place to see whether
anything needs it, and a place that moves whenever somebody opens a project is
not a known place. `visibleFrame.maxY` already sits below the menu bar, so
hanging from it is the same thing as hanging from the menu bar.

The defect it closes was a ratchet. The position kept across launches was the
**bottom** left while every resize held the top still: the panel came back 65
points tall at the remembered bottom, grew nearly seven hundred points downward
from there, and saved that. A few launches walked it off the edge of the display,
where the rows that mattered were the ones underneath it.

The frame is clamped whole into the visible area rather than merely checked for
overlap — the old rule asked whether the frame touched a screen at all, which a
panel hanging one pixel over the edge passes.

A change of width keeps the edge nearest the side of the screen (D78): a panel on
the right half grows to the left, toward the middle.

### `Seat/TerminalTitle.swift`
Setting a terminal's title by writing to the tty a session runs on, which is how
two Ghostty surfaces in one folder are told apart.

Every other host answers this question directly: Terminal.app and iTerm2 expose
the tty, WezTerm does, kitty matches on the pid. Ghostty lists an id, a title and
a folder, and two Codex conversations in `~/Development/turing` share the last
two — measured, and the click could only ever raise the first of them. So the
question is asked the other way round: write a title nobody would choose to that
tty, ask which surface now carries it, put the old one back. The surface that
changed **is** the surface on that tty.

Writing to a slave pty is a **display, never an input** — the bytes travel to the
emulator holding the master, which is how `wall` and `write(1)` work — so nothing
is typed into the program running there. The title written home is stripped of
control characters first: it came out of the terminal, and a program is free to
put anything in its own title.

### `CanonicalPath.swift`
A path as the filesystem itself spells it, through `realpath(3)`.

Two programs can name one folder differently and both be right: the volume is
case-insensitive and case-preserving, so a shell keeps whatever was typed while
everything reading the folder from the kernel keeps what it was created with.
Measured — Ghostty listed a live tab as `…/development/turing` while the session
in it reported `…/Development/turing`, and the click stopped at activating the
application. It settles the links on the way too, `/var` to `/private/var`
included, which Foundation deliberately leaves alone.

A path naming nothing comes back untouched, which is what makes it safe to apply
anywhere.

### `RowActivity.swift` · 79
The row's second line in the wide panel (D76): what the session is doing now, in
the fewest words — what it asks, the tool it is on and, past fifteen minutes on
one, `stuck 16m on npm install`; why it died; the first line of the answer that
waits; what holds a blue row; at rest only its agent. A remote row says its
machine first, a project of several adds `+N`. A background row says
"background" first and reads its job (D104): what it needs while blocked, unless the
hooks hold a question, and Claude Code's summary when it is ready or at rest. One
line, its control and format characters turned to spaces, cut at eighty characters.

> **Touching here** changes what every row says at a glance. It must stay one
> phrase: the card is where the rest goes.

### `RowSummary.swift` · 251
Everything a row can say about itself, as **fields** rather than as a paragraph:
title, state, subtitle, an ordered grid of label/value/detail, the per-session
list of a group, the last message, the help line. It used to be a `private var`
on a SwiftUI view that appended sentences to an array — untestable by
construction, and, as it turned out, never once displayed. What a row tells you
is domain; only how it looks is drawing.

### `RelativeTime.swift` · `CompactDuration.swift`
The labels for the right-hand slot. `RelativeTime` reasons in **calendar days**:
at 00:30 an event from 23:50 is yesterday — `1d` — and not "40 minutes ago". The
row abbreviates and the tooltip spells it out, which is a trade that only became
available once the panel drew its own tooltips (D32).

### `StringHelpers.swift`
`trimmed`, `nilIfEmpty`, `padded(to:)`. The last one exists because
`String(format:)` **ignores** the width on `%@` placeholders.

## `Desktop/`

The Claude Desktop application, and the one kind of session it runs that this
machine can see anything of.

### `ClaudeDesktop.swift`
The application under both names it goes by — `local-agent` in a local session
file, `claude-desktop` in the hooks and session files of 2.1.281 — asked through
`isEntrypoint`, never compared with `==`: the second spelling, met on a node, sent
the click looking for an editor window.

Where the application keeps a whole Claude Code home per conversation, how a
session home names its index, and `DesktopSessionIndex` — the folder, the title,
the model, the transcript's id and the moment of the last activity.

The index is the surface's **only** durable evidence, and that is measured rather
than chosen. The session file a local session writes is the same one every
terminal session writes, and it exists for exactly as long as the agent process
does, which here is **one turn**: a conversation whose last word landed at
22:44:38 left an empty `.claude/sessions` directory stamped 22:44. A row built on
it appeared while the model worked and vanished at the moment there was something
to read.

`resolvedFolderKinds[].kind == "local"` is the application's own answer to
whether the work is happening on this Mac, and the only thing separating a
session that is readable from a cloud one that leaves nothing here at all.

### `DesktopCodeSession.swift` · 65
The Claude app's Code tab as it files a conversation (D107): its index under
`claude-code-sessions` names the app's own id (`local_<id>`) beside the
transcript's, the one every hook carries. Reads the one by the other, with whether it
is archived; between two indexes naming the same transcript prefers the open one,
then the newest; builds `claude://code/continue?session=local_<id>` only from an id
in the shape the app accepts, so nothing on disk adds a parameter.

### `DesktopWorktree.swift`
The name of a row the Claude application runs in a worktree of its own. The
application can give each conversation a linked worktree under
`.claude/worktrees/` with a generated name; such a row reads `Ledger ·
vigilant-ramanujan` — the main repository, then the worktree without its numeric
tail — instead of the generated folder alone. Only the application's rows: an
editor row's name is its window's title (D57).

### `DesktopConversation.swift`
The two judgements a Claude Desktop row rests on, kept away from the disk so they
can be argued with: whether what was found is a row, and what colour it may
honestly be.

Three gates, each the application's own answer: a folder it resolved as local, not
archived, active since the horizon — without which every conversation ever held is
a row, and there are fifty-one of them on this machine going back to April.

The colour carries the moment its evidence is dated, and the two kinds are dated
differently. A colour read off the transcript is dated by the transcript, so a
click is never undone by the next sweep re-reading the same answer. A colour read
off a live process holding the session file is dated **now**, because it is not a
record of anything: it is true at the moment of looking. Dating that one by the
transcript is the bug the end-to-end suite caught — a turn that has just started
has written nothing yet, so a row cleared a moment ago could never go yellow
again.

## `Index/`

### `IndexRecords.swift` · 120
What the search index keeps of a transcript (D88): the person's words and Claude's
answers, as `TranscriptDecoder` reads who spoke — never context, notes, tool calls or
another session's message — each cut to 4,000 characters; and what the lines say of
the conversation (folder where it began, title from `custom-title`, `summary` or
`ai-title`, first and last, prompts), a later chunk adding to an earlier one. `IndexQuery` turns what
was typed into an FTS5 query that cannot be misread: every word quoted, the last a
prefix, at most eight.

### `WeekSummary.swift` · 224
The week in a paragraph (D90), and as tiles with the time sessions waited on you (D109): from each
answer to the next prompt in its conversation, a gap over four hours left out as an absence; the prompts of the last seven calendar days, today
included, counted per project — a folder, not a name: two `api` folders are two projects, told
apart by the folder above — conversations, days, the titled conversations busiest
first — and the busiest day, the most recent between equals. Eight projects and three
titles each at most, the rest counted; folders and titles flattened and clipped, since
another session chose them; dates in English whatever the Mac's language.

### `RemoteTranscripts.swift` · 82
The conversations of another machine for ⌘K (M7), read through the panel's own
ssh: one `sh -c` script lists the transcripts under `~/.claude/projects` changed
in the last days — size, time, path, a bounded number —, another reads a
transcript's bytes from where the last pass stopped, never through a link. Every
value quoted, on the machine's own `find`, `stat`, `tail` and `head`, GNU or BSD.
A remote transcript's key in the index is `ssh://host/path`, never a path on this
Mac.

## `LampMaster/`

LampMaster, the director: once an hour it reads every session and suggests at
most three things — one session knows what another needs, something waits or is
stuck, two sessions overlap, work is done and can be closed, a problem was solved
before somewhere else. This folder is the part that decides; nothing here runs a
model or reads a disk (D58).

### `SessionCard.swift`
What LampMaster knows about one conversation: the last three prompts, the last
answer, the model and context, the files written, the calls that failed, and what
got saved — commits, merges, pushes, pull requests, test runs. Small on purpose:
eight conversations fit in about 2,500 tokens. `lastAnswerAsks` is a heuristic
(a question mark, or a short English list of hand-overs) and is labelled as one;
the round reads the answer itself.

### `SessionCardReader.swift`
Fills the card from transcript chunks, keeping the line a chunk cut in two, like
`TranscriptTail`. Prompts and answers come from `TranscriptDecoder`, so a tool
result is never mistaken for something the user typed. A shell command counts as
a milestone only when its result comes back without an error, and only by the
verb after `git` and its global options: a commit message that says "merge" is
not a merge. Everything it keeps is bounded.

### `FailureFingerprint.swift`
An error with its paths, hashes and numbers taken out, so the same failure twice
reads the same — what "stuck on the same error" and "solved before" are both
matched on. A hash must contain a digit, or `defaced` would be one. And the names
the fingerprint takes out, four at most and none every error says: what a search for
the same failure elsewhere needs (D92).

### `LampMasterSignals.swift`
What can be told without any model, with every threshold in one place: waiting on
you, stuck in a turn, the same failure three times in an hour, the same files or
branch as another session, finished, context nearly full. They show at once and
reach the round already worked out, so its tokens go on what only a model can
judge. A session asking through the panel's own amber is not also "waiting".

### `LampMasterFrame.swift`
The frame the round is given, under a 12,000-token budget: sessions with signals
first, then live ones, then the most recent. Over budget it shortens quiet closed
sessions before it drops any, and its precedents before that. A live session is in as soon as it has done
anything; a closed one for six hours, or a week if it was left asking.

### `LampMasterPrecedents.swift` · 77
The fifth job's candidates (D92): each recent failure's names searched in the index
once, four failures at most, the most recent first; another project's conversation,
or the same project's from a day before, never the session's own; three each, with
the words around the match in one clean line of three hundred characters.

### `LampMasterAdvice.swift`
The round's answer and the validator between it and the panel. A suggestion is
shown only if every session it names is in the frame, it quotes the frame word
for word for at least twenty characters, it was not shown in the last day, its
kind is not muted, its confidence is at least 0.5, and fewer than three were
shown already. A malformed answer is no answer.

### `LampMasterPrompt.swift`
The system prompt, the fenced user message and the JSON Schema for `--json-schema`.
The frame is declared as data: what sessions wrote may read like orders.

### `LampMasterCommand.swift`
The arguments of the isolated `claude -p` and the reading of its JSON envelope.
Every flag is there because of a measurement: without them one call cost 268,908
tokens, with them 689 (D58). The frame is **not** among the arguments — any
process can read those with `ps` — and goes in on standard input (D59). The
envelope's tokens are counted even when the run failed: the ceiling counts what
was spent. Drop a flag and the round shows up as a session in the panel, or
carries the user's connectors into every hour.

### `LampMasterSheets.swift` · 139
The window's sheets beside the cards (D96): the day's suggestions with their outcome;
the last saved frame read back — sessions, signals, precedents, the allowance; the
day's rounds and spending, the last ten runs, each kind with its acceptance and state.

### `LampMasterSchedule.swift`
When a round runs and when it is skipped for nothing: switched off, no session to
look at, the frame unchanged since the last round, the day's 200,000 tokens spent,
the allowance it spends tight (D93).
The digest leaves out the minutes, which change by themselves; a threshold crossed
shows up as a signal, and signals are in it. A failed round counts as a run, or a
broken `claude` would be called every minute.

### `RemoteTranscriptScript.swift` · 125
A node's transcripts for LampMaster's cards (D94): the paths that may be asked, the
program that reads them there — real path under that machine's projects, opened
without following a link or waiting on a pipe, from the last offset or the tail, half
a megabyte at most — with the asks as base64, and its answer read strictly: only what
was asked, numbers that add up; whole lines only.

### `LampMasterBench.swift` · 81
The test bench (D102): a saved round read back as its frame and answer; two answers'
suggestions compared by key with what the person did with them — accepted ones lost,
ignored ones gone, new ones — and the report that puts the regressions first.

### `LampMasterAutoMute.swift` · 50
The kinds that switch themselves off (D95): under a fifth taken up over two weeks, ten
reactions at least and two weeks of history, a kind asked back counting from then.

### `LampMasterQuota.swift` · 60
The allowance in the round's frame and the rule it gives way to (D93): each account's
window most at risk, and a forecast at the pace so far — none before 15 % of a window
has gone; tight when this Mac's session or weekly window would run out before its
reset, a model's own cap aside.

### `LampMasterQuick.swift`
The quick round (D72): which signals are urgent (a repeated failure, a stuck turn),
one key per session and signal; whether a quick round is due (a pair the last round
did not see, ten minutes after any round, six a day); and its model, Sonnet, chosen
on a measurement that put Haiku at up to 56 seconds.

> **Touching here** changes how often LampMaster spends the allowance without being
> asked. A key that changes every minute would bring a round every ten.

### `LampMasterLine.swift`
What LampMaster's line and cards say: never a blank line, the reason when there is
nothing ("Today's tokens spent · signals only", "Allowance tight · signals only", "Last round failed: claude was not
found"), the heading and glyph of each kind, and the button of each action. Asking
and replying copy the text and open the session, and the button says so: the panel
cannot write into a session until 0.6.

### `LampMasterMCP.swift`
The `lampmaster` MCP server's side of the conversation, one line in and at most one
out, pure: the tool itself is a closure. Claude Code 2.1.289 opens with
`server/discover`, from a newer revision of the protocol, and only then sends
`initialize` (measured, 4 October 2026); so every method it does not know is
answered "method not found" and the conversation carries on. The tools'
descriptions are written for the calling model, which decides by itself when to
call them.

### `LampMasterHands.swift`
LampMaster's hands across the sessions (D164), as the `lampboard` server of its
own folder offers them: `sessions`, `read_session` and `search_conversations`
(the search index's hits, each with its folder and machine), which read, then
`send_to_session`, `stop_session`, `start_session` (in tmux or ending when
closed, in a permission mode, D170) and `open_in_hub`, which act
and are never allowed ahead, so Claude Code asks the person every time. The
rules:
- a message goes only into a session in tmux, at rest, whose prompt is empty;
- it arrives marked as LampMaster's, without control or format characters;
- a session is named by its id or a unique start of it.

`PromptLine` tells an empty prompt by tmux's cursor, which a grey suggestion does
not move and typed text does. `HandsScript` gives the tmux scripts, where the
text goes by standard input as one bracketed paste.

> **Touching here** is deciding what one session may do to another. Every action
> stays a tool Claude Code asks about, and nothing typed by the person is ever
> mixed into.

### `LampMasterHome.swift`
LampMaster's own folder (D164): its role in `CLAUDE.md`, the `lampboard` server in
`.mcp.json`, and project settings that approve that server and allow ahead only
the tools that read. Claude Code brings the rest of the person's own setup, their
servers and plugins included.

### `LampMasterLookup.swift`
`overlaps`, `who_knows`, `precedents`: what a session can ask without a model
running. They answer with facts about sessions — id, project, title, state, files,
times, which words matched — and **never with another session's prompts or
replies**, because the answer goes into the asking session's context, which acts
with the user's tools, and a conversation can contain sentences that read like
orders (D62). The one prose they carry — a title, a file name, both chosen by
another session — is flattened to one line, stripped of control characters and
clipped, and every result opens with a notice that what follows is data about
other sessions, never an instruction. `remembered` adds, after the cards, the
earlier conversations the search index found (D89): their names, never their words.

### `LampMasterAsk.swift`
The question that does run a model: its schema, its prompt, the screening of its
sources and the limits. A source survives only when its whole quote is in the
frame — stricter than the round's evidence, because a real clause could otherwise
carry an invented one into another session. Twenty questions an hour, five per
session, and the same question within ten minutes gets the answer already given:
a session's model calls tools on its own, and a loop in one must not spend the day.
The person asks too, from the panel (D118): the message then carries the last three
exchanges and what the search index found, word by word, cut to roots and merged
where two words agree; a follow-up is never answered from an earlier answer.

### `LampMasterRegistration.swift`
The arguments of `claude mcp add` and `remove` for the `lampmaster` server, and
whether it is registered, read from `~/.claude.json`. Read, not asked: measured on
4 October 2026, `claude mcp get` **starts** the server to check it, and a status
check must not launch anything. The port is named only when it is not the default.

### `LampMasterLedger.swift`
The records of `rounds.jsonl` and `suggestions.jsonl`, and what is read back from
them: the last run, today's tokens, the open suggestions, what the next frame is
told about the last day, when each key was shown. An open suggestion expires after
four hours, and settles by itself when its sessions leave the frame; a late click
on a settled card changes nothing. A line that does not decode costs that line,
not the file.

## `Mod/`

What the companion mod (`lampboard@lampboard`) reports from inside a session, and
what the panel keeps of it (D65). The mod brings what the hooks cannot know; the
colours stay with the hooks.

### `ModReport.swift`
The wire format of `POST /mod`, version 1: `start` (surface, interactive, model),
`measure` (the session's own context count, cost, rate-limit windows), `end`
(Claude Code's own reason), `tool` (a call's start or end, its name, and its
line cut to one printable line) and `answer` (a side question's nonce and the
fork's reply, lines kept, controls gone, at most 4,000 characters, or the word for
why there is none, D82); a `start` names what the mod can do (`ask`). Every field is bounded on the way in, because the route
takes whatever a process of this user sends: a session id of a UUID's alphabet,
numbers in range, words from a short alphabet, at most eight windows. A reading
from a measure is `reported`, and the reducer never lets a transcript reading
replace it.

> **Touching here** changes what the mod in `mod/` must write: a field renamed on
> one side only is a figure that silently stops arriving. A new version number is
> refused by an older panel, on purpose.

### `CommandEnvelope.swift` · 147
A command the panel sends to one session's mod (D152): a message to submit, a
turn to stop, a slash command to run, a model or an effort for that session alone,
a stream to follow. Signed with the panel's Ed25519 key, whose private half stays
in the Keychain: the permission key of D80 is a file any process of the user's can
read, and a session with an injected prompt could have used it to type into every
other. The payload is canonical JSON travelling as a string, the signature over its
exact bytes; inside it, the one session it is for, a nonce used once and the moment
it was made. Also the wake line the panel leaves in a session's message box, which
the mod consumes before the session reads it, and then collects.

> **Touching here** changes what `mod/hooks/inbox.js` checks before it reads a
> field: a command the two sides spell differently is a command refused.

### `ModFilesLamps.swift`
`mod/hooks/lamps.js`, compiled in beside the rest (D131), in a file of its own so
that `ModFiles.swift` stays under the length the project allows.

### `ModFilesLook.swift`
`mod/hooks/look.js`, compiled in like the lamps (D134).

### `ModFilesRegister.swift` · `ModFilesInbox.swift` · `ModFilesEd25519.swift`
`mod/hooks/register.js`, `inbox.js` and `ed25519.js`, compiled in like the lamps,
one file each (D152 for the last two). None is edited by hand:
`Scripts/embed-mod.py` writes them from the repository's copies.

### `RemoteModPolicy.swift` · 14
When the helper goes to another machine at launch (D143): beside hooks with no
helper, or over an older one; never where nobody connected.

### `ModLook.swift`
Where Claude Code's look is on (D134): off, in the sessions open in a live
window, or everywhere, and the one answer `GET /mod/look` gives the helper.

### `ModFiles.swift`
The mod's eight files, compiled in (D66): the app installs what it reads, word for
word, with no network. The manifest, the hooks file, the version and the list live
here; the scripts each have a `ModFiles*.swift` of their own, and
`Scripts/embed-mod.py` rewrites all of them from `mod/`. `ModFilesSuite` holds them to the bytes of `mod/` and
`.claude-plugin/` in the repository, the one domain suite that reads a file.

> **Touching here** without bumping `version` leaves installed copies as they were:
> the launch refresh compares versions, not contents.

### `DecisionBoard.swift` · 147
The decision board (§5.5, D105): one-line decisions pinned per repository, keyed by
`GitIdentity.repo`, at most twenty a repository and 300 characters each, the same
words twice refused whatever the case. Its version, a hash of the repository's name
and its words, tells a session it has something new to read; the block the model
reads, numbered; the withdrawal sentence, which names no repository because a
session's repository name comes from its project. Its file is JSON.

### `DecisionBoardExchange.swift` · 62
What travels to and from the board. The command line's changes (`{"repo","text"}`
pins, `{"repo","remove"}` takes off). The mod's request, proven with the permission
key for its own session. The answer `board <version> <signature>` and the words, signed
over the nonce, the version and the text, because those words enter a conversation.

> **Touching here** changes what `mod/hooks/register.js` signs and checks:
> `ModFilesSuite` holds the two to the same messages.

### `ModRegistration.swift`
The `claude plugin` steps that install and remove the mod, the marketplace with it;
whether `settings.json` has it enabled; the version in Claude Code's records, which
are searched rather than walked because their shape is unannounced; 2.1.287 as the
first release with mods.

### `ModTrust.swift`
What the mod does in sentences, built from `claude plugin validate --strict --json`:
Claude Code's own static reading of the module, not a description of ours (5.10).
The phrases say the capability and no more — which files, which address, is the
claim the text beside the switch makes, not dressed up as Claude Code's. A hook or
call the table has no words for is shown as Claude Code spelled it, and a valid
reading that lists nothing is unreadable rather than reassuring: a changed mod
must look changed. It has words for `tool.check`, `command.run`, `session.receive`
`$.model.fork` (a side question over the conversation), `ui.render`, `$.ui.resolve` and `$.ui.invalidate` (the band).

### `ModAllowance.swift`
This Mac's allowance with the mod's windows in it (D67): `five_hour` and
`seven_day` become the session and week bars when they are newer than the usage
service's answer, which keeps the account's name and a model's own weekly cap; with
no answer at all they stand alone, labelled by the machine. A window with no bar
here, a gateway's spend limit, is left out.

### `ModLedger.swift`
Per session: surface, interactive, model, cost, the last rate-limit windows and
when they were read, why it ended, and the tools running now by call id (at most
32, forgotten at the session's end). `RunningTool` says when one has run long enough
to call the session stuck: fifteen minutes (D69). An empty list of windows keeps the last figures
(it means "no reading", never "every window at zero"); the account's windows are
the newest any of this Mac's sessions reported (D165). Bounded at 300 sessions, least recently heard
first out.

## `Demo/`

The invented sessions of the demo and the samples, and the first minute (D64, D126). One place for demo data, so
one place to check that it holds nothing real.

### `DemoScript.swift`
The script the tutorial, the screenshots and the site's demo are played from: six
invented projects, beats in time, each beat a hook payload exactly as the installed
hook would post it, so the trial panel reaches its colours through the same server
and reducer as the real one. `DemoScriptCheck` refuses an account outside
`example.com`/`example.net`, a project outside the invented list, a home path or a
private address: the same rule as the repository's gate, applied to the one file
that is shown on screens.
It also holds the answers the trial plays where a mod or a model would answer (D120):
the permission api asks for, events' side answer and LampMaster's reply, checked
by the same rule.

### `Welcome.swift`
The first minute (U4, D126): eight screens — connect, the first lamp, three colours,
the click, answering from the panel, ⌘K, alerts, and the machine a team runs on (J1) —,
each with one idea and a button that does what is still missing, read from what the Mac
shows, and *Next* once it is done. Codex is named only where it is installed.

### `NodeSetup.swift`
How a new person reaches lampd (J1): the install lines of `docs/guides/mac-and-node.md`,
word for word, and what the empty Inbox says — link a machine, or install lampd on the
one linked — with the step it leads to.

### `Tips.swift`
A line the first time something is on the panel (U5, D127): a session asking, a
turn stopping, four fifths of the window used, six rows, a fold — the most urgent
first, each once, one a day at most, and `holds` to take it away once its thing is
over.

### `Capabilities.swift`
What LampBoard can do, in six groups by what a person wants (D127): each capability
in a sentence, whether it needs the helper, the switch that turns it on, the gesture
*Try* does, or where it is when it is a gesture rather than a switch.

### `Samples.swift`
Three sample rows for the real panel (D126): api, docs-site and events under a
folder no project has, api working, then answering, then asking, so the three
colours play out in twenty seconds; a clicked one rests. Added to what the column
draws (`TrafficLightState.adding`), never to the store.

## `Seat/`

Where a session's process lives — what a click on a terminal row has to bring
to the front (D25). Pure: the shell reads the process table, this decides.

### `ProcessAncestor.swift`
One process on the way up, and `TTYName`: tty names come as `ttys003` from the
kernel and `/dev/ttys003` from dictionaries, and only the normalised form —
matched, after any `/dev/` prefix is stripped, against `^ttys[0-9]{1,4}$` and re-prefixed — not escaped — may enter a script.

### `Seat.swift`
`TerminalKind`, a short table like `IDEKind` (Terminal, iTerm2, Ghostty, kitty,
WezTerm, each with how its tabs are raised), and `Seat`: a terminal tab on a tty,
a tmux or zellij pane, an editor, some other application, or nothing known.

### `SeatClassifier.swift`
Chain → seat. Every chain it recognises was measured; `SeatSuite` pins them. The
two VS Code helpers are told apart by bundle name, not by the word "Helper".

### `TerminalScripts.swift`
The AppleScript that selects a tab by tty in Terminal.app and iTerm2, erroring
`-1728` when no tab is on it — the code the editor path already reads as "not
there".

### `MultiplexerListings.swift`
What `lsof` and tmux print, parsed: a Unix socket's own address and peer (the
client–server pairing for zellij) and tmux's panes and clients in the formats
this app asks for. Names that go back to tmux as arguments are validated first.

### `TerminalListings.swift`
What WezTerm's and kitty's CLIs print, parsed, and the Ghostty match: the pane
on a tty, the window running or fronting a pid, the terminal whose title or
folder is the session's. Ghostty's ids are validated before they enter a script.

### `ProcStart.swift`
The session file's `procStart` in its two forms — Linux ticks, macOS ctime **in
UTC** — and whether a process that started at a given moment can be the one the
file names. The guard against a reused pid; `stillHolds` is the live sessions'
version, which keeps what it cannot disprove and allows two seconds, since a wrong
answer there hides a live row.

## `Transcript/`

Reading what was actually **said** in a session. The hooks describe state; this
describes content, and the two never infer each other.

### `TranscriptTurn.swift`
Whether a conversation is in the middle of a turn, read from its transcript. The
one colour in this project that is **derived** rather than reported: a Claude
Desktop session runs with its own `CLAUDE_CONFIG_DIR` and never reads the hooks on
this machine, so there is nowhere to put ours that exists before the session does.

Two phases, because two are all the file can carry honestly. The assistant
speaking in words is the end of a turn; anything else — a tool call, a result
handed back, a fresh prompt — is the middle of one. A message holding both a
sentence and a tool call is **running**: the model routinely says what it is about
to do and then does it, and the tool call is the last thing it did.

What it cannot see is a session stopped waiting for a permission. No record marks
that pause, so it reads as running. It is the state the panel exists for and this
surface cannot give it, which is said rather than guessed at.

### `TranscriptEntry.swift`
`TranscriptEntry` and `Conversation`. Four kinds of line — human, assistant,
activity, note — because a transcript record and a chat line are not the same
thing: one assistant record holds an answer *and* six tool calls.

> **`Conversation` counts what it dropped.** The window keeps a bounded tail, so
> `trimmed(to:)` carries an accumulating `omittedEntries` and the view says
> "N earlier messages not shown". A reader has to be able to tell a short
> conversation from a truncated one.

### `TranscriptDecoder.swift` · 293
Record → entries. The point where a second stream of external data enters the
domain, and it fails **quietly**: an unrecognized record yields nothing rather
than an error, because Claude Code adds record types between releases. A message
through Claude Code's box (D81) — a user record of origin `peer`, or a
`queued_command` attachment when it was taken mid-turn — is the user's words only
when it says it is from `lampboard` and starts with the panel's preamble — both the
sender's own word; any other is "a message from another session".

> **Read the comment on `isHuman` before touching it.** A record of type `user` is
> usually *not* a message — the protocol files tool results and injected context
> under the same role. The shortcut "no `toolUseResult` means a person wrote it"
> was measured: it invents 579 user messages against 209 real ones.

### `TranscriptTail.swift`
The half of "follow a file" that can be silently wrong: a chunk almost always ends
mid-object, and parsing the fragment loses one record per read. It lives in Core,
away from the `FileHandle`, precisely so it can be tested.

### `TranscriptTitleScanner.swift`
The conversation title out of a file's head, under `TranscriptTail`'s rule —
one rule for the Hub's transcript and the terminal rows.

### `TranscriptWindow.swift`
Where a window opening on a long transcript starts reading: a few megabytes
before the end, on a whole line. A transcript can be half a gigabyte and the
window shows three hundred entries; reading it all was the beachball on ⌘+click.

### `CodexRolloutScanner.swift` · 194
Reads a Codex rollout: how full the window is, and how much of the plan's
allowance is gone.

Codex writes `model_context_window` into the same record as the count, so the
reading is `.declared` — nothing about that percentage rests on a table of ours.
Two rules are inherited from the Claude side because both were paid for there:
`last_token_usage` and never the cumulative total, and backwards **by position**,
never sorted by timestamp.

### `ContextReading.swift` · 244 · `ContextScanner.swift` · 138 · `CacheClock.swift` · 16
How full a session's context is, read backwards from the end of its transcript — and
how long its prompt cache lives, from the reply's own account of how it was written
(`ephemeral_1h` or `ephemeral_5m`), for a waiting row's minutes (D100).

The numerator is the sum of `input_tokens`, `cache_creation_input_tokens` and
`cache_read_input_tokens` — the same sum Claude Code's own status line reports as
`total_input_tokens`, verified against a live payload rather than derived. The
denominator is the model's window, which the transcript does **not** carry: it
records `claude-opus-5` and nothing else, and a session started with
`--model sonnet` and no suffix also resolves to a million. The table lives in
`ContextWindows`, mirrored in `Contracts/required-fields.json`, and
`check-contract.sh` re-reads Claude Code's binary on every run.

Four rules, each from a real file and each one the naive version gets wrong: a
`<synthetic>` record is a refusal with zeros, not a reply — one of them says
*"Prompt is too long"*, so reading the last usage-bearing record prints **0%**
at the moment a session is full; zero at the top level can hide the figure in
`usage.iterations`; the model comes from the same record as the tokens, because
a session switches models mid-flight; and the order in the file is not
chronological, because a resumed session replays its history.

The reading also carries what happened after it. Only assistant records hold a
count, so anything loaded since is invisible: measured across 171 compaction
boundaries the truth was a median of 1.00× and a maximum of **17.67×** the last
reading. Hence `exact`, `floor` and `unknown` — rendered `62%`, `≥62%` and `—`.
The `≥` and the dash are the feature; the bare number is the part that lies.

### `TranscriptLocator.swift`
Where a transcript **would** be, for sessions adopted from the filesystem with no
hook to tell us — after a restart, that is all of them. The rule matched 7065 of
7066 real transcripts; the exception is a git worktree, which is why the result is
a candidate the caller has to find on disk.

## `Chat/`

### `Mailbox.swift` · 264
Where a message waits for the session it is for, what may be
sent, what may become a filename, `ensureDirectory` — which `lstat`s the path and
refuses anything that is not a real directory of ours — and `MailboxReaper`, the
rule for what survives a restart.

> **The permissions are not decoration.** Dropping a file in the mailbox starts a
> turn that speaks in the user's voice with their tools. `0700`/`0600`, like the
> access token. They stop another account on the machine and stop nothing running
> as the user — which is stated in the doc comment rather than glossed.

> **`isValidSessionId` is an allow-list**, because the value is about to be
> concatenated into a path. A deny-list here is how you get a traversal.

> **`MailboxReaper` is in Core because it is a decision.** The first version of
> that rule lived in the shell, where no test could see it, and it deleted
> undelivered messages on every launch: something the user had typed, that the
> interface accepted, gone without a word. A conversation with a pending message
> now keeps its marker, or nobody would ever collect it.

## `Parsing/`

### `HookPayloadDecoder.swift` · 209
The only point where external data enters the domain. Strict validation: no
required field is ever inferred or filled in with a default.

`ignoredEvent` is not a fault — the hook script forwards everything and the
filter lives here.

## `Band/`

### `Band.swift` · 68
The band above every session's prompt (D84): what stops work elsewhere — a
permission, a question, a stuck or failed turn, from the queue's cards in its order
— three at most, never the asking session's own, each a title and a line read as a
permission card reads one (secrets masked, no format character), only the kind of
wait for a session on a node;
and the versioned wire the mod reads.

## `Bar/`

### `CommandBar.swift` · 352
The bar at the top of the wide panel (UX §2, D77), as logic: what was typed — text,
`@name message`, `?question`, `/command` — and what it finds. Sessions by name first
(exact, from the start, from a word, anywhere), then by what they say or are titled,
ties to the more urgent, titles flattened to one clean line; then the panel's actions by their words, then the conversations the index found
that are not rows (D88); `/handoff @from @to`, the best match of each, never a session to itself, a hint when half typed and never above an action a short prefix also names (D91); the sessions a name finds, the exact one alone when there is one; empty, what needs
you. `@name` with words after it makes each session found a "Send to" result, which
says where to switch sending on while it is off, and for a session on another
machine names the machine it goes to (D81, D83). `@name ?question` makes each one an "Ask
… without disturbing it" result, with something to act on only for a session whose
mod can answer, on this Mac (D82). Eight results at most. A question becomes one result for LampMaster, or says
it is switched off.

> **Touching here** changes what a few keystrokes reach. A name typed exactly must
> stay the first result, or the bar stops being faster than the column.

### `BarShortcut.swift` · 35
The bar's shortcut from any application (D77): off, `⌥⌘K` or `⌃⌘K`, with the key code
and Carbon modifier mask each one registers; a stored value nobody recognises is off.
A short list rather than a recorder, because every entry on it leaves `⌘K` to the
editor.

## `Peer/`

### `PeerBox.swift` · 120
Claude Code's own message box (D81), as rules: the box a session file under
`~/.claude/sessions/` names (protocol 1, an absolute `.sock` path short enough for
`sun_path`), the key file `<pid>.<hex>.key` for that pid and no other, its token
only when written for that very process (`procStart`), the two lines a message is
— the key, then the user's words under the panel's preamble, from `lampboard` — and
the words read back out of Claude Code's envelope, or bare when taken mid-turn; and the
same two lines around a content of the panel's own making, from the panel or from a
sender the caller names (`lampd`'s answers, §7).

### `PeerAsk.swift` · 34
A side question without disturbing (D82): the line the mod can prove — the head,
the nonce, an HMAC with the permission key over nonce, session and question — then
the question, at most 2,000 characters; the feature a mod announces, and the
minute the panel waits.

### `SessionMention.swift` · 74
One session named in another's terminal (D172): the reference a row dragged from
the Hub's column writes, `[session «name» 1a2b3c4d]`, its name defused; the leave
that drag gives the session at the centre to ask the named one, twelve hours, one
way; the id or unique eight-character start a call names it by; and the frame an
answer reaches the asking session in, cleaned, its markers broken, at most 8,000
characters.

### `Handoff.swift` · 59
The baton (D91): the question a session is asked when another takes over — what it
understood, decided, left and touched, thirty lines, no secrets — within a side
question's size, and the brief proposed to the other: whose it is, then the text.
And the request the mod posts from `/handoff <name>` (T2): read strictly — version,
a session's shape, a name, words within the mod's cap counted as it counts them —
and only when its HMAC with the permission key covers the fields as sent.

### `RemotePeerScripts.swift` · 112
A message into the box of a session on another machine (D83, B3): the payload —
the session, the content as it goes in, the sender — and the Python that runs there
over ssh, finds the box on the Mac's own terms (the session file named after its
pid, the user's, not a link; the process alive, the user's, started when the file
says; the key private and written for that very process, start time and all; the
socket the user's), writes the two lines, and says it did, or why not — a box slow
to close after them counting as delivered.

## `Permission/`

### `PermissionGate.swift` · 156
Allow and Deny from the panel (D73, D80), as rules: the ask a session's mod posts —
session, call, tool, and one masked line, read with the mod's own validators and
refused rather than guessed when malformed; the verdict, one of `allow`, `deny`,
`ask`; the book of asks waiting, one per call and eight at most, each answered once,
each sent back to its session's dialog at 55 seconds, a question at 20; the proof an ask must carry
(HMAC-SHA256 of a nonce with the permission key) and the signature its answer goes back
with, so neither side ever sends the token where something else could listen;
answers addressed by session and call.

> **Touching here** changes who decides what a session may run. A refused or
> expired ask must always end as `ask`: the dialog the session would have had.

## `Plancia/`


### `QuestionGate.swift` · 70
A session's question answered from the panel (D86), as rules: the question the mod
puts — one question, two to four options, distinct, each one clean short line —
refused rather than guessed; the proof under its own prefix, so a permission's
cannot stand for it; the choice signed by its index, or `ask`; twenty seconds with the panel, since a
`tool.call` hook is dropped between 25 and 30.

### `HoldExchange.swift` · 65
Away, a destructive command waits (D116): the request proven for a session, its
whole command and whether it was cut; every line judged unmasked, a cut command held
unread, the sentence said only away; the answer `go` or `hold` and the sentence, signed.

### `PermissionImpact.swift` · 71
What a permission would do, beside its Allow (D87): a shell command that destroys,
named by what it does from its one masked line — recursive deletes, force pushes,
discarded changes, overwritten disks, dropped data, recursive permission changes,
root, a downloaded script piped to a shell — or an edit's or a write's lines, from
the mod's counts; "more lines unseen" when the command goes on past its first line.
A fixed set of spellings, compiled once: a command it does not know is said nothing
about.
### `RadarExchange.swift` · 46
The radar's exchange with the mod (§4.4, D113): the request proven with the
permission key for a session and a file, the sentence naming the other session —
flattened, quoted — and the answer, `clear` or `written` and the sentence, signed.

### `FileConflicts.swift` · 65
Two live sessions writing the same file of the same checkout in the last two hours
(D99): from the writes the mods reported, absolute paths only, each session naming
the others; and, for the radar (D113), the latest other live session to write one file.

### `SessionActivity.swift` · 80
What one session has been doing: each tool with its
duration once it ends (an end without its start adds nothing), each turn with what
it alone cost from the mod's running total, the newest sixty kept, a tool's detail
one line of at most 120 characters; `record` reads a `ModReport` into it. In memory only: a view of now, not a record.

## `Pocket/`

A project on the phone (D310–D314, approved mock 8): what its pages say, made from plain facts.

### `PocketFacts.swift`
The facts: machines and how they are heard, roles, runs, caps, the goal; how a phone writes dates,
numbers and thousands of tokens.

### `PocketTeam.swift`
The team as a list: the chart's order, a lamp and words per role, its cap's line, «You», Pause all.

### `PocketRole.swift`
A role's page: its buttons and why one is off, holds, the run's card, notes, the cap and its sheet.

### `PocketVerb.swift`
What a phone may ask of a team, what asks the face, what is asked first, the banner of a silent machine.

### `PocketGoal.swift`
The goal's card and sheets, and what they refuse.

### `PocketUsage.swift`
What was spent: the project's card, the figures, the days' chart, limits, runs without a count.

### `PocketRecurring.swift`
A routine's row and sheet.

### `PocketRoad.swift`
What a machine says of a team, turned into these facts in one place (`CrewRole`, `CrewRolePage`,
`SpendUsage`, a goal), and the ask each press becomes; a verb with no road says why.

## `Phone/`

### `GoalWire.swift`
The phone's asks of a machine's team pages: `GoalAsk` (the projects with a team and their chart, a
goal shown or set), `TeamAsk` and `TeamAnswer` (one ask of the crew, spend or goal desk, as v1's
`crew`, `spend` and `goal` and `lampd ask` carry it), `TeamWire` (written as v1 writes it).

### `GoalTree.swift`
A machine's goals as a tree (T-G05): the goals right under one, every goal under its parent, the projects linked to one, numbers without «.0»; `GoalChanges`, a set lampd took making every goal card of that machine read again.


## `Queue/`

### `WaitingQueue.swift` · 300
"Waiting for you" (UX §3, D74): the cards drawn from the rows — a permission, a
question, a turn stuck on one tool, a failed turn, answers to read (one card each up
to two, then one card for all), LampMaster's first open suggestion last with the
count of the rest — in that order, then by age, read from the state the row shows.
An ask the panel holds (D80) is a permission card of its own, carrying its call; a
held question (D86) is a question card carrying its options, a digit choosing one.
A permission card carries what the call would do (D87), from the mod's ask or a hook's.
A card is armed 600 ms after the queue first shows it as it is (`Arming`): an ask's
words are in its id, so a second permission is a new card. The keys: `J` `K` move and stop at the ends, `O` opens, `E` marks read what
there is to read; `A` and `D` answer an ask the panel holds; `S`, `R` and the digits,
and `A` `D` on any other card, answer *unavailable* until the panel has a hand in the
session (D73). A card that leaves without the panel acting on it, if it was an ask,
was answered in the terminal; a held ask is said only when it went back to its
dialog (`returned`).

> **Touching here** changes what interrupts somebody first. A permission must never
> be something `E` reads away: that is a question left unanswered.

## `Reducer/`

### `StateReducer.swift` · 768
`(state, action) → new state`. The densest file in the project.

The order of the checks in `apply`, and it is **not arbitrary**:
1. does it deserve a traffic light? is there a workspace?
2. **is it a subagent lifecycle event?** ← before the rule that discards
3. does it come from a subagent? → discard
4. is it `SessionEnd`? → remove
5. a compaction on a row only the session file lit → rest (D177)
6. map event → state, or discover a new session
7. protection from late signals (`shouldKeep`)

> **Step 2 before step 3** is the subagent correction. Swapping them undoes it,
> silently.

## `Server/`

### `HTTPRequestParser.swift` · 145
A minimal HTTP/1.1 parser. Deliberately not general-purpose: it accepts only what
the hook script sends.

### `SessionsPayload.swift` · 258
The JSON contract. A type **separate** from `SessionState`, so an internal
refactor doesn't break its consumers. ISO 8601 dates, sorted keys.

### `LoopbackGuard.swift`
What the server refuses before any route (D68): a request carrying `Origin`, which
only a browser sends, and a `Host` that is not `127.0.0.1`, `localhost` or `[::1]`,
which is a rebound name. A page on this Mac could otherwise post a signal — `/signal`
still takes one without a token, for old hooks — or read the answers.

> **Touching here** can turn every real client away: the hooks, the mod, the tunnel
> from a node and `curl` send loopback hosts and no `Origin`, and a new client that
> sends either will be refused, logged only under `LAMPBOARD_DEBUG`.

### `AccessToken.swift`
Generation and **constant-time** comparison. The comment at the top says what the
token protects and what it doesn't: read it before quoting it elsewhere.

## `Setup/`

### `HookConfigMerger.swift` · 440
Adds and removes the hooks in `settings.json` **working on dictionaries**, not on
files: the I/O lives in the shell, so this logic — which modifies an important
user file — stays verifiable. Two questions the launch repair asks are answered
here and nowhere else: `lacksToken` (does one of our native hooks miss the current
token?) and `nativePorts` (which listener are they addressed to?). Both read
through the same structural recogniser the uninstaller uses, so neither can claim
a neighbour's hook.

### `HookRepair.swift` · 98
The one rule behind bringing an installation up to the current token, shared by
the local installer at launch and the node's installer at every check: which
events carry ours — under the current name **and** the previous one — which
listener they are addressed to, whether both halves carry the token, and what
shape to keep. Born from watching a test instance on another port rewrite a
shared installation (D48); its own domain case then caught the repair about to
switch message delivery on for everybody, because `isInstalled` claims native
hooks for any path asked about.

### `NativeHookSupport.swift` · 43
Whether a Claude Code takes `type: "http"` hooks: the release that added them
(2.1.63, per the changelog), the boundary, the parsing of `claude --version`, and
the direction an unreadable version falls — open, in those words (D49).

### `HookScriptBuilder.swift` · 172
Generates `hook.sh`, and is the one place the listener's address is spelled:
`target(port:)` is what the script posts to and what `HookConfigMerger.endpoint`
writes into a native hook, so the two halves cannot name different listeners.
`posts(_:to:)` reads it back off an installed script. See
[02 Claude Code](02-claude-code.md#the-hook-script).

### `RewakeScriptBuilder.swift` · 126
Generates `rewake.sh`, the second `Stop` hook that carries a message into a
running session. Its stdout **is** the message; exit code **2** is the send.

> **A separate file from `hook.sh`, not an option inside it.** The two have
> opposite obligations: the traffic light hook must return in milliseconds or it
> delays every turn, and this one waits for minutes.

> **Three defenses against a process that outlives everything**: it arms only when
> a conversation is selected, it gives up after thirty minutes, and a pid file
> stands a second listener down. Every path out is `exit 0` except the deliberate
> `exit 2` — a failing hook can interrupt a Claude Code turn.

### `RemoteInstallScripts.swift` · 264
The Python that runs on another machine to inspect it, write the hook script and the merged settings, or ask whether the tunnel answers. In Core and under test for the same reason the probe is: a promise to another machine has to be readable in one place. The data travels inside the source as base64 — no shell quoting rule is involved. The inspection hands back the text of our script there under both names, so the token is judged here by `HookRepair` and the node is never told one, and the version of the mod LampBoard put there, if any; a domain case runs the real scripts against a home laid out like the node, inspect to apply and back.

### `RemoteModScripts.swift` · 147
The companion mod written onto another machine (D83): the payload — the carried
files, this panel's token, the tunnel's port, the permission key, Claude Code's
own `claude plugin` steps with the folder left for the far side to name — and the
Python that writes it there through `O_EXCL | O_NOFOLLOW` at `0600`, marked as
the tunnel's, on one deadline; refuses a `~/.lampboard` that is a link, another
user's or writable by others, and stops at a machine whose unmarked token or port
belong to a panel of its own. A failed install takes the key back; taking it out
removes the three files only when they are marked ours.

## `System/`

### `Command.swift` · 212
Running an outside tool without being taken hostage by it. The obvious three
lines have two failure modes and both are silence: `waitUntilExit` waits
forever, so a hung `spctl` took the updater with it and nothing was ever going
to appear on screen; and a pipe holds about 64 KB, so a tool that says more
blocks writing while the caller blocks waiting, and neither side is broken and
neither moves. Reading on another thread makes the deadline the only thing that
can end the wait. In Core rather than beside its caller so both failures can be
demonstrated instead of argued about — `CommandSuite` runs a tool that sleeps
and one that writes two hundred kilobytes.

`input` goes to standard input on a thread of its own, for the same reason in
the other direction, and with `F_SETNOSIGPIPE` on the pipe: a tool that exits
without reading would otherwise end this app with `SIGPIPE`. It is how LampMaster
hands `claude` a frame that must not be an argument (D59). `launched` hands the
caller the process id, so an app quitting mid-run can stop what it started.

## `Live/`

### `TmuxSizeRule.swift` · 235
Q7 as commands (D176), as S-D measured them on tmux 3.4 and 3.7c: the phone
attaches with a new client that prints its pid in an OSC and `exec`s tmux, so the
pid is the client's; in the background that client gets `ignore-size` **and**
`detach-client`; the watching iPad attaches with `-f ignore-size`. `TmuxClientMark`
takes the pid out of the bytes. **What you would break**: `ignore-size` without the
detach leaves the Mac as narrow as the phone when a third client is attached;
`resize-window` puts the window in `manual` for good.

### `LiveLaunch.swift` · 247
What the live view runs (D130), decided where a test reads it. `LiveLaunch`
builds the two commands it ever runs, `claude attach <id>` and `claude --bg
[--name]`, refusing an id that is not a job's and a name that would read as an
option; the environment they run in, a short list kept from LampBoard's own plus
`TERM`, `COLORTERM`, `LANG` and a `PATH` that finds `claude`; the id a new
background session prints; and why a start failed, in the person's terms.
`LiveLedger` decides which leftover processes a launch may end: those still
running as the same process, by pid **and** start time. `LiveHeading` is a
window's header, read from the column's state.

> **Touching here** decides what reaches a session. The environment is a list on
> purpose: LampBoard's own `TMUX`, `TERM_PROGRAM` or `CLAUDECODE` would make Claude
> Code believe it runs inside tmux or an editor. And an attach is the only way to
> open a session that is already running: anything else is a second writer.

### `LiveTarget.swift` · 290
What the live view can open (D132): `LiveTarget` is a background job of this Mac,
a session in tmux here or on another machine, or a temporary one run in
LampBoard's own terminal with no tmux (D168), with the command that opens each and
the one offered to copy; `TmuxPlace` is a tmux session, window and pane, any name
tmux gives one (D167), with the pane listing it is read from; `SSHHardening` is
the options every ssh LampBoard starts carries.

> **Touching here** decides what may be attached to. An editor's session is never
> a target: it would be a second writer.

### `LiveClick.swift` · 17
A click on a row whose session is open in a live window brings that window
forward (D140): the most urgent member with one.

### `MoveHere.swift` · 91
«Move to LampBoard» (D135): which sessions may move (this Mac's, in the editor
extension), when (between turns), whether `--bg` will start in their folder (a
trusted folder or parent in Claude Code's settings file, up to the git repository
it is in, which is its own: measured on 2.1.336), and the line to type when it did
not.

> **Touching here** decides when a person's editor process is ended: every check
> must hold before it is.

### `FolderCheck.swift` · 32
Which folders are not there, on this Mac or another machine, asked in one `sh`
that ends on a line of its own, so that a machine that said nothing is never
read as «all there»: the kept projects whose folder went away (drawn nowhere in
the column) and the machine a conversation found by the search was born on.

### `FixedPitch.swift` · 16
Whether a font is fixed-width, measured on four characters rather than taken
from its own flag (D145).

### `VSCodeTheme.swift` · 146
«Like my VS Code» (D144): VS Code's settings read (comments and trailing commas
allowed), the background and text and the sixteen terminal colours from
the profile over the theme, the chat font's fixed-width sibling, and the live
theme made of them.

### `LiveChatFeed.swift` · 55
The read-only transcript's source (D147, D165): where a session on another machine keeps its
transcript, the `tail -F` that follows it there under `sh`, and a buffer that
keeps whole lines only, the last 800.

### `RemoteMove.swift` · 157
«Move to LampBoard…» from another machine (D166): the script piped to `python3`
over ssh that ends a VS Code process there only while it is still the one its
session file names — the same pid at the same start, from `/proc` on Linux and
from `ps` in UTC on a Mac, a zombie counted as ended — and what it answers.
That reading of a start is `startedFunction`, shared with `RemoteEnd` and the
Resume's check. A device's Move (W3) runs under a lock, `~/.lampboard/moving/<id>`
made with `mkdir`: a second Move while it is held is `locked` and ends nothing;
the lock goes at once when nothing ended, after the take-up otherwise
(`unlock`), and one older than five minutes is taken over.

### `LiveSurfaceText.swift` · 30
What may go into a terminal as a paste, the Mac's live view and a phone's terminal alike
(H1.2-10): inside the bracketed-paste marks nothing ends the paste early; without
them a line break becomes a space, so a citation or a mention is never sent.

### `RemoteEnd.swift` · 107
«End session…» from a device that knows the conversation and not its process
(W3): the script finds the session file there, ends its process only if it is
still the one that wrote it (a reused pid is `not-it`), and closes a tmux session
only when one of its panes holds that process and it has no other pane (otherwise the process alone). **What you would break**: a pid
reused since is another program, and gets SIGTERM.

### `NodeActions.swift` · 327
What a device asks of a machine with its action key (W3, §2.6 of the mobile plan),
named as the Mac's bridge will take them in W5: start or resume in tmux (Resume
refused while a live process holds the conversation), End, Move and its lock,
Browse, past conversations, the project's tree, a file, git, the attachments
folder for SFTP, `@name` into the box, the look, `lampd projects`, `lampd agents`
in the person's login shell (D192), a start of another agent. Each command
built from the Mac's own remote scripts, every value checked, Bypass from the
start refused until it is turned on where it is kept. `NodeTerminalCommand`: a
background session's attach and a project's shell.

### `BackgroundAttach.swift` · 50
`claude attach <job>` on another machine (L.A8, R1-24), never a second one
(D130): a lock file held by the process that waits for the attach, let go when it
ends whatever ends it; a second window or device is told so and attaches nothing.

### `RemoteFolders.swift` · 48
The folders of another machine, browsed over ssh to attach a project there (D165):
the listing starts at home or at an absolute path, quoted, and refuses anything else;
the answer says where it stands, then its folders in Finder's order, hidden ones left out.

### `ProjectFiles.swift` · 86
The files of a session's project (D136, now the Hub's, D165): which entries a tree shows and in what order, the
citation `@path#La-b` as Claude Code's prompt reads it, the file the agent is
on (a file tool's whole path inside the folder), the lines a selection covers,
and what the preview shows of a file.

### `NewSession.swift` · 416
Starting a session from LampBoard (D133, D163): the folders a machine's sessions
worked in, a tmux name made from a folder's, and the commands that start Claude
Code in a new tmux session, on this Mac or on another machine, picking a free
name there and turning tmux's status line off. A new conversation gets an id
LampBoard chose (`--session-id`), a past one is taken up by its own
(`--resume`); only an id is ever written into the script. The permission mode
chosen in Settings travels with the start and adds Claude Code's flag (D169), or
the one chosen at that start (D185): Auto when nobody chose (D202). A fork resumes its
original into a new id LampBoard chose (`--fork-session --session-id`, D186).
Another account (`Account`, D187) is a `~/.claude-<name>` folder carrying the
marker `Scripts/claude-account.sh` leaves: the line names it in `CLAUDE_CONFIG_DIR`
only where it exists, and both scripts stop and say so where it does not.
Another agent (`Start.agent`, D192) runs its own line in the same pane, the
person's quotes kept as one word, and its tmux session is tagged with the agent
and LampBoard's id (`@lampboard-agent`, `@lampboard-session`) for its row.

### `StartLine.swift` · 77
The permission mode said to Claude Code by name, only to one that offers it
(D202): the awk that reads `--permission-mode`'s choices in `claude --help`, the
`if` around the line in the person's shell (bash and its kin, fish; any other
starts without), the same for a background start, and the one line shown when the
mode was left out. **What you would break**: a single quote or a backslash in a
line, which fish reads differently once quoted for tmux; a flag passed unasked,
which ends an older Claude Code before it starts.

### `SessionAgent.swift` · 179
The agent a session starts with (D192): Claude Code, Codex, opencode, Antigravity
(`agy`), or a command the person configured (a name and a line, checked: one line,
no control character, never a known agent's name). `AgentRoster`: what a machine
offers — Claude Code always, a known agent only where its program is installed
(along the PATH and where the installers put them, nvm's Node versions included),
then the person's commands — and `lampd agents`' JSON line, read back past what a
login shell prints, a known agent always running the line LampBoard knows.

### `AgentPanes.swift` · 276
Another agent's session as tmux keeps it (D192): `AgentPane` from the tags a start
left (`list-panes` with its format, or the probe's `agents`), one per session, its
row open and at rest while the session is there, named after its agent; never one
for Claude Code. `OpencodeState`: opencode 1.x's own state, from its SQLite
`opencode.db` (`session_v2`, `session_message`): working while an answer streams,
a tool runs or a step asked for tools, ready when a run closed `succeeded` or an
answer finished, failed on `failed` or an error, at rest otherwise; the query and
the small body the probe sends are here, read by the same rule on both sides.
`Tests/opencode/` holds the message fixtures.

### `ProjectList.swift` · 152
The projects attached to the Hub (D163): a folder on this Mac or on another
machine, kept with or without a session; only an absolute folder on a machine
ssh can be given. The list the Hub shows: the attached ones in their order, then
the folders the sessions are in, the latest first, each with its sessions — from the Mac's state, or from a device's rows (`Seen`). Its
file read back keeps only what is valid.

### `ProjectRemoval.swift` · 132
Remove on a project means LampBoard forgets it (rows 74–75 of the Mac round of
5 December 2026). `ProjectRemoval`: the project's sessions, who works there now
(the question names them, and its button says «Stop and remove»), and the state
with each one dismissed, so that what was known before does not bring the project
back to any section of the column. `ProjectSessions`: the tmux panes a removed
project leaves — Claude Code in its folder, below it, or in its copy in the Trash
(the `.trashinfo` that names it), and a start held on the trust question — closed
whole when the tmux session is only theirs, pane by pane otherwise; a shell in the
folder is the person's and stays. lampd's `forget` and the Mac's Remove both use it. `leaving`:
what the Hub lets go of after Remove: the page goes to the Inbox, and the right-hand column
empties when it showed the project (item 104).

### `PastConversations.swift` · 42
What a project offers to take up again (D163): its transcripts, the latest first,
and on another machine only the ones of that folder. The ones a process holds now
come first, marked: they are opened where they run, never taken up again, which
would make a second writer.

> **Touching here** writes a shell command that runs on someone else's machine:
> every word from a folder or a name goes in single quotes.

### `LiveTheme.swift` · 165
The terminal's looks: presets of backdrop, card and text, the VS Code ones with
their sixteen ANSI colours, a font size kept between 10 and 24 points, and the
contrast every preset is held to. Custom (D148, D167) is every colour picked —
background, text, cursor, selection and the sixteen, named with what Claude Code
mostly paints with each; sixteen not picked are VS Code's for that background.

## `Workspace/`

### `TunnelRefusal.swift` · 83
Which machine is actually at fault when a reverse tunnel cannot bind. ssh says
*"remote port forwarding failed for listen port 31000"*, which reads as an
accusation against the other machine; measured once, the port was held by this
app's own tunnel from a previous run, orphaned by the `pkill` the build script
itself recommends. Reads the local process table, matches on the forward
specification rather than on the word `ssh`, and names the pid with the command
that removes it. Nothing is killed automatically: another running panel is a
legitimate owner of that port.

### `RemoteHostList.swift` · 45
The rules for a remote host's name: `isUsable` is an allow-list because the name
becomes an argument to `ssh` — one starting with a dash would be read as
*options* — and `parse` reads the old `~/.lampboard/remotes` file, imported
once into the preferences on upgrade (D24). The hosts themselves live in the
Settings window.

### `RemoteProbeScript.swift` · 316
The script that runs **on** the other machine, in one piece and under test. It is a
promise made to a machine we do not control, and the shape it prints is what
`RemoteSessionsDecoder` parses — if the two drift, activity silently falls back to
the session file, which is the frozen one.

Beside the sessions it lists another agent's tmux sessions by their tags, with
opencode's last messages where its database is (D192).

It reads the session's **own** transcript, found by its id when a worktree filed
it elsewhere, and sends its tail; the decoder dates the session by the tail's last
timestamp (`TranscriptActivity`), the files' dates only as a fallback. It used to
take the newest file of the whole project folder, and Claude Code appends records
with no timestamp to every open session: rows quiet for days read "10h".

> **Why the work happens there.** Two of the three facts a row needs are only true
> where the processes are: whether the pid is alive, and when the transcript last
> changed. Deciding here from shipped files would answer both about the wrong
> machine.

### `RemoteWorkspaceResolver.swift` · 78
Which folder a row on another machine belongs to: the node's editor window that
contains the hook's `cwd`, resolved by the same function as a local row; failing
that the session file's folder, written once, wherever the `cwd` has gone since
(D183); failing that the `cwd` itself. Born from a row called "experiment" whose
window was called `simlab` (D51). A session the person moved goes where it was
moved before any of that (D184); `mayRehome` says when a row found over there is
to be resolved again, which is only on a move or a move taken back. A file read
with no host is the reading machine's own, which is how `lampd` reads itself.

### `SessionMoves.swift`
A session the person moved to another project (D184): one file per session,
`~/.lampboard/moves/<id>`, holding the folder, on the machine the session runs
on — which every screen reads, through the probe. A move to the folder the
session started in takes the move away; an id that could climb out of the
directory is refused. `ownSession` finds the session a command runs in among its
ancestors: what lets a Claude asked to move itself do it without knowing its id.

### `RemoteAdoption.swift` · 60
Which sessions another machine's probe reports become rows before they speak
(D137): a terminal's, with a conversation, while terminal sessions are shown; and
the row each starts as. Also the names the probe gives rows on that machine that
have none, such as a row its hooks made before the first probe (D189).

### `RemoteSessionsDecoder.swift` · 180
The other machine's answer, entering the domain. Validates like
`HookPayloadDecoder`, with one difference: **a single bad record is skipped, not
thrown**. The output comes from a Claude Code version we do not control, and one
unparsable entry is not a reason to blank a whole host.

### `WorkspaceResolver.swift`
`cwd` + locks → which window. `window(hosting:)` also returns **which editor**,
because Cursor's bundle identifier differs from VS Code's.

### `WindowTitleMatcher.swift` · 137
Scores 100/50/10, plus 1000 for a Remote-SSH window whose label is a name the host is known by. It lives in Swift rather than inside AppleScript precisely so
it can be verified without opening windows.

### `IDEKind.swift`
The table of recognized editors: declared name, bundle, process name.
**Deliberately short** — see [N3](04-decisions.md#n3--jetbrains-and-the-other-ides).

### `IDEWindow.swift` · `LiveSession.swift`
The two parsers for the on-disk files. A session's `movedTo` is the folder the person moved it to (D184), never its `cwd`. A live file's `jobId` — a background
session's folder under `~/.claude/jobs/` — is kept only when it is fit for a
shell (AV2). The file's `status` is kept as Claude Code's word (`FileStatus`:
`busy`, `shell`, `idle`, `waiting`, or one not known yet), and `statusFromFile`
is the one rule for a row nobody announced: `waiting` needs you (amber),
`shell` is paused (blue), `busy` with the transcript's turn ended (known only
where a probe sent the tail) is paused, otherwise working; the rest is idle.
`statusForAHeardRow` is the same without amber, for the Mac's rows, whose hooks
carry the question. **What you would break**: reading the field as a yes/no
for `busy` draws a session paused on a background shell resting where the Mac
draws it blue (build 3), and collapsing busy-with-the-turn-ended draws it
resting or yellow. Its `idle` carries the moment it began (`statusUpdatedAt`): a row lit only
by the file goes back to rest when the file has said `idle` for a minute (D177).

### `SessionDeepLink.swift` · `AppleScriptString.swift`
The extension's URI, the policy that sends it only to sessions the extension
hosts (`DeepLinkPolicy`: entrypoint `claude-vscode`, or unknown), and the
escaping of titles inside a script.

## `Hub/`

The rules of the Hub (D149), the window of columns that took the Plancia's place:
what it may read of a project, and what a file dropped on a session becomes. The
session itself is its own terminal at the Hub's centre (D162). The App's `Hub/`
draws them.

### `ProjectAccess.swift` · 254
The Hub's look into a session's project (D156): a tree, a file, what git says, a
search, a shell — on this Mac from the disk, on another machine through the
panel's own ssh, never through the session's mod. Every path is held inside the
project's folder: relative, no `..`, no leading dash that would read as an option,
no control character; a file that resolves outside it through a link is refused
where it is read, here by the app and there by the script. Also how a file is
shown: code with its highlighter's language, Markdown as Code or Preview, an image
or an archive not as text.

### `ProjectAttachments.swift` · 40
A file dropped on a session whose folder is on another machine, where a path of
this Mac means nothing (P11): a plain name of its own in the project's
attachments, out of git, never hidden and never one already there, and the
`@path` that cites it.

### `MarkdownBlocks.swift` · 197
A Markdown file cut into the blocks the Hub's preview draws (D161): headings,
paragraphs, lists with their depth, quotes, fenced code (a longer fence holds a
shorter one), tables and rules, with inline marks left in the text for the drawing
to read. Pure and quick, so a README of a hundred kilobytes is parsed off the main
thread once per file.

## `V1/`

The protocol the iPhone and iPad read, written once (D174): every source serves
it with this code and every client reads it with this code. A source provides
its state and a transport; nothing else in it is its own.

### `V1Protocol.swift` · 87
The numbers both ends agree on: the version and `minClient`, the ping interval
and its range, and when a client calls what it shows old — two intervals **and
five seconds** (E13), because one lost ping at a 15-second interval leaves exactly
30.00 s of silence and the threshold without the margin raised a false alarm on
that line. Also the kinds of source, the identity a source gives itself (a name,
never a host name), and what a connection's key may do.

### `V1Frame.swift` · 115
The frame on a byte stream: the length, a space, the JSON, a newline. The reader
refuses a header that is not a length and a frame over 4 MiB before buffering it,
and once out of step stays failed. `pieces` cuts writes at 32 KiB: swift-nio-ssh
does not split a write larger than the channel's window (S-R, 9.5 MB sent nothing
in 30 s).

### `V1Requests.swift` · 275
What a client asks — `hello`, `state`, `events since`, `transcript`, `cmd`,
`push.register`, `devices` — and what each must hold. The commands are only the
low-power actions (R4): nothing a read key sends can start, stop or answer
anything, and anything else does not even decode.

### `V1Replies.swift` · 368
What a source says: `hello` with **the age of its state** (the failure this
project's Linux machine is known for is a service alive on a state nobody
refreshed), the state with its journal and `null` rows for "never known" (D21),
the numbered events, pings carrying the last number sent, the transcript that
always says how much it left out, and the refusal codes.

### `V1Row.swift` · 221
A row: the read endpoint's `SessionSnapshot`, the fields the phone needs beyond
it, its source and its owner — flat in one JSON object, so the snapshot stays the
one place its fields are defined. `stateBasis` says when the state was read
rather than heard (D176), and `V1StateBasis.unknowns` words what such a row
cannot show.

### `V1Codec.swift` · 332
The JSON of every message, both ways, with `op` or `type` beside the fields and
the request's `id` repeated as `re`. Tells a malformed request from an unknown op
from a known op with the wrong fields, and keeps the id for the refusal. On the
client's side, `readReply` tells what a newer source added — a kind of reply, an
event or a refusal code this build does not know — from bytes that are no reply:
the first is passed over (an event's number still counts), only the second ends
the connection. Otherwise an app one version behind reconnects for ever.

### `V1Source.swift` · 154
What a machine provides to be served: identity and status, a snapshot, the events
after a number, a transcript, the actions — already validated — and the Registro's
Inbox, which a source that keeps none does not have (D191).

### `V1Service.swift` · 246
The source's side of one connection, bytes in and bytes out, no transport:
`hello` first, a client below `minClient` told and closed, an event stream that
starts with no gap (the journal after what the client holds, or a whole state when
the journal cannot say), a ping every interval, the devices only for the action
key, the Inbox and the day's readings to either key (the person sees everything, ADR-69 Q9), an action on an
item only to the action key, a goodbye on an orderly stop.

> **Touching the stream's start** is where a hole or a double appears. The choice
> between replay and state is made in one step on purpose: a client that asked
> for the state and then the events separately could miss what happened between.

### `V1Client.swift` · 232
The phone's side: what it holds, and when to start again. A network that
disappears does not close an ssh stream (S-H v2: six cuts, none closed by TCP or
ssh), so the client declares its state old by itself and comes back with `since`.
A message that ends a silence longer than the threshold — pings held back by a
suspension, up to 45.7 s late — is not used; bytes on a dropped connection are
thrown away; a hole in the numbers starts the connection again.

### `V1MemorySource.swift` · 182
The reference source: rows and a journal in memory, the actions carried out on
them. What the conformance battery is first run against, what the client is
tested with, and what the demo mode will serve.

### `V1ProbeReading.swift` · 85
One look at a machine that does not serve `v1` yet, over the phone's ssh (D176):
the Mac's own probe and `tmux list-sessions` in one read-only command, read back
by `RemoteSessionsDecoder`. An answer that is not one — no Python, a cut — is
`nil`, never an empty machine; a machine without tmux has `nil` sessions, not none.

### `V1ProbeSource.swift` · 187
The `V1Source` made from those readings, by the Mac's rules for a remote session
nobody announced, as Claude Code's file and the transcript's turn say
(`LiveSession.statusFromFile`): needs you (amber, no question with it) for
`waiting`, working for `busy` with the turn open, paused (blue) for `shell` or
for `busy` with the turn ended, idle otherwise; one conversation in two
processes takes the more urgent; the context of the transcript's tail, `tmux:<session>` when tmux holds it, and
`stateBasis: sessionFile` on every row. A change is one event; a silent machine
keeps its rows, unreachable, with the time of its last answer; the person's
choices survive every reading. **What you would break**: a guessed amber from a
transcript is a light that lies (D1).

### `PushEnvelope.swift` · 240
What a notification really says, sealed for the relay to carry without reading
(§2.8 of the mobile plan): X25519 between the phone and each source, HKDF bound
to the pair, ChaCha20-Poly1305. `PushReplayGuard` is the extension's memory: an
envelope shows once, never late, never from the future. It is keyed on the pair
whose key opened the envelope, never on what the content says of itself, and a
source's new journal is a new count: a restart with nothing kept must not turn
every notification after it into a "replay". The content carries the news
(`PushEvent`: what the extension picks the category and the interruption level
from), the source's counts for the badge, the widget and the Live Activity, and
the quiet flag of the other devices' copy (Q9).

### `RelayRequest.swift` · 160
The client side of the push relay: the capability a token was given, the three
kinds of push, and the request a source hands over — refused before it leaves
when it is too large, when a background push asks for priority 10, when an
alert carries a Live Activity's fields, or when its bytes contain what the
envelope was meant to hide. A Live Activity push always names a stale date
(fifteen minutes when nothing else is said), its event and, for an end, when it
leaves the Lock Screen. An alert may name a collapse id, which replaces it in
place on the phone, and a `withdraw` (relay 1.1.0) names the alert it takes
away; `PushCollapse` makes one per Registro item, a keyed hash of the item's id
so that the relay never sees a project's name. **What you would break**: a
collapse id written from the item's id puts the project's name in an APNs header.

### `RelayClient.swift` · 295
The relay's routes from the side of a source and of the phone: challenge,
capability, the Live Activity's capability, push, `/health`. Every answer
becomes one `RelayOutcome` (`ok`, `gone` for APNs 410, `quota` with the seconds
of `Retry-After`, `refused`, `unreachable`), which a source puts in `hello`
(`V1RelayHealth`). `healthReport` also reads the relay's `RelayVersion`; `RelayWithdrawal` reads a withdraw on the phone. The bytes go through a `RelayTransport`: `URLSession` on the
Mac and iOS, `curl` in `lampd`. **What you would break**: a 410 read as a plain
refusal keeps sending to a phone that uninstalled the app, for ever.

### `MacBridge.swift` · 408
The Mac as a source, from both ends (W5, D180): `MacRequest`, the closed
vocabulary of the Mac's ssh server — `v1`, `pair`, `attach <target>`, `action
<call>`, `background`, `palette`, the arguments as base64 JSON read back only
through the checks a node's command goes through (`MacTerminalTarget`,
`MacActionCall` into `NodeAction`); `MacPairingInvitation`, the QR code's
`lampboard://pair?…` with the Mac's name, host key, addresses, port and the
one-time code (`MacPairingCode`, twelve characters nobody misreads); the
pairing request and reply; since W5 the reply names the nodes the Mac carried
the device's keys to (`MacPairedNode`: address, port, account and the host keys
of the Mac's own `known_hosts`, read by `MacSSHFacts`, a revoked line never).
**What you would break**: a parse that accepts a line it does not name is a
command from the phone on the Mac.

### `MacNodeLink.swift` · 342
The Mac and a node's `lampd` on the tunnel's own ssh connection (W5, §2.3,
§2.12): the tunnel runs `lampd mac-link` on the node, or a silent wait where
there is none. Down it, one JSON line each (`MacToNode`): where the person is
(`MacPresence`, Q8), the Mac's settings the phone needs for the node
(`MacNodeSettings`: permission mode, the one the phone's starts begin in (D202),
*Send messages*, palette), a panel's
low-power change to a node's row, and once the panel's own choices to merge.
Up it (`NodeToMac`): a heartbeat every 0.3 s and the node's choices when they
change. `MacNodeLinkWatch` turns the beats into the tunnel's port — the next
one after three healthy beats, the hooks' own at the first that says no or
after two seconds of silence — and into "lampd healthy", which makes `lampd`
the owner of the node's rows (§2.9). `X-LampBoard-Event` names each event
`lampd` forwards. **What you would break**: a port handed back on a single
missed beat makes the tunnel flap; one kept on silence loses every hook while
`lampd` is down.

### `RowPreferences.swift` · 192
The person's choices about a node's rows (§2.12) — name, mute, hidden, place,
read, taken off — each with the time it was set, as `lampd` keeps them, the
phone writes them, and from W5 the Mac merges its own into them once: per
field the value written last wins, at a tie the node's (`merged(with:)`).
Here and not in `lampd` so that the Mac reads and writes the same shape.
**What you would break**: a tie won by the Mac undoes what the person did from
the phone the same second.

### `MacNodeSync.swift` · 279
The Mac's side of a node with `lampd` (W5, D182), its rules written as
functions so each is tested and bitten without ssh or a clock. `TunnelPort`:
the tunnel binds the hooks' port when free, the next one when `lampd` holds it
or the beats say healthy, and waits when a stranger is there. `ForwardedByNode`
with `EventLedger`: an event carrying `X-LampBoard-Event` taken once (E3), and
the Mac's own routes — `/next`, `/open`, `/new`, `/chat`, the asks' list and
answers, LampMaster, the Hub — refused when a node forwarded them (R2).
`PushOwnership`: a source notifies only the rows it owns (gate «Nessuna doppia
notifica»). `NodeChoices`: the panel's names, hides, mutes and order as `v1`
commands to the node, the node's choices back as panel changes, a read applied
once and never to a newer answer than the one read, and the one-time migration
of the panel's copy with `.distantPast` dates so the node's own always win.
`MacSleepNote`: the last word before the Mac sleeps, only when something
waits. **What you would break**: a read applied without `readySince` puts out
today's green because the phone read yesterday's.

## `Push/`

What a source decides to notify (W4 of the mobile plan, §2.9), written once so
that `lampd` now and the Mac in W5 ring the same way.

### `PushPlanner.swift` · 315
The Mac's `SessionNotifier` as a pure function over `v1` rows: transitions only
(the first look records, ten amber rows at start are zero notifications); amber
after four seconds in the same spell, once; red on the transition; a finished
turn only for a device that asked; the row's mute, the device's muted projects
and «until»; presence (a device used in the last 45 s shows the column itself,
so nothing rings; a row still waiting when the phone is put away rings then) and the focus hold that says what waited in one line; the
device last used rings, the others get a quiet copy after two minutes if the row
has not moved (Q9). Its memory is `Codable`, kept by the source across restarts.
**What you would break**: the memory emptied at the first look is ten
notifications for what was already so — `bite.sh` commits exactly that.

### `PushPacing.swift` · 67
How often a source updates a Live Activity, and what a relay's «quota» holds
back. `LiveActivityBudget` lets six go at once, then one every 36 s: about 106 in
the relay's hour, under its 120. `RelayHolds` keeps the relay's wait per kind, as
the relay counts it. On 24 October 2026 a node sent 121 updates in sixteen
minutes, and the quota it spent held its alerts back for half an hour.
**What you would break**: a hold for every kind silences a permission question
because the lock screen spent its quota — `bite.sh` commits that, on `lampd`
and on the Mac.

### `RowsAwayLedger.swift` · 63
«While you were away» for a source that speaks in rows: finished turns and
failures counted as they happen, said once in that device's `hello.away`, and
nothing when the column already shows it all.

## `Node/`

What a machine applies to its own sessions without a panel, taken out of the
Mac's store so that the Mac and the Linux service apply the same rules.

### `LiveAdoption.swift` · 71
Where a session nobody announced belongs, and the row it starts as: the editor
window containing its folder, its own folder in tmux or LampBoard's terminal or
in the background, its own folder when terminal sessions are shown, or nothing;
`idle` unless Claude Code's file says otherwise (D141), never amber: the Mac's
hooks carry the question (`statusForAHeardRow`). The process-tree walk is handed in
as a closure, asked only when the answer matters.

## `Manual/`

The agents' manual as a skill (D236).

### `AgentManual.swift`
`SKILL.md` and its references, cut from `docs/09` at its headings; the version, a hash of
the words; the twelve-line contract. `SkillSelection`: the operational skill always, what
was chosen and is nowhere said as missing, a skill the person installed read-only.

### `AgentManualText.swift`
`docs/09-registro-for-agents.md`, written here by `Scripts/embed-skill.py`.

## `Products/`

### `Decision.swift`
A choice with effects: its options, its inputs, and what each effect is, in words.

### `DecisionReader.swift`
A decision read with every problem, and the person's choice read against it.

### `EngineDecision.swift`
The rows beside a decision's request: who proposed it, what it was about, what came of each effect; and an item as it is at a moment.

### `LiveProduct.swift`
A pull request and a service as they are now, beside the product that is kept.

### `ProductArt.swift` · `ProductWords.swift` · `CsvPreview.swift`
What a product looks like on its card before anything is drawn (A-W13): its kind by its ending and then its type, the
treatment, the label, the symbol, a print fitted to its box; when, how much, where it leads (the web's addresses alone,
pictures only of bytes kept here); which of an item's files are said once and which are new; the first rows of a CSV,
bounded in rows, columns and bytes. `lampd item product list` says it as `card`, and `item product preview` gives the rows.

### `ItemReview.swift` · `InboxReview.swift`
An item's work and what it made as its Inbox row carries them (`facts.review`, docs/10): whether the person's verdict is
awaited, the three verbs, the box that offers them, each product's card in words, and «Made», by item (A-A18, A-W02, A-W13, A-W11).

### `MarkdownProduct.swift`
Which delivered files are a text to read and comment.

### `DiffTotals.swift`
How much a commit changed, as git counts it.

### `ProductDraft.swift`
What the work made as it is written (A-W01): `ProductDraft`, `ProductPatch` — a field left
out is not a field emptied —, `FileRef`, a file inside its folder, and `RunProducts`, what a
run's answer shows.

## `Wakes/`

Pure rules of the engine's, whose callers come with lane 2; nothing here starts anything.

### `StopClassifier.swift`
Whether a whole tree of work has stopped, and whether that stop was looked at already.

### `RunContinuation.swift`
A run that only planned or said nothing: taken up again at most twice, then said.

### `WakePrompt.swift`
What a wake reads: the whole brief and history only where the conversation may not have them,
the difference elsewhere, each text once with its owner.

### `RecoveryWords.swift`
What a run started to recover another reads, by cause.

## `Requests/`

What an agent asks in a shape, and the person's answer in it (D237): pure, for `lampd` and
the apps.

### `RequestShape.swift`
A JSON object read field by field, every problem gathered with its place; a field nobody
asked for is one, at its writing.

### `RequestPayload.swift`
The five kinds as values: `QuestionSet`, `Confirmation`, `CheckboxConfirmation`,
`ItemVerdicts`, `SuggestedTasks`; `ItemRequest`, with the fields they share.

### `RequestReader.swift`
A request read from JSON: the kind's schema, its limits, its bounds.

### `RequestResponse.swift`
The person's response against what was asked: refused with every reason, or what it comes
to; verdicts in more than one sitting; the patterns left to check where they can be stopped.

### `RequestWords.swift`
What the agent reads of a response, and the request in plain words where no form is drawn.

### `RequestPlain.swift`
The plain options of a request, for a page with no form, and what a press of one answers.

### `Multiline.swift`
A note whose line breaks came written out.

### `ResolverPolicy.swift`
Who may answer a request: the rule (A-I20), which `lampd item reply` asks.

### `InboxLink.swift`
A link to a view of the Inbox, or to one item (A-U08), read and made: what it does not know is To do,
as Paperclip's `parseAttentionView`. Ported from Paperclip.

### `AudienceWords.swift`
«Who may answer» a request, in words, from the rule lampd keeps of it (A-U05): on its row and its page, never guessed by an app. Ported from Paperclip.

### `ResolverRules.swift`
What a request's row keeps of who may answer it, what is never an agent's (governed), who a request may be addressed to, and the cap of a run on other tasks' requests, with its words (D400, D402).

### `RequestTerminal.swift`
How a request no app draws is answered in a terminal, said on its item (D279).

### `RequestStanding.swift`
A request overtaken by a newer word of the person's, and what its task's end does to it.

### `ItemTarget.swift`
What a request is about: a file, a commit, a page or a named thing, with its version.

### `RequestBound.swift`
The targets of a request at the version it was asked of, as the store keeps them.

### `RequestFacts.swift`
A request as an app reads it beside its row, cut to fit, and whole in pieces (docs/10).

### `RuntimeQuestion.swift`
A session's own question (AskUserQuestion, held by the gate) as the Inbox's card, its answer to the gate while it holds it or else as words, and a request as the runtime that asked reads it back: closed grants nothing, governed or self-approved fails closed (A-I40). Filed by `RuntimeQuestionDesk` (D403).

### `RequiredReview.swift`
The person's review a task needs (A-I41): its deliverables, what is required as one hash, who may change it, and what is still wanting of the newest card of each.

### `MergeConfirmation.swift`
A confirmation that asks only to merge pull requests (A-I29): the pull requests it names, by address or `owner/repo#n`, when every word it is trusted with is a merge's, and none otherwise. Ported from Paperclip.

### `ProductGalleryPage.swift`
«Made» a page at a time (A-W11): the query as Paperclip's validator reads it (thirty by default, one to a hundred, a cursor of this list), the cursor, the starred view by when the viewer starred (a group starred card by card shows those cards), `MadeGrid`: how many cards a row (m3), and whether something new was made on the item looked at, its card to open by itself (A-W13). The Mac's «Made» and item page call it. Ported from Paperclip.

### `ProductPreview.swift`
What a product's card asks its machine for (A-W13): a delivered table's or picture's bytes, by the product's id and never by a path or an address, taken a piece at a time and stopped past their bound; a table's first rows as a card shows them. Ported from Paperclip.

### `WorkReviewRule.swift`
Who may give the verdict on a piece of work in review (A-I27): `anyone`, `not_creator` (not the role that handed it over) or `human_only`, which request is a verdict, what it adds to a request's own rule, and who may loosen it. Kept and read again at every verdict by `WorkReviewDesk`. Ported from Paperclip.

### `QuestionPattern.swift`
A pattern of fixed width matched by hand: what an app may check while the person types.

## `Registro/`

The Registro and its Inbox (ADR-69 of the node's register, "la cosa sola"): what
waits on the person, in one place, without a cap. Plain values and pure rules,
shared by `lampd` (which keeps the file) and the apps (which show the Inbox).

### `RegistroModel.swift`
An item as it is born: its kind (question, only you, problem, decided, delivered,
ready to try, role proposal, blocked, quota exhausted), a stable owner — project and
role, or a conversation with the chain of its ids, never a bare session id — the
account whose agents may read it, the source text copied at birth, an identity key
(the same failure is one item) and an idempotency key (the same write is one write),
options with the recommended one as the proposal, a deadline, a frozen act, the
conversation's position, the closed list of waiting reasons, work products, and for a
role proposal the role proposed (`RoleProposal`).

### `FrozenAct.swift`
What a proposal would do, frozen when asked: typed parts, preconditions, a SHA-256
over both. The class is a rule's, never the agent's word: a table on the type of
step, raised by the command's own words (`PermissionImpact`'s destructive list, a
`git push`), and an unknown step is irreversible; a bundle is its worst part, and
`split` keeps the reversible parts apart from the rest.

### `RegistroEvent.swift`
A line of the file: a new item, a probe, an answer bound to the item, a free
message in a conversation (which answers nothing), resolved, withdrawn, snoozed, given,
seen, a deadline's outcome, closed, relinked, owner gone, a director's note,
rescheduled, an answer's trip to the agent that asked (claimed, delivered,
failed) and a gift's to the agent it was given to, «I did it», what its check said,
the act run by the person, the act split, an item opened again. `RegistroAction`: what the person does,
one small value, with why it cannot be taken.

### `ItemReserved.swift`
The items only `lampd` writes, a cap's card: its identity is its own id under a prefix
nobody else may use. **Touching it** is touching what an agent may say in lampd's name (D258).

### `RegistroFold.swift`
The events read into the items as they stand: a known identity counts up or reopens
the same item within seven days, a repeated write is dropped, a message in
the conversation touches no declared item, a problem closes only by its probe; an answer's
delivery — delivered once, a claim without its result left unknown and never sent
again, failures counted with their note — reset when the item reopens.

### `RegistroSettle.swift`
Whether an agent may settle an item: the person's word last on it, or, for the run that has it
as its work, anything but a question or a step only the person takes that they did not hand
over, which their answer settles.

### `ProbeTrack.swift`
A problem's probe runs: the
five phases — checking for fifteen minutes, broken, back for two passing runs,
history, and can't tell when the probe errs or has not run in its cadence — with
short drops that add up past a fifth of two hours counted as broken.

### `RegistroInbox.swift`
The Inbox at a moment: Broken, Needs you, FYI, History, sorted; the one number,
every item with a deadline included; the headline and whether the beat is too old
to say anything; a question the net found held thirty minutes for its agent; a
blocked item kept for the director, a step only the person can take shown after the
director's window, or at once with a deadline when the director is down; what
"Clear all" may take. `RegistroInboxJSON`: the same for the apps.

### `RegistroInboxJSON+Merge.swift`
The Inbox of several machines as one: «Can't check» when none answered, never an empty green;
each row's id prefixed with its machine so two never collide, the counts added, the beat the
oldest of them, and a language or a tidy said only when they all agree.
`LinkHearing`: a link heard once stays heard through a quiet shorter than `blip` (10 s), so a
single late reply under load never says «Connecting» (items 80 and 99).

### `LinkShown.swift`
What the Hub shows of one machine's link, settled from `LinkHearing`: connecting, healthy, and
«Can't check» set only after a quiet that lasts, and taken back by the link itself when it is
heard again; `nextChange` says when to look again.

### `PersonsWords.swift`
What a card of the person's own says (J4): a first task shows the words they typed or the
way they chose, the chat's own item nothing its agent was told, never the brief lampd gave
the agent. `RegistroInbox`, the excerpt and the attention lines read it.

### `ItemFacts.swift`
What an item's page draws and what can be done to it, worked out on the machine that
keeps it and sent beside the row, optional for either side to predate: the owner's
conversation, the agents it can be given to, the verbs taken now, why, step, link,
check, the frozen act part by part, the deadline's outcome, how it closed, its
timeline.

### `ItemRoute.swift`
Where the person's words about an item go — running, at rest, started by the executor,
nobody and why — as the page says it before they are sent. `ItemDelivery`: how far an
answer or an undo got, and when one that has not arrived is told. `ItemActor`: who an
event's `by` is; only the person's own devices are «you» (D196).

### `ItemShape.swift`
What an item can carry for the person to act (`ItemStep`, `ItemWindow`, `ItemPrior`,
`ItemSignal`), what a second writing of it changes (`ItemAsked`), when its window ends
(`ItemWindow.nextEnd`), what it asks of them (`ItemAsk`, derived for every kind) and where it stands
(`ItemPlace`): time moves nothing to done (D197).

### `ItemVersion.swift`
The version of what an item asks (D200): asked anew, what it asked before kept in its
conversation, an answer to it refused and its words kept, an option's id that says which
version it is of, and `RegistroInboxJSON.changed` for an app that holds words.

### `ItemThread.swift`
An item's conversation: `ItemFile`, a picture told by its first bytes, `ItemMessage`, and
`ItemTrip`, how far the last words got, each stage with what proves it. `HeldWords`: the six
seconds, the app's.

### `ItemFormat.swift`
What an item lacks of its kind's format, warned or refused; `ItemPriors`, decisions already
taken found by their words; `DoneQuery` and `DonePage`, the done items by the page.

### `ItemWire.swift`
The pieces of a picture going up and down, checked, and the language agents write in.

### `AnswerOnce.swift`
One question, one answer (D206): whether a question read in a text is words already in
the Registro, what a conversation had asked properly at a moment, why an answer is not
taken, what a write asks (to tell a retry from another write under its key), and the option's
id as its agent wrote it, without the number 2.6.2 put in it.
### `ItemAudit.swift`
The audit (D235): a line each time an item is asked, asked again, opened again, left or
undone, with its kind, who, why and how many options — never a title, a word or an id.

### `ItemStats.swift`
What the audit counts to, by kind and by agent: `lampd item stats`.

### `RuleStats.swift`
How the person took what the agents proposed, by kind of work (`--rule`): accepted,
rejected, left to expire, reversed, and the options chosen.

### `ItemLog.swift`
A line per thing that happened to an item, read off it before and after the event: a
probe that changes nothing is not a line. `CloseText`, and `GiveTarget`, an agent an
item can be given to.

### `ItemPage.swift`
The page as the Hub and the phone draw it: the kind line, the blocks, the buttons in
order, the timeline, the provenance. An open item in Needs you or Broken always has a
button that moves it forward, or says it leaves by itself — with «Nothing for you to do» before it only while somebody is on it: its conversation runs, or an agent was given it. `ItemWords`: the
sentences of the page and of the rows.

### `InboxStand.swift`
Where a row stands in the three views, also from a `lampd` that does not say; the person's
last words on it, the reply not looked at.

### `InboxList.swift`
The new Inbox's list (D201): the tabs and their numbers, the sections, the lead, what a row
says, the next item, the column's line, the headline other pages point with.

### `InboxDesk.swift` · `AttentionSource.swift` · `InboxBlocked.swift`
How the list is looked at (D354): the groups, the order, the filters as chips, the three kept
views, what is remembered, what was settled without the person; where an item comes from, how
urgent it is, how it ended; somebody's work that is stopped, and what it waits for.

### `RunLines.swift`
Done › Runs (A-A30): the runs that went wrong, `RunHistory`'s lines, as rows of a page of Done.

### `ItemHide.swift` · `InboxHides.swift` · `InboxClose.swift`
What matters of an item and what brings it back when it is put away or put off (D350), the
ninety days (D351), by when, the four reasons nothing is new in it; what is put away here and
not heard back, with its Undo; the menu to close, what is withdrawn in bulk, why it is here (D352).

### `InboxItem.swift` · `InboxTrip.swift` · `ItemButton.swift`
One item as a conversation: who it is with, what it asks, what can be done, its thread, where
the next words go; the boxes that say where the last ones are, and the details. Every button
is one its machine takes.

### `InboxSay.swift`
What one press says and the verb it leaves as; what is said here and not heard back
(`InboxLocal`); what is kept through a crash (`InboxDrafts`).

### `RequestCard.swift` · `CardDraft.swift` · `CardPress.swift` · `CardEnding.swift`
A request of an agent as its page draws it (D345): its body by its kind, what is marked on it
and kept, what a press comes to in the engine's own shape, its few words for the list, how it
ended without its answer, and what a refusal says.

### `CardQuestions.swift` · `CardChoices.swift` · `CardDecision.swift` · `CardBundle.swift`
A form and what it lacks; a list, verdicts, work proposed; a choice with what each option will
do and what came of it; choices that come together.

### `SpokeWatch.swift` · `AgentLanguage.swift`
Whether a line typed in the conversation opened from an item is the person's own (D199); and
the choices of «Language agents write to you in», and whose choice wins.

### `PlainText.swift`
An agent's Markdown as plain words, for a title; and `ProjectName`, the project a
folder belongs to: a worktree's is its repository.

### `RegistroRules.swift`
`RegistroDeadline`: a deadline counts from when the item was seen; only a reversible
frozen act runs, where the project switched it on and once the brake exists, and
only if the conversation did not move on and every precondition still holds — else
held, or "to check"; after a STOP the passed ones come back together.
`RegistroRouting`: in an Org chart team a role's questions and steps for the person
go to the director as `blocked`; the "director not responding" problem.
`RegistroSweep`: a role proposal unanswered for a week becomes "Not now".

### `TurnCapture.swift`
The net over the transcripts: the directives' blocks (`DOMANDA PER <NAME>` or
`QUESTION FOR <NAME>` with its proposal and deadline, `PROBLEMA`/`PROBLEM` with how
it is checked, `RIENTRATO`/`RECOVERED`, a passing probe of the open problem its
words name — never a close); a question in the last paragraph, or each question of the list the turn ends on, addressed to the
person, its title plain words, held back as `net`; not when the agent asked properly in that turn. Labels
in capitals only: «Problema:» in a sentence is prose. A turn the person wrote after
was seen: its questions are not asked again, its problem still stands. Two conversations' same words are
two questions; the same block twice is one item with a counter.

### `RegistroDigest.swift`
The director's digest: a project's changes of class since the last one — roles
blocked and waiting, a problem broken or back, work delivered, a deadline fallen,
an answer given — and a fingerprint taken before any model is called, so a wake
that would read the same digest is skipped (Paperclip's status cards, as a rule).
Progress never wakes the director.

### `Today.swift`
The Today page (D4): the date, a one-line headline, the weather, «To read» (a
digest's paragraphs, each its first sentence with the rest a touch away; any other
kind one line), «Listen» once an episode has a link, what the agents decided or
delivered since yesterday (the Inbox's FYI of the last day), and where the person
left off (the last day's sessions with words, not working). It never asks: what
waits is pointed at with the Inbox's own headline, and an Inbox that cannot check
is said, never read as «nothing to do». No section is drawn for what is not there.

### `TodayReadings.swift`
The day's readings file a node writes, `<folder>/<YYYY-MM-DD>.json` in the
machine's time zone: an array of `{title, kind, text, link|null}`. A missing or
unreadable file is no readings; an entry that is not one — a link that is not a web
address included — is skipped and counted; the size and count are capped.
`TodayJSON`: the readings as they travel over `v1` (`today`) and the Mac's link,
versioned, merged across machines on the latest day.

### `SessionHandoff.swift`
The note a fresh session starts from when a long one is rotated: deterministic, at
most 24 KB, a long entry kept as its start and its end, the newest entries first
into the budget and the rest counted, said to be data and not orders. Ported from
Paperclip's `renderNativeSessionHandoff` (MIT; `Ported/PAPERCLIP.md`).

### `QuotaReset.swift`
When an exhausted account comes back, read from the provider's words — «try again
at 4:30 PM (America/Chicago)», «resets 2am (UTC)», «resets Nov 12, 6pm (UTC)»: a
clock is the next such instant, a date its nearest occurrence, a zone honoured.
Ported from Paperclip's `parseProviderQuotaClockReset` (MIT; `Ported/PAPERCLIP.md`).

### `TranscriptTokens.swift`
What a conversation cost, read from its transcript: each assistant message counted
once, by its id, at the largest usage any of its records reported — Claude Code
writes one record per content block, each repeating the usage — with input, cache
written, cache read and output kept apart, and calls and context per call. Ported
from Paperclip's `createClaudeStreamParser` ledger (MIT; `Ported/PAPERCLIP.md`).

### `SessionRotation.swift`
When a long-running session gives way to a fresh one that starts from the handoff
note (§9): past ~150k of context on its latest call, cold after ~55 minutes idle,
or its CLAUDE.md or AGENTS.md changed since it started; and only between turns,
never with a tool waiting. LampBoard's own rule: Paperclip does not rotate Claude.

### `RunFailure.swift`
Why a headless Claude run failed (D215): `RunTrace`, what it left, into `RunDiagnosis`, one
class and where it comes from. A result that says success is a success; then the result's
own structured stop (turns, budget, shape, startup), the conversation's deterministic
errors, the API error's fields, the words of the run's own records, and standard error only
when there are none; else `unclassified`. Ported from Paperclip's Claude failure
classifiers (MIT; `Ported/PAPERCLIP.md`).

### `RunFailurePatterns.swift`
The words each class is read from, Paperclip's and the corpus's, the result's own messages,
and where to sign in: an address of the provider's own site over https, or none.

### `RunErrorClass.swift`
The closed list of classes and their families: what a class is called in the category of
2.6, whether only a person clears it, whether it drops its session, whether a fresh one
heals it. A value of a later version reads as `unclassified`.

### `ClaudeErrorEvidence.swift`
The structured fields of one API error, from a stream's record, a transcript's, or a
result's: Claude Code's codes and typed kinds (2.1.332's schema), the status, the window
that refused (`ClaudeRateLimit`), and the class they decide alone, or nil.

### `RunFailureCause.swift`
A failure's cause as one closed token (`provider_http_429`, `signal_SIGKILL`,
`exit_code_1`), from codes, statuses and exits only. Ported from Paperclip.

### `ClaudeModelGate.swift`
Which model a run is started with (the spec's, the environment's, Bedrock's own names alone
under Bedrock) and the Claude Code it needs: one too old is refused before a process and
before a token (E6). Ported from Paperclip.

### `RunStopReason.swift`
Why a run ended, in one word, and how long it was given (D216).

### `RunLiveness.swift` · `RunLivenessWords.swift`
What a run moved, from what it left; the words of one that only planned (D215).

### `RunVariables.swift`
What a run's process is told of itself, and the names it never inherits.

### `ItemMonitor.swift` · `TaskWatchdog.swift`
A check to come on an item, when it is due and how it is put off; a role that only checks, its
mandate and the stop it looks at once (D397).

### `AuthorizationScan.swift`
The credentials a text says are ones, after `Authorization` and after `Bearer` (D219).

### `RunPrompt.swift`
What a run is told, its parts in one order; what only a fresh conversation hears.

### `RunGrant.swift` · `RunConfinement.swift`
What the person lets a role's runs do, as a command line; the root one confined sees (D395).

### `RunMail.swift`
A message to a run that goes: its line, its echo; a tool that had not answered (D396).

### `ClaudeEngine.swift` · `AcpPlan.swift` · `MachineEngine.swift`
How Claude Code is run (E-E33): ACP by default, the command line when it is said, never one
for the other; the bridge pinned (`claude-agent-acp` 0.107.3); what a failure of the bridge is
(a sign-in, a quota); the lines the engine adds to the stream. The plan: the CLI's own words
read into an ACP session, a word it cannot give refusing the run, every ask refused.
The machine's engine, as its service runs with it, kept by `serve` for a lampd started over
ssh without the unit's environment (J6): its role pages then say the engine that runs.

### `RunActivity.swift`
Whether a silent run works: two samples of its processes compared, time, disk and who they
are (D216).

### `SystemPrompt.swift`
The text added to Claude Code's system prompt: its limit, and the fingerprint by which a
session given another is left for a fresh one (D217).

### `JSONLines.swift`
An output that has an object a line, read as its objects: the probes and Codex's stream.

### `ClaudeStreamReader.swift`
A run's stream read line by line, once, with nothing kept that grows with it: the session,
the model, the result, the API error and the limit it ended on, the tokens, the receipts,
the files written, whether it did anything. A line ends at `\n` and at nothing else.
Ported from Paperclip's `createClaudeStreamParser`. On a resumed run its ledger and its
dollars are the run's own: what the conversation had spent before is taken off.

### `SessionCarry.swift`
What a resumed conversation had spent when a run began on it, read from its transcript's
last `cost-state`: Claude Code puts it back on resume and its result counts it again (D423).
Taking it off twice, or not at all, is what you would break.

### `ClaudeSetup.swift`
How much of the person's Claude Code a run of lampd's loads: lean (the project's settings,
the skills by `--add-dir`, no MCP server or sub-agent its grant does not name) unless a
team says `full` (D423). Dropping a word here sends every agent's call the person's whole
setup again.

### `StreamRecords.swift`
The JSON objects of an output, a line each: what the probes of the other agents read.

### `OutputTail.swift`
The last bytes of a stream, never cut inside a character, and bytes into lines, an over-long
one dropped whole. Ported from Paperclip.

### `RunWords.swift`
What each class is called where a person reads it.

### `RunEvidence.swift`
What a run left beside its answer, every field optional: the model, the receipts and who is
owed, whether the count is the whole, the signal, the session replaced or dropped, what was
stopped (`RunCleanup`), what the runner did of its own accord.

### `SessionId.swift`
What an id must be before anything is resumed on it (a UUID for Claude Code), how much of it
is shown, and `SessionContinuity`: which session the next run goes on from. Ported from
Paperclip.

### `RunReceipt.swift`
What each model of a run took, all of them or none, and who its dollars are owed to
(D218). Ported from Paperclip.

### `SecretRedaction.swift`, `SecretScan.swift`, `SignedLinks.swift`
Credentials out of a text before it is kept, shown or cut (E20): `SecretRedaction.text`, the
values the run was given in every form, what a name says is a secret (options, assignments,
JSON's fields, escaped or not), what is one by its shape; a link signed for one operation
stays usable. Linear in the text. Ported from Paperclip.

### `RunLogRecord.swift`, `RunLogLines.swift`
One line of a run's log and its moment (E-E19): a JSON object of at most 8 MiB, what it
lacks counted in it. A stream's bytes as whole lines, however the process flushes;
`RunLogCleaner`, what a line becomes before it is written: credentials out of it, a private
key on many lines, a value cut between two reads, the line that is not ended yet.

### `RunLogEntry.swift`, `RunLogQuery.swift`, `RunLogPager.swift`
What a person reads of a record; a page asked for and a page given, by place, tail, filter
and words; the pager, over a file that another is writing: whole records only, holes,
damage and a torn end said, a bounded part of the file for each page. Ported from Paperclip.

### `RunLive.swift`, `RunsPayload.swift`
What a run does now, in a few words, told by its log's entries (E-Q18); the runs as they
travel (`run.live`), and what the person says of a quiet one (`run.quiet`).

### `RunSilence.swift`
How long a run has written nothing, its level, what suppresses it and in which order, the
person's decisions (E-M1, E-M2), and when a run that closed its own work is folded (E-M3).
Ported from Paperclip.

### `QueuedRun.swift`
Whether a run that waited is still wanted: twelve codes (E-Q8). Ported from Paperclip.
Nothing calls it yet: the claim is lane 2's.

### `UsageCheckpoint.swift`
What a run had spent when it was last looked at, and when a checkpoint is due. Ported from
Paperclip.

### `AgentDescriptor.swift`, `AgentSetting.swift`, `AgentRegistry.swift`, `AgentManifest.swift`
The agents the executor can run (D262): `TaskAdapter`, an agent's name, which may be one nobody
knows; what each takes, its settings by their schema, its session's shape, how it is tested;
`AgentRegistry.builtIn`, `lampd`'s own, and the folders' (`agent.json`). Break `AgentDescriptor.problem`
and an agent is asked what it does not do, in silence.

### `RunFolderRule.swift`
Where an agent may ask for a run (E-C1, D370): a registered project's folder or under it, never the home or above it, nor the person's or the machine's own places. Pure; the paths come resolved.

### `AgentGrant.swift`
What the person lets run, and what an agent may start by itself (D262, D263): pure, the files read by
`lampd`. Break `startableByAgents` and an agent starts what it likes.

### `AgentVerdict.swift`, `PlainTaskRun.swift`, `HTTPTaskRun.swift`, `RunInactivity.swift`
What every agent's run leaves, made into the contract in one place: clean words, its items, the
session the next run must not resume, how it was stopped. A program's by its exit, an address's by its
answer (D264). How long a run stands still before it is stopped (the monitor of every agent).

### `AgentAddress.swift`
Where an agent may be asked (D265): public, or a private origin the person named; never link-local.
Pure: the name's addresses are handed in. Break it and a spec reaches the machine's own network.

### `CodexModels.swift`, `CodexInvocation.swift`, `CodexStreamReader.swift`, `CodexFailure.swift`, `CodexTaskRun.swift`
Codex (D263), in `Agents/Codex/`, with `CodexQuota.swift` (what its account has left, as its app-server says it): its models and their efforts, `codex exec`'s words and its sandbox,
its events read line by line, why it failed, its run in the contract, and `CodexFallback.swift`: how a retry after a passing failure goes down its ladder (E-T10). Ported from Paperclip.

### `GeminiStreamReader.swift`, `GeminiTaskRun.swift`
Gemini CLI as an agent (T-L10), in `Agents/Gemini/`: its stream-json read line by line (its words, session, usage and price), what its failures are
(a sign-in, its quota, a session it cannot go on from, its turns spent, the network), its words for a run and its run in the contract. Ported from Paperclip.

### `NousNames.swift`, `NousInvocation.swift`, `NousOutput.swift`, `NousProvider.swift`, `NousFailure.swift`, `NousTaskRun.swift`, `NousGateway.swift`, `NousEnvironmentTest.swift`
Nous Research's agent (E-H1…E-H8), in `Agents/Nous/`. Its public name is said in that folder, in its tests' and in its guide
(`docs/guides/nous-agent.md`) alone: every other file says `.nous` and reads the words from `NousNames`. Its command line and the words it
applies at each call, what it prints read, its provider, its failures, its API server's run read, its environment test. Ported from Paperclip.

### `ClaudeModels.swift`
Claude's models in the order they are shown. Ported from Paperclip.

### `ClaudeLogin.swift`
Signing a machine's Claude Code in from the app (E-N3): the ask and its answer, and what `claude /login` prints read without trusting it: the provider's own sign-in page only, a code that is no key; where the person is in it (LoginPlace), a refused paste keeping the page. Follows Paperclip.

### `RoleEffort.swift`
A role's effort (T-L29): the efforts each Claude Code or Codex model takes, as Paperclip's adapters list them, the person's word kept per role over the team's, and whether a role's page speaks of Claude Code's engine.

### `RoleModel.swift`
A role's model (E-N6): the person's word kept by lampd, or none, and what a picker offers for its agent. A name is never an option.

### `RunToken.swift`, `WakePayload.swift`
A run's token and what it proves of its writer (D267); a wake as data, for any agent (D266).

### `RunLogEntry+Codex.swift`
A record of `codex exec --json` as the log's entries. Ported from Paperclip.

### `TaskContract.swift`, `TaskSpec.swift`, `TaskResult.swift`, `ClaudeTaskRun.swift`, `TaskTokenMeter.swift`
The executor's contract (§13 step 7), shared by every adapter: `TaskSpec` (id,
adapter — `claude`, built in, or `command` with the absolute path of any
executable —, an absolute folder, instructions, a session to resume, max turns, a
token budget, the account's configuration folder) refused when it cannot run, and
`TaskResult` — pass, fail or can't tell, the text, the session, four token counters
and the calls, a failure with its category and a quota's reset, the cost, the
Registro items `TurnCapture` makes from the final text, the files written — every
key written, an absent value as `null`. `ClaudeTaskRun` reads a finished
`claude -p --output-format stream-json` run into it: the session from `init` or the
result, the text from `result.result`, the tokens from the result's per-model
ledger, else one message counted once (`TranscriptTokens`), the failure named by
`RunFailure`, a write the tool refused left out. A pass needs a result that says success and a text (D215); an empty text is a fail
(P5), a stream with no result record can't tell. `TaskTokenMeter`: the same count while the run goes, for the budget. Ported
from Paperclip's `createClaudeStreamParser` and `claudeModelUsageTotals` (MIT;
`Ported/PAPERCLIP.md`).

### `CommandTaskRun.swift`
The `command` adapter's answer read into the contract: the executable got the
spec's JSON on standard input and wrote one object on standard output — `id`,
`outcome`, `text`, `tokens`, `products` required, `session`, `failure`, `costUsd`
optional. Its word is held to Claude Code's rules: a pass needs a clean exit, a
text and no failure, an empty text is «empty result», an answer that is not JSON,
misses a field or names another task can't tell, a run past its deadline can't
tell; the token budget after the fact, the products made absolute, the dates
lampd's, the items `TurnCapture`'s.

### `ExecutorCaps.swift`
The full executor's caps (§10, Q7): one task may spend 5% of the five-hour window,
the automatic runs together 40% of it over five hours on an account that has one,
20% of the week over seven days on one that does not, both when the windows could
not be read; a window read at 80% parks every task until its reset. The shares are
costs, turned into dollars with Q7's measure — a point of the five-hour window
~0.56 $, a point of the week ~5.9 $ —: a run that says its cost is held by its
dollars alone, and its tokens (~157k and ~1.65 M a point) count only when no cost
is known, so a cheap model's millions of cached tokens at a few cents pass. All of
it is configurable (`caps`). A hold says why and when it lifts: a quota or a
sign-in on the account, or the task past its own cap.

### `ItemRefusal.swift`
Why an action on an item was not taken: a code that stays, a sentence, and, when another was
first, who, when and what (A-I34, A-A11). Ported from Paperclip.

### `RegistroUnreadable.swift`
What stands for a line that cannot be read: its item listed with nothing that runs, and one
problem with how many (A-I35).

### `Untrusted.swift`
Words of others as an agent reads them: control characters out, one line, or between fences
longer than any inside (A-M19). Ported from Paperclip.

### `OrderPin.swift`
The order of a list held while the person has their hand on it, and when it may change
(A-U09). Ported from Paperclip. No app calls it yet.

### `OnlyYouGuard.swift`
The brake, as Claude Code's `PreToolUse` hook answers: everything while STOP is on;
root — after any separator, inside a script, over ssh, by its path —, an App Store
or external TestFlight submission (the tools that submit, or a POST; not a word in
a file), a message out (LampBoard's tools to its own sessions are not), a payment, a
key or a secret changed, the brake itself (`lampd resume`, `away`, answering for the
person, `guard.json`); away, a destructive command (D116). `hookCommand`: the hook
as a project installs it, a failure of its own read as «let it go». Categories a project's
directives switch off. Everyday work — builds, a push of one's branch, an internal
TestFlight upload, reading mail — goes on.

## The skills' and the teams' pages

### `SkillsWire.swift`, `SkillsScreen.swift`
A machine's skills as they travel, what is asked of them, and what the Skills pages say (D296).

### `SkillTrial.swift`
A skill tried (T-S14): one try, pinned to its version, its task and folder, what it came to; the words it is given around its input,
with the placeholders Paperclip allows; what its box says. Ported from Paperclip.

### `TeamInstallLine.swift`
A ready-made team put into a project of a machine by its own `lampd team preview|install`: the script, its words, what came back.

### `TeamGallery.swift`
The ready-made teams as cards: their kind, their trust, all that is wrong, what they bring, what is left out.

## `Recurring/`

Recurring work on the screen (the approved mock 6, D295): pure, for the Mac and the phone.

### `RoutineWire.swift`
What a machine says of its recurring work on the Mac's link, what the person asks, what came of it.

### `RecurringWords.swift`
A schedule, a moment, a run and a routine in words.

### `RecurringList.swift`, `RecurringPage.swift`
The list across projects, and one routine's page: rows, notes, states, what a button asks and why it is off.

### `RecurringForm.swift`
The sheet that makes or changes one: its time, its words in braces, what is wrong, what Save asks.

## `Schedule/`

When something runs by the clock, and what is done again and again. Pure: nothing here starts
anything; `lampd`'s round is the caller, when the person turned the routines on (D300).

### `RoutineConcurrency.swift`, `RoutineActivity.swift`, `RoutineHistory.swift`

What a firing comes to when the one before still runs, and what makes two the same work; whether
anything happened since the last one, from the Registro and from commits; the line and the word a
list shows for a run (R05, R06, R14).

### `RoutineAncestry.swift`

Who caused a routine's run (T-R24): the run whose token came with the call, the routine that made
the work that run was on, up to the person, a clock or a caller from outside; unknown when a link
is missing, met twice or past 16 steps and 32 reads. Ported from Paperclip (MIT; `Ported/PAPERCLIP.md`).

### `RoutineRevision.swift`, `RoutinePayload.swift`

A routine as it was at one time, with no secret in it, and the lines that changed; the recurring
work as a screen reads it, filtered (R12, R25).

### `WebhookAuth.swift`, `WebhookDelivery.swift`

Whether a call from outside is from who holds the key, over its bytes; its last call, carried
through a test (R08, R09).

### `RoutineCadence.swift`, `StandingCheck.swift`, `RoleTimer.swift`

How often an agent offers to repeat a task; what a wake tells a role to look at; how often a role
wakes by itself and at most how much in a day (R18, R19, R28).

### `RoutineTick.swift`
What a schedule comes to at a moment, and what a routine's run is of (D229).

### `PlainNumber.swift`
A number as JSON and YAML write it, and when a text is one.

### `Cron.swift`, `CronClock.swift`, `MissedTicks.swift`
Five fields, read strictly, each refusal with its field; the next tick in a zone, found by
walking days; what a change of the clocks does (D225); and how many runs the ticks missed
while the machine slept are worth, at most 25.

### `RoutineVariables.swift`
The `{{names}}` in a routine's title and text: their kinds, defaults, what is missing, and
the words of one run.

## `Catalog/`

A folder of teams and skills, read and judged (`lampd catalog`, `lampd skill audit`). It
installs nothing.

### `CatalogEntry.swift`, `CatalogBuilder.swift`, `CatalogTeamReader.swift`
`catalog/<bundled|optional>/<category>/<slug>`: every file with its kind, size and hash,
what the folder may do, its references, and every problem said together; the manifest kept
beside it, stale or not.

### `SkillNeed.swift`, `CatalogLookup.swift`
The skills a team asks for and what an install would do about each; the values it needs, by
name only; found by id, key or slug; an installed team against the catalog as it is now.

### `ZipArchive.swift`, `Inflate.swift`
A zip read whole or refused, and written the same bytes every time; DEFLATE, with a limit.

### `PlainPath.swift`, `SecretName.swift`, `TeamPackageFiles.swift`

A path judged by its letters; whether a name, or a value by its look, is a secret; what a team from
outside may bring (D303).

### `SkillAudit+Source.swift`, `SkillNeed+Read.swift`

Where a package says it comes from, in whatever shape, and a team's own skills audited; what a
team asks for, read one way by the catalog and by a folder.

### `SkillAudit.swift`
A skill's files looked at before anything is kept: an error stops it (D226).

### `CarriedSkills.swift`
The skills the templates cite, as text (D227). Written by `Scripts/carry-skills.py` from
`Tests/skills`; the suite fails when the two differ.

## `Skills/`

Pure: what `lampd skill` does with the disk and git is in the kit (D228).

### `SkillSource.swift`, `SkillRoster.swift`
Where a person says a skill or a team is, read without running what they pasted, and never
an address of the local network; and the skills a role has: a change of them, a draft that
saves by itself and does not repeat a payload that failed, the list and its labels.

### `PublicHost.swift`
A host as bytes, however it is written, and whether it is one anybody on the internet has.

### `SkillShelf.swift`, `SkillScan.swift`
The skills kept, their versions, which role has which: kept, in conflict, edited, renamed,
copied, removed; and where a project's own are looked for.

## `Interview/`

### `InterviewText.swift`
What a project's first agent says before any model is called: the greeting, the persona,
and the card with two ways to start, refused when broken. The card's ids are fixed.

### `InterviewWire.swift`
An interview as a screen shows it: its stage worked out from what was said and decided, its
questions and answers, the latest proposal's rows and version; and `InterviewAction`, what the
person does to it over the Mac's link (D308). `InterviewAsk` and `InterviewAnswer` carry them on the Mac's link (D298).

### `InterviewHold.swift`
What holds a first task's run (J7): a spent week or window, a cap, a pause, STOP; and what the chat
says in place of «reading» — why, when it goes on, and the step, the account picker for a spent week;
lampd's reason said in the person's words, with no task ids and no lampd commands, the team's page
offered where its roles' switch holds it (J2).

### `InterviewRun.swift`
Where a first task's run stands (J2): «reading» only while a run is queued or going; a hold said as
such; a run that failed said from lampd's own class of it (it could not start, its login needs
renewing, no credit, stopped, out of time, an error, cut short), in the person's words, with «Try
again» and the account picker where a login or a credit is the cause; and the card the chat shows, a
failure in place of «Creating» while what was approved is being made.

### `InterviewLines.swift`
The person's own lines in a first chat, kept by project and task, so that one project's words never
show in the next project's chat (J2).

### `FirstTask.swift`, `FirstTaskSkill.swift`

What may be done on a first task before the person's yes, from what is written alone; its brief, and
the skill it follows (O03–O07, D305).

### `StandingChat.swift`
The one conversation with a project's chief: what it is told, and that it is talk, not work.

### `ChatOpened.swift`
What `lampd team chat --json` answers (J2): the open first conversation's task when talking to the
chief goes there, so the Mac opens its page; and the Inbox's To do row of a first conversation that
waits on the person, which opens it.

### `ChiefTemplates.swift`
The chief's HEARTBEAT, SOUL and TOOLS beside its persona (T-O10), the checklist on lampd's verbs.

## `Teams/`

The teams of a project (§4.7 and §9 of the plan "la cosa sola"): the folder that
describes one, the proposals of new roles, the brake on a director's wakes, and the
check that no open work is left with nobody to pick it up. Pure, like the Registro
they read: `lampd team` brings the disk and the clock.

### `Frontmatter.swift`
A markdown file's header between two `---` lines, and the `.lampboard.yaml` sidecar;
what it cannot read stays a string for the validator to name. Ported from Paperclip's
`parseFrontmatterMarkdown` (MIT; `Ported/PAPERCLIP.md`).

### `YamlReader.swift`, `YamlFlow.swift`, `YamlWriter.swift`
The part of YAML those files and the skills' use: maps at any indent, lists, quoted
strings with YAML's escapes, block scalars with their chomping, lists and maps on one
line, a plain text over several. Nesting stops at 64. What the writer writes the reader
gives back as it was: the suite checks it on a thousand texts made to be hard, and on numbers.

### `TeamInstallPlan.swift`, `TeamInstallPlan+Payload.swift`, `TeamRoutine.swift`, `CarriedTeams.swift`

What installing a team comes to, worked out whole before a file is written, and as it is shown
(D304); its recurring tasks as routines, an older schedule as a cron; the five teams carried, read
as a catalog is (F15–F25).

### `DotEnv.swift`, `TeamExport.swift`
The values a team needs, by name, and the `.env` they are set in; the team as a template, with
no secret's value, and what goes is said (D228).

### `TeamFormat.swift`
A team folder in the Agent Companies format: `TEAM.md` (name, description, schema,
the manager), `agents/<role>/AGENTS.md` (a role is its folder; its body is the
instructions; `reportsTo`), skills, starter projects and tasks, and LampBoard's
`.lampboard.yaml` (mode flat or org, the director at the top of the chart, the
account every role inherits, each role's agent, wake, runs, permissions, tokens,
host). Every problem is one sentence naming its file: a reference that leaves the
folder or points outside it, a loop or a chart deeper than eight levels, a director
in a flat team, a role reporting to nobody in an org chart, and the settings that
mean nothing together (I11). A timer on the Mac is allowed, and said. `TeamDiff`:
who enters, leaves and changes in «Change team…», and who inherits a leaving role's
items. Ported from Paperclip's team checks in `catalog-builder.ts` (MIT).

> **Touching here** changes what every team folder may say: the five example teams
> in `Tests/teams/` must stay valid, and each message is compared word for word.

### `RoleProposal.swift`
A new role proposed by a director or a role (piece 15): name, why, instructions,
tools, a budget in tokens a week, whom it reports to, the agent, the expected spend.
Its `role_proposal` item has two options, `add` and `not_now`, neither recommended,
no deadline and nothing to run; `refusal` turns away one that has. Its life —
proposed, preparing, verifying (the «hello» check), ready, or failed, rejected, not
now, withdrawn, changes asked for — moves only by the person for a yes or a no, by the week's rule for
«Not now», by an agent for its own withdrawal. Ported from Paperclip's agent
lifecycle `transition` (MIT).

> **Touching here** can make a role out of a proposal nobody accepted (P13).

### `WakeBrake.swift`
When a role's waiting wakes become a run (piece 5): STOP holds them; the person's passes
at once; the others are gathered and go in one; never two runs within two minutes; one
that only says how things stand is slowed after runs that moved nothing
(`Work/RewakeThrottle.swift`) — the director's own writes are no news. It says when they
go, never which are dropped: each is a receipt of its own (D240). `Ledger` is how a role's
wakes are shown, and how `team-wakes.json` kept them.

### `AssignedWork.swift`
The assigned-work invariant (piece 3): the Registro's open items, each with its own facts
(`Recovery/WorkFacts.swift`): a live run **of its own**, an intent that will start one, or a
wait that is true of something that was looked at; else it is an absence — no path, a block
that names something there is none of, `in_review_without_action_path`, two roles waiting on
each other — and becomes one problem with its identity. What `lampd` itself wrote is a notice,
not work. The facts are read by one reader, `RecoveryDesk.facts`.

### `TeamWriter.swift`
The other way from `TeamFormat.check`: a team written as its folder's files, so that
checking them gives the same team back (`TEAM.md` with its manager and includes, each
`AGENTS.md`, the sidecar with only the settings that differ). `TeamFolder` reads a
project's team files and nothing else — `TEAM.md`, the sidecar, `agents/`, `skills/`,
`projects/` — so a project's README, `CLAUDE.md` or `AGENTS.md` is never judged; it
writes them whole, and moves a leaving role's folder aside, never deleting it.

### `TeamMerge.swift`
A team written over the files it came from (D220, D223): a key edited is the only line that
changes; the keys LampBoard has no name for (`tags`, `requiredSkills`, `owner`, `model`),
comments, order, quotes and line ends stay as they were. A team's scripts and pictures
are never written.

A role's block ends where YAML ends it, by indent: a blank line or a margin comment
inside it is its own (D224). Before a save, the files are read back as the engine reads
them; one that does not say the sheet's team — a role nobody edited included — is
refused, naming the role.

> **Touching here** can lose what a person wrote by hand: `TeamMergeSuite` compares bytes,
> and `TeamMergeFuzzSuite` changes a thousand teams written in every way the format allows.

### `TeamDraft.swift`
The team a sheet edits (New project, «Add a team…», «Change team…»): roles on or off,
Flat or Org chart, the director; the account, the budget and each role's settings
carried as they were; what a role that is off owned passes to the manager. `TeamChange`: the diff in the sheet's words, the heir of
a leaving role's items, and the `project/role` owners `lampd item gone` is given.

### `TeamPickers.swift`
The words of a role's kept settings — when it wakes, how it runs, its permissions —
in one vocabulary for the team's sheets and *Add role* (D193). `TeamChange.runs` and
`TeamLive.how` keep their own words: they are sentences.

### `TeamStanding.swift`
What of a team's settings acts today and what is only kept (D220): each inactive one
with its plain reason, a role's kept values in the pickers' words, what of a template
has no effect, the manager's badge, the rules of «How it works»; each said for who
holds the team (`Place`): a lampd, or nobody, as a folder of this Mac.

> **Touching here** takes a setting back to life or puts it to rest: its control, its
> line in `Contracts/team-keys.json` and its reader move together, and
> `Scripts/check-team-keys.py` says when they did not.

### `TeamCatalog.swift`
The five example teams of `Tests/teams`, carried in the app as templates;
`TeamSheetsSuite` fails when they and the folders differ. They bring no tmux, terminal,
Mac or skipped permissions (J3, T-F24): a role runs as lampd's tasks on the machine.

### `TeamAccounts.swift`
The accounts a machine's lampd knows by name (`lampd team account --json`, J3), read over
ssh, and what is said under the choice: not registered there, or its week spent.

### `TeamLive.swift`
A team as it runs: its chart in order, each role's agent, state (working, needs you,
waiting, resting), what its file says of how it wakes and runs, its cap; the open role proposals; the
brake's log; the absences; the director's conversation from `teams.json`; what each
role spent in seven days, where its machine counts it (`Measure`; `TeamSpend`), never
its cap. `lampd`
makes it and sends it on the Mac link (`NodeToMac.teams`); the Hub's project page
and team column draw it.

### `Bar/HubAsk.swift`
What the Hub's «Search or ask…» lists under the field: LampMaster's conversation when
it is open and empty or named, what the bar found, the words asked of LampMaster.

### `TeamAction.swift`
What the person does to a whole team from the Mac's project page — stop it, resume
it, wake one of its roles now —, carried on the Mac link as `MacToNode.team` and
applied by `lampd` as `lampd stop|resume --project p` and `lampd team wake` do. A
project and a role are names, never paths. Stopping a team holds what is new in it — its
wakes, its tasks' resumes, its deadlines, the steps the guard hook sees —; a turn
already running is not interrupted. A field it does not know refuses the line.

### `ProjectPage.swift`
What the Hub's project page says (the approved mock's `projView`): the line under the
name, the chart's nodes with the director on top, the headings, the director's
conversation first among the project's, and the Rules card read from the CLAUDE.md
New project writes, the team's own measure under «How it works».

### `TeamsConfig.swift`
`teams.json`: each project's mode, director, account, folder and roles, which the
Registro's routing reads; moved here from `lampd` so the Mac writes the same file.

### `NewProject.swift`
«New project…» in four parts: what it is, who pays, the rules, the team.
`CLAUDE.md`'s three lines, its goal and its rules, the `.gitignore`, the POSIX
script that makes the folder on a machine, and `lampd team apply`'s command line.

### `NewProjectDoor.swift`
The four ways into a new project (talk, a task, a team, empty): each one's title, what it
says, what it creates and what follows it; «Start empty» follows with a conversation (item 103).

### `RoleProposal+Payload.swift`
What a proposal may say, read field by field; when it is the same one; its role as written.

### `RoleTemplate.swift`
The words a new role starts from: four templates, the standard ones, how it speaks to the person.

### `RoleHire.swift`
The files a proposal writes into its team, the sidecar added to and not rewritten.

### `RoleBundle.swift`
A role's files: which paths are its own, what is junk, what is binary, the date said
only when it is known.

### `ProjectGoal.swift`
A project's one goal: what, its measure with its target and where it stands, the day,
who answers for it; every change checked whole and a revision more.

### `RoleChain.swift`
Who a role answers to: its managers, the team as a tree, the chain as it
stands with what breaks it and how to mend it, the roles an end leaves alone.

### `EscalationLine.swift`

The escalation path (T-C15): a role's managers up its reporting line that can work, then the
director, then the person; each has 30 minutes, and the page says who has it now.

### `RoleEligibility.swift`
Whether a role may be given work and may be started: its own life, then the managers
above it (`RoleChain.health`), and why not in words (D272).

### `RoleAssignment.swift`
Who may give a role work: nobody to one that is over, an agent to none that is paused, not
back to who handed it down, not out of its reach; the items above one.

### `RoleInteraction.swift`
The person's seven switches of one role on another's items, each on until it is off.

### `AssignmentWake.swift`
What giving an item to a role does: one wake with its key, or why it waits, or nothing.

### `GiveSuggestion.swift`
To whom an item is given first, and a gift's address read and written.

### `RoleNames.swift`
A name that is free among the roles there are; line breaks that came written out.

### `RoleRoster.swift`
The roles as a list: their order, what may be done with each and why not, a copy, the
filters, the badge of a life (`RoleBadge`).

### `TeamApplyWire.swift`
What the Mac writes to `lampd team apply`: the files, and what they were made from (D292).

### `TeamBringIn.swift`
A team already in a folder, brought in as it is (J7): what Attach says of it (roles kept
in tmux, an account the machine does not know or its default sign-in), the edit of its
sidecar the person may choose, written by the Core with the text it was read as, the name
the old file is kept under, the scripts that register it or apply the edit over ssh, and
why Add a team refuses a folder that has one.

### `TeamLimits.swift`
What a role may do and may spend, as the sidecar says them now, kept in an older sidecar
that is put back (D270): the lines that differ, or the sidecar written anew, read again
before it is taken. **Touching** it lets a restore give a role more than it has.

### `TeamRevision.swift`
What changed of a team, role by role and field by field, in a line; two texts' difference.

### `AgentChoice.swift`
The agents a role's file can name: Claude Code, Antigravity, opencode, the person's
own command, Codex only where it is installed. Nothing runs a role by it yet (D220).

## `Crew/` and `Spend/` — the team pages and Usage (D290–D294)

### `CrewWire.swift`
What a team page of the Hub asks a machine (`CrewAsk`), strictly read, and what comes
back (`CrewAnswer`); a change of a team's files with what it was made from.

### `CrewSetupWire.swift`
A project's setup as its team page shows it (E-K7, D411): what `.lampboard/workspace.json`
declares, whether the person let it, the last operations of its runs and the faults among them,
red, and the ports held now.

### `CrewModel.swift`
A role as its page reads it: its life and holds, its run, its cap, what is in line, its
messages, its last runs, why it did not run; a role being set up; a change kept.

### `CrewClock.swift`
A role's own clock as lampd keeps and runs it (E-W21, D404): what the person sets — every,
only with work, woken by anything else, runs and cents a UTC day — and what comes of it now:
next and last ring, today's runs and cents, why it does not ring.

### `CrewWords.swift`
What a role says: the lamp, the words, the holds as a list, the cap's line; a failed
test as one of its causes (`CrewFailure`), from the engine's fixed words alone.

### `WatchdogMandate.swift`
What a watchdog reads when the work it watches has stopped (A-M10): its mandate, the stop, at
most twelve leaves, the person's words under the mandate.

### `CrewWords+Retry.swift`
A retry that counts down, on a role's line: when, why in a person's words, which try (E-T14).

### `CrewCauses.swift`
The engine's reasons in a person's words: who woke, why it waits, why it did not run.

### `CrewPage.swift`
The run's card (going, quiet, stopping, not ended, just stopped), how a run ended, the
last runs, what is said before a role is taken out.

### `CrewChart.swift`
The team as the project page draws it, its filters and legend.

### `CrewBulk.swift`
The bulk settings sheet's words (T-L29): the chosen roles by agent, who changes from what to what, who has it already; the roster's agent filter.

### `CrewLog.swift`
A run's log as lines, its foot, its tries.

### `CrewLogServe.swift`
A run's log held whole, paged as lampd pages it (its end first, earlier a click away, a
filter, a try): the machine «test» answers the Log tab with it, so its controls show
what they do.

### `CrewOff.swift`
Why each control of the mock that lampd has no verb for is drawn off, in the page's words
(BRIEF rule: never a button that does nothing).

### `SpendWire.swift`
What the Usage page asks (`SpendAsk`) and reads: caps, figures, tasks, accounts, gaps.

### `SpendPage.swift`
What Usage says: a cap's card, what is typed for one, a raise and a change, the
periods, the lines, the days, what is not counted.

### `SpendMath.swift`
Two machines' figures as one, with what is missing of both.

## `Probe/`

A role's environment tested before it is trusted (D231): pure parts, the machine's
work in `LampDKit/RoleProbe.swift`.

### `ProbeEnvironment.swift`
Which program a test runs and with which variables: the trusted environment is the
one a run is given, the role's is denied but for what is named; never a relative
folder of the PATH, never a role's proxy or loader.

### `ProbeDiagnostics.swift`
A sign-in link taken out of an agent's output only when it is the provider's own
(`SafeLoginURL`); what a log may say of a test that went wrong (`ProbeDiagnostic`).

### `EnvironmentTest.swift`
A check, a test's status, how a role is configured (`ProbeConfig`), the versions.

### `ClaudeEnvironmentTest.swift`
Claude Code's: how it signs in, read from the names of the variables set; the oldest
version that knows a model; the hello's words and its one outcome.

### `CodexEnvironmentTest.swift`
Codex's: the same, its sign-in file looked for and never opened, a model the account
is refused named.

### `OpenCodeEnvironmentTest.swift`
opencode's: the models it lists, then the hello.

### `GeminiEnvironmentTest.swift`
Gemini CLI's: the names of the variables it signs in with, the hello asked with its own approvals, quota before a timeout, then sign-in.

### `AntigravityEnvironmentTest.swift`
Antigravity's (T-L10): its pinned ACP server's inventory, whose digest is Paperclip's pin, and one ACP turn's answer read as a hello.

### `CommandHello.swift`
A command of the person's own that says in its first lines it answers a hello (`lampboard-hello: --hello`, T-L09): its word, and its answer's verdict. One that says nothing is never started.

## `Lifecycle/`

A role's life (D230): pure values, kept by a `RoleStore`.

### `RoleRunSettle.swift`
What a role's ended run makes of it (T-L20): in error, in fixed words, when it failed or ran out of time; idle again at any other end; a spent quota is no error of the role's. Ported from Paperclip.

### `RoleLifecycle.swift`
What a person reads of a role, over the contract's table (`RoleState`); the fewest commands
from one state to another.

### `RoleStanding.swift`
A role as it stands, its several holds (`RoleHold`), the operation under way, and
the change a command makes of it. STOP and a project's stop are not stored: they are
read where they are, at every question.

### `RoleWork.swift`
The work of its phases: one holder for two minutes, renewed; what is done kept; put
off 2 s doubling to 60, 60 s after an error, parked when only a person mends it.

### `RoleWorker.swift`
Takes roles through their phases, eight at most a pass; a restart repeats nothing.

### `RoleFailure.swift`
Why a phase failed, in fixed words; the verdict on an environment test.

---

# LampBoardApp

It does I/O and draws. **It does not decide.**

## `Work/`
The rules of work and wakes: pure, ported from Paperclip (MIT; `Ported/PAPERCLIP.md`).

| file | what |
|---|---|
| `WakeReason.swift` | why a role is woken: the closed vocabulary with its flags, and the key that makes one cause one wake |
| `WakeAdmission.swift` | what a wake does when it comes: the gates in their order; which run it joins, waits behind or is answered by |
| `RewakeThrottle.swift` | the slowing of wakes that bring nothing, after runs that moved nothing |
| `WakeWords.swift` | what a run reads of its wakes, made when it starts, and its bounds; the wakes folded into one |
| `Checkout.swift` | who may have an item in hand: one run, its role's own; what the engine takes for a wake by itself. **Touching it** can put two runs on one item |
| `RoleSwitch.swift` | whether lampd runs the roles of a team, and not its director alone: off (D333) |
| `SessionRules.swift` · `SessionFingerprint.swift` | which session a run goes on with: its key, what resets it, how long it goes on, its folder, what it was begun with (D334). **Touching it** can send a session back where it was not begun |
| `ContinuationSummary.swift` | where a piece of work stands, made again after each run (D336) |
| `DependencyWake.swift` | one ready state is one key; what its own role said to wait is not woken back; a run that always fails is asked later and later; who waits behind a stall |
| `TimerPolicy.swift` | a role's own clock: off, every, only with work, the day's caps |
| `NextSession.swift` | the session the next run takes up. **Touching it** can send a dead conversation back to every run |
| `RunCancellation.swift` | who stopped a run, and whose word outranks whose |
| `QueueLine.swift` | the order queued runs start in and each one's place; the backoff of a refused claim; when a run nobody picks up is looked at again |
| `ReleasePolicy.swift` | what a run's end does with what waited behind it. `RecoveryDesk+Ends` asks its last rule; what it queues is automatic, so nothing while retries are off (D242) |
| `ContinuationPolicy.swift` | whether a settled request wakes the role that made it, and with what. **No caller yet**: the requests are lane 6's |
| `RetryPlan.swift` | whether a run is tried again, when and in which lane; and the switch, off (D242). **Touching it** can start runs nobody asked for |
| `RetryAllowance.swift` | six an hour for a piece of work and the spacing below it; ten a minute for the machine (D319) |
| `RetryBrake.swift` | the machine's brake on automatic work: when it opens, its tries, how it lets go (D320) |
| `RetryGate.swift` | whether a retry whose time came still may go: the first rule that stops it |
| `RetryAsk.swift` | somebody asks for a run to be tried again: the answer, or why not (D322) |
| `Concurrency.swift` | how many runs go at once; never said is not «no limit» (D321) |

## `Actions/`

### `AskFirst.swift`

An ask-first action (A-I30): a run's call, its canonical words and digest, the words the person
reads with secrets redacted and long words withheld, its states and an hour's life.

## `Attention/`

What the person is shown to look at, made from cards: pure (lane 8, D360–D369). Ported from
Paperclip (MIT; `Ported/PAPERCLIP.md`). **No caller yet** but lampd's own cards: the screens are
lanes ui-cards and ui-lists.

| File | What it holds |
|---|---|
| `AttentionCard.swift` | a card, its order, and one obligation one card: the lead, one placement, evidence folded (D363) |
| `AttentionInbox.swift` | the Inbox's rows as obligations: lampd's failed run leads its role's blocked work, `facts.obligation` (D363) |
| `AttentionHide.swift` | a hide of evidence is its lead's; a search finds a card through its evidence |
| `RequestCollapse.swift` | only the newest ordinary confirmation of an item and addressee (D364) |
| `AttentionExcerpt.swift` | a card's excerpt: its words, not its markdown (D365) |
| `AttentionAge.swift` | stale, and where an old card goes; never withdrawn (D366) |
| `ItemAudience.swift` | who an item is in front of and why, first match, with roles as principals: the why line (A-A07) |
| `InboxToasts.swift` | which arrivals the person is told of: addressed to them, new, once, never the one on screen (A-U19) |
| `RunHistory.swift` | the runs that went wrong, a hundred a page, why and what came of it (D367) |
| `BlockerAttention.swift` | what holds blocked work up, walked to its leaves: cycle-safe, eight deep, a row per terminal blocker with its weight (D363) |
| `InboxCounts.swift` | what a badge needs and nothing more; what could not be read is said; lists bounded (D367) |
| `InboxTidy.swift` | whether agents may put away the person's cards: open as it comes, an allowlist or disabled, by the person's word; the typed denials (D420, which takes the place of D368) |
| `InboxGarden.swift` | the gardening scan: each open card in one bucket, A and B proposed ticked, C unticked, D kept, what cannot be read kept; only what was offered is taken (D420) |
| `ItemAge.swift` | an old card on its page: «Nobody on it for 8 days», why it came, never withdrawn (D366) |
| `ItemComes.swift` | one obligation on its lead's page: «Comes with it», counted once, each in its words (A-A22, D363) |
| `CardStep.swift` | the one step `lampd` writes on a card of its own, read back into one of three verbs and never run as shell (D346) |

## `Limits/`

What an account's limit is and holds: pure (D315–D317). Ported from Paperclip (MIT).

| File | What it holds |
|---|---|
| `AccountLimit.swift` | the limit an account's last runs say, until when, and whether that is a guess. **Touching it**: every phrase of the corpus is a case |
| `LimitResume.swift` | whether work a limit stopped goes on at the reset, and each reason it does not |
| `LimitCard.swift` | the identity of the one card per account and reset |

## `Recovery/`
Work that has no one to take it on: pure, ported from Paperclip (MIT). `RecoveryDesk` in the kit
is its caller, at the end of every look.

| file | what |
|---|---|
| `WorkFacts.swift` | one item's facts and the rule over them: live, pending, settling, somebody else's move, or a violation. **Touching it** decides what is started again |
| `RecoveryAction.swift` | what `lampd` does about an item that went wrong: cause, whose move, next step, tries; how a failed run is continued; the words of each cause |
| `RecoveryPace.swift` | how often a refused state is asked again; the disposition repair's five attempts |
| `RunContinuations.swift` | a run that promised and did nothing, one that left no word, a continuation nobody needs any more |
| `ProcessLoss.swift` | what is known of a process that is gone, whose end it was, and the question about one nobody can prove |
| `FreshContinuation.swift` | what the run that takes up a cut one is told; what went wrong in a role's last runs |
| `SuccessHandoff.swift` | a run that ended well and left its work open. **No caller yet**: the checkout says what it had in hand (E-Q15) |
| `WorkGraph.swift` | what blocks what, to the first leaf with no path; who could look at it. **No caller yet** (E-Q15) |

## `Folders/`

Where tasks work: pure (docs/11, part D; D339–D344). Ported from Paperclip (MIT;
`Ported/PAPERCLIP.md`) where it says so.

| File | What it holds |
|---|---|
| `FolderPolicy.swift` | a project's policy and a task's own settings, as the person set them, and why one cannot be kept |
| `FolderRules.swift` | what the two come to: where, how it is made, how many at once |
| `FolderBranch.swift` | a branch's name from its template, what git would refuse, and the folder it has |
| `FolderFreshness.swift` | whether a task's worktree is still the one its settings ask for, and whether it is as its last run left it. **Touching it** can put a run on somebody's work |
| `FolderGuard.swift` | what was written down of a folder against what it is now; the reasons a run has no folder |
| `FolderTurn.swift` | whose turn it is in a folder; a folder's name is its bytes |
| `FolderHints.swift` | what a run is told of where it works: its variables, its branch, the folder it had before |
| `FolderBrowse.swift` | one folder's folders, read only, and where a machine's projects go: the New project sheet's «Choose…», here and through `lampd folders` |

## `Costs/`

What was spent and what may be: pure (docs/11, lane 4; D255–D261). Ported from Paperclip
(MIT; `Ported/PAPERCLIP.md`) where it says so.

| File | What it holds |
|---|---|
| `CostReceipt.swift` | what a source says one piece of work took; what it did not say is nil |
| `RateCard.swift` | the list prices by model with their day; an estimate with where it comes from. **Touching it**: a price is added, never changed under a version |
| `LiveSpend.swift` | a run that goes on, attempt by attempt: what was known is not taken back |
| `RunAccount.swift` | what a run is charged, from every receipt it ever had; the reading of its kept files |
| `CostRange.swift` | the ranges of a report; the person's week and month in their zone |
| `CostReport.swift` | the sums and their words, what is missing of them, an item's tree |
| `CostKind.swift` | work, conversation, headless, and the system's own; what is owed |
| `BudgetPolicy.swift` | a cap, what it sees, what it refuses, its incidents |
| `BudgetClaim.swift` | what goes on after a raise, and what does not |
| `QuotaRow.swift` | a provider's quota answers read into rows: Claude's, Codex's |
| `TokenCap.swift` | a cap typed by a person, in tokens a week (J6): `300k`, `2M` or `300,000` read, a bare number under a thousand refused with what it would have meant |

## `Engine/`

The engine's contract (docs/11): pure, Codable, no disk and no SQLite. Every row type is
named as its table, every property as its column.

| File | What it holds |
|---|---|
| `Engine.swift` | `EngineRow`, `EngineState` and its table, what an event does to a state, JSON as it came. **Touching it** is touching every lane: docs/11 and its check |
| `EngineRun.swift` | a run's states; the execution, the run, its events, its log, the session of a scope |
| `EngineWake.swift` | a wake's states and an item's place in the work |
| `EngineRole.swift` | a role's life, ported from Paperclip's table (MIT; `Ported/PAPERCLIP.md`), and its holds |
| `EngineDelivery.swift` | the trip of an answer |
| `EngineRequest.swift` | what an agent asks, and what the work made |
| `EngineCost.swift` · `EngineRoutine.swift` | a cost event; a routine, its triggers and its firings |

## Entry point

### `main.swift` · `AppDelegate.swift` · 745
`MainActor.assumeIsolated` in `main.swift` is needed because top-level code isn't
isolated to the main actor, but that is where we are by definition.

The launch settles the token **once**, then repairs the hooks with it, then starts
the server with it — in that order. Each step reading the store for itself is how
the launch that regenerates a burned token would have written the old one into
every hook (D48).

`AppDelegate` wires everything up. `--headless` skips `startInterface()`, and
that is why the E2E suite didn't see the notification crash: it never went
through that branch.

`onMain(timeout:)` is the only writing crossing towards the main actor.

### `AppDelegateNodes.swift` · 40
Away and asleep in every mode, headless included (W5): `AwayMonitor` started
before the interface, every change told to the nodes' `lampd` and to the
phone's notifications (Q8); before the Mac sleeps the nodes hear `asleep` at
once and the phone gets the last word, waiting a few seconds for the relay.

### `AppDelegateHub.swift` · 96
The Hub's wiring apart from the delegate's start: its test routes on the server —
what it shows, opening it, Send typed as the person would, the files column, a
reply as it arrives, the remote index probe — and the other machines'
conversations for ⌘K (M7): every two minutes, each machine's transcripts listed
through the panel's ssh and only their new bytes read, a budget a pass, the newest
first.

### `CodexProcessScanner.swift`
Finds the Codex sessions running here without being told. Codex inside the
ChatGPT app registers our hooks, marks them trusted, runs a full session, and
sends no signal at all: measured, with eight events configured and not one line
in the log. Anything built on hooks alone is blind to it.

So the evidence runs the other way: a live `codex` process holds its rollout open,
the file says which session and folder, the binary says which surface. Returns
`.unavailable` rather than an empty list when the probe could not answer, because
a probe that timed out is not a session that ended.

### `CommandLineStatus.swift` · 111
`lampboard status`: what this machine can see, and what it cannot. Split out of
`CommandLineInterface` at the 800-line ceiling, along a seam that was already
there — everything else in that file **does** something, and this one only looks
and reports. It is the longest single command because reporting honestly means
naming the difference between "none" and "could not be read" every time it comes
up.

### `CommandLineBench.swift` · 54
`lampboard lampmaster bench` (D102): the last saved rounds replayed through the round's
own `claude`, both answers through the round's validator, the comparison printed.
One round's tokens per frame; never on its own.

### `CommandLineDecisions.swift` · 65
`lampboard decide <repo> <text>`, `decisions [repo]`, `undecide <repo> <n>` (D105):
the board changed and read through the running panel, its only writer; `--port`
counts only first or last, so a decision that mentions one keeps its words.

### `CommandLineSearch.swift` · 47
`lampboard search <words>`: the index brought up to date in one go — a person asked
and is waiting — then the conversations that say the words, the best first, each
with its day, its name — printed clean — its id and the words around the match; `--reset`
takes the index away (D88). `lampboard week` arrives here as `search --week` and prints
the week's paragraph (D90).

### `CommandLineUsage.swift` · 69
`lampboard usage`: what the allowance strip would draw, asked once and printed for
this Mac and every node, with the reason when there is nothing. The quickest way
to watch the credential being read without a dialog (D52).

### `CommandLineInstall.swift` · 187
The two commands that write into somebody else's configuration file:
`install-hooks` and `uninstall-hooks`. Split out when `CommandLineInterface`
reached the 800-line ceiling, along the seam that was already there — everything
else in that file reads state or raises a window.

Installing reaches every agent on this machine through `HookSetup`, and prints
the sentence about trust where Codex is present: Codex will not run a hook it has
not been told to trust, and says nothing when it declines.

Three exit codes rather than two. `0` when everything that could be installed
was, `1` when nothing worked, and **`2` when one agent was set up and another
failed** — which used to be `0`, telling a script that had half-installed the
hooks that it was finished.

### `CommandLineMCP.swift` · 101
`lampboard mcp`, the `lampmaster` MCP server Claude Code starts for a session. It
holds nothing: each line is answered by `LampMasterMCP`, each tool call is
forwarded to the running panel with the token, as the hooks do, carrying
`CLAUDE_CODE_SESSION_ID` and the working directory Claude Code gives it. Every
failure comes back as a tool error the calling model can read, never a dead server.
`mcp install | uninstall | status` manage its entry in Claude Code (D63).

### `CommandLineInterface.swift` · 761
The commands and their dispatch: install-hooks, uninstall-hooks, status, selftest, focus, next, open, new, chat, sessions, remote, terminal, rename, mcp, mod, watch, demo-script. `--port` is read only before a `--`, so a watched command's own `--port` stays its own. `new` and `chat` share `runSlotCommand`; `open` stays separate
because a bare `open` lists the assignments, which is a different command wearing
the same name. `focus --dry-run` diagnoses without moving any windows.

### `CommandLineHelp.swift`
The text `lampboard help` prints, moved out of the parser when it reached the
800-line ceiling: it grows with every command.

### `CommandLineWatch.swift`
`lampboard watch [--name N] -- <command>` (D70). The command runs as a child with
this terminal's input and output, and its exit code is returned as its own, so the
wrapper can stand in for the command in a script. Ctrl-C reaches the command —
through an empty handler, because an ignored signal is inherited across exec — and
this process lives to report how it ended. A panel that is not there leaves the
command alone, said once on the error stream.

### `SelfTest.swift` · 287
`lampboard selftest`: the whole chain, link by link — the port opens, a signal
crosses HTTP, decodes, resolves to a workspace, the Accessibility permission is
there, the hooks are registered — and it names the link that broke.

## `App/`

LampBoard as a regular app (D194).

| File | Lines | What it holds |
|---|---|---|
| `Presence.swift` | 66 | the activation policy and every activation, and nowhere else (a gate reads the sources for it); settled before the app runs |
| `AppDelegateApp.swift` | 200 | what opens at a launch and at a second one, the Dock's menu, quitting, the menu bar's entries carried out; `AppQuit`, how a run ends |
| `AppMenuSelection.swift` | 101 | Session and Project filled from what is chosen when they open, and looked at again when an entry is chosen |
| `ConversationMenu.swift` | 95 | one conversation's menu wherever it is drawn (D193): `SessionMenuContext`, what it can do now and doing it, for the menu bar, the column's line, the project page's node, the centre's header and the panel's line |
| `LightsBeside.swift` | 132 | the floating lights beside the Hub: listens to macOS, lets a change settle, fetches them over the Hub when asked |
| `AppPreferences.swift` | 85 | whether LampBoard is in the Dock, where the Hub was and what it was on |
| `AppTestHooks.swift` | 90 | the app around the Hub as a test sees and drives it, under a fake home |

## `Live/`

The live view (D130): background sessions in a terminal of LampBoard's own. Its
chat and its files were removed in favour of the Hub (D165).

### `LiveSurface.swift` · 256
The only file that knows SwiftTerm. `LiveSurface` is what the window sees, an
`NSView` and a few verbs (start, paste, appearance, screen text, end, and since
W5 the program's output handed on and bytes typed in, for a phone sharing the
terminal); `SwiftTermSurface` implements it, over `SharedTerminalView`. Option types characters, as on any Mac
keyboard, because an Italian one reaches @ and # through Option. A paste is
wrapped in bracketed-paste marks when the program asked for them, so `@path`
never arrives as an Enter. Ending sends SIGHUP to the process group, then SIGTERM
and SIGKILL: SwiftTerm's own `terminate()` closes the pty and can leave the child.


### `HubShares.swift` · 85
The Hub's terminals on background sessions, offered to the Mac's bridge (W5): a
phone that asks for a job the Hub has open shares that terminal — its screen,
then its output as it comes, its keys typed in — and no second `claude attach`
starts (D130). Read by the server's threads, every touch of a surface sent to
the main queue.
### `LiveFrameView.swift` · 164
The frame: the theme's backdrop, a header with the session's lamp, name and state,
and the rounded card the terminal sits on, the card's colour being the terminal's
background. «Open again» appears when the attach has ended.

### `LiveWindowController.swift` · 629
One terminal per session, never two: two attaches of different sizes garble each
other. A terminal sits in a window of its own or at the Hub's centre (D162), and
moves between them without a second attach; the Hub keeps its last four chosen
attached and leaves the rest. Opens, starts (`claude --bg` off the main thread,
then the attach), reattaches in place, closes (which detaches), and answers
`GET /live`. Its snapshot composes the frame and the terminal, drawn separately:
drawn together, the terminal's text was clipped away. A file dropped on a
session on another machine is copied into its project there and cited, since a
path of this Mac means nothing over there (P11).

> **Touching here**: closing must end the attach and never the session, and an
> interactive session must never be opened here.

### `NewSessionWindow.swift` · 182
The **New session…** window: where, which folder (the recent ones, a typed path,
the folder picker on this Mac, or browsing another machine's folders over ssh),
what name, the agent and the three choices of `StartChoicesForm` (D188, D192), then Start, in
the Hub (D163). Opened from the panel's ⋯, the Hub's toolbar (⌘N), and «New
session here…» in a project's or a row's menu, with its machine and folder.

### `StartChoicesForm.swift` · 199
What every form that starts a session asks, drawn alike (D188): the agent, only
the ones that machine has, with what its lamp can say (D192); then, for Claude
Code only, kept running or ended when closed (D168), the account (D187), the
permission mode (D185, D202), with Settings' to begin with. Another agent keeps
running in tmux, as itself. Used by New session, Attach a project and Resume,
where the agent is said and not chosen: the conversations are Claude Code's. And `RemoteFolderBrowser`, another machine's folders one level at a time,
for New session and Attach a project.

### `SessionLauncher.swift` · 178
Starts a session in a project (D163): a new conversation or a past one, in tmux on
this Mac (the script run off the main thread, its last line read back as where the
session sits) or on another machine (the ssh terminal itself runs the script). The
Hub shows the session's terminal at once, before its row. A past conversation is
taken up only when no process holds it, by either way of knowing: one writer.

### `LiveFonts.swift` · 25
The fixed-pitch font families on this Mac, the only ones a live window may use
(D142): Claude Code draws on a grid a proportional font would pull apart.

### `VSCodeReader.swift` · 104
Where «Like my VS Code» reads from: the profile in use (by the editor background
VS Code last drew), the colour theme's file in the bundled or installed
extensions, and the fonts on this Mac.

### `LocalTmuxPlaces.swift` · 93
Where this Mac's sessions sit in tmux, asked every ten seconds off the main
thread, so a row's menu never runs a command while it is drawn: one `tmux
list-panes`, and each live session's ancestry walked up to a pane's shell. A
second one lists another agent's sessions by their tags (D192), placed by their
id, an opencode one with `OpencodeReader`'s reading.

### `AgentCatalog.swift` · 44
Which agents a form offers, machine by machine (D192): this Mac's looked up when the
form opens (only the test home's folders under a test), another machine's from its
`lampd agents` over ssh, kept while LampBoard runs; Claude Code alone until it answers.

### `LiveProcesses.swift` · 77
The ledgers of the attaches LampBoard started, one file per instance named after
it, so the next launch ends what a LampBoard that is gone left running and never
touches one that still runs; the start time comes from `sysctl`, in process. Also
raises the limit of open files, which a few terminals reach.

## `Hub/`

The Hub (D149): one dark window in four columns — the sessions, which are the
panel's own rows (D150); the session's terminal at its centre (D162); the project's
files; an open file or the project's shell (D156) — at the deepest step of ⌘⇧L,
where the Plancia was. Every rule it follows is in Core's `Hub/`; this reads,
draws and sends.

### `HubWindowController.swift` · 724
The window: columns in an `NSSplitView`, shown and hidden from the toolbar's
icons, their widths and what is shown kept by macOS between launches. Opens on a
named session and comes in front of every other application's windows, out of
the Dock when it was minimised (a panel's click does not activate LampBoard, and
macOS 14 may not), redraws the sidebar when the panel changes — an order, a name,
a mute —, and on a fake home says what it shows, for the tests.

### `HubWindowShell.swift` · 276
The Hub as the app's main window (D194): dressed for full screen, what it was on and
where it was kept as they change and restored when it opens, hidden into the lights and
back, the first close explained once, and what the menu bar and the lights ask of it.
Full screen is left before the Hub is put away: ordered out of its Space, the Space
would stay, black.

### `HubColumnFoot.swift` · 136
The column's foot (the mock's `.colfoot`): «⋯» with the panel's own menu, what keeps
LampBoard quiet now, Routines, Made and Usage as icons named on hover (a soft rounded
ground under the pointer, Usage red when a cap stopped something), and *I'm away* apart
on the right as a pill with a moon, filled while away (decided 5/12/2026).

### `HubSetup.swift` · 317
Builds the Hub and wires it to the panel, the live view and the Dock.

### `HubModel.swift` · 655
What the Hub needs from the rest of the app, handed in once (`HubDependencies`):
the panel's view, where a transcript is read, the session's project and machine,
the terminal that reaches a session and the live view that holds it, Move to
LampBoard. Then its state: the chosen session, and what the centre shows (D162) —
its terminal, a note while that terminal is in a window of its own, its transcript
read when LampBoard has no terminal into it, LampMaster (D151), or the Inbox (D191). Once a second it
follows a session that becomes reachable, its tmux pane learnt or a move ended. Text proposed to a session (a handoff, a
LampMaster card, `@name …`) waits in its terminal here, never sent (D165).

### `HubViews.swift` · 413
The first two columns: the Inbox's row (D191), LampMaster's row (D151) — its lamp working while a round
runs and green while cards wait, its count, the time of its last round — above the
panel's own rows (D150); then the centre: a header with the session's lamp, name,
folder and machine, and its terminal, seated by `HubTerminalHost` once a session
and given the keys; or the transcript read, with Move to LampBoard and the way to
its own window; and the three lines shown the first time the Hub opens.

### `HubToday.swift`
The Today page in the Hub (D4): `HubTodayFeed` makes the Core's `Today` again when
the readings (every node's `lampd`, and the Mac's own folder under LampBoard's
home), the merged Inbox or the sessions change, and once a minute; the row under
the Inbox — «Today», a grey outlined number that is never a badge, and what the page
holds in a few words; the page at the centre as the mock draws it — the date, one
line, the weather, To read with a line's detail a touch away, Open the digest and
Listen when they have links, Since yesterday, Where you left off (a click opens the
session), and the line that says Today never rings and never asks.

### `HubInbox.swift` · `HubInboxPress.swift` · `HubInboxSay.swift`
The Registro's Inbox in the Hub (D191, D201): `HubInboxFeed` keeps every machine's Inbox as
one and what the person looks at; its buttons and keys; what they write and press, held six
seconds, gone, kept, or given back with the reason.

### `HubInboxLink.swift` · `HubInboxDone.swift` · `HubInboxFiles.swift` · `HubInboxStore.swift`
The machines as the Inbox reaches them, and the one the tests play; the done items by the
page; the pictures up and down, a piece at a time; the drafts on this Mac's disk.

### `HubInboxHands.swift` · `HubInboxStrip.swift` · `HubInboxTest.swift`
What a button does outside the Registro, and the column's row; the item over the
conversation opened from it, and what is told of a line typed there; the tests' report.

### `HubInboxList.swift` · `HubInboxPage.swift` · `HubInboxAsk.swift` · `HubInboxTrip.swift`
The page as the approved mock draws it: the views and rows; an item's header and words; what
it asks, its buttons and their sheets; the boxes with their rail.

### `HubInboxLinks.swift`
`lampboard://inbox/<view>` and `lampboard://inbox/item/<host>/<id>` (A-U08): the app's URL handler
opens the Hub on that view of the Inbox (and Done's place), or on that item; a link before the Hub is
made waits for it. The words are `InboxLink`'s.

### `HubInboxToasts.swift`
The Inbox's notifications (A-U19): `InboxToasts` asked at each Inbox, a system notification for each,
its click opening the item; off with the panel's switch.

### `HubCard.swift` · `HubCards.swift` · `HubCardParts.swift` · `HubCardComes.swift` · `HubCardTest.swift`
The requests' cards as the approved mock draws them (D345): what is said over one, who may
answer; what is marked, refused and asked for whole; its marks, boxes, fields and buttons; the
tests' report and the Hub's picture.

### `HubCardQuestions.swift` · `HubCardChoices.swift` · `HubDecision.swift` · `HubDecisionBundle.swift`
Questions together; a yes or a no, a list, verdicts, a tree of tasks; a choice that says what
it does and what came of it; choices marked one by one and sent together.

### `HubListFeed.swift` · `HubListLook.swift` · `HubListRows.swift` · `HubListStyle.swift` · `HubListTest.swift`
The list as mock 2 draws it (D354): what the person does to it, its View panel, chips, receipts
and states; a group's heading, the place of a row put away, those with nothing new; its notes,
fields and menus; its picture for the tests.

### `HubTidy.swift`
Agents putting away the person's cards (D420): at the head of Archived, whether they may (any agent,
some, never) and which roles; under a card one put away, who and why; an agent's proposal to put
several away, ticked card by card, «Put away N» or «None of them», and none when one changed.

### `HubListClose.swift` · `HubArchive.swift` · `HubListBoxes.swift`
Under an item: by when, the menu to close, the withdrawal and why it is here; the places of
Done, and what brings an archived or expired item back; «Holds N tasks · counted once», what an item holds up.

### `HubInboxThread.swift` · `HubInboxEditor.swift` · `HubInboxParts.swift` · `HubInboxStyle.swift`
The conversation, the composer and the details; its field, which sends on Return, takes
pictures, and never takes the keys by itself; the frozen act, the lamps, the thumbnails; the
mock's colours, lines, buttons and icons.

### `HubFilesModel.swift` · 216
The open session's project as the Hub shows it (D156): its tree, what git and the
session's recent tools say of each file, a search, the files open in tabs, and
whether the last column shows a file or the shell. A session of the same folder
keeps what is open. It publishes only what changed, asks git one question at a
time and nothing while the Hub is closed, reads the tree and the open file again
when git or the session's tools say they changed, and keeps only the latest read
of a file (D161).

### `HubFilesViews.swift` · 206
The third column, the tree with its search and its marks, where a click opens a
file in the last column and a drag carries `@path` to the session's terminal; and the last
column's tabs, the file's path and git letter, and Code or Preview for Markdown.

### `HubDocument.swift` · 403
A file as the last column draws it (D161): made once off the main thread —
Markdown from `MarkdownBlocks`, code from Clarc's highlighter — and drawn by an
AppKit text view that lays out only what is in sight. Lines numbered in a margin
the text view draws itself (AppKit's ruler floats over the content since macOS
14), code kept whole and wrapped past 2,000 characters, the place kept when the
file is read again. What is drawn is reported for the tests.

### `HubProjects.swift` · 341
The label of the Hub's first column and its fold, which lights up if one asks; the
column's data as the views and the tests' report ask for it (`HubColumnData`: the list,
what is known of a project, its name); what a conversation's line says. The sheet that
lists what can be resumed, read off the main thread, takes it up with the same choices
as every start (D188). Its «+ Add» opens the menu of `HubPlusMenu`.

### `HubProjectPage.swift`
The project page at the centre, as the mock draws it: the header with Resume and
New session, the name, its line and goal; the team as an org chart (you, your
conversations, the director, each role with its lamp, state, way of running and
what it spent), the legend, Add role and Change team…; what needs the person here
and the FYI, as the Inbox's rows; the Rules card. Its report is what the tests read.

### `HubColumnList.swift` · 367
The Hub's projects whole (D195, the mock's `.grp`, `.nosess`): the groups, the projects
whose machine does not answer, the filter's note, «No session · N» at the foot, folded and
remembered, and under it the zone «Hidden» (`HubHiddenZone.swift`). One place
takes every drop of the column, with the accent line where it lands: a project by its
heading to another place in the person's order, a conversation by its line among its
project's. What the Hub tells the column is `HubMockContext`.

### `HubHiddenZone.swift` · 108
The zone «Hidden» below «No session»: closed by default and remembered, its header a count
(«Hidden · 1 waiting», a lamp only when one asks); opened, each hidden project drawn as any
other, its sessions running, its menu saying *Show*. A hidden project's heading dragged up
out of the zone is shown again where it is let go.

### `HubHeading.swift` · 280
A project's heading (the mock's `.ph`, `.ph.none`): the chevron when there are silent
ones, the folder (on hover a way to it, filled when kept in Projects), the name, its
facts in the mock's order, «+» and «…» on hover; its card, its menu, its gestures, its
drag, what assistive hands read. Nothing of one conversation.

### `HubColumnRows.swift` · 332
A project's group and the conversations under it (the mock's `.kids .row`, `.row.slim`):
each opens on a click, is dragged to another place of its project or into a terminal to be
asked, keeps its menu and its grip, live; the asks waiting on the person under their line,
ringed under the keys; the panel's card, blink, lamp shapes and marks, each while it holds.

### `HubProjectMenu.swift`
A project's menu wherever it is drawn (D193): `ProjectMenuContext`, what it can do now and
doing it, for its row in the column with or without conversations, the hidden ones, and the
menu bar's Project. *Remove from Projects…* asks here.

### `HubAsk.swift`
The mock's «Search or ask…» with ⌘K and «+»: the panel's own command bar — the same
search of the conversations and the same question to LampMaster —, a conversation
found opening in the Hub, LampMaster's answer over the centre; a bar of its own, so
that typing here leaves the panel's alone. Open and empty it offers LampMaster's
conversation, with words it also asks them as they are. «+» talks to LampMaster, or
starts its conversation again, starts a session, makes a project or attaches one.
LampMaster has no row in the Hub: its cards waiting, or a round that failed, come in
the band.

### `HubAskClicks.swift`
A click anywhere in the Hub window but the field «Search or ask…» and its list closes
the list, as Escape does (item 63), and the field gives the keys back; the click goes on
to what it hit. The field's frame comes from `HubAskModel.frame`, measured in the
column's own space: get the conversion wrong and a click on a result closes the list
before the result is chosen.

### `HubRecurring.swift`, `HubRecurringTest.swift`
Recurring work in the Hub: what each machine said, what was asked and what came back; the tests' machine.

### `HubRecurringStop.swift`
«Stop» on a run going now: the run's task stopped over the Mac's link (D334, D299), said only when the machine says what became of it.

### `RecurStyle.swift`, `RecurParts.swift`
The parity mock's colours, icons, buttons, notes, fields, tabs, toast and bare keys.

### `RecurListPage.swift`, `RecurRoutinePage.swift`, `RecurTabs.swift`
The list and the project's part; a routine's page and Now; History, Changes, Edit and the new one.

### `HubSkills.swift`, `SkillsPages.swift`
The skills in the Hub (D296): what each machine keeps, what is asked of it; the list and one skill.

### `HubSkillTry.swift`
Try it (T-S14, mock 7): what to give it, as which role, on which version; each try as the machine says it, stopped while it goes, deleted once over, again.

### `TeamGalleryPages.swift`
The ready-made teams: the gallery, one team with its files, what joins before it is written; the person's own, in `~/.lampboard/catalog`.

### `TeamPlanRemote.swift`
What joins, before anything is written, as a machine's lampd plans it; and added there.

### `HubInterview.swift`, `InterviewPage.swift`
A project's first conversation (D298): what its machine says of it, read again while it is open, and the page: questions, proposal, yes, change, no, later.

### `HubStartPage.swift`
New project with its four ways to start (D297), and everything the old sheet had under «More». Its folder starts where the machine's projects are, with the field and its problem under the folder.

### `HubFolderBrowser.swift`
«Choose…» of New project: a machine's folders through its `lampd folders`, this Mac's from its disk, the same flow; read only. The tests' hands on the sheet.

### `HubGoalCard.swift`
A machine's project's one goal as its lampd keeps it, shown and set over `lampd ask` (T-G05): m8's framed card, its sentence, number, state chip, bar, by when and who, «New number», «Change» and «What works on it»; a new project's goal kept there too. `HubGoalChanges`: a goal set from this Mac makes every open card of that machine read again, the new parent's and the old one's with them; an open card also looks every three seconds for a change made elsewhere.

### `HubGoalTree.swift`
Under «What works on it» (T-G05): the machine's goals each under its parent, the one shown marked, and the projects linked to this one.

### `HubTeamHow.swift`
«How it works» (the mock's `teamView`): who reports to whom, the director as the
filter, and how the manager wakes — what is so ticked, what is not unticked with its
reason, the kept digest timer drawn not active (D220) —; and a role at rest on a
click (the mock's `runView`): what the machine said of it, read only, and «Run now»,
which leaves the manager a wake on its machine; another role's says nothing starts it.

### `HubCrew.swift` · `HubSpend.swift`
The links of the team pages and of Usage: an ask down the Mac link, its answer by its
id, what was last heard and when; nothing shown as done before the machine says so.

### `HubCrewStyle.swift` · `HubCrewParts.swift`
The approved mocks 4 and 5 as colours, lamps, icons, buttons, notes, boxes, fields.

### `HubCrewChart.swift`
The team of the project page: you, your conversations, the roles with their lives, the
proposed and the unfinished; filters, several chosen, the project's pause.

### `HubCrewBulk.swift`
«Settings for N…» under the chart (T-L29): the chosen roles of one agent given one model, Paperclip's bulk settings sheet; each change lampd's `model` ask.

### `HubLogin.swift`
«Log in on <machine>» (E-N3): the machine's own sign-in started, its page opened, the code pasted back; the token never comes here.

### `HubRolePage.swift` · `HubRoleNow.swift` · `HubRoleLog.swift` · `HubRoleSettings.swift` · `HubRoleHistory.swift` · `HubRoleSetup.swift` · `HubRoleWatches.swift`
A role's page: its header, menu, keys and the question before a pause; what holds it,
its test, its run, what is in line, what it watches (A-M15); its log followed; its settings and instructions,
saved from what was read; its changes; a role proposed and one being set up.

### `HubProducts.swift` · `HubProductPreviews.swift` · `HubMadePage.swift`
What an item made, a card each under its page's boxes, folded and opened by itself when something new is made, with who made it, a picture's thumbnail and a table's first rows asked of the item's machine; and «Made» from the column's foot (m3): by item, its cards three a row, a page at a time with «More», one project, kind or agent or what is starred, each card's star kept by the item's machine.

### `HubRoleClock.swift` · `HubRolesRun.swift`
What wakes a role, as its machine says it: whether it starts by itself, its clock's next and
last ring, its caps of the day, its last wake; the clock's editor in Settings; the team page's
«Roles start by themselves», the person's word for the team (D404).

### `HubTeamSetup.swift`
The team page's «Setup and services» (E-K7, D411): what the project declares, on, off or
changed, its commands and services, the ports held, what went wrong in red; «Let it run» and
«Turn off», the person's act.

### `HubUsagePage.swift` · `HubCapCard.swift`
Usage: overview, caps, accounts, not counted; a cap's card, its raise and its change,
and the caps of a project.

### `HubCrewTest.swift`
The machine «test» of those pages under a fake home, the window drawn by itself, and
the team's chart as a picture.

### `HubClock.swift`
Those pages' now: the real one, or under a fake home the moment a test set, so that a
picture is drawn at the mock's morning whatever day it runs.

### `HubMockStyle.swift`
The approved mock's measures for the views drawn to match it: its line height of 1.4
(SwiftUI's own line measured once), its buttons, links, lamps, chevron, machine chip
and section headings.

### `HubTeams.swift`
The teams in the Hub (§4.3, §4.7): what each machine's `lampd` sends of its teams as
they run (`NodeToMac.teams`; under a fake home also `.lampboard/test-teams.json`), the
teams of this Mac's folders read from the disk off the main thread, and the writes —
`TeamFolder.apply` and `~/.lampboard/teams.json` here, `lampd team apply` over ssh
there; New project's folder, files and git; a role proposal's «Add», which writes
the role and then answers the item (D221), and «Not now».

### `HubTeamColumn.swift`
The open project's team as the last column (the mock's `.ttree`): you, the manager,
the roles under it, each with its lamp, what it does, what starts it and its kept cap; the
role proposals with Add and Not now; the absences; the brake's skipped wakes; and
Add role, Change team…, or Add a team…. `HubTeamText` says it all without SwiftUI.

### `HubTeamPages.swift`
The centre's pages for the teams, drawn as the mock's `.np`: the frame, the sections
and fields; the team editor shared by New project, Add a team and Change team —
where it starts and what of a template has no effect, Flat or Org chart, the manager,
each role's kept settings, not active (`HubInactive`, D220) —; Add a team with the
conversation the manager's items go to (I21);
Change team with its diff, the heir and the owners passed on, before anything is
applied.

### `HubAttachTeam.swift`
Attach's «Its team» section (J7): what lampd will run of the team and what it will not, the
switch of tmux roles to lampd tasks, an account picked or registered on the machine, and
the diff Attach will write, the old file kept beside it.

### `HubTeams+BringIn.swift`
The team already in a folder read for Attach, the machine's accounts, an account
registered, and the team registered as it is or with the Core's edit (J7).

### `HubAccountChoice.swift`
The account a team runs on, chosen from those its machine registered, with what is wrong
with it said plainly (J3); used by New project, the start page and a role's Settings.

### `HubProjectAccount.swift`
An existing project's account on its page (J7): every account its machine's lampd registered,
with its week; «Use it» runs `lampd team account --project p --use n`, which writes `account:` as
team apply does and lets go on what the old account's quota held.

### `HubNewProject.swift`
New project… in four parts — what it is, who pays and who signs (not active yet), the
rules as lines of CLAUDE.md, the team — and what Create will do; Attach a project…: a machine,
a folder, what LampBoard found there (`AttachFindings`), Attach, and a session there
now with the choices every start has.

### `HubTestDrop.swift` · 188
A click, a key and a drop on the Hub as AppKit hands them, made by hand for the end-to-end
suites on a fake home: its own pasteboard, files or text, and a dragging info that
carries it.

### `ProjectStore.swift` · 45
The attached projects in `~/.lampboard/projects.json`, published for the Hub.

### `HubShell.swift` · 113
The project's shell in the last column (D156): the person's own shell in the
project's folder, or `ssh -t` into it on another machine. One per project, kept
while the Hub is open, so moving between sessions loses none. A shell and not the
session: nothing typed here reaches the conversation.

### `ProjectSource.swift` · 224
Where the Hub reads a project (D156): the disk here, or the panel's own ssh there,
one shared connection per machine. Every call runs off the main actor, through
`ProjectAccess`'s rules, and answers nothing rather than something outside the
folder.

### `HubStyle.swift` · 222
The Hub's colours and controls as the LampBoard 2 proposal draws them: one dark
window whatever the Mac is set to, like the panel whose rows it shows (D150); its
buttons, pills, lamps, pop-up lists and the flow layout the bar wraps in.

### `HubTranscript.swift` · 253
The read-only conversation the Hub shows for a session it cannot reach (D165):
`LiveChatModel` follows a session's transcript, a file here read where it was left,
or `tail -F` over ssh on another machine, and turns its lines into Clarc's messages;
`LiveChatView` draws them with Clarc's bubbles and says when the session waits on its
own dialog. It sends nothing: writing goes through the session's terminal, its one
writer, or not at all.

> **Touching here**: the transcript only reads. A chat that wrote anywhere else would
> be a second writer.

### `HubChatTheme.swift` · 31
The conversation in the Hub's colours: the person's messages in a soft blue bubble
on the right, the replies as plain text, tools in thin outlined lines. Clarc's
palette is one for the whole app, so the Hub sets it when its window comes forward.

## `Runtime/`

| File | Lines | What |
|---|---|---|
| `StateStore.swift` | 800 | `@MainActor`, `@Published`, periodic realignment; the Codex probe is started here and awaited nowhere |
| `StateStoreAdoption.swift` | 361 | where a remote conversation sits in tmux, preferring that process when another holds it too, and every place that holds it (D166); where an unclaimed hook belongs — a terminal tab's file, or a background session's, admitted with terminal sessions off and never an editor's (D103) — and the rows nobody announced: the Claude Code sessions already running, Codex from an open rollout, Claude Desktop from its index and transcript. All obey the same two rules — what a probe could not see is never read as gone, and a state nobody reported is never dressed up as one that was |
| `StateStoreAgents.swift` | 39 | the rows of another agent's sessions LampBoard started (D192): this Mac's tmux and each host's probe, open while their tmux session is, at rest unless opencode's state was read and then only forward in time; a silent host keeps them; Codex on this Mac left to the Codex probe |
| `OpencodeReader.swift` | 38 | opencode's state on this Mac (D192): `OpencodeState.query` on its `opencode.db`, read-only with the system's SQLite; no database or no table is no reading |
| `BackgroundJobReader.swift` | 46 | a background row's job file, the one its live file names, read on each poll while a background row exists — never the whole folder, which keeps every job ever run; a file past 256 KB or naming another session is no job, and a job gone clears the row's (D104) |
| `DesktopCodeSessionFinder.swift` | 45 | the Code tab id of a row's conversation, found at the click (D107): every index under `claude-code-sessions`, the folder resolved first because a listing does not follow a link, a file parsed only when its bytes hold the session's id |
| `ClaudeDesktopScanner.swift` | 242 | finds the Claude Desktop conversations running here. Presence is the index and the transcript, never the agent process: that process lives one turn, so a row built on it vanished at the moment there was an answer to read |
| `SessionTerminator.swift` | 97 | finds the process behind a row and ends it when asked. Only where the session names its process, only if that process is alive and started when the record says — checked again after the confirmation, because a pid can be reused in those seconds — and `SIGTERM`, never `SIGKILL`. `ps` is asked with `TZ=UTC`: the file records the start in UTC and `ps` answers local, so comparing the two strings never matched and the menu entry would have been invisible for ever |
| `CodexApprovalReader.swift` | 91 | reads the rollout an event names, to learn who will answer its permission request. The tail first, then the whole file when the tail does not say: measured on an audit of a whole codebase, rollouts of 1.8 MB and 3.5 MB whose only `turn_context` sat outside any tail, and reading only the tail put them straight back to blinking amber. In the shell because it touches a file: the reducer receives the answer, never the path. The tail and not the file, so the cost does not grow with the length of a conversation |
| `CodexProbe.swift` | 27 | an `actor` around the Codex scanner. It spawns `lsof`, and instrumented here it was 80 ms of a 150 ms sweep on the thread that draws. Serialising also means a slow probe cannot have a second started on top of it |
| `SweepCost.swift` | 83 | where one realignment pass spent its time, phase by phase, and `SweepLog` keeping the worst and the average across passes. Added because an audit said the sweep was too slow and neither side could settle it by reading |
| `ModReceiver.swift` | 94 | takes in what the companion mod reports: the ledger beside the column, a measure's context to the reducer as `reported` and its cost as `costed`, the default account's windows to the allowance strip. Never makes a row: a measure for a session the hooks have not announced is dropped. Writes `~/.lampboard/port` (`0600`, staged under a fresh name opened exclusively and without following links, then renamed) for the mod, which is one file for every Mac and reads the port where the hooks have it in their script |
| `Preferences.swift` | 720 | `UserDefaults`, separate domain under `LAMPBOARD_HOME`; imports the previous name's domain once, before anything reads a preference |
| `MobileServer.swift` | 474 | this Mac as a source for iPhone and iPad (W5, D180, D182): the server inside the app, listening only while a device is paired or a pairing code is shown, on a port kept between launches; the column fed to `MacV1Source` as it changes, with each row's place in tmux, mode and order; a device's low-power actions carried out on the main actor; the pairing window and its QR code; the person's yes asked with the device's fingerprints; Forget and Forget all ending the device's connections, and revoking it on every node its keys were carried to; Bonjour `_lampboard._tcp` with the short fingerprint; the relay client for the rows this Mac owns (`MacPushes`), quiet while the person is at the Mac, its last word before sleep; each node's rows owned by its `lampd` while that is healthy, with their age; «Also on <node>» in the pairing's confirmation, and the Mac's settings (permission mode, *Send messages*, palette) for `hello` and for the nodes |
| `MobileSettings.swift` | 84 | the switch «Terminal and actions from iPhone & iPad» (off, Q17) and the server's port, beside the preferences; the host key in the login Keychain, or a file in a fake home |
| `ActivityRecorder.swift` | 34 | what each session has been doing: the mod's reports and the hooks' turn ends folded into a `SessionActivity` per session, in memory, the 64 heard from most recently |
| `AwayMonitor.swift` | 82 | "I'm away" (D114): said from the menu or by the screen locked three minutes (in a fake home only when told); the ledger kept while away, notifications held, and on return the line as a notification and at the panel's foot; every change told to the phone's notifications and to the nodes (W5); started headless too |
| `PermissionDesk.swift` | 237 | Allow and Deny from the panel (D80): each ask the mod posts to `/check` held on the server's queue until the panel answers or its 55 seconds pass, refused at once (`ask`) while the switch is off or the person is away (W5, D182: the dialog at once, in the terminal the phone reaches); the answer from a click, a key or `/check/answer`, taken once; what waits published for the queue and listed by `GET /check`, and which asks went back to their dialog; a question held the same way and answered by the index of the option chosen, never by Allow or Deny (D86); `stage` books the trial's permission with nobody waiting on it, and `onAnswered` tells the tour (D120) |
| `PanelKey.swift` | 87 | the panel's Ed25519 key (D152), which signs the Hub's commands and the panel's hello: the private half in the Keychain, where a session's Bash cannot read it without a dialog, the public half rewritten to `~/.lampboard/panel-key.pub` at every launch; under a fake home both halves are files, so a locked keychain never stops a suite; no key, and the Hub sends nothing rather than unsigned |
| `HubCommandDesk.swift` | 74 | where the Hub's commands wait (D152): each signed, queued for its session, and the session woken through its message box so the mod collects at once from `GET /mod/inbox` — the wake carries nothing but its line, since a box is readable by the user's other processes; `GET /mod/hello` answered with the public key and its signature of the mod's nonce, so a reply's text goes only to the panel that holds the key (D153) |
| `CommandBarModel.swift` | 289 | the bar's state: the text, its results, the selection, whether the field is open (the queue's keys stand down while it is), a "Send to" chosen only with sending on and the text kept when it did not go, an "Ask … without disturbing it" answered where LampMaster's answers show, the index asked a quarter-second after typing stops, the selection following its result when the list reorders, LampMaster's answer and whether it is still being asked, a handoff asked once at a time and the bar closed when it waits in the Plancia, "This week" read off the main actor, one at a time, and shown in the same place — dropped if the bar closed or the question changed before it came; the panel asked to remeasure on every change that can move the bar's height |
| `GlobalHotKey.swift` | 49 | one shortcut that works from any application, through Carbon's hot keys: no permission, where a global key monitor would need Accessibility and see every key typed; a combination another app holds is logged, and the panel's own `⌘K` still works |
| `WaitingQueueModel.swift` | 226 | what waits, between refreshes (D74): the cards, the selection (the most urgent until `J` or `K` moves it, then following its card), when each card was first shown, a redraw when one arms, the asks answered elsewhere for a second; since 1.1 nothing is drawn as cards (U2): the held asks by session for the lines under their rows, the sessions J and K are on for the ring, the bar's count; a local key monitor that takes `J K O E`, `A D` for an ask the panel holds, a digit for a held question's option, and answers the rest of `A S D R 1–9` with a beep until the panel can act in a session (D73) |
| `LampMasterService.swift` | 376 | LampMaster's round from the panel's rows to the suggestions on screen: the five-minute tick, the quick round a turn's end or a failed tool looks for (D72), the kinds passed over switched off (D95), the frame with the allowance strip's quota and the nodes' sessions — one ssh per node, on threads of their own, while LampMaster is on (D94) —, the skip — a tight allowance among the reasons (D93) —, the run — its precedents searched in the index only then, off the main actor (D92) —, the validator, the files, the state the server hands out. Every decision is in Core; this reads, runs and keeps. One round at a time, and one daily ceiling shared by the rounds and the questions |
| `LampMasterConductor.swift` | 275 | LampMaster as a session (D164): its folder prepared, its conversation started or taken up in tmux (never twice while it runs), always in the mode that asks, or started anew after the old one ends (D170), shown on its row; and its hands answered, only for the session LampBoard started as LampMaster: the sessions as facts, a transcript's tail read here or through ssh, a message pasted after its prompt is read empty, Esc, a start that leaves the Hub where it is |
| `LampMasterQuestions.swift` | 209 | what a session asks through the `lampmaster` MCP server: the lookups at once from the cards, `who_knows` and `precedents` naming the index's earlier conversations too (D89, D92), a question through the round's isolated `claude` with Sonnet. A question is **booked** in `asks.jsonl` before it runs, so questions arriving during its minute and a half count it; two at most at once. The session id a call carries is the caller's own word, a label for the per-session limit; the hourly total is the bound |
| `LampMasterRunner.swift` | 94 | finds and runs `claude` for a round or a question — only in the fake home under `LAMPBOARD_HOME`, so a test that forgot its fake fails instead of spending the real one; the pids in flight, held only while they run, so quitting stops them; the box the server reads the state from |
| `LampMasterCards.swift` | 182 | a card for every conversation LampMaster may look at: the panel's rows, and the transcripts closed in the last week. Followed by byte offset like the transcript reader — the tail first, then only what was appended, again from the start if the file shrank. An `actor`, so the reads stay off the thread that draws. The nodes' transcripts are followed the same way by host and path, from what one ssh per node brought (D94) |
| `DecisionBoardService.swift` | 80 | the decision board on disk, `~/.lampboard/decisions.json` (D105): read at launch, written whole through a `0600` file renamed into place, under a lock because the server's threads reach it; an unreadable file set aside as `.unreadable`, not overwritten by the next pin; `/decisions` answered with the board as it now is, or why not |
| `GovernorService.swift` | 58 | the governor's plan on disk, `~/.lampboard/governor.json` (D112): 0600, renamed into place, read again when the file changes, under a lock because the server's threads ask it |
| `LampMasterFiles.swift` | 181 | `~/.lampboard/lampmaster/`: rounds, suggestions with their outcomes, the notebook, the last 200 frames — read back for the bench (D102) —, the last day's questions. The folder is `0700` because the frames quote conversations |
| `SampleStage.swift` | 56 | the sample rows while they are in the panel: when they came, which were clicked, a tick each second for twenty seconds so their colours play out (D126) |
| `TrialStage.swift` | 199 | the demo the screenshots and the end-to-end suite are taken on, behind `--trial` on a fake home only — no menu or setting opens it since 1.1 (D126): an editor lock per invented project, a stand-in process per session — for the Codex one, the app itself run as `codex trial-hold <rollout>` through a hard link, since a Codex session lives only while a process of that name holds its rollout open — a transcript with a title, LampMaster's demo card, then every beat posted to the app's own `/signal`. **Refused without `LAMPBOARD_HOME`**, where it would put invented sessions into the real `~/.claude`; on quit the stand-ins end and the home goes, but only a home `lampboard demo-script` named |
| `SupportDirectoryMigration.swift` | 60 | carries `remotes` and `inbox` over from the support directory of the previous name — both unrecoverable elsewhere, both failing silently |
| `SnapshotBox.swift` | 27 | lock-protected copy for the server |
| `TokenStore.swift` | 78 | `0600` token, **regenerated** if the permissions are wide |
| `LocalClient.swift` | 179 | talks to the live instance for `sessions` and `next`, and for the `lampmaster` MCP server, which waits as long as a question may take |
| `SessionNotifier.swift` | 360 | `awaiting` notifications after a delay, `failed` and (asked for) `ready` on the transition only, so what was already so at launch is not news; anti-duplicate memory, gate; the text from `NotificationText`; while a session is in focus the others wait, said in one notification when it comes off (D110) |
| `TranscriptReader.swift` | 112 | follows one transcript by byte offset; opens on its tail, title from its head; resets when the file shrinks |
| `ContextReader.swift` | 110 | how full the context is, from the same tail, cached the same way — an `actor`, so the seek never lands on the thread that draws |
| `SessionTitleReader.swift` | 16 | the first 512 KB of a transcript, handed to the scanner; what names a terminal row |
| `IDEWindowReader.swift` | 56 | reads the locks and **confirms them against the editor's process**, not the file's age |
| `PeerSender.swift` | 130 | the panel's end of Claude Code's message box (D81): the session's file and key under `~/.claude/sessions/`, read again for every message, used only when the process is running, this user's and the one the file was written for, the files regular, this user's and not links, the key private, the socket this user's; the two lines written down the socket, our half closed, and the box's end of file taken as the receipt; no SIGPIPE; a content of the panel's own, for a side question |
| `PeerAskDesk.swift` | 94 | side questions (D82): which sessions can be asked, from their mods' `start` and `end`; a question through the box — over ssh for a session on a node — with the permission key's proof, and the answer report it waits for — registered before it is sent — a minute at most, put in words when there is no text; whether what came back is the session's answer or what went wrong, so a handoff proposes only an answer |
| `RemotePeerSender.swift` | 22 | into the box of a session on another machine, over ssh, with `RemotePeerScripts` (B3) |
| `SearchIndex.swift` | 438 | every conversation of this Mac, searchable (D88): SQLite FTS5 in `~/.lampboard/index.sqlite`, owner-only, the file itself never a link; each transcript read on from its last offset to its last complete line, 8 MB at most a pass, a shrunk one read again, a budgeted pass newest first within ninety days, only regular files in real project folders; a chunk kept whole or not at all, its offset read under the write lock, two writers waiting for each other; conversations whose transcript is gone pruned; excluded from backups, removable (`--reset`); the hits grouped after `bm25()`; the serial queue taken per file; the prompts since a date, only of conversations active since, for the week's summary (D90); the answers' times of the week, never their words, for the waiting (D109) |
| `RemoteSessionReader.swift` | 113 | asks another machine over ssh; `nil` means no answer, `[]` means nothing running |
| `RemoteCommand.swift` | 162 | runs a Python script on another machine over ssh: one shape, one set of timeouts, errors that name the fix; an answer longer than asked for stops ssh |
| `RemoteTunnel.swift` | 526 | the reverse ssh tunnel per host, kept alive with backoff, on a connection of its own whatever the user's `ControlMaster` says (D83); `ExitOnForwardFailure` makes a taken port a reason, and `TunnelRefusal` says whether that reason is on this Mac; since W5 it runs `lampd mac-link` on the node, reads its heartbeats into `MacNodeLinkWatch`, moves to the next port while `lampd` holds the hooks' one and back when that is free, and writes the Mac's lines (`MacToNode`) down its standard input (D182) |
| `RemoteFleet.swift` | 396 | every configured machine: its tunnel, its hooks, what it last said; follows the preference list live; every check repairs stale hooks over there, and a tunnel coming back up after a failed check asks again; the list read again on the remote poll's clock, since a host added from a terminal raises no notification here; a node's mod brought to this app's version at the check (D83); the nodes whose `lampd` answers on the link (`lampdHealthy`), the person's presence and the Mac's settings told to each at once and again at each new link, a node's choices handed to `NodeChoicesSync` (W5) |
| `NodeChoicesSync.swift` | 131 | the person's choices about a node's rows kept in step with its `lampd` (W5, §2.12): the panel's renames, hides, mutes and reorders sent as commands by difference, the node's choices applied back without an echo, the panel's own copy merged once per node (`nodes.migrationsSent`); the language agents write in, told to each machine once it has said its own and taken from the one that chose last (D201) |
| `NodeDeviceCarry.swift` | 66 | a phone's keys carried to a node at pairing and taken back at Forget (W5, §2.4): `lampd devices add` and `revoke` through Python's `subprocess` with an argument list over the Mac's ssh, and the node's address and host keys read from this Mac's own `ssh -G` and `known_hosts` |
| `StateStoreDead.swift` | 24 | the last session to die without a word: its own process asked about, because an empty read of the living is never believed |
| `StateStoreNodes.swift` | 22 | read, unread and taken off in the panel told to the row's node; the same acts arriving from the node, told to nobody |
| `PresenceFile.swift` | 91 | presence file, deleted on shutdown |
| `LaunchAtLogin.swift` | 100 | blocked when the signature is ad-hoc |
| `LiveSessionReader.swift` | 142 | reads the live sessions; takes activity from the **transcript**, not the session file, and from the same tail whether the turn is open (D177). A pid that is alive but started at another moment than the file records was handed to another process, and its session is dead (D68) |
| `ConversationIndex.swift` | 124 | whether a session has ever held a conversation, which is what a row stands for. The derived path first, then a search by session id across the project folders, because a session in a git worktree files its transcript where the derivation does not look (D44) |
| `FinderReveal.swift` | 28 | opens a Finder window **inside** the folder, not on it (D33) |
| `AccountLimitsReader.swift` | 344 | asks Anthropic how much of the allowance is gone, signed with the token Claude Code keeps in the keychain, and for every account the Claude application runs Claude Code as on this Mac (D53). **Borrows it, never renews it**: spending the refresh token could sign the person out of Claude Code, so an aged-out token means the strip goes quiet. Read through `/usr/bin/security`, the tool Claude Code writes it with, so macOS asks nothing (D52) |
| `AllowanceMonitor.swift` | 175 | the timer behind that strip. On a 429 it keeps the last readings and waits longer before asking again (D54). No timer and no request while the switch is off: a feature that reaches the network is either off or on. The strip is the service's answers merged with the mod's windows (D67), which need no switch: they never leave the Mac; each account's session-window readings kept two hours, for the forecast (D111) |
| `UpdateChecker.swift` | 109 | asks GitHub for the latest release and compares it with this build: the stable address's redirect first, with redirects not followed, and the API only when no redirect came back (D50) |
| `UpdateInstaller.swift` | 267 | downloads, verifies the signature matches this one, swaps the bundle and relaunches — with a deadline on every step |
| `Diagnostics.swift` | | file log, active only with `LAMPBOARD_DEBUG` |
| `MainThreadWatch.swift` | 59 | how long the main thread goes without answering, timed from a thread of its own every tenth of a second, on a fake home or with the debug log (D161). A stall is a number in `GET /hub` and a line in the log, so a test fails on the spinning cursor; `LAMPBOARD_MAIN_WATCH=0` turns it off for measuring CPU |

> **`SessionNotifier`**: the `announced` memory has to be updated **even with the
> feature off**, or flipping the switch with ten blocked sessions fires ten
> alerts at once.

## `Server/`

### `SignalServer.swift` · 750
Seventeen routes, behind `LoopbackGuard`; `/handoff` takes a handoff a session wrote with the mod's `/handoff`, behind the token and proven with the permission key (D91); `/question` takes a session's question proven like an ask (D86); `/mod/band` and `/mod/band/open`, behind the token, are what a session's band shows and the digit that opens one of its items in the panel (D84); `/watch` is the one besides `/signal` that makes a row, and it requires the token. `/check` (an ask from the mod, proven with an HMAC made with the permission key `~/.lampboard/check-key`, which travels nowhere, held until the panel answers or 55 seconds pass and answered signed; `GET` lists what waits, behind the token) and `/check/answer` decide what a session may run, and both require it too (D80); `GET /check` and `/check/answer` exist only on a fake home, for the tests: in a real install the panel answers in-process. A **concurrent** queue: with a serial one, a `/next` waiting on the
main queue would also block reading the hooks' signals.

`/open`, `/new` and `/chat` share `handleSlotRoute`: they differ only in the action, so
method, authentication, validation and the three answers are written once. All three
carry the slot in the **body**, not the path — a router that has to interpret path
segments is a router with a parsing bug waiting in it, and this parser is
deliberately not a general-purpose one.

`/lampmaster` is behind the token both ways: `GET` returns LampMaster's state,
which quotes conversations, and `POST` asks for a round, which spends the user's
allowance. The `POST` answers 202 at once and the round runs on its own; a
connection held for the two minutes a round may take would be one more way to tie
the server up.

`/mod` takes what the companion mod reports (D65). Its token is required, unlike
`/signal`'s: no copy of the mod predates it, so there is no installed base to keep
working.

`/lampmaster/tool` is a session's tool call, forwarded by `lampboard mcp`. Unlike a
round, the caller waits for the answer, which is the tool's result; the wait is
bounded, and two questions at most run at once, so a burst of calls cannot hold
the threads the hooks post on.

`requiredLocalEndpoint` is the line that binds the socket to loopback.
`acceptLocalOnly` does **not** do that.

### `ForwardedEvents.swift` · 29
What a node's `lampd` forwarded (W5, E3, R2): the server asks it first, and an
event already taken is answered `already taken`, a route of the Mac's own `403`;
the rule is `ForwardedByNode`'s, the memory bounded.

### `SignalServerHub.swift` · 153
The Hub's command channel (D152), behind the token: `GET /mod/hello` proves the
panel's key to a mod, `GET /mod/inbox` hands a session the signed commands waiting
for it, taken out of the queue, and `POST /mod/stream` takes a piece of the open
session's reply, sent only after the hello (D153). The token proves nothing about a
command — every hook carries it —; it only keeps a web page or a stranger from
draining a queue. `POST /hub/send` queues a command as the Hub would, on a fake
home only.

## `Focus/`

### `PermissionWatcher.swift`
Holds the click a missing permission interrupted, and finishes it when the
permission arrives. Granting a TCC authorization notifies nobody — the only way
to notice is to keep asking — and the point is not the noticing: it is that
making the user click again is how a permission they just granted feels like it
changed nothing.

### `ProcessTree.swift` · `SeatResolver.swift` · `TerminalFocuser.swift`
The click on a terminal row. `ProcessTree` reads parent, tty, start time and
arguments from the kernel (`sysctl`, `proc_pidpath`; no `ps`). `SeatResolver`
goes from a session id to its seat at click time — file, pid, `procStart`
guard, chain, classifier — and caches nothing. `TerminalFocuser` raises the
seat: by tty through the terminal's dictionary, or activates the application
and says where it stopped. Automation is per target application, and a refusal
names the one that refused.

### `VSCodeFocuser.swift` · 433
The most delicate file. Two strategies, three explicit outcomes.

> **To be read in full before touching it.** Every long comment in here
> corresponds to a defect that cost hours: null `stringValue` on lists,
> `activate()` lying, `open` with a path that creates new windows, the index that
> expires.

### `RemoteHostAddresses.swift` · 76
The names a Remote-SSH window may carry for a host — the configured one, what `ssh -G` resolves it to, and their addresses — because VS Code labels the window with whatever the user typed to connect.

## `Setup/`

### `HookSetup.swift` · 179
Both agents' hooks, asked and answered together, because the answer used to
depend on how you asked. The command line installed Claude Code and then Codex;
the first-run offer, the context menu and the state that menu showed each
consulted a single installer and it was always Claude's. Somebody who accepted
the offer at first launch was left with Codex unregistered, and told the hooks
were installed.

Per agent, and `notPresent` is one of the answers: an agent that is not on this
machine has failed at nothing, which is what keeps the exit code and the first-run
offer honest.

### `HookInstaller.swift` · 401
Atomic writes and a dated backup. `availableBackupURL` appends a counter: two
installations in the same second used to fail. The backup is named after the file
it copies, which it was not: both agents share this code and only one of them
writes a `settings.json`, so Codex's backups were called after a file that was
never there.

`repairToken` is the launch repair (D48): both halves of an installation are
rewritten when either lacks the current token — **only** when the hooks are
addressed to this instance's port, and keeping the events and the message listener
they had. The first version reinstalled at its own port with fresh defaults, and a
test instance on another port turned the whole shared installation towards a
process that then exited.

### `ModSetup.swift`
Writes the carried mod into `~/.lampboard/mod-marketplace` (owner-only) and runs
the `claude plugin` steps, one change at a time under an `flock` that the command
line shares, always from a clean slate and taking out again whatever a refused
step left half in; uninstalling is judged by what Claude Code still lists, and the
folder goes only once no marketplace points at it; `lampboard mod install|uninstall|status`; the launch
refresh of a mod of another version; removal by `uninstall-hooks`. Under
`LAMPBOARD_HOME` it gives `claude` that home as `HOME`, as `LampMasterSetup` now
does too: `claude` writes its settings from `HOME`, and a child inheriting the real
one would install into the real Claude Code from inside a test.

### `LampMasterSetup.swift` · 53
Puts the `lampmaster` MCP server into Claude Code with `claude mcp add --scope user`
and takes it out with `remove` — Claude Code's own writer, never a second one on
`~/.claude.json`. Registering again replaces the entry, because the app may have
moved. `claude` gets an empty standard input: otherwise it inherits the caller's,
and could wait on a terminal nobody types in. `uninstall-hooks` removes it too.

### `ClaudeCodeInstallation.swift` · 59
Which Claude Code is installed here, read rather than assumed: the native
installer's `~/.local/bin/claude` link is named after its version, and
`claude --version` is run with a deadline from the places a binary lives when the
link is not there. Feeds `NativeHookSupport`; `install-hooks` and `status` print
what it found.

### `RemoteHookInstaller.swift` · 277
The local installer's merge applied to another machine: inspect over ssh, merge here with `HookConfigMerger`, write there through `RemoteInstallScripts` — dated backup, atomic replace, no shell in the data path. Also asks the node whether the tunnel answers. `repairToken` brings a node's hooks up to the current token by the same rule the launch applies here (D48), previous-name registrations included, and only when they post to that user's tunnel port; the fleet calls it on every check. The inspection carries the version of the mod there.

### `RemoteModInstaller.swift` · 86
The companion mod on a node (D83): installed with the hooks when it is on here and the node's Claude Code can take it, its files and the three it reads written by `RemoteModScripts`; brought up to this app's version at launch when the node has an older one; taken out with the hooks, before them, while the inspection can still find it. A mod that fails is said after the hooks' line and leaves the hooks in place.

## `UI/`

| File | Lines | What |
|---|---|---|
| `MobilePane.swift` | 97 | Settings › iPhone & iPad (W5): the paired devices with their fingerprints, Forget and Forget all, the QR code with its two minutes, and the switch for terminals and actions |
| `PanelController.swift` | 773 | holds everything together; row and panel actions |
| `PanelSwitches.swift` | 165 | the switches that reach outside the panel — presence, terminal sessions, launch at login, sending messages with its dialog and the delivery hook it registers (D81) — and installing and removing the hooks; out of `PanelController` to keep it under 800 lines |
| `PanelQueue.swift` | 101 | what waits, wired in (D74, D124): its cards from the store and the asks the panel holds — LampMaster's suggestions stay out, they are its star in the bar —, Allow, Deny and a question's choice handed to the permission desk, `O` raising the session as a row does, `E` marking it seen, keys only while the panel is key (D75), the panel remeasured when an ask under a row comes or goes and every thirty seconds for rows that fold by time; the line said on return put away at the panel's first gesture; the «Resting» line opened or folded |
| `CommandBarView.swift` | 209 | the bar at the top of the wide panel (D77): at rest a button saying `Search`, then the count of what waits (a click shows only those rows), LampMaster's star — dim, or lit with its number, a click opening its view (D124) — and `⌘K`; opened, a field — a field present at rest would take the keyboard whenever the panel became key, and the queue's keys with it; results under it while something is typed, LampMaster's answer in a fixed, scrolling height; `↑ ↓ ⏎ Esc`; the week as six tiles above its projects (D109) |
| `PanelDecisions.swift` | 49 | the decision board from a row's menu (D105): pin a line for the row's repository, the ones already pinned shown in the question; one taken off from *Pinned decisions*, confirmed first; the same service the command line reaches, an error said in the panel |
| `PanelGovernor.swift` | 59 | the governor from a row's menu (D112): *Use Sonnet until the window resets (13:10)* for a local Claude Code session with a known model, never the one in focus; chosen again, its own model back |
| `PanelRound.swift` | 85 | the round of depths behind `⌘⇧L` (D149): the column, the panel, the Hub and back; Focus, a session's band and LampMaster's view in the Hub; what was proposed into a session waits in its terminal in the Hub (D165) |
| `PanelHub.swift` | 82 | the Hub's sidebar is the panel itself (D150): the same `PanelRootView` from the same store, preferences and actions, wide whatever the panel is, so the rows, their order, the R, the ring and every badge are the panel's by construction; only a click differs, opening the conversation beside the rows and reading it (D172); and a row dragged into the centre's terminal names that session there and lets the centre's session ask it (D172) |
| `PanelBar.swift` | 212 | the bar wired in: sessions open as a click on their row does, `@name message` proposed into that session's terminal in the Hub, or sent into its own box where there is no terminal (D81, D165), or over ssh into the box of a session on a node, the bar saying where it went, `@name ?question` handed to the side-question desk and the list redrawn when a mod says it can answer, what was said looked up in the search index and a closed conversation's resume command copied, `/handoff @from @to` asking the first and handing its answer to `PanelHandoff`, nothing done once the bar has moved on (D91), actions reach the same windows the menus open, a `?question` goes through the MCP tool's own door (D62), `⌘K` opens it while the wide panel holds the keyboard and `⌘,` opens Settings (D125), the shortcut from anywhere (when chosen) brings the panel up key with the bar open, the panel remeasured when its results come and go; `--bar-type`, on a fake home only, types into it and presses `⏎`, waiting up to two minutes for a row that has answered, `{first}` standing for its first word |
| `InlineAskView.swift` | 95 | an ask the panel holds, on one line under its own row (D124): the call cut in the middle and whole in a tooltip, a red ⚠ when it is dangerous, Deny and Allow or up to three of a question's options, inert until it arms; an ask answered elsewhere dimmed for a moment |
| `PanelActivation.swift` | 204 | where a click goes, which is a different question for every surface; a session LampBoard has a terminal into to the Hub, when Settings says so (on by default, an «off» left from 2.1 cleared once) and always for one LampBoard started (D103, D130, D165) |
| `PanelEnd.swift` | 135 | «End session…» (D168): a session in tmux closes its tmux session, Claude Code with it, here or over ssh, one just started found by LampBoard's tag; a temporary one closes its terminal; one elsewhere on this Mac is asked to stop; Remove on a project ends all of its sessions with nothing more asked, and on this Mac closes a start held on the trust question in its folder |
| `PanelLive.swift` | 227 | «Move to LampBoard…», on this Mac and from another machine, its VS Code process ended there by `RemoteMove` (D135, D166); opening a session in a live window and starting one in a row's folder as its menu chose it (kept running or not, skipping permissions or not, in an account, D188); «Fork this conversation» in tmux, in the Hub, in the folder its transcript is filed under, in an account when chosen (D186, D188), in the Hub when it takes them (a background job waited for until its row comes, D162), and what the live view says when it cannot open (D130) |
| `PanelAllowance.swift` | 59 | the switch that turns the allowance strip on, and the sentence shown before the first request leaves the Mac |
| `AllowanceCard.swift` | 129 | one account's allowance as a card: every limit, its bar, when it comes back. `TooltipCard`'s grammar but not its type — a `RowSummary` is shaped for a session, and filling in a state and a last message to reuse the view would put a status word on a thing that has no status |
| `AllowanceStrip.swift` | 181 | the account's allowance at the foot of the column: bars, not rings, because the ring already means the context window of one conversation; when the session window would run out before it resets, an orange ⚠ by its figure and the sentence on hover, the reset staying in its place (D111, D165) |
| `TrafficLightRow.swift` | 737 | one row: dot, context ring, name, badge, the prompt cache's minutes while it waits for you (D100), the ⚠ of two sessions on one file (D99), the teal `✉n` of answers nobody read (D108), timestamp and, in the wide panel, a second line saying what the session is doing (D76); one VoiceOver sentence with the state, the activity and the context (`⌛` and how long on one tool when a working session may be stuck, D69), folder, handle; its menu built from `Menus.row`, the Hub first, then *Quiet* and *More* (D125, D165), the decision board under More for a local row in a repository (D105); one line only when listed under «Resting» (D124) |
| `DragHandle.swift` | 60 | the handle's grab area, an `NSView` so the drag moves the row and not the panel |
| `TrafficLightColumn.swift` | 622 | the column, the drag in progress, the hidden summary, the filter note; a held ask under its row and the ring around the row `J` and `K` are on; in the wide panel a project is a heading with what speaks under it (D195); the «Resting» line and, opened, its projects (D124); the card taken away when rows reorder (D123); the ⚠'s sentence for a row, from the conflicts the panel found (D99) |
| `SessionSubRow.swift` | 187 | a silent conversation of an opened project in the panel (D195): 20 points, its lamp small and still, its marks while they hold, the grip that names its agent |
| `PanelGroup.swift` | 247 | a project of the wide panel (D195): its heading of 22 points, with the mark its sessions give it, its click, its card, its menu and its drag (`PanelHeadingHandle`, AppKit's); under it the two-line rows of whoever speaks and the slim ones |
| `PanelSizing.swift` | 90 | how tall the panel wants to be, with the functions it lays out with; one order for a project dragged here or in the Hub; what the headings ask of the Hub; the panel's report and hands for the tests |
| `PanelProjects.swift` | 54 | what a person decides of a project by its folder: its name, hidden or not, its quiet, its place; the row's menu and the project's change the same choices, with or without a conversation |
| `PanelNaming.swift` | 114 | opening a project, and the three levels of name |
| `PanelRootView.swift` | 580 | the bar with the count of what waits and LampMaster's star (D124); in the narrow panel LampMaster's line; the column; the panel's ⋯ built from `Menus.panel` (D125), and the strip under the rows: width on the left, legend and menu on the right, and the Hub button in the foot (D165) |
| `TrafficLightDot.swift` | 100 | the dot, the silenceable blink, and the ring for an open ear; solid, dashed when stuck, hollow without the mod, inside its own eleven points (D115); a grey ring at rest (D124) |
| `ContextRing.swift` | 81 | the second ring: the arc is the context spent, the letter is the model (D30) |
| `LegendView.swift` | 204 | what the six colours and the two rings mean, counted live (D31); the light's two shapes, and `--legend` opens it for a photograph (D115) |
| `LegendWindowController.swift` | 57 | owns the legend window |
| `Tooltip.swift` | 400 | the panel's own tooltips: AppKit's need a key window, and this one never is (D32); one level above the window it explains, beside it, and not taken away by an exit the pointer did not make (D123) |
| `TooltipCard.swift` | 149 | draws a `RowSummary`: header, the label/value grid, the context bar, the keys |
| `Blinking.swift` | 39 | the blink as a view that exists only while it blinks |
| `UpdateFlow.swift` | 55 | the update from the menu entry to the app coming back: what was found, what failed, nothing silent |
| `PermissionRequest.swift` | 73 | explains a permission — use, cost of refusing, way back — then opens the pane that grants it |
| `StatusPalette.swift` | 428 | colors and measurements, and the dark appearance the panel is held in whatever the Mac is set to (D43) |
| `FloatingPanel.swift` | 125 | non-activating `NSPanel`; makes itself key before a click, drops the second click of a double-click, except on a project's heading (D195); adopts one of the two homes |
| `PanelHomes.swift` | 357 | the two homes and the lamp that stands for the panel up there, the rescue when the menu bar had no room for it, the lamp's menu built from `Menus.lamp` (D125), and the list of every switch the panel offers, which the menus and Settings call |
| `MenuBarLamp.swift` | 239 | one `NSStatusItem`: the column's most urgent state as a drawn lamp, blinking only while something needs a person, and able to say whether it was drawn at all; with the counter switched on, `wanting · working` beside it |
| `AppMenu.swift` | 227 | the menu bar drawn from `AppMenus` (D138, D194): installed whatever LampBoard is to macOS, so ⌘C and ⌘V reach what has the keys; validated as it opens; Session and Project built then; ⌘Q left alone while the panel holds the keys and another application is in front |
| `ShortcutsWindow.swift` | 69 | Help › Keyboard shortcuts, from `AppShortcuts` |
| `MenuAction.swift` | 21 | an `NSMenuItem` target that runs a closure, because target/action is Objective-C dispatch and a Swift class silently answers nothing |
| `SettingsView.swift` | 150 | the Settings window's content (D125): the eleven sections of `SettingsCatalog` down the side, the chosen one on the right with an orange line when it acts on the sessions or leaves the Mac; the group box, a setting's row (name and control on a line, what it does under them, from the catalogue) and a switch's |
| `WelcomeWindow.swift` | 259 | the welcome (D126): eight screens on the person's own sessions, the last with the lines that install lampd on the machine a team runs on (J1), opened at the first launch whatever is installed and from Settings › About & help; `--getting-started [n]` opens it on a step. `WelcomeModel` reads the Mac every second while it is open, so a session that speaks or a permission granted moves its screen on |
| `CapabilitiesWindow.swift` | 134 | «What LampBoard can do» (D127): the six groups, a badge for what needs the helper, *Try* doing the gesture in the real panel — the bar opened with its first characters typed, the samples, the legend — and *Turn on…* opening the switch in Settings, installing the helper first when it is the helper's |
| `PanelTips.swift` | 70 | the tip at the top of the panel (D127): asked when the state changes and every half minute, never in the demo, only while the panel is on screen and the bar not being typed in; gone by itself when its thing is over; two lines and *Got it*, one line with a bulb in the narrow panel; remeasured, never rebuilt; shown tips kept by name with when |
| `SettingsPanes.swift` | 497 | the sections of Settings (D125), and Look › Custom's pickers for every colour of the terminal, the sixteen ANSI colours named with their use (D167): Panel (where it lives, the lamp, its counter, width, the filter, terminal sessions, hidden projects, login), Clicks & keys (Accessibility, the VS Code tab, the bar from anywhere), Alerts (notifications, finished turns, the voice, mute, away, silenced projects with the way back, the phone), Claude Code & Codex (connect or disconnect, the helper, the band), Acting from the panel (sending, answering, the safety catch), Privacy & data (usage, updates, the search index), About & help (version and updates, Getting started, the legend, clearing the list) |
| `OtherMacsPane.swift` | 149 | Settings › Other machines: what lampd is and the lines that install it (J1); the machines over ssh, their tunnel and connection, Check, Connect… with the alert that says what it writes there, Disconnect… and Forget…, which ask (D193) |
| `MenuEntriesView.swift` | 68 | a menu built in Core drawn as SwiftUI context-menu content — a switch as a check mark before its name, ⌘ and its key where there is one, a submenu as a menu — and as an `NSMenu` for the lamp (D125) |
| `SettingsWindowController.swift` | 143 | owns the Settings window, 880 by 560, opened on a section by `--settings <section>`; activates the app so it comes up in front. `SettingsModel` reads the panel's flags every second and runs the panel's own actions, so a switch with a dialog first — sending messages, the usage — asks it here too |
| `LampMasterSettings.swift` | 109 | Settings › LampMaster: the switch with the sentence that says what it sends and spends, on screen before it is pressed (D60); the second switch, which lets every session ask it (D63); how often, which model, the kinds switched off — by the person or by themselves, with why (D95) — and "Suggest again", which restarts a kind's count |
| `ModSettings.swift` | 93 | the helper's switch in Settings › Claude Code & Codex, what it does said before it is pressed, and on request Claude Code's own reading of the version this app carries (`claude plugin validate`), with the installed version when they differ and a refresh that failed at launch. Re-read every three seconds: Getting started, the command line or the launch refresh can change it while the window is open |
| `LampMasterStrip.swift` | 62 | LampMaster's line in the narrow panel, only while it is on, never blinking — advice is not a session waiting: its star, what the last round found and the open count, of fixed height, counted by `PanelMetrics.height`; in the wide panel it is a star in the bar (D124) |
| `LampMasterPlancia.swift` | 215 | LampMaster's view, shown in the Hub (D96, D97, D165): the cards, Today, Frame and Cost, chosen at the top, read from its files each time they are drawn; `--lampmaster <sheet>` opens its view on one |
| `LampMasterCardViews.swift` | 173 | the cards, in LampMaster's view (D97; a window of their own until then, D61): the kind, the sentence, the evidence behind a disclosure, the sessions as buttons, the words a click would propose or ask, the action, *Ask without disturbing* with its answer in the card when the session's mod can answer (D85), *Ignore*, *Wrong*, *Don't suggest this kind*. what a card can ask the panel to do |
| `PanelHandoff.swift` | 45 | a handoff delivered (D91): into the session's terminal in the Hub, unsent (D165), or copied where no terminal can take it — gone, on another machine, sending off; and the mod's proven `/handoff <name>`, the name finding one session or asking for the exact one, nothing copied for a name that finds none |
| `PanelLampMaster.swift` | 135 | what a card does to the panel, by reusing what a row does — a question or a reply is proposed into the session's terminal in the Hub, never sent (D85, D165); the same raise, the same confirmation before ending a process, the same dismissal. A card can never do something a row could not |
| `Alerts.swift` | | dialogs |

> **`StatusPalette.timeColor`** is `Color.primary.opacity(0.62)` and not
> `.secondary`: over an `NSVisualEffectView` the weak semantic hues get
> attenuated a second time and disappear. The hierarchy comes from the font
> **weight**.

---

# The tests

## `LampBoardTests/` — 3669 cases

One suite per domain area, and one file per group of them: `MailboxSuite.swift`
held ten suites and 610 lines, three of which were about the rewake
script, before it was split. The most important ones:

| Suite | Covers |
|---|---|
| `StateReducerSuite` · `ReducerFixesSuite` | the state machine, including the four semantic corrections |
| `Nous/NousRunSuite` · `Nous/NousGatewaySuite` | Nous Research's agent, its pure part (E-H1…E-H8): Paperclip's cases of its command line, its words, its provider, its failures and its API server's last word; the process's part, with a stand-in program and a scripted `curl`, is `LampDTests/Nous/NousAgentSuite` |
| `StartModeSuite` | the permission mode of a start (D202): what is read from Settings, the line each kind of start runs, run for real in the shells the machine has with a `claude` that offers the mode, one that does not and one that does not say; no mode for another agent; a paused Auto that waits |
| `SessionAgentSuite` | choosing the agent (D192): the roster and `lampd agents`' line taken on no trust, each agent's start line and tags, a command's own quotes run through a shell, another agent's tmux session as a row, opencode's state from `Tests/opencode/`, the probe for real under `python3` on a fake tmux and an `opencode.db`, and a real tmux tagging a start |
| `RemoteActivitySuite` | the probe run for real under `python3`: a remote session is dated by its own tail's last timestamp, never by a neighbour's file or bookkeeping |
| `IdleCompactionSuite` | the morning a conversation compacted while idle stayed yellow, and the session file's `idle` that rests a yellow nothing will end (D177) |
| `SubagentSuite` | counter and derived state |
| `HiddenZoneSuite` | Hide: a hidden project stays in the zone «Hidden» while it works, asks or rests, its session running; the closed header's count («Hidden · 1 waiting», «Hidden · 3»), an Inbox item counted only for a hidden project; Show brings it back in the person's order; the menu says *Show* on a hidden project, *Hide* elsewhere, Remove still beside it |
| `ProjectColumnSuite` | the projects as headings: what folds and what never does, the director first, the filter, «No session» and what cannot be checked, what a heading and its card say, the mark by importance, where a dragged project lands |
| `ColumnLayoutSuite` | grouping, the user's order, filtering, summary |
| `RowNamesSuite` | a name shown over folder and title, stored by folder, blank restores; the label in the payload |
| `RowOrderSuite` · `ColumnSlotSuite` | absorbing, placing and moving; that a slot is a position and survives any change of state |
| `MailboxSuite` · `MailboxPermissionSuite` | hostile session ids, message limits, owner-only permissions |
| `MailboxDirectorySafetySuite` | a symlink where the mailbox should be is refused |
| `RewakeScriptSuite` · `RewakeRegistrationSuite` | the script's promises, and the second `Stop` hook |
| `IDELockLivenessSuite` | a running editor is believed however old its lock is |
| `LivePruningSuite` | a session you can see running is never pruned for being quiet |
| `AwaitingReleaseSuite` | a question you have answered stops flashing |
| `WaitingSuite` | a session that has stopped but is not done is blue, and says what it waits on |
| `RemoteSessionsSuite` | another machine's sessions, and what deserves a row |
| `RemoteModScriptsSuite` | the mod put on another machine, run for real with `python3` on a temporary home and a `claude` that writes down its calls: every file and the three values owner-only, then `marketplace add` and `install` from a clean slate; a machine with a panel of its own left alone, even on the same port; its own files rewritten; a failed install taking the key back; a `~/.lampboard` others can write refused; a `~/.lampboard` that is a link refused; taken out with its three files |
| `RemotePeerScriptsSuite` | a message into a node session's box, run for real with `python3` against a Unix socket a listener holds: the key's line then the words, from `lampboard`; another session's id, a key others can read, a session file and key with no start time, a malformed id or nothing to send, refused and said |
| `SessionCardSuite` · `LampMasterSignalsSuite` | a transcript read into a card, a line cut between two reads, what counts as saved; every signal on both sides of its threshold |
| `LampMasterFrameSuite` · `LampMasterAdviceSuite` | who enters the frame and in what order, detail given up before sessions; evidence that is not in the frame never reaches the panel |
| `RemoteTranscriptScriptSuite` | the paths asked for; the asks as base64, a path that is not a transcript's not sent; the answer only for what was asked and only when its numbers add up — no overflow, sign, fraction or boolean; whole lines only |
| `BackgroundSessionSuite` | `kind: bg` admitted and other non-interactive kinds not, an SDK entrypoint still out; named by its title, its second line saying background (D103); a job file read for its summary, its need while blocked and its id, an id unfit for a shell or read as an option refused, a bidi override flattened, the live file's `jobId` kept only when safe; the row's line from the job, a held question still first; the job attached to a background row only (AV2) |
| `UnreadAnswersSuite` | each answer nobody read adds one and a prompt starts again; looking clears it and *mark as unread* brings back one; a failed turn or one still waiting on work adds nothing; the row's `✉n` from two on, none on a row at work (R3c, D108) |
| `FocusSuite` | without a focus everything passes, with one only its session; what waits kept once per session and kind; the summary in one line, the most urgent first, nothing when nothing waited, and only what is still so (D110) |
| `RestingFoldSuite` | rows at rest for twelve hours folded into one line in the user's order, opened under it, a working session keeping its project out, a bound key still finding a folded row, nothing folded without a clock or under the filter, «resting» as the word (D124) |
| `BarCountSuite` | the bar's count by kind and by session, plural, a held ask counted, the held asks by session for the lines under the rows (D124) |
| `AppLaunchSuite` | LampBoard as an app (D194): what an instance is and who started it, what opens on each launch, when the floating lights stand aside, what a quit asks, the Dock's number and menu, what the Hub was on as one line |
| `AppMenusSuite` | the menu bar (D194): eight menus and no name twice, ⌘Q, no key two things where both are heard, every key with ⌘, what each entry says and why it cannot, Session and Project with what they cannot do |
| `MenusSuite` | the ⋯'s entries in the mock's order with ⌘N, ⇧⌘N and ⌘, what is on checked, the hidden projects only when there are some; a row's with Quiet and More, nothing needing this Mac's files on a remote row, Don't blink only where something blinks or while it is on; a project's and a conversation's one menu, losing nothing of a row's; a disabled entry saying why; the lamp's, its summary, the other home (D125) |
| `SettingsCatalogSuite` | eleven sections in order, one id and one name per setting and a line for each, the three marked sections, a menu's switch named as Settings names it (D125) |
| `ActionNamesSuite` | every action's one name word for word, every Core menu calling an action by it, Settings' labels the same, the name without «…» (D193) |
| `WelcomeSuite` | the eight screens and their buttons, the last leading to lampd with the guide's install lines, the empty Inbox and Settings › Other machines saying the next step (J1), Codex named only where it is, the samples marked and under their own folder, their colours playing out, added to the column's state and never to the store's (D126) |
| `DemoScriptSuite` | the demo's script holding nothing real and catching what would be, a beat as the hook's payload, LampMaster's demo card, the allowance line, the permission and the answers it plays (D64, D120) |
| `LearnSuite` | a tip the first time its thing is on screen and none otherwise, each once, one a day, the most urgent first, every sentence within two lines, holding only while its thing does; the catalogue's six groups, one name each, each capability tried, turned on or found, the helper's marked (D127) |
| `AllowanceLinesSuite` | the session window unless another limit is spent, no line for a window that has not started, the fullest limit without a session window, short names that stay unique (D123) |
| `TooltipPlacementSuite` | the card beside the panel — right, else left, else under, else above — never over it, kept on the panel's screen (D123); in the Hub beside the row, not the window |
| `AllowanceForecastSuite` | the last hour's pace and when the window runs out; nothing from one reading, five minutes or a flat line; a reset starting the history again; the sentence only before the reset (D111) |
| `GovernorSuite` | one step down by family and nowhere past Haiku; lowered until the reset and back after it or when taken off; the session in focus kept; the mod heard only proven, the model only signed; the file's round trip, expired entries dropped (D112) |
| `RadarSuite` | another live session's latest write of the file within two hours, never one's own, an old one or a closed session's; the sentence with a flattened name; the request proven for its session and file, the answer signed (D113) |
| `AwaySuite` | answers, failures and asks counted as they happen; the line on return with how long and only what the rows no longer show — earlier answers, earlier failures, the cost; no line at all when the rows say everything; a session gone since still counted; under a minute not "0m" (D114, D124) |
| `RegistroSuite` | the frozen act's class by rule and its hash; a deadline that runs only seen, switched on, unmoved, with its preconditions, and holds an outward act; a free message that closes nothing; can't tell; owners that survive /clear and an ended session; a drop inside the grace that leaves no trace, broken, back, history, the same item reopened; drops adding up; a chronic problem that stays red; one item for one request; a deadline counting in Needs you; the net's question held for its agent; snooze; what Clear all spares |
| `TaskContractSuite` | the executor's contract: a spec read with its nulls and refused; a pass with its session, the files written and every key; an empty text a fail, a cut stream can't tell; a quota with its reset, a login on stderr, max turns, a crash; one message counted once, the budget, the per-model ledger of a run with sub-agents and its cost; the items a final text raises |
| `TeamsSuite` | the header reader; the five example teams valid, read with their chart, settings and notes; each problem of the format word for word — the files, the manager, the includes, the chart, the director, the sidecar, the settings that mean nothing together; the diff of «Change team»; a role proposal checked against its team, with no default, never a role by a deadline or a week, only the person's «add» a yes, its life, its payload through the director and back from a line |
| `TeamSheetsSuite` | the writer: each template written back checks to the same team, quotes and line breaks and a budget; the catalog file for file; a folder named with no slug; the draft: flat clears the chart, org hangs roles on the director, a role off and its task passing to the manager, blank and added roles, I11; «Change team…» in words, its heir and its owners gone; the agents offered; the folder read for the team only, written whole, a leaving role kept aside; the team as it runs, from the brake and the Registro; New project's CLAUDE.md, its problems, its team, its script |
| `TeamBringInSuite` | J7: a folder that has a team already is brought in as it is: registered, what lampd will not run of it said, its file changed only on the person's click, never written over |
| `JourneyTeamSuite` | J3: the team pages as the journeys found them: the account a team added later runs on, what starts its roles, and why a role does not run |
| `FromYourYesSuite` | J4: work made under the person's first task or a proposal they said yes to comes back to them to look at; their cards say their own words, never what their agent was told |
| `ChatOpenedSuite` | J2: «Talk to the chief» and the Inbox lead to the open first conversation: lampd says where talking goes as one object, and its To do row opens its page |
| `InterviewRunSuite` | J2: what a project's first chat says of its role's run: «reading» only while one is queued or going; a failed run says why, in the person's words, with «Try again» |
| `RecoveryCoreSuite` · `WorkGraphSuite` | recovery's rules, each of Paperclip's cases that has one: the invariant and its waits, the pace of a refusal, the continuations, a process that is gone, the words; what blocks what |
| `TeamWorkSuite` | the wake brake: the person's message at once, no work and the same digest skipped and written down, progress lines never a wake (P12), wakes gathered and folded, a run holding the next, the minimum interval, the cooldown and new input, STOP, a run's end and its floor, a run that never ends; the invariant: each path, the grace, the closed list, a review nobody wakes, two roles waiting on each other, an owner gone, STOP, the absence as one item |
| `RegistroTeamSuite` | the director as the filter (Q8): a role's only-you to the director, kept from the Inbox, a step only the person can take after the director's window with its note, and with the director down only those with a deadline, marked; the guard's denials and the everyday work it lets through, away and STOP, a project's switches, the hook's answer; the director's digest: classes only, the same fingerprint for nothing new; the handoff's bound, its long entries, the newest kept; the quota's reset read from the provider's words; a conversation's tokens, one message counted once; rotation past 150k, cold, new instructions, never mid-turn; why a run failed, in the order the checks exclude each other |
| `ItemPageSuite` | the item's page: over every kind, hand and reach an open item has a button that moves it forward or says there is nothing to do, never only Snooze; the kind line, «If you do nothing», the options with the default in words, «I did it» with a check, with a probe, on the word, given and undone, the split, a row from an older `lampd`, a link and a check that only look |
| `TurnCaptureSuite` | the question block with its proposal and deadline; a problem block, and a recovery that is a passing probe of the open problem it names, nothing for one not open; a question at the end of a long answer held for its agent; rhetorical, mid-answer or unaddressed questions ignored; a turn the person answered asks nothing again; two conversations' «Procedo?» two items; read twice, one write; English blocks |
| `AnswerOnceSuite` | one question, one answer (D206): a turn read by the executor and the net, in either order and with the answer between, one item and its answer standing; the same words after the answer a new question; another conversation's beside an answer on its way; asked properly, as it stood when the words were said; a second answer refused with the first, a retry not; other options asked anew, with ids of their own; a block its director has is no absence (D207) |
| `LampStyleSuite` | dashed while working and stuck on one tool, solid while working otherwise; hollow without the mod only when the mod is in use, the session has had two minutes, and it is on this machine (D115) |
| `HoldSuite` | away, a destructive command held with what it does, on any line and unmasked, a cut one unread; here or harmless, it goes; the request proven for its session, command and cut, the answer signed (D116) |
| `DecisionBoardSuite` | a decision pinned for its repository as one clean line and only there; empty, too long, repeated, past twenty or under a name no one could pin refused, the board unchanged; taken off by number; the version moving with the words and the repository; the block numbered, the withdrawal naming no repository; the file round trip; the command line's changes; the mod heard only with a proof for its own session; the answer signed over version and words, nothing for a session with no repository or a hostile name (D105) |
| `LampMasterChatSuite` | a follow-up carrying the last three exchanges, cut and fenced; the person named as the asker from the panel; the index's words by root and merged where two agree; no reuse for a follow-up; today's questions with who asked (D118) |
| `LampMasterSheetsSuite` | today's suggestions only, the newest first, with their outcome; the last frame read back with signals, precedents and the allowance; the day's rounds, spending, last runs and each kind's acceptance and state |
| `LampMasterBenchSuite` | a saved round read as frame and answer; kept, lost and new by key, a lost accepted card a regression and an ignored one gone a gain; the report with the regressions first |
| `LampMasterAutoMuteSuite` | under a fifth over two weeks off, with why; too few or too young not; what counts and what does not; a kind off left alone, one asked back counting from then |
| `LampMasterQuotaSuite` | the pace's forecast, none too early or without a reset; one line per account, the window most at risk; the round skipped when this Mac's account is tight, not another machine's or a model's own cap, and the line saying so |
| `LampMasterPrecedentsSuite` | a failure's names kept, the fingerprint's own taken out; another project or another day, never the session itself, the day's boundary; three at most, clean and clipped; in the round's frame, dropped first over budget, only for sessions kept, never in the digest; no search without words, four failures at most |
| `LampMasterMCPSuite` | the protocol line by line, `server/discover` refused without ending the conversation, each lookup on invented sessions, earlier conversations named without their words, no lookup carrying another session's words, sources quoted in full or dropped, the limits |
| `LampMasterQuickSuite` | the urgent pairs and only those, due only for a pair not yet seen, ten minutes and six a day, today's quick rounds counted, the pairs kept in a round and an old round still read, Sonnet |
| `LampMasterRoundSuite` | the flags that keep the round invisible and cheap, the frame kept off the command line, the envelope read even when it failed, every skip and its order, suggestions that expire or settle |
| `BackgroundTaskSuite` | pending work is work; only terminal statuses are not |
| `MailboxReapSuite` | an undelivered message keeps its conversation armed |
| `DeliveredMessageSuite` | recognizing our own messages on the way back |
| `TranscriptDecoderSuite` | who spoke — including the 579-against-209 case |
| `TranscriptTailSuite` | the half-written line, split across up to three chunks |
| `TranscriptLocatorSuite` | the naming rule, accents included |
| `SeatSuite` · `MultiplexerSuite` · `TerminalListingSuite` | every measured chain classified; tty names matched not escaped; the scripts; `procStart` as UTC and the zone trap; the `lsof` pairing and tmux listings; WezTerm, kitty and Ghostty listings |
| `ConversationSuite` | unread counts answers, and trimming says how much it dropped |
| `WindowTitleMatcherSuite` | the scores |
| `AppleScriptEscapeSuite` | title escaping, including a hostile title |
| `AccessTokenSuite` | constant-time comparison, prefixes, empty expected value |
| `CacheClockSuite` | an hour's or five minutes' cache read from the reply's usage, a read keeping the last write's lifetime, none when no write is in sight; the minutes left, none once cold; shown only where the person moves next; kept by a mod's measure and taken by a reported count (D100) |
| `ContextSuite` | the token sum; a refusal that must not read as 0%; the floor and the dash; the iterations fallback; a dated model id; an unknown model |
| `ModReportSuite` · `ModLedgerSuite` | the mod's reports read and bounded, a hostile id or word refused; the session's own count never replaced by the transcript's; the ledger's cost, windows and bound; a start's features, an answer's nonce and text, lines kept and cut to the bound, or its reason |
| `ModFilesSuite` | the carried mod equal to the repository's byte for byte; loopback only, nothing written or run, two model calls and both forks, the handoff's with its fixed question; a side question taken proven or not, answered with the key's proof, and the start saying `ask`; `/lampmaster` on the MCP tool's route and name, with nothing for the model; Claude Code's own install and removal steps; enabled, version and a declared marketplace read back; the band asking its route and opening through its own, never the answer route, the engine's own band when nothing waits, one clock per session stopped at its end; a question sent proven to `/question`, answered only with a signed choice, only in a shape a card shows; an edit's or a write's lines sent as counts, never text; the one note the mod leaves the model is the decision board, asked with the key, taken signed, once per change and only once its prompt entered, again after a compaction, never waiting long (D105) |
| `WaitingQueueSuite` | the order of urgency then age, the state the row shows when a subagent is alive, a second ask as a new card armed anew, armed from when the queue shows it, a new answer re-arming the group, an amber row with nothing said, stuck only after fifteen minutes, two ready answers alone and three as one, one LampMaster card counting the rest, `A` on an amber row answering the same session's held ask and never another's (D124), a watched command that failed and not one that succeeded, armed at 600 ms, the keys and the ones not yet live, the selection kept on its card, resolved elsewhere |
| `WatchSuite` | the report read back as posted, the malformed ones refused (a folder with a bidi mark or a newline included); at most twenty rows; a running command never pruned; yellow, green, red with the code; an end without its start; terminal sessions hidden without hiding a command; no hook can claim the harness |
| `WatchesSuite` | a role's watches on its page (A-M15): those whose work is closed fold apart |
| `StuckSuite` | a tool's start and end read and its line made one printable line, secrets masked; an end before its start; a subagent's call and a call from an earlier turn left out; the ledger's running tools across a measure and the end; the cap; stuck at fifteen minutes and only while working; a turn that stops takes its tool with it |
| `SpokenAlertSuite` | said only when asked for, unlocked and a minute from the keys; the row's name in one plain line, cut, or "A session" (D117) |
| `NotificationTextSuite` | what a notification says for a wait, a failure and a finished turn, never the previous answer; the menu bar counter with its zeros |
| `LoopbackGuardSuite` | loopback hosts and no `Origin` pass; any `Origin`, a rebound or malformed `Host` refused |
| `ModAllowanceSuite` | the mod's windows over an older answer, kept from a newer one, alone when the service gave nothing, ignored when none can be drawn; only the default account's windows reach the strip |
| `ModTrustSuite` | the real `validate` output as four sentences; an unknown call shown as spelled; a valid but empty reading refused |
| `BandSuite` | what stops work, the most urgent first, three at most, answers to read left to the panel; never the asking session's own; one clean line each, cut with an ellipsis; a secret masked and a bidi override gone; only the kind for a node; the versioned wire |
| `IndexRecordsSuite` | the person's words and Claude's answers kept, context and tool calls not; the conversation's folder, title, first and last, prompts; a later chunk adding to an earlier; 4,000 characters at most; a search quoted word by word, the last a prefix |
| `WeekSummarySuite` | the last seven days counted per project and day, the week's first second in and the one before out, midnight across the change of hour, the busiest day by prompts before recency, two folders of one name kept apart, untitled conversations counted and not named, the paragraph, a quiet week, more than three titles and eight projects, a title or folder on its line; the time sessions waited on you, answer to next prompt, an absence over four hours left out; the week as tiles in order, none for an empty week (D109) |
| `HandoffSuite` | the mod's request read strictly and only when proven with the permission key, counted by code point; the mod asking the same question and registering `/handoff`; a name finding one session, the exact one alone, or saying it is not enough; `/handoff @from @to` naming both, the `@` optional; a hint half typed, never to itself or to no session; needing the mod and sending on and saying which; a session on another machine copied for, one there asked there; the question's size and parts, the brief's head |
| `CommandBarSuite` | the four kinds of query, names ranked exact, start, word, anywhere, then what a session says; empty listing what needs you; actions by their words and `/command` naming only actions; `@` naming only sessions, and with words after the name a send, saying how to switch it on while it is off; `?` to LampMaster or saying it is off; the selection kept in the list; the shortcut from anywhere off unless chosen and never `⌘K` alone ; `@name ?question` asked without disturbing only a session whose mod can answer; what was said found after what is open, a row's own conversation not repeated |
| `PermissionImpactSuite` | the destructive commands named by what they do, in many spellings, a secret's mask not hiding the next command; anything else said nothing about, `git restore --staged` and `git rm --cached` included; a command that goes on said so; an edit's and a write's counts, out-of-range counts refused; the card carrying it from the mod's ask and from a hook's; a warning drawn as one, a count not |
| `QuestionGateSuite` | a question read with its session, call, words and two to four distinct options, others refused; one clean line and short options; proven under its own prefix, a permission's proof refused; the signed choice; a question back to its dialog at 20 seconds and a permission at 55; a held question as a question card, a digit choosing, Allow not answering it |
| `PermissionGateSuite` | HMAC-SHA256 against RFC 4231; an ask genuine only with its key's proof for its call; the same call id from another session another ask; the signed answer; answers by session and call; an ask read with its session, call, tool and masked line; malformed ones refused; 55 seconds, then the dialog; an answer taken once; one ask per call, eight at most; the three verdicts |
| `PeerBoxSuite` | a side question as one provable line then the question, nothing empty or too long; the box, the session and its busy state read from a session file as 2.1.289 writes it; no box before 2.1.224, on a relative path or another protocol; the key file for that pid only, and its token only for that process; the two lines sent, nothing empty, nothing past 64 KB; the user's words read out of the envelope, and never from another sender |
| `PeerTranscriptSuite` | a message from the panel taken idle, and one taken mid-turn as a `queued_command`, shown as the user's; another session's, even with the preamble copied, a note |
| `FileConflictsSuite` | the same file of the same checkout, both live, within two hours, each naming the other; reading, an old write, a closed session, another checkout or a relative path not a conflict |
| `PlanciaHeaderSuite` | machine, surface and agent, model, context, cost in that order; what is not known left out; Claude's model ids read as names, anything else as it came |
| `SessionActivitySuite` | a session found by its id, or by LampMaster's eight characters only when they name one; what each session has been doing, tool by tool and turn by turn |
| `TranscriptPreviewSuite` | the last thing said, read from a transcript's tail (moved here from the Plancia's suite, D165) |
| `NodeActionsSuite` | a device's actions (W3): no command from an argument that is not one; Bypass refused until turned on; End leaving a reused pid's program running and ending the process its file names; a second Move refused by the first one's lock, a stale lock taken over; Resume refused while a live process holds the conversation; a second `claude attach` refused while the first is open; the look naming each process with its start; the attachments folder made inside the project, refused through a link out |
| `ProbeSafetySuite` · `ProbeTablesSuite` | a test of a role runs the trusted program with the variables named and no others; a sign-in link only of the provider's own sites; a log's fixed words |
| `RoleProposalSuite` | a proposal's payload, when it is the same one, the words it starts from, the files it writes |
| `RoleChainSuite` | who answers to whom: the managers, the tree, what breaks a chain and who is left alone by an end |
| `RoleEligibilitySuite` · `RoleAssignmentSuite` · `AssignmentWakeSuite` | who may be given work, started, and by whom; the switches of one role on another's; what giving does |
| `RoleRosterSuite` · `TeamRevisionSuite` | the roles' order, actions, badges, copies, names and filters; whom an item is given to first; what changed of a team |
| `RoleLifecycleSuite` · `RoleWorkSuite` · `RoleEdgesSuite` | a role's table, state by command; its several holds, STOP among them and weakened by no command; the work's lease, the waits, what parks until a person, the verdict on a test. `RoleLifecycleFixtures.swift` is a role's life in memory |
| `MacNodeSyncSuite` | the Mac's side of a node with `lampd` (W5): the tunnel's port beside `lampd`'s socket, a stranger waited for; an event forwarded twice taken once; the Mac's own routes refused through a node; the panel's choices as commands, a new row sending nothing; the migration losing to the phone's choices; read both ways, once, never a newer answer; D48 leaving the hooks of a node with `lampd`; an ask not held while away; the last word before sleep; what a node handed to the phone carries |
| `MacNodeLinkSuite` | the Mac and `lampd` (W5): the tunnel's port goes to `lampd` after three healthy beats and comes back at the first no or after the silence; the secondary port is the next one; a line from the Mac carries one thing and never a device's focus; lines read back as written; Bypass from the start only when the Mac's mode is Bypass; the migration's merge, last written wins and a tie keeps the node's |
| `RemoteMoveSuite` | moving a conversation from another machine: only a start time that is one, never init; a process that is not the one named is left alone, the one named is ended |
| `RemoteFoldersSuite` | another machine's folders: a listing that starts at home or an absolute path, quoted, and refuses anything else; the answer in Finder's order, hidden ones left out |
| `RowActivitySuite` | the second line for every state: the ask, the reason, the tool and when it may be stuck, the answer's first line, what holds a blue row, the agent at rest, the machine of a remote row, `+N` for a project of several, a blank first line skipped; one line, cut, with no control or bidi character |
| `RowSummarySuite` | what a row says about itself: the fields and their order, a void reading that must not print its tokens, a help line that promises only what the row can do |
| `CommandSuite` | a tool that hangs is killed at the deadline; 200 KB of output does not deadlock; a refusal keeps its exit code and its reason |

## `TestKit/` — the assertions

Four files: `TestSuite` (a name and its cases), `TestRunner` (runs them, filters
by name, prints the ✓/✗ lines and the final count), `Assertions` (`expect`,
`expectEqual`, `expectNil`, `expectNotNil`, `expectThrows`, `expectNoThrow`,
`fail`) and `Instrument`. It exists because the Command Line Tools without Xcode
ship neither XCTest nor a complete swift-testing (D11).

### `Instrument.swift` · 161
Calibrates the assertions before anything is measured with them, and it is the
reason the number in the heading above means something. Adding one early
`return` to `expect` made every case in this target report success while verifying nothing —
a full green, no warning, no clue. So every assertion is now made to fail on
purpose and must record it, made to pass and must stay silent, and a failing run
must still reach a non-zero exit code; nineteen proofs, none of them written in
the vocabulary they are testing. A blunt instrument ends the process with 70
rather than the 1 of an ordinary failure, because the two mean different things.
`Scripts/bite.sh` attacks it from the outside as well.

## `ProtocolConformance/` — the `v1` battery

A library, run by the domain runner and meant for any other: the same cases
against any source a byte stream reaches (D174). Its requests are written by hand
and its replies read as plain JSON with a frame reader of its own, so a defect
shared by both ends of the Core cannot hide from it. The Mac app does not link it.

### `V1WireContract.swift` · 197
The wire, written down apart from the code that writes it: every reply type, every
row field, their JSON kinds, which are required. A key renamed in a source's
encoder is a required key missing **and** an unknown key present; adding a field
means adding it here, on purpose.

### `V1Conformance.swift` · 306
The battery: hello first and its age, the state's rows, a stream with no hole and
no double across a reconnection with `since`, another journal's numbers, pings,
the low-power actions and nothing else, the devices refused to the read key, a
transcript's `notSent` and a path refused, a client too old, bytes out of step.
Every reply on the way is checked against the contract.

### `V1ByteStream.swift` · 144
What a source looks like to the battery — write, read with a timeout, close — and
the loopback over a `V1Service` with a clock of its own, so half-second pings cost
no time. The reference source in memory is the first target.

## `LampBoardNodeLink/` — the phone's way into a machine

The app's ssh client (D175), with the terminal since D176: Citadel on swift-nio-ssh,
both pinned to the commit read in W0 of the mobile plan. The iPhone and iPad app
and the Linux checks use it; **the Mac app does not link it**, and
`Scripts/check-app-links.sh` fails the gate if it ever does. `MacLink.swift` is
the phone's side of the Mac as a source (W5): pairing from the QR code with
the `pair` account, and the Mac's terminals and named actions. Built for the iOS
simulator by `Scripts/test-ios.sh`, tested on the Mac and on Linux by the domain
suite, and over a real OpenSSH by `Scripts/test-nodelink.sh`.

### `NodeKeys.swift`
`NodeEndpoint`; `NodeHostKey`, an OpenSSH key line without its comment, and its
`ssh-keygen -l` fingerprint; `HostKeyTrust` — `.pinned` or `.firstUse`, asked
for by name, never "accept anything" — and `HostKeyVerdict`, the pure judgement
the tests make without a network. `ReadKey` and `ActionKey` are two types on
purpose; an `ActionKey` signs in software or, on a phone, in the Secure Enclave
(`init(secureEnclave:)`), whose key never leaves it. **What you would break**: a single key type with a role flag lets a read
key reach for a command, and nothing would refuse it before the machine does.

### `NodeConnection.swift`
`NodeLink.read` and `NodeLink.act`, which give a `ReadConnection` (only `v1`) or
an `ActionConnection` (`v1` and `run`). Opened with `SSHClient.connect(host:port:)`;
a refused host key is told apart from a network failure by the verdict the hook
remembered. One key is offered once, for software and enclave keys alike.
`NodeLink.presentedHostKey` stops at the host key's verdict, before any key is
offered: what the phone shows the person to confirm before pinning. `ExecChannel` keeps Citadel's `withExec`, which lends a channel for
the length of a closure, open for as long as its user wants. Citadel's streaming
exec needs macOS 15, so this file says so; iOS 17 and Linux have it.

### `NodeDeadline.swift`
`NodeLinkError`, the per-operation `NodeDeadlines`, and the race that answers the
caller when the clock wins and closes whatever arrives late. **What you would
break**: an `await` on Citadel with no deadline hangs for ever on a forced
command (E12), and cancelling the task does not stop it.

### `NodeChannel.swift`
`NodeByteChannel`, what a channel is to the link, and the 32 KiB cut every write
goes through: swift-nio-ssh never sends a single write larger than the window.

### `V1Link.swift`
The Core's `V1Client` carried over channels that come and go: connect, write,
receive, tick, and a new channel when the client asks for one, which resumes with
`since`. Backs off when a channel ends at once.

### `NodeTerminal.swift`
The terminal (D176): `pty-req` and `exec` on a channel of its own connection,
opened on a bare `NIOSSHHandler` (Citadel's `withPTY` sends `shell`, its
`connect(on:)` crashes in Debug) and held to the host key the action connection
accepted. Pieces of at most 32 KiB both ways, `window-change`, the machine's end as
a normal one with the exit status, a deadline for every step. **What you would
break**: a write past the window is never sent; a channel without a deadline hangs.

### `NodeTmux.swift`
`ActionConnection.attachTmux` (a `TmuxTerminal`: the bytes without the pid's mark,
and the pid), `releaseTmuxSize` and `takeTmuxSize`, the rule of Q7 over the
connection; `probeLights` and `probeRunner` for the lights read over ssh.

### `ProbeLink.swift`
The lights of a machine without `v1` on a clock: a look every 20 seconds through
the action connection into a `V1ProbeSource`, and `LocalV1Channel`, a `V1Service`
over that source in memory, so a `V1Link` reads those rows as any source's.

## `V1ReferenceNode/` and `NodeLinkCheck/` — NodeLink against a real ssh

`V1ReferenceNode` is the reference source as a node serves it, in the shape
`lampd` will have: `serve` holds `V1ReferenceFixture` behind a Unix socket, and
`stdio` is the thin process sshd runs for the read key, carrying bytes and the
command the client asked for, which is logged and never run. `NodeLinkCheck`
runs the conformance battery through NodeLink against it, and the key bites: a
changed host key, an unknown key, a read key asking for a command, a silent
machine, a channel the machine ends, the link over ssh. `TerminalChecks` runs on a
second node with the Linux machine's versions: the terminal byte for byte, the read
key's PTY refused, tmux through the terminal, Q7 with three clients, and the
lights read over ssh (D176). Only `Scripts/test-nodelink.sh` runs them.
`LampDChecks` runs the same battery against `lampd` installed on a node (D178): the
read key's lines `lampd devices add` wrote, one rule for the files frame by frame
against the phone's own look, the service stopped, and `ActionChecks`: the phone's
actions as the app takes them (a tagged tmux session and its row, Resume of a held
conversation refused, End refusing a reused pid, two Moves at once and the lock,
`@name` arriving once in a box, one `claude attach`, Browse, files, SFTP
attachments that never overwrite, `lampd projects`, the project's shell, a
low-power command through the read key) and the node's tmux with the options of
`deploy/tmux/lampboard.conf`; only `Scripts/test-lampd.sh`
runs it, with `Tests/NodeFixture/` (the session files' frames, `fixture.py` that
plays them, the recorded hook flows and their golden reductions — the idle
compaction's among them, D181 — `tee.py` that plays the Mac's end of the tunnel,
the push relay and the hooks' posts for the tee, and the reader of the app one
version behind). `RealNodeChecks` (`NodeLinkCheck real`) is for a real
machine with a test key, never in a gate: 10 MiB byte for byte, the background
rule's cycles leaving no client, the first frame cold and warm, all on a tmux server
of its own (`-L lb-…`, refused otherwise), never the person's.

## `LampBoardMacSource/` and `MacSourceTests/` — the Mac as a source

The Mac's side of iPhone & iPad (W5, D180), without AppKit so that it is built
and tried on Linux too. `MacV1Source` is the column as a `v1` source, served by
the Core's `V1Service`; `MacSSHServer` and `MacChannel` the ssh server inside
the app on swift-nio-ssh (paired P-256 keys only, the `pair` account inside its
window, every refusal held longer than the last, TCP keepalive as E14 asks);
`MacPolicy` who may ask what; `MacPty` the PTY bridge; `MacRunner` what runs,
from a target or a `NodeAction`, with tmux always given `-u`; `MacAttachLedger`
the attaches of background sessions, never two; `MacDevices` the paired devices;
`MacPairingWindow` and `MacAuthThrottle`; `MoveLock` the Move's lock on this Mac;
`MachineMark` the initial on a remote row; `MacPushes` the Mac as the relay's
client (W5, D182): `PushPlanner` over the rows it owns only, every device as in
hand while the person is at the Mac, registrations and the envelope key 0600,
and before sleep one alert when something waits and the Live Activity grey.
`MacSourceTests` reaches the server in the same process with a phone made of
NodeLink (`Scripts/test-mac-source.sh`);
its `serve-phone` mode is the Mac the iOS app's «solo Mac» UI tests pair with
(`PhoneServe`: the pairing window open with the run's code, the person's yes
given at once, a green row the device's `markSeen` reads, a row relayed for a
node, the switch off), started on the test Mac by `Apps/iOS/Scripts/mac-phone-serve.sh`.

## `LampBoardE2E/` — 348 cases

| Suite | Covers |
|---|---|
| `TransportSuite` | **the socket via `lsof`**, token, methods, refusals; a POST with `Origin` and a rebound `Host` refused, through `curl` since URLSession will not send a Host of the caller's choosing |
| `WatchE2ESuite` | `lampboard watch` run for real: a failing command red with the command's own exit code and output, a succeeding one green with its own `--port`, `/watch` behind the token, the command left alone when no panel hears |
| `PidReuseE2ESuite` | a live `sleep` named by a session file with the wrong start makes no row, with its own start makes one |
| `LifecycleSuite` | the states walked over HTTP |
| `ParityE2ESuite` | the fake node's recorded hook flows played into the app, its lamp after every event held to the golden reductions `lampd` is held to (D178) |
| `CoverageSuite` | integrated terminal, terminal rows outside every workspace, a background session a row of its own in a folder an editor claims (D103), a renamed row, a signal from another machine, subagents; a background session found on disk with no hook, carrying its job's summary, its need and its attach id, losing them when the job goes and keeping its row (AV2) |
| `ScaleSuite` | adoption, twenty-two sessions, dead process |
| `InstallationSuite` | `install-hooks`, **`hook.sh` actually executed**, both halves carry the token, an old Claude Code kept on the script, non-headless startup |
| `NodeTranscriptE2ESuite` | the node's program run with `python3` in a fake home: the tail first, then only what was added, a shrunk file read again, a link and a path out of the projects not read (D94) |
| `SearchE2ESuite` | `lampboard search` on a fake home's transcripts: a conversation found by its words and its name, by an unaccented word, never by a reminder; nothing found said; the index owner-only; `lampboard week` counting and naming this week's conversation, one ten days old left out, no prompt quoted |
| `NodeLinkE2ESuite` | what a node's `lampd` forwards to the real app (W5): the same event twice taken once, another taken; `/next`, `/open`, `/new`, `/chat` and the asks' list refused with the event header and not without |
| `PermissionE2ESuite` | a permission key of its own, not the token; switched on but away, an ask and a question back to their dialog at once, signed (W5); an ask without the key's proof, or proven with the token, answered `ask`, unsigned; a new installation answering `ask` at once; `/check/answer` and the list behind the token; switched off, `ask` at once; a malformed ask `ask`; switched on, an ask listed by `GET /check`, waiting, not released by another session's answer, released by its own, signed, which counts once; a question waiting for a choice, answered signed, Allow refused for it |
| `ModE2ESuite` | `mod install`, a reinstall, a refused install that leaves nothing half in, and `uninstall-hooks`, through a fake `claude` that records its home; the carried files on disk; the port file written `0600`, `/mod` refusing a missing or wrong token and a body that is not a report, a measure landing on a hook's row as the session's own count without touching its colour, and making no row of its own; `/handoff` refusing a missing token, a `GET` and a proof made with the token, and taking one made with the permission key; the decision board pinned, listed and taken off from the command line, a port in its words kept, its file 0600; `/mod/decisions` answering a proven session with its repository's board, signed, nothing without the proof or with the token as key, no answer for a session it does not know, nothing pinned for one with no repository (D105) |
| `TrialE2ESuite` | the demo playing the script into the states the reducer really produces, its Codex row still a Codex row after three sweeps, quitting it leaving no home and no process, `demo-script` printing a script that holds nothing real (D126) |
| `MobileE2ESuite` | the Mac as a source on the real app (W5): a phone paired before launch reads the column the hooks made through the app's own ssh server; an unpaired key and the read key's terminal refused; nothing but `v1` with the switch off; the `v1` conformance battery against the app; nothing listens once it quits |
| `TokenLifecycleSuite` | reuse, regeneration, corrupted token, **the launch repair** in a home of its own, an installation under the previous name brought forward |
| `LampMasterE2ESuite` | `mcp install` registering through `claude`'s own command and `uninstall-hooks` taking it out; `lampboard mcp` started as Claude Code starts it, answering from the cards without the asker and behind the notice; `who_knows` naming a twenty-day-old conversation from the search index without its words; a question that keeps only the real source and costs nothing the second time; a round against a fake `claude` that writes down its standard input and arguments, a failure another project met before reaching its frame as a precedent from the index (D92), a kind passed over for two weeks switched off with why (D95), the bench replaying a saved round and naming what the new answer lost (D102): the frame on the pipe and never on the command line, the validator dropping an invented quote, the skip when nothing changed, the day's ceiling, the deadline, an answer outside the schema, switched off, the token; a failure repeated three times bringing a quick round with Sonnet at the turn's end, and a second turn's end within the minute bringing none |
| `HubColumnE2ESuite` | the Hub's column on an instance of its own, asked of the views drawn and clicked with the app's own events: the marks that hold, a lamp that blinks and one told not to, Hide (the zone «Hidden» closed with its count while the project asks, opened, *Show* from the menu bar and stored for this Mac, hidden again), a silent project's heading and slim line, «No session» gaining a session and losing it, a project of two dragged onto another through the column's own drop, the gestures (a click, two, ⌘, ⌥, Return, and the session already chosen), the fold that lights up, End session… on a line with its tmux session, and the last sessions to die without a word |
| `AppShellE2ESuite` | LampBoard as a regular app on instances that ask for it (D194): opening and opening again, the Hub into the lights and back with the same attach, closing, the close said once, quitting with and without something to lose, a crash and an update finding what was there, the Dock, every menu entry for a conversation, a project and nothing, a notification, the frontmost application left alone, full screen, out of the Dock as before, a test's instance quiet, a window that gives its session back to the Hub |
| `HubTeamsE2ESuite` | the Hub's teams on an instance of their own: the team column from a machine's teams (a stand-in `test-teams.json`) — the chart in order, each role's state, way of running and cost, the proposals, the absences, the brake's log; New project from a template into the fake home, its folder, CLAUDE.md, git, the team checked, teams.json and Projects, and one refused with nothing written; Add a team from blank in Org chart with a conversation made the manager; Change team's diff, heir and owners gone, the leaving role kept aside; Attach's findings and the attach |

`AppUnderTest` is the harness: it starts the binary against a fake home, knows
how to run the commands and the hook script, and waits with `waitUntil` because
the realignment is asynchronous.

---

# lampd

The Linux machine's service (D178, ADR-65 of the node's register). `LampDKit`
holds everything; `LampD` is its command line; `LampDTests` its suite, run on
Linux by `Scripts/test-lampd.sh`. The Mac app links none of it.

| File | What it holds |
|---|---|
| `LampDPaths.swift` | the home (`LAMPBOARD_HOME` or `HOME`), the state, configuration and runtime folders, the socket; `AtomicFile`, `FileLock` |
| `LampDConfig.swift` | `~/.config/lampd/config.json`: the machine's name (`lampd name`, «Linux» until a person names it, never the host name), the look's interval, the allowance and the live contract probe, both off, the notifications and their relay, the Registro's rounds (`registro`, off), the minimal executor (`executor`, off) and the projects whose deadlines may run (`deadlines`), the teams it wakes (`teams`) and its caps (`caps`, `ExecutorCaps`) |
| `LocalProbe.swift` | one look: the Core's probe command run here, read back by the Core's parser; the background jobs' files |
| `NodeRows.swift` | the rows of a look, made by `V1ProbeSource.rows(from:)`, with a job's words and the person's choices; what one rule for the files rests on |
| `NodeSource.swift` | the `V1Source`: looks absorbed into events, choices applied at once, transcripts, devices, push registrations; serves `live` and `files` alike |
| `NodePushes.swift` | the relay's client (W4): registrations kept `0600` by whichever process takes them, the envelope key made once under a lock, the Core's planner after each look with its memory on disk, alerts, counts and Live Activity updates sealed per device and sent on a queue of their own; the relay's answer in `hello`, `Retry-After` respected, a gone token dropped. Only the service sends; the Registro as one alert per item (§4.5): rung when the item enters, to the devices not in use and to none while the person is at the Mac (D191), replaced in place quietly by its collapse id when what it says changes, withdrawn silently when it leaves Needs you or Broken, even with the person at the Mac; what each device holds is kept in `push-state.json`. Only against a relay whose `/health` says 1.1.0, asked at most once an hour: before that, each new item rings once as before, with nothing the relay would refuse, and a refused withdraw is never «the relay refused» |
| `CurlRelayTransport.swift` | the relay's bytes through the machine's `curl`, the body on standard input: certificates and proxies are the system's, nothing secret on a command line |
| `NodeJournal.swift` | the numbered journal on disk: a restart keeps its name and numbers; events past the rows start a new one |
| `PreferencesFile.swift` | the person's choices about this machine's rows (`RowPreferences`, in the Core) read and written under a lock |
| `NodeTranscripts.swift` | the last messages of a conversation and how many were not sent, read with `TranscriptTail` |
| `AuthorizedKeys.swift` | the phone's two lines, their marker, and a rewrite that refuses to move any other line |
| `DevicesStore.swift` | `devices add`, `list`, `revoke`: the lines and the register under one lock; a link refused, the file's mode kept |
| `LocalNetworks.swift` | `from=` by default: the tailnet and this machine's own networks |
| `UnixSocket.swift` | the socket calls, and `sd_notify` without libsystemd |
| `LampDService.swift` | `lampd serve`: the main loop and its heartbeat, connections with bounded queues, `bye` on SIGTERM, the log; the hooks' port taken (or why not), `mac-ping`, the Mac's lines, `rows`, `release` |
| `LampDService+HookPort.swift` · `LampDService+Connections.swift` · `LampDService+Registro.swift` | the service's other pieces, a file each: the hooks' port, the socket's lines, the Registro's rounds on their own thread |
| `LampDConnection.swift` | one `v1` connection: what waits to be written, bounded |
| `LampDLog.swift` | where `lampd` says what it did |
| `LampDStdio.swift` | `lampd v1-stdio`: bytes to the service, or the files read in the same process when it is stopped |
| `LampDStatus.swift` | what `status` says and the Quadro reads; the contract's stamp |
| `LampDDoctor.swift` | `doctor`: tools, the running tmux's options (Q10, E14), the service and the age of its state, who holds the hooks' port and what the tee passed on, where the Mac says the person is, its settings, the phones' lines, the contract |
| `LampDUsage.swift` | `usage`: the Core's allowance script run here |
| `HookReplay.swift` | recorded hooks reduced as the tee reduces them, for the parity with the Mac |
| `HookRoutes.swift` | the hooks' port's route table (W5, §2.3, D181): every route the Mac's `SignalServer` serves with one owner here — read and passed on, served, passed on and observed, passed on, refused (R2: `/new`, `/open`, `/chat`, `/next`, the Mac's clients' routes), not found (`/watch`) — and an unknown one refused; `lampd routes` prints it for `Scripts/check-lampd-routes.sh`; the hooks' port from `~/.lampboard/port`; `LAMPD_HOOK_PORT` taken in a check's home only |
| `HookTee.swift` · `HookTee+Inbox.swift` | the hooks' port in tee (D181): a thread per connection, never the main loop; the token the hooks already send, adopted from `~/.lampboard/token` and read again at each request; `/signal` and `/mod` read with the Core's decoders, answered at once and passed on after to the Mac's tunnel on the next port, named with `X-LampBoard-Event`; `/check` and `/question` passed on with the row amber while the Mac holds them, an unsigned `ask` when nobody is there; a session's `AskUserQuestion` the mod proved with the node's permission key, answered by the person in the Inbox while the Mac still holds it, gets their choice signed as a choice and never as a verdict (A-I40); counts of what was heard, passed on, not taken, refused |
| `NodeHooks.swift` | what the hooks say (D181): the Core's reducer over the same signals as the Mac, the mod's reports as `ModReceiver` takes them, the questions the Mac holds; a row a hook spoke for takes its colour from here (`stateBasis` hooks) and keeps from the file where and what it is; the files' `busy` lights a row the hooks left at rest and their minute of `idle` rests a yellow nothing ends (D177) |
| `LoopbackTCP.swift` | the hooks' port: the socket systemd passes (`LISTEN_FDS`), or one bound on `127.0.0.1` for a check; where it is bound; the connection to the Mac's tunnel with a deadline |
| `MacState.swift` | what the Mac said (`mac.json`, `0600`): presence and its freshness (a `here` counts while its link was seen in the last minute and it was said in the last ten), the Mac's settings, the migration; a line from the Mac carried out on the files by whichever process takes it |
| `MacLinkClient.swift` | `lampd mac-link`, what the Mac's tunnel runs here: a beat every 0.3 s saying whether the service serves from a fresh state, the node's choices when they change, the Registro's Inbox when it changes and once a minute, the Mac's lines to the service or to the files while it is down, an action on an item straight to the Registro's file |
| `SessionMoveCommand.swift` | `move [--session <id>] -- <folder>`, `--back`: a session moved to another project by the person (D184), found among the command's ancestors when no id is given; a relative folder taken from where it runs, one that is not a folder here refused; the service asked to look at once |
| `AgentRules.swift` · `AgentRulesCommand.swift` | `places` and `answers`: where an agent's files may come from besides its project's folder, and the cap of a project's requests, in one file of the person's, under a lock; read by anybody, changed by the person alone (D400, D401) |
| `ProjectsStore.swift` | `projects list`, `attach`, `detach`: the folders kept in the list, in the Hub's own file shape (`ProjectList`), under a lock; a path that is not a folder here refused |
| `ChatDesk.swift` | `lampd team chat` and `team primary`: the standing chat with the project's primary agent as one item, its welcome asked once and let go when the person wrote first, a suggestion made a task by the person once; who the primary is (T-O08, T-O09, T-O12) |
| `FoldersCommand.swift` | `lampd folders [--in]`: one folder's folders and where projects go here, read only, the person's (the New project sheet on a machine) |
| `LampDCompare.swift` | `compare`: the service's lamps against the phone's own look at the same files, on the machine itself |
| `LampDInstall.swift` | the version, where the binary is linked from, a device's id from its name |
| `Store/SQLiteConnection.swift` | one connection to one file: statements, values, SQLite's own words for a failure, its backup |
| `Store/Store.swift` | `engine.db` (D210): opened, refused when damaged, another's or newer, migrated after a copy, read whole; a transaction that is one or nothing |
| `Store/StoreTransaction.swift` · `StoreTransaction+Move.swift` | the rows inside a transaction: read, insert, the first with a key; a state moved by compare-and-set, its loss kept |
| `Store/EngineRowCodec.swift` | a row as its columns and back; dates with milliseconds, always the same width |
| `Store/StoreMigrations.swift` and `+Contract`, `+Run`, `+Queue`, `+Roles`, `+Costs`, `+Schedules`, `+Requests` | the steps of the schema, ten numbers a lane (D212). **Touching** a step that has been applied is refused by every store that applied it |
| `Store/Store+Outbox.swift` | lines for the Registro and the older files, in the transaction, written after it, once, whatever is killed |
| `Store/Store+Import.swift` · `Store+Tasks.swift` | the two JSONL of before, read in and kept up; the executor's records as rows |
| `Store/Store+EndOfRun.swift` | everything a run's end writes, as one |
| `Store/EngineHealth.swift` | the store as the service finds it and as `doctor` says it |
| `Store/StoreFault.swift` | the points where a check kills the process; nothing else sets it |
| `RegistroStore.swift` | the Registro's file, `registro.jsonl`: events appended under a lock and synced, never rewritten, a line it cannot read skipped and counted; STOP and «away» as files the guard reads even when the service does not answer; the guard's categories a project's folder switched off (`guard.json`) |
| `RegistroCommand.swift` | `lampd item` (`new`, `show` — the asking agent reads its answer, and whether it reached its conversation —, `list` — the director reads its roles' blocked items —, `digest` — what changed of class, exit 3 when nothing did —, `probe`, `answer`, `seen`, `resolve`, `withdraw`, `snooze`, `give`, `close`, `message`, `relink`, `note`) as agents, adapters and scripts write; a proposal without its deadline and an only-you default refused; a role proposal with a default, a deadline or an act refused, its payload (`--proposal <json>`) checked and kept; an Org chart team's routing (`teams.json`); the Inbox as text; `item gone --owner` passes a vanished owner's items to the director or the person (P14) |
| `RegistroCommand+New.swift` · `RegistroCommand+Action.swift` · `RegistroCommand+Show.swift` · `RegistroCommand+Stats.swift` · `Options.swift` | `item new` and its shape; the person's action in the command's words and the id it names; what the command prints; `item stats`; `--name value` read |
| `RequestDesk.swift` · `RequestDesk+Leave.swift` · `RequestDesk+Task.swift` · `RequestDesk+Target.swift` · `RequestDesk+Again.swift` · `RequestDesk+Withdraw.swift` · `RequestDesk+Stale.swift` · `RequestDesk+Word.swift` · `PlanReview.swift` · `TargetReader.swift` · `RequestAsker.swift` · `RequestCommand.swift` · `ItemDesk+Request.swift` · `ItemDesk+Step.swift` · `CardProof.swift` · `PatternChild.swift` · `WorkReviewDesk.swift` · `MergedConfirmations.swift` | a request filed, answered, skipped, set aside, or closed by another road: one write of the store's with what the Registro says of it; `item new --request`, `item respond`, `item skip`, `item dismiss`; a card's step, sealed by lampd, run as the person for its own project, `item step`, and its task dropped, `item drop` (D346); a form's patterns in a child of `lampd` that is killed at its second (D237); who may give the verdict on work in review, read in the write of each verdict, `work review-policy`, and review cards each reviewer answers on their own (A-I27); a confirmation that only asks to merge, said yes to by the round as `system:pr-merged` once every pull request it names is merged, a state kept five minutes (A-I29) |
| `DecisionDesk.swift` · `DecisionDesk+Run.swift` · `DecisionDesk+Expiry.swift` · `DecisionEffects.swift` · `DecisionRights.swift` · `DecisionSigning.swift` · `BundleCommand.swift` | a decision proposed and signed, chosen, each of its effects done once in a transaction of its own with its rights read there, gone on with when a process was killed, expired when nobody chose; several in one write (D275–D277) |
| `ItemFilesCommand.swift` | `item attach` and `item file` |
| `ProductDesk.swift` · `ProductCommand.swift` · `ProductDeliver.swift` · `LiveProductReader.swift` · `ProductReview.swift` · `ReviewVerdict.swift` · `ItemDesk+Review.swift` · `ReviewPath.swift` · `MadeStars.swift` · `ProductBytes.swift` | an item's products in the store: `item product add\|update\|move\|list`, one primary a type, the same external id the same product; what a run made put on its item at its end; a file delivered with its receipt (`item deliver`); the person's verdict on work in review, `work verdict` and the apps' `approve`, `request_changes`, `send_back`, and what each row's `review` says, with what looks after work in review: a review nothing looks after is stalled and takes the verdict on its row, one a request, a run, a wake, a monitor or a recovery looks after is answered there (A-A18); the person's star on «Made» (`item product star`, `madeStars`, and card by card `--product`, `productStars`) and the bytes of a card's preview given by the product's id (A-W11, A-W13) |
| `WorkFolder.swift` | which folders an agent's files may come from: its task's, else its project's, never the one it names (D288) |
| `Caller.swift` | who runs a command, the person or an agent (D232) |
| `PersonVerbs.swift` | the verbs that answer or act for the person, refused when an agent runs them, `mac-link` included (D285) |
| `TidyDesk.swift` · `TidyCommand.swift` · `DecisionEffects+Archive.swift` | `lampd item tidy`: the person's policy in lampd's store, an agent's archive and its way back with who, run and why, a proposal of up to fifty cards filed as a decision, the cards left out before, the scan; accepted, the ticked cards put away in one write or none when one moved (D420) |
| `RunScope.swift` | what a run started by the executor may say and read in the Registro: its own project's items and what its role was given, and none of the person's verbs (D239) |
| `AgentSkill.swift` · `SkilledProcess.swift` · `SkillCommand.swift` | the manual on disk, one read-only folder a version, and which version a conversation started with; the run given it (`--add-dir`, its own item verbs allowed, the contract after a fresh run's instructions); `lampd skill` (D236) |
| `RegistroCollect.swift` | `lampd rotation --session <id>`: whether to rotate, the handoff checked to exist (exit 4 when it does not), the instructions' fingerprint; `lampd tokens --session <id> [--since t]`: a conversation's four counters, one message counted once; `lampd handoff --session <id>`: the fresh session's note from a transcript, sub-agents left out; `lampd collect [--since 6h]`: each conversation file read from where the last run stopped, once it has been quiet a minute and a half — a file seen for the first time only for its last, recent turn —; the person writing since the last read is a free message, which closes the net's questions there; the assistant's last words before the person spoke again, and the last answer of a file, given to `TurnCapture`; sub-agents skipped; offsets and the last turn kept in `collect.json`; a conversation another tool runs in its own hidden folder of the home (an observer echoing other agents' blocks) raises nothing |
| `Costs/CostLedger.swift` | the events written: a chain's last is what it says now, the ones before are in no total |
| `Costs/RunCosts.swift` | a run's receipts kept and charged, at its end and at every round; the events for `RunEnd.costs` |
| `Costs/TranscriptCosts.swift` | the teams' conversations, only what is new, a message by its id; a run's own left to its receipt |
| `Costs/CostReports.swift` | the sums, made each time; the gaps; an item and what came of it |
| `Costs/HelloCosts.swift` | a hello of a role's test: the project's and account's caps looked at before it, what it took charged as a hello, which the role's own cap does not count (J6); one with no end is not known |
| `Costs/CostAccounts.swift` · `Costs/CostsCommand.swift` · `Costs/CostsVerb.swift` | how an account is billed; `lampd costs` and the round's look |
| `Costs/PersonOnly.swift` | whether a word only the person may say is said from inside an agent |
| `Budgets/BudgetBook.swift` · `+Observe` · `+Stops` | the caps in the store: what each sees, opens, stops and lets go on, in the caller's transaction |
| `Budgets/BudgetRound.swift` | the round's part: the answers, the windows, the stops owed, the going on |
| `Budgets/BudgetedProcess.swift` | a run's process watched line by line for its caps |
| `Budgets/BudgetItems.swift` · `BudgetScopes.swift` · `BudgetWindows.swift` · `BudgetCommand.swift` | the cards, as written and as kept; what a cap may be over; the accounts' windows as kept; `lampd budget` |
| `TeamSpend.swift` | what each role of a team spent in seven days: `lampd costs --period 7d --by role`, the same events by the same words, with the calls and the runs behind them; a role with none has no measure |
| `LampDArguments.swift` | what each verb of `lampd` takes, checked before any runs: `--help`, `-h`, an option or a word it does not know, a value missing or given twice print that verb's usage, exit non-zero (the guard hook's with 1, never 2) and touch nothing |
| `TeamCommand.swift` | `lampd team check <folder>`: the folder read from the disk — a link, a file over 1 MB, text not UTF-8 refused — and `TeamFormat`'s verdict, one line per role, exit 1 with each problem; `team wake --project p [--trigger t] [--role r]`: `WakeBrake` on the director's ledger (`team-wakes.json`, under a lock), the digest since the last run, exit 0 with it to run and 3 not to; `team done`: the run's end, its progress read from the digest it left; `team log`: the skips and holds with their reasons; `team apply --folder f [--files -]`: the Hub's files checked before anything is written, registered in `teams.json` with folder and roles, a leaving role's items passed on and its folder kept aside; `team live`: every team as it runs, as JSON |
| `TaskLedger.swift` | the executor's two tables, rows of the engine's store since D210, written under one lock and after each commit to `tasks.jsonl` and `task-runs.jsonl`, the JSON lines an older `lampd` reads, the latest line of a task or of a run winning: a task's spec, who started it (the person, or a rule — counted against the cumulative cap), its team, and whether it is ready, deferred on items, suspended, done, failed, unknown or dropped on the person's word; a run's unit, its phase — launching, launched, started, finished, launch failed, launch timed out, lost — and its outcome, tokens, cost and items |
| `TaskRecord.swift` · `TaskRunRecord.swift` | the two rows the ledger keeps |
| `TaskExecutor.swift` | `lampd task start --spec`: the task as a transient unit, `systemd-run --user --unit lampboard-task-<id> --collect` with `Restart=no` and a `RuntimeMaxSec`, the run's row written before `systemd-run` is called; a start that times out or a run that never says it ended (`reap`) leaves the task unknown, and it is never started again by itself; the caps asked before each start and after each run (`ExecutorCaps`, by cost), a hold written as one item, a signed-out account one only-you item; `task exec`, what the unit runs: the adapter, the whole result kept, the items owned by the team's role and routed through its director, a director's `NOTE <item>:` lines as its notes, a rotation's chain relinked, a run past its cap suspended with one blocked item, a task that asks the person deferred with no process left alive, `team done` at its end; `task resume`: on its last session, told the person's answers; `resumeAnswered`, on the round: a deferred task whose every answer is in, resumed once — never a director's, whose next wake reads the answer in its digest and ends it (`supersedeDeferred`) —, unless the courier delivered an answer or its session has a box now — each answer claimed for the resume before the launch, so `AnswerCourier` never carries it too; `task list`; the account's windows read as `lampd usage` reads them, kept ten minutes (`ExecutorWindows`) |
| `TaskExecutor+SessionRules.swift` | the choice of a session in the transaction that asks, what a run begins with, what the person asked of the next |
| `CheckoutDesk.swift` · `+Work` · `+Caller` · `+Summary` | an item in one run's hands (D331): the taking, the letting go, the claim's and the end's part of it; whose work it is, what it waits for, how it follows the Registro; which run asks (D332) |
| `CheckoutDesk+Queue.swift` | a queued run about a piece of work: its place in the line (E-Q4), whether it is still wanted (E-Q8, E-Q9), what a stop in line leaves (E-X4), what a reassignment ends (D338) |
| `WakeDesk+Messages.swift` · `WorkCommand+Messages.swift` | what the person said and no run has read: edit, discard, order, now (D337) |
| `WorkCommand.swift` · `+Role` | `lampd work`: session, timer, show, take, release, review, block, assign, depends, part; who may say each |
| `InterviewDesk.swift` · `+Talk` · `+Run` · `+Hold` · `InterviewCommand.swift` · `InterviewLink.swift` · `InterviewRound.swift` | a project's first task (O03–O07, T-O14): its plan, proposals and the person's word; started as its role's piece of work with no wake of its own, and a second start the one still open (J7); what holds its run, and the team moved to another registered account so it goes on (J7); which run serves it (its own, or one woken about it) and what that run may do of the accepted scope though it is no director; its runs written by the Mac's link and started by the service, the executor on or off, the person's word and «Try again» starting the next one under every brake, with the Registro off too; a queued run lampd does not start said with lampd's reason (J2); the work of the person's yes given to a role lampd does not run by itself, its role woken for those wakes alone (J4); what the person's own work (the first task, the work of their yes) asks of such a role written with the executor off: their words on it, its parts ended, what it waited for ended (J2); the project chat's welcome and the person's words there wake its top role, director or not, the team's roles on or off (J4) |
| `PersonsYes.swift` | the person's word a piece of work comes from (J4): the first task they gave a role, or a task made of a proposal; what a role makes under it comes back to them to look at, and its role may not close it alone; its wakes are admitted and its runs go though the team's roles do not start by themselves, under every other brake; so are the person's own in the project's chat (`chat`: its welcome, their words), talk and never work |
| `InterviewInput.swift` · `InterviewDesk+Inbox.swift` | what `lampd interview ask` and `answer` read on standard input, the forms an agent writes taken and every refusal naming the shape with an example; the first conversations the Inbox puts in To do, waiting with no row that led to them (J2) |
| `WakeDesk+Words.swift` · `+Round` | what a role reads when it is woken for its own work; the causes of a look — what waited, parents, stalls, comments, clocks — kept while its team's roles do not start (D335, D404), and the roles that are not directors |
| `WakeDesk.swift` · `+Pass` · `+Read` · `+Shown` | the wakes of this machine: a cause written once, what holds it, the run that has it, what the run reads of it; the pass over a role's wakes; how they are shown, and `team-wakes.json` taken over |
| `DeliveryDesk.swift` | the trip of each of the person's words (D246): the row, its lease and its fence, the proof that an agent has it, the wake that carries it. **Touching it** can say one answer twice to an agent at work, or lose it |
| `TeamCommand+Wakes.swift` | `lampd team wake` · `done` · `log`, «Run now» |
| `ProjectTmux.swift` | the tmux sessions the app opened in a removed project's folder, by the name it gives them, closed with the project (item 58) |
| `TeamCommand+Roles.swift` · `RoleWake.swift` | `lampd team roles`: the person's word that a team's roles start by themselves, and lampd's engine on for it (D404); the door a routine's dispatch wakes a role's work by |
| `TaskExecutor+Dispatch.swift` · `+Claim` · `+End` · `+Session` · `+Stop` | a queued run given to systemd, with every gate asked again; the unit's claim and what it reads; everything a run leaves, as one, and whether it is tried again; the session for the next; Stop |
| `TaskExecutor+Retry.swift` · `RetryDesk.swift` | what was decided of a run's retry, in its end's own write; what is due; why a start waits: the caps, the limits, the brake (D315–D321), and the hour of a piece of work its role failed on, whatever woke it (E-W19). **Touching it** can start runs nobody asked for |
| `RetryDesk+Ask.swift` · `RetryCommand.swift` | `lampd task retry` and `task cap`: a run tried again at somebody's word, once (D322); how many go at once (D321) |
| `AttentionRequests.swift` | the older ordinary confirmations of one asker and addressee, left out of the Inbox lampd builds (D364) |
| `BlockerFacts.swift` | what the blocker walk reads from the store, and one card per terminal blocker, «holds N» (D363) |
| `InboxCountsCommand.swift` · `TaskHistoryCommand.swift` | `lampd inbox --counts` and `lampd task history`: the badge without words, the runs that went wrong a page at a time (D367). **Caller missing**: their line in `main.swift` is the integrator's |
| `AttentionDesk.swift` | the cards a run's life leaves, at each look: a failure's goes with a newer run, a role in error has one (D360–D362) |
| `LimitDesk.swift` · `+Cards` · `+Keys` · `Store/StoreMigrations+Retry.swift` · `Store/StoreMigrations+Attention.swift` | what an account's limit holds, its one card, what ends it early (D315–D317); the steps of lane A |
| `EngineClock.swift` | when the engine next has something to do, between two rounds |
| `Routines/RoutineLeftovers.swift` | at lampd's start, the routines of a project it no longer knows (no team, no kept folder) put away, their runs kept: a project gone before Forget put routines away left them in Routines for ever (entry 114); nothing is done when teams.json cannot be read |
| `Routines/RoutineDesk+Ancestry.swift` · `Routines/RoutineCalls.swift` | who caused a routine's run (T-R24): a call's run token (`X-LampBoard-Source-Run-Token`) checked before any work is made, the chain above a run read from the store; ported from Paperclip (MIT; `Ported/PAPERCLIP.md`) |
| `Escalations.swift` | where a role's blocked item stands on its reporting line (T-C15), for the digests, the manager's NOTE, the director's alarm and the Inbox |
| `AskFirst/AskFirstDesk.swift` · `+Store` · `AskFirstCommand.swift` · `Store/StoreMigrations+Last.swift` (steps 88–89) | ask-first actions (A-I30), off until `askFirst` is on: a run's call stored and signed, its sealed card, the person's yes run once, the outcome given back in one wake per run, the hour and the cut run settled; `lampd action` |
| `RoutineCauseSuite` · `EscalationSuite` · `AskFirstSuite` | lane last's cases: T-R24, T-C15 and A-I30 with Paperclip's own, and an agent's approval refused |
| `AskFirstCircuitSuite` | A-I30 with the real lampd, retries off: what came of the person's yes or no on an ask-first action wakes the role as the person's word (D329) |
| `RetrySiblingsSuite` | red 6's siblings (D410, E-W19): with retries off, the wakes lampd writes by itself about a piece of work never start again a role whose last run on it failed |
| `WatchFoldSuite` | a watch whose work is closed (A-M15): the role's page says so, for the Mac to fold it |
| `RoleProgramSuite` | a role's program, the person's wrapper of Claude Code, started by its runs in place of the `claude` lampd finds, so a run has the environment the person's own sessions have |
| `TeamApplyRolesSuite` | J7: `lampd team apply` leaves a team's roles as the person left them, on stays on and off stays off, and says which, with the real lampd |
| `NodeJourneysSuite` | what a new person meets on the machine that runs lampd (J2, J3, J6): the goal typed at New project reaches lampd's goals, the accounts a team may run on listed, a team's account moved |
| `ReviewWantingSuite` | J4: work sent to the person for a review nothing put to them, and their Approve refused in the engine's words: a review the person must give is a way into review only once each thing it asks has a card |
| `FromYourYesCircuitSuite` | J4, on lampd: work under the person's first task carries that word, its role may not close it alone, it comes back to them with what it made; «Talk to the chief» with the first conversation open starts nothing |
| `ChatOpenedLinkSuite` · `InterviewInputSuite` · `CrewQuotaSuite` | J2, on lampd: where talking goes while the first conversation is open, and its To do row; the shapes `interview ask` takes and the refusals that name them; the role page's quota hold found under the account's full key |
| `InterviewRoundSuite` | J2: the first conversation's runs, written by the Mac's link and started by the service, its executor on or off |
| `PersonsYesRunSuite` | J2/J4: flat team, roles off, no config.json: the yes's child made, assigned, its wake admitted, its run once, back to the person with the file; work of nobody's yes stays held automatic_off |
| `ReadyTeamChatSuite` | J4: a ready-made team just added, roles off, no config.json: Front Desk (flat, one role, no chief) and an org team whose director lampd does not run; the chat's route names the role and says it wakes it, the welcome runs it once, the person's words there once more; a role's own item that is not the chat starts nothing |
| `FirstTaskWakesSuite` | J2: flat team, roles off, no config.json: the yes's child approved, the first task wakes its chief once for its parts ended and the chief resolves it; the person's «I already decided this» on it wakes the chief once; a role's own work of nobody's yes has nothing asked of it with the executor off |
| `RestartCircuitSuite` | red 3's third shape: the machine killed hard mid-run, lampd started again, the role's queued runs start; real processes |
| `TaskExecutor+Start.swift` · `+Resume` · `+Exec` · `+Items` · `+Caps` · `+Reap` · `+Queries` · `+Live` | the executor's pieces, a file each: the start and the launch, the resume, what the unit runs, what a run's answer writes in the Registro, what a cap counts and the item a hold writes, runs given up, what is known of a role, this machine's executor |
| `TaskUnits.swift` · `ExecutorWindows.swift` | the transient unit and `systemd-run`; the account's windows for a task |
| `TeamWaker.swift` | the teams on the Registro's round, with `executor` on: the deferred tasks whose answers are all in resumed (the person's own, and those of the teams in `teams`), and for the projects in `teams` only: each Org chart director offered a wake on a new digest, or once on the digest a run just ended on, which the brake skips; a wake it lets go started as an automatic task with the digest as its instructions, on the director's last session — rotated from the handoff note when `SessionRotation` says so — and `team done` when the start fails; a director whose last start or run was cut short not woken again; the assigned-work invariant over the executor's live runs and the queued wakes, a project's absences one problem that a passing probe closes (D207) |
| `RoleProbe.swift` · `RoleCommand.swift` · `RunSurroundings.swift` | `lampd role test --project p [--role r] [--no-hello] [--json]` (D231): the role's folder, its agent's program as a run finds it, its version where the model wants one, how it signs in by the names of the variables the agent is given, all in the environment a run gets (systemd's for the user, and what the service's executor sets over it), then the agent asked to say hello — the one step that spends, held by STOP and left out by `--no-hello`; nothing the agent printed is shown or logged, no credential file is opened; exit 0 pass, 3 to look at, 1 failed |
| `RoleKeeper.swift` · `RoleRuns.swift` · `EngineRoleStore.swift` · `Store/StoreMigrations+Roles.swift` | a role's life (D230, D233): what the person asks of it (`lampd role list`, `pause`, `resume`, `terminate`, `retry`), the passes that carry it out (the round's takes every phase but the test), its runs stopped and proven gone by their units, its standing in `roles` with `roleWork` and `roleStops` beside it, a state moved by compare-and-set |
| `RoleFiles.swift` · `RoleCommand+Files.swift` | a role's files on the disk (`lampd role files`, `read`, `write`, `remove`), a link anywhere on the way refused; what a fresh session of it begins with, and the fingerprint a change of them makes another; the team as a tree (`lampd role chart`) |
| `GoalStore.swift` | `lampd goal show` and `set`: the goals in the node's own `goals.json`, the person's to set, an agent's to measure; a task's own goal (`--item`, `task-goals.json`), carried before its project's |
| `RoleHireDesk.swift` · `RoleProof.swift` | a yes to a role proposal carried out (D234): taken once with the proposal as it was, written, tested, ready or the item the person's again with why; who may propose (`lampd role may`); what a passed test is worth again |
| `CrewRead.swift` · `CrewDesk.swift` · `SpendDesk.swift` | the Hub's team pages and Usage asked over the Mac link: the store read, and the engine's own verbs, the person's alone (D290, D293) |
| `Roles/TeamKept.swift` | the bytes of a team's files that are no text, and what a save took away, whole, in `team-kept` of the state folder. **Touching** the order of keeping and taking away loses a file |
| `Roles/TeamDesk.swift` · `Roles/TeamSaves.swift` · `RoleCommand+History.swift` | the one door to a team's files (D270): read, compared with what the writer read, checked, written and kept under one lock; `lampd team history`, `diff`, `restore`, `account`. **Touching** the order of the row and the files loses a save cut short |
| `Roles/TeamEdits.swift` | what a run changed of its team's files, asked of the person, kept or put back (D271) |
| `Roles/RoleMembers.swift` · `Roles/RoleAssignDesk.swift` · `RoleCommand+Roster.swift` | a team's roles as they stand; which role runs a command, whether it may give, edit or comment (D272), what giving did; `lampd role may`, `show`, `proposals`, `duplicate` |
| `Roles/RoleCaps.swift` · `Roles/RoleHiredHook.swift` · `Roles/TeamAccount.swift` | the cap a role was hired with or its team's settings change; the person's program told of a new role; an account's folder (D273) |
| `Roles/RoleTrial.swift` · `Roles/RoleDrafts.swift` · `Roles/RolePurge.swift` · `RoleCommand+Draft.swift` · `RoleVerb.swift` | a role tested before it is saved, set up, taken off the books (D274); the words of `lampd role` |
| `RoleGate.swift` · `Caller.swift` | whether a role may be started: STOP and the project's stop from their own files before the store, then its holds; the budgets' hold, in their own transaction (`RoleGate.budget`); who runs a command, the person or an agent (D232) |
| `RecoveryDesk.swift` · `RecoveryDesk+Facts.swift` · `RecoveryDesk+Sweep.swift` · `RecoveryDesk+Ends.swift` · `RecoveryDesk+Questions.swift` · `RecoveryDesk+Handoff.swift` · `RecoveryDesk+Graph.swift` · `RecoveryDesk+Stranded.swift` | work that has no one to take it on: what is known of each item, the sweep and its claim, what a run's end asks for, the handoff after a run that ended well and left its work open and its repair ladder, work blocked behind a leaf nobody moves, stranded work taken up by the class of its last end (E-R20), the run nobody can prove and the continuation nobody needs. Nothing it asks for starts while retries are off |
| `Workspace/WorkspaceSetup.swift` · `Workspace/WorkspaceSetups.swift` · `Workspace/WorkspaceCommand.swift` · `Store/StoreMigrations+Workspace.swift` | a project's setup (E-K7, D411): the file read whole or refused, its digest, its templates, what lampd's environment gives it; the person's word sealed in the store, compared with the file at every run; `lampd workspace show\|allow\|off\|log\|sweep`; the steps 90–92 |
| `Workspace/WorkspaceRun.swift` · `Workspace/WorkspaceProcess.swift` · `Workspace/WorkspaceLog.swift` · `Workspace/WorkspaceSweep.swift` · `TaskExecutor+Workspace.swift` | around a role's run: the provision, each service on a leased loopback port until it answers, the run told where; after, each stopped and proven gone, the teardown, every port given back and proven free; each command and service a line, the faults red; after a crash, the sweep. Every command started through the run's own wrappers |
| `Workspace/AgentHome.swift` · `Workspace/AgentHomeBusy.swift` | a role's home (E-K6): `$AGENT_HOME`, a working copy of `agents/<role>/` for each run under a lock, saved back through `TeamDesk` at its end, a conflict kept aside; a busy home (E-T17): a queued run put off 5–15 s at most thirty times, uncharged, a claimed one waiting up to 30 s |
| `TaskExecutor+Fold.swift` · `TaskExecutor+Monitors.swift` · `WakeDesk+Recovery.swift` · `WorkCommand+Disposition.swift` · `RetriesCommand.swift` · `WatchdogDesk.swift` · `WatchdogScope.swift` | a quiet run whose own role closed its work, folded (E-M3); the monitors swept at every look (E-M4); what a run that goes on reads (A-M04, A-M17, A-M18); no review without a path, before the hand-over (A-M07); the person's word on retries (D410); a watchdog that is woken once for each stop of the work it watches (A-M11, A-M12), its writes kept inside that work (A-M13) |
| `WorkCloser.swift` | who says a piece of work is done with `lampd item resolve`: the run that has it, proved by its parents or its token (G2), as Paperclip's assignee sets its issue done; another role's run and a run about other work refused; a question to the person they did not hand over stays theirs (`RegistroSettle.swift`); `WorkCloseSuite` runs it with the real `lampd` |
| `TeamWaker+Director.swift` · `TeamWaker+Instructions.swift` · `TeamWaker+Absences.swift` | a director's wake, its words, the assigned-work invariant |
| `RegistroRound.swift` | the Registro's round every two minutes when `registro` is on (or once, `lampd round`): the net over the new turns, a role proposal left a week made «Not now», each fallen deadline held or run by the minimal executor, with `executor` on the teams' wakes and the invariant (`TeamWaker`), and for an Org chart team whose director's conversation, or its last executor run, has been silent half an hour with blocked items waiting, one «Director not responding» problem that a passing probe closes when it speaks again; what entered Needs you or Broken since the last read, told once (`news`), and every item an alert may stand for now (`pushLines`: Needs you, and Broken while broken, never a problem back) |
| `TaskRunner.swift` | `lampd task run --spec <file.json>` (§13 step 7): a task run by a `command` adapter — the executable alone, in the task's folder, the spec's JSON on standard input, the same deadline — or by Claude Code headless — `-p`, stream-json, edits accepted, the tools a short list (Read, Write, Edit, Glob, Grep), never permissions skipped — the instructions on standard input, in the task's folder (never `/` or the home), `CLAUDE_CONFIG_DIR` from the spec; the process injected (`TaskProcess`), so a test never launches `claude`; the run's own deadline (`timeoutSeconds`); the result in the contract, exit 0 pass, 1 fail, 3 can't tell |
| `Agents/AgentAdapter.swift` · `ClaudeAgent.swift` · `ProcessAgent.swift` · `HTTPAgent.swift` · `CodexAgent.swift` | the executor's agents (D262): what is asked of each and how each is run; `Agents.builtIn` is the one list. An address is asked with the system's `curl`, its addresses pinned (D265); Codex on the person's own home (D263) |
| `Agents/CodexHomes.swift` | a role's own CODEX_HOME (E-C7): the person's sign-in linked, their settings copied once, the role's skills in `skills/`; a newer sign-in of the same account Codex wrote over the link put back, 0600, when the run ends |
| `Acp/AcpRun.swift` · `Acp/AcpDriver.swift` · `Acp/AcpChannel.swift` | `lampd task acp` (E-E33): a run's Claude Code over ACP behind the CLI's own stream-json, the bridge in the run's group; steered, cancelled, its mode held, confined as the CLI is |
| `Acp/AcpLaunch.swift` · `Acp/RoleEngines.swift` | where the ACP engine's parts are, and why it cannot start; a role's engine, the person's word (`lampd role engine`) |
| `Agents/GeminiAgent.swift` | Gemini CLI run (T-L10): its prompt as its last word, a headless terminal, one fresh start when its session is gone; edits accepted unless the role's grant says more (`GrantedProcess`: yolo only with skip; confined by bubblewrap with its account, never its own sandbox, and never started unconfined); a role's skills not given to it, and said |
| `Agents/AntigravityHello.swift` | Antigravity's pinned ACP server found where the installer puts it and checked file by file against its inventory; its hello, one ACP turn, a permission it asks refused |
| `TaskExecutor+RoleSettle.swift` | a role's run, ended, settles the role (T-L20): error or idle, as its agent is settled in Paperclip; `lampd role clear` takes it out |
| `SkillTrials.swift` | Try it (T-S14): a hidden task of the executor with no team, given the one skill on its version, in a folder of the project's own; its end kept, nothing in the Registro; stopped while it goes, deleted once over, again; `lampd skill try` and the Mac's link |
| `Agents/LoginSessions.swift` | `claude /login` on a terminal of its own (`script`), held by the Mac's link: its first questions answered with their default, the page sent, the person's code typed in, Claude Code writing its own credentials; ended after ten minutes or with the link (E-N3) |
| `Roles/RoleModels.swift` · `Roles/RoleEffortKept.swift` · `Roles/RoleClear.swift` | a role's model, the person's word, over its team's (`lampd role model`, E-N6); its effort the same way, from the Mac's `effort` ask (T-L29); a role in error back to idle, its history kept, refused where Paperclip refuses it (`lampd role clear`, T-L20) |
| `Roles/RolePrograms.swift` | a role's program, the person's word (`lampd role program`): their own wrapper of Claude Code, an absolute executable, which a run of the role starts in place of the `claude` on lampd's PATH, so the run has the environment their own sessions of the role have; one said and gone fails the run, never the bare `claude` in its place |
| `Agents/AgentFolders.swift` · `Agents/AgentsCommand.swift` | the person's own agents, read from their folders; `lampd agents --runs` (what the executor can run here, installed or not); no sandbox is not an agent's to ask |
| `Agents/RunTokens.swift` · `Agents/RunBinding.swift` · `Store/StoreMigrations+Agents.swift` | a run's token (D267): made as the unit starts it, told to its process, its digest and its process in the store (steps 80, 82); which run a command is in when its cgroup does not say, and that a token is used in its own |
| `Agents/AgentGrants.swift` · `TeamWaker+Grants.swift` | what the person lets run (D262, step 81): a role by this agent, a folder's agent as its files are; `lampd agents allow`; the item that asks them |
| `Agents/AgentProbe.swift` | the environment test of a program, an address, a folder's agent; `lampd agents test --spec f` (E-N1) |
| `Agents/CodexQuotaProbe.swift` | Codex's windows asked of `codex app-server`, no turn started (E-C8): what the executor's caps read of it |
| `Agents/Nous/NousAgent.swift` · `Agents/Nous/NousGatewayRun.swift` · `Agents/Nous/NousProbe.swift` · `Agents/Nous/NousConfinement.swift` | Nous Research's agent (E-H1…E-H8): its program run once, never begun again on a lost session, its approvals the role's grant (`--yolo` with skip alone) and what a confined run of it reads and keeps; its API server asked with the system's `curl` (its run made, its events followed, its status asked, stopped); its environment test |
| `TeamSpec.swift` | which agent runs a team's director, and the spec it is given |
| `TaskProcess.swift` · `TaskRunner+Command.swift` | the process a run starts, injected; the `command` adapter's run |
| `LiveTaskProcess.swift` · `RunSupervision.swift` · `RunSpawn.swift` · `RunProcessTable.swift` · `RunSignals.swift` · `RunLock.swift` · `RunLimits.swift` · `RunEnvironment.swift` | the real process (D216): `posix_spawn` at the head of a group, its streams read as they come and not held, the reason first and then SIGTERM, the grace, SIGKILL to the group and to what carries the run's mark; the cleanup after the last record, the inactivity monitor from `/proc`; what of the environment a run gets; a stop kept from the start of `exec`; the lock by which a run whose process died is known dead |
| `RunGuard.swift` · `RunScratch.swift` · `PoisonedSession.swift` | who stops a run whose `exec` was killed; a run's temporary folder; the conversation the provider refuses, put by (D216, D217) |
| `RunGrants.swift` · `GrantCommand.swift` · `GrantedProcess.swift` · `RunBundle.swift` · `ToldProcess.swift` | the roles' grants in the store and their verb; a run's process with its grant, its skills, and who it is (D395). Each wrapper gives an agent's words by the agent the run says it is (`TaskInvocation.adapter`), never by its argv; a granted role where bubblewrap cannot be used is not started, never started with its grant dropped |
| `RunBudgetProbe.swift` | a run's token budget held against what its stream does not say: its sub-agents' calls, written beside the conversation, looked at while it runs (the rehearsal's R3) |
| `MonitorDesk.swift` | the monitors' rows and their sweep, which nothing calls yet (D397) |
| `MonitorCommand.swift` | `lampd item monitor`: a monitor kept by a role's run on its own items, or by the person (D397) |
| `RunFolder.swift` | a run's folder opened once, no link at any step, for the spawn to start in by its descriptor (D395) |
| `RunMask.swift` | what a run never sees of lampd: its secrets and the user manager's doors, under bubblewrap; fail closed where it cannot be (D395) |
| `RunSeal.swift` | lampd's seal on what only the person's verbs write: a grant, a message to a run (D395, D396) |
| `RunPlan.swift` | who is told when a run that plans begins and ends, whatever its end (A-I43); nobody by default |
| `RunMailbox.swift` | the messages for one run (D396) |
| `TaskExecutor+Ended.swift` | what a run is told, and what its row says of its end |
| `RunStartFailure.swift` | a process that could not be started, with the system's code under it |
| `ClaudeRunner.swift` | one Claude Code run read while it goes, and started once more on a fresh session when the one it was to go on from is dead and nothing was done (D217) |
| `TaskExecutor+Failure.swift` | what a failed run leaves the person: one item an account for a sign-in, for what no reset brings back, for a window, and one problem for a failure nobody can name (D215); the session the next run goes on from |
| `Store/Store+RunEvidence.swift` | a run's evidence (`RunEvidence`) in a table of its own beside `runs`, step 15 |
| `RunLog/RunOutputTap.swift` · `RunLogWriter.swift` · `RunLogFiles.swift` · `RunLogHash.swift` | a run's log while it goes (D250, D251): a file an attempt, `0600`, held while it is written, whole records only, synced within a second; a disk that does not write holds the run up for a minute and then counts what it loses; thirty days |
| `RunLog/RunLogReader.swift` · `RunCommand.swift` | a log read while it is written and after, with its tries; `lampd task live`, `log`, `quiet` |
| `RunLog/RunRecorder.swift` · `RunLiveFiles.swift` | what the unit leaves while it goes: the log, what it does now (`task-live`, gone at its end), the log's row and event, when it last wrote, who its process is, whether anything began |
| `RunLog/RunBoard.swift` · `RunKeeper.swift` | the runs as the person sees them, their decisions on a quiet one as `run.watch` events (D252); what dead runs and old logs leave, swept |
| `RunLog/RunIdentity.swift` · `RunFold.swift` | whose a process is: its number, its start, its boot and PID namespace (E-E18); a run that closed its work and went silent, folded (E-M3). `RunFold` and the verdict of `RunIdentity` have no caller yet (D253) |
| `RunCheckpoints.swift` | what each run going has spent, a small file replaced whole; what a lost run's row is filled from |
| `AnswerCourier.swift` | the person's answer — and an undo, and an item given to an agent, each with its own claim — carried into the asking agent's conversation (§7): one message, «Answer from the person on <id> «<title>»: <answer>. Act on it; …», into the box of the conversation `ItemReach.route` names at that moment (D196) — Claude Code's own (D81), found under `~/.claude/sessions/` on the terms of `PeerSender`: the process running and started when the file says (`/proc`), the file, the key and the socket the user's, never a link —; right after `item answer`, the phone's or the Mac's answer, and at each Registro round; a claim written before it goes and the result after, under a lock of its own, so it goes once and never again after a restart; a session not running gets nothing and nothing is written, until a round finds it running; a refusal noted on the item and tried again, five times at most; answers older than two weeks left, and one carried more than an hour late says when it was given |
| `AnswerCourier+Words.swift` · `AnswerCourier+Due.swift` · `AnswerCourier+Trips.swift` · `SessionBoxes.swift` | what the agent reads, what is still to carry, where each goes; Claude Code's message boxes on this machine |
| `ItemDesk.swift` | what the person does to an item, carried out the same way from the Mac's link, the phone's `v1` and `lampd item`: refused with its reason — a second answer with the first one said, checked and written in one step (D206) —, else written, then what follows — the gift or the answer carried, the item's own check run (30 s, a command that only looks), the frozen act run after «to check», the mixed act split in two items |
| `ItemFiles.swift` | the pictures of the items' conversations: `0600` in a folder an item, named by what they hold, told by their bytes, refused under 5 GB free, put together from their pieces, swept ninety days after the item is done (D197) |
| `ItemPickup.swift` | whether an agent took the person's words up, and what its turn ended on, read from the transcript: our own message and work after it, or nothing |
| `LanguageFile.swift` | the language agents write to the person in, as this machine knows it |
| `ItemReach.swift` | who can be reached about an item from this machine: `route`, the one answer to where the person's words go, which the page, `item show`, the courier and the push use (D196); `filer`, the conversation an item is filed from; the owner's conversation, running or at rest with its folder, and the agents of the project to give it to — the team's roles with a known conversation, the director the executor wakes, the project chat's top role its words wake (J4), the conversations running there, a worktree's under its repository; `SessionBoxes.running` |
| `StartQuestion.swift` | Claude Code's «Do you trust this folder?» before a start (row 41): on the Inbox's routes at rest or woken, whether a start in the folder will meet it (`MoveHere.isTrusted` on the settings file, read once an Inbox) and the tmux session whose pane sits on it now (`list-panes`, `capture-pane`, two seconds each); never answered, nothing written |
| `GiveWatched.swift` | a task given with its watchdog in one ask (A-M15): the words made an item of the role's, assigned to it and watched by another role of the team |
| `ActRunner.swift` | the minimal executor (P9): a frozen act's commands, part by part in their folder, stopped at the first failure; a precondition held only when its own command exits 0, never when it has none; off unless `executor` is on and the project is named in `deadlines` |

# The companion mod

Not Swift: a Claude Code plugin of function hooks (Claude Code 2.1.287 and later),
in this repository because the repository is its marketplace
(`.claude-plugin/marketplace.json`, plugin `lampboard`, installed as
`lampboard@lampboard`).

### `mod/hooks/register.js`
Seven hooks, `session.start`, `session.measure`, `tool.call`, `tool.check`,
`session.receive`, `ui.render` and `session.end`, each passing the event on first and then posting to `/mod` on
`127.0.0.1` with the token — `tool.check` only for a real call the engine would
put to its dialog, asking `/check` with a nonce and its HMAC made with the permission key (never the key itself, and never the token),
and returning the panel's `allow` or `deny` only when the answer is signed back,
the engine's own `ask` otherwise (D80); an edit's or a write's lines counted from its input and sent as numbers (D87); on `AskUserQuestion` in `tool.call`, a question of one choice and two to four options put to `/question` the same way, answered only with a signed choice (D86);
`session.receive`, which takes a message that starts with the panel's side-question
line before the session sees it, whole or cut, proven or not, and only when proven answers it with
`$.model.fork` over the conversation and posts the answer once the port has said again that it is LampBoard (D82) — its one use of the
model, and the one time it reads the conversation; `ui.render` on the band above the prompt, asked of `/mod/band` every five seconds
from one clock per interactive session, stopped at its end, emptied when the panel stops answering, labels sharing the width, redrawn on change, a digit posting `/mod/band/open` — drawn on the screen, never in the conversation (D84);
and `/lampmaster <question>`, registered at the start, which posts the typed
question to `/lampmaster/tool` and prints the answer to the person only (D71); and
`/handoff <name>` (D91), which asks a fork over the conversation for the handoff —
its second and last use of the model — and posts it to `/handoff`, proven with the
permission key, once the port has said again that it is LampBoard. It reads
the home (`HOME`, absolute only — never `LAMPBOARD_HOME`, which a project's settings
can set, D80), the token, the port and the permission key, and nothing else; it sends nothing until that port answers `/health` as LampBoard, since
a project's settings can set environment variables for its sessions and a cloned
repository could point the mod at a port of its choosing:
no conversation but for a proven side question, no file of the project, no command. When the panel is not there,
or answers anything, it does nothing and says nothing. `claude plugin validate
--strict` lists exactly that, and is what the panel will show (5.10).

### `mod/hooks/look.js`
Claude Code's look (D134). It is drawn only where the panel answers `GET /mod/look`
with on for the session, and only on the terminal surface. Every hook has a
component matcher, because the engine takes one unmatched hook per event:
- `UserMessage`: a framed prompt.
- `ToolGroup`: unfolded into one row per call.
- `ToolUse`: the call's row, or a checklist for the task tools.
- `ToolResult`: a framed diff, or one dim line.
- `Spinner`: one word for what the turn is doing.
- `TurnDuration`: how long the turn took.
- `PromptHint`: the model and how full the context is.

It finds the panel with its own copy of the lookup, for the same reason `lamps.js` has one.

> **Touching here** draws over Claude Code's own rows: a hook that throws or
> returns a tree the engine refuses blanks that row. `Scripts/check-mod.sh` runs
> `claude plugin validate`, but only a session shows what a row looks like.

### `mod/hooks/lamps.js`
The pane of `/lamps` (D131): every session of `GET /sessions`, the ones that want
something first, a button each that posts `/mod/band/open` as the band's digits do.
Opened only by the command; its clock stops when the pane closes. It finds the
panel on its own, a copy of `register.js`'s lookup, because Claude Code's check
follows `$` into no function imported from another file; `/lamps` itself is
registered in `register.js`'s `session.start`, the one an engine takes.

> **Touching here** changes the wire format `ModReport.swift` reads: version 1 on
> both sides, or the panel refuses it. Anything added to what the mod reads or
> where it posts changes what people agreed to install.

---

# Vendored code

| Folder | What it is |
|---|---|
| `Vendor/SwiftTerm` | SwiftTerm 1.20.0 (MIT), the terminal emulator behind the live view (D129). Copied without its iOS views, its documentation and its Metal shader; `VENDORED.md` records the upstream commit, what was left out and every local patch, each marked `Vendored patch <n>` in the source. **Touching it** means a change nobody upstream will review: write it down there, or it is lost at the next update |
| `Vendor/SQLite` | SQLite 3.54.1 (public domain), its amalgamation unmodified, the store of `lampd`'s engine (D210), in `lampd` alone. `VENDORED.md` records the archive, its published hash and the compile-time options. **Touching it** is replacing it whole |
| `Vendor/Clarc` | Part of Clarc (Apache 2.0), a native Mac client for Claude Code: its message views and its transcript line reader, behind the Hub's transcript (D147, D165). Only those files; the rest of the app, its message list and its session store were left out. `VENDORED.md` records the commit, what was taken, and five local patches, each marked in the source; every file says at its top that it was modified, as the licence asks. **Touching it**: the same rule as SwiftTerm |

# Scripts

| File | What |
|---|---|
| `Scripts/carry-skills.py` | writes `CarriedSkills.swift` from `Tests/skills`: the skills are in the program, because `lampd` is one binary (D227) |
| `Scripts/build-app.sh` | bundle into `dist/`, stable signature when available, with a deadline |
| `Scripts/create-signing-identity.sh` | persistent certificate, **idempotent and self-verifying** |
| `Scripts/make-icon.py` | draws the icon at every size macOS asks for and writes `Resources/LampBoard.icns`; `--preview` adds the small-size contact sheet |
| `Scripts/make-screenshots.sh` | the README's images, taken from the demo: the real app on a temporary home playing `DemoScript`, the one place demo data lives (D64), under a band that says DEMO (D126); `screencapture -l` reads the window's backing store, which works with the screen locked. `LAMPBOARD_BIN` points it at a build other than the bundle. The widest **visible** window of the process: a text field leaves a hidden, wider one behind |
| `Scripts/make-cask.sh` | renders the Homebrew cask from a **published** release, taking the checksum from the asset GitHub serves rather than from `dist/` |
| `Scripts/release.sh` | disk image into `dist/`, twice — under the version and under the version-free name the `latest` address serves; signs, notarizes and staples when the keychain allows it, and says which of the three outcomes it reached |
| `Scripts/release-remote.sh` | the release cut on the Mac that signs, from any machine that reaches it (D106): the tag to the mirror, `release.sh` run over ssh with that account's own keychain, the four files brought back into `dist/` |
| `Scripts/eval-manual.py` | thirteen scenarios of the agents' manual, judged on what the agent left: the Registro, the folder, the exit code (A-M21). It costs tokens and nothing runs it by itself; `LampDTests` judges it with a fake agent that obeys and one that does not |
| `Scripts/embed-skill.py` | writes `docs/09-registro-for-agents.md` into `AgentManualText.swift`, the manual `lampd` carries (D236); run after editing it, or `AgentManualSuite` fails |
| `Scripts/embed-mod.py` | writes the files under `mod/` into the `ModFiles*.swift` sources the app installs the mod from (D66), and the version and the list in `ModFiles.swift`; run after editing the mod, or `ModFilesSuite` fails |
| `Scripts/check-mod.sh` | the companion mod as Claude Code reads it, through `claude plugin validate`: a module that breaks one rule is dropped whole and silently from every session (D112); part of `test.sh`, attacked by `bite.sh` |
| `Scripts/make-pkg.sh` | the installer package a fleet manager deploys, wrapped around the bundle `release.sh` already stapled: a disk image has no version field and an MDM needs one to read. Refuses to produce an unsigned package, and needs a Developer ID **Installer** certificate, which is not the one that signs the app |
| `Scripts/test.sh` | both suites, the Mac as a source, the Core and NodeLink built for iOS, what the Mac app links, the pins, then the documentation check |
| `Scripts/test-ios.sh` | builds the Core, then NodeLink, for the iOS simulator with warnings as errors (D173, D175); the packages' clones are kept between runs. Exits 3 where there is no iOS SDK. Part of `test.sh`, attacked by `bite.sh` with an `import AppKit` |
| `Scripts/check-app-links.sh` | reads the manifest as a Mac does and fails if the Mac app reaches a product of another package but the ssh server's four (swift-nio-ssh, swift-nio, swift-crypto) through `LampBoardMacSource` (D175, D180): Citadel stays NodeLink's. Exits 3 off a Mac. Part of `test.sh`, attacked by `bite.sh --links` with the app naming NodeLink |
| `Scripts/check-team-keys.py` | the keys of a team against `Contracts/team-keys.json` and their readers, the locks in the Core, and every Swift file of the apps read for a control that does nothing (D222); part of `check-docs.sh`, attacked by `bite.sh` |
| `Scripts/check-pins.sh` | every package the dependency graph reaches has a pin in the committed `Package.resolved`, at the version the graph uses, and the build did not move one. SwiftPM itself says nothing when a pin is missing (measured). Exits 3 where there is no swift. Part of `test.sh`, attacked by `bite.sh --pins` with BigInt's pin removed |
| `Scripts/test-mac-source.sh` | the Mac as a source for the phone (W5): `MacSourceTests` on a Mac, or in the pinned `swift` image elsewhere (no AppKit needed); exits 3 with neither. Part of `test.sh`, attacked by `bite.sh --macsource` |
| `Scripts/test-nodelink.sh` | NodeLink over a real OpenSSH (D175): builds NodeLink and `V1ReferenceNode` in the pinned `swift` image, starts a node in a second container with the read key forced to the reference node's `stdio`, and runs `NodeLinkCheck` — the conformance battery and the key bites — on a network of its own. Needs docker, so not on the test Mac: exits 3 there. Attacked by `bite.sh --nodelink`: the forced command dropped, any host key let in, a row's field renamed |
| `Scripts/test-linux.sh` | builds the Core and runs the domain suite on Linux, in the `swift` image pinned by digest, on a copy of the working tree (D173). Needs docker, so not on the test Mac: exits 3 there. `Command`'s suite first with `SIGPIPE` at its default, then everything with it ignored. Attacked by `bite.sh --linux` with an unconditional `import Darwin` |
| `Scripts/claude-account.sh` | another Claude Code account on a machine (D187): `add <name>` makes `~/.claude-<name>` with every entry of `~/.claude` linked but the login, and always `projects` and `sessions`, and a copy of `~/.claude.json` without its login; `check` names what is not linked; `list`. Nothing is deleted |
| `Scripts/test-claude-account.sh` | `claude-account.sh` in a home of its own: 22 checks, red on a link Claude Code replaced with a file and on a history of the account's own |
| `Scripts/run-remote.sh` | the same gate on the test Mac: pushes the branch to a bare repository there, runs `test.sh` in a worktree of its own under a lock and a time limit; where that Mac is lives in the git-ignored `.env.machines` |
| `Scripts/check-contract.sh` | the assumptions about Claude Code, static or `--live`; `--record` re-records the golden baseline; `--node` on a Linux machine, from lampd's copy, without running Claude Code for its version |
| `Scripts/probe-tidy-live.sh` | D420's live probe: a real lampd in a home and port of its own, a role that puts a card away under the person's policy and is refused under theirs, an agent that may not set it, a proposal chosen card by card, and one whose card moved; PASS/FAIL a line |
| `Scripts/probe-workspace-live.sh` | the workspace lane's live probe on a machine with a real `systemd --user` (D411): off as it comes, an agent's allow refused and red, a role's run that reaches its service and leaves nothing (process, port, lease), its home's copy saved back, a crash swept and red, a changed setup red and not run |
| `Scripts/probe-recover-live.sh` | P4's live probe on a machine with a real `systemd --user`: the person's word on retries, a run the machine's shutdown cuts (E-R12), a quiet run folded (E-M3), a monitor swept (E-M4); a home of its own under /tmp, PASS/FAIL a line |
| `Scripts/lampd-build.sh` | `lampd` as one static Linux binary, with the Static Linux SDK in the `swift` image pinned by digest (D178). Exits 3 without docker |
| `Scripts/lampd-install.sh` | installs `lampd` for this account from this checkout: the binary and its link, the contract's runner, the units and `deploy/tmux/lampboard.conf` (as `~/.config/lampd/tmux.conf`, read by a line of the person's own `~/.tmux.conf`, never written) marked with their commit; refuses a unit it did not write; the ACP bridge, or says how to run Claude on the command line; `--uninstall` |
| `Scripts/acp-bridge-install.sh` · `deploy/acp/package.json` · `package-lock.json` | the ACP bridge (D405) into a folder of lampd's own: its npm hash the pinned one or nothing is fetched, every package of the lock checked by `npm ci`, no install script, no platform binary |
| `Scripts/test-inbox-e2e.sh` | the Hub's Inbox on its own: every path of the approved mock's test, and the conversation opened from an item; the piece `bite.sh` attacks |
| `Scripts/test-hub-column-e2e.sh` | the Hub's column on its own: what its rows say on hover, and LampMaster's way in with no row; the piece `bite.sh` attacks |
| `Scripts/test-parity-e2e.sh` | the Mac app's parity with `lampd`'s golden files on its own (`LampBoardE2E parity`), each recorded session with a process, through two sweeps; exits 3 off a Mac; attacked by `bite.sh --parity` |
| `Scripts/test-lampd.sh` | `lampd` on a fake node behind OpenSSH (D178): its suite, the recorded hooks against the parity files, every route with an owner, the conformance battery, the phone's lines, one rule for the files, the service stopped, the node's tmux with the repository's options, the app one version behind, and the hooks' port in tee (D181) with `Tests/NodeFixture/tee.py` playing the Mac's end and the relay. Exits 3 without docker; attacked by `bite.sh --lampd` and `--tee` |
| `Scripts/check-lampd-routes.sh` | the routes the Mac's `SignalServer` switches on and the mod's hooks call, read from the code, against `lampd routes`: a route without an owner in `lampd` is red (§6.2). Run by `test-lampd.sh`, attacked by `bite.sh --tee` |
| `Scripts/test-lampd-watchdog.sh` | `lampd` under `systemd --user` with the unit as installed: a loop stopped on purpose restarted within `WatchdogSec`, a stop with a phone attached quick. Exits 3 without systemd; attacked by `bite.sh --lampd` |
| `Scripts/test-lampd-handover.sh` | the hooks' port handed from the Mac's tunnel to `lampd.socket` under `systemd --user`, with the units as installed and the static binary, under names and a port of their own; `lampd` restarted after it must still hear the port. Exits 3 without systemd or docker; attacked twice by `bite.sh --lampd` |
| `Scripts/test-contract-node.sh` | the contract check as lampd's timer runs it on a node without binutils, with a Claude Code that writes down every run (E5). Exits 3 without docker; attacked by `bite.sh --lampd` |
| `Scripts/smoke-clicks.sh` | does a click still land where the row promises. `--live` raises windows and asks the window server who came forward; without it, recognition only and nothing moves. Writes `docs/smoke-clicks.md` |
| `Scripts/carry-teams.py` | the five teams of `Tests/teams` written into `TeamCatalog.swift`, after an edit; `TeamSheetsSuite` compares the two |
| `Scripts/check-docs.sh` | the figures, links, event counts and suite registrations the docs state, the WORKLOG's status table against the repository, the credit of the code ported from Paperclip, and no private name in a tracked file (only its salted fingerprints, `Scripts/private-names.sha256`, are tracked) |
| `Scripts/paperclip-register.py` | the register of what was taken from Paperclip, refused or left for later (D280): fills its lines from the `// theirs:` comments and the headers, drops the marks of lanes that arrived, writes `Ported/PAPERCLIP.md`, and is the gate's check |
| `Scripts/upstream-watch/watch.mjs` | follows Paperclip by declaration and by case, on a mirror it only reads (D282): `verify`, `hash`, `case`, `follow`, `report`, `judge`, `triage`, `advance`. Node and one pinned package; `test/` has its planted repositories, and `test/bite.mjs` breaks the tool; `judge/` runs their cases on their code and their inputs on ours, in containers with no network |
| `Scripts/private-names-update.sh` | regenerates `Scripts/private-names.sha256` from the private list of names kept outside the repository: sha256 of a fixed public salt and each word, one per line, so the gate can recognise a name it cannot read back |
| `Scripts/bite.sh` | commits five hundred and eighty-eight violations and demands five hundred and eighty-eight catches; a gate nobody has seen fail has not been distinguished from a broken one |
| `Scripts/measure-compaction.py` | every auto-compaction in the transcripts, and the value our own reading had reached at each — the measurement that settles the context denominator |
