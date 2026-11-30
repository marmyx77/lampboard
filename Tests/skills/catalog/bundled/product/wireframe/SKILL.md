---
name: wireframe
description: Produce low-fidelity black-and-white UI wireframes as SVG files. Use when asked to wireframe, sketch a screen, draft a layout, or make a low-fi mockup.
key: lampboard/bundled/product/wireframe
recommendedForRoles:
  - designer
  - product
  - engineer
tags:
  - design
  - wireframe
  - ux
  - svg
---

# Wireframe

Produce low-fidelity, black-and-white UI wireframes as **standalone SVG files**. The goal
is to communicate **structure** - what goes where, in what order, at roughly what size -
without committing to colour, brand, or polish.

Leave out brand, real components, colour palettes and production code: that is another job.

## House style

| Token | Value | Notes |
| --- | --- | --- |
| Stroke | `#000` width `1.5` | All borders, dividers, outlines |
| Fill (boxes) | `#fff` | Default for cards and containers |
| Placeholder fill | `#e6e6e6` | Image, avatar and empty regions |
| Text colour | `#000` labels, `#666` placeholder text | No other colours |
| Accent | `#d33` (dashed) | The annotation layer only, never inside the screen |
| Type scale | `12` caption, `14` body, `20` heading, `28` title | No other sizes |
| Grid | 8px snap, 24px gutter | Every x, y, width and height is a multiple of 8 |
| Canvas | `1280x800` desktop, `375x812` phone, `768x1024` tablet | Say which in a comment |

## Workflow

1. **Confirm scope.** Which screens, which viewport, one screen or a flow. If it is unclear,
   ask one question, then go on with the likeliest answer.
2. **Compose from primitives**: a rectangle with a label for a button or a field, a box with
   rows for a list, a grey box with a diagonal for an image, a numbered circle for a callout.
3. **Write the file**: `wireframes/<slug>.svg` in the project, the slug describing the screen.
4. **List the annotations** in your reply: each number in the drawing, with one line.
5. **For a flow**, one SVG a screen and a `flow.svg` with the screens left to right.

## The smallest one

```svg
<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="800" viewBox="0 0 1280 800"
     font-family="-apple-system, system-ui, sans-serif" fill="#fff" stroke="#000" stroke-width="1.5">
  <rect x="0" y="0" width="1280" height="800" />
  <g transform="translate(48, 48)">
    <rect width="120" height="40" rx="4" />
    <text x="60" y="24" font-size="14" text-anchor="middle" stroke="none" fill="#000">Continue</text>
  </g>
</svg>
```

Two things to remember: `stroke="none"` on every text, or it inherits a halo; and an explicit
fill on every text, because the boxes' fill is white.

## The reply

The file's path, the numbered annotations, and each assumption you made (viewport, signed in or
not, empty or full).
