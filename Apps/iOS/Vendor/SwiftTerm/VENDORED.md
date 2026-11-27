# SwiftTerm for iPhone and iPad, vendored

The terminal emulator behind the app's terminal (W3 of the mobile plan, §2.7).
A copy **separate** from the Mac's (`Vendor/SwiftTerm` at the repository's root,
release 1.20.0), on upstream's 1.99 line, until one SwiftTerm serves both (W12).
The two copies of the patches are a declared cost until then.

| | |
|---|---|
| Upstream | https://github.com/migueldeicaza/SwiftTerm |
| Release | `v1.99.0` |
| Commit | `2dad6a1e516f755bed77cf9bbd09455062f54758` |
| Licence | MIT, unmodified, in [LICENSE](LICENSE) |

## Why vendored, not fetched

The app took this same commit as a SwiftPM dependency from W2 to build 8. It is
vendored now for the reasons the Mac's copy is: the build reads only what is in
the tree, a review reads the code that ships, and the patches below are a diff
anyone can see. `Scripts/check-vendor.sh` is the gate that says the app takes
this copy and that every patch is written down here.

## What was copied, and what was left out

Copied: every `.swift` file under upstream's `Sources/SwiftTerm` that iOS
compiles, with its directory layout, `iOS/` included (the Mac's copy leaves it out).

Left out:

- `Mac/`, but for `Mac/MacAccessibilityService.swift`: AppKit views, each compiled
  only `#if os(macOS)`. The accessibility service is compiled for iOS too, and the
  iOS view uses it.
- `Documentation.docc/`: DocC articles, not code.
- `Apple/Metal/Shaders.metal`: the GPU renderer's shader, which upstream's own
  manifest excludes from the target as well. The view draws with Core Text.
- Upstream's other targets and their packages: the fuzzer, `termcast`, the
  tests, the build-information plugin, and `swift-png` (portable graphics for
  non-Apple platforms; `KittyGraphics.swift` imports it only `#if canImport`).

Added: `Package.swift`, upstream's library target alone; and the two files
upstream's build-tool plugin writes at every build from its git checkout,
generated once by that plugin's own generator, run on upstream's checkout at the
commit above: `SwiftTermBuildInfo.swift` (the release and commit) and
`SwiftTermTerminfo.swift` (the XTGETTCAP replies, from `swifterm-terminfo`).

## Local patches

Each one is marked in the source with `Vendored patch <n>`.

1. `Buffer.swift`, `dump()`: a debug helper wrote to a folder in upstream's
   author's home directory; it writes to the temporary directory. Never called by
   the app; the repository's gate refuses a real home directory in a tracked file.
2. `AppleTerminalView.swift` and `iOS/iOSTerminalView.swift`: `characterSpacing`,
   the width of a cell as a fraction of the font's advance, beside upstream's
   `lineSpacing` and applied the same way, in `computeFontDimensions` (LampBoard
   D146). The Mac's patch 2 completed for the iOS view, which has its own stored
   properties. At 1, the default, nothing changes.
3. `iOS/iOSMacTextKeys.swift`, called from `pressesBegan` in
   `iOS/iOSTerminalView.swift`: the Mac's text keys from an iPad's keyboard, as
   the Mac's patch 3 sends them: Command-←/→ Ctrl-A and Ctrl-E, Command-Delete
   Ctrl-U, Option-Delete `ESC DEL`; the two deletes also as key commands with
   priority over the system's, which may take them for text editing before
   `pressesBegan` (on the iPad simulator XCUITest's ⌥⌫ and ⌘⌫ reach neither
   path, so these two wait for a real keyboard; ⌘← and ⌘→ are proved there). Option-←/→ upstream already sends as `ESC b`
   and `ESC f` with Option not taken as Meta, as the app sets it (D138). Only
   while the program has not asked for the kitty keyboard protocol, which
   encodes those keys itself.
4. `iOS/iOSTerminalDrops.swift`, with one stored property in
   `iOS/iOSTerminalView.swift`: drops (the Mac's patch 4 as a
   `UIDropInteraction`). Text is pasted, so nothing runs until Return; anything
   else is handed to the host, which copies files to the session's machine and
   pastes what to cite. The app turns drops on for the iPad; the iPhone attaches
   from the terminal's menu.

## Updating

Copy the same set of files from a newer commit, run upstream's
`SwiftTermBuildInfoGenerator` on that checkout again for the two generated files,
re-apply the patches above (grep for `Vendored patch`), update this page's table,
and run `Scripts/check-vendor.sh` and the app's tests. The terminal's UI tests are
the ones that prove the emulator still behaves.
