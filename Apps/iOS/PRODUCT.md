# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

People who run many Claude Code sessions at once (a heavy user runs about 24 sessions across ~11
editor windows), on a Mac and on always-on Linux machines reached over Tailscale or the home LAN. On
the phone they are away from the desk: walking, on the sofa, in a meeting. On the iPad they are at
home with a hardware keyboard, working.

Primary job on the phone (confirmed 15 Oct 2026): **get into the session that needs them and
answer**. Open its terminal in as few taps as possible, read what it is asking, type or approve,
and leave. Seeing who is waiting is the way in, not the end in itself.

## Product Purpose

LampBoard is a traffic light for coding-agent sessions. Each session is a lamp: green (done,
an answer to read), amber (needs you: a permission or a question; the only one that blinks), red
(stopped on an error), yellow (working), blue (paused on its own background work), a grey ring
(resting). A machine that cannot be reached keeps its last rows, dimmed, with their age.
The Mac app is a menu-bar panel plus a Hub
with real terminals. The mobile app brings the lamps and the Hub's terminals to iPhone and iPad.

Success: from a locked phone, a person reaches the amber session's terminal and answers it in
seconds, without hunting; nothing that works on the Mac is silently lost.

## Positioning

The only view that shows every agent session on every machine as one ordered list of lamps, using
the same rows as the Mac panel, and opens the real terminal of that session (tmux over ssh) inside
the same app. No account, no cloud holding session data: the phone talks to the user's own
machines.

## Operating Context

- Sources: the user's Mac (LampBoard serves the protocol itself, for people with only a Mac) and
  Linux nodes running `lampd`. Transport is ssh; keys live in the Secure Enclave behind Face ID.
- Sessions live in tmux; the phone attaches to the same tmux session the Mac shows (phone wins the
  size while in use, the Mac gets it back in background).
- Notifications, Live Activity and widgets wake the person; the app is where they act.
- One-handed iPhone use outdoors; iPad with keyboard (Esc, Cmd, Option accents, Cmd-1..9).

## Capabilities and Constraints

- Lamp states and their meaning are fixed by the Mac product; rows must keep the Mac panel's row
  anatomy recognisable: user order, lamp, name, project, time, ring, «R»; no «Waiting for you»
  section; never drop something the panel shows.
- Tap on green opens the last reply to read, with Terminal one tap away; amber and red open the
  terminal (decision Q4).
- Dark palette only (decision Q11, D43). English UI (Q13).
- Terminal and actions on the Mac are off until the person turns them on (Q17).
- Away from home without Tailscale: notifications and last known state with its age; live data
  only at home or over Tailscale (Q18).
- Demo mode with example.com data for App Review and screenshots; never personal data in the
  product.
- A waiting permission can be answered from the list (Allow / Deny), as the Mac panel does under an
  amber row, wherever the source allows terminal and actions; the answer is the keys Claude Code
  reads in its dialog (`1` for Yes, Esc for No), sent to the session's terminal. Where actions
  are off (Q17) the row only opens.
- Reordering is the person's act, never the app's (D23): on iPhone it lives in an Edit mode, the
  rows carry no grips otherwise.
- The count of what waits («1 needs you · 2 to read · 1 stopped») filters the list and can take the
  person straight to the amber session; it never reorders the rows.

Interview answers (15 Oct 2026, from the maintainer): job #1 is getting in and answering; the look
is the Mac panel's family, made native for iOS and iPadOS; the iPhone is used one-handed while out,
the iPad at home with a hardware keyboard. Everything else above comes from the decisions log
(Q1-Q23) and the Mac product; the three bullets just above are working assumptions of the
16 Oct design pass, derived from the Mac panel's own behaviour, not separately confirmed.

## Brand Commitments

- Name: LampBoard. The lamp colours (green, amber, red, yellow, blue, the grey ring) and the Mac panel's dark
  palette are the shared identity: same family as the Mac panel, but a native iOS/iPadOS app in
  gestures, navigation, type and controls (confirmed 15 Oct 2026).

## Evidence on Hand

- The Mac panel and Hub source: `Sources/LampBoardApp` (rows, colours, metrics); the UI study in
  `docs/plans/mobile/notte/01-studio-ui.md` (outside git).
- Demo data: `Sources/LampBoardCore/Demo/DemoScript.swift` (example projects, no personal data).
- No testimonials, metrics or press exist; do not invent any.

## Product Principles

1. The way in is the product: every screen shortens the path from «something is amber» to «I
   answered it».
2. Same lamps everywhere: a person who knows the Mac panel reads the phone without learning.
3. Nothing lost: what the Mac shows, the phone shows or says plainly where it lives instead.
4. Honest state: an unreachable machine or an old reading is shown with its age, never as calm.
5. Native first: iOS gestures, Dynamic Type, VoiceOver, keyboard on iPad.

## Accessibility & Inclusion

Lamp state is never conveyed by colour alone (shape or label too, for colour-blind users);
VoiceOver reads state and name; Dynamic Type up to accessibility sizes in lists and reading view;
the terminal keeps a legible minimum size and respects Reduce Motion.
