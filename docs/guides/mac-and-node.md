# A Mac and an always-on Linux machine

The Mac is where you sit. The Linux machine (here called `node`) never sleeps: its
Claude Code sessions run in tmux, and `lampd`, LampBoard's service there, keeps
the phone lit and sends its notifications while the Mac is closed. The iPhone or
iPad reads both.

Set up the Mac first, as in [one-mac.md](one-mac.md). This guide adds the node,
the tunnel between them, and the phone's way into the node.

## What runs where

| Where | What | Started by |
|---|---|---|
| **mac** | LampBoard: the panel and the Hub; its server on `127.0.0.1:9877`, never exposed; an ssh server of its own for paired phones, on a port of its own, open only while a device is paired or a code is shown | you, or *Open at login* |
| **mac** | the reverse ssh tunnel to the node, and on that same connection `lampd mac-link`: the Mac's presence and settings down, the node's state up | LampBoard, for each machine in Settings › Other machines |
| **node** | Claude Code sessions, best in tmux; LampBoard's hooks (and the helper) in `~/.claude`, posting to `127.0.0.1` on a port derived from your uid (30000 + uid % 20000), the node end of the tunnel | LampBoard's **Connect…** writes the hooks; you or LampBoard start the sessions |
| **node** | `lampd serve` (`lampd.service`, `systemd --user`): reads Claude Code's files every five seconds and serves the phone; sends the node's notifications through the push relay | `Scripts/lampd-install.sh` |
| **node** | `lampd-contract.timer`: checks Claude Code's events and files when its version changes, daily | `Scripts/lampd-install.sh` |
| **node** | with `--tee` only: `lampd.socket`, systemd holding the hooks' port on loopback for `lampd`, so it hears every hook first and passes it on to the Mac | `Scripts/lampd-install.sh --tee` |
| **phone** | the app, with two keys of its own: a read key that can only read the lights, and an action key, behind Face ID, that opens terminals | you |
| **relay** | `https://push.lampboard.site`, one function between LampBoard and Apple's push service; it cannot read what it carries | the project |

`lampd` writes nothing in `~/.claude`, binds no network port, and needs no
`sudo`. Its state is in `~/.local/state/lampd`, its configuration in
`~/.config/lampd/config.json`, its binary behind `~/.local/bin/lampd`.

## What the node needs

- Linux on x86_64 (the build is a static `x86_64` binary), and a `systemd --user`
  manager for your account. `lampd-install.sh` refuses root.
- ssh key login from the Mac, with no password prompt, and `python3` and `curl`.
- `tmux`, so sessions outlive the windows that show them and the phone can attach
  to the same one.
- Claude Code, on the `PATH` the user unit sees.
- To build `lampd`: a checkout of the repository and Docker, on the node or on any
  x86_64 Linux machine with Docker.

- **Not yet:** a prebuilt `lampd` to download, and a build for arm64.

A `systemd --user` service runs while your account has a session open, unless
lingering is on for it. `lampd-install.sh` does not turn it on; on a machine
nobody logs into, check `loginctl show-user "$USER" -p Linger`.

## 1. The tunnel: the node's sessions on the Mac

In **Settings › Other machines** add the machine under the name ssh knows it by, and
press **Connect…**. Or from a terminal on the Mac:

```bash
lampboard remote add node       # a name ssh understands; key login only
lampboard remote install node   # writes the hooks there, and the helper
lampboard remote check node     # python, curl, hooks, and whether the tunnel answers
```

`install` registers the hooks in the node's `~/.claude/settings.json` (dated
backup, refused if the file changed in between). With the helper on at the Mac and
Claude Code 2.1.287 or later on the node, it installs the helper there too. The
Mac then keeps a reverse tunnel open, restarted with backoff when the node or the
network drops.

A node's session gets its row when it first speaks, marked with the machine's
initial. Its card names the machine.

## 2. `lampd`: the node's own service

On the node, from a checkout:

```bash
git clone https://github.com/marmyx77/lampboard.git
cd lampboard
Scripts/lampd-install.sh --name node --tee --dry-run   # what it would do
Scripts/lampd-install.sh --name node --tee
```

It builds the static binary in a container (`Scripts/lampd-build.sh`), installs it
under `~/.local/lib/lampd/<version>-<commit>/` with the link `~/.local/bin/lampd`,
writes the units into `~/.config/systemd/user/` marked with the commit they came
from, starts `lampd.service` and `lampd-contract.timer`, and ends with
`lampd doctor`. A unit of the same name that it did not write is refused, never
overwritten. Built elsewhere, the binary goes in with `--binary <path>`;
`--no-start` installs without starting.

`--name` is the machine's name on the phones (`lampd name <name>` changes it
later, then `systemctl --user restart lampd`). The default is `Linux`, never the
host name.

**`--tee` or not.** With `--tee`, systemd holds the hooks' port for `lampd` as
soon as the Mac's tunnel steps aside to the next port, which the Mac does by
itself once `lampd mac-link` says `lampd` is serving. `lampd` then hears every
hook first, answers it, and passes it on to the Mac. Without it, `lampd` reads
only Claude Code's files: lights, but, in `lampd doctor`'s words, "no green, no
red, no question". `lampd release` gives the port back to the Mac until you
remove the file it leaves; it prints how.

The script prints one line to add to `~/.tmux.conf`, once; it never edits that
file itself:

```
source-file -q ~/.config/lampd/tmux.conf
```

Then start tmux again. To check everything `lampd` depends on, read only:

```bash
lampd doctor
lampd status
systemctl --user status lampd
```

**Updating:** `git pull` in the checkout and run `Scripts/lampd-install.sh` again
with the same options; the last three versions are kept. **Removing:**
`Scripts/lampd-install.sh --uninstall` takes the units, the binaries and the
phones' lines in `authorized_keys`, and leaves `~/.local/state/lampd` and
`~/.config/lampd`.

## 3. The phone: pairing

**Through the Mac, the short way.** Pair the phone with the Mac as in
[one-mac.md](one-mac.md#6-the-phone-optional). When you confirm the device on the
Mac, the dialog offers **Also on node** for each node whose `lampd` answers,
ticked. The Mac then runs `lampd devices add` on the node over its own ssh, and
hands the phone the node's address and host key from its own `known_hosts`: trust
carried, not guessed. **Forget** on the Mac revokes the device on those nodes too.

**By address, without the Mac.** On the phone: Settings › **Add a Machine by
Address…**, with the host, the ssh port, the user and, for away from home, a
tailnet host. The phone shows the host key's fingerprint for you to confirm, then
the command to run once on the node, as that user:

```bash
lampd devices add --name 'iPhone' --read '<read key>' --action '<action key>'
```

It adds two lines to `~/.ssh/authorized_keys`, marked as the device's, and gives
every other line back byte for byte. The read key's line can run only `lampd
v1-stdio`; the action key's opens terminals. Both are limited to your local
networks and the tailnet unless `--from` says otherwise. To see and take them
away:

```bash
lampd devices list
lampd devices revoke <id>
```

**Over Tailscale:** if the node runs Tailscale SSH, port 22 on the tailnet is
Tailscale's, which lets devices in without looking at these keys, so the read
key's limits do not hold there. The app's tailnet port defaults to 2222 for an
OpenSSH listening on the tailnet; setting that up is yours.

## When the Mac is closed

- **The node's sessions go on.** They are Claude Code in tmux on the node; the Mac
  was only watching them.
- **The phone still reads the node**, straight from `lampd`, at home or over the
  tailnet. If `lampd.service` itself is down, the read key still gets lights from
  the files, marked "reading files".
- **With `--tee`, the node's lights stay exact**: green, red and amber with its
  question come from the hooks `lampd` hears. Without it, they come from the files
  only.
- **Notifications move to the phone.** The Mac tells every node when you go away
  (*I'm away*, or three minutes with the screen locked) and when it goes to sleep,
  and before sleeping it sends one alert if something is waiting. From then on the
  node's `lampd` rings the phone for its own rows. A permission the Mac was holding
  goes back at once to the session's own dialog, which the phone's terminal reaches.
- **The Mac's own sessions stop with the Mac.** The phone keeps their last rows,
  dimmed, with their age.
- **Each row has one owner**: while a node's `lampd` answers, its rows' alerts are
  sent by the node and never by the Mac, so one amber rings once.

Back at the Mac, the tunnel comes back by itself; while you are at the Mac, nothing
rings on the phone.

## The push relay

The relay carries notifications from a LampBoard source (the Mac, or `lampd`) to
Apple's push service for the phone. It holds Apple's key so that no source has to,
and it is blind: each notification is sealed between the source and the phone, and
the relay cannot open it. It keeps no database.

- The phone registers with each source when you turn its notifications on.
  `lampd doctor` says how many devices registered, and where notifications go.
- On `lampd`, two keys of `~/.config/lampd/config.json` govern it:
  `"notifications"` (on by default) and `"relay"` (the public relay unless you set
  another: `https`, or `http` only to this machine, a private network or the
  tailnet). Restart `lampd` after changing them.
- `lampd` needs `curl` to send; `lampd doctor` is red when notifications are on and
  `curl` is missing.
- The relay is in the repository (`relay/`), one Vercel function, for anyone who
  wants their own; its README lists its routes and what it refuses.

## The other keys of `config.json`

```json
{
  "name": "node",
  "probeInterval": 5,
  "allowance": false,
  "contractLive": false,
  "notifications": true
}
```

Every key is optional, and a key this `lampd` does not know is ignored.

| Key | Default | What it does |
|---|---|---|
| `name` | `"Linux"` | the machine's name on the phones, 1 to 40 characters |
| `probeInterval` | `5` | seconds between two looks at Claude Code's files, 1 to 60 |
| `allowance` | `false` | the service asks for this machine's plan usage on its own; `lampd usage` asks once either way |
| `contractLive` | `false` | the contract timer may start real Claude Code sessions to check the live contract |
| `notifications` | `true` | notifications through the relay |
| `relay` | the public relay | where they go |

Three more, `registro`, `executor` and `deadlines`, are **coming in the next
release**: [example-founder.md](example-founder.md) sets them.

## Without a Mac

A Linux machine and a phone work on their own: install `lampd` as in step 2, and
add the machine on the phone by address, as in step 3.

- **Not yet:** installing LampBoard's hooks on a node without a Mac. They are
  written by the Mac's **Connect…**; without them `lampd` reads only the files,
  so there is no green, no red and no question on its rows.

## Coming in the next release

On this setup `lampd` also keeps the **Registro**, and the Hub and the phone show
its **Inbox**: questions with a proposal and a deadline, problems that close by
themselves, steps only you can take. [example-founder.md](example-founder.md)
configures it end to end; [docs/09](../09-registro-for-agents.md) is what agents
write.
