#!/bin/bash
#
# The Hub's column on its own: its marks, its gestures, a hidden project's light, what
# its rows say on hover, and LampMaster's way in with no row. Builds and runs the cases of `LampBoardE2E` on a port of
# their own. Scripts/test.sh runs them inside the whole end-to-end run; this is the
# piece bite.sh attacks. It needs the Mac app, so anywhere else it says it cannot look.
#
# EXIT CODES
#   0  the column says what the panel's rows say, and LampMaster opens from the field
#   1  it does not, or it does not build
#   3  not a Mac: nothing was observed

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

[ "$(uname -s)" = "Darwin" ] || { echo "not a Mac: the Hub cannot be opened here"; exit 3; }
PORT="${LAMPBOARD_COLUMN_PORT:-9887}"

swift build --product LampBoardE2E > /dev/null 2>&1 && swift build --product LampBoardApp > /dev/null 2>&1 \
    || { echo "it does not build"; exit 1; }
# Every part, whatever the one before it said: each is the gate of its own mutations.
code=0
for part in "the Hub's column" "column says on hover" "no cards and no failed round"; do
    .build/debug/LampBoardE2E --port "$PORT" "$part" || code=1
done
exit $code
