#!/bin/bash
#
# Installs the bridge lampd runs Claude Code over ACP with (E-E33, D405), pinned, into a
# folder of lampd's own: never globally, never in the person's npm prefix.
#
# WHY THIS EXISTS
# Every Claude run starts on ACP unless it is said otherwise, and a run whose bridge is
# missing or of another version does not start (lampd never falls back to the command
# line by itself). So the bridge is installed with lampd, at the one version its
# permissions were tried on, and checked: the package's own npm integrity (sha512) must
# be the one pinned below, and `npm ci` checks every package of the lock against its own.
# A hash that is not the pinned one is refused before anything is fetched.
#
# Claude Code itself is the person's own `claude` (lampd gives it to the bridge), so the
# platform binaries the bridge's SDK would bring (optional dependencies) are not installed.
#
# EXIT CODES
#   0  installed and it says its version
#   1  not installed: what is in the folder is what was there before
#
# USAGE
#   Scripts/acp-bridge-install.sh <folder> [--from <dir with package.json and package-lock.json>]

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PACKAGE="@agentclientprotocol/claude-agent-acp"
VERSION="0.107.3"
INTEGRITY="sha512-GrDLX0wOcvTGsQwJgUpEp8PLERByV6/e25VioqRTg41JUkvATE1VOImg5L62mF8e78p+ODrvr5CfMU8ySVzbMA=="

failed() { printf '\033[31m✗\033[0m %s\n' "$1" >&2; exit 1; }

DEST="${1:-}"; shift || true
FROM="$ROOT/deploy/acp"
while [ $# -gt 0 ]; do
    case "$1" in
        --from) FROM="$2"; shift 2 ;;
        *) echo "usage: Scripts/acp-bridge-install.sh <folder> [--from <dir>]" >&2; exit 2 ;;
    esac
done
case "$DEST" in /*) ;; *) echo "usage: Scripts/acp-bridge-install.sh <absolute folder> [--from <dir>]" >&2; exit 2 ;; esac

command -v node >/dev/null 2>&1 || failed "node is not on PATH: the ACP bridge needs node 22 or later"
command -v npm >/dev/null 2>&1 || failed "npm is not on PATH: the ACP bridge cannot be installed"
MAJOR="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null)"
[ "${MAJOR:-0}" -ge 22 ] 2>/dev/null || failed "node $(node --version 2>/dev/null) is older than 22: the ACP bridge needs 22 or later"

# The lock names the pinned version with the pinned hash, or nothing is fetched.
SAID="$(python3 - "$FROM/package-lock.json" "$PACKAGE" <<'PY'
import json, sys
try:
    entry = json.load(open(sys.argv[1]))["packages"]["node_modules/" + sys.argv[2]]
    print(entry.get("version", ""), entry.get("integrity", ""))
except Exception as error:
    print("", "")
PY
)"
[ "$SAID" = "$VERSION $INTEGRITY" ] || failed "the lock in $FROM does not name $PACKAGE $VERSION with its pinned hash: refused, nothing was fetched"

STAGE="$DEST.new.$$"
rm -rf "$STAGE"
mkdir -p "$STAGE" || failed "$STAGE cannot be made"
trap 'rm -rf "$STAGE"' EXIT
cp "$FROM/package.json" "$FROM/package-lock.json" "$STAGE/"
# Every package of the lock checked against its own hash; no install script of theirs runs.
if ! (cd "$STAGE" && npm ci --omit=optional --ignore-scripts --no-audit --no-fund --loglevel=error > npm.log 2>&1); then
    tail -5 "$STAGE/npm.log" >&2
    failed "npm ci refused or failed: $PACKAGE was not installed"
fi
BRIDGE="$STAGE/node_modules/.bin/claude-agent-acp"
GOT="$(node "$BRIDGE" --version 2>/dev/null | tail -1)"
[ "$GOT" = "$VERSION" ] || failed "the bridge installed says «$GOT», not $VERSION: not kept"
rm -f "$STAGE/npm.log"
rm -rf "$DEST.old"
[ -e "$DEST" ] && mv "$DEST" "$DEST.old"
mv "$STAGE" "$DEST" || { [ -e "$DEST.old" ] && mv "$DEST.old" "$DEST"; failed "$DEST could not be put in place"; }
rm -rf "$DEST.old"
trap - EXIT
printf '\033[32m✓\033[0m %s %s in %s\n' "$PACKAGE" "$VERSION" "$DEST"
