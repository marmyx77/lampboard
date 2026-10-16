---
name: LampBoard for iPhone and iPad
description: The Mac panel's lamps in one hand - every agent session as a lamp, and the way into the one that needs you.
colors:
  lamp-needs-you: "#FF731A"
  lamp-done: "#33D96B"
  lamp-stopped: "#D93D3D"
  lamp-working: "#FABF29"
  lamp-paused: "#6BA8FA"
  lamp-resting: "#9E9E9E"
  window: "#14181C"
  panel: "#1C2227"
  column: "#252C32"
  line: "#2E363D"
  ink: "#E4E8EB"
  muted: "#9AA5AE"
  accent: "#7FB0DE"
  accent-soft: "#22364A"
  action: "#2E6DA4"
  action-quiet: "#4A545C"
  lampmaster-teal: "#40C7B8"
  codex: "#46C4B8"
  codex-soft: "#173A37"
  terminal-night: "#13151F"
  terminal-ink: "#E4E6EF"
typography:
  headline:
    fontFamily: "SF Pro Rounded (system, design: .rounded)"
    fontSize: "Title 2 (22pt at Large)"
    fontWeight: 600
  row-name:
    fontFamily: "SF Pro Rounded"
    fontSize: "12pt x row scale (15.6pt on iPhone, 13.2pt in the iPad column)"
    fontWeight: 500
  row-line:
    fontFamily: "SF Pro Rounded"
    fontSize: "10pt x row scale (13pt on iPhone, 11pt on iPad)"
    fontWeight: 400
  body:
    fontFamily: "SF Pro (system)"
    fontSize: "Body (17pt at Large), line spacing 5"
    fontWeight: 400
  label:
    fontFamily: "SF Pro Rounded"
    fontSize: "Footnote / Subheadline"
    fontWeight: 600
  terminal:
    fontFamily: "SF Mono (monospacedSystemFont)"
    fontSize: "13pt iPhone, 15pt iPad"
    fontWeight: 400
rounded:
  row: "6pt x scale"
  well: "10pt x scale"
  ask-frame: "8pt x scale"
  card: "12pt"
  answer: "14pt"
  floating: "20pt"
  pill: "capsule"
spacing:
  row-inset: "8pt"
  row-gap: "3pt"
  bar-padding: "12pt"
  reading-gutter: "20pt"
components:
  button-answer-yes:
    backgroundColor: "{colors.accent}"
    textColor: "{colors.window}"
    rounded: "{rounded.pill}"
    height: "44pt (list), 50pt (terminal)"
  button-answer-no:
    backgroundColor: "rgba(255,255,255,0.12)"
    textColor: "{colors.ink}"
    rounded: "{rounded.pill}"
    height: "44pt (list), 50pt (terminal)"
  chip-filter:
    backgroundColor: "{colors.accent-soft}"
    textColor: "{colors.accent}"
    rounded: "{rounded.pill}"
    height: "32pt"
  badge-demo:
    backgroundColor: "{colors.accent-soft}"
    textColor: "{colors.accent}"
    rounded: "{rounded.pill}"
  notice-machine:
    backgroundColor: "{colors.panel}"
    textColor: "{colors.ink}"
    rounded: "{rounded.card}"
    padding: "10pt 12pt"
  key-bar-key:
    backgroundColor: "{colors.line}"
    textColor: "{colors.ink}"
    rounded: "8pt"
    height: "44pt"
---

# Design System: LampBoard for iPhone and iPad

## Overview

**Creative North Star: "The panel in one hand"**

The Mac's menu-bar panel is the incumbent world, and this app extends it rather than replacing it: the
same six lamps in the same colours (D43), the same row anatomy and the person's own order (D23, D150),
the Hub's dark grounds. What changes is the hand. A pointer becomes a thumb, so rows grow to a 47-point
rhythm, grips disappear into Edit mode, letters in badges become words (`@build`) or SF Symbols, and the
one thing the product exists for, getting into the session that needs you and answering it, is placed
where a thumb rests: Allow and Deny under the amber row, the jump bar at the foot of the screen, Yes and
No above the keyboard.

Native iOS carries everything that is not identity: navigation stacks and split views, swipe actions,
context menus with previews, Edit mode with system handles, sheets, search, Dynamic Type, VoiceOver
actions. Colour is spent on state alone; the interface itself is quiet slate so that the lamps are the
brightest thing on the screen, like a car's dashboard at night.

**Key Characteristics:**
- Dark only (Q11): slate grounds `#14181C` / `#1C2227` / `#252C32`, never pure black, never light.
- The six lamps are the only saturated colours; only amber blinks, and only while Reduce Motion is off.
- Every state is said in words as well as colour: the row's second line, the headline, the key in the footer, VoiceOver.
- SF Pro Rounded for everything that belongs to the panel (rows, counts, labels); SF Pro for reading; SF Mono for the terminal and commands.
- One accent (`#7FB0DE`) for controls; filled accent is reserved for the answer that lets the work go on.

## Colors

Restrained: slate neutrals, one cool accent for controls, and the six lamp colours that carry state.

### Primary
- **Hub Sky** (#7FB0DE): the accent. Filled, with Window-dark text (8:1), only on the primary answer: Allow, Yes, Answer, Open Terminal. As text: the filter chip, «Show», «What the lamps and marks mean», the Demo badge, «You» in the reading.
- **Deep Sky** (#22364A): the accent's ground: filter chip, Demo badge, the person's own prompts in the reading, the pinned Return key.

### Lamps (state, never decoration)
- **Needs-you Amber** (#FF731A): a permission or a question. Blinks 0.7 s between full and a quarter. Also the hand on a permission, the ask frame and the jump bar's edge at 55% opacity, the ask wash at 7%.
- **Done Green** (#33D96B): an answer nobody has read.
- **Stopped Red** (#D93D3D): a turn that ended without an answer; also the file-conflict triangle.
- **Working Yellow** (#FABF29), **Paused Blue** (#6BA8FA), **Resting Grey** (#9E9E9E, a ring at 75%).

### Secondary
- **LampMaster Teal** (#40C7B8): unread-answer envelopes and the focus pin, as on the Mac.
- **Codex Teal** (#46C4B8 on #173A37): the «Codex» tag, where the Mac tints a grip.
- **Swipe Blue** (#2E6DA4) and **Swipe Slate** (#4A545C): swipe actions, deep enough for white labels at 4.5:1.

### Neutral
- **Window** (#14181C): screens behind content (reading, terminal's surroundings, sheets, iPad detail).
- **Panel** (#1C2227): bars, the notice card, the jump bar, the permission bar, the key bar.
- **Column** (#252C32): the ground of the list of rows.
- **Line** (#2E363D): hairlines and key caps.
- **Ink** (#E4E8EB) and **Muted** (#9AA5AE): text; muted passes 4.5:1 on every ground above.
- Row text is white at fixed alphas from the Mac: 1.0 name, 0.72 a resting name, 0.62 time and second line, 0.80 badge text on 0.14.
- **Night** (#13151F / #E4E6EF): the terminal, as the Mac's Live theme.

### Named Rules
**The Dashboard Rule.** Saturated colour means state. If a colour is on screen and it is not a lamp, a lamp's echo (ask frame, envelope, pin) or the accent on a control, it does not belong.

**The Never-Colour-Alone Rule.** A state reaches the person in words too: `@build · Bash: npm publish` under an amber lamp, «rate limit» beside a red one, the headline «1 needs you», the lamp key in the footer.

## Typography

**Display Font:** none; the headline is SF Pro Rounded Title 2 semibold.
**Body Font:** SF Pro Rounded for the panel's vocabulary, SF Pro for long reading.
**Label/Mono Font:** SF Mono for terminals, commands and key caps.

**Character:** the Mac panel's rounded face, kept, so the phone reads as the same instrument; system text styles so Dynamic Type works everywhere.

### Hierarchy
- **Headline** (600, Title 2): the count of what waits, top of the column; the empty state's title; the iPad's next-up card.
- **Row name** (500, 12 x scale, rounded): the session or project, middle-truncated.
- **Row line** (400, 10 x scale, rounded): `@machine · what it is doing`, tail-truncated; two lines at accessibility sizes.
- **Body** (400, 17 at Large, +5 line spacing): the last answer in the reading; earlier answers in Callout at 88% opacity.
- **Label** (600, Footnote/Subheadline, rounded): chips, notices, the jump bar's second line, footers.
- **Mono** (13/15 terminal; Subheadline in the permission bar): what the machine said, verbatim.

### Named Rules
**The Row-Scale Rule.** Rows are the Mac's measurements times one scale (1.3 iPhone, 1.1 iPad column) times Dynamic Type (clamped 0.8-2.2). Never size a row element on its own.

## Layout

iPhone: one `NavigationStack`. The column is a plain `List` on Column slate with 8-point side insets and
3 points between rows; from top: the headline, machine notices, the rows, Resting / hidden / filter
lines, then a footer (while no Mac is among the sources, one muted line saying why its sessions are not
there yet; session limit, lamp key, demo note). A floating jump bar sits in the bottom safe
area whenever a session that needs you is out of sight: it points at the first waiting row, in the
person's order, that is not on screen, and steps aside while every waiting row is in view (that row
already carries Allow and Deny), in Edit mode and while searching. The reading puts the
last answer first, in Body with generous leading, then «Before this answer» in Callout, quieter; the
terminal button sits in a bottom bar at the thumb.

iPad: `NavigationSplitView`, column 300-440 points wide with search always shown; the detail holds the
terminal or the reading, or, with nothing chosen, the next-up card and the keyboard shortcuts. Reading
text is capped at 640 points. No jump bar on iPad: the detail and ⌘J do its work. Terminal: full width, then the permission bar, then the key bar (or, with
a hardware keyboard, a one-line shortcut hint).

## Elevation & Depth

Tonal layering, almost flat: Window under Panel under Column, separated by 1-point Line hairlines. Two
things float, both because they sit over content: the jump bar (black at 45%, radius 14, y 6) and the
lamps' own glow (lamp colour at 80%, radius 0-6 x scale, as on the Mac). Nothing else casts a shadow.

## Shapes

Continuous rounded rectangles throughout: rows 6 x scale, the project well 10 x scale (black at 39% with
a white 8% edge), the ask frame 8 x scale, notices 12, permission buttons 14, floating bar and iPad card
20; chips, badges and the list's answer buttons are capsules. Lamps are circles; resting is a ring,
stuck is a dashed ring.

## Components

### Answer buttons
- **Shape:** capsule in the list (44 pt), 14-point rounded rectangle above the keyboard (50 pt).
- **Primary (Allow, Yes):** Hub Sky fill, Window text, semibold rounded.
- **Secondary (Deny, No, tell Claude…):** white at 12%, Ink text.
- **Press:** 70% opacity and a medium haptic. With a hardware keyboard each shows its key (`1`, `esc`).
- **Keys sent:** Yes = `31`, No = `1b`. Never `2`.

### The amber row
The Mac's outlined row: amber edge at 55%, amber wash at 7%, Deny and Allow under the second line,
aligned with the name. Only where the source allows terminal and actions.

### Jump bar
Panel ground, amber edge, floating shadow; blinking lamp, session name (Headline), `@machine · ask`
(Subheadline muted), `+N` when more wait out of sight, and an accent «Answer» capsule. It rises
from the bottom, or fades in and out with Reduce Motion.

### Chips
- **Filter chip:** Deep Sky ground, Hub Sky text and icon, 32 pt, «Only these» / «Show all».
- **Badges on a row:** white 0.14 capsules with white 0.80 text (`×2`, `2 ›`); SF Symbols for cache, conflict, pin, unread.

### Selection (iPad)
The row open in the detail carries white at 10% over its whole cell, Allow and Deny included, so the
second line keeps 4.5:1 even on the amber wash. The next-up card answers as the row does: Allow filled,
Deny quiet, Open quiet beside them (filled only where no answer is possible from here).

### Targets
Every row, resting line, conversation line, legend link and key is at least 44 points tall at every
scale; marks on the iPad's rows never go under 11 points at the default text size.

### Navigation
System bars on Panel, inline titles. On session screens the title is the lamp, the name and
`machine · Model NN%`; the Demo badge sits at the bar's trailing edge while the demo plays.

### Key bar
Line-coloured keys 44 pt tall, SF Symbols for arrows and tabs; the scrolling part fades into a chevron
while more keys wait to the right; Return (Deep Sky) and the keyboard toggle are pinned at the right.

## Do's and Don'ts

### Do:
- **Do** keep the person's order: nothing on the phone reorders rows; dragging happens only in Edit mode.
- **Do** put the way to the amber session within a thumb's reach: jump bar, row buttons, permission bar.
- **Do** write the machine as the Mac does, `@build`, at the start of the second line.
- **Do** keep every tappable control at 44 points or more and every text at 4.5:1 or more on its ground.
- **Do** dim a button that cannot work here (the reading's Terminal on a Mac that keeps it off) and say why above it, instead of opening a screen that only says no.
- **Do** say «Demo» on every screen while the demo plays.

### Don't:
- **Don't** add a «Waiting for you» section or sort by urgency: the jump bar points at a row, it never moves one.
- **Don't** change a lamp colour, or make anything but amber blink.
- **Don't** put letters in badges for the reader to decode (the old `D`/`B`/`L` machine marks).
- **Don't** show grips outside Edit mode on iPhone.
- **Don't** use a light appearance, or a colour as decoration.
