import Foundation

extension AgentManual {

    /// `docs/09-registro-for-agents.md`.
    /// Written by `Scripts/embed-skill.py` from the repository's copy: edit that one.
    public static let text = #"""
# The Registro, for the agents

What an agent writes so that the person sees it, and reads back what they
answered (D191). A project's directives point here; the words below are the
ones `lampd` reads. `lampd skill` prints this manual as the installed `lampd` has
it, and `lampd skill --reference commands` every command with its options.

## The contract

1. Do the work in this run. A plan is the answer only when a plan was asked for.
2. Ask only what stops the next useful action; go on with what does not depend on it.
3. Before asking, read what was decided: `lampd item prior --project <folder> <words>`.
4. A question waiting for the person is a real place to stop: say what you wait for and
   from whom. «I will wait» without an item is not one.
5. Files, commits and messages are evidence of work; they keep nothing alive. Nothing
   wakes you because you wrote «remaining work».
6. Do not poll a person, another agent or a process: the answer comes to you.
7. A blocker is an item, with who can remove it and what they do. Not a sentence.
8. Nothing is watched unless a check with a cadence is written (see *Watching*).
9. Verify every write by its exit code and what it prints. Never infer it.
10. A refusal is an answer: never retry one, never look for a way around it.
11. Respect STOP, a budget, a cap and the guard. Held is not failed.
12. End with what is done, what is not, and who has the next step.

## Which item

| what you have | `--kind` | not for |
|---|---|---|
| a choice that is the person's, with your proposal | `question` | what the project's directives let you decide |
| a step only the person can take | `only_you` | a step you could take, or a decision |
| something broken, with a check that says when it is not | `problem` | an error you have just fixed, or one with no check |
| a decision you took under the directives | `decided` | anything you did not decide |
| work finished | `delivered` | progress |
| something to open and try | `ready_to_try` | what is not running yet |
| a role the team lacks | `role_proposal` | more work for a role it has |
| a role that cannot go on, in a team with a director | `blocked` | a project with no director |

No item at all for progress, a narration of what you are doing, a thank you, a question
whose answer changes nothing you would do next, or one whose answer is in the folder.

- Questions that do not depend on one another are asked together, not one a turn: in one
  form (`ask_user_questions`, below), not an item each. A question that depends on an
  earlier answer waits for it. When the person asks for one question at a time, ask only
  the next unanswered one and wait for its real answer.
- A question is optional when the person moves on: answer what they say now and leave the
  question where it is. Do not ask it again, insist, or say it in other words. When it no
  longer matters, take it back with `lampd item withdraw`.
- Only the person answers an item. No agent answers one for them, not the one that asked,
  not the director, not a check on somebody else's behalf; `lampd guard` refuses it. An
  agent settles an item (`lampd item resolve`) only when the person's word is the last on it,
  or when it is the run that has it as its work: that run says it is done with
  `lampd item resolve --item <id> --by <role> --result "<what came of it>"`, and the work is
  done. Another role's run, and a run about other work, are refused. Work that comes from
  what the person said yes to (the first task they gave, or work part of it) is done when
  they have looked at what it made, not on your word: put what it made on it
  (`lampd item deliver`), then `lampd work review --item <id>`, or ask them on a card;
  `item resolve` and `item close` as done are refused on it. A question or a step
  only the person takes stays theirs even as work, unless they handed it over: their answer
  settles it.
  The one exception is a request that says agents may answer it (*Another agent's request*).

## A request: the answer in a shape

`lampd item new --request -` takes a request as JSON on standard input, with `--project` as
ever. Its title, its words and its plain choices become the item's; the person's answer comes
back in the same shape. Beside it only whose it is and where it belongs are taken (`--project`,
`--id`, `--role`, `--session`, `--identity`, `--cause`, `--with`, `--prior`): no title, detail,
option, link, why, step, deadline or author of yours, or the card would show your words as its own.
A project's files are its registered folder's (`lampd projects attach`), and a run's its task's.

| `kind` | when | not for |
|---|---|---|
| `ask_user_questions` | a few questions in one form: one choice, many, or a text | a long list, a yes or no |
| `request_confirmation` | one yes or no | choices, or work to pick from |
| `request_checkbox_confirmation` | any of a known list, then yes or no | a verdict for each |
| `request_item_verdicts` | a verdict for each thing of a list, in one sitting or more | a choice made once |
| `suggest_tasks` | work you propose, as a tree | a plan to approve |
| `decision` | a choice whose options `lampd` carries out | a question: an answer you act on |

```sh
lampd item new --project shop --request - <<'JSON'
{"kind":"ask_user_questions","title":"Before the launch","idempotencyKey":"launch:form:1",
 "payload":{"version":1,"questionSet":{"schema":"lampboard.question_set.v1","questions":[
  {"id":"price","prompt":"What price?","required":true,"answerMode":"text",
   "textValidation":{"inputType":"integer","minimum":1,"maximum":99}},
  {"id":"scope","prompt":"Which scope?","required":true,"answerMode":"single_select",
   "options":[{"id":"all","label":"All of it","recommended":true},{"id":"home","label":"Home page only"}],
   "customAnswer":{"enabled":true}}]}}}
JSON
```

```json
{"kind":"request_confirmation","payload":{"version":1,"prompt":"Publish the changelog?",
 "acceptLabel":"Publish","rejectLabel":"Not yet","rejectRequiresReason":true,
 "detailsMarkdown":"What will be public.","href":"https://example.com/changelog","hrefLabel":"the changelog"}}
{"kind":"request_checkbox_confirmation","payload":{"version":1,"prompt":"Which folders may go?",
 "options":[{"id":"w1","label":"old-one","description":"Merged in May"},{"id":"w2","label":"old-two"}],
 "defaultSelectedOptionIds":["w1"],"minSelected":0,"maxSelected":2}}
{"kind":"request_item_verdicts","payload":{"version":1,"prompt":"Judge the images.",
 "items":[{"id":"a","label":"Cover","href":"https://example.com/a.png"}],
 "verdicts":["approve","reject","defer"],"requireReasonOn":["reject"]}}
{"kind":"suggest_tasks","payload":{"version":1,"tasks":[{"clientKey":"copy","title":"Write the copy"},
 {"clientKey":"check","parentClientKey":"copy","title":"Check it"}]}}
{"kind":"decision","payload":{"version":1,"title":"Give the price page to QA?","body":"It is written.",
 "options":[{"id":"go","label":"Give it","style":"primary","effects":[
  {"type":"give","item":"price-page","staleness":"strict","role":"qa"}]},{"id":"no","label":"Not now","effects":[]}]}}
```

- Refused whole when it is malformed, with every problem and its place. A field that is not
  one is a problem: it would have been dropped.
- `idempotencyKey`: the same request again is the first one's item, answered or not; the same
  key with another request is refused, and says which. Make it from what it is about.
- A newer form, or a newer confirmation, of yours takes the older one's place; on another
  `subject` it does not, and `"parallel": true` keeps both.
- A `decision` does what its options say, when the person chooses one, and you read what came of
  each. An effect has a `type`, the `item` it is on and its `staleness`: `strict`, not done when
  that item moved, or `lenient`. `say_on_item` (`text`), `create_task` (`draft` with `title`, `role`), `set_status`
  (`status`), `give` (`role`), `stop_tree` (`reason`; strict, in an option of style `destructive`),
  `unblock` (`removes`). Up to four `inputs` are written by the person and go in as `{{input.id}}`.
  Only what you may do yourself, now: it is refused otherwise. It stands a week, or until
  `expiresAt`; `"tellsOrigin": true` tells you if nobody chose. Several of one visit:
  `lampd item new --project shop --bundle -` with `title`, `summary` and `decisions`.
- When you ask about a thing, say which: `"target"` in a confirmation, a list or a verdict
  request, or on one of its `items`: `{"type":"file","folder":"/abs","path":"PLAN.md"}`,
  `{"type":"commit","folder":"/abs","ref":"main"}`, `{"type":"artifact","url":"…","version":"7"}`
  or `{"type":"custom","key":"…","revisionId":"…"}`. `lampd` reads a file's and a commit's
  version itself; name the one you read (`sha256`, `sha`) and an older one is refused. If it
  changed, the answer is refused, the request expires (`stale_target`), you are told, and you ask
  anew. `lampd item revision --item <id>` prints a file as it was asked of.
- Their plain yes, choice or no, written on the item, is their words: read them. Only the person
  answers a request, on its card, unless it lets agents (below); no command of yours writes their answer.
- `"supersedeOnUserComment": true` in the payload: a word of theirs on the item ends it
  (`superseded_by_comment`), and you read the word. Without it a word leaves it as it is.
- Taken back: `lampd item withdraw --item <id> --reason "…"`, yours or given to you, until it is
  answered.
- A question asked past a word of theirs you had not read is refused with that word. Read it; ask
  again only if it still matters.
- Sent back for changes (`revision_requested`, with `reason`) it is neither a yes nor a no: make them
  and send the same question again, `lampd item resubmit --item <id> --request -`.
- A yes to a confirmation or a list waits for the run that asked it to end. Ask, then end.
- A verdict stands: a second, different one is refused.
- The answer comes as every answer does, and whole in `lampd item show --item <id>`, under
  `request`. `result.outcome` is what it came to: `accepted`, `rejected` with `reason`,
  `selectedOptionIds`, `answers`, `items` with a verdict each; `skipped` (decide yourself, or
  drop it), `cancelled`, `dismissed` (it may be answered later: go on, and do not ask again),
  `answered_in_words` (neither a yes nor a no: read the words).
- Verdicts come as they are given: act on those, and leave the rest.
- A yes is a yes to that request: it gives you no access, no spending and no publishing that
  you did not have. Only the person answers one, unless it lets agents.

### Another agent's request

Agents of this machine ask one another across projects, as in one company. A request says who
may answer it with `"resolverPolicy"`: `anyone`, `not_creator` (not the role that asked, nor its
run), or `human_only`. Said nothing, it is the person's. `"addressee": "<project>/<role>"` makes it
that role's: only it, or the person, answers; it is `anyone` unless it says otherwise. It is refused
when it is addressed to yourself, to a role this machine does not have, or to one that is paused.

- What is never an agent's, whatever the request says: a `decision`, a review the project requires,
  a bundle. It is the person's. So is anything about money, permissions, the person's own files, or a
  step only they can take: ask the person for those, never another agent.
- The person may cap a project (`lampd answers cap`): a cap narrows what a request asks, never widens
  it. What a request was given when it was asked does not change after.
- `lampd item list --answerable` prints the requests of every project your run may answer, one JSON
  line each; `lampd item show --item <id>` reads one of them.
- `lampd item reply --item <id> --response -` answers it, from a run lampd started: the answer's JSON
  is the same as the person's. Who answers is your run's role, written beside the answer; never your
  words. A refusal says why and ends with its code: `interaction_human_only`,
  `interaction_creator_excluded`, `interaction_addressee_mismatch`, `interaction_governed_action_denied`,
  `interaction_run_attribution_required`, `cross_task_answer_cap_exceeded`.
- A run answers at most 20 requests of other tasks. Its own task's requests do not count. Past the cap
  nothing is written: end the run, and answer in the next one.
- The one that asked reads the answer as it reads the person's, by the role that answered.
- An addressed request whose role is removed is cancelled (`addressee_deleted`); while its role is
  paused, it is the person's.

## After a write

Verify writes — never infer them.

- Exit 0 and an id on standard output: written. Anything else: **not** written, whatever
  was meant. Standard error says why, and what the item lacks.
- Never pipe a write through `head` or `tail`, or behind `|| true`: the exit code is lost.
- Exit 1 and exit 2 are refusals: read the reason and change what you write. The same words
  again are refused again. Only a write that could not reach the disk is tried again, twice
  at most, with the same `--idempotency`, so that two are one.
- Read it back when the next step depends on it: `lampd item show --item <id>`.
- In a run `lampd` started, only your project's items are yours, and what was given to your
  role: say `--project`, and take a refusal as one. What a run may call is this and no more:
  `lampd skill`, and `lampd item` `bug`, `deliver`, `list`, `monitor`, `new`, `note`, `prior`, `probe`, `product`,
  `reply`, `require`, `resolve`, `resubmit`, `revision`, `say`, `show`, `stats`, `tidy`, `withdraw`.
  Besides, `lampd work`, and of a routine your own `lampd routine report`, `offer` and `standing`.
- A key is never in an item, a file, a commit or a message: ask for the step that saves it,
  `--do '{"text":"Save it","command":"gh secret set NAME"}'`.

## Words the person reads

Outcomes, not mechanics: what happened, what it means for them, what happens next. Not the
run, the wake, the key, the id, the tool that refused. When something did not work, say
what is not done yet. Name a task, a file, a person; never an id (`lampd item new` says
when one is there). A time as they read it: «yesterday at 13:40».

## What you made

A thing somebody can look at goes on the item it is of:
`lampd item product add --item <id> --type <type> --title "…"`, with `--url` when it has an
address, or `--file report.md --line 40` for a file in the folder. The types: `preview_url`,
`runtime_service`, `pull_request`, `branch`, `commit`, `artifact`, `document`. The same
`--provider` and `--external` is the same product, brought up to date; `--primary` is the one
to look at first. `lampd item product move --product <id> --to ready_for_review` marks it
ready, and asks nobody: to have it looked at, ask for it too, with a `request_item_verdicts`
request that names it, and hand the work over with `lampd work review --item <id>`. `merged`,
`closed` or `failed` says how it ended. The verdict is the person's, on their app or with
`lampd work verdict`: approved, the work is done; changes asked, or sent back, it comes back to
you as to do, and you are woken to read their note on the item.

Who may give that verdict is the work's review rule: `anyone` (the default), `not_creator` (not
the role that handed it over), or `human_only`. `lampd work review-policy --item <id> --policy …`
sets it: the person sets any, a run only makes it stricter. To have named reviewers look at it,
ask each first with a `request_confirmation` whose `target` is
`{"type":"custom","key":"completion_review"}`, addressed to a role or to nobody (the person),
then hand it over. Each answers their own card: the work is done when the last says yes and none
waits, and comes back to you as to do on any no. A refusal by the rule ends with
`review_policy_denied`. `lampd work review` refuses work nobody would look at
(`invalid_issue_disposition`) and names what would: a review the person must give, a question or
request of your run's, the person's own work, a check set on it, the work itself a question to
the person. A review the person must give counts once each thing it asks has its card waiting
for them: a `request_confirmation` whose payload has `qualityReview` bound to its key.

A `request_confirmation` whose words ask only to merge pull requests («Merge
https://github.com/acme/shop/pull/12», «Ready to merge acme/shop#12») is said yes to by lampd
once every pull request it names is merged on GitHub, within some minutes, as `system:pr-merged`;
you are woken as its continuation says. Any other word in it (deploy, release, delete) and it
waits for the person, as does one whose pull request cannot be read.

A file you made goes with `lampd item deliver --item <id> --file report.md`, from the folder it
is in: summed, kept up to 2 MB, and once for its bytes, so that the same command again is the
same product. Exit 0 and a receipt: it is there. The folder is your task's, your project's, or a
place the person allows (`lampd places list`); a hidden file, or one named as a key or a password, is
not yours to hand over. Another's, the home folder and a hard link are refused, here and in a `target`. A CSV's first
rows are `lampd item product preview --product <id>`. A commit given with `--external <id>` and
`--folder` says how much it changed. `lampd item product list --item <id> --live` says what each
pull request and each preview of this machine is at now, and changes nothing.

What a run's own answer shows — the files it wrote in its folder, the pull requests its text
names — is put on its item by `lampd`. With no item of its own, something to open is an item:
`--kind ready_to_try --link https://… --link-title "the preview"`. A path on your machine is
not something the person can open from a phone. Say what you did not check.

## Watching

«I'll keep an eye on it» is true only when a check with a cadence is written. The one there
is: a problem with `--every <seconds>` and something that runs `lampd item probe` on it. No
verb watches a task, a deploy or a review for you yet: say «nobody is watching it», and what
would be looked at. Never a watch on work that is done.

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
  alone do not ask anew. With other options, steps or pictures it is asked anew, in the same item,
  put off or not; a question that is another one has another `--identity`. `--idempotency` is for
  the same write sent twice: another one under a used key is refused, exit 1, with the item that
  has it. Later, `lampd item show --item <id>` says
  whether it is still open, the answer, and how far the answer got («delivery»).
  What the person writes in your conversation never touches an item: when it
  settles one, take your question back with `lampd item withdraw`, and say what you did.
- In a run of the executor's what you write is your role's: `lampd` knows it by the run's token
  (`LAMPBOARD_RUN_TOKEN`, in your environment; keep it there). Another project, role or name is
  refused, and so is a write after the run has ended, a write with another run's token, and anything
  with `--device`, which is the person's.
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
- The person may put your question away until it changes: it is still open and not answered. Ask
  it anew only when what you ask changed. They may withdraw it: that is no yes and no no, and you
  are told why. `lampd item decide-by --item <id> --by today|this_week|whenever|<day>` says by when
  it should be decided; what the person says stands over yours.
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
- `--link <https…>` with `--link-title "<after Open>"`, at most three, the titles in their order.
- `--do '<json>'`, once a step, in order: `text`, and when they help `note`, `command`,
  `link` (`url`, `title`), `who` (`agent` for a step you do). `--ask-file "<name>"` asks for a
  picture, once each.
- `--with <item>`, at most three: done in the same visit, each is shown beside the other.
  `--with <item>="to Vercel"` says what the visit is: *Same visit to Vercel*.
- `--estimate <minutes>`, `--not-between "15:00-22:00 after the final"`, `--closes-when "<words>"`,
  `--suggest <project/role>` (who could take it), `--option-detail id="<what it does>"`.
- `--cause <item>`: another sign of an open item's cause. It becomes a signal of that item.
- `--acts you|agent`: who acts on it. `you` puts it in the person's To do even while a conversation
  of its project runs; written only as prose («Who acts: …»), it stays in Waiting.

A title is at most ten words. `lampd item new --help` has an example per kind. What an item
lacks is said when it is written, and `itemFormat: enforce` in `config.json` refuses it.

Before asking, look for what was decided: `lampd item prior --project <folder> <words>`. A
strong match is put beside the question by itself.

The person's words on an item come as `Message from the person on <id>…`, with the path of
each picture. Answer with `lampd item say --item <id> --text "…"`, and `--back` when it is
their turn again. `lampd item resolve --item <id> --result "<what came of it>"` settles it:
it is taken only after the person's words on that item (or, on your own work, from the
run that has it), and refused once you asked something else. Written again with its `--identity` and other words, options or steps, an open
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
lampd item probe --project <folder> --identity live-feed --fail --confirmed   # a check with its own threshold, past it
```

It shows after fifteen minutes down (at once with `--confirmed`, for a check that already
waited past a threshold of its own), closes by itself after two passing checks, and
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

### Ask first, then lampd runs it

Where the person turned ask-first actions on, a call that changes something outside your
folder's work — a deploy, a merge, a migration — is asked for, not run. Give the call as
words, never as a shell line; lampd stores and signs it, and the person approves that very
call on its card:

```sh
printf '%s' '{"tool":"deploy","argv":["./deploy.sh","--env","staging"],"cwd":"'"$PWD"'","summary":"Ship the fix for the order page."}' | lampd action ask
```

It answers `pending`: end your run. On the person's yes lampd runs exactly those words,
once, in that folder; on a no, or after an hour, it does not. You are woken once with what
became of every call your run asked. Never run the call yourself meanwhile. Where they are
off, `lampd action ask` says so and keeps nothing: ask the person in words instead.

## Tidying the person's Inbox

When a card in front of the person is about something you have already solved, put it away rather
than leave it there. It is reversible: the card is not closed, it says who put it away and why, the
person can bring it back, and it comes back by itself the moment it changes.

```
lampd item tidy policy                                      # may agents put cards away here, and which
lampd item tidy archive --item <id> --reason "Fixed in run 3: the check passes again"
lampd item tidy restore --item <id>
```

The person decides whether agents may (`open`, an `allowlist` of `project/role`, or `disabled`);
you read it and never set it. A refusal starts with its code: `inbox_management_disabled` and
`inbox_agent_not_allowed` mean ask instead; `inbox_card_kept_by_person` means the person said keep.
In a run, only your own project's cards.

To garden many cards at once, scan, propose, and let the person choose:

1. `lampd item tidy candidates --project <p> [--stale-days 60]` puts every open card in one bucket:
   A (its task is closed, its problem fixed) and B (nothing for 60 days) are proposed ticked, C
   (quiet, but tasks wait on it) unticked, D is kept and never proposed. Unknown safety is a keep:
   never move a D card into a proposal.
2. `lampd item tidy propose --project <p> --cards -` with
   `{"cards":[{"item":"<id>","reason":"<why>","ticked":true}]}` on the standard input: at most 50,
   each with its own reason, C cards with `"ticked":false`. The person ticks which go. Cards they
   left out before start unticked: do not propose them again ticked.
3. You are told how it ended. All of the ticked cards are put away exactly as they were proposed,
   or none: `archive_proposal_stale` names the card that changed. Scan again and propose again on
   how they are now; never put away one by one what the person did not choose.

Never close, settle, snooze or withdraw the person's cards to tidy them: putting away is the one
road, and it is theirs to undo.

## In an Org chart team

A role's questions and steps for the person go to the director as `blocked` items.
The director tries first; it brings to the person only what is theirs. When roles say whom they
answer to, a block goes up that line instead: the role's manager has it for half an
hour, then that one's manager, then the director, and at the top the person. A manager
woken for what its reports passed up answers each with `NOTE <item-id>: <its word>` in
its final answer; what it says nothing of goes on up. A step only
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
- `tokenBudget` counts input, cache written and output together, the cache
  read apart (D423); the run is stopped at the line that passes it, and fails.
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
  perhaps stuck. `lampd task quiet --id <task> --wait 30` (or `--fine`) is the person's word on
  it, for that run only, and is refused from inside a run or a Claude Code session.
  Nothing is stopped and nothing starts because a run is quiet.
## Routines

A routine is work the person set to come back: by a clock, by a call from outside, or
when they press Run now. When one wakes you (`routine_run`), its words are under «Said
to you»: do what they say, then end your run. How your run ends is how that run of the
routine ends; there is nothing else to close.

### Calling a routine from your run

When the person gave you a routine's address to call, send your run's token with it:
the run it makes is then known as caused by yours, on its page and up the chain.

```sh
curl -X POST -H "Authorization: Bearer $KEY" -H "X-LampBoard-Source-Run-Token: $LAMPBOARD_RUN_TOKEN" http://127.0.0.1:<port>/r/<address>
```

A token of a run that ended, of another project, or not yours is refused with 401, and
nothing is made. What the body says of who caused it is not read.

### Standing checks

When your clock wakes you and you have standing checks, they are in your prompt. Do
each one, then say what you found, once per check per wake:

```sh
lampd routine report --routine <id> --outcome nothing_needed
lampd routine report --routine <id> --outcome acted --note "Restarted the stuck import."
```

A check never makes a task by itself: make one only when what you found needs work.
A refusal means the check was paused or put away: skip it.

### Offer to repeat it

When you finished a task the person will plausibly want again on a cadence (a weekly
digest, a morning look at the numbers), offer once to make it a routine:

```sh
lampd routine offer --task "$LAMPBOARD_TASK_ID" --title "Weekly orders digest" --instructions "Count the orders of last week by country and write the totals in one item." --every weekly --day monday --time 09:00 --message "This looks like a weekly job."
```

- Your own task only, and once: never work a routine made, a cancelled task, or a
  team's first task.
- The instructions stand alone: whoever does it next has only them. Write them out in
  full, with no `{{placeholders}}`.
- `--every` is `daily`, `weekdays`, `weekly` (with `--day monday` … `sunday`) or
  `monthly` (with `--day 1` … `28`); `--time` is `HH:MM` in the person's day.
- The person accepts or declines it on their Mac; you are not woken by either answer,
  and you do not offer it again.

## Teams

A team is a folder: `TEAM.md` names it and its manager, each role is
`agents/<role>/AGENTS.md` (the text under the header is what the role reads, and
`reportsTo` its place in the chart), and `.lampboard.yaml` says how it runs:

```yaml
# A comment has a line of its own: after a value it would be read as part of it.
schema: lampboard/v1
# org, or flat: no director
mode: org
# the top of the chart: TEAM.md's manager
director: ceo
# a name on the team's items; a role never chooses its own
account: default
# a proposal, in tokens a week: no cap until the person sets one (`lampd budget set`)
budget: 3000000
# kept, each of them
roles:
  qa:
    # claude, antigravity, opencode, command (your own), codex, gemini, consult
    agent: claude
    # timer, or task
    wake: timer
    # minutes, for a timer
    every: 120
    # task, tmux, terminal
    runs: task
    # deny, skip; ask only for a role in a session open in front of the person
    permissions: deny
    # a proposal, a week: the same
    tokens: 500000
```

**What acts, and what is kept** (D220, D404): `mode` and `director` send a role's questions
to the director. lampd runs a team that `teams` names, with `executor` on: its director by
itself, and every role once the person says so (`lampd team roles --project <p> on`, or the
team page's «Roles start by themselves», which turns that engine on too). Each role is then
woken by what is its own: work given to it, a comment on it, an answer, what it waited for,
its clock. `wake` and `every` here are what the team suggests: the clock that rings is the
person's, kept by lampd and never in this file (`lampd work timer`, the role's Settings
«Wakes»), with its caps of a UTC day. A change of `tokens` sets the role's cap a week. The
others are checked and kept; what of them acts is said in their own decisions.

`lampd team check <folder>` says what is wrong, one sentence per problem, and exits 1.
It reads only the team's files: `TEAM.md`, the sidecar, and what sits under
`agents/`, `skills/` and `projects/`; the project's own README, `CLAUDE.md` or
`AGENTS.md` are not the team's.

The Hub writes a team with `lampd team apply --folder <abs> --files -` (the files as
`{"files": {path: text}, "remove": [role]}` on standard input): checked before
anything is written, then registered in `teams.json` with its folder and roles. What was not edited keeps its text:
keys LampBoard has no name for, comments, order (D220). Only a
file whose bytes change is written, with the mode it had; a file that is not text is
never written over with nothing (D223). A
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
"""#
}
