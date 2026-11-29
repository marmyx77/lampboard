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
#   Apps/iOS/Scripts/build.sh --fake-node-only    build, then only the UI tests against the fake node
#   Apps/iOS/Scripts/build.sh --lampd-node-only   build, then only the UI tests against lampd's nodes
#   Apps/iOS/Scripts/build.sh --only T1,T2        build, then only those tests (as -only-testing names
#                                                 them), on the iPhone and the iPad
#   Apps/iOS/Scripts/build.sh --actions-only      build, then only the actions' UI tests (lampd's live node,
#                                                 fresh from `lampd-node.sh up`: a Move uses up its conversation)
#
# The UI tests that connect (FakeNodeUITests) run against the fake node of the
# mobile plan when LAMPBOARD_FAKE_NODE_HOST, _PORT, _USER, _KEY (a raw P-256
# key in base64, authorised on the node) and _FINGERPRINT are set; they skip
# otherwise. Never a machine with a person's own sessions.
#
# The «solo Mac» UI tests (MacOnlyUITests, W5) run when LAMPBOARD_MAC_INVITE_B64
# is set: the invitation link, in base64, of `MacSourceTests serve-phone` running
# on the test Mac's loopback (Scripts/mac-phone-serve.sh starts it).
#
# The Inbox's tests against lampd (InboxNodeUITests) also need LAMPBOARD_INBOX_CONTROL,
# the line `lampd-node.sh control` prints: they file items there, cut the node off,
# and read what its conversation's box took.
#
# The UI tests against lampd (LampDNodeUITests) run when the variables
# Scripts/lampd-node.sh prints are set (LAMPBOARD_LAMPD_NODE_*): two fake
# machines with lampd, its service running on one and stopped on the other.
#
# Where the Mac is never appears in this public repository: it comes from the
# environment or from .env.machines at the repository root, which git ignores.
#
#   LAMPBOARD_IOS_HOST=<user>@<host>     the account that builds (required)
#   LAMPBOARD_IOS_DIR=/tmp/lbprobe-app   the copy on the Mac
#   LAMPBOARD_IOS_DERIVED=/tmp/lbprobe-app-dd
#   LAMPBOARD_IOS_SIM_PREFIX=lbprobe-app the simulators' names
#   LAMPBOARD_IOS_IPHONE, LAMPBOARD_IOS_IPAD the device types made, as
#                                        `xcrun simctl list devicetypes` names them: give
#                                        another SIM_PREFIX too, a simulator keeps its type
#
# What it sends is the working tree of the repository (the app needs the Core and
# NodeLink beside it, D173), not a commit. The last line is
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
        --build-only|--unit-only|--keep|--fake-node-only|--lampd-node-only|--actions-only) ARGS+=("$1") ;;
        --screenshots) ARGS+=("$1"); SHOTS_TO="${2:?--screenshots needs a folder}"; shift ;;
        --only) case "${2:-}" in ""|*[!A-Za-z0-9_/,]*) echo "build: --only needs test names"; exit 2 ;; esac
                ARGS+=("$1" "$2"); shift ;;
        *) echo "build: unknown option $1"; exit 2 ;;
    esac
    shift
done

bounded() { local seconds=$1; shift; perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$seconds" "$@"; }

# The generated project is an output (Q12): it must never be committed.
if git -C "$ROOT" ls-files -- "$HERE" | grep -E '\.xcodeproj/|Support/'; then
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

bounded 600 rsync -az --delete --exclude '.git' --exclude '.build/' --exclude '.swiftpm/' --exclude 'dist/' \
    --exclude 'docs/plans/' --exclude '.env.machines' --exclude 'LampBoardMobile.xcodeproj' \
    --exclude 'Apps/iOS/Support' --exclude 'Apps/iOS/build/' \
    "$ROOT/" "$HOST:$REMOTE/" || { echo "build: rsync failed"; echo "RESULT: FAIL"; exit 1; }

# The fake node for the UI tests that connect (LAMPBOARD_FAKE_NODE_*), passed
# through when set; those tests are skipped without it.
FAKE=""
for name in LAMPBOARD_FAKE_NODE_HOST LAMPBOARD_FAKE_NODE_PORT LAMPBOARD_FAKE_NODE_USER LAMPBOARD_FAKE_NODE_KEY \
            LAMPBOARD_FAKE_NODE_FINGERPRINT LAMPBOARD_LAMPD_NODE_HOST LAMPBOARD_LAMPD_NODE_LIVE_PORT \
            LAMPBOARD_LAMPD_NODE_FILES_PORT LAMPBOARD_LAMPD_NODE_USER LAMPBOARD_LAMPD_NODE_READ_KEY \
            LAMPBOARD_LAMPD_NODE_ACTION_KEY LAMPBOARD_LAMPD_NODE_FINGERPRINT LAMPBOARD_PUSH_RELAY LAMPBOARD_PUSH_TOKEN \
            LAMPBOARD_MAC_INVITE_B64 LAMPBOARD_INBOX_CONTROL; do
    value="${!name:-}"
    case "$value" in *[!A-Za-z0-9@._:/+=-]*) echo "build: invalid $name"; exit 2 ;; esac
    [ -n "$value" ] && FAKE="$FAKE $name='$value'"
done

# Another device than remote-test.sh's own (a small iPhone).
DEVICES=""
for name in LAMPBOARD_IOS_IPHONE LAMPBOARD_IOS_IPAD; do
    value="${!name:-}"
    case "$value" in *[!A-Za-z0-9.-]*) echo "build: invalid $name"; exit 2 ;; esac
    [ -n "$value" ] && DEVICES="$DEVICES $name='$value'"
done

bounded 7200 ssh -o BatchMode=yes "$HOST" \
    "$FAKE $DEVICES LAMPBOARD_IOS_DERIVED='$DERIVED' LAMPBOARD_IOS_SIM_PREFIX='$PREFIX' bash '$REMOTE/Apps/iOS/Scripts/remote-test.sh' ${ARGS[*]:-}"
STATUS=$?

if [ -n "$SHOTS_TO" ]; then
    mkdir -p "$SHOTS_TO"
    bounded 300 rsync -az "$HOST:$REMOTE/Apps/iOS/build/screenshots/" "$SHOTS_TO/" && echo "screenshots in $SHOTS_TO"
fi
exit $STATUS
