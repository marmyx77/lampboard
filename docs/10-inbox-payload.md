# The Inbox, as the apps read it

What `lampd` sends and takes for the Inbox: the contract the Mac's Hub and the iPhone
build on. Everything here is added to what 2.6 sends: an older app ignores what it does
not know, an older `lampd` leaves it out, and a reader treats an absent field as «not
said», never as «no». Every word that names a state travels as a string, so that one a
reader does not know is skipped and does not refuse the row.

**Status.** The sections marked *(D196)* are in the code. The others are the model being
built on it: a field is there only once it is in `ItemFacts` or `RegistroInboxJSON`.

## Where a row stands

`row.section` (`broken`, `needsYou`, `fyi`, `history`) stays, for the apps of today. A
new app reads `row.place` and nothing else:

| field | values | |
|---|---|---|
| `place.kind` | `decide`, `do`, `know` | what it asks of the person |
| `place.view` | `todo`, `waiting`, `done` | which of the three views |
| `place.group` | todo: the kind; waiting: `stuck`, `agent`, `later`; done: `answered`, `closed`, `told` | its section in the view |

`payload.more` holds the rows no section of 2.6 holds (put off, for one): a new app shows
`rows` and `more` together. `payload.counts` has `decide`, `do`, `know`, `minutes`,
`stuck`, `agent`, `later`; the badge is `decide + do + know`. `payload.can` lists what this
`lampd` takes: `say`, `files`, `trip`, `done`. A button whose word is not there is not drawn.

| item kind | asks | when |
|---|---|---|
| `question` | `decide`; `do` | with steps or slots and no options, `do` |
| `only_you` | `do`; `decide` | with options, `decide` |
| `role_proposal` | `decide` | |
| `quota_exhausted` | `know`; `do` | `do` when it asks a hand |
| `problem` | `know`; `do` | `do` when it asks a hand (a gesture, a step, steps, a reason, a link) |
| `blocked` | `do`; `decide` | only a step only the person can take reaches them; with options, `decide` |
| `decided`, `delivered`, `ready_to_try` | `know` | in done, group `told`, with their own verbs; not in the badge, as today |

A `know` item somebody is on (its conversation runs, or it was given to an agent that has
it) is in waiting, group `agent`. An answered, given or undone item is in waiting until its
agent settles it, and in done at the latest a day after it was delivered, or two hours
after it was picked up: an agent that acts and says nothing must not fill the view.

## Where the words go *(D196)*

`facts.route`: `state` is `live`, `rest`, `wake` or `none`; `name` is who; `session` and
`folder` open it; `why` says why there is nobody. The sentence under the field is
`ItemRoute.sentence`, before anything is sent. It is what the courier uses.

## The trip of the person's words

`facts.trip`: `stage`, `at` (a date for each stage reached), `to`, `why`, `message`.

| stage | what proves it |
|---|---|
| `held` | nothing: six seconds where the press happened, in the app. `lampd` never hears of it; an app that dies in them has sent nothing |
| `kept` | nothing: no machine answers, or the route is `none`. The app keeps the words |
| `sent` | the event is in the Registro |
| `delivered` | the conversation's box took the message whole, or the agent read it with `lampd item` |
| `picked` | the transcript holds our message (`origin.kind` `peer`, `from` `lampboard-registro`, naming the item) **and** an assistant record after it |
| `done` | the agent resolved it, its check passed, or the person closed it |
| `stuck` | `facts.delivery` is `stuck` *(D196)*: `why` is the reason |

`delivered` says the box took it, not that the agent read it: the box answers nothing.
Where the transcript cannot be read (another agent's, another configuration folder) the
trip stays at `delivered` and goes to `done`; `picked` is not drawn. An app never draws a
stage whose date is not in `at`.

## What an item carries

| field of `facts` | |
|---|---|
| `steps` | in order: `text`, `note`, `command`, `link` (`url`, `title`), `who` (`person`, `agent`); `done` says who ticked it |
| `slots` | the names of the pictures asked for, in order |
| `estimate` | minutes |
| `notBetween` | `from`, `to` as `HH:mm`, and the `zone` they are in |
| `prior` | a decision already taken: `item`, `text`, `at` |
| `signals` | one cause, several identities: `identity`, `title`, `count`, `last` |
| `suggested` | the agent offered first for «Nobody is on it», an id of `facts.give` |
| `closesWhen` | «It closes when: …» |
| `ifNothing`, `why`, `link`, `check`, `options` | as in 2.6; an option may have a `detail` |
| `result` | what came of it, in its agent's words |
| `format` | what the item lacks of its kind's format, in warn mode |
| `thread` | the messages, oldest first: `id`, `by` (`you`, `agent`, `rule`), `name`, `text`, `at`, `device`, `files`, `stage`, `why` |

The thread carries the last twenty messages of an open or waiting item and the last four
of a done one, each cut at 4000 characters.

## What the person does

`RegistroAction` gains the verbs below; those of 2.6 are the same. Over the Mac's link it
is `MacToNode.item`; over `v1` the op `item`, action key; over ssh `lampd item <verb>`.

| verb | carries | |
|---|---|---|
| `say` | `text`, `files` | a message in the item's conversation; on a done item it opens it again |
| `answer` | `option` or `text`, `files` | as today, with pictures |
| `tick` | `step`, `on` | one step, by its place |
| `wake` | | put off no longer |
| `reopen` | | a done item back to To do; `undo` stays the decision's |
| `change` | | the answer taken back: open again, and the agent is told when it had it |
| `retry` | `to` | what is stuck, sent again, to the route or to one of `facts.give` |
| `join` | `to` | the same as another item: one stays, the other is its signal |

A refusal comes back as today: `NodeToMac.refused`, `v1` `bad_request`.

## Pictures

PNG, JPEG, GIF, WebP and HEIC, told by their first bytes and not by their name; at most
4 MB each and four to a message. They are kept in `registro-files/<item>/` in the state
folder, folder `0700` and file `0600`, and are named by what they hold. An agent gets the
path. They are kept while the item is open and for ninety days after it is done; the words
are kept for good.

Up: `MacToNode.upload` (`id`, `item`, `index`, `last`, `data` in base64, at most 512 KB a
piece), or `lampd item attach --item <id>` with the bytes on its standard input, which
prints the file's id. Down: `MacToNode.fetch` answered by `NodeToMac.piece`, or
`lampd item file --item <id> --file <id>` on standard output. The file's id then goes in
`files`. An action that names a file that is not there is refused.

## Done

Kept for good. `rows` carries the last week as today; the rest is asked a page at a time:
`query` (words, in any order, in what was asked, said or done), `by` (`all`, `you`,
`others`), `project`, `before` (a cursor), `limit` (at most 100). Over the Mac's link
`MacToNode.done` and `NodeToMac.done`; over `v1` the op `inbox.done`; `lampd item done` for a
terminal. The answer has `rows`, `next` (the cursor, when there is more) and `total`.

## The language

«Language agents write to you in» is a preference with its date, like the others
(`RowPreferences.language`: `system`, or a BCP-47 tag), merged the same way. `system` means
nothing on a node, so the Mac also says what it resolves to (`MacNodeSettings.language`).
An agent is told in what `lampd item new` prints, and in a refusal («Write in Italian»);
and every message of the person's that the courier carries ends with «Reply in the language
of their message». `lampd` refuses nothing for its language.
