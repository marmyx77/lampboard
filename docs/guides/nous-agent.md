# Hermes Agent as a role's agent

[Hermes Agent](https://github.com/NousResearch/hermes-agent) is Nous Research's
open agent: a terminal, files, the web, its own memory and skills, and any model
behind any provider. A role of a team can be run by it, as one is run by Claude
Code or Codex. LampBoard starts `hermes chat` for each of the role's runs, or asks
Hermes Agent's own API server to run it. Paperclip's Hermes adapter is where these
rules come from (MIT, credited in `Ported/PAPERCLIP.md`).

## What you need

- Hermes Agent installed on the machine that runs the role (`pip install
  hermes-agent`), with `hermes` on the `PATH` the role's runs are given, or its
  path named in the role's settings (below).
- A model it can reach: a key in `~/.hermes/.env`, or in its `config.yaml`, or in
  the role's own variables. `lampd role test` says which one it found.

## Choosing it

In the role's file, `agent: hermes`; on the Mac, the role page's **Agent** picker
offers **Hermes Agent**. A role run by any agent but Claude Code is yours to let run:
`lampd agents allow --project shop --role qa`. What is let is the agent with its
settings as they are, and its own program when the settings name one: a change to
any of them asks you again.

## What it is given

- **Its prompt** (`chat -q`) is the run's own words: who it is in the team, what
  woke it, the piece of work, what was said to it.
- **The role's own words** (its `AGENTS.md`) and how to reach LampBoard go in
  `HERMES_EPHEMERAL_SYSTEM_PROMPT`, which Hermes Agent applies at every call,
  after a compaction too, and never stores. They are read again at every run: an
  edit of `AGENTS.md` is in the next run, resumed or not. An overlay of your own in
  that variable is kept, first.
- **LampBoard's commands**: `lampd` on its `PATH`, the manual in
  `$LAMPBOARD_SKILL`, the run's token in `$LAMPBOARD_RUN_TOKEN`. It writes items and
  takes work with `lampd item …` and `lampd work …` from its terminal, as every agent
  does (docs/09).

## What it may do without asking

Its approvals follow the role's grant, as every agent's do: `--yolo` only when you
granted the role `skip` (`lampd grant`), never from a team's settings or a task's.
Without it, a command it would ask about is refused, since nobody is at its terminal.
A role whose grant keeps it in its folder runs inside bubblewrap, as every agent's;
where bubblewrap cannot be used, it is not started.

## Its settings

In `teams.json`, the team's `settings`:

| setting | what it does |
|---|---|
| `program` | the absolute path of its program, when it is not the `hermes` on the `PATH` |
| `provider` | `auto`, `openrouter`, `nous`, `openai-codex`, `copilot`, `copilot-acp`, `anthropic`, `huggingface`, `zai`, `kimi-coding`, `minimax`, `minimax-cn`, `kilocode` |
| `toolsets` | a list of its toolsets (`terminal`, `file`, `web` …); all of them when none is named |
| `worktree`, `checkpoints`, `verbose`, `quiet` | its `-w`, `--checkpoints`, `-v`, `-Q` |
| `persistSession` | `false` starts every run fresh |
| `gateway`, `gatewayKeyFile`, `sessionKey` | its API server, below |

The team's `model` is its `-m`; none, or `auto`, is its own configured model.
`maxTurns` is its `--max-turns`. The team's `configDir` is its `HERMES_HOME`, so a
role can have a Hermes Agent of its own: its config, keys, memory and sessions.

**The provider**, when the settings name none: the one in its `config.yaml` when that
file's model is the role's model; its own choice when that file says a provider
LampBoard does not list, or none but an address or a key; else the one the model's
name says (`claude…` is `anthropic`, `glm-…` is `zai`); else its own choice. The
run's log says which, and from where.

## Its sessions

Its sessions are kept from run to run and resumed with `--resume`, its dated id
only (`20261006_200000_abcdef`): a word that only looks like one is not taken, and a
run that failed never replaces a good session. When it says the session it was given
is not there, the run fails and the session is dropped: the next run starts fresh.
It is never started again inside the same run.

## When it fails

Its error lines on standard error are what the run says, its own log left out. A
spent quota waits for its window; a busy provider (429, 5xx, «overloaded») is tried
again later; a refused key asks you to sign in; a server that is not there is a
connection failure, tried again.

## Its API server

With `settings.gateway` set to its API server's address (`http://127.0.0.1:8642`, or
its dashboard's `:9119`), runs go there instead of to its program:

- `gatewayKeyFile` is a file that holds its `API_SERVER_KEY`, read at each run and
  sent only in a header, never written in a log;
- plain `http` only to an origin you allowed in lampd's `agentOrigins`; any other one
  over `https`;
- `sessionKey` says which of its conversations a run goes on: the piece of work's
  (`item`, the default), the role's (`role`), the run's own (`run`) or none.

A run is made with `POST /v1/runs`, followed on its event stream, which is read again
from its start when it is cut, and its status asked when there is no stream. Stopped
by you or past its time, its run is asked to stop, and its last status kept. When its
server says to wait (`retry_after`, `Retry-After`), the retry waits that long.

## Its test

`lampd role test --project shop --role qa` looks for its program, says its version,
its model, the keys it found (by name, never their value) and the provider it would
use, then asks it to say hello through the role's own variables, once, with no tools.
`--no-hello` stops before the hello. A role run by it is tested so before it is let
run, as every role is.

## Not taken

- `extraArgs`: a spec has no words of its own for an agent (D263).
- Paperclip's task bridge skill: LampBoard's own commands do the same, from its terminal.
- Paperclip's check of `python3`: the program found is the one that runs, whatever
  Python it was installed with.
