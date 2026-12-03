# One Mac

Everything on one Mac: the panel, the Hub, and Claude Code sessions in VS Code,
in a terminal or in the background. An iPhone or iPad is optional. This setup is
what the released app does today, apart from the one section marked otherwise.

## What you need

- macOS 14 or later, and [Homebrew](https://brew.sh).
- Claude Code. Version 2.1.63 or later posts its hooks natively; below it, every
  event goes through a script and `lampboard status` says so.
- The helper, below, needs Claude Code 2.1.287 or later.

## 1. Install

```bash
brew tap marmyx77/tap
brew trust marmyx77/tap
brew install --cask lampboard
open -a LampBoard
```

macOS asks once whether to open an app downloaded from the Internet: click
**Open**. Until you do, the panel does not appear and every `lampboard` command
waits.

The welcome window connects Claude Code (and Codex, where it is installed) with
one button: it adds LampBoard's hooks to `~/.claude/settings.json`, keeps the
hooks already there and writes a dated backup first. Sessions already open pick
the hooks up when they restart. Closed, it leaves you in **the Hub**, LampBoard's main
window: your projects and their conversations on the left, the chosen one at the centre.
*Show lights only* (⌃⌘L) puts it away into the lights, which are always there — a lamp
in the menu bar and a panel floating over your work —, and **Open the Hub** under them
brings it back. Closing the Hub ends nothing; ⌘Q asks first when a session would end.

The two macOS permissions are asked for the first time you click a row, not
before: **Accessibility**, to raise the exact window, and **Automation** for
System Events, to read window titles. Without them a click still brings the
editor forward, but not the right window. The README's
[Permissions](../../README.md#permissions) section covers a permission that looks
on and does not work.

Without Homebrew, the disk image and the installer package are at fixed addresses;
see the README's [Installation](../../README.md#installation).

## 2. Check it

```bash
lampboard selftest     # the whole chain, and the link that broke
lampboard status       # the configuration and the sessions found
lampboard sessions     # the column as the running app sees it
```

If `lampboard` is not on your `PATH`, it is
`/Applications/LampBoard.app/Contents/MacOS/lampboard`.

## 3. Choose what it does for you

Everything below is off until you turn it on.

| You want | Where |
|---|---|
| exact context, cost and limits per session, and answers from the panel | Settings › Claude Code & Codex › *Install the LampBoard helper*, or `lampboard mod install` |
| a notification only when a session waits for you or fails | Settings › Alerts › *Notify me when a session waits for me or fails* |
| LampBoard at login, or out of the Dock with only its lamp | Settings › General |
| rows for `claude` started in a terminal no editor has open | Settings › Panel, or `lampboard terminal on` |
| how much of your plan is left | Settings › Privacy & data › *Usage left* (it asks Anthropic, with your Claude Code sign-in) |
| to answer permission prompts from the panel | Settings › Acting on sessions › *Answer permission prompts and questions* (needs the helper) |
| to write to a session from ⌘K (`@name message`) | Settings › Acting on sessions › *Send messages to sessions* |
| destructive commands held while you are away | Settings › Acting on sessions › *Safety catch while I'm away* (needs the helper) |

*I'm away*, in the panel's ⋯, or three minutes with the screen locked, holds
notifications until you are back and then says in one line what happened.

## 4. Sessions that outlive a window

**New session…** in the panel's ⋯ (⌘N) asks for the folder, a name and how it
runs:

- **keeps running**: in tmux, so it outlives the Hub and LampBoard's restarts;
- **ends when closed**: in LampBoard's own terminal, until *End session* or until
  LampBoard quits.

A folder Claude Code has never been told to trust is refused, with what to do.
The Hub (**Open the Hub** in the panel's menu, or ⌘+click on a row) shows the
session's own terminal, its files and a shell.

## 5. A second Claude account (optional)

Claude Code keeps accounts apart by configuration folder. The script that makes
one is in the repository, not in the app:

```bash
git clone https://github.com/marmyx77/lampboard.git
lampboard/Scripts/claude-account.sh add work
CLAUDE_CONFIG_DIR="$HOME/.claude-work" claude auth login
```

`~/.claude-work` links everything in `~/.claude` except the login, so both
accounts share settings, hooks and history. **New session…** then has an
**Account** menu, and a project's menu in the Hub has **As work ▸**. With *Usage
left* on, the strip draws one group of bars per account.

- **Not yet:** a row that says which account its session runs in.
- **Not yet:** starting a session in another account from the phone.

## 6. The phone (optional)

The iPhone and iPad app reads this Mac directly: the Mac runs a small ssh server of
its own for it, and nothing else is opened.

- **Not yet:** a public download of the iPhone and iPad app. It is built from
  `Apps/iOS` in the repository (an XcodeGen project) with your own Apple
  developer team. The public push relay sends only to LampBoard's own app
  identifier, so a copy built under another one gets its notifications only
  through a relay of your own (`relay/` in the repository).

To pair:

1. On the Mac: Settings › iPhone & iPad › **Show the code**. The QR code lasts two
   minutes.
2. On the phone: **Pair a Mac…**, and scan it. On the same network the phone also
   finds the Mac by itself. Away from home, live rows need a tailnet (Tailscale)
   both can reach; without one the phone keeps notifications and the last rows,
   with their age.
3. On the Mac: confirm the device, with its keys' fingerprints.

The phone shows the rows the panel shows, in your order. To open a session's
terminal, or start, resume, end or move sessions from the phone, turn on
Settings › iPhone & iPad › *Terminal and actions from iPhone & iPad*; each use
asks for Face ID. **Forget** locks a device out at once.

While you are at the Mac, nothing rings on the phone; when you go away, or the Mac
goes to sleep with something waiting, it does.

*Skip Claude Code's phone pushes while I'm at this Mac* (Settings › Alerts) is a
different thing: it concerns Claude Code's own push notifications, not
LampBoard's.

## When the Mac sleeps

A sleeping Mac runs no sessions. The phone keeps the Mac's last rows, dimmed,
with their age. Before the Mac goes to sleep, one alert says what is still
waiting. To keep sessions running with the lid closed, add an always-on Linux
machine: [mac-and-node.md](mac-and-node.md).

## What one Mac does not have

**Coming in the next release:** the Registro and its Inbox (questions, problems
and steps only you can take, from the agents), the guard and STOP. They are kept
by `lampd`, LampBoard's service on a Linux machine.

- **Not yet:** the Registro, the Inbox or the guard on a Mac alone. The Hub's
  empty Inbox says what fills it and leads to the next step: *Link a machine…*
  (Settings › Other machines) until one is linked, then the lines that install
  `lampd` there ([the guide](mac-and-node.md)). On the Mac, the nearest thing to the guard is the
  helper's *Safety catch while I'm away*.

## Removing it

The README's [Removing it](../../README.md#removing-it) lists the five commands,
in the order that matters.
