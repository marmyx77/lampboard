#!/bin/bash
#
# Builds and tests the iOS app on a Mac, from any machine with ssh and rsync
# (the app is written on Linux; Xcode lives on the test Mac).
#
#   Apps/iOS/Scripts/build.sh                     build, unit and UI tests on iPhone and iPad
#   Apps/iOS/Scripts/build.sh --build-only        build only
#   Apps/iOS/Scripts/build.sh --unit-only         build and unit tests
#   Apps/iOS/Scripts/build.sh --screenshots DIR   also take screenshots with simctl io, copied to DIR
#   Apps/iOS/Scripts/build.sh --keep              leave the simulators booted
#
# Where the Mac is never appears in this public repository: it comes from the
# environment or from .env.machines at the repository root, which git ignores.
#
#   LAMPBOARD_IOS_HOST=<user>@<host>     the account that builds (required)
#   LAMPBOARD_IOS_DIR=/tmp/lbprobe-app   the copy on the Mac
#   LAMPBOARD_IOS_DERIVED=/tmp/lbprobe-app-dd
#   LAMPBOARD_IOS_SIM_PREFIX=lbprobe-app the simulators' names
#
# What it sends is the working tree of Apps/iOS, not a commit. The last line is
# the verdict of the Mac half: RESULT: PASS, FAIL or DEFERRED (the Mac's own gate
# was running, so only the build ran).

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
[ -f "$ROOT/.env.machines" ] && . "$ROOT/.env.machines"

HOST="${LAMPBOARD_IOS_HOST:?set LAMPBOARD_IOS_HOST (user@host of the Mac) or put it in .env.machines}"
REMOTE="${LAMPBOARD_IOS_DIR:-/tmp/lbprobe-app}"
DERIVED="${LAMPBOARD_IOS_DERIVED:-/tmp/lbprobe-app-dd}"
PREFIX="${LAMPBOARD_IOS_SIM_PREFIX:-lbprobe-app}"

case "$HOST" in -*|*[!A-Za-z0-9@._-]*) echo "build: invalid LAMPBOARD_IOS_HOST"; exit 2 ;; esac
case "$REMOTE$DERIVED$PREFIX" in *[!A-Za-z0-9/._-]*) echo "build: invalid path or prefix"; exit 2 ;; esac

ARGS=() SHOTS_TO=""
while [ $# -gt 0 ]; do
    case "$1" in
        --build-only|--unit-only|--keep) ARGS+=("$1") ;;
        --screenshots) ARGS+=("$1"); SHOTS_TO="${2:?--screenshots needs a folder}"; shift ;;
        *) echo "build: unknown option $1"; exit 2 ;;
    esac
    shift
done

bounded() { local seconds=$1; shift; perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$seconds" "$@"; }

# The generated project is an output (Q12): it must never be committed.
if git -C "$ROOT" ls-files -- "$HERE" | grep -E '\.xcodeproj/|Support/Info\.plist$'; then
    echo "build: a generated project file is tracked by git (above) - it must come from project.yml"
    echo "RESULT: FAIL"
    exit 1
fi

# The Mac sleeps or drops off the network now and then: try for a while before giving up.
for attempt in $(seq 1 30); do
    bounded 30 ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST" true 2>/dev/null && break
    [ "$attempt" = 30 ] && { echo "build: the Mac cannot be reached"; echo "RESULT: CANNOT-CHECK"; exit 2; }
    sleep 60
done

bounded 300 rsync -az --delete --exclude 'LampBoardMobile.xcodeproj' --exclude 'Support/Info.plist' \
    --exclude 'build/' "$HERE/" "$HOST:$REMOTE/" || { echo "build: rsync failed"; echo "RESULT: FAIL"; exit 1; }

bounded 7200 ssh -o BatchMode=yes "$HOST" \
    "LAMPBOARD_IOS_DERIVED='$DERIVED' LAMPBOARD_IOS_SIM_PREFIX='$PREFIX' bash '$REMOTE/Scripts/remote-test.sh' ${ARGS[*]:-}"
STATUS=$?

if [ -n "$SHOTS_TO" ]; then
    mkdir -p "$SHOTS_TO"
    bounded 300 rsync -az "$HOST:$REMOTE/build/screenshots/" "$SHOTS_TO/" && echo "screenshots in $SHOTS_TO"
fi
exit $STATUS
