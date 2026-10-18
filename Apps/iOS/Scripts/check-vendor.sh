#!/bin/bash
#
# Gate: the app's terminal is the vendored SwiftTerm, and every change to it is
# written down (W3 of the mobile plan, §2.7).
#
# Vendor/SwiftTerm is upstream's code with a few local patches. A patch nobody
# wrote down is a change nobody will carry to the next upstream commit, and a
# project that quietly takes upstream from the network again ships code that is
# not the code read here. This says:
#
#   1. project.yml takes SwiftTerm from Vendor/SwiftTerm, and neither it nor the
#      app's Package.resolved names upstream's repository;
#   2. every `Vendored patch <n>` in the sources is listed as patch <n> in
#      Vendor/SwiftTerm/VENDORED.md, and every patch listed there is in the sources;
#   3. the commit VENDORED.md names is the one SwiftTermBuildInfo.swift reports;
#   4. the copy has none of the Mac's views (the Mac has its own copy): of Mac/,
#      only the accessibility service, which iOS compiles too.
#
#   Scripts/check-vendor.sh          the check
#   Scripts/check-vendor.sh --bite   the check against broken copies: red
#
# Exit: 0 green, 1 red. Runs anywhere with bash and python3.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

check() { # app-folder
    python3 -B - "$1" <<'PY'
import json, os, re, sys
app = sys.argv[1]
vendor = f"{app}/Vendor/SwiftTerm"
bad = 0
def red(text):
    global bad
    print(f"  {text}"); bad = 1

spec = open(f"{app}/project.yml").read()
block = re.search(r"^  SwiftTerm:\n((?:    .*\n)+)", spec, re.M)
if not block or not re.search(r"^    path: Vendor/SwiftTerm\s*$", block.group(1), re.M):
    red("project.yml does not take SwiftTerm from Vendor/SwiftTerm")
if "migueldeicaza/SwiftTerm" in spec:
    red("project.yml names upstream's repository")
pins = json.load(open(f"{app}/Package.resolved"))["pins"]
if any("swiftterm" in p["identity"].lower() for p in pins):
    red("the app's Package.resolved pins upstream SwiftTerm")

marked = set()
for root, _, files in os.walk(f"{vendor}/Sources"):
    for name in files:
        if name.endswith(".swift"):
            marked |= set(re.findall(r"Vendored patch (\d+)", open(os.path.join(root, name)).read()))
doc = open(f"{vendor}/VENDORED.md").read()
section = doc.split("## Local patches", 1)[1].split("\n## ", 1)[0] if "## Local patches" in doc else ""
listed = set(re.findall(r"^(\d+)\. ", section, re.M))
for n in sorted(marked - listed, key=int):
    red(f"Vendored patch {n} is in the sources and not in VENDORED.md")
for n in sorted(listed - marked, key=int):
    red(f"VENDORED.md lists patch {n}, which no source marks")

commit = re.search(r"\| Commit \| `([0-9a-f]{40})` \|", doc)
info = open(f"{vendor}/Sources/SwiftTerm/SwiftTermBuildInfo.swift").read()
reported = re.search(r'commit: String\? = "([0-9a-f]{40})"', info)
if not commit or not reported or commit.group(1) != reported.group(1):
    red(f"VENDORED.md names {commit and commit.group(1)}, SwiftTermBuildInfo.swift reports {reported and reported.group(1)}")
mac = f"{vendor}/Sources/SwiftTerm/Mac"
extra = sorted(set(os.listdir(mac)) - {"MacAccessibilityService.swift"}) if os.path.isdir(mac) else []
if extra:
    red(f"the copy has the Mac's views ({', '.join(extra)}): they are the Mac's copy")
sys.exit(bad)
PY
}

if [ "${1:-}" = "--bite" ]; then
    scratch="$(mktemp -d /tmp/lbprobe-app-vendor.XXXXXX)"
    trap 'rm -rf "$scratch"' EXIT
    bite() { # what, then a command run in the copy
        local what="$1"; shift
        rm -rf "$scratch/a"; mkdir -p "$scratch/a"
        cp "$HERE/project.yml" "$HERE/Package.resolved" "$scratch/a/"
        mkdir -p "$scratch/a/Vendor" && cp -R "$HERE/Vendor/SwiftTerm" "$scratch/a/Vendor/SwiftTerm"
        (cd "$scratch/a" && eval "$*")
        if check "$scratch/a" >/dev/null; then
            echo "check-vendor --bite: $what passed - THE GATE DOES NOT BITE"; exit 1
        fi
        echo "check-vendor --bite: $what is red, as it must be"
    }
    check "$HERE" >/dev/null || { echo "check-vendor --bite: the real tree is red already"; exit 1; }
    bite "SwiftTerm fetched from upstream again" \
        "perl -0pi -e 's|    path: Vendor/SwiftTerm|    url: https://github.com/migueldeicaza/SwiftTerm\n    revision: 2dad6a1e516f755bed77cf9bbd09455062f54758|' project.yml"
    bite "a patch in the sources that VENDORED.md does not list" \
        "printf '// Vendored patch 9: unwritten\n' >> Vendor/SwiftTerm/Sources/SwiftTerm/Buffer.swift"
    bite "VENDORED.md naming another commit than the sources'" \
        "perl -pi -e 's/2dad6a1e516f755bed77cf9bbd09455062f54758/1111111111111111111111111111111111111111/' Vendor/SwiftTerm/VENDORED.md"
    exit 0
fi

if check "$HERE"; then
    echo "check-vendor: the terminal is the vendored SwiftTerm, every patch written down"
    exit 0
fi
echo "check-vendor: the vendored SwiftTerm has drifted from what VENDORED.md says (above)"
exit 1
