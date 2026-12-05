#!/bin/bash
#
# Runs both suites, builds the Core and NodeLink for iOS, and checks what the
# Mac app links and that every package it fetches is pinned.
#
# There are two because they cover different things: the first verifies pure
# functions and is instantaneous, the second launches the real binary and talks
# to it over HTTP. The second one is needed because this project's worst defects
# all hid in the seams, where domain tests don't reach.
#
# Neither of them touches ~/.claude, the preferences or the system permissions:
# the end-to-end run uses a temporary home that it deletes at the end.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# A dedicated port: never the default one, or a test session would collide with
# the panel you have open.
PORT="${LAMPBOARD_TEST_PORT:-9899}"

# Warnings as errors, the same way CI does it: a warning that only appears on a
# build machine is a warning that gets discovered by whoever is trying to ship.
# The manifest applies it to our own targets alone (D129): a command-line
# `-Xswiftc -warnings-as-errors` would reach the vendored SwiftTerm as well.
echo "▸ Building…"
LAMPBOARD_STRICT=1 swift build

echo
echo "▸ Domain tests"
# The built binary, not `swift run`. The build happened two lines above, so
# `swift run` would re-enter the package manager only to exec something that is
# already on disk — and on 2026-08-29 that re-entry died with SIGSEGV inside
# llbuild while other builds were running, reporting a red that had nothing to do
# with this project. The suite itself ran clean three times immediately after,
# and the crash report named `swift-package`, not `LampBoardTests`.
#
# The end-to-end line below always did it this way. Now both do.
if [ $# -eq 0 ]; then
    .build/debug/LampBoardTests
    echo
    echo "▸ End-to-end tests (port $PORT)"
    .build/debug/LampBoardE2E --port "$PORT"
else
    # One name at a time: a suite that has nothing of that name runs nothing and says so
    # (exit 66), which is a red only when neither of the two has it.
    for name in "$@"; do
        ran=0
        for suite in ".build/debug/LampBoardTests" ".build/debug/LampBoardE2E --port $PORT"; do
            code=0
            $suite "$name" || code=$?
            if [ "$code" -eq 0 ]; then ran=1; elif [ "$code" -ne 66 ]; then exit "$code"; fi
        done
        [ "$ran" -eq 1 ] || { echo "no suite has anything called: $name"; exit 66; }
    done
fi

# The Mac as a source for the phone (W5): the server inside the app, reached by
# a phone made of NodeLink over a real ssh, on loopback. Its suite also runs on
# Linux, where it needs no Mac.
echo
echo "▸ The Mac as a source for the phone"
"$ROOT/Scripts/test-mac-source.sh"

# The Core as the iPhone and iPad app will take it: built for the simulator, with
# warnings as errors. A Mac-only API reaching the Core compiles here without a
# word, and this is where it is heard. Its Linux counterpart needs a container
# engine the test Mac does not have, and runs on its own: Scripts/test-linux.sh.
echo
echo "▸ The Core on iOS"
"$ROOT/Scripts/test-ios.sh"

# What the Mac app links. The package declares an ssh stack for NodeLink (D175);
# the app must reach none of it, nor anything else from another package.
echo
echo "▸ What the Mac app links"
"$ROOT/Scripts/check-app-links.sh"

# What the build fetches: every package the graph reaches, pinned in the
# committed Package.resolved. SwiftPM itself says nothing when a pin is missing.
echo
echo "▸ Every package is pinned"
"$ROOT/Scripts/check-pins.sh"

# NodeLink over a real ssh needs a container engine the test Mac does not have,
# like the Linux build: Scripts/test-nodelink.sh runs it where there is one.

# The companion mod as Claude Code reads it: a module that breaks one of its rules
# is dropped whole, silently, from every session.
echo
echo "▸ The mod"
"$ROOT/Scripts/check-mod.sh"

# Third, because documentation that states figures is documentation that can be
# wrong, and nothing else in this repository would ever notice. Twenty-one of the
# forty-seven figures in the code map had drifted before this ran for the first
# time. Cheap, offline, and it has no opinion about the prose.
echo
echo "▸ Documentation"
"$ROOT/Scripts/check-docs.sh"

# Fourth, and last because it is the one that judges the other three: every gate
# above is made to fail on purpose. A check nobody has ever seen fail is a check
# that has never been distinguished from a broken one — and one of them was
# broken, silently, for weeks.
echo
echo "▸ The gates bite"
# On the test Mac bite.sh has a run of its own (Scripts/run-remote.sh, LAMPBOARD_BITE=only):
# it takes longer than everything above together.
if [ "${LAMPBOARD_BITE:-with}" = "skip" ]; then
    echo "  not here: Scripts/run-remote.sh with LAMPBOARD_BITE=only runs bite.sh on its own"
else
    "$ROOT/Scripts/bite.sh"
fi
