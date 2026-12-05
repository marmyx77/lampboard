# The Inbox, as the apps read it

What `lampd` sends and takes for the Inbox: the contract the Mac's Hub and the iPhone
build on. Everything here is added to what 2.6 sends: an older app ignores what it does
not know, an older `lampd` leaves it out, and a reader treats an absent field as «not
said», never as «no». Every word that names a state travels as a string, so that one a
reader does not know is skipped and does not refuse the row.

**Status.** In the code since D196 and D197, Core and `lampd`; the Mac's page since D201, the
iPhone's since D203.

## Where a row stands

`row.section` (`broken`, `needsYou`, `fyi`, `history`) stays, for the apps of today. A
new app reads `row.place` and nothing else:

| field | values | |
|---|---|---|
| `place.kind` | `decide`, `do`, `know` | what it asks of the person |
| `place.view` | `todo`, `waiting`, `done` | which of the three views |
| `place.group` | todo: the kind; waiting: `stuck`, `agent`, `check`, `later`; done: `answered`, `closed`, `told` | its section in the view |
| `place.folded` | `true` | «no word back»: the apps fold it at the foot of its group |

A fourth view, `expired` (group `expired`), is no place of the three and is drawn by no app
until its mock is approved: an item **closed with its task** (`closeReason` `task_closed`), or **whose thing changed** before
it was answered (`stale_target`), or that **nobody chose in its time** (`lapsed`). It is
not Done: nothing was decided. It opens again (`reopen`); its page is `inbox.done` with `view`
`expired`; an app of 2.6 finds it in its History.

`payload.more` holds the rows no section of 2.6 holds (put off, for one): a new app shows
`rows` and `more` together; waiting rows older than
the history carried are at most eighty there, the folded last, and the rest are asked by the
page (`done` with `view` `waiting`). Conversations are cut to fit a line of the Mac's link. `payload.counts` has `decide`, `do`, `know`, `minutes`,
`stuck`, `agent`, `check`, `later`; the badge is `decide + do + know`. `payload.can` lists what this
`lampd` takes: `say`, `files`, `trip`, `done`, `spoke`, `language`, `version`, `request`, `step`. A button whose word is not there is not drawn.

| item kind | asks | when |
|---|---|---|
| `question` | `decide`; `do` | with steps or slots and no options, `do` |
| `only_you` | `do`; `decide` | with options, `decide` |
| `role_proposal` | `decide` | |
| `quota_exhausted` | `know`; `do` | `do` when it asks a hand |
| `problem` | `know`; `do` | `do` when it asks a hand (a gesture, a step, steps, a reason, a link) |
| `blocked` | `do`; `decide` | only a step only the person can take reaches them; with options, `decide` |
| `decided`, `ready_to_try`, `delivered` verified or accepted | `know` | in done, group `told`, with the verbs of 2.6 (Undo, the link, Clear); not in the badge, as today |
| `delivered` not verified | `know` | in waiting, group `check`, with Accept unverified; not in the badge |

A `know` item somebody is on (its conversation runs, or it was given to an agent that has
it) is in waiting, group `agent`. An answered, given or undone item stays in waiting until
something closes it, and time is not something: an absence is never a green. It is done when
its agent resolves it, when its check passes, or when the person closes it (verb `close`),
which is drawn as *on your word*. See «No word back».

## Where the words go *(D196)*

`facts.route`: `state` is `live`, `rest`, `wake` or `none`; `name` is who; `session` and
`folder` open it; `why` says why there is nobody. The sentence under the field is
`ItemRoute.sentence`, before anything is sent. It is what the courier uses.

## The trip of the person's words

`facts.trip`: `stage`, `at` (a date for each stage reached), `to`, `why`, `message`.

| stage | what proves it |
|---|---|
| `held` | nothing: six seconds where the press happened, in the app. `lampd` never hears of it; an app that dies in them has sent nothing, and **must** have kept the words as a draft of that item, written when the press happened and removed when they go |
| `kept` | nothing: no machine answers, or the route is `none`. The app keeps the words |
| `sent` | the event is in the Registro |
| `delivered` | the conversation's box took the message whole, or the agent read it with `lampd item` |
| `picked` | the transcript holds our message (`origin.kind` `peer`, `from` `lampboard-registro`, naming the item) **and** an assistant record after it |
| `done` | the agent resolved it, its check passed, or the person closed it on their word |
| `stuck` | `facts.delivery` is `stuck` *(D196)*: `why` is the reason |

`delivered` says the box took it, not that the agent read it: the box answers nothing.
Where the transcript cannot be read (another agent's, another configuration folder) the
trip stays at `delivered`; `picked` is not drawn. An app never draws a stage whose date is
not in `at`.

The trip belongs to the **last** words of the person on the item, whatever they were: an
answer, a message, a gift, an undo. A message to a conversation at rest makes the trip an
answer makes: `sent`, `stuck` after an hour, `delivered` when it starts. Every message of the
person's in `thread` carries its own `stage`, so that an older one that arrived is not drawn
by the fate of a newer one.

### No word back

When the turn that picked the words up ends, its closing words go into the thread as the
agent's message with `read: true` (read from its conversation: plain text, cut). They close
nothing. The courier's message ends with the two commands to use, `lampd item say` to reply
and `lampd item resolve` when it is settled. Two hours after `picked` with neither, the agent
gets one nudge, once, and only while its conversation runs (`at.nudged`). An agent's `resolve` is
taken only where the last words are the person's (D198). A day after the
nudge, or a day after the two hours when there was nobody to nudge (counted from `delivered`
where `picked` cannot be seen), `trip.state` is
`noWord` with its date in `at.noWord`: the row stays in waiting, group `agent`, with
`place.folded`, out of the badge, with `retry` («Ask again»), `say` and `close`. A word read
from its conversation is not `lampd item say`: it does not stop the clock.

## What an item carries

| field of `facts` | |
|---|---|
| `steps` | in order: `text`, `note`, `command`, `link` (`url`, `title`), `who` (`person`, `agent`); `done` says who ticked it |
| `slots` | the names of the pictures asked for, in order |
| `estimate` | minutes |
| `notBetween` | `from`, `to` as `HH:mm`, the `zone` they are in (none: the person's), and a short `label`. The snooze it offers is `ItemPage.snoozes(now:window:calendar:)`, its small words the label |
| `related` | items of the same visit, by id, at most three, none of them done; each names the other |
| `links` | the addresses after `link`, at most two: a pull request (`ItemLink.isPullRequest`) is drawn as a button, another address as one |
| `visit` | what the visit is, by the other's id, in the words after «Same visit»: «to Vercel» |
| `prior` | a decision already taken: `item`, `text`, `at` |
| `signals` | one cause, several identities: `identity`, `title`, `count`, `last`. An item joined to another is here and in no view of its own, and *Done* finds it by its title |
| `suggested` | the agent offered first for «Nobody is on it», an id of `facts.give` |
| `closesWhen` | «It closes when: …» |
| `ifNothing`, `why`, `link`, `check`, `options` | as in 2.6; an option may have a `detail` |
| `version`, `askedAt` | the version of what it asks, and when that was asked (D200) |
| `fromYou` | the item of the person's own yes this work comes from (J4): the first task they gave, or work it is part of. Said done or with what it made, its row is in To do (`know`, section `needsYou`) for them to look at, never «Decided for you»; looked at, it is done. Absent, it comes from no word of theirs |
| `result` | what came of it: `--result`, else the closing words of its agent's turn |
| `settled` | what made it done: `by` is `check`, `agent` (only its word: draw «says `name`»), `person` or `rule`; `name`, `at`. Never drawn alike |
| `format` | what the item lacks of its kind's format, in warn mode |
| `filed` | its source's own words, when they are not the title or the sentence; cut at 400 characters |
| `thread` | the messages, oldest first: `id`, `by` (`you`, `agent`, `rule`), `name`, `text`, `at`, `device`, `files`, `stage`, `why`, `read`, `what` (`answer`, `asked`, `stale`, `spoke`, `takeback`, `files`, `give`), `version` |

The thread carries the last twenty messages of an open or waiting item and the last four
of a done one, each cut at 4000 characters.

## What the person does

`RegistroAction` gains the verbs below; those of 2.6 are the same. Over the Mac's link it
is `MacToNode.item`; over `v1` the op `item`, action key; over ssh `lampd item <verb>`.

| verb | carries | |
|---|---|---|
| `say` | `text`, `files` | a message in the item's conversation; on a done item it opens it again |
| `answer` | `option` or `text`, `files`, `version` | as today, with pictures; `version` is `facts.version` as the row read it, always |
| `tick` | `step`, `on` | one step, by its place |
| `wake` | | put off no longer |
| `reopen` | | a done item back to To do; `undo` stays the decision's |
| `change` | | the answer taken back: open again, and the agent is told when it had it |
| `retry` | `to` | what is stuck, sent again, to the route or to one of `facts.give`; with no word back, the question asked again |
| `close` | | done on the person's word; `reopen` takes it back (`lampd item settle`) |
| `spoke` | | they wrote in the conversation opened from the item (D199) |
| `give` | `to`, `text` | as today; the words are in `thread` with `what: "give"` and the gift's own `stage`, and the agent reads them |
| `join` | `to` | the same as another item: one stays, the other is its signal |

**The question may change under the person's hands.** An item asked anew (D200) has a higher
`facts.version`, its new question and options, and in `thread` what it asked before: a message
by `agent` with `what: "asked"`, its `version`, its `at`, its lines in `text`. From version 2 an
option's id in the row carries it (`a@2`): send it back as it is, show the label. An answer to
an earlier version is refused with `the question changed after you read it: your words are
kept here, not sent`, and is in `thread` by `you` with `what: "stale"` and its `version`, with no
`stage`: draw it as kept, with a way to send the words again. An answered item written again
with other options, steps or slots is asked anew the same way, back in To do, its earlier
answer in `thread` with the stage it had; with other words only, it stays answered. **Two duties of the app.** An
answer in its six seconds whose row arrives with a higher version (`RegistroInboxJSON.changed`)
does not leave: the app stops it, says that the question changed, and puts the words back in
the field. And a refused answer's words go back to the field too, never away.

**`spoke` is the app's word, and the app's duty.** It is sent when the person sends a line in
the app's own terminal, with the conversation opened from that item and still on it, and only
for keys the app itself passed on, to a terminal that is attached to it: never for text pasted or typed by automation, never for a
line sent from another terminal, another window or another app, and never because a
transcript grew. An app that cannot tell does not send it. In `thread` it is a message by
`you` with `what: "spoke"`, the words *you wrote in the conversation*, no `stage`, and it is
not in `trip`. A second line after it is not a second message.

**An act at its deadline.** The person's words on an item (`say`, `spoke`), and an item opened
again however it was, hold its frozen act as an answer does: `facts.act.runs` is false from then
on, until it closes or is written as a new item.

A refusal comes back as today: `NodeToMac.refused`, `v1` `bad_request`.

## One obligation, one card *(D363)*

Rows that are one obligation carry `facts.obligation`, an addition: an app that does not know it
draws each row as ever. The rows stay where they are, all of them; an app folds.

| field of `facts.obligation` | |
|---|---|
| `lead` | the id of the row that leads it; on the lead, its own id |
| `evidence` | on the lead only, what comes with it in order, each `id`, `label` («Blocked by this run»…), `title`, `detail`; empty elsewhere |

## Work in review, and what it made *(A-A18, A-W02, A-W13)*

A row whose item is a piece of work, or made something, carries `facts.review`, an addition:
absent, its machine did not say; an app that does not know it draws the row as ever.

| field of `facts.review` | |
|---|---|
| `work` | the work's state: `backlog`, `todo`, `in_progress`, `in_review`, `blocked`, `done`, `cancelled`; absent when the item is no piece of work |
| `role` | the role it is given to |
| `stalled` | `true`: in review, and nothing looks after it but the person; `false`: something does (`path`); absent, the machine did not say |
| `path` | what looks after it: `request`, `run`, `wake`, `monitor`, `recovery` |
| `pathItem` | the request it waits on, when `path` is `request` |
| `products` | what it made, oldest first: `id`, `title`, `type` (`preview_url`, `runtime_service`, `pull_request`, `branch`, `commit`, `artifact`, `document`), `status` (`draft`, `active`, `ready_for_review`, `approved`, `changes_requested`, `merged`, `closed`, `failed`, `archived`), `reviewState` read from it (`none`, `needs_review`, `approved`, `changes_requested`), `url` (a web address, else absent), the card's `kind` and `label` (`ProductArt`), `file`, `updatedAt`, `by` (the role whose run made it, when a run did), `starredAt` (when the person starred that card alone, m3; absent, not) |
| `starredAt` | when the person starred what it made on «Made», an addition (A-W11); absent, not starred |
| `fromYou` | the person's yes this work comes from, traced by its machine through the work it is part of (J4); `facts.fromYou` takes it when the item does not say it |

While its work is `in_review` and not looked after elsewhere (`stalled` is not `false`), or, with
no work, something it made is `ready_for_review`, an open row not put off is in To do, group
`decide`, and `facts.verbs` has the verdict's three verbs. A review something else looks after is
answered there (the request in `pathItem`), and a verdict on its row is refused `invalid`:

| verb | carries | |
|---|---|---|
| `approve` | | the work `done`, what it made that waits for a look `approved`, the item closed |
| `request_changes` | `text`, the note: required | the work back to `todo`, what it made `changes_requested`, the note in `thread` as the person's, its role woken with where the note is and never its words |
| `send_back` | | the work back to `todo`, its role woken |

They are the person's alone: refused to an agent, `invalid`. One write of the store; a second
verdict on the same review is refused `invalid` («not in review»). From a terminal, `lampd work
verdict`; from the phone's key, `lampd item approve|request-changes|send-back --device`. The
Mac's «Made» lists what the rows it carries made, by item, drafts and archived ones left out,
thirty items a page with «More» after them, by project, by agent (`by`), or only what is starred.

The verb `star` (`on` false: unstarred) stars an item's group on «Made»: the person's alone,
refused to an agent `invalid`; a row of the store's `madeStars` (step 68), said back in
`starredAt`; a second star keeps the first time. With `option`, a product's id of that item, it
stars that card alone (m3): a row of `productStars` (step 69), said back in the product's own
`starredAt`; a product of another item is refused `not_found`. The starred view shows a group
starred whole with every card, one starred card by card with those cards. From a terminal and the
phone, `lampd item product star --item <id> [--product <id>] [--off]`.

A card of a product an agent delivered asks its machine for the bytes of its preview, by the
product's id and never by a path or an address: `MacToNode.fetch` with `product` (and `item`,
`offset`, `file` empty), answered by `NodeToMac.piece` with `product`, `offset`, `data`, `last`,
or `why`; the same over `v1` as `item.fetch`. Only a table (`.csv`, at most 1 MB: its first 200
rows and 50 columns) or a picture its bytes say is PNG, JPEG, GIF, WebP or HEIC, of the item
named, of bytes this machine kept when they were delivered.

## A request: a form beside the row *(D237)*

An item that asks with a form has `facts.request`; `payload.can` says `request`. Without
either an app draws the item as ever: its words, and its plain choices when it has any. A
press there answers the form; words there close the item and are no yes and no no.

| field of `facts.request` | |
|---|---|
| `v` | 1: the shape of this value. A reader that does not know the number draws no form |
| `kind` | `ask_user_questions`, `request_confirmation`, `request_checkbox_confirmation`, `request_item_verdicts`, `suggest_tasks`, `decision` |
| `state` | `pending`, `accepted`, `rejected`, `answered`, `cancelled`, `expired`, `failed` |
| `title`, `summary` | as the agent wrote them |
| `payload` | the kind's own (docs/09), or absent when it would not fit |
| `result` | what was answered; of a `decision`, also `execution` and `effects`, with what came of each; while `pending`, the verdicts so far, or `outcome` `dismissed` |
| `bound` | what it is about, at the version it was asked of: a list of `place` (`target`, `items.<id>`) and `target` (docs/09) |
| `bundle` | the visit it is part of: `id`, `title`, `summary` |
| `changed` | of a `decision`, the items that moved since it was proposed: what is strict about them is not done. In `bound`, `changed` is the same of one thing, with `now`, the version it is at now (absent when it is gone), and `nowStamp`, its size and time then |
| `preparing` | `true`: the run that asks is still at work. A yes is refused until it ends; a no is taken |
| `cut` | `true`: a text was shortened, or the payload is absent: ask for it whole |

One row's form is at most 24 KB there, and all of a list's at most 100 KB, the first rows'
first. An item with no plain choices ends its `detail` with the terminal's commands (D279): an app that
draws the form draws `payload` and not the `detail`. Whole: the `v1` op `item.request` (`item`, `offset`; either key) answered by `piece`, or
`MacToNode.request` answered by `NodeToMac.piece`, in pieces as a picture comes; the bytes are
the JSON of the same value. `lampd item show` says it too.

| verb | carries | |
|---|---|---|
| `respond` | `response` | the answer in the form's shape, at most 512 KB: `answers`, or `decision` (`accept`, `reject`, and of a confirmation or a list `revise`, sent back with its `reason`) with `selectedOptionIds`, `selectedClientKeys` or `reason`, or `verdicts`; of a `decision`, `optionId` and `inputs` |
| `skip` | `text`, `cancel` | no answer: told to the agent; `cancel` is for questions only |
| `dismiss` | `text` | out of To do, still answerable; its agent told once |

They are in `facts.verbs` while the form can be answered. Refused, the words say every reason
and the code is `invalid`, `already_answered` (with `by`, `at` and the answer there) or
`closed`; the same answer again is taken as said. `pending` verdicts are answered in as many
sittings as the person likes. The written rules of a form are checked here; an app may check
what it can first (`QuestionPattern`).

## Put away, taken back, by when *(D350–D354)*

`payload.can` says `archive`; a button of these is drawn only then, and only where the item's
`facts.verbs` has it.

| verb | carries | |
|---|---|---|
| `archive` | | out of every list until it changes; it stays open |
| `restore` | | back from there |
| `keep` | | never put away by itself |
| `unread` | | its dot again, on every device |
| `decide_by` | `to`: `today`, `this_week`, `whenever`, `yyyy-MM-dd` | by when |
| `withdraw` | `text` | closed for everyone (`closeReason` `withdrawn`), its agent told |
| `give` | `holder`, what `facts.holder` said, empty when nobody | refused `already_given` when another has it |

| field of `facts` | |
|---|---|
| `source` | where it comes from: `req`, `appr`, `dec`, `rev`, `run`, `blk`, `rcv`, `bud`, `err`, `lim`, `mch` |
| `changedAt`, `cameBackAt` | the last thing that mattered; when it came back from being away |
| `archivedAt`, `archivedBy` | of one put away; `lampd` is the rule of time |
| `archivesAt`, `kept` | when it is put away by itself; never |
| `stale` | nothing new in it: `task_closed`, `expiring`, `aged`, `unowned`. Not in `counts`, still in To do |
| `seenAt`, `unread` | first seen, on any device; marked not read |
| `decideBy`, `agentSaid` | by when: `by`, `at`, `who` (`agent:` and a name for an agent's); what an agent said before the person |
| `noWithdraw` | why it is not withdrawn, and what to do instead |
| `waiting` | of a `blocked` view: what it waits for |
| `holder` | who has it, by id |
| `holds` | the tasks deferred on it, while it is open: «holds 4 tasks», the heaviest first; of lampd's card of what holds blocked work, the work it holds |
| `blocks` | of lampd's card of what holds blocked work, the item of that work: an app draws the card on that item's row when it has one |

No Inbox carries `place.view` `archived` (put away) or `blocked` (somebody's stopped work, with
somebody): both are pages of `inbox.done`, as `expired`. Its query has `outcome` (`answered`,
`approved`, `declined`, `withdrawn`, `expired`, `without`, `done`), `agent`, `source` and `since`.
`view` `runs` (`payload.can` `runs`) is Done › Runs: the runs that went wrong, a row each, with
why it stopped and what came of it in `facts.result`, a hundred a page at most (A-A30).
A row nothing new is in, and one of source `lim` that asks nothing, are in no `counts`.
In `thread`, `what` is also `withdraw` (the person's, with why) and `askedback`.

**A card's step *(D346)*.** A card `lampd` wrote itself, whose `step` is `lampd task retry --id
<task>` or `lampd task resume --id <task>` and which carries `lampd`'s seal (`stepProof`), has
`step` in `facts.verbs`, and `payload.can` says `step`. The seal is made with the key decisions are
signed with, over the card's id, step, project, role, identity, author and road; no road an agent
writes on sets it, and a card changed after it no longer holds it. The verb `step` carries only
`item`: `lampd` reads the step back into one of the three and runs it as the person, with the same
functions as the command line, never as a line of shell (`CardStep`), and only for a task of the
card's own project and role. `lampd role test` is never pressed from a card: it spends the role's
hello, and no cap counts a hello yet. Refused, the code is `invalid` with the run's words or why
(no seal, another project's task), `closed`, or `not_found`. An app draws the button with the
step's own words; without the verb it shows the step to copy, as before.

**«Drop it» *(D346)*.** Beside a sealed step that names a task (`task retry`, `task resume`),
`facts.verbs` has `drop` and `payload.can` says `drop`. The verb carries only `item`: as the
person (refused to an agent), in one write of the store, `lampd` marks the card's task `dropped`
with «Dropped by the person, from <device>» and when, unless a run of it is on its way; no run
starts, the card is cleared by `you`, and `task retry`, `task resume` and every rule refuse the
task after it («<task> was dropped by the person»). Refused, the code is `invalid` (no seal,
another project's task, no task, a run on its way), `closed` or `not_found`. An app draws it as the
card's second choice, «Drop it», key 2, the step then lampd's proposal; without the verb, the step alone.

## Pictures and documents

PNG, JPEG, GIF, WebP and HEIC pictures, and the documents a role attaches for review — PDF
(`application/pdf`), ZIP and the Office files that are ZIPs (`application/zip`), UTF-8 text with
no control character but tab, line feeds and form feed (`text/plain`) — told by their first bytes
and not by their name, which is kept only as the name shown; anything else is refused. At most
4 MB each and four to a message. A document is drawn as its name, never opened by the app. They are kept in `registro-files/<item>/` in the state
folder, folder `0700` and file `0600`, and are named by what they hold. An agent gets the
path. An upload that would leave the state folder's disk under 5 GB free is refused,
saying so; so is one whose free space cannot be read. They are kept while the item is open
and for ninety days after it is done; the words are kept for good.

Up: `MacToNode.upload` (`id` a UUID, `item`, `name`, `index`, `last`, `data` in base64, at most
512 KB a piece) answered by `NodeToMac.piece` with `file` or `why`; the same over `v1` as
`item.upload` (action key), its piece under the key `upload`; or `lampd item attach --item <id>` with the bytes on its standard input, which
prints the file's id. Down: `MacToNode.fetch` (`item`, `file`, `offset`) answered by
`NodeToMac.piece`, `v1` `item.fetch` (either key) answered by `piece`, or
`lampd item file --item <id> --file <id>` on standard output. The file's id then goes in
`files`. An action that names a file that is not there is refused.

## Done

Kept for good. `rows` carries the last week as today; the rest is asked a page at a time:
`query` (words, in any order, in what was asked, said or done), `by` (`all`, `you`,
`others`), `project`, `before` (a cursor), `limit` (at most 100), `view`
(`done`, `waiting`, or `expired`). Over the Mac's link
`MacToNode.done` and `NodeToMac.done`; over `v1` the op `inbox.done`; `lampd item done` for a
terminal. A page that does not fit a line of the link comes shorter, with its `next`. The answer has `rows`, `next` (the cursor, when there is more) and `total`.

## The notification

An alert about an item names it (`PushContent.item`, inside the sealed envelope, D203): its tap
opens the item, `lampboard://inbox/<source>/<item>`. Absent, it opens the Inbox. An agent's reply
to the person's words is an alert of its own, once for each reply, in place of the item's.

## The language

«Language agents write to you in» is a preference with its date, like the others
(`RowPreferences.language`: `system`, or a BCP-47 tag), merged the same way. `system` means
nothing on a node, so the Mac also says what it resolves to (`MacNodeSettings.language`).
The phone sets it with the `cmd` of the other preferences: action `language`, the value in
`name`, either key; an older source refuses it. `payload.language` is what was chosen here (absent:
nothing), and on a merged page only what the machines agree on. `system` with no Mac known, and no preference at all, ask for no language: never English by default.
An agent is told in what `lampd item new` prints, and in a refusal («Write new items in Italian; reply to the person in the language of their message», 100);
and every message of the person's that the courier carries ends with «Reply in the language
of their message». `lampd` refuses nothing for its language.
