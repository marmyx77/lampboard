#!/bin/bash
#
# A Mac for the app's «solo Mac» UI tests (MacOnlyUITests, W5): the Mac's own
# ssh server (`MacSourceTests serve-phone`), on the test Mac's loopback where
# its simulators reach it, with a home of its own under /tmp, no tmux of anyone,
# no `~/.lampboard`, «Terminal and actions» off. Its pairing window is open with
# a code made for the run, and the person's yes is given at once.
#
# USAGE (from any machine with ssh to the test Mac)
#   Apps/iOS/Scripts/mac-phone-serve.sh up     copy the tree, build, start; print the env
#   Apps/iOS/Scripts/mac-phone-serve.sh down   stop it, by its pid
#
# Then, from the repository root:
#   eval "$(Apps/iOS/Scripts/mac-phone-serve.sh up)" && Apps/iOS/Scripts/build.sh --only LampBoardMobileUITests/MacOnlyUITests
#
# Where the test Mac is comes from the environment or .env.machines
# (LAMPBOARD_IOS_HOST, else LAMPBOARD_RUNNER_SSH), never from this public file.
# EXIT CODES: 0 done, 1 failed, 2 misuse.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
[ -f "$ROOT/.env.machines" ] && . "$ROOT/.env.machines"
HOST="${LAMPBOARD_IOS_HOST:-${LAMPBOARD_RUNNER_SSH:-}}"
[ -n "$HOST" ] || { echo "mac-phone-serve: set LAMPBOARD_IOS_HOST" >&2; exit 2; }
case "$HOST" in -*|*[!A-Za-z0-9@._-]*) echo "mac-phone-serve: invalid host" >&2; exit 2 ;; esac
REMOTE="${LAMPBOARD_MAC_SERVE_DIR:-/tmp/lb-mac-phone}"
case "$REMOTE" in /tmp/lb-mac-phone*) ;; *) echo "mac-phone-serve: the folder must be under /tmp/lb-mac-phone" >&2; exit 2 ;; esac
bounded() { local s=$1; shift; perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$s" "$@"; }

case "${1:-}" in
up)
    bounded 600 rsync -az --delete --exclude '.git' --exclude '.build/' --exclude 'Apps/' --exclude 'dist/' \
        "$ROOT/" "$HOST:$REMOTE/src/" >&2 || { echo "mac-phone-serve: rsync failed" >&2; exit 1; }
    CODE="$(LC_ALL=C tr -dc 'abcdefghjkmnpqrstuvwxyz23456789' < /dev/urandom | head -c 12)"
    bounded 1500 ssh -o BatchMode=yes "$HOST" "set -e
        export PATH=/opt/homebrew/bin:\$PATH
        cd '$REMOTE/src'
        [ -f '$REMOTE/pid' ] && kill \"\$(cat '$REMOTE/pid')\" 2>/dev/null || true
        swift build --product MacSourceTests > '$REMOTE/build.log' 2>&1 || { tail -20 '$REMOTE/build.log' >&2; exit 1; }
        rm -f '$REMOTE/invite.url'
        nohup .build/debug/MacSourceTests serve-phone '$REMOTE' '$CODE' > '$REMOTE/serve.log' 2>&1 < /dev/null &
        echo \$! > '$REMOTE/pid'
        for i in \$(seq 1 60); do [ -s '$REMOTE/invite.url' ] && break; sleep 0.5; done
        [ -s '$REMOTE/invite.url' ] || { tail -20 '$REMOTE/serve.log' >&2; exit 1; }" \
        || { echo "mac-phone-serve: the Mac's server did not start" >&2; exit 1; }
    INVITE="$(bounded 30 ssh -o BatchMode=yes "$HOST" "cat '$REMOTE/invite.url'")" || exit 1
    printf 'export LAMPBOARD_MAC_INVITE_B64=%s\n' "$(printf '%s' "$INVITE" | base64 | tr -d '\n')"
    ;;
down)
    bounded 30 ssh -o BatchMode=yes "$HOST" "[ -f '$REMOTE/pid' ] && kill \"\$(cat '$REMOTE/pid')\" 2>/dev/null; rm -f '$REMOTE/pid' '$REMOTE/invite.url'; true"
    echo "mac-phone-serve: stopped" >&2
    ;;
*)
    echo "usage: mac-phone-serve.sh up|down" >&2
    exit 2
    ;;
esac
