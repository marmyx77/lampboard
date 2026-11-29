#!/bin/bash
#
# The Hub's Inbox on its own (D201): every path of the approved mock's test, and the
# conversation opened from an item. Builds and runs the cases of `LampBoardE2E` on ports
# of their own. Scripts/test.sh runs them inside the whole end-to-end run; this is the
# piece bite.sh attacks. It needs the Mac app, so anywhere else it says it cannot look.
#
# EXIT CODES
#   0  the Inbox does what the mock does, and sends nothing before its time
#   1  it does not, or it does not build
#   3  not a Mac: nothing was observed

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

[ "$(uname -s)" = "Darwin" ] || { echo "not a Mac: the Hub cannot be opened here"; exit 3; }
PORT="${LAMPBOARD_INBOX_PORT:-9861}"

swift build --product LampBoardE2E > /dev/null 2>&1 && swift build --product LampBoardApp > /dev/null 2>&1 \
    || { echo "it does not build"; exit 1; }
code=0
for part in "${1:-The Inbox}"; do
    .build/debug/LampBoardE2E --port "$PORT" "$part" || code=1
done
exit $code
