#!/bin/bash
#
# Gate: the app takes the repository's own Core and NodeLink, at the
# repository's own pins.
#
# CorePackage/Package.swift exists only because SwiftPM refuses the root
# manifest beside upstream SwiftTerm (two targets named `SwiftTerm`). That makes
# two places that say which ssh stack the app is built on, and two places drift.
# This says they have not:
#
#   1. CorePackage/Sources/LampBoardCore and .../LampBoardNodeLink are symbolic
#      links to the repository's Sources/ folders, not copies;
#   2. every `.package(url: …)` line of CorePackage/Package.swift is, word for
#      word, one of the root manifest's;
#   3. every pin of the root Package.resolved is in the app's Package.resolved
#      at the same revision (the app adds SwiftTerm and what it needs, nothing
#      else changes).
#
#   Scripts/check-core-package.sh          the check
#   Scripts/check-core-package.sh --bite   the check against broken copies: red
#
# Exit: 0 green, 1 red. Runs anywhere with bash and python3.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"

check() { # app-folder root-folder
    local app="$1" root="$2" status=0 name target
    for name in LampBoardCore LampBoardNodeLink; do
        if [ ! -L "$app/CorePackage/Sources/$name" ]; then
            echo "  CorePackage/Sources/$name is not a symbolic link"; status=1; continue
        fi
        target="$(cd "$app/CorePackage/Sources/$name" 2>/dev/null && pwd -P)"
        if [ "$target" != "$(cd "$root/Sources/$name" && pwd -P)" ]; then
            echo "  CorePackage/Sources/$name does not lead to the repository's Sources/$name"; status=1
        fi
    done
    python3 -B - "$app" "$root" <<'EOF' || status=1
import json, re, sys
app, root = sys.argv[1], sys.argv[2]
pattern = re.compile(r'^\s*\.package\(url:.*$', re.M)
mine = [line.strip() for line in pattern.findall(open(f"{app}/CorePackage/Package.swift").read())]
theirs = {line.strip() for line in pattern.findall(open(f"{root}/Package.swift").read())}
bad = 0
if not mine:
    print("  CorePackage/Package.swift declares no package"); bad = 1
for line in mine:
    if line not in theirs:
        print(f"  CorePackage/Package.swift says what the root manifest does not: {line}"); bad = 1
def pins(path):
    return {p["identity"]: p["state"] for p in json.load(open(path))["pins"]}
app_pins, root_pins = pins(f"{app}/Package.resolved"), pins(f"{root}/Package.resolved")
for identity, state in root_pins.items():
    if app_pins.get(identity) != state:
        print(f"  {identity}: the app resolves {app_pins.get(identity)}, the repository pins {state}"); bad = 1
sys.exit(bad)
EOF
    return $status
}

if [ "${1:-}" = "--bite" ]; then
    scratch="$(mktemp -d /tmp/lbprobe-app-core.XXXXXX)"
    trap 'rm -rf "$scratch"' EXIT
    bite() { # what, then a command run in the copy
        local what="$1"; shift
        rm -rf "$scratch/r"; mkdir -p "$scratch/r/Apps"
        cp "$ROOT/Package.swift" "$ROOT/Package.resolved" "$scratch/r/"
        cp -R "$ROOT/Sources" "$scratch/r/Sources"
        cp -R "$HERE" "$scratch/r/Apps/iOS"
        rm -rf "$scratch/r/Apps/iOS/build" "$scratch/r/Apps/iOS/LampBoardMobile.xcodeproj"
        (cd "$scratch/r" && eval "$*")
        if check "$scratch/r/Apps/iOS" "$scratch/r" >/dev/null; then
            echo "check-core-package --bite: $what passed - THE GATE DOES NOT BITE"; exit 1
        fi
        echo "check-core-package --bite: $what is red, as it must be"
    }
    check "$HERE" "$ROOT" >/dev/null || { echo "check-core-package --bite: the real tree is red already"; exit 1; }
    bite "a copy of the Core instead of the link" \
        'rm Apps/iOS/CorePackage/Sources/LampBoardCore && cp -R Sources/LampBoardCore Apps/iOS/CorePackage/Sources/'
    bite "Citadel at another revision in the app's manifest" \
        "perl -pi -e 's/ae8562f895de06ccb86fdb1cbb65fd99c8976e12/0000000000000000000000000000000000000000/' Apps/iOS/CorePackage/Package.swift"
    bite "swift-nio resolved at another version for the app" \
        "perl -0pi -e 's/(\"identity\" : \"swift-nio\",.*?\"version\" : \")2\.104\.0/\${1}2.105.0/s' Apps/iOS/Package.resolved"
    exit 0
fi

if check "$HERE" "$ROOT"; then
    echo "check-core-package: the app builds on the repository's Core and NodeLink, at the repository's pins"
    exit 0
fi
echo "check-core-package: the app's Core package has drifted from the repository's (above)"
exit 1
