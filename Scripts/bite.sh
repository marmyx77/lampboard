#!/bin/bash
#
# Breaks this repository on purpose, and fails if the checks do not notice.
#
# WHY THIS EXISTS
# A check nobody has ever seen fail is not a check. `Scripts/check-docs.sh` had
# eight of them and one had never, in its whole life, examined a single file: the
# guard against leaking a real home directory into a public repository was
# written with a regular-expression lookahead that `/usr/bin/grep -E` rejects, so
# every run swallowed the error and printed a tick. It was green for weeks, and
# there was a real name in `Contracts/golden/hooks.jsonl` the whole time.
#
# Nothing about that failure was visible from the outside. The only way to tell a
# working guard from a broken one is to commit the violation it claims to catch
# and watch what happens. That is what this script does, once per guard.
#
# HOW IT WORKS
# Every attack copies the files it is about to damage, applies a mutation, runs
# the real gate, and restores what it touched — pass or fail, including on
# Ctrl-C. Three things have to hold for a bite to count:
#
#   1. the mutation actually changed something. A mutation that no longer applies
#      is a bite that quietly stopped testing anything, so it is a failure here;
#   2. the gate exited non-zero;
#   3. it said why, in the words this attack expects. "Something went red" is not
#      a proof — the gate could have tripped over an unrelated problem.
#
# WHAT IT DOES NOT DO
# It does not commit, push, or fix anything, and it refuses to leave the tree
# modified. If it is interrupted at the wrong moment, `git status` is the check.
#
# USAGE
#   ./Scripts/bite.sh            everything
#   ./Scripts/bite.sh --docs     only the documentation gates (a few seconds)
#   ./Scripts/bite.sh --swift    only the test instrument (needs a build)
#   ./Scripts/bite.sh --ios      only the Core's iOS build (needs Xcode)
#   ./Scripts/bite.sh --linux    only the Core's Linux build (needs docker)
#   ./Scripts/bite.sh --nodelink only NodeLink over ssh (needs docker)
#   ./Scripts/bite.sh --lampd    only lampd on a fake node and its watchdog
#                                (needs docker, and systemd --user for the watchdog)
#   ./Scripts/bite.sh --tee      only lampd holding the hooks' port in tee (needs docker)
#   ./Scripts/bite.sh --links    only what the Mac app links (needs a Mac)
#   ./Scripts/bite.sh --pins     only the pins of the packages (needs swift)
#   ./Scripts/bite.sh --parity   only the Mac app's parity with lampd (needs a Mac)
#   ./Scripts/bite.sh --nothing  no attack at all: what a part that has none here says
#   ./Scripts/bite.sh --macsource only the Mac as a source for the phone (a Mac,
#                                or docker)
#   ./Scripts/bite.sh <part> --shard i/n   only the i-th of every n attacks of that part,
#                                counted in order: n copies of the tree, each with its own
#                                LAMPBOARD_LAMPD_GATE_CACHE, run the part in parallel
#
# lampd's attacks name the suite that catches them (`suites` before the attack): the gate
# runs only those, and an attack whose suites do not hold its words is «miswired», at once.
#
# EXIT CODES
#   0  every violation committed was caught, and at least one was committed
#   1  a guard did not notice the violation it exists for
#   2  there is no such part
#   3  nothing was attacked on this machine: nothing was proven

set -uo pipefail   # deliberately not -e: half of what runs here is meant to fail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

WHAT="${1:-all}"
case "$WHAT" in
    all|--docs|--swift|--ios|--linux|--nodelink|--lampd|--tee|--links|--pins|--parity|--macsource|--nothing) ;;
    *) printf 'bite.sh has no part %s\n' "$WHAT" >&2; exit 2 ;;
esac
SHARD_I=1 SHARD_N=1
if [ "${2:-}" = "--shard" ]; then
    [[ "${3:-}" =~ ^([0-9]+)/([0-9]+)$ ]] && [ "${BASH_REMATCH[1]}" -ge 1 ] && [ "${BASH_REMATCH[1]}" -le "${BASH_REMATCH[2]}" ] \
        || { printf 'bite.sh: --shard takes i/n, 1 <= i <= n\n' >&2; exit 2; }
    SHARD_I="${BASH_REMATCH[1]}" SHARD_N="${BASH_REMATCH[2]}"
elif [ -n "${2:-}" ]; then
    printf 'bite.sh: %s is not understood after the part\n' "$2" >&2; exit 2
fi
ATTACKS=0
WORK="$(mktemp -d)"
PROTECTED=()

# What the tree looked like before any damage. Compared again at the end: this
# script must give back exactly what it borrowed.
TREE_BEFORE="$(git status --porcelain)"

BITES=0
BLUNT=0
SKIPPED=0

bit()   { BITES=$((BITES+1)); printf '  \033[32m✓\033[0m %s\n' "$1"; }
skipped() { SKIPPED=$((SKIPPED+1)); printf '  %s\n' "$1"; }
blunt() { BLUNT=$((BLUNT+1)); printf '  \033[31m✗\033[0m %s\n' "$1"
          printf '      \033[31m%s\033[0m\n' "$2"; }

# A gate in check-docs.sh. The titles have to match its `head_` lines exactly:
# check-docs.sh compares the two lists and reports any gate with no bite, so a
# rule cannot be added here or there without the other noticing.
gate()    { printf '\n\033[1m%s\033[0m\n' "$1"; }
# Everything that is proven here but is not a documentation gate.
chapter() { printf '\n\033[1m%s\033[0m\n' "$1"; }

protect() {
    # Adds to the list rather than replacing it. Written the other way, two
    # `protect` lines before one `attack` left only the last file restored, and
    # the mutation walked out of the run with the tree still damaged — found
    # exactly that way. `restore` empties the list after every attack, so
    # nothing accumulates between them.
    PROTECTED+=("$@")
    local file
    for file in "$@"; do
        mkdir -p "$WORK/$(dirname "$file")"
        cp "$file" "$WORK/$file"
    done
}

restore() {
    local file
    for file in ${PROTECTED[@]+"${PROTECTED[@]}"}; do
        [ -f "$WORK/$file" ] && cp "$WORK/$file" "$file"
    done
    PROTECTED=()
    CATCHERS=()
}

# Whether this attack is this shard's: the attacks are counted in order, one in n is.
# One that is not reads its mutation away and leaves the tree as it was.
mine() {
    ATTACKS=$((ATTACKS+1))
    [ $(( (ATTACKS - 1) % SHARD_N + 1 )) -eq "$SHARD_I" ] && return 0
    cat > /dev/null
    restore
    return 1
}

# The suites of lampd's own that catch the next attack, by name; `--gate` where the gate's
# other checks catch it (over ssh, the routes, the port), so no suite runs. Cleared like
# the protected files after each attack.
CATCHERS=()
suites() { CATCHERS=("$@"); }

# Whether the next lampd attack is wired: its words are in the sources of the suites it
# names (or, for an assertion's own words, «expected …, got …», a literal part of them),
# or with `--gate` in the gate's other checks. A wrong name is a false green, so it is red.
WIRED_PY=$(cat <<'PY'
import glob, os, re, sys
def unswift(s): return s.replace('\\"', '"').replace("\\\\", "\\")
def witnesses(words):
    # «› case»: the runner's list of what failed, never a passing case's tick.
    out = [words] + ([words[2:]] if words.startswith("› ") else [])
    for part in re.split(r'expected |, got |Optional\(|\)$', words):
        part = part.strip(" :")
        if len(part) >= 12 and part != words: out.append(part)
    return out
def read(f): return unswift(open(f, errors="replace").read())
words, names = sys.argv[1], sys.argv[2:]
if names == ["--gate"]:
    places = ["Scripts/test-lampd.sh", "Scripts/check-lampd-routes.sh", "Sources/NodeLinkCheck", "Sources/N1Reader",
              "Sources/ProtocolConformance", "Tests/NodeFixture"]
    files = [f for p in places for f in ([p] if os.path.isfile(p) else glob.glob(p + "/**/*", recursive=True)) if os.path.isfile(f)]
    sys.exit(0 if any(w in read(f) for f in files for w in witnesses(words)) else 1)
files = {f: read(f) for f in glob.glob("Sources/LampDTests/**/*.swift", recursive=True)}
owner = re.compile(r'^(?:enum|extension|struct)\s+(\w+)', re.M)
types, where = {}, {}
for f, text in files.items():
    for m in owner.finditer(text): types.setdefault(m.group(1), set()).add(f)
# A suite's source: its file, and every file of the type it is declared in (its extensions).
for f, text in files.items():
    for m in re.finditer(r'TestSuite\(\s*"((?:[^"\\]|\\.)*)"', text):
        before = owner.findall(text[:m.start()])
        where.setdefault(m.group(1), set()).update({f} | (types.get(before[-1], set()) if before else set()))
ok = bool(names) and all(any(w in files[f] for f in where.get(n, ()) for w in witnesses(words)) for n in names)
sys.exit(0 if ok else 1)
PY
)
wired() { python3 -c "$WIRED_PY" "$@"; }

trap 'restore; rm -f Apps/iOS/Sources/Views/Actions/BrandNewPage.swift; rm -rf "$WORK"' EXIT
# Stopped, it ends: the files are put back on the way out and nothing more runs on a tree
# without its $WORK (it went on once and reported reds that were not, 30 November 2026).
trap 'exit 130' INT; trap 'exit 143' TERM

# What the protected files look like right now, so that a mutation which no
# longer applies is caught instead of silently proving nothing.
fingerprint() {
    local file
    for file in ${PROTECTED[@]+"${PROTECTED[@]}"}; do
        shasum "$file" 2>/dev/null || echo "absent $file"
    done | shasum | cut -d' ' -f1
}

# Whether a red run said the words: never on a passing line, a case's tick (✓), where a case's
# name is printed too. A gate red for another reason, with the expected case passing, is no bite
# (bite.sh --swift on aabfbd18 counted 119 such by their names while one case failed elsewhere).
#
# The last grep reads to the end, never -q: under pipefail a -q that stops at the first match
# kills the grep before it (SIGPIPE, 141), and the words found are a miss. Every bite of the
# domain suite whose case printed before the last few lines was «never said» that way (3.0.94).
said() { LC_ALL=C tr -d '\033' < "$1" | LC_ALL=C grep -Ev '^[[:space:]]*(\[[0-9;]*m)?✓' | grep -F -- "$2" > /dev/null; }

# The judge is judged before anything is attacked: words on the first line of a long log are
# said. A said() that stops early fails here, at once, instead of turning every bite blunt.
{ printf 'the words\n'; seq 1 200000; } > "$WORK/said.log"
said "$WORK/said.log" "the words" || { printf 'bite.sh: said() does not find words at the top of a long log\n' >&2; exit 1; }

# Applies the mutation on stdin, runs the gate, and demands it turns red for the
# stated reason.
#   attack <description> <expected fragment of the gate's output>
attack() {
    local description="$1" expected="$2"
    local before after status log="$WORK/gate.log"
    mine || return

    before="$(fingerprint)"
    if ! python3 - ; then
        blunt "$description" "the mutation itself failed to run"
        restore
        return
    fi
    after="$(fingerprint)"

    if [ "$before" = "$after" ]; then
        blunt "$description" "the mutation no longer applies — this bite is stale, and has been proving nothing"
        restore
        return
    fi

    ./Scripts/check-docs.sh > "$log" 2>&1
    status=$?
    restore

    if [ "$status" -eq 0 ]; then
        blunt "$description" "check-docs.sh stayed green with the violation in place"
    elif ! said "$log" "$expected"; then
        blunt "$description" "it went red, but never said “${expected}” — it tripped over something else"
    else
        bit "$description"
    fi
}

# The same, for the companion mod: Claude Code's own reading of it must go red.
# Where there is no claude to ask it is skipped, and said.
#   attack_mod <description> <expected fragment>
attack_mod() {
    local description="$1" expected="$2" before status log="$WORK/mod.log"
    mine || return
    if ! command -v claude >/dev/null 2>&1 && [ ! -x "$HOME/.local/bin/claude" ]; then
        cat > /dev/null
        restore
        skipped "no claude here: \"$description\" is not attacked on this machine"
        return
    fi
    before="$(fingerprint)"
    if ! python3 - ; then blunt "$description" "the mutation itself failed to run"; restore; return; fi
    if [ "$before" = "$(fingerprint)" ]; then
        blunt "$description" "the mutation no longer applies — this bite is stale, and has been proving nothing"
        restore
        return
    fi
    ./Scripts/check-mod.sh > "$log" 2>&1
    status=$?
    restore
    if [ "$status" -eq 0 ]; then
        blunt "$description" "check-mod.sh stayed green with the module broken"
    elif ! said "$log" "$expected"; then
        blunt "$description" "it went red, but never said “${expected}”"
    else
        bit "$description"
    fi
}

# The same, for a mutation to the Swift sources: builds the domain suite, runs it,
# and demands a specific exit code.
#   attack_swift <description> <expected fragment> <expected exit code> [filter…]
# A red (1) runs only the cases that hold its words: by default a case or suite whose name
# holds the expected fragment, else the suites named after it; `*` is the whole suite. The
# whole suite for each of 158 mutations took hours (3600 s ran out a third of the way, 3.0.94).
# A filter that selects nothing exits 66, and that is said as a blunt bite, never a pass.
# The instrument's own attacks (70) need no filter: it proves itself before any case runs.
attack_swift() {
    local description="$1" expected="$2" wanted="$3"
    local before after status log="$WORK/suite.log"
    local filters=()
    if [ "$wanted" -eq 1 ]; then
        if [ $# -gt 3 ]; then filters=("${@:4}"); else filters=("$expected"); fi
        [ "${filters[0]}" = "*" ] && filters=()
    fi
    mine || return

    before="$(fingerprint)"
    if ! python3 - ; then
        blunt "$description" "the mutation itself failed to run"
        restore
        return
    fi
    after="$(fingerprint)"

    if [ "$before" = "$after" ]; then
        blunt "$description" "the mutation no longer applies — this bite is stale"
        restore
        return
    fi

    if ! swift build --product LampBoardTests > "$WORK/build.log" 2>&1; then
        blunt "$description" "the mutation does not compile, so it proves nothing"
        restore
        return
    fi

    .build/debug/LampBoardTests ${filters[@]+"${filters[@]}"} > "$log" 2>&1
    status=$?
    restore

    if [ "$status" -ne "$wanted" ]; then
        blunt "$description" "the suite exited $status, expected $wanted"
    elif ! said "$log" "$expected"; then
        blunt "$description" "it exited $status, but never said “${expected}”"
    else
        bit "$description"
    fi
}

# The same, for a gate that lives in a script of its own because it needs
# something a machine may not have: a container engine, the iOS SDK. Such a gate
# exits 3 where it cannot look, and then the attack is skipped and said, like
# the mod's where there is no claude.
#   attack_platform <gate script> <description> <expected fragment>
attack_platform() {
    local gate="$1" description="$2" expected="$3" before status log="$WORK/platform.log" only=""
    mine || return
    if [ "$gate" = "Scripts/test-lampd.sh" ]; then
        if ! wired "$expected" ${CATCHERS[@]+"${CATCHERS[@]}"}; then
            cat > /dev/null
            blunt "$description" "miswired: ${CATCHERS[*]:-no suite named} does not hold “${expected}”, so the run could never prove it"
            restore
            return
        fi
        [ "${CATCHERS[0]}" = "--gate" ] && only="-" || only="$(printf '%s\n' "${CATCHERS[@]}")"
    fi
    before="$(fingerprint)"
    if ! python3 - ; then blunt "$description" "the mutation itself failed to run"; restore; return; fi
    if [ "$before" = "$(fingerprint)" ]; then
        blunt "$description" "the mutation no longer applies — this bite is stale, and has been proving nothing"
        restore
        return
    fi
    LAMPD_SUITES="$only" "$gate" > "$log" 2>&1
    status=$?
    restore
    if [ "$status" -eq 3 ]; then
        skipped "$gate cannot look on this machine: \"$description\" is not attacked here"
    elif [ "$status" -eq 0 ]; then
        blunt "$description" "$gate stayed green with the violation in place"
    elif ! said "$log" "$expected"; then
        blunt "$description" "it went red, but never said “${expected}”"
    else
        bit "$description"
    fi
}

# ═════════════════════════════════════════════════════════════════════════════
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--docs" ]; then

gate "Figures in the code map"

protect docs/05-code-map.md
attack "a per-target line count that drifted" "says 9,999 lines" <<'PY'
import re
p = "docs/05-code-map.md"
# Whatever the number is today. A mutation that names it would need editing
# every time the figure legitimately moves, and a bite nobody maintains is a
# bite that quietly stops proving anything.
s = re.sub(r"(LampBoardCore/\s+)[\d,]+( lines)", r"\g<1>9,999\g<2>", open(p).read(), count=1)
open(p, "w").write(s)
PY

protect docs/05-code-map.md
attack "the table reworded so the search matches nothing" "expected at least 5 per-target rows" <<'PY'
p = "docs/05-code-map.md"
s = open(p).read().replace(" lines · ", " lines, ")
open(p, "w").write(s)
PY

gate "No surface uses a retired name"

# The phone's legend under its old name, written by hand where no suite reads.
protect Apps/iOS/Sources/Views/Lights/Strips.swift
attack "a name retired on the Mac back on the phone" '"Legend" is now "What the lights mean"' <<'PY'
p = "Apps/iOS/Sources/Views/Lights/Strips.swift"
s = open(p).read()
open(p, "w").write(s.replace(".navigationTitle(ActionName.legend.title)", '.navigationTitle("Legend")', 1))
PY

protect docs/guides/mac-and-node.md
attack "a guide that sends a person to a section by its old name" '"Other Macs" is now "Other machines"' <<'PY'
p = "docs/guides/mac-and-node.md"
s = open(p).read()
open(p, "w").write(s.replace("Settings › Other machines", "Settings › Other Macs", 1))
PY

gate "Every control of the team pages has a reader"

protect Sources/LampBoardApp/Hub/HubTeamPages.swift
attack "a control back on a key nothing reads" "binds a team's runs, which nothing reads" <<'PY'
p = "Sources/LampBoardApp/Hub/HubTeamPages.swift"
s = open(p).read()
open(p, "w").write(s.replace("HubKeptSettings(settings: r.settings, place: place)", 'Picker("", selection: role.settings.runs) {}', 1))
PY

# A page the check has never heard of, on the phone, with a control that writes a state
# nobody reads: found by what it is, not by its name.
protect Apps/iOS/Sources/Views/Actions/ProjectViews.swift
attack "a dead control in a file nobody listed" "BrandNewPage.swift:4 a control writes wakes, which nothing reads" <<'PY'
p = "Apps/iOS/Sources/Views/Actions/BrandNewPage.swift"
open(p, "w").write('import SwiftUI\n\nstruct BrandNewPage: View {\n    @State private var wakes = true\n'
                   '    var body: some View { Toggle("Wake my team at night", isOn: $wakes) }\n}\n')
p = "Apps/iOS/Sources/Views/Actions/ProjectViews.swift"
open(p, "a").write("\n")
PY
rm -f Apps/iOS/Sources/Views/Actions/BrandNewPage.swift

protect Sources/LampBoardCore/Teams/TeamFormat.swift
attack "the lock taken off a key nothing reads" "RoleSettings.runs is read by nothing an app may set, and its setter is open" <<'PY'
p = "Sources/LampBoardCore/Teams/TeamFormat.swift"
s = open(p).read()
open(p, "w").write(s.replace("public internal(set) var runs", "public var runs", 1))
PY

# The control stays, and the engine stops reading what it writes: the line is there, and never compiles.
protect Sources/LampDKit/ItemReach.swift
attack "the reader of a key gone from the engine" "Team.directorSession: its reader" <<'PY'
p = "Sources/LampDKit/ItemReach.swift"
s = open(p).read()
line = "        if let team = teams.projects[project], team.director == role, let session = team.directorSession { return current(session) }\n"
open(p, "w").write(s.replace(line, "#if false\n" + line + "#endif\n"))
PY

protect Sources/LampBoardCore/Teams/TeamStanding.swift
attack "what a control does on a Mac with no lampd, said nowhere" "what is said on a Mac (ThisMac.conversation) is drawn nowhere" <<'PY'
p = "Sources/LampBoardCore/Teams/TeamStanding.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard place == .lampd else { return ThisMac.conversation.sentence }", "", 1))
PY

gate "Code ported from Paperclip is credited"

protect Ported/PAPERCLIP.md
attack "a ported file left out of the registry" "is not listed in Ported/PAPERCLIP.md" <<'PY'
p = "Ported/PAPERCLIP.md"
s = open(p).read().replace("`Sources/LampBoardCore/Registro/SessionHandoff.swift`", "`(removed)`", 1)
open(p, "w").write(s)
PY

protect Ported/PAPERCLIP-LICENSE
attack "the licence of the ported code deleted" "Ported/PAPERCLIP-LICENSE is missing" <<'PY'
import os
os.remove("Ported/PAPERCLIP-LICENSE")
PY

protect Sources/LampBoardCore/Registro/QuotaReset.swift
attack "a Paperclip name left in the ported code" "carries Paperclip's own names" <<'PY'
p = "Sources/LampBoardCore/Registro/QuotaReset.swift"
open(p, "a").write("\nlet paperclipEnv = \"PAPERCLIP_API_URL\"\n")
PY

gate "What was taken from Paperclip is in the register"

protect Sources/LampBoardCore/Registro/RegistroDigest.swift
attack "a file that says it was ported, in no line" "says it comes from Paperclip and no line of the register names it" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroDigest.swift"
s = open(p).read()
open(p, "w").write("// Ported from Paperclip (github.com/paperclipai/paperclip), a file.\n" + s)
PY

protect Sources/LampBoardTests/EngineSuite.swift
attack "a case naming one of theirs that the register has not" "which is in no line of the register" <<'PY'
p = "Sources/LampBoardTests/EngineSuite.swift"
s = open(p).read()
i = s.index("        TestCase(")
open(p, "w").write(s[:i] + "        // theirs: server/src/x.test.ts › a describe › a case of theirs\n" + s[i:])
PY

protect Sources/LampBoardTests/EngineSuite.swift Ported/paperclip/register.jsonl
attack "a case ported and not said to be" "and the register does not say so" <<'PY'
import json
p = "Ported/paperclip/register.jsonl"
rows = [json.loads(r) for r in open(p)]
lines = {r["id"]: r for r in rows[1:]}
case = next(c for g in lines["E-W20"]["cases"] for c in g["of"])
file = lines["E-W20"]["cases"][0]["file"]
p = "Sources/LampBoardTests/EngineSuite.swift"
s = open(p).read()
i = s.index("        TestCase(")
open(p, "w").write(s[:i] + f"        // theirs: {file} › {case['title']}\n" + s[i:])
PY

protect Ported/paperclip/register.jsonl
attack "a symbol of ours renamed and the line not" "SessionHandoffs is gone" <<'PY'
import json
p = "Ported/paperclip/register.jsonl"
rows = [json.loads(r) for r in open(p)]
lines = {r["id"]: r for r in rows[1:]}
lines["E-S9"]["ours"][0]["symbol"] = "SessionHandoffs"
lines["E-S9"].pop("on", None)
open(p, "w").write("".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n" for r in rows))
PY

protect Ported/paperclip/register.jsonl
attack "a case of ours renamed and the line not" "a case nobody wrote is gone" <<'PY'
import json
p = "Ported/paperclip/register.jsonl"
rows = [json.loads(r) for r in open(p)]
line = next(r for r in rows[1:] if r["id"] == "T-B20")
line["cases"] = [{"file": "server/src/x.test.ts", "of": [{"title": "a case", "hash": "000000000000", "class": "P", "became": "same",
                  "ours": ["Sources/LampBoardTests/EngineSuite.swift › a case nobody wrote"]}]}]
open(p, "w").write("".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n" for r in rows))
PY

protect Ported/paperclip/register.jsonl
attack "a line taken away" "a line is gone or was added without the count" <<'PY'
import json
p = "Ported/paperclip/register.jsonl"
rows = [json.loads(r) for r in open(p)]
lines = {r["id"]: r for r in rows[1:]}
rows = [r for r in rows if r.get("id") != "T-R02"]
open(p, "w").write("".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n" for r in rows))
PY

protect Ported/paperclip/register.jsonl
attack "a disposition left empty" "a disposition is empty" <<'PY'
import json
p = "Ported/paperclip/register.jsonl"
rows = [json.loads(r) for r in open(p)]
lines = {r["id"]: r for r in rows[1:]}
lines["T-R02"]["cases"][0]["of"][0]["became"] = ""
open(p, "w").write("".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n" for r in rows))
PY

protect Ported/paperclip/register.jsonl
attack "a case refused with no word why" "not-ported, and no word says why" <<'PY'
import json
p = "Ported/paperclip/register.jsonl"
rows = [json.loads(r) for r in open(p)]
lines = {r["id"]: r for r in rows[1:]}
case = next(c for l in lines.values() for g in l["cases"] for c in g["of"] if c["became"] == "not-ported")
case.pop("why")
open(p, "w").write("".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n" for r in rows))
PY

protect Ported/paperclip/register.jsonl
attack "a behaviour refused with no word why" "and no word says why" <<'PY'
import json
p = "Ported/paperclip/register.jsonl"
rows = [json.loads(r) for r in open(p)]
lines = {r["id"]: r for r in rows[1:]}
lines["T-B20"].pop("why")
open(p, "w").write("".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n" for r in rows))
PY

protect Ported/paperclip/register.jsonl
attack "a line hooked to nothing of theirs" "hooked to nothing of theirs" <<'PY'
import json
p = "Ported/paperclip/register.jsonl"
rows = [json.loads(r) for r in open(p)]
lines = {r["id"]: r for r in rows[1:]}
lines["T-L01"]["theirs"] = []
open(p, "w").write("".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n" for r in rows))
PY

protect Ported/paperclip/register.jsonl
attack "a hook with no hash" "has no hash" <<'PY'
import json
p = "Ported/paperclip/register.jsonl"
rows = [json.loads(r) for r in open(p)]
lines = {r["id"]: r for r in rows[1:]}
lines["T-L01"]["theirs"][0].pop("hash")
open(p, "w").write("".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n" for r in rows))
PY

protect Ported/paperclip/register.jsonl
attack "a row delivered with nothing of ours" "no symbol and no case of ours is named" <<'PY'
import json
p = "Ported/paperclip/register.jsonl"
rows = [json.loads(r) for r in open(p)]
lines = {r["id"]: r for r in rows[1:]}
line = lines["T-R22"]
line.update(state="delivered", how="ported", ours=[])
open(p, "w").write("".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n" for r in rows))
PY

protect Ported/paperclip/register.jsonl
attack "a lane that arrived and a mark left behind" "run Scripts/paperclip-register.py arrived" <<'PY'
import json
p = "Ported/paperclip/register.jsonl"
rows = [json.loads(r) for r in open(p)]
lines = {r["id"]: r for r in rows[1:]}
lines["E-S9"]["on"] = rows[0]["lanes"][:1]
lines["E-S9"]["ours"] = [o for o in lines["E-S9"]["ours"] if o["symbol"] == "SessionHandoff"]
for g in lines["E-S9"]["cases"]:
    for c in g["of"]:
        c["ours"] = []
        c["became"] = "unknown"
open(p, "w").write("".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n" for r in rows))
PY

protect Ported/paperclip/register.jsonl
attack "a line that waits for a lane nobody lists" "does not list as a lane still out" <<'PY'
import json
p = "Ported/paperclip/register.jsonl"
rows = [json.loads(r) for r in open(p)]
lines = {r["id"]: r for r in rows[1:]}
lines["T-R02"]["on"] = ["p-nowhere"]
open(p, "w").write("".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n" for r in rows))
PY

protect Sources/LampBoardCore/Registro/RegistroDigest.swift
attack "code that speaks of a behaviour with no line" "which has no line in the register" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroDigest.swift"
open(p, "a").write("\n// The rule of E-Z9.\n")
PY

protect Ported/PAPERCLIP.md
attack "the table of the ported files changed by hand" "is not what the register says" <<'PY'
p = "Ported/PAPERCLIP.md"
s = open(p).read()
open(p, "w").write(s.replace("| E-F7 |", "| E-F8 |", 1))
PY

protect Ported/paperclip/register.jsonl
attack "a register that cannot be read" "cannot be read" <<'PY'
p = "Ported/paperclip/register.jsonl"
open(p, "a").write("{not json\n")
PY

gate "Nothing in the repository is written in Italian"

protect docs/07-traps.md
attack "a sentence in the language the project is thought in" "reads as Italian" <<'PY'
# The rule is inflexible, so it gets a gate; and a gate nobody has watched turn
# red is a rule nobody is keeping.
#
# The sentence is assembled from the gate's own list rather than written out.
# Twice for the price of once: this file stays English, so it does not trip the
# very check it is proving, and an attack built from the list cannot drift out of
# step with what the list actually holds.
words = [
    line.strip() for line in open("Scripts/italian-words.txt", encoding="utf-8")
    if line.strip() and not line.startswith("#")
]
p = "docs/07-traps.md"
s = open(p).read()
open(p, "w").write(s + "\n\n" + " ".join(words[:6]) + ".\n")
PY

protect Scripts/italian-words.txt
attack "the word list emptied, so the check would pass on anything" "would pass on anything" <<'PY'
# The list is the one file the gate skips, which makes it the one place where
# blinding the gate costs nothing and shows nowhere. An empty list is not a
# repository free of Italian; it is a check that has stopped asking.
p = "Scripts/italian-words.txt"
open(p, "w").write("# emptied\n")
PY

gate "No private names in tracked files"

protect docs/07-traps.md Scripts/private-names.sha256
attack "a private name planted in a document" "carries a private name" <<'PY'
# The words this gate forbids are nowhere in the repository, this file included,
# so the attack cannot spell one out. Where the private list is at hand
# (`LAMPBOARD_PRIVATE_NAMES`, the file `Scripts/private-names-update.sh` reads),
# its first word is planted: the real thing, against the real fingerprints.
# Anywhere else a word nobody owns is made private for this run only — its
# fingerprint added to the protected file, which is put back afterwards — so the
# bite proves the same path on every machine and never needs the secret.
import hashlib, os, re
prints = "Scripts/private-names.sha256"
source = os.environ.get("LAMPBOARD_PRIVATE_NAMES", "")
word = None
if source and os.path.isfile(source):
    for raw in open(source, encoding="utf-8"):
        candidate = raw.split("#", 1)[0].strip()
        if candidate:
            word = candidate
            break
if word is None:
    text = open(prints).read()
    salt = re.search(r"^# salt: (.+)$", text, re.M).group(1).strip()
    word = "zq" + "planted" + "name"
    digest = hashlib.sha256((salt + word).encode()).hexdigest()
    open(prints, "a").write(digest + "\n")
p = "docs/07-traps.md"
open(p, "a").write(f"\n<!-- planted by bite.sh: the {word.capitalize()} machine -->\n")
PY

protect Scripts/private-names.sha256
attack "the fingerprints emptied, so the check would pass on anything" "fingerprints or the tracked files could not be read - nothing was examined" <<'PY'
# Emptied, the file still parses and the gate still prints a tick for every file
# it reads: a repository with nothing to hide and a gate with nothing to look for
# are the same green. It has to say it looked at nothing.
p = "Scripts/private-names.sha256"
open(p, "w").write("# emptied\n")
PY

gate "Links between documents"

protect README.md
attack "a link that points nowhere" "no such file" <<'PY'
p = "README.md"
s = open(p).read().replace("(docs/07-traps.md)", "(docs/07-trapdoors.md)")
open(p, "w").write(s)
PY

protect Contracts/assumptions.md
attack "a guarded document that quietly disappeared" "no longer exists" <<'PY'
import os
os.remove("Contracts/assumptions.md")
PY

gate "Figures stated outside the code map"

protect docs/08-gates.md
attack "the register of the gates, stating a suite nobody runs" "says 999 cases" <<'PY'
# The blind spot a third audit found: this file said 630 domain cases and 88
# end-to-end while the suites ran 674 and 95, and the check that compares
# figures passed and printed that they agreed everywhere they are stated. The
# document describing what is guarded was the one thing not guarded.
import re
p = "docs/08-gates.md"
s = re.sub(r"\(\d+ cases\)", "(999 cases)", open(p).read(), count=1)
open(p, "w").write(s)
PY

protect README.md
attack "a test count that drifted outside the code map" "says 999 cases" <<'PY'
import re
p = "README.md"
s = re.sub(r"\d+ domain tests", "999 domain tests", open(p).read(), count=1)
open(p, "w").write(s)
PY

protect README.md
attack "the sentence reworded so the count is no longer stated" "expected 1 statement(s)" <<'PY'
import re
p = "README.md"
s = re.sub(r"\d+ domain tests", "the full domain suite", open(p).read())
open(p, "w").write(s)
PY

gate "The status table says how the project stands now"

protect WORKLOG.md
attack "a figure in the status table that no longer holds" "the table says 242 domain tests" <<'PY'
import re
p = "WORKLOG.md"
s = re.sub(r"(\| Domain tests \| \*\*)\d+", r"\g<1>242", open(p).read(), count=1)
open(p, "w").write(s)
PY

protect WORKLOG.md
attack "the status table renamed out of reach" "no status table any more" <<'PY'
p = "WORKLOG.md"
s = open(p).read().replace("## How the project stands now", "## Where things stand")
open(p, "w").write(s)
PY

gate "No personal paths or private addresses in tracked files"

protect docs/07-traps.md
attack "a real home directory committed to the tree" "notarealperson" <<'PY'
p = "docs/07-traps.md"
# Assembled rather than written out: this file is scanned by the very guard it
# is testing, and the alternative — an exemption for it — is exactly the kind of
# list that grows quietly until it is hiding a real leak.
planted = "/Users/" + "notarealperson/Development/thing"
s = open(p).read() + f"\n<!-- planted by bite.sh: {planted} -->\n"
open(p, "w").write(s)
PY

protect docs/07-traps.md
attack "a private VPN address committed to the tree" "101.5.7" <<'PY'
p = "docs/07-traps.md"
planted = "100." + "101.5.7"
s = open(p).read() + f"\n<!-- planted by bite.sh: {planted} -->\n"
open(p, "w").write(s)
PY

# The one that matters most: not "does the guard catch a violation", but "does
# the guard notice that it has stopped being able to catch anything". This is
# exactly how it failed for real, and no amount of planting fake leaks would
# have found it.
protect Scripts/check-docs.sh
attack "the guard blinded, and announcing it" "THE GUARD ITSELF IS BROKEN" <<'PY'
p = "Scripts/check-docs.sh"
s = open(p).read().replace(
    'HOME = re.compile(r"/(?:Users|home)/([A-Za-z0-9][A-Za-z0-9._-]*)")',
    'HOME = re.compile(r"/(?:Users|home)/(nobody-is-called-this)")',
)
open(p, "w").write(s)
PY

gate "The contract knows which events we register"

protect Contracts/required-fields.json
attack "an event the code registers and the contract forgot" "absent from the spec" <<'PY'
p = "Contracts/required-fields.json"
s = open(p).read().replace('"PostToolUse"', '"PostToolUsage"')
open(p, "w").write(s)
PY

protect docs/02-claude-code.md
attack "prose left behind on the old count" 'events", there are' <<'PY'
import re
p = "docs/02-claude-code.md"
text = open(p).read()
spelled = re.search(r"The (\w+) events lampboard registers", text).group(1)
# Any word but the right one; which wrong word it is does not matter.
wrong = "eight" if spelled != "eight" else "seven"
s = text.replace(f"The {spelled} events lampboard registers", f"The {wrong} events lampboard registers")
open(p, "w").write(s)
PY

protect docs/02-claude-code.md docs/05-code-map.md
attack "every statement of the count reworded away" "no document states how many events are registered" <<'PY'
for p, old, new in [
    ("docs/02-claude-code.md", "events lampboard registers", "hook events wired up here"),
    ("docs/05-code-map.md", "events registered by default", "hooks wired up by default"),
]:
    s = open(p).read().replace(old, new)
    open(p, "w").write(s)
PY

gate "Test suites are registered"

protect Sources/LampBoardTests/main.swift
attack "a suite that exists and is never run" "is defined but never registered" <<'PY'
p = "Sources/LampBoardTests/main.swift"
s = open(p).read().replace("    PathNormalizerSuite.suite,\n", "")
open(p, "w").write(s)
PY

gate "Only Presence brings LampBoard in front"

protect Sources/LampBoardApp/Runtime/SessionNotifier.swift
attack "a notification that brings LampBoard in front" "brings LampBoard in front by itself" <<'PY'
p = "Sources/LampBoardApp/Runtime/SessionNotifier.swift"
s = open(p).read()
open(p, "w").write(s.replace("    private func react(to state: TrafficLightState) {\n",
                             "    private func react(to state: TrafficLightState) {\n        NSApp.activate(ignoringOtherApps: true)\n", 1))
PY

protect Sources/LampBoardApp/App/Presence.swift
attack "the calls renamed so the search matches nothing" "this check went blind" <<'PY'
p = "Sources/LampBoardApp/App/Presence.swift"
s = open(p).read()
open(p, "w").write(s.replace("NSApp.", "shared.").replace("NSApplication.shared.", "shared."))
PY

gate "No run takes its grants from the project's folder"

protect Sources/LampDKit/TeamWaker+Director.swift
attack "a run that takes its cap from the project's folder" "reads the team's folder where work is run" <<'PY'
p = "Sources/LampDKit/TeamWaker+Director.swift"
s = open(p).read()
open(p, "w").write(s.replace("tokenBudget: team.tokens,", "tokenBudget: TeamFolder.check(folder: folder).team?.role(director)?.settings.tokens,", 1))
PY

protect Sources/LampDKit/TeamCommand.swift
attack "a file that may read the folder taking a permission from it" "takes a grant from the team's folder" <<'PY'
p = "Sources/LampDKit/TeamCommand.swift"
s = open(p).read()
open(p, "w").write(s + "\nfunc granted(_ role: TeamRole) -> Bool { role.settings.permissions == .skip }\n")
PY

# Every reader, in subfolders too: check-docs looks through them all (Roles/, Routines/…).
protect $(find Sources/LampDKit Sources/LampD Sources/LampBoardCore/Registro -name '*.swift')
attack "the readers renamed so the search matches nothing" "this check went blind" <<'PY'
import glob
for p in glob.glob("Sources/LampDKit/**/*.swift", recursive=True) + glob.glob("Sources/LampD/**/*.swift", recursive=True) \
        + glob.glob("Sources/LampBoardCore/Registro/**/*.swift", recursive=True):
    s = before = open(p).read()
    for name in ("TeamFolder", "TeamFormat", "TeamPackage", "TeamRole", "RoleSettings", "Frontmatter", "YamlReader", "TEAM.md", "AGENTS.md", "lampboard.yaml"):
        s = s.replace(name, "Renamed")
    if s != before: open(p, "w").write(s)
PY

gate "Every file is on the map"

protect docs/05-code-map.md
attack "a shipped file that the map stopped mentioning" "is in the tree and not on the map" <<'PY'
p = "docs/05-code-map.md"
s = open(p).read()
# The row that names it, and the name wherever else it appears: the check accepts
# either the file name or the type, so a bite has to remove both or prove nothing.
s = s.replace("| `FinderReveal.swift` | 28 | opens a Finder window **inside** the folder, not on it (D33) |\n", "")
s = s.replace("FinderReveal", "TheFolderOpener")
open(p, "w").write(s)
PY

protect docs/05-code-map.md
attack "a script nobody wrote a line about" "is not in the map's script table" <<'PY'
p = "docs/05-code-map.md"
s = open(p).read().replace("`Scripts/measure-compaction.py`", "`Scripts/measure-compaction-py`")
open(p, "w").write(s)
PY

protect docs/05-code-map.md
attack "vendored code the map stopped mentioning" "is vendored and not on the map" <<'PY'
p = "docs/05-code-map.md"
s = open(p).read().replace("Vendor/SwiftTerm", "Vendor/SomeTerminal")
open(p, "w").write(s)
PY

gate "The mutation count in the documents is the one bite.sh runs"

protect docs/08-gates.md
attack "a mutation count that drifted out of step" "mutations, bite.sh commits" <<'PY'
import re
# The number is read and replaced with a different one, never named. A bite that
# spelled out today's count would have to be edited the next time a gate is
# added, and a bite that needs maintaining is a bite that gets deleted.
p = "docs/08-gates.md"
s = open(p).read()
said = re.search(r"commits ([a-z]+(?:[- ][a-z]+)*?) violations", s).group(1)
other = "ninety-nine" if said != "ninety-nine" else "ninety-eight"
open(p, "w").write(s.replace(f"commits {said} violations", f"commits {other} violations", 1))
PY

protect docs/08-gates.md docs/06-working-here.md docs/05-code-map.md
attack "every sentence stating the count reworded away" "no document states how many mutations" <<'PY'
import re
# Blinding the check costs nothing and shows nowhere. This repository has already
# had one guard that was green because it could not run.
for p in ("docs/08-gates.md", "docs/06-working-here.md", "docs/05-code-map.md"):
    s = open(p).read()
    s = re.sub(r"commits ([a-z]+(?:[- ][a-z]+)*?) violations", r"commits violations", s)
    s = re.sub(r"demands ([a-z]+(?:[- ][a-z]+)*?) catches", r"demands catches", s)
    open(p, "w").write(s)
PY

gate "Every gate here can be shown to bite"

protect Scripts/check-docs.sh
attack "a gate added without anything that proves it works" "has no mutation in bite.sh" <<'PY'
p = "Scripts/check-docs.sh"
s = open(p).read().replace(
    'printf \'\\n%s\\n\' "────',
    'head_ "A gate nobody has ever proven"\nprintf \'\\n%s\\n\' "────',
    1,
)
open(p, "w").write(s)
PY

fi

# ═════════════════════════════════════════════════════════════════════════════
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--swift" ]; then

chapter "The test instrument"

# The attack that worked. Neutralising one guard clause in the assertion library
# made 497 tests report success while verifying nothing at all — and there was
# nothing in the project that would have said so.
protect Sources/TestKit/Assertions.swift
attack_swift "an assertion that has stopped asserting" "THE INSTRUMENT IS BLUNT" 70 <<'PY'
p = "Sources/TestKit/Assertions.swift"
s = open(p).read().replace(
    "        guard !condition else { return }\n",
    "        if true { return }\n        guard !condition else { return }\n",
    1,
)
open(p, "w").write(s)
PY

protect Sources/TestKit/Assertions.swift
attack_swift "a collector that quietly drops what it is given" "THE INSTRUMENT IS BLUNT" 70 <<'PY'
p = "Sources/TestKit/Assertions.swift"
s = open(p).read().replace(
    '        collected.append("\\(name):\\(line) — \\(message)")',
    "        _ = (name, line, message)",
    1,
)
open(p, "w").write(s)
PY

protect Sources/TestKit/TestRunner.swift
attack_swift "a failing run that still exits zero" "a failing run still exits zero" 70 <<'PY'
p = "Sources/TestKit/TestRunner.swift"
s = open(p).read().replace(
    "        return report.allPassed ? 0 : 1",
    "        return 0",
    1,
)
open(p, "w").write(s)
PY

# A suite misspelled in a script ran nothing, and the script was green (29 November 2026).
protect Sources/TestKit/TestRunner.swift
attack_swift "a filter that selects nothing taken for a pass" "a filter that selects nothing exits zero" 70 <<'PY'
p = "Sources/TestKit/TestRunner.swift"
s = open(p).read().replace("            return nothingRan\n", "            return 0\n", 1)
open(p, "w").write(s)
PY

# Two suites named, and only the first was read: green for both.
protect Sources/TestKit/TestRunner.swift
attack_swift "the second of two filters never read" "a filter on the command line is not read" 70 <<'PY'
p = "Sources/TestKit/TestRunner.swift"
s = open(p).read().replace("        return found\n", "        return Array(found.prefix(1))\n", 1)
open(p, "w").write(s)
PY

protect Sources/TestKit/TestRunner.swift
attack_swift "a second filter that selects nothing let by" "a second filter that selects nothing exits zero" 70 <<'PY'
p = "Sources/TestKit/TestRunner.swift"
s = open(p).read().replace("let nothing = filters.filter { filter in", "let nothing = filters.prefix(1).filter { filter in", 1)
open(p, "w").write(s)
PY

chapter "A real defect reaches the exit code"

# The whole chain, once, end to end: break a rule the domain tests cover and the
# process must exit 1 — not print a complaint and exit 0, which is how a suite
# ends up running in CI for a year without ever being able to fail it.
protect Sources/LampBoardCore/Update/ReleaseVersion.swift
attack_swift "a broken comparison the suite catches" "0.10.0" 1 "*" <<'PY'
p = "Sources/LampBoardCore/Update/ReleaseVersion.swift"
s = open(p).read().replace(
    "        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)",
    "        (lhs.major, lhs.minor, lhs.patch) > (rhs.major, rhs.minor, rhs.patch)",
    1,
)
open(p, "w").write(s)
PY

chapter "One name per action"

# The same action under a second name in one menu (D193), as *End this session…*
# was beside *End session…*.
protect Sources/LampBoardCore/Menus/ProjectMenus.swift
attack_swift "an action under a second name in one menu" "a conversation's menu calls endSession something else" 1 "Action names" <<'PY'
p = "Sources/LampBoardCore/Menus/ProjectMenus.swift"
s = open(p).read()
open(p, "w").write(s.replace(".item(.endSession, ActionName.endSession.label)", '.item(.endSession, "End this session…")', 1))
PY

# A name changed in the table changes every surface at once: only words written
# apart can notice.
protect Sources/LampBoardCore/Menus/ActionNames.swift
attack_swift "an action renamed in the table" "the name of removeRow" 1 "Action names" <<'PY'
p = "Sources/LampBoardCore/Menus/ActionNames.swift"
s = open(p).read()
open(p, "w").write(s.replace('case removeRow = "Remove this row"', 'case removeRow = "Remove from the list"', 1))
PY

# The menu bar's Project with entries of its own, as it had before the column's.
protect Sources/LampBoardCore/App/SelectionMenus.swift
attack_swift "the menu bar's Project not the column's menu" "the column's own" 1 "The menu bar" <<'PY'
p = "Sources/LampBoardCore/App/SelectionMenus.swift"
s = open(p).read()
open(p, "w").write(s.replace("let entries = Menus.project(state)", "let entries = Array(Menus.project(state).dropFirst())", 1))
PY

chapter "The agents' manual"

# The manual edited in docs/09 and not in the binary: two manuals.
protect docs/09-registro-for-agents.md
attack_swift "a manual that is not the binary's" "Scripts/embed-skill.py" 1 <<'PY'
p = "docs/09-registro-for-agents.md"
s = open(p).read()
open(p, "w").write(s.replace("Do the work in this run.", "Do the work some day.", 1))
PY

chapter "Requests and what the work made"

# A malformed field of a request dropped in silence: the question reaches nobody.
protect Sources/LampBoardCore/Requests/RequestShape.swift
attack_swift "a request's unknown field dropped in silence" "a field nobody knows is one" 1 <<'PY'
p = "Sources/LampBoardCore/Requests/RequestShape.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard strict else { return }", "if strict || !strict { return }", 1))
PY

# A path out of its folder kept as a product's file.
protect Sources/LampBoardCore/Products/ProductDraft.swift
attack_swift "a product's file out of its folder" "a path stays in its folder" 1 <<'PY'
p = "Sources/LampBoardCore/Products/ProductDraft.swift"
s = open(p).read()
open(p, "w").write(s.replace('.contains("..") { return "goes out', '.contains("...") { return "goes out', 1))
PY

# A tree with something alive said to be stopped.
protect Sources/LampBoardCore/Wakes/StopClassifier.swift
attack_swift "live work said to be stopped" "a tree too deep to have been read" 1 <<'PY'
p = "Sources/LampBoardCore/Wakes/StopClassifier.swift"
s = open(p).read()
open(p, "w").write(s.replace("if !live.isEmpty { return .live(live) }", "if live.count > 9 { return .live(live) }", 1))
PY

chapter "What is counted"

# An item a rule put away counted as the person's no: autonomy lost for nothing.
protect Sources/LampBoardCore/Registro/ItemAudit.swift
attack_swift "a thing left to expire counted as a no" "never counts as the person's no" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/ItemAudit.swift"
s = open(p).read()
open(p, "w").write(s.replace("case .rule: return .expired", "case .rule: return .rejected", 1))
PY

# A title in the numbers.
protect Sources/LampBoardCore/Registro/ItemAudit.swift
attack_swift "an item's words in the audit" "Private title is in" 1 "Item stats" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemAudit.swift"
s = open(p).read()
open(p, "w").write(s.replace("role: entry.item.owner.role,", "role: entry.item.title,", 1))
PY

chapter "A broken thing nobody is on"

# The sentence that tells a person to look away, said of a problem no
# conversation runs for and no agent was given.
protect Sources/LampBoardCore/Registro/ItemPage.swift
attack_swift "«Nothing for you to do» said where nobody is on it" "its conversation is at rest" 1 "ItemPage" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemPage.swift"
s = open(p).read()
open(p, "w").write(s.replace("return facts?.acts != ItemActs.person && facts?.session?.live == true", "return facts != nil", 1))
PY

chapter "The agents: what each takes, where each may be asked"

protect Sources/LampBoardCore/Agents/AgentRegistry.swift
attack_swift "a folder's agent taking the name of one of lampd's own" "lampd's own are there" 1 <<'PY'
p = "Sources/LampBoardCore/Agents/AgentRegistry.swift"
s = open(p).read()
open(p, "w").write(s.replace('if let known = find(agent.type) {', 'if let known = find(agent.type), !known.isBuiltIn {', 1))
PY

protect Sources/LampBoardCore/Agents/AgentDescriptor.swift
attack_swift "an agent asked what it does not take" "what an agent does not take is refused" 1 <<'PY'
p = "Sources/LampBoardCore/Agents/AgentDescriptor.swift"
s = open(p).read()
open(p, "w").write(s.replace('(.maxTurns, spec.maxTurns != nil),', '', 1))
PY

protect Sources/LampBoardCore/Agents/AgentManifest.swift
attack_swift "a folder's executable outside its folder" "a folder's manifest" 1 <<'PY'
p = "Sources/LampBoardCore/Agents/AgentManifest.swift"
s = open(p).read()
open(p, "w").write(s.replace('parts.contains(where: { $0 == ".." ||', 'parts.contains(where: {', 1))
PY

protect Sources/LampBoardCore/Agents/AgentAddress.swift
attack_swift "a private network opened by one allowed port" "a private origin only when that very one" 1 <<'PY'
p = "Sources/LampBoardCore/Agents/AgentAddress.swift"
s = open(p).read()
open(p, "w").write(s.replace('let open = allowed.contains(endpoint.origin)', 'let open = allowed.contains { $0.contains(endpoint.host) }', 1))
PY

protect Sources/LampBoardCore/Agents/AgentAddress.swift
attack_swift "the cloud's own address asked when its origin is named" "a link-local address never" 1 <<'PY'
p = "Sources/LampBoardCore/Agents/AgentAddress.swift"
s = open(p).read()
open(p, "w").write(s.replace('where isLinkLocal(address) ||', 'where (!open && isLinkLocal(address)) ||', 1))
PY

protect Sources/LampBoardCore/Agents/AgentAddress.swift
attack_swift "only the first of a name's addresses looked at" "one private answer" 1 "An agent's address" <<'PY'
p = "Sources/LampBoardCore/Agents/AgentAddress.swift"
s = open(p).read()
open(p, "w").write(s.replace('for address in addresses where', 'for address in addresses.prefix(1) where', 1))
PY

protect Sources/LampBoardCore/Agents/Codex/CodexInvocation.swift
attack_swift "Codex let out of its sandbox by default" "a first run and a resumed one" 1 <<'PY'
p = "Sources/LampBoardCore/Agents/Codex/CodexInvocation.swift"
s = open(p).read()
open(p, "w").write(s.replace('bypass: bypass ?? false', 'bypass: bypass ?? true', 1))
PY

protect Sources/LampBoardCore/Agents/Codex/CodexStreamReader.swift
attack_swift "cached tokens counted twice in a Codex run" "the thread, the answer, the counters apart" 1 <<'PY'
p = "Sources/LampBoardCore/Agents/Codex/CodexStreamReader.swift"
s = open(p).read()
open(p, "w").write(s.replace('input: max(0, input - cached)', 'input: max(0, input)', 1))
PY

protect Sources/LampBoardCore/Agents/Codex/CodexStreamReader.swift
attack_swift "a turn of Codex's thought over because an earlier one was" "a turn begun again" 1 <<'PY'
p = "Sources/LampBoardCore/Agents/Codex/CodexStreamReader.swift"
s = open(p).read()
open(p, "w").write(s.replace('            terminal = nil\n', '', 1))
PY

protect Sources/LampBoardCore/Agents/Codex/CodexFailure.swift
attack_swift "a thread lost because another's noise was read" "a thread that is no more" 1 <<'PY'
p = "Sources/LampBoardCore/Agents/Codex/CodexFailure.swift"
s = open(p).read()
open(p, "w").write(s.replace('if resumed, stream.session == nil, signal == nil,', 'if resumed, signal == nil,', 1))
PY

protect Sources/LampBoardCore/Agents/Codex/CodexFailure.swift
attack_swift "a reason taken from a tool's log around Codex's own error" "what the agent wrote is no reason" 1 <<'PY'
p = "Sources/LampBoardCore/Agents/Codex/CodexFailure.swift"
s = open(p).read()
open(p, "w").write(s.replace('(around?.cls == .loginRequired ? around : nil)', 'around', 1))
PY

protect Sources/LampBoardCore/Agents/RunToken.swift
attack_swift "a run's token good after its run" "its run ended" 1 <<'PY'
p = "Sources/LampBoardCore/Agents/RunToken.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard live(record.run) else', 'guard !record.run.isEmpty else', 1))
PY

protect Sources/LampBoardCore/Agents/RunToken.swift
attack_swift "a run writing as another role" "what a command says of its writer" 1 <<'PY'
p = "Sources/LampBoardCore/Agents/RunToken.swift"
s = open(p).read()
open(p, "w").write(s.replace('if let role, role != own {', 'if let role, role.isEmpty {', 1))
PY

protect Sources/LampBoardCore/Agents/RunInactivity.swift
attack_swift "a run stopped for standing still while it works" "any byte and any work" 1 <<'PY'
p = "Sources/LampBoardCore/Agents/RunInactivity.swift"
s = open(p).read()
open(p, "w").write(s.replace('lastActivityAt = max(lastActivityAt, at)\n    }\n\n    /// True once', 'workCount += 0\n    }\n\n    /// True once', 1))
PY

protect Sources/LampDKit/TaskExecutor+Session.swift
suites "lampd: a program, an address, a folder's agent"
# Caught where the session goes back to Codex: the Claude run is spared another agent's thread
# by the session rules too (what a session began with), so its own line stays green.
attack_platform Scripts/test-lampd.sh "a role's next run on another agent's session" "its own, the last it had: expected Optional" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Session.swift"
s = open(p).read()
open(p, "w").write(s.replace('row.adapter == adapter.rawValue {', 'true {', 1))
PY

protect Sources/LampDKit/TaskExecutor+Retry.swift
suites "lampd: a program, an address, a folder's agent"
attack_platform Scripts/test-lampd.sh "a run its grant refused, planned again by the clock" "retry.never" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Retry.swift"
s = open(p).read()
open(p, "w").write(s.replace('if failure.cause == TaskExecutor.notAllowed {', 'if false {', 1))
PY

protect Sources/LampDKit/Agents/AgentGrants.swift
suites "lampd: a program, an address, a folder's agent"
attack_platform Scripts/test-lampd.sh "a role's program run by its link, after the check" "the evil file ran" <<'PY'
p = "Sources/LampDKit/Agents/AgentGrants.swift"
s = open(p).read()
open(p, "w").write(s.replace('        out.command = resolved\n', '        out.command = command\n', 1))
PY

protect Sources/LampDKit/Agents/AgentsCommand.swift
# Asked of the folder opened at every launch too; caught where it is handed in.
suites "lampd: an agent's task, by lampd's own mark"
attack_platform Scripts/test-lampd.sh "an agent's run in a folder of its choosing" "an agent's task handed in outside every project: let through" <<'PY'
p = "Sources/LampDKit/Agents/AgentsCommand.swift"
s = open(p).read()
open(p, "w").write(s.replace('        if let why = RunFolderRule.refusal(', '        if false, let why = RunFolderRule.refusal(', 1))
PY

protect Sources/LampDKit/Agents/CodexQuotaProbe.swift
suites "lampd: Codex's windows"
attack_platform Scripts/test-lampd.sh "Codex's app-server holding a start past five seconds" "holds nothing past five seconds" <<'PY'
p = "Sources/LampDKit/Agents/CodexQuotaProbe.swift"
s = open(p).read()
open(p, "w").write(s.replace('var timeout: TimeInterval = 3.5', 'var timeout: TimeInterval = 6', 1))
PY

protect Sources/LampDKit/Caller.swift
suites "lampd: who speaks, fail closed"
attack_platform Scripts/test-lampd.sh "a run's id or project in the environment taken for the person" "each of lampd's words to a run" <<'PY'
p = "Sources/LampDKit/Caller.swift"
s = open(p).read()
open(p, "w").write(s.replace('"LAMPBOARD_RUN_ID",\n                            "LAMPBOARD_RUN_PROJECT", ', '\n                            ', 1))
PY

protect Sources/LampDKit/Caller.swift
suites "lampd: a run and what it is granted" "lampd: who speaks, fail closed"
attack_platform Scripts/test-lampd.sh "a unit of the user's manager taken for the person" "a unit of the user's manager" <<'PY'
p = "Sources/LampDKit/Caller.swift"
s = open(p).read()
open(p, "w").write(s.replace('if leaf.hasSuffix(".service") || (leaf.hasPrefix("run-") && leaf.hasSuffix(".scope")) { return leaf }', 'if leaf.isEmpty { return leaf }', 1))
PY

protect Sources/LampDKit/Costs/PersonOnly.swift
suites "lampd: who speaks, fail closed"
attack_platform Scripts/test-lampd.sh "an agent answering with a device" "a device's answer from an agent" <<'PY'
p = "Sources/LampDKit/Costs/PersonOnly.swift"
s = open(p).read()
open(p, "w").write(s.replace('if case .agent(let why) = caller() { return "--device', 'if case .agent(let why) = caller(), why.isEmpty { return "--device', 1))
PY

protect Sources/LampDKit/TaskExecutor+Retry.swift
suites "lampd: the brakes on what starts by itself"
attack_platform Scripts/test-lampd.sh "a full disk taken for a payload too large" "a full disk waits in a lane of its own" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Retry.swift"
s = open(p).read()
open(p, "w").write(s.replace('if storage.contains(where: { failure.detail.contains($0) || failure.cause == $0 }) { return .storage }', 'if storage.isEmpty { return .storage }', 1))
PY

# Asked at every launch of the folder opened to start in (the folder-race seam); the check this
# attacked before, TaskExecutor.agentFolder, has had no caller since that seam.
protect Sources/LampDKit/TaskExecutor+OpenFolder.swift
suites "lampd: an agent's task, by lampd's own mark"
attack_platform Scripts/test-lampd.sh "an agent's folder asked only when it is handed in" "an agent's task never runs outside its projects" <<'PY'
p = "Sources/LampDKit/TaskExecutor+OpenFolder.swift"
s = open(p).read()
open(p, "w").write(s.replace("(isAgents(record) ? SpecGate.agentRefusal(opened: name, paths: paths) : nil)", "nil", 1))
PY

protect Sources/LampDKit/Agents/CodexQuotaProbe.swift
suites "lampd folders: between two looks" \
       "lampd: Codex's windows" \
       "lampd: a run's process" \
       "lampd: a run, the whole circuit" \
       "lampd: a team's files" \
       "lampd: the end of a decision"
attack_platform Scripts/test-lampd.sh "what the app-server left in a session of its own left alive" "left behind" <<'PY'
p = "Sources/LampDKit/Agents/CodexQuotaProbe.swift"
s = open(p).read()
open(p, "w").write(s.replace('            for pid in lineage.alive { kill(pid, signal) }', '            for pid in lineage.alive where pid < 0 { kill(pid, signal) }', 1))
PY

protect Sources/LampDKit/Caller+Door.swift
suites "lampd: who speaks, fail closed"
attack_platform Scripts/test-lampd.sh "a login server of the person's own account taken for a door" "the user's half alone" <<'PY'
p = "Sources/LampDKit/Caller+Door.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard logins.contains(hop.name), hop.root else', 'guard logins.contains(hop.name) else', 1))
PY

protect Sources/LampDKit/Caller.swift
suites "lampd: who speaks, fail closed"
attack_platform Scripts/test-lampd.sh "a pane of the person's tmux taken for the person" "a pane of the person's tmux" <<'PY'
p = "Sources/LampDKit/Caller.swift"
s = open(p).read()
open(p, "w").write(s.replace('ancestors.first(where: { name in multiplexers.contains', 'ancestors.first(where: { name in name.isEmpty && multiplexers.contains', 1))
PY

protect Sources/LampDKit/Caller.swift
suites "lampd: who speaks, fail closed"
# Its words were what lampd says when it refuses, which a failure never prints: the failing case's line.
attack_platform Scripts/test-lampd.sh "a process left to the first one taken for the person" "› the real lampd: a person's verb under a program named tmux, and from a process left to the first one" <<'PY'
p = "Sources/LampDKit/Caller.swift"
s = open(p).read()
open(p, "w").write(s.replace('        if orphaned, !login { return', '        if orphaned, !login, ancestors.contains("never") { return', 1))
PY

protect Sources/LampDKit/Caller.swift
suites "lampd: who speaks, fail closed"
attack_platform Scripts/test-lampd.sh "seventy shells hiding an agent from a short walk" "seventy waiting shells do not hide the agent" <<'PY'
p = "Sources/LampDKit/Caller.swift"
s = open(p).read()
open(p, "w").write(s.replace('        for _ in 0..<originLimit {\n            guard let stat = read("/proc/\\(current)/stat")', '        for _ in 0..<64 {\n            guard let stat = read("/proc/\\(current)/stat")', 1))
PY

protect Sources/LampDKit/Caller.swift
suites "lampd: who speaks, fail closed"
attack_platform Scripts/test-lampd.sh "a user namespace with its own /proc taken for the machine's" "unshare -Upf --mount-proc" <<'PY'
p = "Sources/LampDKit/Caller.swift"
s = open(p).read()
open(p, "w").write(s.replace('        _ = (own, first)\n        return true', '        return own == nil || first == nil || own != first', 1))
PY

protect Sources/LampDKit/Caller+Door.swift
suites "lampd: who speaks, fail closed"
attack_platform Scripts/test-lampd.sh "the person's ssh login refused when root's link cannot be read" "OpenSSH 9.6" <<'PY'
p = "Sources/LampDKit/Caller+Door.swift"
s = open(p).read()
open(p, "w").write(s.replace('            (path as NSString).lastPathComponent == hop.name && owner(path)', '            hop.name.isEmpty && (path as NSString).lastPathComponent == hop.name && owner(path)', 1))
PY

protect Sources/LampDKit/Caller+Door.swift
suites "lampd: who speaks, fail closed"
attack_platform Scripts/test-lampd.sh "a chain that changed while it was read taken as read" "a hop gone: killed after it was read" <<'PY'
p = "Sources/LampDKit/Caller+Door.swift"
s = open(p).read()
open(p, "w").write(s.replace('            return pinned.allSatisfy { hop in Caller.started(hop.pid, read: read) == hop.start }', '            return pinned.allSatisfy { hop in Caller.started(hop.pid, read: read) == hop.start || hop.pid > 0 }', 1))
PY

protect Sources/LampDKit/TaskExecutor+Start.swift
suites "lampd: an agent's task, by lampd's own mark"
attack_platform Scripts/test-lampd.sh "an agent's task left unmarked" "an agent's task never runs outside its projects" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Start.swift"
s = open(p).read()
open(p, "w").write(s.replace('            if let startedBy { try tx.set(', '            if let startedBy, startedBy.isEmpty { try tx.set(', 1))
PY

protect Sources/LampDKit/LiveTaskProcess.swift
suites "lampd: a run that ended"
attack_platform Scripts/test-lampd.sh "the spawn opening its folder by its path again" "the spawn starts in the folder the executor opened" <<'PY'
p = "Sources/LampDKit/LiveTaskProcess.swift"
s = open(p).read()
open(p, "w").write(s.replace("let folder = RunFolder.take(invocation.directory) ?? RunFolder.open(", "let folder = RunFolder.open(", 1))
PY

protect Sources/LampDKit/TaskExecutor+OpenFolder.swift
suites "lampd: a run that ended"
attack_platform Scripts/test-lampd.sh "a task's folder swapped for a link into a protected place" "a protected place is asked of the folder opened" <<'PY'
p = "Sources/LampDKit/TaskExecutor+OpenFolder.swift"
s = open(p).read()
open(p, "w").write(s.replace('if let why = SpecGate.protectedRefusal(opened: name, paths: paths) ?? (', 'if let why = (', 1))
PY

protect Sources/LampDKit/Agents/RunBinding.swift
suites "lampd: a run's token"
attack_platform Scripts/test-lampd.sh "a run proved by a unit's name that is not its own" "a unit's name that is not the proved run's" <<'PY'
p = "Sources/LampDKit/Agents/RunBinding.swift"
s = open(p).read()
open(p, "w").write(s.replace('        if let unit = seen.unit, unit != run.execution { return nil }', '        if let unit = seen.unit, unit.isEmpty { return nil }', 1))
PY

protect Sources/LampDKit/ProcFile.swift
suites "lampd: who speaks, fail closed"
attack_platform Scripts/test-lampd.sh "a /proc of tmpfs taken for the kernel's" "a file of another filesystem is nothing" <<'PY'
p = "Sources/LampDKit/ProcFile.swift"
s = open(p).read()
open(p, "w").write(s.replace('        guard filesystem(fd) == proc else { return nil }\n        var out', '        guard filesystem(fd) == proc || fd >= 0 else { return nil }\n        var out', 1))
PY

protect Sources/LampDKit/TaskExecutor+Ended.swift
suites "lampd: a program, an address, a folder's agent"
attack_platform Scripts/test-lampd.sh "a run not told why it was woken" "LAMPBOARD_WAKE_ITEMS=b0" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Ended.swift"
s = open(p).read()
open(p, "w").write(s.replace('                                     reason: woke.reason, items:', '                                     reason: nil, items:', 1))
PY

protect Sources/LampDKit/TaskExecutor+Live.swift
suites "lampd: a run and what it is granted"
attack_platform Scripts/test-lampd.sh "a role's skills left off the shelf" "expected Optional([\"audit\", \"notes\"])" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Live.swift"
s = open(p).read()
open(p, "w").write(s.replace('let given = SkillStore(paths: paths).runSkills(record) + [InterviewDesk.skill', 'let given = [RunBundle.Skill]() + [InterviewDesk.skill', 1))
PY

chapter "A role tested, a role held"

protect Sources/LampBoardCore/Probe/ProbeEnvironment.swift
attack_swift "a role's own PATH picking the program a test runs" "ignores the caller PATH" 1 "ProbeSafety" <<'PY'
p = "Sources/LampBoardCore/Probe/ProbeEnvironment.swift"
s = open(p).read()
open(p, "w").write(s.replace("        var out = trusted\n", "        var out = trusted.merging(role) { $1 }\n", 1))
PY

protect Sources/LampBoardCore/Probe/ClaudeEnvironmentTest.swift
attack_swift "a passed hello taken from an answer that is an error" "an error is no hello" 1 "ProbeTables" <<'PY'
p = "Sources/LampBoardCore/Probe/ClaudeEnvironmentTest.swift"
s = open(p).read()
open(p, "w").write(s.replace("default: return output.exitCode == 0 && !(stream.result?[\"is_error\"] as? Bool == true) ? .none : .other", "default: return output.exitCode == 0 ? .none : .other", 1))
PY

protect Sources/LampBoardCore/Lifecycle/RoleStanding.swift
attack_swift "a role started while STOP is on" "STOP weakens nothing while it is a hold" 1 "RoleLifecycle" <<'PY'
p = "Sources/LampBoardCore/Lifecycle/RoleStanding.swift"
s = open(p).read()
open(p, "w").write(s.replace("state == .ready && holds(with: switches).isEmpty", "state == .ready && holds.isEmpty", 1))
PY

protect Sources/LampBoardCore/Teams/RoleChain.swift
attack_swift "a chain that does not see a manager who is over" "a healthy chain has nothing to mend" 1 <<'PY'
p = "Sources/LampBoardCore/Teams/RoleChain.swift"
s = open(p).read()
open(p, "w").write(s.replace("            if boss.status == .terminated { broke(.terminated, found) }\n", "", 1))
PY

chapter "What was spent, and the caps"

protect Sources/LampBoardCore/Costs/RateCard.swift
attack_swift "a price for a receipt that is not whole" "incomplete, incompatible or priced receipts" 1 <<'PY'
p = "Sources/LampBoardCore/Costs/RateCard.swift"
s = open(p).read()
open(p, "w").write(s.replace("r.complete && r.tokens != nil", "r.tokens != nil", 1))
PY

protect Sources/LampBoardCore/Costs/RunAccount.swift
attack_swift "a correction that changes who is billed" "another billing, another biller" 1 <<'PY'
p = "Sources/LampBoardCore/Costs/RunAccount.swift"
s = open(p).read()
open(p, "w").write(s.replace("&& a.billing == b.billing", "", 1))
PY

protect Sources/LampBoardCore/Costs/CostRange.swift
attack_swift "a week that begins on Sunday" "the person's week, over the change of the clock" 1 <<'PY'
p = "Sources/LampBoardCore/Costs/CostRange.swift"
s = open(p).read()
open(p, "w").write(s.replace("Calendar(identifier: .iso8601)", "Calendar(identifier: .gregorian)", 1))
PY

protect Sources/LampBoardCore/Costs/BudgetPolicy.swift
attack_swift "a cap reached only past it" "the cap is reached at it" 1 <<'PY'
p = "Sources/LampBoardCore/Costs/BudgetPolicy.swift"
s = open(p).read()
open(p, "w").write(s.replace("return o.total >= amount || unpricedBlocks(o)", "return o.total > amount || unpricedBlocks(o)", 1))
PY

protect Sources/LampBoardCore/Costs/BudgetClaim.swift
attack_swift "a raise that lifts a person's pause" "going on: once, not what a person stopped" 1 <<'PY'
p = "Sources/LampBoardCore/Costs/BudgetClaim.swift"
s = open(p).read()
open(p, "w").write(s.replace("if let hold = f.holds.first(where: { $0 != .budget })", "if let hold = f.holds.first(where: { $0 == .stop })", 1))
PY

protect Sources/LampBoardCore/Teams/RoleProposal+Payload.swift
attack_swift "other words for a role taken for the words the person read" "other words for the same role" 1 <<'PY'
p = "Sources/LampBoardCore/Teams/RoleProposal+Payload.swift"
s = open(p).read()
open(p, "w").write(s.replace("return entry.item.proposal == self ? .same(entry.item.id)\n", "return true ? .same(entry.item.id)\n", 1))
PY

protect Sources/LampDKit/TaskExecutor+Live.swift
suites "lampd: the lanes' seams, wired"
attack_platform Scripts/test-lampd.sh "the plan's review left out of the machine's executor" "the machine's executor asks the plan's review" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Live.swift"
s = open(p).read()
open(p, "w").write(s.replace("        plan = RunPlan(began:", "        _ = RunPlan(began:", 1))
PY

protect Sources/LampDKit/RoleHireDesk.swift
suites "lampd: a yes that makes a role"
attack_platform Scripts/test-lampd.sh "an agent answering its own proposal" "an agent answers no proposal" <<'PY'
p = "Sources/LampDKit/RoleHireDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard case .agent(let why) = caller, let item = option", "guard case .agent(let why) = caller, answers.isEmpty, let item = option", 1))
PY

protect Sources/LampBoardCore/Work/Checkout.swift
suites "lampd: an item in one run's hands"
attack_platform Scripts/test-lampd.sh "an item taken out of a living run's hands" "the answers of a checkout" <<'PY'
p = "Sources/LampBoardCore/Work/Checkout.swift"
s = open(p).read()
open(p, "w").write(s.replace("        case .live: break\n", "        case .live: return .take(from: nil)\n", 1))
PY

protect Sources/LampDKit/CheckoutDesk+Caller.swift
suites "lampd: an item in one run's hands"
attack_platform Scripts/test-lampd.sh "a number that was another's process taken for the run" "never by a variable" <<'PY'
p = "Sources/LampDKit/CheckoutDesk+Caller.swift"
s = open(p).read()
open(p, "w").write(s.replace("$0.verdict(seen) == .alive", "true", 1))
PY

chapter "The team pages and Usage (D290–D294)"

protect Sources/LampBoardCore/Crew/CrewWire.swift
attack_swift "a field a team page's ask does not know taken as less" "an ask says what is wrong with it, and one it cannot read whole" 1 <<'PY'
p = "Sources/LampBoardCore/Crew/CrewWire.swift"
s = open(p).read()
open(p, "w").write(s.replace('where: { !known.contains($0.stringValue) }) {\n            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "\\(what)', 'where: { _ in false }) {\n            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "\\(what)', 1))
PY

protect Sources/LampBoardCore/Crew/CrewChart.swift
attack_swift "a conversation's lamp drawn over a role's pause" "its life over its conversation's" 1 <<'PY'
p = "Sources/LampBoardCore/Crew/CrewChart.swift"
s = open(p).read()
open(p, "w").write(s.replace('mine.state == .ready, mine.holds.isEmpty, mine.run == nil, mine.error == nil {', 'mine.run == nil, mine.error == nil {', 1))
PY

protect Sources/LampBoardCore/Crew/CrewPage.swift
attack_swift "a run called stopped before its process is gone" "the run's card: who woke it" 1 <<'PY'
p = "Sources/LampBoardCore/Crew/CrewPage.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard run.state.isLive else { return ended(run, clock: clock) }', 'guard run.state.isLive, run.stopAskedAt == nil else { return ended(run, clock: clock) }', 1))
PY

protect Sources/LampBoardCore/Crew/CrewWords.swift
attack_swift "a quiet run drawn as one that works" "a quiet run: amber, then red" 1 <<'PY'
p = "Sources/LampBoardCore/Crew/CrewWords.swift"
s = open(p).read()
open(p, "w").write(s.replace('quiet.level == .suspicious || quiet.level == .critical else', 'quiet.level == .critical else', 1))
PY

protect Sources/LampBoardCore/Spend/SpendPage.swift
attack_swift "a cap raised to what is already spent" "a raise must be more than what is spent" 1 <<'PY'
p = "Sources/LampBoardCore/Spend/SpendPage.swift"
s = open(p).read()
open(p, "w").write(s.replace('return typed.value > spent ? nil', 'return typed.value >= spent ? nil', 1))
PY

protect Sources/LampBoardCore/Spend/SpendPage.swift
attack_swift "a figure nobody knows drawn as a zero" "nothing known is never a zero" 1 <<'PY'
p = "Sources/LampBoardCore/Spend/SpendPage.swift"
s = open(p).read()
open(p, "w").write(s.replace('if t.unseen > 0, t.tokens == 0 { return "not known" }', 'if t.unseen > 9, t.tokens == 0 { return "not known" }', 1))
PY

protect Sources/LampDKit/CrewDesk.swift
suites "lampd: the Hub's team pages, with the binary"
attack_platform Scripts/test-lampd.sh "an agent's word taken by the team pages' desk" "every act from an agent's shell is refused" <<'PY'
p = "Sources/LampDKit/CrewDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('if let why = PersonOnly.refusal(caller, to: "\\(ask.verb.rawValue', 'if ask.verb == .team, let why = PersonOnly.refusal(caller, to: "\\(ask.verb.rawValue', 1))
PY

# A phone's read key reads a team's pages and does nothing (D311).
protect Sources/LampBoardCore/V1/V1Service.swift
suites "lampd: a team's pages from a phone, with the binary"
attack_platform Scripts/test-lampd.sh "a team page's act taken over the read key" "the read key does nothing: a pause over it is refused" <<'PY'
p = "Sources/LampBoardCore/V1/V1Service.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard ask.isRead || peer.role == .action else', 'guard ask.isRead || true else', 1))
PY

# `lampd ask` asks who runs it: an agent's shell is no person (D311).
protect Sources/LampDKit/TeamAskDesk.swift
suites "lampd: a team's pages from a phone, with the binary"
attack_platform Scripts/test-lampd.sh "lampd ask taking anyone for the person" "from an agent's shell the same ask is refused" <<'PY'
p = "Sources/LampDKit/TeamAskDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('TeamAskDesk(paths: paths, caller: .current(environment: environment))', 'TeamAskDesk(paths: paths, caller: .person)', 1))
PY

# A press on a phone's team page is the engine's own verb, and no other (D311).
protect Sources/LampBoardCore/Pocket/PocketRoad.swift
attack_platform Scripts/test-linux.sh "a pause asked as a resume" "each press becomes the engine's own ask" <<'PY'
p = "Sources/LampBoardCore/Pocket/PocketRoad.swift"
s = open(p).read()
open(p, "w").write(s.replace('case .pause(let slug): return crew(.pause, role: slug)', 'case .pause(let slug): return crew(.resume, role: slug)', 1))
PY

# A cap counted in dollars is not drawn as tokens on a phone (D314).
protect Sources/LampBoardCore/Pocket/PocketRoad.swift
attack_platform Scripts/test-linux.sh "a dollar cap drawn as tokens" "a cap counted in dollars is not drawn as tokens" <<'PY'
p = "Sources/LampBoardCore/Pocket/PocketRoad.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard c.policy.metric == .tokens else { return nil }', '', 1))
PY

protect Sources/LampDKit/CrewDesk.swift
suites "lampd: the Hub's team pages, with the binary"
attack_platform Scripts/test-lampd.sh "a run of another project stopped from this page" "a run of another project is not this page's" <<'PY'
p = "Sources/LampDKit/CrewDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('get(Engine.Execution.self, task) }) ?? nil else { return false }\n        return row.project == ask.project && (ask.role == nil || row.role == ask.role)', 'get(Engine.Execution.self, task) }) ?? nil else { return false }\n        return !row.id.isEmpty', 1))
PY

protect Sources/LampDKit/CrewDesk.swift
suites "lampd: the Hub's team pages, with the binary"
attack_platform Scripts/test-lampd.sh "a save from what is no longer there" "the second of two is refused" <<'PY'
p = "Sources/LampDKit/CrewDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('remove: change.removing ?? [], base: change.was)', 'remove: change.removing ?? [])', 1))
PY

protect Sources/LampDKit/SpendDesk.swift
suites "lampd: the Hub's Usage page, with the binary"
attack_platform Scripts/test-lampd.sh "a count again by an agent" "a cap, a fee, a count again from an agent's hands" <<'PY'
p = "Sources/LampDKit/SpendDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('if !ask.verb.isRead, let why', 'if ask.verb == .caps, let why', 1))
PY

protect Sources/LampBoardCore/Crew/CrewModel.swift
suites "lampd: the Hub's team pages, with the binary"
attack_platform Scripts/test-lampd.sh "a role's restore that puts back the whole team" "a restore is a new change and loses no file" <<'PY'
p = "Sources/LampBoardCore/Crew/CrewModel.swift"
s = open(p).read()
open(p, "w").write(s.replace('(paths ?? []).map { CrewAsk(.restore, project: project, role: role, path: $0, seq: seq) }', '[CrewAsk(.restore, project: project, role: role, seq: seq)]', 1))
PY

protect Sources/LampDKit/CrewDesk.swift
suites "lampd: the Hub's team pages, with the binary"
attack_platform Scripts/test-lampd.sh "a restore of one file that takes the team's" "a restore is a new change and loses no file" <<'PY'
p = "Sources/LampDKit/CrewDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('seq: seq, path: ask.path, expect: ask.expect', 'seq: seq, path: nil, expect: ask.expect', 1))
PY

protect Sources/LampBoardCore/Crew/CrewLogServe.swift
attack_swift "the test machine's log that ignores Tools and Errors" "Tools, Errors and words found each leave out the rest" 1 <<'PY'
p = "Sources/LampBoardCore/Crew/CrewLogServe.swift"
s = open(p).read()
open(p, "w").write(s.replace('(query.show ?? .all).takes(entry.kind)', 'true', 1))
PY

protect Sources/LampBoardCore/Work/SessionRules.swift
attack_swift "a timer about a piece of work taken for one about nothing" "a timer about nothing begins a fresh session" 1 <<'PY'
p = "Sources/LampBoardCore/Work/SessionRules.swift"
s = open(p).read()
open(p, "w").write(s.replace('known.needsFreshSession(scoped: scoped)', 'known.needsFreshSession(scoped: !scoped)', 1))
PY

protect Sources/LampBoardCore/Work/SessionFingerprint.swift
attack_swift "a secret named by its value" "a secret is the version it has" 1 <<'PY'
p = "Sources/LampBoardCore/Work/SessionFingerprint.swift"
s = open(p).read()
open(p, "w").write(s.replace('if let version = secrets[key]', 'if let version = secrets[key], version.isEmpty', 1))
PY

protect Sources/LampBoardCore/Work/DependencyWake.swift
attack_swift "a self-block woken straight back" "said to wait by its own role: never woken back" 1 <<'PY'
p = "Sources/LampBoardCore/Work/DependencyWake.swift"
s = open(p).read()
open(p, "w").write(s.replace('return !(r.by == owner && !changed)', 'return true', 1))
PY

protect Sources/LampBoardCore/Work/TimerPolicy.swift
attack_swift "a cap of no money that still rings" "a cap of no money is never" 1 <<'PY'
p = "Sources/LampBoardCore/Work/TimerPolicy.swift"
s = open(p).read()
open(p, "w").write(s.replace('|| dailyRuns == 0 || dailyMicroUsd == 0', '|| dailyRuns == 0', 1))
PY

protect Sources/LampBoardCore/Work/QueueLine.swift
attack_swift "recovery taking a person's turn" "many slots at once: recovery's share" 1 <<'PY'
p = "Sources/LampBoardCore/Work/QueueLine.swift"
s = open(p).read()
open(p, "w").write(s.replace('!remaining.contains(where: \\.holdsRecoveryShare), ', '', 1))
PY

protect Sources/LampBoardCore/Work/ContinuationSummary.swift
attack_swift "an old summary's paths before the latest run's" "the latest run's paths before the older ones" 1 <<'PY'
p = "Sources/LampBoardCore/Work/ContinuationSummary.swift"
s = open(p).read()
open(p, "w").write(s.replace('touched([run.result, section(before, "Files touched")])', 'touched([section(before, "Files touched"), run.result])', 1))
PY

protect Sources/LampDKit/WakeDesk+Messages.swift
suites "lampd: what the person said, waiting behind a run"
attack_platform Scripts/test-lampd.sh "a message changed from an older reading" "a discard from an older reading is told and takes nothing back" <<'PY'
p = "Sources/LampDKit/WakeDesk+Messages.swift"
s = open(p).read()
open(p, "w").write(s.replace('if let version, version != wake.version { throw MessageFault.changed(version: wake.version) }', '', 1))
PY

protect Sources/LampDKit/CheckoutDesk+Work.swift
suites "lampd: work given to a role"
attack_platform Scripts/test-lampd.sh "a reassignment that leaves the first's run in line" "given to another while the first's run is in line" <<'PY'
p = "Sources/LampDKit/CheckoutDesk+Work.swift"
s = open(p).read()
open(p, "w").write(s.replace('            if let before = row.role { try takeFrom(tx, item, role: before, project: row.project) }\n', '', 1))
PY

protect Sources/LampDKit/WakeDesk+Round.swift
suites "lampd: a role's own clock"
attack_platform Scripts/test-lampd.sh "a role's clock that rings an hour early" "over the hour that happens twice" <<'PY'
p = "Sources/LampDKit/WakeDesk+Round.swift"
s = open(p).read()
open(p, "w").write(s.replace("due <= tx.at else { continue }", "due <= tx.at.addingTimeInterval(3600) else { continue }", 1))
PY

protect Sources/LampDKit/TaskExecutor+Dispatch.swift
protect Sources/LampDKit/WakeDesk+Pass.swift
suites "lampd: work and wakes, killed"
attack_platform Scripts/test-lampd.sh "every one-run guard of a role taken out, the rows' and the unit's" "two at once:" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Dispatch.swift"
s = open(p).read()
s = s.replace("        if let one = before.first { throw Held.predecessor(one.id) }\n", "        _ = before\n", 1)
s = s.replace("first(where: { $0.id != id && $0.state.isLive }) { throw Held.predecessor(one.id) }", "first(where: { $0.id != id && $0.state.isLive && false }) { throw Held.predecessor(one.id) }", 1)
s = s.replace("            if let unit = unitStillThere(before: run, known) { throw Held.predecessor(unit) }", "            if let unit = unitStillThere(before: run, known), false { throw Held.predecessor(unit) }", 1)
open(p, "w").write(s)
p = "Sources/LampDKit/WakeDesk+Pass.swift"
s = open(p).read()
open(p, "w").write(s.replace("        if let open = try tx.openRuns(of: role.scope).first {", "        if let open = try tx.openRuns(of: role.scope).first(where: { _ in false }) {", 1))
PY

protect Sources/LampBoardCore/Registro/RegistroDigest.swift
suites "lampd: what a run's end asks for"
attack_platform Scripts/test-lampd.sh "lampd's own card read from its author word" "a card lampd writes wakes nobody while nothing starts by itself" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroDigest.swift"
s = open(p).read()
open(p, "w").write(s.replace('item.author == "lampd" || lampdsRoads.contains(item.source.via)', 'item.author == "lampd"', 1))
PY

protect Sources/LampBoardCore/Registro/RegistroDigest.swift
suites "lampd: what a run's end asks for"
attack_platform Scripts/test-lampd.sh "the capture's cards taken for a role's" "a card lampd writes wakes nobody while nothing starts by itself" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroDigest.swift"
s = open(p).read()
open(p, "w").write(s.replace(', "block", "net"]', ']', 1))
PY

protect Sources/LampDKit/WakeDesk.swift
suites "lampd: what a run's end asks for"
attack_platform Scripts/test-lampd.sh "a role woken by its own card" "a role's own card never wakes that role" <<'PY'
p = "Sources/LampDKit/WakeDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("            if !entry.persons, entry.author == scope.role { continue }\n", "", 1))
PY

protect Sources/LampDKit/WakeDesk.swift
suites "lampd: what a run's end asks for"
attack_platform Scripts/test-lampd.sh "a card about an item whose last run failed, let go" "a role's own card never wakes that role" <<'PY'
p = "Sources/LampDKit/WakeDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('return [RunState.failed, .timedOut, .interrupted].map(\\.rawValue).contains(last ?? "")', 'return last == "never"', 1))
PY

protect Sources/LampDKit/TaskExecutor+Retry.swift
suites "lampd: what a run's end asks for"
attack_platform Scripts/test-lampd.sh "a role's cards' starts under no cap" "count under the hour's cap" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Retry.swift"
s = open(p).read()
open(p, "w").write(s.replace("        let card = try RetryDesk.isCardStart(tx, run)\n        guard repair || card,", "        let card = false\n        guard repair || card,", 1))
PY

# «The person's word stuck behind a card's capped run» is no longer attacked: since E-W25
# (1e7f48db) a braked run holds no slot, the word gets a run of its own, and taking
# `personWaits` out of the brake left every case green (lane I, 5 December 2026). Whether that
# clause still does anything is a question for its code, not a bite that proves nothing.

protect Sources/LampBoardCore/Teams/AssignedWork.swift
attack_swift "a project's signal that names every absence, five hundred lines of it" "an absence becomes one item with its identity" 1 <<'PY'
p = "Sources/LampBoardCore/Teams/AssignedWork.swift"
s = open(p).read()
open(p, "w").write(s.replace("let shown = findings.prefix(3).map(\\.detail)", "let shown = findings.prefix(500).map(\\.detail)", 1))
PY

protect Sources/LampDKit/TeamWaker+Absences.swift
suites "lampd: work nobody has, taken up"
attack_platform Scripts/test-lampd.sh "a card of one item from before left open beside the project's signal" "what nobody will pick up is one signal for the project" <<'PY'
p = "Sources/LampDKit/TeamWaker+Absences.swift"
s = open(p).read()
open(p, "w").write(s.replace("            if known.hasPrefix(key + \":\") { out.append(RegistroEvent(at: now, .probe(identityKey: known, ok: true))) }\n", "", 1))
PY

protect Sources/LampDKit/TeamWaker+Absences.swift
suites "lampd: work nobody has, taken up"
attack_platform Scripts/test-lampd.sh "a project's signal that passes with work still nobody's" "what nobody will pick up is one signal for the project" <<'PY'
p = "Sources/LampDKit/TeamWaker+Absences.swift"
s = open(p).read()
open(p, "w").write(s.replace(".probe(identityKey: key, ok: violations.isEmpty)", ".probe(identityKey: key, ok: true)", 1))
PY

protect Sources/LampBoardCore/Teams/AssignedWork.swift
attack_swift "a block that says nothing, an absence whatever its director" "a block that says nothing waits for a director that runs" 1 <<'PY'
p = "Sources/LampBoardCore/Teams/AssignedWork.swift"
s = open(p).read()
open(p, "w").write(s.replace("f.reviewPending = f.reviewPending || (facts.director != nil && facts.directed) || entry.directorNote != nil", "break", 1))
PY

protect Sources/LampBoardCore/Teams/AssignedWork.swift
attack_swift "a director's note that does not answer a block that says nothing" "a block that says nothing waits for a director that runs" 1 <<'PY'
p = "Sources/LampBoardCore/Teams/AssignedWork.swift"
s = open(p).read()
open(p, "w").write(s.replace(" || entry.directorNote != nil", "", 1))
PY

protect Sources/LampDKit/RecoveryDesk+Facts.swift
suites "lampd: what it does about an item that went wrong"
attack_platform Scripts/test-lampd.sh "the director's standing not read into the facts" "the director has what is blocked while it runs" <<'PY'
p = "Sources/LampDKit/RecoveryDesk+Facts.swift"
s = open(p).read()
open(p, "w").write(s.replace("        out.directed = try Self.directed(tx, project: project, director: director)\n", "", 1))
PY

protect Sources/LampDKit/RecoveryDesk+Facts.swift
suites "lampd: what it does about an item that went wrong"
attack_platform Scripts/test-lampd.sh "a director whose last run failed taken as having what is blocked" "the director has what is blocked while it runs" <<'PY'
p = "Sources/LampDKit/RecoveryDesk+Facts.swift"
s = open(p).read()
open(p, "w").write(s.replace("return last == RunState.succeeded.rawValue", "return last != \"\"", 1))
PY

protect Sources/LampBoardCore/Work/RetryPlan.swift
attack_swift "three continuations of a turn limit by default" "two continuations of a turn limit unless the role says more" 1 <<'PY'
p = "Sources/LampBoardCore/Work/RetryPlan.swift"
s = open(p).read()
open(p, "w").write(s.replace("public static let maxTurnsDefault = 2", "public static let maxTurnsDefault = 3", 1))
PY

protect Sources/LampBoardCore/Work/RetryPlan.swift
attack_swift "a role's turn-limit continuations with no cap" "two continuations of a turn limit unless the role says more" 1 <<'PY'
p = "Sources/LampBoardCore/Work/RetryPlan.swift"
s = open(p).read()
open(p, "w").write(s.replace("min(max(0, maxTurns), maxTurnsCap)", "max(0, maxTurns)", 1))
PY

protect Sources/LampDKit/TeamWaker.swift
suites "lampd: a run, by moves"
attack_platform Scripts/test-lampd.sh "a look that writes while lampd closes" "while lampd closes a look writes nothing" <<'PY'
p = "Sources/LampDKit/TeamWaker.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard !executor.draining() else { return [:] }", "", 1))
PY

protect Sources/LampDKit/TaskExecutor+Claim.swift
suites "lampd: a run, by moves"
attack_platform Scripts/test-lampd.sh "a role whose life failed since the dispatch, started at the last look" "read again at the last look" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Claim.swift"
s = open(p).read()
open(p, "w").write(s.replace("        if let team = record.team, let why = roleGate(team.project, team.role) { return .role(why) }\n", "", 1))
PY

protect Sources/LampDKit/TaskExecutor+Stop.swift
suites "lampd: a run, by moves"
attack_platform Scripts/test-lampd.sh "every Stop written as the person's" "read again at the last look" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Stop.swift"
s = open(p).read()
open(p, "w").write(s.replace("$0.stopSource = request.source.rawValue", "$0.stopSource = RunCancellation.Source.operator.rawValue", 1))
PY

protect Sources/LampDKit/TaskExecutor+Dispatch.swift
suites "lampd: retries, and the switch"
attack_platform Scripts/test-lampd.sh "a launch that does not say what its wakes were about" "the launch names b1" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Dispatch.swift"
s = open(p).read()
open(p, "w").write(s.replace("        try Self.noteAbout(tx, won)\n", "", 1))
PY

protect Sources/LampDKit/TaskExecutor+Recovery.swift
suites "lampd: retries, and the switch"
attack_platform Scripts/test-lampd.sh "an item's hour that forgets the starts a hold took from their wakes" "and the six are still counted" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Recovery.swift"
s = open(p).read()
open(p, "w").write(s.replace("e.kind = ? AND j.value = ?", "e.kind = ? AND j.value = ? AND 0", 1))
PY

protect Sources/LampDKit/TaskExecutor+Recovery.swift
suites "lampd: retries, and the switch"
attack_platform Scripts/test-lampd.sh "an item's hour counting another project's starts" "another project's starts of an item of the same name" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Recovery.swift"
s = open(p).read()
open(p, "w").write(s.replace("FROM runs r WHERE r.project = ? AND", "FROM runs r WHERE (r.project = ? OR 1) AND", 1))
PY

protect Sources/LampDKit/CheckoutDesk.swift
suites "lampd: an item in one run's hands"
attack_platform Scripts/test-lampd.sh "every wake checking out its item whatever its reason" "no work of its own does not take it" <<'PY'
p = "Sources/LampDKit/CheckoutDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard auto else { continue }", "_ = auto", 1))
PY

protect Sources/LampDKit/CheckoutDesk.swift
suites "lampd: work, with the real lampd and an agent that speaks to it"
attack_platform Scripts/test-lampd.sh "a run known only once its recorder has written" "two roles take the same item at the same moment" <<'PY'
p = "Sources/LampDKit/CheckoutDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("        try WorkCaller.exec(tx, run)\n", "", 1))
PY

protect Sources/LampDKit/TaskExecutor+SessionRules.swift
suites "lampd: the sessions of a role's pieces of work"
attack_platform Scripts/test-lampd.sh "a session resumed in another folder than its own" "placed in another folder than its session's" <<'PY'
p = "Sources/LampDKit/TaskExecutor+SessionRules.swift"
s = open(p).read()
open(p, "w").write(s.replace("SessionRules.moved(saved: before.folder, now: try tx.runFolder(record))", "SessionRules.moved(saved: before.folder, now: record.spec.folder)", 1))
PY

# A run lost one night a year, and one that comes twice: no day but those two shows it.
protect Sources/LampBoardCore/Schedule/CronClock.swift
attack_swift "a schedule lost in the hour the clocks skip" "the hour the clocks skip runs once" 1 <<'PY'
p = "Sources/LampBoardCore/Schedule/CronClock.swift"
s = open(p).read()
open(p, "w").write(s.replace("out.insert(found.first ?? afterGap(wall: wall))", "out.formUnion(found)", 1))
PY

# Asleep for a week, then everything missed at once.
protect Sources/LampBoardCore/Schedule/MissedTicks.swift
attack_swift "the missed runs with no cap" "the cap is 25" 1 <<'PY'
p = "Sources/LampBoardCore/Schedule/MissedTicks.swift"
s = open(p).read()
open(p, "w").write(s.replace("public static let cap = 25", "public static let cap = 2500", 1))
PY

# A team's accents lost with no word said.
protect Sources/LampBoardCore/Teams/YamlFlow.swift
attack_swift "an escaped accent read as the letters of its escape" "written as escapes are themselves" 1 <<'PY'
p = "Sources/LampBoardCore/Teams/YamlFlow.swift"
s = open(p).read()
open(p, "w").write(s.replace("if let scalar = plain[c] { return [scalar] }", "if c == \"u\" { return [c] }\n        if let scalar = plain[c] { return [scalar] }", 1))
PY

# A line of markdown that would be a permission.
protect Sources/LampBoardCore/Catalog/SkillAudit.swift
attack_swift "a skill's header let say what it likes" "gives itself tools, hooks or a mode" 1 <<'PY'
p = "Sources/LampBoardCore/Catalog/SkillAudit.swift"
s = open(p).read()
open(p, "w").write(s.replace("all.filter { !allowedKeys.contains($0) }.sorted()", "all.filter { isGrant($0) && $0 == \"hooks\" }.sorted()", 1))
PY

# An outside source that moves under who trusted it.
protect Sources/LampBoardCore/Catalog/CatalogTeamReader.swift
attack_swift "a bundled team with a source pinned to nothing" "an outside one unpinned in a bundled team" 1 <<'PY'
p = "Sources/LampBoardCore/Catalog/CatalogTeamReader.swift"
s = open(p).read()
open(p, "w").write(s.replace("where !ref.pinned && place.kind == .bundled", "where !ref.pinned && place.kind == .optional", 1))
PY

# A skill nobody has, cited by a role and taken for granted.
protect Sources/LampBoardCore/Teams/TeamFormat.swift
attack_swift "a team citing a skill that exists nowhere" "a skill that exists nowhere is refused" 1 <<'PY'
p = "Sources/LampBoardCore/Teams/TeamFormat.swift"
s = open(p).read()
open(p, "w").write(s.replace("!known.contains(skill) && !skills.contains(skill)", "known.isEmpty && !skills.contains(skill)", 1))
PY

# The team's file applied, a skill kept, a secret set: the person's, never an agent's.
protect Sources/LampBoardCore/Registro/OnlyYouGuard.swift
attack_swift "an agent let apply its own team" "what a team or a skill may do is the person's" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/OnlyYouGuard.swift"
s = open(p).read()
open(p, "w").write(s.replace("\\blampd\\s+team\\s+(apply|", "\\blampd\\s+team\\s+(", 1))
PY

# An address of the machine's own network, written another way.
protect Sources/LampBoardCore/Skills/PublicHost.swift
attack_swift "a local address in octal taken for a public one" "however its address is written" 1 <<'PY'
p = "Sources/LampBoardCore/Skills/PublicHost.swift"
s = open(p).read()
open(p, "w").write(s.replace("if s.hasPrefix(\"0\"), s.count > 1 { return UInt64(s, radix: 8) }", "", 1))
PY

# A secret's value in a template to take elsewhere.
protect Sources/LampBoardCore/Teams/TeamExport.swift
attack_swift "a team exported with a secret in it" "travels as a declaration" 1 <<'PY'
p = "Sources/LampBoardCore/Teams/TeamExport.swift"
s = open(p).read()
open(p, "w").write(s.replace("if secret { left += given == nil ? 0 : 1 } else if let given", "if secret { left += given == nil ? 0 : 1 }; if let given", 1))
PY

# A zip cut short and closed again by hand.
protect Sources/LampBoardCore/Catalog/ZipArchive.swift
attack_swift "a partial zip taken for a whole one" "re-terminated with a forged end" 1 <<'PY'
p = "Sources/LampBoardCore/Catalog/ZipArchive.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard start <= at, start + size == at else", "guard start <= at, size >= 0 else", 1))
PY

# A mark on a slash, and the part after it is another part.
protect Sources/LampBoardCore/Catalog/ZipArchive.swift
attack_swift "a path of an archive parted by what it looks like" "a path that leaves, a link" 1 <<'PY'
p = "Sources/LampBoardCore/Catalog/ZipArchive.swift"
s = open(p).read()
open(p, "w").write(s.replace("let parts = PlainPath.parts(path)", "let parts = path.split(separator: \"/\", omittingEmptySubsequences: false).map(String.init)", 1))
PY

# A value over lines in a project's .env, and a line inside it.
protect Sources/LampBoardCore/Teams/DotEnv.swift
attack_swift "a value over lines edited inside" "› .env: no byte there is written again, what is new goes at its end" 1 "Team travel" <<'PY'
p = "Sources/LampBoardCore/Teams/DotEnv.swift"
s = open(p).read()
open(p, "w").write(s.replace("close >= end {", "close >= end, false {", 1))
PY

# A call from outside signed an hour ago.
protect Sources/LampBoardCore/Schedule/WebhookAuth.swift
attack_swift "a signed call taken whenever it comes" "a signature with its time" 1 <<'PY'
p = "Sources/LampBoardCore/Schedule/WebhookAuth.swift"
s = open(p).read()
open(p, "w").write(s.replace("<= Double(window) * 1000", "<= Double(window) * 2000", 1))
PY

# A team from outside with a program in it.
# A hidden folder where a shape takes any name (agents/.x/AGENTS.md): the shapes let it, only this
# says no; every other hidden path is none of a team's shapes either.
protect Sources/LampBoardCore/Catalog/TeamPackageFiles.swift
attack_swift "a hidden folder brought by a team from outside" "agents/.x/AGENTS.md: []" 1 "Catalog" <<'PY'
p = "Sources/LampBoardCore/Catalog/TeamPackageFiles.swift"
s = open(p).read()
open(p, "w").write(s.replace("if parts.contains(where: { $0.hasPrefix(\".\") }) { return \"is hidden, and a team from outside brings nothing hidden\" }", "", 1))
PY

# A first task's yes, taken from an agent.
protect Sources/LampBoardCore/Interview/FirstTask.swift
attack_swift "an agent's own words taken for the person's yes" "in their own words, on this task" 1 <<'PY'
p = "Sources/LampBoardCore/Interview/FirstTask.swift"
s = open(p).read()
open(p, "w").write(s.replace("message.isPersons, message.task == c.task", "message.task == c.task", 1))
PY

# A plan changed after its yes.
protect Sources/LampBoardCore/Interview/FirstTask.swift
attack_swift "a yes to other words taken for a yes to these" "a saved plan needs a yes to its own words" 1 <<'PY'
p = "Sources/LampBoardCore/Interview/FirstTask.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard let target, target == c.plan else { return nil }", "guard target != nil else { return nil }", 1))
PY

chapter "One protocol, every source"

# The conformance battery holds every source of the `v1` protocol to a contract
# written by hand. A field renamed in what a source writes must turn it red, and
# say which field. The client in the same Core would rename it too and keep
# reading, so only a contract written apart can notice (D174).
protect Sources/LampBoardCore/V1/V1Row.swift
attack_swift "a field of a row renamed in what a source writes" 'missing \"owner\"' 1 "v1 written contract" <<'PY'
p = "Sources/LampBoardCore/V1/V1Row.swift"
s = open(p).read().replace("        case source, owner\n", "        case source, owner = \"ownedBy\"\n", 1)
open(p, "w").write(s)
PY

chapter "Honest pushes (W4)"

# «Push oneste» (§6.2): what is already amber when a source starts is not news.
# A planner that forgets to remember it rings ten times at the first look.
protect Sources/LampBoardCore/Push/PushPlanner.swift
attack_swift "the announced memory emptied at the first look" "Ten amber rows at start are zero notifications" 1 <<'PY'
p = "Sources/LampBoardCore/Push/PushPlanner.swift"
s = open(p).read()
open(p, "w").write(s.replace("                memory.announced.insert(row.id)\n                memory.amberSince[row.id] = row.session.statusSince",
                             "                memory.amberSince[row.id] = row.session.statusSince", 1))
PY

# Amber after four seconds: a permission the agent answers itself is no alert.
protect Sources/LampBoardCore/Push/PushPlanner.swift
attack_swift "amber announced at once" "answered within four seconds never rings" 1 <<'PY'
p = "Sources/LampBoardCore/Push/PushPlanner.swift"
s = open(p).read()
open(p, "w").write(s.replace("public static let amberDelay: TimeInterval = 4", "public static let amberDelay: TimeInterval = 0", 1))
PY

# The device last used rings, the others quietly two minutes later (Q9).
protect Sources/LampBoardCore/Push/PushPlanner.swift
attack_swift "every device rings at once" "the other gets a quiet copy two minutes later" 1 <<'PY'
p = "Sources/LampBoardCore/Push/PushPlanner.swift"
s = open(p).read()
open(p, "w").write(s.replace("due: now.addingTimeInterval(othersAfter)", "due: now", 1))
PY

# A gone token (APNs 410) is the one answer that makes a source drop a device.
protect Sources/LampBoardCore/V1/RelayClient.swift
attack_swift "410 read as an ordinary refusal" "Each answer of the relay is one outcome" 1 <<'PY'
p = "Sources/LampBoardCore/V1/RelayClient.swift"
s = open(p).read()
open(p, "w").write(s.replace("case 410: return .gone(reason)", "case 410: return .refused(reason)", 1))
PY

# «Il relay non legge»: a source refuses to send a push whose bytes say what
# the envelope was meant to hide.
protect Sources/LampBoardCore/V1/RelayRequest.swift
attack_swift "a readable envelope let through" "A push that was never sealed is refused before it leaves" 1 <<'PY'
p = "Sources/LampBoardCore/V1/RelayRequest.swift"
s = open(p).read()
open(p, "w").write(s.replace("if secrets.contains(where: { Self.contains(Array(bytes), Array($0.utf8)) }) { throw Refusal.readable }", "", 1))
PY

chapter "Claude Code's word against its own transcript"

# A conversation Claude Code compacts while idle says `busy` in its file
# meanwhile, and that lit its row yellow for good on 2.3.0 (D177). The
# compaction's end must rest a row only the file lit: without the rule the
# recorded morning stays yellow and the suite must turn red.
protect Sources/LampBoardCore/Reducer/StateReducer.swift
attack_swift "an idle compaction that leaves its row working" "an idle compaction leaves the row at rest" 1 "A conversation compacted while idle" <<'PY'
p = "Sources/LampBoardCore/Reducer/StateReducer.swift"
s = open(p).read()
open(p, "w").write(s.replace("existing.baseStatus == .working, existing.litByFile {", "existing.baseStatus == .working, existing.litByFile, false {", 1))
PY

# And the way back when no hook comes at all: Claude Code's own `idle`, held a
# minute. With the threshold removed, the file's rest never outweighs a yellow.
protect Sources/LampBoardCore/Config/AppConfig.swift
attack_swift "a yellow the file's idle never rests" "outweighs a yellow nothing renews" 1 "A conversation compacted while idle" <<'PY'
p = "Sources/LampBoardCore/Config/AppConfig.swift"
s = open(p).read()
open(p, "w").write(s.replace("fileRestOutweighsWorkingAfter: TimeInterval = 60", "fileRestOutweighsWorkingAfter: TimeInterval = .infinity", 1))
PY

# Nor at once: a reading taken between a prompt and its `busy` must not rest it.
protect Sources/LampBoardCore/Config/AppConfig.swift
attack_swift "a yellow the file's first idle rests at once" "is not yet a rest" 1 "A conversation compacted while idle" <<'PY'
p = "Sources/LampBoardCore/Config/AppConfig.swift"
s = open(p).read()
open(p, "w").write(s.replace("fileRestOutweighsWorkingAfter: TimeInterval = 60", "fileRestOutweighsWorkingAfter: TimeInterval = 0", 1))
PY

chapter "When a session on another machine last spoke"

# The phone's first build showed a day and a half of silence as "13m": the
# probe dated every session by the newest file in its project's folder. When a
# session last spoke is the last timestamp in its own tail, read by the rule the
# Mac applies to its own transcripts; dropping that rule must turn the suite red.
protect Sources/LampBoardCore/Workspace/RemoteSessionsDecoder.swift
attack_swift "a remote session dated by its files, not by when it last spoke" "the tail's last spoken moment wins" 1 "When a session on another machine last spoke" "Lights read over ssh" <<'PY'
p = "Sources/LampBoardCore/Workspace/RemoteSessionsDecoder.swift"
s = open(p).read()
open(p, "w").write(s.replace("modifiedAt: spoken ?? Date(", "modifiedAt: Date(", 1))
PY

# And where nothing in the tail carries a time, the session's own file dates
# it: a neighbour in the same folder speaking must not move it.
protect Sources/LampBoardCore/Workspace/RemoteProbeScript.swift
attack_swift "a remote session dated by its project folder's newest file" "never a neighbour's" 1 <<'PY'
p = "Sources/LampBoardCore/Workspace/RemoteProbeScript.swift"
s = open(p).read()
old = "            activity = max(activity, os.path.getmtime(own))\n"
new = ("            for other in glob.glob(os.path.dirname(own) + \"/*.jsonl\"):\n"
       "                activity = max(activity, os.path.getmtime(other))\n")
open(p, "w").write(s.replace(old, new, 1))
PY

# Busy in Claude Code's file stays busy while background agents run after a
# turn ended: blue on the Mac, it was yellow on the phone. A decoder that trusts
# the file alone again, never reading the turn, must turn the suite red.
protect Sources/LampBoardCore/Workspace/RemoteSessionsDecoder.swift
attack_swift "a remote session working on its file's word alone" "is not yellow, whatever its file says" 1 "Lights read over ssh" "Remote sessions" <<'PY'
p = "Sources/LampBoardCore/Workspace/RemoteSessionsDecoder.swift"
s = open(p).read()
open(p, "w").write(s.replace('turnIsOpen: (record["contextTail"] as? String).flatMap {',
                             'turnIsOpen: (nil as String?).flatMap {', 1))
PY

# And that same session is blue, not resting: build 2 collapsed busy with the
# turn ended into idle, and the phone showed neutral what the Mac showed blue.
protect Sources/LampBoardCore/Workspace/LiveSession.swift
attack_swift "a remote session paused on background work drawn resting" "blue, as on the Mac" 1 "Adopting live sessions" "Lights read over ssh" <<'PY'
p = "Sources/LampBoardCore/Workspace/LiveSession.swift"
s = open(p).read()
open(p, "w").write(s.replace("return turnIsOpen == false ? .waiting : .working",
                             "return turnIsOpen == false ? .idle : .working", 1))
PY

# Claude Code writes `shell` once the turn is over and only a background shell
# runs (measured with build 3: five minutes of it, blue on the Mac, resting on
# the phone, which knew only `busy`). Reading it as idle again must turn red.
protect Sources/LampBoardCore/Workspace/LiveSession.swift
attack_swift "a remote session paused on a background shell drawn resting" "a background shell after the turn" 1 "Lights read over ssh" <<'PY'
p = "Sources/LampBoardCore/Workspace/LiveSession.swift"
s = open(p).read()
open(p, "w").write(s.replace("case .shell: return .waiting", "case .shell: return .idle", 1))
PY

# `waiting` in the file is amber on the phone, which re-reads the file at every
# look, and never on the Mac's rows: their hooks carry the question and its way
# back, and a dialog closed fires no hook. Amber from the file there must turn red.
protect Sources/LampBoardCore/Workspace/LiveSession.swift
attack_swift "amber from the file lit on a row its hooks keep" "amber is the hooks'" 1 "Adopting live sessions" <<'PY'
p = "Sources/LampBoardCore/Workspace/LiveSession.swift"
s = open(p).read()
open(p, "w").write(s.replace("statusFromFile == .awaiting ? .idle : statusFromFile", "statusFromFile", 1))
PY

# The context windows live twice: the contract check-contract.sh holds against
# Claude Code's binary, and the table the panel divides by. One copy corrected
# alone (Claude Code 2.1.302 and claude-haiku-5-5, 17/10/2026) must turn red.
protect Sources/LampBoardCore/Transcript/ContextReading.swift
attack_swift "a context window corrected in one copy of the table only" "the contract says" 1 "Context saturation" <<'PY'
p = "Sources/LampBoardCore/Transcript/ContextReading.swift"
s = open(p).read()
open(p, "w").write(s.replace('"claude-haiku-5-5": 1_000_000,\n', "", 1))
PY

chapter "A device's actions on another machine"

# End from a phone (W3, L.H6): the process is found by its session file, and a
# pid reused since the file was written is another program. Without the start
# check the script ends whatever now has that pid, and the suite must say so.
protect Sources/LampBoardCore/Live/RemoteEnd.swift
attack_swift "End that signals a reused pid" "a reused pid: not it" 1 "A device's actions on a machine" <<'PY'
p = "Sources/LampBoardCore/Live/RemoteEnd.swift"
s = open(p).read()
open(p, "w").write(s.replace(" and started_at(pid) == start:", ":", 1))
PY

# Move with its lock (H1.5-3): a second Move of the same conversation, from
# another device or the Mac, ends nothing while the first holds the lock.
protect Sources/LampBoardCore/Live/RemoteMove.swift
attack_swift "a second Move that does not see the first one's lock" "the second is refused" 1 "A device's actions on a machine" <<'PY'
p = "Sources/LampBoardCore/Live/RemoteMove.swift"
s = open(p).read()
open(p, "w").write(s.replace("        if not take():\n", "        if False:\n", 1))
PY

# The permission mode of a start (D169, D202). Each way a start could lose it,
# or take one the person did not choose, must turn the suite red.
protect Sources/LampBoardCore/Live/NewSession.swift
attack_swift "a start nobody gave a mode left in Claude Code's own" "Nothing stored is Auto" 1 <<'PY'
p = "Sources/LampBoardCore/Live/NewSession.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard let raw else { return .auto }", "guard let raw else { return .ask }", 1))
PY

protect Sources/LampBoardCore/Live/NewSession.swift
attack_swift "a stored value nobody knows read as Auto" "one nobody knows asks" 1 <<'PY'
p = "Sources/LampBoardCore/Live/NewSession.swift"
s = open(p).read()
open(p, "w").write(s.replace("return Permissions(rawValue: raw) ?? .ask", "return Permissions(rawValue: raw) ?? .auto", 1))
PY

protect Sources/LampBoardCore/Live/NewSession.swift
attack_swift "an explicit Ask left to the machine's own settings" "an explicit Ask is said to Claude Code" 1 <<'PY'
p = "Sources/LampBoardCore/Live/NewSession.swift"
s = open(p).read()
open(p, "w").write(s.replace('case .ask: return "manual"', "case .ask: return nil", 1).replace(
    'case .auto, .ask: return "--permission-mode " + (mode ?? "")', 'case .auto, .ask: return mode.map { "--permission-mode " + $0 } ?? "--verbose"', 1))
PY

protect Sources/LampBoardCore/Live/NewSession.swift Sources/LampBoardCore/Live/StartLine.swift
attack_swift "a mode given to another agent" "No other agent is given a mode" 1 <<'PY'
p = "Sources/LampBoardCore/Live/NewSession.swift"
s = open(p).read()
s = s.replace("agent.isClaudeCode ? permissions.mode : nil", "permissions.mode", 1)
open(p, "w").write(s)
p = "Sources/LampBoardCore/Live/StartLine.swift"
s = open(p).read()
open(p, "w").write(s.replace("let bare = claudeLine(start, saysMode: false) else", "let bare = Optional(line) else", 1))
PY

# A Claude Code that does not know the mode ends before it starts: the flag goes
# only to one whose help lists it, wherever else the word appears.
protect Sources/LampBoardCore/Live/StartLine.swift
attack_swift "the mode said to a Claude Code that does not offer it" "does not offer the mode" 1 <<'PY'
p = "Sources/LampBoardCore/Live/StartLine.swift"
s = open(p).read()
open(p, "w").write(s.replace("END{exit 1-y}", "END{exit 0}", 1))
PY

protect Sources/LampBoardCore/Live/StartLine.swift
attack_swift "the help read past the choices of --permission-mode" "does not offer the mode" 1 <<'PY'
p = "Sources/LampBoardCore/Live/StartLine.swift"
s = open(p).read()
open(p, "w").write(s.replace("/^ *-/{f=0} ", "", 1))
PY

protect Sources/LampBoardCore/Live/StartLine.swift
attack_swift "a start without its mode that says nothing" "one line says so" 1 <<'PY'
p = "Sources/LampBoardCore/Live/StartLine.swift"
s = open(p).read()
open(p, "w").write(s.replace('else echo \\"\\(notice)\\"; \\(bare); fi', 'else \\(bare); fi', 1))
PY

protect Sources/LampBoardCore/Live/LiveTarget.swift
attack_swift "a session that ends when closed started with no mode" "ends when closed and one in the background" 1 <<'PY'
p = "Sources/LampBoardCore/Live/LiveTarget.swift"
s = open(p).read()
open(p, "w").write(s.replace("start.saidMode == nil else", "true else", 1))
PY

protect Sources/LampBoardCore/Live/LiveLaunch.swift
attack_swift "a background start with no mode" "ends when closed and one in the background" 1 <<'PY'
p = "Sources/LampBoardCore/Live/LiveLaunch.swift"
s = open(p).read()
open(p, "w").write(s.replace("if let word = permissions.mode {", "if let word = permissions.mode, word.isEmpty {", 1))
PY

protect Sources/LampBoardCore/V1/MacNodeLink.swift
attack_swift "the phone starting in Bypass unasked" "never in Bypass unasked" 1 <<'PY'
p = "Sources/LampBoardCore/V1/MacNodeLink.swift"
s = open(p).read()
open(p, "w").write(s.replace("return mode == .bypass ? .auto : mode", "return mode", 1))
PY

protect Sources/LampBoardCore/Menus/StartMenus.swift
attack_swift "a menu with no Auto where Settings start in another mode" "every start has Auto beside skipping" 1 <<'PY'
p = "Sources/LampBoardCore/Menus/StartMenus.swift"
s = open(p).read()
open(p, "w").write(s.replace("startsIn == .auto ? []", "true ? []", 1))
PY

# A session whose Auto paused to ask waits for the person, whatever its mode says.
protect Sources/LampBoardCore/Reducer/StateReducer.swift
attack_swift "a paused Auto that does not wait" "whose Auto paused to ask waits" 1 <<'PY'
p = "Sources/LampBoardCore/Reducer/StateReducer.swift"
s = open(p).read()
open(p, "w").write(s.replace("            case .permissionPrompt, .agentNeedsInput, .elicitationDialog:\n                return .awaiting",
                             "            case .permissionPrompt, .agentNeedsInput, .elicitationDialog:\n                return signal.permissionMode == \"auto\" ? nil : .awaiting", 1))
PY

# Resume only what no process holds (H1.4-7, R5-3): a second writer forks the
# conversation. A check that always finds it free must turn the suite red.
protect Sources/LampBoardCore/Live/NodeActions.swift
attack_swift "a Resume of a conversation a live process holds" "held: refused before tmux is touched" 1 "A device's actions on a machine" <<'PY'
p = "Sources/LampBoardCore/Live/NodeActions.swift"
s = open(p).read()
open(p, "w").write(s.replace("                sys.exit(4)\n", "                sys.exit(0)\n", 1))
PY

# Never a second `claude attach` (D130): the lock held by whoever waits for the
# attach. Taken away, a second window attaches beside the first.
protect Sources/LampBoardCore/Live/BackgroundAttach.swift
attack_swift "a second claude attach beside the first" "the second is refused" 1 "A device's actions on a machine" <<'PY'
p = "Sources/LampBoardCore/Live/BackgroundAttach.swift"
s = open(p).read()
open(p, "w").write(s.replace("fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)", "pass", 1))
PY

# W5, the Mac's side of a node with lampd (§2.3, §2.9, §2.12, §6.2). The
# tunnel that does not step aside for lampd's socket would wait for ever on its
# own hooks' port.
protect Sources/LampBoardCore/V1/MacNodeSync.swift
attack_swift "a tunnel that never steps aside for lampd's socket" "lampd holding the hooks' port" 1 <<'PY'
p = "Sources/LampBoardCore/V1/MacNodeSync.swift"
s = open(p).read()
open(p, "w").write(s.replace("watch == .secondary || (lampdInstalled && !primaryBound.isEmpty)", "watch == .secondary", 1))
PY

# «Il nodo non comanda il Mac» on the Mac's side: a route of the Mac's own,
# forwarded by a node's lampd, taken as if it came from this Mac.
protect Sources/LampBoardCore/V1/MacNodeSync.swift
attack_swift "a Mac that takes its own routes from a node" "Il nodo non comanda il Mac" 1 <<'PY'
p = "Sources/LampBoardCore/V1/MacNodeSync.swift"
s = open(p).read()
open(p, "w").write(s.replace('            return .refuse("\\(path) is the Mac\'s own route: never from another machine")\n', "            return .take\n", 1))
PY

# E3: an event that arrived both ways during a switch counted twice.
protect Sources/LampBoardCore/V1/MacNodeSync.swift
attack_swift "an event forwarded twice counted twice" "An event lampd forwarded counts once" 1 <<'PY'
p = "Sources/LampBoardCore/V1/MacNodeSync.swift"
s = open(p).read()
open(p, "w").write(s.replace("        guard seen.insert(id).inserted else { return false }\n", "        seen.insert(id)\n", 1))
PY

# D48 with lampd: the repair that rewrites hook.sh and its token over the one
# lampd adopted would put out every live session's colours there.
protect Sources/LampBoardCore/Setup/HookRepair.swift
attack_swift "the D48 repair rewriting the hooks of a node with lampd" "D48 with lampd on the node" 1 <<'PY'
p = "Sources/LampBoardCore/Setup/HookRepair.swift"
s = open(p).read()
open(p, "w").write(s.replace("        lampdInstalled ? nil : verdict\n", "        verdict\n", 1))
PY

# "Ask at once when away": an ask held 55 s on a panel nobody sees.
protect Sources/LampBoardCore/Permission/PermissionGate.swift
attack_swift "an ask held for the panel while the person is away" "held for the panel only while the person is at the Mac" 1 <<'PY'
p = "Sources/LampBoardCore/Permission/PermissionGate.swift"
s = open(p).read()
open(p, "w").write(s.replace("public static func holds(away: Bool) -> Bool { !away }", "public static func holds(away: Bool) -> Bool { true }", 1))
PY

# Read both ways: a read of yesterday's answer on the phone putting out
# today's green in the panel.
protect Sources/LampBoardCore/V1/MacNodeSync.swift
attack_swift "a read of an earlier answer putting out a newer one" "never a newer answer" 1 <<'PY'
p = "Sources/LampBoardCore/V1/MacNodeSync.swift"
s = open(p).read()
open(p, "w").write(s.replace("row.readySince.map({ readAt >= $0 })", "row.readySince.map({ readAt >= $0 || readAt < $0 })", 1))
PY

# 2.4.0: the tunnel's ssh with `-N` runs no command, so `lampd mac-link` never
# started and the node never heard from the Mac.
protect Sources/LampBoardCore/V1/MacNodeLink.swift
attack_swift "the tunnel's ssh told to run no command" "no -N, the command last" 1 <<'PY'
p = "Sources/LampBoardCore/V1/MacNodeLink.swift"
s = open(p).read()
open(p, "w").write(s.replace("        SSHHardening.options + [\n", '        ["-N"] + SSHHardening.options + [\n', 1))
PY

# D215: a result that says success is a success, whatever the process exits with.
protect Sources/LampBoardCore/Registro/RunFailure.swift
attack_swift "a success judged by its exit" "a result that says success is a success whatever the exit" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/RunFailure.swift"
s = open(p).read()
open(p, "w").write(s.replace('if succeeded(trace.result) { return refused ? refusal : nil }', 'if succeeded(trace.result), trace.exitCode == 0 { return refused ? refusal : nil }', 1))
PY

# D215: the structured fields decide before any words.
protect Sources/LampBoardCore/Run/ClaudeErrorEvidence.swift
attack_swift "the typed fields of an API error not read" "E-F6" 1 <<'PY'
p = "Sources/LampBoardCore/Run/ClaudeErrorEvidence.swift"
s = open(p).read()
open(p, "w").write(s.replace('if let kind, let cls = Self.kinds[kind] { return (cls, nil) }', '', 1))
PY

# D215: an MCP server's 401 signs nobody out.
protect Sources/LampBoardCore/Registro/RunFailure.swift
attack_swift "a tool's stderr read beside the provider's words" "what is not the provider's is not read" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/RunFailure.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard !trace.worked, trace.signal == nil,', 'guard trace.signal == nil,', 1))
PY

# E22: U+2028 is a character of a JSON string, not the end of a line.
protect Sources/LampBoardCore/Run/ClaudeStreamReader.swift
attack_swift "a record split at U+2028" "a line ends at a newline and at nothing else" 1 <<'PY'
p = "Sources/LampBoardCore/Run/ClaudeStreamReader.swift"
s = open(p).read()
open(p, "w").write(s.replace('text.utf8.split(separator: 0x0A).map { String(decoding: $0.last == 0x0D ? $0.dropLast() : $0, as: UTF8.self) }', 'text.split(whereSeparator: \\.isNewline).map(String.init)', 1))
PY

# D215: what a process prints sends the person to the provider's own site and nowhere else.
protect Sources/LampBoardCore/Registro/RunFailurePatterns.swift
attack_swift "a sign-in link to anybody's site" "on the provider" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/RunFailurePatterns.swift"
s = open(p).read()
open(p, "w").write(s.replace('(?:[a-z0-9-]+\\.)*(?:claude\\.ai', '(?:[a-z0-9.-]*)(?:claude\\.ai', 1))
PY

# D250: a record whose newline is not written is not there.
protect Sources/LampBoardCore/RunLog/RunLogPager.swift
attack_swift "half a record served" "A record that is being written" 1 <<'PY'
p = "Sources/LampBoardCore/RunLog/RunLogPager.swift"
s = open(p).read()
open(p, "w").write(s.replace('private func lastEnd() throws -> Int { try start(before: size) }', 'private func lastEnd() throws -> Int { size }', 1))
PY

# D250: the numbers have no hole, or it is said.
protect Sources/LampBoardCore/RunLog/RunLogPager.swift
attack_swift "a hole between two pages not said" "A hole in the numbers" 1 <<'PY'
p = "Sources/LampBoardCore/RunLog/RunLogPager.swift"
s = open(p).read()
open(p, "w").write(s.replace('Order(previous: start == 0 ? 0 : try seq(endingAt: start))', 'Order(previous: start == 0 ? 0 : nil)', 1))
PY

# D250: a key printed on many lines is on none of them.
protect Sources/LampBoardCore/RunLog/RunLogLines.swift
attack_swift "a private key kept line by line" "A private key on lines of its own" 1 <<'PY'
p = "Sources/LampBoardCore/RunLog/RunLogLines.swift"
s = open(p).read()
open(p, "w").write(s.replace('                inKey = true\n', '                inKey = false\n', 1))
PY

# D250: an unended line may end halfway through a credential.
protect Sources/LampBoardCore/RunLog/RunLogLines.swift
attack_swift "half a credential put in the log" "An unended line shows nothing" 1 <<'PY'
p = "Sources/LampBoardCore/RunLog/RunLogLines.swift"
s = open(p).read()
open(p, "w").write(s.replace('while let last = bytes.last, last != 0x20, last != 0x09 { bytes.removeLast() }', '', 1))
PY

# D252: fifteen minutes.
protect Sources/LampBoardCore/RunLog/RunSilence.swift
attack_swift "a run called critical a moment late" "the levels, and where each begins" 1 <<'PY'
p = "Sources/LampBoardCore/RunLog/RunSilence.swift"
s = open(p).read()
open(p, "w").write(s.replace('if age >= critical', 'if age > critical', 1))
PY

# D252: the last wait is the one meant.
protect Sources/LampBoardCore/RunLog/RunSilence.swift
attack_swift "an earlier wait outliving a later one" "the last wait counts" 1 <<'PY'
p = "Sources/LampBoardCore/RunLog/RunSilence.swift"
s = open(p).read()
open(p, "w").write(s.replace('decisions.last { $0.decision != .dismissed }', 'decisions.first { $0.decision != .dismissed }', 1))
PY

# ADR-69, B1: a deadline that runs whatever the act is.
protect Sources/LampBoardCore/Registro/RegistroRules.swift
attack_swift "a deadline that runs an act the rule calls outward" "a destructive or outward act is held, never run" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroRules.swift"
s = open(p).read()
open(p, "w").write(s.replace(",\n              act.actClass == .reversible\n", "\n", 1))
PY

# The person, 28 November 2026: «no call to action to resolve, only one to
# postpone». A broken item that asks a gesture must offer it.
protect Sources/LampBoardCore/Registro/ItemFacts.swift
attack_swift "a broken item that asks a hand and offers only to put it off" "offers only to put it off" 1 "ItemPage" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemFacts.swift"
s = open(p).read()
open(p, "w").write(s.replace("{ out += [.did, .snooze] }", "{ out += [.snooze] }", 1))
PY

# The real Inbox, the same day: three questions asked, the last one caught.
protect Sources/LampBoardCore/Registro/TurnCapture.swift
attack_swift "only the last of several numbered questions caught" "every numbered question at the end of a turn" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/TurnCapture.swift"
s = open(p).read()
open(p, "w").write(s.replace("if list.count > 1, list.contains", "if list.count > 99, list.contains", 1))
PY

# The loops bench, 29 November 2026: the net read a turn the executor had read,
# and the person's answer, given in between, was gone (D206).
protect Sources/LampBoardCore/Registro/AnswerOnce.swift
attack_swift "a question read again after its answer taken for a new one" "the answer stands, whatever the turn's ids" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/AnswerOnce.swift"
s = open(p).read()
open(p, "w").write(s.replace('if let closed = entry.closed { return at <= closed.at }', 'if entry.closed != nil { return false }', 1))
PY

# The same turn by two roads, the net first.
protect Sources/LampBoardCore/Registro/TurnCapture.swift
attack_swift "a turn known only by the road it was read by" "the provider's id says it is the same turn" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/TurnCapture.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard let id = turn.providerId else {', 'guard let id = turn.providerId, id.isEmpty else {', 1))
PY

# And another conversation's, while that answer is on its way.
protect Sources/LampBoardCore/Registro/AnswerOnce.swift
attack_swift "another conversation's same words voiding an answer on its way" "do not void an answer still on its way" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/AnswerOnce.swift"
s = open(p).read()
open(p, "w").write(s.replace('item.caught && !sameConversation(entry.item, item)', 'item.caught && sameConversation(entry.item, item)', 1))
PY

# A question answered before the net reads the turn it was asked in is asked again.
protect Sources/LampBoardCore/Registro/AnswerOnce.swift
attack_swift "asked properly judged when it is read" "is judged when its words were said" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/AnswerOnce.swift"
s = open(p).read()
open(p, "w").write(s.replace('entry.closed.map({ at <= $0.at }) ?? true, at.timeInterval', 'entry.isOpen, at.timeInterval', 1))
PY

# Q3: two devices, two answers, both said done.
protect Sources/LampBoardCore/Registro/AnswerOnce.swift
attack_swift "a second answer taken in silence" "a second answer is refused with the first one said" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/AnswerOnce.swift"
s = open(p).read()
open(p, "w").write(s.replace('if takesAnswer(seq: seq, at: at), isOpen || stuck {', 'if isOpen || stuck || closed != nil {', 1))
PY

# An answer with its agent, not settled: another conversation's words must not take the item (D197, D206).
protect Sources/LampBoardCore/Registro/AnswerOnce.swift
attack_swift "another conversation's words taking an item its agent has" "do not void an answer still on its way" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/AnswerOnce.swift"
s = open(p).read()
open(p, "w").write(s.replace('(undelivered(entry) || entry.isPending)', 'undelivered(entry)', 1))
PY

# 2.6.2's numbers in the options' ids (D206) and the versions (D200): the page 2.6.2
# drew must not press the next question's option.
protect Sources/LampBoardCore/Registro/ItemVersion.swift
attack_swift "a version with the number 2.6.2 gave to the question before" "the next one is past its number" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/ItemVersion.swift"
s = open(p).read()
open(p, "w").write(s.replace('version = max(version, item.options.compactMap(\\.mark).max() ?? 0) + 1', 'version += 1', 1))
PY

# Z1: an item its director had settled stayed broken (D207).
protect Sources/LampBoardCore/Teams/AssignedWork.swift
attack_swift "a block its director answered called work nobody picks up" "said by it once it wrote" 1 <<'PY'
p = "Sources/LampBoardCore/Teams/AssignedWork.swift"
s = open(p).read()
open(p, "w").write(s.replace(' || entry.directorNote != nil', '', 1))
PY

# And a project named after the worktree its session happened to be in.
protect Sources/LampBoardCore/Registro/PlainText.swift
attack_swift "a worktree taken for a project" "a worktree's session belongs to its repository" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/PlainText.swift"
s = open(p).read()
open(p, "w").write(s.replace('folder.range(of: "/.claude/worktrees/")', 'folder.range(of: "/.claude/nowhere/")', 1))
PY

# A Mac going to sleep says what waits among the sessions: taken for the
# Registro's, its push opened an empty Inbox (P1, 29 November 2026).
protect Sources/LampBoardCore/V1/PushEnvelope.swift
attack_swift "every push with no session taken for the Inbox's" "what a push with no session is about" 1 <<'PY'
p = "Sources/LampBoardCore/V1/PushEnvelope.swift"
s = open(p).read()
open(p, "w").write(s.replace("? .inbox : .sessions\n    }", "? .inbox : .inbox\n    }", 1))
PY

# ADR-69, B3: «situazione?» typed in the conversation closing the question.
protect Sources/LampBoardCore/Registro/RegistroFold.swift
attack_swift "a free message that closes a question" "B3: a message in the conversation touches" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroFold.swift"
s = open(p).read()
open(p, "w").write(s.replace("                    entry.messageAt = at\n", "                    entry.closed = (.answered, at)\n", 1))
PY

# ADR-69, P10 in the domain: the guard that lets root through.
protect Sources/LampBoardCore/Registro/OnlyYouGuard.swift
attack_swift "a guard that lets sudo through" "Guard: sudo, a store submission" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/OnlyYouGuard.swift"
s = open(p).read()
open(p, "w").write(s.replace('(/usr/bin/|/bin/)?sudo(\\s|$)', '(/usr/bin/|/bin/)?sudoNEVER(\\s|$)', 1))
PY

# ADR-69, Q8: a role in an Org chart team writing straight to the person.
protect Sources/LampBoardCore/Registro/RegistroRules.swift
attack_swift "a role that bypasses its director" "Q8: in Org chart a role's «only you»" 1 <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroRules.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard mode == .org, let director,", "guard mode == .flat, let director,", 1))
PY

# D223: Change team writing a skill's script over with the nothing it read of it.
protect Sources/LampBoardCore/Teams/TeamWriter.swift
attack_swift "a team's script written empty" "· Team merge › A Mac of before this sends a script" 1 "Team merge" <<'PY'
p = "Sources/LampBoardCore/Teams/TeamWriter.swift"
s = open(p).read()
open(p, "w").write(s.replace("if bytes.isEmpty, !isText(path), there != nil { continue }", "", 1))
PY

protect Sources/LampBoardCore/Teams/TeamDraft.swift
attack_swift "a team's files written from nothing, the person's own keys lost" "· Team merge › Nothing edited: every file is as it was" 1 "Team merge" <<'PY'
p = "Sources/LampBoardCore/Teams/TeamDraft.swift"
s = open(p).read()
open(p, "w").write(s.replace("before = files.isEmpty ? nil : team", "before = nil", 1))
PY

# D224: a blank line or a margin comment ending a role's block, which then went to the role above.
protect Sources/LampBoardCore/Teams/TeamMerge.swift
attack_swift "a leaving role's rights given to the role above it" "· Team merge › A role that leaves gives its rights to nobody" 1 "Team merge" <<'PY'
p = "Sources/LampBoardCore/Teams/TeamMerge.swift"
s = open(p).read()
open(p, "w").write(s.replace("loose(line) ? goesOn[i] : inside(line) {", "loose(line) ? goesOn[i] && false : inside(line) {", 1))
PY

protect Sources/LampBoardCore/Teams/TeamMerge.swift
attack_swift "a save that reads back as another team let through" "· Team merge › The second wall" 1 "Team merge" <<'PY'
p = "Sources/LampBoardCore/Teams/TeamMerge.swift"
s = open(p).read()
open(p, "w").write(s.replace("        let check = TeamFormat.check(files: files, folder: folder)\n", "        if !files.isEmpty { return nil }\n        let check = TeamFormat.check(files: files, folder: folder)\n", 1))
PY

protect Sources/LampBoardCore/Teams/TeamMerge.swift
attack_swift "the old manager left out of the includes" "· Team merge › TEAM.md's own keys keep their blocks" 1 "Team merge" <<'PY'
p = "Sources/LampBoardCore/Teams/TeamMerge.swift"
s = open(p).read()
open(p, "w").write(s.replace("team.role(old.manager) != nil { new.insert(old.manager) }", "team.role(old.manager) == nil { new.insert(old.manager) }", 1))
PY

protect Sources/LampBoardCore/Teams/TeamDraft.swift
attack_swift "a draft over files that never asks the wall" "· Team merge › The wall runs for a draft over files" 1 "Team merge" <<'PY'
p = "Sources/LampBoardCore/Teams/TeamDraft.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard before != nil else { return nil }", "guard before == nil else { return nil }", 1))
PY

protect Sources/LampBoardCore/Teams/TeamDraft.swift
attack_swift "a sheet whose problems leave the wall out" "· Team merge › The wall runs for a draft over files" 1 "Team merge" <<'PY'
p = "Sources/LampBoardCore/Teams/TeamDraft.swift"
s = open(p).read()
open(p, "w").write(s.replace("if out.isEmpty, let before, let why = refusal(slug: before.slug) { out.append(why) }", "", 1))
PY

protect Sources/LampBoardCore/Teams/TeamMerge.swift
attack_swift "a wall that counts roles instead of naming them" "· Team merge › The second wall: what would read otherwise" 1 "Team merge" <<'PY'
p = "Sources/LampBoardCore/Teams/TeamMerge.swift"
s = open(p).read()
open(p, "w").write(s.replace("if !lost.isEmpty || !gained.isEmpty {", "if team.roles.count != read.roles.count {", 1))
PY

chapter "LampBoard as an app (D194)"

protect Sources/LampBoardCore/App/AppLaunch.swift
attack_swift "a test's instance in the Dock" "a test's never is, unless it asks" 1 <<'PY'
p = "Sources/LampBoardCore/App/AppLaunch.swift"
s = open(p).read()
open(p, "w").write(s.replace("if isFakeHome || port != defaultPort || headless { return .quiet }", "if headless { return .quiet }", 1))
PY

protect Sources/LampBoardCore/App/AppLaunch.swift
attack_swift "a launch behind the person's work taken for theirs" "or the person" 1 <<'PY'
p = "Sources/LampBoardCore/App/AppLaunch.swift"
s = open(p).read()
open(p, "w").write(s.replace("if startedByLaunchServices, !isActive { return .background }", "", 1))
PY

protect Sources/LampBoardCore/App/AppLaunch.swift
attack_swift "a person's launch that restores only the lights" "The person opening it opens the Hub" 1 <<'PY'
p = "Sources/LampBoardCore/App/AppLaunch.swift"
s = open(p).read()
open(p, "w").write(s.replace("        case .person:\n            return LaunchPlan(hub: .open,", "        case .person:\n            return LaunchPlan(hub: was == .closed ? .no : .open,", 1))
PY

protect Sources/LampBoardCore/App/AppLaunch.swift
attack_swift "lights that stay away while the Hub is on another Space" "on another Space" 1 "The app" <<'PY'
p = "Sources/LampBoardCore/App/AppLaunch.swift"
s = open(p).read()
open(p, "w").write(s.replace("!appIsHidden && isOnThisSpace }", "!appIsHidden }", 1))
PY

protect Sources/LampBoardCore/App/AppLaunch.swift
attack_swift "a quit that ends a session without asking" "A quit asks only a person" 1 <<'PY'
p = "Sources/LampBoardCore/App/AppLaunch.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard cause == .person, !ending.isEmpty else { return nil }", "guard cause == .person, ending.count > 1 else { return nil }", 1))
PY

protect Sources/LampBoardCore/App/AppLaunch.swift
attack_swift "a zero on the Dock" "nothing at zero" 1 <<'PY'
p = "Sources/LampBoardCore/App/AppLaunch.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard let needsYou, needsYou > 0 else { return nil }", "guard let needsYou else { return nil }", 1))
PY

protect Sources/LampBoardCore/App/AppMenus.swift
attack_swift "a menu key the panel's round holds already" "No key is two things" 1 <<'PY'
p = "Sources/LampBoardCore/App/AppMenus.swift"
s = open(p).read()
open(p, "w").write(s.replace('AppKey("l", [.control, .command])', 'AppKey("l", [.shift, .command])', 1))
PY

protect Sources/LampBoardCore/App/AppMenus.swift
attack_swift "a key without ⌘ taken from the terminal" "The menu bar takes no key without" 1 <<'PY'
p = "Sources/LampBoardCore/App/AppMenus.swift"
s = open(p).read()
open(p, "w").write(s.replace('.item(.team, "Show the team")', '.item(.team, "Show the team", AppKey("t", .control))', 1))
PY

protect Sources/LampBoardCore/App/SelectionMenus.swift
attack_swift "an entry the conversation cannot do, offered" "Session is the conversation's own menu" 1 <<'PY'
p = "Sources/LampBoardCore/App/SelectionMenus.swift"
s = open(p).read()
open(p, "w").write(s.replace("return Line(.item(command, title, checked: checked, enabled: false, shortcut: shortcut), why: enabled ? why(command) : nil)",
                             "return Line(.item(command, title, checked: checked, enabled: true, shortcut: shortcut), why: nil)", 1))
PY

# Whatever happened above, the binaries must match the sources again.
swift build > /dev/null 2>&1

fi

# ═════════════════════════════════════════════════════════════════════════════
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--ios" ]; then

chapter "The Core builds for iOS"

# The Core is the iPhone and iPad app's as it is. A framework only the Mac has,
# imported where the Core can see it, must stop the build for the simulator.
protect Sources/LampBoardCore/Update/ReleaseVersion.swift
attack_platform Scripts/test-ios.sh "a Mac-only framework imported into the Core" "'AppKit'" <<'PY'
p = "Sources/LampBoardCore/Update/ReleaseVersion.swift"
s = open(p).read()
open(p, "w").write("import AppKit\n" + s)
PY

fi

# ═════════════════════════════════════════════════════════════════════════════
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--linux" ]; then

chapter "The Core builds and tests on Linux"

# The Core is also the Linux service's. Darwin, imported with no condition,
# compiles on every Mac and on no Linux machine: the Linux gate must say so.
# Where there is no container engine (the test Mac) this one is not attacked;
# `Scripts/bite.sh --linux` runs it on a machine that has one.
protect Sources/LampBoardCore/Update/ReleaseVersion.swift
attack_platform Scripts/test-linux.sh "Darwin imported into the Core with no condition" "'Darwin'" <<'PY'
p = "Sources/LampBoardCore/Update/ReleaseVersion.swift"
s = open(p).read()
open(p, "w").write("import Darwin\n" + s)
PY

# A suite misspelled in a script ran nothing, and the script was green.
protect Scripts/test-linux.sh
attack_platform Scripts/test-linux.sh "a suite misspelled in a Linux run" "nothing is called" <<'PY'
p = "Scripts/test-linux.sh"
s = open(p).read()
open(p, "w").write(s.replace("\"Running a tool\" < /dev/null", "\"Runing a tool\" < /dev/null", 1))
PY

# A tool run that leaves its pipe open: on Linux one descriptor per run, which
# killed lampd at the 1024 limit after two hours on the Linux machine.
protect Sources/LampBoardCore/System/Command.swift
attack_platform Scripts/test-linux.sh "a tool run that leaves its pipe open" "descriptors open" <<'PY'
p = "Sources/LampBoardCore/System/Command.swift"
s = open(p).read()
open(p, "w").write(s.replace("            try? pipe.fileHandleForReading.close()\n", "", 1))
PY

# A row's card beside the whole window: in the Hub it opened past the window's
# right edge, a screen away from the row (25 October 2026). The placement is the
# Core's, so the Linux build runs its suite.
protect Sources/LampBoardCore/Models/TooltipPlacement.swift
attack_platform Scripts/test-linux.sh "a row's card beside the whole Hub" "never over the row it explains" <<'PY'
p = "Sources/LampBoardCore/Models/TooltipPlacement.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard !besideWindow, let item else { return window }\n        return item", "return window", 1))
PY

# A team's director lost among the project's conversations: the project page
# and the column list it first, as the approved mock does (28 November 2026).
protect Sources/LampBoardCore/Teams/ProjectPage.swift
attack_platform Scripts/test-linux.sh "the director's conversation listed where it came" "the director's first, the others as they came" <<'PY'
p = "Sources/LampBoardCore/Teams/ProjectPage.swift"
s = open(p).read()
open(p, "w").write(s.replace("        return [director] + out\n", "        return ids\n", 1))
PY

# A pid of another user taken for the session without its start time: after a
# reboot root's tailscaled kept a dead session's row, and the Hub said the
# conversation was open twice (21 October 2026).
protect Sources/LampBoardCore/Workspace/RemoteProbeScript.swift
attack_platform Scripts/test-linux.sh "a reused pid of another user taken for the session" "a reused pid, not alive" <<'PY'
p = "Sources/LampBoardCore/Workspace/RemoteProbeScript.swift"
s = open(p).read()
old = "            # the start time below is asked all the same.\n            pass\n"
open(p, "w").write(s.replace(old, "            # the start time below is asked all the same.\n            return True\n", 1))
PY

# A project's heading dragged as if it were one of its conversations: in the
# Hub it named whichever came first, and the conversations' own lines could not
# be dragged at all (25 October 2026).
protect Sources/LampBoardCore/Peer/SessionMention.swift
attack_platform Scripts/test-linux.sh "a project's heading dragged as one of its conversations" "the project is not one of its conversations" <<'PY'
p = "Sources/LampBoardCore/Peer/SessionMention.swift"
s = open(p).read()
open(p, "w").write(s.replace("        guard row.count == 1 else { return nil }\n", "", 1))
PY

# An answer is done when something settles it, never because time passed (D197):
# an absence is not a green.
protect Sources/LampBoardCore/Registro/ItemShape.swift
attack_platform Scripts/test-linux.sh "an answer that time moves to done" "after 180.0 min" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemShape.swift"
s = open(p).read()
open(p, "w").write(s.replace('if entry.isPending { return ItemPlace(ask, .waiting, .agent, folded: folded) }', 'if entry.isPending, now.timeIntervalSince(closed.at) < 7200 { return ItemPlace(ask, .waiting, .agent, folded: folded) }', 1))
PY

# A picture's id names only what it holds (D197): one that may be a path is a file
# read or written anywhere.
protect Sources/LampBoardCore/Registro/ItemThread.swift
attack_platform Scripts/test-linux.sh "a picture's id that may be a path" "../../etc/passwd" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemThread.swift"
s = open(p).read()
open(p, "w").write(s.replace('#"^[0-9a-f]{32}\\.(png|jpg|gif|webp|heic)$"#', '#"^.+$"#', 1))
PY

# An answer to what an item asked before is not an answer to what it asks now (D200).
protect Sources/LampBoardCore/Registro/ItemVersion.swift
attack_platform Scripts/test-linux.sh "an answer to the old question taken for the new one" "the words as they were read" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemVersion.swift"
s = open(p).read()
open(p, "w").write(s.replace('said < self.version else { return nil }', 'said < 0 else { return nil }', 1))
PY

# An app of 2.6 says which version it read by the option's id (D200): the same id on
# both versions, and its old press answers the new question.
protect Sources/LampBoardCore/Registro/ItemVersion.swift
attack_platform Scripts/test-linux.sh "one option id for two questions" "a@2" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemVersion.swift"
s = open(p).read()
open(p, "w").write(s.replace('version > 1 ? "\\(option.id)@\\(version)" : option.id', 'option.id', 1))
PY

# What would run at a deadline is the question that is asked now (D200).
protect Sources/LampBoardCore/Registro/ItemVersion.swift
attack_platform Scripts/test-linux.sh "the old question's act kept for the new one" "the old question's act does not run for the new one" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemVersion.swift"
s = open(p).read()
open(p, "w").write(s.replace('            item.act = again.act\n            item.deadline = again.deadline\n            deadlineOutcome = nil\n            seenAt = nil\n', '', 1))
PY

# An agent never gets the answer to another question (D200): with other options,
# steps or pictures the person is asked anew.
protect Sources/LampBoardCore/Registro/ItemVersion.swift
attack_platform Scripts/test-linux.sh "an answer given to a question with other options" "an option's words: expected" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemVersion.swift"
s = open(p).read()
open(p, "w").write(s.replace('        return asked.shapeChanged(by: again)', '        return false', 1))
PY

# Words held for a question that changed do not leave (D200, D201).
protect Sources/LampBoardCore/Registro/InboxSay.swift
attack_platform Scripts/test-linux.sh "a held answer sent to another question" "they stop, and say so" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxSay.swift"
s = open(p).read()
open(p, "w").write(s.replace('        RegistroInboxJSON.changed(RegistroAction(item: row.id, verb: .answer, version: version), row)', '        false', 1))
PY

# A form says what is missing before it is sent (D345).
protect Sources/LampBoardCore/Cards/CardQuestions.swift
attack_platform Scripts/test-linux.sh "a number past its limits sent" "a number: a word, a fraction" <<'PY'
p = "Sources/LampBoardCore/Cards/CardQuestions.swift"
s = open(p).read()
open(p, "w").write(s.replace('n < min || n > max { return "Between', 'false, n > max { return "Between', 1))
PY

# What moved, and what still prepares, takes no yes (D346).
protect Sources/LampBoardCore/Cards/CardPress.swift
attack_platform Scripts/test-linux.sh "a yes to what moved" "while its run works" <<'PY'
p = "Sources/LampBoardCore/Cards/CardPress.swift"
s = open(p).read()
open(p, "w").write(s.replace('return yesOff || isStale ? nil : accepting', 'return accepting', 1))
PY

# A choice that stops work waits for its word (D348).
protect Sources/LampBoardCore/Cards/CardPress.swift
attack_platform Scripts/test-linux.sh "work stopped by one press" "one that stops work" <<'PY'
p = "Sources/LampBoardCore/Cards/CardPress.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard shown.goes else { return nil }', '', 1))
PY

# Choices that come together leave when all are marked (D349).
protect Sources/LampBoardCore/Cards/CardBundle.swift
attack_platform Scripts/test-linux.sh "half of a visit sent" "choices that come together" <<'PY'
p = "Sources/LampBoardCore/Cards/CardBundle.swift"
s = open(p).read()
open(p, "w").write(s.replace('isTogether && chosen == members.count', 'isTogether && chosen > 0', 1))
PY

# One short question is one press (D345).
protect Sources/LampBoardCore/Cards/CardQuestions.swift
attack_platform Scripts/test-linux.sh "a written alternative drawn as a button" "one question with a short list" <<'PY'
p = "Sources/LampBoardCore/Cards/CardQuestions.swift"
s = open(p).read()
open(p, "w").write(s.replace('q.custom == nil, q.options.count <= 9', 'q.options.count <= 9', 1))
PY

# What ended without its answer is not drawn as done (D347).
protect Sources/LampBoardCore/Registro/InboxTrip.swift
attack_platform Scripts/test-linux.sh "a withdrawn question drawn green" "the page of one that ended" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxTrip.swift"
s = open(p).read()
open(p, "w").write(s.replace('ending.map(endedBox) ?? doneBox', 'doneBox', 1))
PY

# A pending request is not withdrawn from the list: Skip takes it back (p-ui-base, D286).
protect Sources/LampBoardCore/Registro/ItemFacts.swift
attack_platform Scripts/test-linux.sh "a request's Withdraw offered, which lampd refuses" "a pending request is not withdrawn from the list" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemFacts.swift"
s = open(p).read()
open(p, "w").write(s.replace("            if facts.request?.state == RequestState.pending.rawValue {\n", "            if false, facts.request?.state == RequestState.pending.rawValue {\n", 1))
PY

# A run nobody can prove ended: its card's «Go on from there» is sealed by lampd (A-A19, D346).
protect Sources/LampDKit/TaskExecutor+Failure.swift
# Caught by the case that asks the seal; AttentionDeskSuite's A-A19 never did, and its name,
# printed with a tick, was all this bite had seen.
suites "lampd: a card's step, pressed"
attack_platform Scripts/test-lampd.sh "a lost run's card left unsealed, so it has no button" "sealed by lampd" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Failure.swift"
s = open(p).read()
open(p, "w").write(s.replace("        return RegistroEvent(at: now, .created(CardProof(paths: paths).seal(item)))", "        return RegistroEvent(at: now, .created(item))", 1))
PY

# A cap whose room is held, not reached, says so (D258).
protect Sources/LampDKit/Budgets/BudgetItems.swift
suites "lampd: room held by a quiet run (D258)"
attack_platform Scripts/test-lampd.sh "a held room told as a cap reached" "cap is held by runs at work: 101 tokens of 200 tokens spent" <<'PY'
p = "Sources/LampDKit/Budgets/BudgetItems.swift"
s = open(p).read()
open(p, "w").write(s.replace("let held = observed.total < policy.amount", "let held = false && observed.total < policy.amount", 1))
PY

# A card answered with no link is sent again with its answer (D345).
protect Sources/LampBoardApp/Hub/HubInboxPress.swift
attack_platform Scripts/test-inbox-e2e.sh "a kept answer sent again empty" "kept, sent again by one press" <<'PY'
p = "Sources/LampBoardApp/Hub/HubInboxPress.swift"
s = open(p).read()
open(p, "w").write(s.replace('files: local.say.files, response: local.say.response)', 'files: local.say.files)', 1))
PY

# A card's step is one of three verbs, never words that might be shell (D346).
protect Sources/LampBoardCore/Attention/CardStep.swift
attack_platform Scripts/test-linux.sh "any name taken into a card's step" "anything else is no step" <<'PY'
p = "Sources/LampBoardCore/Attention/CardStep.swift"
s = open(p).read()
open(p, "w").write(s.replace('!text.isEmpty && text.count <= 200 && !text.hasPrefix("-")', '!text.isEmpty', 1))
PY

# A card's step runs as the person, and only the person's word starts it (D346).
protect Sources/LampDKit/ItemDesk+Step.swift
suites "lampd: a card's step, pressed"
attack_platform Scripts/test-lampd.sh "an agent pressing a card's step" "› refused: an agent, an item with no step" <<'PY'
p = "Sources/LampDKit/ItemDesk+Step.swift"
s = open(p).read()
open(p, "w").write(s.replace('        if let why = PersonOnly.refusal(caller(), to: "run a card\'s step") { return no(.invalid, why) }\n', '', 1))
PY

# A card is lampd's by its seal, not by the author and road anybody writes (D346, S1).
protect Sources/LampDKit/ItemDesk+Step.swift
suites "lampd: a card's step, pressed"
attack_platform Scripts/test-lampd.sh "a card's step pressed without lampd's seal" "› S1: a card with lampd's name and the executor's road, unsealed or sealed by somebody else" <<'PY'
p = "Sources/LampDKit/ItemDesk+Step.swift"
s = open(p).read()
open(p, "w").write(s.replace('        guard CardProof(paths: paths).holds(entry.item) else { return no(.invalid, "\\(action.item)\'s step carries no proof that lampd wrote it") }\n', '', 1))
PY

# A sealed card runs its own project's task, no other (D346, S1).
protect Sources/LampDKit/ItemDesk+Step.swift
suites "lampd: a card's step, pressed"
attack_platform Scripts/test-lampd.sh "a card's step run for another project's task" "› S1: a sealed card runs only its own project's task" <<'PY'
p = "Sources/LampDKit/ItemDesk+Step.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard TaskExecutor.project(record) == owner.project else', 'guard true else', 1))
PY

# «Try now» spends a hello no cap counts: never pressed from a card yet (D346, S2).
protect Sources/LampBoardCore/Attention/CardStep.swift
attack_platform Scripts/test-linux.sh "a role's test pressed from its card" "«Try now» waits" <<'PY'
p = "Sources/LampBoardCore/Attention/CardStep.swift"
s = open(p).read()
open(p, "w").write(s.replace('        if case .roleTest = self { return false }\n', '', 1))
PY

# One obligation from a machine keeps its ids with the machine's, or its lead says nothing (A-A22).
protect Sources/LampBoardCore/Registro/RegistroInboxJSON+Merge.swift
attack_platform Scripts/test-linux.sh "an obligation merged without its machine's ids" "merged from a machine" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroInboxJSON+Merge.swift"
s = open(p).read()
open(p, "w").write(s.replace('                obligation.lead = "\\(host)/\\(obligation.lead)"\n', '', 1))
PY

# «Drop it» is the person's word, and a dropped task is started again by nobody (D346).
protect Sources/LampDKit/ItemDesk+Step.swift
suites "lampd: a card's step, pressed"
attack_platform Scripts/test-lampd.sh "an agent dropping a card's task" "› «Drop it»: the failed run's task is dropped as the person's word" <<'PY'
p = "Sources/LampDKit/ItemDesk+Step.swift"
s = open(p).read()
open(p, "w").write(s.replace('        if let why = PersonOnly.refusal(caller(), to: "drop a card\'s task") { return no(.invalid, why) }\n', '', 1))
PY

protect Sources/LampDKit/TaskExecutor+Resume.swift
suites "lampd: a card's step, pressed"
attack_platform Scripts/test-lampd.sh "a dropped task resumed" "› «Drop it»: the failed run's task is dropped as the person's word" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Resume.swift"
s = open(p).read()
open(p, "w").write(s.replace('        if known.status == .dropped { return .refused(Self.droppedWords(id)) }\n', '', 1).replace('            if found?.status == .dropped { return Self.droppedWords(id) }\n', '', 1))
PY

# A crash in the six seconds sends nothing: a choice held is kept, never held again (D201).
protect Sources/LampBoardCore/Registro/InboxSay.swift
attack_platform Scripts/test-linux.sh "a held choice that leaves after a crash" "nothing leaves by itself" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxSay.swift"
s = open(p).read()
open(p, "w").write(s.replace('out.local[item] = InboxLocal(held.say, .kept)', 'out.local[item] = held', 1))
PY

# Nothing leaves before its six seconds (D201).
protect Sources/LampBoardCore/Registro/InboxSay.swift
attack_platform Scripts/test-linux.sh "the six seconds not waited" "nothing is due before" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxSay.swift"
s = open(p).read()
open(p, "w").write(s.replace('stage == .held && now.timeIntervalSince(say.pressed) >= HeldWords.wait', 'stage == .held', 1))
PY

# The badge is all of To do, what nobody is on with it (D201).
protect Sources/LampBoardCore/Registro/InboxList.swift
attack_platform Scripts/test-linux.sh "a badge without what nobody is on" "what nobody is on counts" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxList.swift"
s = open(p).read()
open(p, "w").write(s.replace('public var todoCount: Int { rows.filter(asks).count }', 'public var todoCount: Int { rows.filter { asks($0) && $0.ask != .know }.count }', 1))
PY

# Put away ends when the thing changes (D350).
protect Sources/LampBoardCore/Registro/ItemHide.swift
attack_platform Scripts/test-linux.sh "a thing put away that never comes back" "its agent wrote to the person" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemHide.swift"
s = open(p).read()
open(p, "w").write(s.replace('if let away = archive, away.print != print {', 'if let away = archive, away.print != print, away.at > at {', 1))
PY

# Being said again is not a change (D350).
protect Sources/LampBoardCore/Registro/ItemHide.swift
attack_platform Scripts/test-linux.sh "a thing back for being said again" "said again" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemHide.swift"
s = open(p).read()
open(p, "w").write(s.replace('var parts = [item.kind.rawValue, asked.question,', 'var parts = ["\\(count)", item.kind.rawValue, asked.question,', 1))
PY

# What the person writes brings nothing back (D350).
protect Sources/LampBoardCore/Registro/ItemHide.swift
attack_platform Scripts/test-linux.sh "words of the person's that bring it back" "their own words do not bring it back" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemHide.swift"
s = open(p).read()
open(p, "w").write(s.replace('$0.message.by == "agent" && $0.message.read != true && $0.message.what == nil', '$0.message.read != true && $0.message.what == nil', 1))
PY

# Nothing new in it: not asked, and not counted (D353).
protect Sources/LampBoardCore/Registro/RegistroInbox.swift
attack_platform Scripts/test-linux.sh "a badge of what has nothing new" "Aged a month it is out of the badge" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroInbox.swift"
s = open(p).read()
open(p, "w").write(s.replace('if row.isQuiet { continue }', 'if row.goesOn { continue }', 1))
PY

# Kept, it is never put away by itself (D351).
protect Sources/LampBoardCore/Registro/ItemHide.swift
attack_platform Scripts/test-linux.sh "a kept item put away by itself" "kept" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemHide.swift"
s = open(p).read()
open(p, "w").write(s.replace('archive == nil, keptAt == nil, item.deadline == nil', 'archive == nil, item.deadline == nil', 1))
PY

# A problem never fades (D351).
protect Sources/LampBoardCore/Registro/ItemHide.swift
attack_platform Scripts/test-linux.sh "a problem put away by itself" "problem" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemHide.swift"
s = open(p).read()
open(p, "w").write(s.replace('item.deadline == nil, item.kind != .problem,', 'item.deadline == nil,', 1))
PY

# By when is the person's once they said it (D352).
protect Sources/LampBoardCore/Registro/ItemHide.swift
attack_platform Scripts/test-linux.sh "an agent's day over the person's" "an agent after the person does not move it" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemHide.swift"
s = open(p).read()
open(p, "w").write(s.replace('if !said.isPersons, let last', 'if said.by.isEmpty, let last', 1))
PY

# One refused comes back alone (D350, A-U15).
protect Sources/LampBoardCore/Registro/InboxHides.swift
attack_platform Scripts/test-linux.sh "a refused one that brings back the others" "only that one is back" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxHides.swift"
s = open(p).read()
open(p, "w").write(s.replace('        guard all[id] != nil else { return }\n        all[id] = nil', '        guard all[id] != nil else { return }\n        all = [:]', 1))
PY

# Nothing of it leaves before its Undo is over (D350).
protect Sources/LampBoardCore/Registro/InboxHides.swift
attack_platform Scripts/test-linux.sh "what left before its five seconds" "Put away here: gone at once" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxHides.swift"
s = open(p).read()
open(p, "w").write(s.replace('&& now.timeIntervalSince($0.value.at) >= Self.hold', '', 1))
PY

# A required answer never leaves in bulk (D353).
protect Sources/LampBoardCore/Registro/InboxClose.swift
attack_platform Scripts/test-linux.sh "an answer owed, withdrawn in bulk" "one that needs its answer never leaves in bulk" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxClose.swift"
s = open(p).read()
open(p, "w").write(s.replace(' && $0.stale != .expiring }', ' }', 1))
PY

# The order is held while the person works on it (D354).
protect Sources/LampBoardCore/Registro/InboxList.swift
attack_platform Scripts/test-linux.sh "a list that moves under the hand" "The list does not move under the hand" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxList.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard let pin else {', 'guard let pin, pin.sections.isEmpty else {', 1))
PY

# The badge is not what is looked for (D354).
protect Sources/LampBoardCore/Registro/InboxList.swift
attack_platform Scripts/test-linux.sh "a filter that empties the badge" "the badge is not what is looked for" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxList.swift"
s = open(p).read()
open(p, "w").write(s.replace('public var todoCount: Int { rows.filter(asks).count }', 'public var todoCount: Int { rows.filter { asks($0) && passes($0) }.count }', 1))
PY

# A day is the person's own (D352).
protect Sources/LampBoardCore/Registro/ItemHide.swift
attack_platform Scripts/test-linux.sh "a day that ends in another zone" "Today ends at midnight" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemHide.swift"
s = open(p).read()
open(p, "w").write(s.replace('calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day))', 'Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day).addingTimeInterval(-TimeInterval(calendar.timeZone.secondsFromGMT(for: day))))', 1))
PY

# Done › Runs pages by its cursor: none twice, none missing (A-A30).
protect Sources/LampBoardCore/Attention/RunLines.swift
attack_platform Scripts/test-linux.sh "a page of runs that starts again" "none twice, none missing" <<'PY'
p = "Sources/LampBoardCore/Attention/RunLines.swift"
s = open(p).read()
open(p, "w").write(s.replace('let page = RunHistory.page(runs, tasks: tasks, before: before,', 'let page = RunHistory.page(runs, tasks: tasks, before: before == nil ? nil : nil,', 1))
PY

# What holds the most work comes first (A-A17).
protect Sources/LampBoardCore/Registro/InboxDesk.swift
attack_platform Scripts/test-linux.sh "what holds work ordered by age alone" "what holds the most comes first" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('if hx != hy { return hx > hy }', 'if hx != hy, hx < 0 { return hx > hy }', 1))
PY

# A machine's dates are whole seconds: back in the second it left is back (A-U15).
protect Sources/LampBoardCore/Registro/InboxHides.swift
attack_platform Scripts/test-linux.sh "a row back in the second it left kept hidden" "back in the second it left" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxHides.swift"
s = open(p).read()
open(p, "w").write(s.replace('back >= sent.addingTimeInterval(-sent.timeIntervalSince1970.truncatingRemainder(dividingBy: 1))', 'back > sent', 1))
PY

# One obligation, one row (A-A22).
protect Sources/LampBoardCore/Registro/InboxList.swift
attack_platform Scripts/test-linux.sh "what comes with a lead drawn as a row of its own" "counted once" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxList.swift"
s = open(p).read()
open(p, "w").write(s.replace('if lead != row.id, ids.contains(lead) { drawn = false }', 'if lead != row.id, ids.contains(lead), lead.isEmpty { drawn = false }', 1))
PY

# Red on Waiting is only what did not arrive (D201).
protect Sources/LampBoardCore/Registro/InboxList.swift
attack_platform Scripts/test-linux.sh "a red number for what merely waits" "waiting is not red" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxList.swift"
s = open(p).read()
open(p, "w").write(s.replace('tone: stuck > 0 ? .bad : .plain', 'tone: waitingCount > 0 ? .bad : .plain', 1))
PY

# A button is a verb its machine takes on that item now (D201).
protect Sources/LampBoardCore/Registro/InboxItem.swift
attack_platform Scripts/test-linux.sh "a button its machine refuses" "No button does nothing" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxItem.swift"
s = open(p).read()
open(p, "w").write(s.replace('func has(_ verb: RegistroAction.Verb) -> Bool { takes.contains(verb.rawValue) }', 'func has(_ verb: RegistroAction.Verb) -> Bool { facts != nil }', 1))
PY

# The person's words hold what would run at its deadline, as an answer does (D201).
protect Sources/LampBoardCore/Registro/RegistroFold.swift
attack_platform Scripts/test-linux.sh "an act that runs under the person's words" "a message of theirs on the item" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroFold.swift"
s = open(p).read()
open(p, "w").write(s.replace("as an answer does.\n                        entry.messageAt = at", "as an answer does.", 1))
PY

# Nothing runs by itself on an item opened again (D201).
protect Sources/LampBoardCore/Registro/RegistroFold.swift
attack_platform Scripts/test-linux.sh "an act that runs on an answer taken back" "the answer taken back" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroFold.swift"
s = open(p).read()
open(p, "w").write(s.replace("        entry.messageAt = at\n        entry.freezeAnswer()", "        entry.freezeAnswer()", 1))
PY

# An item joined to another is its sign, and not a row of its own (D201).
protect Sources/LampBoardCore/Registro/RegistroInbox.swift
attack_platform Scripts/test-linux.sh "a joined item shown twice" "shown under it and nowhere else" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroInbox.swift"
s = open(p).read()
open(p, "w").write(s.replace("if entry.joinedTo != nil { return nil }", "if entry.joinedTo != nil, now < closed.at { return nil }", 1))
PY

# The words of a gift given to another since are not drawn as on their way (D201).
protect Sources/LampBoardCore/Registro/ItemVersion.swift
attack_platform Scripts/test-linux.sh "a gift's words still on their way to the agent before" "stands no more when it is given to another" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemVersion.swift"
s = open(p).read()
open(p, "w").write(s.replace("if !gift.delivered { thread[i].way.dropped = true }", "", 1))
PY

# A line with a paste in it is not the person's word (D199, D201).
protect Sources/LampBoardCore/Registro/SpokeWatch.swift
attack_platform Scripts/test-linux.sh "a pasted line told as the person's" "pasted" <<'PY'
p = "Sources/LampBoardCore/Registro/SpokeWatch.swift"
s = open(p).read()
open(p, "w").write(s.replace('let theirs = typed > 0 && !foreign', 'let theirs = typed > 0 || foreign', 1))
PY

# A stage with no proof is not drawn as reached (docs/10, D201).
protect Sources/LampBoardCore/Registro/InboxTrip.swift
attack_platform Scripts/test-linux.sh "a stage drawn with no date" "a name, with no date" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxTrip.swift"
s = open(p).read()
open(p, "w").write(s.replace('return .init(name.1, now: waiting && index == reached + 1)', 'return .init(name.1 + " " + words.when(here.now), .on)', 1))
PY

# What was leaving when the app died may have gone: it is not put back as if it had not (D203).
protect Sources/LampBoardCore/Registro/InboxSay.swift
attack_platform Scripts/test-linux.sh "words that may have gone, back in the field to be sent twice" "it may have gone, and is not put back" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxSay.swift"
s = open(p).read()
open(p, "w").write(s.replace('if held.isLeaving {', 'if held.isLeaving, held.say.kind != .words {', 1))
PY

# The same words said before are not the ones just said (D203).
protect Sources/LampBoardCore/Registro/InboxSay.swift
attack_platform Scripts/test-linux.sh "an earlier message taken for the one that left" "the same words said before are not these" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxSay.swift"
s = open(p).read()
open(p, "w").write(s.replace('let known = Set(known ?? [])', 'let known = Set<String>()', 1))
PY

# An answer given from another device is seen to be another (D203).
protect Sources/LampBoardCore/Registro/InboxSay.swift
attack_platform Scripts/test-linux.sh "another device's answer not seen" "another device answered first" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxSay.swift"
s = open(p).read()
open(p, "w").write(s.replace('$0.message.what == "answer" }\n    }', '$0.message.what == "none" }\n    }', 1))
PY

# Nothing is offered on a phone that the phone cannot do (D203).
protect Sources/LampBoardCore/Registro/InboxItem.swift
attack_platform Scripts/test-linux.sh "a conversation offered that this phone cannot open" "a conversation this phone has no row for" <<'PY'
p = "Sources/LampBoardCore/Registro/InboxItem.swift"
s = open(p).read()
open(p, "w").write(s.replace('if here.opens, let session = facts?.session {', 'if let session = facts?.session {', 1))
PY

# Only a folder made for a picture is emptied and removed (D203).
protect Sources/LampBoardCore/Live/NodeActions.swift
attack_platform Scripts/test-linux.sh "any folder taken for a picture's own" "not a folder made for a picture" <<'PY'
p = "Sources/LampBoardCore/Live/NodeActions.swift"
s = open(p).read()
open(p, "w").write(s.replace('return path.range(of: #"/lampboard-picture\\.[A-Za-z0-9]{8}$"#, options: .regularExpression) != nil', 'return true', 1))
PY

# The language chosen last wins between machines (D201).
protect Sources/LampBoardCore/Registro/AgentLanguage.swift
attack_platform Scripts/test-linux.sh "an older choice of language told over a newer one" "the machine's is newer" <<'PY'
p = "Sources/LampBoardCore/Registro/AgentLanguage.swift"
s = open(p).read()
open(p, "w").write(s.replace('return machine.at < mine.at && machine.value != mine.value', 'return machine.value != mine.value', 1))
PY

# The same words written again ask nothing new (D198): counted as a question, an
# adapter that runs every hour keeps an agent from settling anything.
protect Sources/LampBoardCore/Registro/RegistroFold.swift
attack_platform Scripts/test-linux.sh "the same words taken for a new question" "the same words" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroFold.swift"
s = open(p).read()
open(p, "w").write(s.replace('if entry.asked.changed(by: item) {', 'if true {', 1))
PY

# A line of the person's in the conversation has no trip (D199): nothing carried it.
protect Sources/LampBoardCore/Registro/RegistroFold.swift
attack_platform Scripts/test-linux.sh "a trip for words nothing carried" "no trip" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroFold.swift"
s = open(p).read()
open(p, "w").write(s.replace('thread.last(where: { $0.message.by == "you" && $0.message.what == nil })', 'thread.last(where: { $0.message.by == "you" && $0.message.what != "answer" })', 1))
PY

# An hour the clocks give twice: the window is over at the second (D199).
protect Sources/LampBoardCore/Registro/ItemShape.swift
attack_platform Scripts/test-linux.sh "a window that ends before it is over" "an hour that comes twice" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemShape.swift"
s = open(p).read()
open(p, "w").write(s.replace('repeatedTimePolicy: .last', 'repeatedTimePolicy: .first', 1))
PY

# A message in a conversation answers nothing (D196), but no act runs by itself
# after one: the person may have said no there.
protect Sources/LampBoardCore/Registro/RegistroRules.swift
attack_platform Scripts/test-linux.sh "an act that runs after a message in its conversation" "answered in words" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroRules.swift"
s = open(p).read()
open(p, "w").write(s.replace(", entry.messageAt == nil,", ",", 1))
PY

# A session that stepped out of its folder, homed on the folder it stepped into:
# on the Mac it opened a project of its own, while the phone kept it where it
# started (4 November 2026, D183).
protect Sources/LampBoardCore/Workspace/RemoteWorkspaceResolver.swift
attack_platform Scripts/test-linux.sh "a remote session homed on where it wandered" "a cwd outside the file's folder still belongs to it" <<'PY'
p = "Sources/LampBoardCore/Workspace/RemoteWorkspaceResolver.swift"
s = open(p).read()
open(p, "w").write(s.replace(", !file.cwd.isEmpty {", ",\n           PathNormalizer.isDescendant(PathNormalizer.normalize(cwd), of: PathNormalizer.normalize(file.cwd)) {", 1))
PY

# A session the person moved, placed by its cwd and windows as if nobody had
# asked: the move made on its machine would move nothing on the Mac (D184).
protect Sources/LampBoardCore/Workspace/RemoteWorkspaceResolver.swift
attack_platform Scripts/test-linux.sh "a moved session placed as if never moved" "the folder it was moved to" <<'PY'
p = "Sources/LampBoardCore/Workspace/RemoteWorkspaceResolver.swift"
s = open(p).read()
open(p, "w").write(s.replace("if let moved = file?.movedTo {", "if let moved = file?.movedTo, moved.isEmpty {", 1))
PY

# A found row the Mac never resolves again: moved over there, it would stay
# where it was found until the app restarted (D184).
protect Sources/LampBoardCore/Workspace/RemoteWorkspaceResolver.swift
attack_platform Scripts/test-linux.sh "a found row deaf to its session's move" "moved: resolved again" <<'PY'
p = "Sources/LampBoardCore/Workspace/RemoteWorkspaceResolver.swift"
s = open(p).read()
open(p, "w").write(s.replace("return file.movedTo != nil || file.cwd != workspace.path", "return file.cwd != workspace.path", 1))
PY

# The probe that does not read the moves: every screen reads a machine through
# it, so none of them would see one (D184).
protect Sources/LampBoardCore/Workspace/RemoteProbeScript.swift
attack_platform Scripts/test-linux.sh "a probe blind to the moves" "the folder the move file names" <<'PY'
p = "Sources/LampBoardCore/Workspace/RemoteProbeScript.swift"
s = open(p).read()
open(p, "w").write(s.replace('"movedTo": moved_to(sid),', '"movedTo": None,', 1))
PY

# A remote row its hooks made first, left nameless: the session started on
# another machine and busy at once stayed one more row called after its folder
# (D189, 18 November 2026).
protect Sources/LampBoardCore/Workspace/RemoteAdoption.swift
attack_platform Scripts/test-linux.sh "a remote row heard first never named" "the unnamed row is named" <<'PY'
p = "Sources/LampBoardCore/Workspace/RemoteAdoption.swift"
s = open(p).read()
open(p, "w").write(s.replace("row.workspace.host == host, row.title == nil else", "row.workspace.host == host, row.title != nil else", 1))
PY

# A project at rest measured as a wide row: once rows at rest could open, the
# panel would have been sized for lines it does not draw (28 October 2026).
protect Sources/LampBoardCore/Models/PanelMetrics.swift
attack_platform Scripts/test-linux.sh "a row at rest measured as a wide one" "one line, not the wide row's two" <<'PY'
p = "Sources/LampBoardCore/Models/PanelMetrics.swift"
s = open(p).read()
open(p, "w").write(s.replace("(compact || singleLine ? sizes.row", "(compact ? sizes.row", 1))
PY

# The cap that hides any conversation past the sixth: the seventh agent of a
# project, waiting on its own work, had no line of its own (D190, 27 November 2026).
protect Sources/LampBoardCore/Models/RowSession.swift
attack_platform Scripts/test-linux.sh "a cap that hides a conversation at work" "the waiting one has its own line" <<'PY'
p = "Sources/LampBoardCore/Models/RowSession.swift"
s = open(p).read()
open(p, "w").write(s.replace("$0.session.status != .idle || kept.contains($0.id)", "kept.contains($0.id)", 1))
PY

# The Today page that says «nothing to do here» while the Inbox cannot check:
# an absence read as a green, which the page must never draw (D4, §20).
protect Sources/LampBoardCore/Registro/Today.swift
attack_platform Scripts/test-linux.sh "a Today that calls a silent Inbox all clear" "an Inbox that can't check is said" <<'PY'
p = "Sources/LampBoardCore/Registro/Today.swift"
s = open(p).read()
open(p, "w").write(s.replace("if let inbox, inbox.cantCheck {", "if let inbox, inbox.cantCheck, false {", 1))
PY

fi

# ═════════════════════════════════════════════════════════════════════════════
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--links" ]; then

chapter "The Mac app links only its own"

# NodeLink's ssh stack is declared in the same manifest as the app (D175). The
# app naming NodeLink must turn the check red, and say through what.
protect Package.swift
attack_platform Scripts/check-app-links.sh "the Mac app made to link NodeLink" "LampBoardNodeLink → Citadel" <<'PY'
p = "Package.swift"
s = open(p).read()
old = 'dependencies: ["LampBoardCore", "LampBoardMacSource", "SwiftTerm", "ClarcChatKit"],'
open(p, "w").write(s.replace(old, 'dependencies: ["LampBoardCore", "LampBoardMacSource", "SwiftTerm", "ClarcChatKit", "LampBoardNodeLink"],', 1))
PY

fi

# ═════════════════════════════════════════════════════════════════════════════
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--links" ]; then

chapter "The Mac app links the ssh server's stack and nothing more"

# Since 2.4 the app carries an ssh server (W5): swift-nio-ssh on swift-nio,
# through LampBoardMacSource alone. Citadel, the client, reaching the app that
# way must turn the check red as surely as through NodeLink.
protect Package.swift
attack_platform Scripts/check-app-links.sh "the Mac's server made to link Citadel" "LampBoardMacSource → Citadel" <<'PY'
p = "Package.swift"
s = open(p).read()
old = 'dependencies: ["LampBoardCore", .product(name: "NIOSSH", package: "swift-nio-ssh"),'
new = 'dependencies: ["LampBoardCore", .product(name: "Citadel", package: "Citadel"), .product(name: "NIOSSH", package: "swift-nio-ssh"),'
open(p, "w").write(s.replace(old, new, 1))
PY

fi

# ═════════════════════════════════════════════════════════════════════════════
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--macsource" ]; then

chapter "The Mac as a source for the phone (W5)"

# Each door of the server inside the app, opened on purpose: the suite that
# reaches it with a phone made of NodeLink must see it open (§6.2 of the mobile
# plan: the Mac's ssh server, restricted keys, one protocol and two sources).
protect Sources/LampBoardMacSource/MacPolicy.swift
attack_platform Scripts/test-mac-source.sh "the read key let through to more than v1" "The read key opens v1 and nothing else" <<'PY'
p = "Sources/LampBoardMacSource/MacPolicy.swift"
s = open(p).read()
open(p, "w").write(s.replace('return .refuse("the read key opens v1 and nothing else")', "return .allow", 1))
PY

protect Sources/LampBoardMacSource/MacPolicy.swift
attack_platform Scripts/test-mac-source.sh "a terminal opened with the switch off (Q17)" "With the switch off" <<'PY'
p = "Sources/LampBoardMacSource/MacPolicy.swift"
s = open(p).read()
old = "            guard terminalsOn else { return .refuse(offWords) }\n            return hasTerminal ? .allow"
open(p, "w").write(s.replace(old, "            return hasTerminal ? .allow", 1))
PY

protect Sources/LampBoardMacSource/MacPairing.swift
attack_platform Scripts/test-mac-source.sh "a pairing code that works twice" "One code, once" <<'PY'
p = "Sources/LampBoardMacSource/MacPairing.swift"
s = open(p).read()
open(p, "w").write(s.replace('            if used { return .refused("this code was used already") }\n', "", 1))
PY

protect Sources/LampBoardMacSource/MacServer.swift
attack_platform Scripts/test-mac-source.sh "a server that dies on bytes it cannot read" "crashed" <<'PY'
p = "Sources/LampBoardMacSource/MacServer.swift"
s = open(p).read()
old = "    func errorCaught(context: ChannelHandlerContext, error: Error) {\n        context.close(promise: nil)\n    }\n}\n\n/// The keepalive"
new = "    func errorCaught(context: ChannelHandlerContext, error: Error) {\n        fatalError(\"a byte the server could not read\")\n    }\n}\n\n/// The keepalive"
open(p, "w").write(s.replace(old, new, 1))
PY

protect Sources/LampBoardMacSource/MacDevices.swift
attack_platform Scripts/test-mac-source.sh "a forgotten device still let in from memory" "removed from the file by hand" <<'PY'
p = "Sources/LampBoardMacSource/MacDevices.swift"
s = open(p).read()
open(p, "w").write(s.replace("if stamp == cachedStamp, stamp != nil { return cached }", "if !cached.isEmpty { return cached }", 1))
PY

protect Sources/LampBoardMacSource/MacTerminals.swift
attack_platform Scripts/test-mac-source.sh "tmux run from the bridge without -u" "intact without LANG" <<'PY'
p = "Sources/LampBoardMacSource/MacTerminals.swift"
s = open(p).read()
old = 'tmux + (arguments.first == "-u" ? arguments : ["-u"] + arguments)'
open(p, "w").write(s.replace(old, 'tmux + arguments.filter { $0 != "-u" }', 1))
PY

protect Sources/LampBoardMacSource/MacTerminals.swift
attack_platform Scripts/test-mac-source.sh "Q7 in the background without its detach (E14)" "Background (Q7" <<'PY'
p = "Sources/LampBoardMacSource/MacTerminals.swift"
s = open(p).read()
old = '"-f", "ignore-size", ";",\n                                                       "detach-client", "-t", fields[1]]'
open(p, "w").write(s.replace(old, '"-f", "ignore-size"]', 1))
PY

protect Sources/LampBoardMacSource/MacTerminals.swift
attack_platform Scripts/test-mac-source.sh "a second claude attach let through (D130)" "Never a second claude attach" <<'PY'
p = "Sources/LampBoardMacSource/MacTerminals.swift"
s = open(p).read()
open(p, "w").write(s.replace("        guard holders[job] == nil else { return false }\n", "", 1))
PY

protect Sources/LampBoardMacSource/MoveLock.swift
attack_platform Scripts/test-mac-source.sh "the panel's Move ignoring the lock a phone's Move holds" "take the same lock" <<'PY'
p = "Sources/LampBoardMacSource/MoveLock.swift"
s = open(p).read()
open(p, "w").write(s.replace("        if mkdir(lock, 0o700) == 0 { return true }", "        if mkdir(lock, 0o700) == 0 || errno == EEXIST { return true }", 1))
PY

protect Sources/LampBoardMacSource/MachineMark.swift
attack_platform Scripts/test-mac-source.sh "a remote row marked R again" "machine's initial, not R" <<'PY'
p = "Sources/LampBoardMacSource/MachineMark.swift"
s = open(p).read()
open(p, "w").write(s.replace("        return String(first).uppercased()", '        _ = first; return "R"', 1))
PY

# One protocol, two sources: a field renamed in what a source writes, seen
# through the Mac's own server as it is seen through lampd's.
protect Sources/LampBoardCore/V1/V1Row.swift
attack_platform Scripts/test-mac-source.sh "a field of a row renamed, seen through the Mac's server" 'missing "owner"' <<'PY'
p = "Sources/LampBoardCore/V1/V1Row.swift"
s = open(p).read().replace("        case source, owner\n", "        case source, owner = \"ownedBy\"\n", 1)
open(p, "w").write(s)
PY

# «Nessuna doppia notifica» on the Mac's side (§6.2): the owner rule taken
# away, the Mac rings for a node's row its lampd already rings for.
protect Sources/LampBoardCore/V1/MacNodeSync.swift
attack_platform Scripts/test-mac-source.sh "the Mac ringing for rows a node's lampd owns" "the node's row, owned by its lampd, never" <<'PY'
p = "Sources/LampBoardCore/V1/MacNodeSync.swift"
s = open(p).read()
open(p, "w").write(s.replace("        rows.filter { $0.owner == owner }\n", "        rows\n", 1))
PY

# Q8: the phone ringing for the Mac's rows while the person sits at the Mac.
protect Sources/LampBoardMacSource/MacPushes.swift
attack_platform Scripts/test-mac-source.sh "the phone ringing while the person is at the Mac" "At the Mac nothing rings on the phone" <<'PY'
p = "Sources/LampBoardMacSource/MacPushes.swift"
s = open(p).read()
open(p, "w").write(s.replace("let atTheMac = currentPresence == .here", "let atTheMac = false", 1))
PY

# The Mac's own pushes, the same two rules as lampd's (24 October 2026).
protect Sources/LampBoardMacSource/MacPushes.swift
attack_platform Scripts/test-mac-source.sh "the Mac's Live Activity budget gone" "under the relay's quota" <<'PY'
p = "Sources/LampBoardMacSource/MacPushes.swift"
s = open(p).read()
open(p, "w").write(s.replace("(due && liveBudgets[id, default: LiveActivityBudget()].take(at: now))", "due", 1))
PY

protect Sources/LampBoardMacSource/MacPushes.swift
attack_platform Scripts/test-mac-source.sh "the Mac's alerts held back by the Live Activity's quota" "the question rings while the Live Activity waits" <<'PY'
p = "Sources/LampBoardMacSource/MacPushes.swift"
s = open(p).read()
open(p, "w").write(s.replace("for alert in plan.alerts where !holds.holds(.alert, at: now) {", "for alert in plan.alerts where !holds.any(at: now) {", 1))
PY

fi

# ═════════════════════════════════════════════════════════════════════════════
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--pins" ]; then

chapter "Every package the build reaches is pinned"

# A package of the ssh stack that no pin names: SwiftPM resolves it to whatever
# is newest and says nothing (measured), so the check has to.
protect Package.resolved
attack_platform Scripts/check-pins.sh "a package of the ssh stack with no pin" "bigint is in the build with no pin" <<'PY'
import json
p = "Package.resolved"
d = json.load(open(p))
d["pins"] = [pin for pin in d["pins"] if pin["identity"] != "bigint"]
open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY

fi

# ═════════════════════════════════════════════════════════════════════════════
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--nodelink" ]; then

chapter "NodeLink over ssh"

# The read key's line in the node's authorized_keys without its forced command:
# the key can run anything, and the check must see the command run.
protect Scripts/test-nodelink.sh
attack_platform Scripts/test-nodelink.sh "a read key whose line lost its forced command" "the command's own output never came" <<'PY'
p = "Scripts/test-nodelink.sh"
s = open(p).read()
old = 'READ_LINE="restrict,command=\\"/opt/ref/V1ReferenceNode stdio --socket /tmp/v1ref/v1.sock --device check-phone --role read\\" '
open(p, "w").write(s.replace(old, 'READ_LINE="restrict ', 1))
PY

# A host key verdict that lets any key in: the changed key must be noticed by
# the check over ssh, not only by the domain suite.
protect Sources/LampBoardNodeLink/NodeKeys.swift
attack_platform Scripts/test-nodelink.sh "a pinned host key that lets any other in" "a connection was made to a machine with another key" <<'PY'
p = "Sources/LampBoardNodeLink/NodeKeys.swift"
s = open(p).read()
old = "self = presented == expected ? .accepted(presented) : .refused(presented: presented, expected: expected)"
open(p, "w").write(s.replace(old, "_ = expected; self = .accepted(presented)", 1))
PY

# One protocol, every source: a field renamed in what a source writes, seen
# through ssh as it is seen through a buffer (D174).
protect Sources/LampBoardCore/V1/V1Row.swift
attack_platform Scripts/test-nodelink.sh "a field of a row renamed, seen over ssh" 'missing "owner"' <<'PY'
p = "Sources/LampBoardCore/V1/V1Row.swift"
s = open(p).read().replace("        case source, owner\n", "        case source, owner = \"ownedBy\"\n", 1)
open(p, "w").write(s)
PY

# The terminal (D176): a byte lost on the way in must show in the 10 MiB
# compared byte for byte on the raw channel.
protect Sources/LampBoardNodeLink/NodeTerminal.swift
attack_platform Scripts/test-nodelink.sh "the terminal losing a byte of every piece on the way in" "the raw channel did not carry the bytes unchanged" <<'PY'
p = "Sources/LampBoardNodeLink/NodeTerminal.swift"
s = open(p).read()
old = "for piece in V1Frame.pieces(Array(buffer.readableBytesView))"
open(p, "w").write(s.replace(old, "for piece in V1Frame.pieces(Array(buffer.readableBytesView.dropLast()))", 1))
PY

# The read key's line on the Linux machine allowing a PTY: the check must see
# the terminal open where it has to be refused.
protect Scripts/test-nodelink.sh
attack_platform Scripts/test-nodelink.sh "a read key whose line lets a terminal open" "the read key's terminal was not refused" <<'PY'
p = "Scripts/test-nodelink.sh"
s = open(p).read()
old = "printf 'restrict,command=\"echo no-v1-here\" %s"
open(p, "w").write(s.replace(old, "printf 'restrict,pty,command=\"echo no-v1-here\" %s", 1))
PY

# Q7 (D176): the background rule with `ignore-size` and no detach. With three
# clients the Mac stays as narrow as the phone (S-D, B2), and the check on
# tmux 3.4 must say so.
protect Sources/LampBoardCore/Live/TmuxSizeRule.swift
attack_platform Scripts/test-nodelink.sh "the background rule without its detach" "the Mac stayed narrow after the phone went to the background" <<'PY'
p = "Sources/LampBoardCore/Live/TmuxSizeRule.swift"
s = open(p).read()
old = ' -f ignore-size \\\\; detach-client -t \\"$c\\" "'
open(p, "w").write(s.replace(old, ' -f ignore-size "', 1))
PY

# The lights read over ssh write nothing (D176): a look that leaves a file in
# the machine's home must be seen doing it.
protect Sources/LampBoardCore/V1/V1ProbeReading.swift
attack_platform Scripts/test-nodelink.sh "a look at the lights that writes in the home" "the look wrote nothing in the home" <<'PY'
p = "Sources/LampBoardCore/V1/V1ProbeReading.swift"
s = open(p).read()
old = 'let probe = "python3 -B -c "'
open(p, "w").write(s.replace(old, 'let probe = "touch $HOME/.probe-was-here; python3 -B -c "', 1))
PY

fi

# ═════════════════════════════════════════════════════════════════════════════
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--lampd" ]; then

chapter "lampd on a fake node"

# One rule for the files (§6.2): a copy of the rule in lampd that reads a
# background shell as resting must give a lamp the phone's look does not.
protect Sources/LampDKit/NodeRows.swift
suites "lampd: the node as a source"
attack_platform Scripts/test-lampd.sh "lampd reading the files with a rule of its own" "the same lamp for" <<'PY'
p = "Sources/LampDKit/NodeRows.swift"
s = open(p).read()
old = "V1ProbeSource.rows(from: reading.report, identity: identity, at: now)"
new = ("V1ProbeSource.rows(from: RemoteSessionsDecoder.Report(sessions: reading.report.sessions.map { "
       "$0.fileStatus == .shell ? $0.with(statusFromFile: .idle) : $0 }, windows: reading.report.windows), "
       "identity: identity, at: now)")
open(p, "w").write(s.replace(old, new, 1))
PY

# lampd reads its own files with no host, and the resolver looked a session's
# file up by host: a move made on this machine moved nothing on the phone (D184).
protect Sources/LampBoardCore/Workspace/RemoteWorkspaceResolver.swift
suites "lampd: a session moved by the person (D184)"
attack_platform Scripts/test-lampd.sh "lampd's own sessions unknown to the resolver" "where it was moved" <<'PY'
p = "Sources/LampBoardCore/Workspace/RemoteWorkspaceResolver.swift"
s = open(p).read()
open(p, "w").write(s.replace(" && ($0.host == host || $0.host == nil)", " && $0.host == host", 1))
PY

# LampMaster's conversation with no way to it from the Hub: its row gone from the
# column (round 11), and the band there only with cards (28 November 2026).
protect Sources/LampBoardCore/Bar/HubAsk.swift
attack_platform Scripts/test-linux.sh "no way to LampMaster from the Hub's field" "open and empty, the Hub's field offers LampMaster" <<'PY'
p = "Sources/LampBoardCore/Bar/HubAsk.swift"
s = open(p).read()
open(p, "w").write(s.replace("case .empty: return [.talkToLampMaster]", "case .empty: return []", 1))
PY

# «End session…» on a project of several, ending the most urgent one unsaid.
protect Sources/LampBoardCore/Menus/Menus.swift
attack_platform Scripts/test-linux.sh "a project's End session that does not say whose" "says which; nothing else does" <<'PY'
p = "Sources/LampBoardCore/Menus/Menus.swift"
s = open(p).read()
open(p, "w").write(s.replace('named("End session…", "End %@…", state)', '"End session…"', 1))
PY

# A project the filter takes away, gone from the Hub's column.
protect Sources/LampBoardCore/Models/ProjectColumn.swift
attack_platform Scripts/test-linux.sh "a filtered project with no heading" "no project leaves the list" <<'PY'
p = "Sources/LampBoardCore/Models/ProjectColumn.swift"
s = open(p).read()
open(p, "w").write(s.replace("let everything = ColumnLayout.render(state, options: options.everything).rows", "let everything = ColumnLayout.render(state, options: options).rows", 1))
PY

# A conversation that works, folded with the silent ones (D195).
protect Sources/LampBoardCore/Models/ProjectColumn.swift
attack_platform Scripts/test-linux.sh "folding hides one that works" "Folding folds only the silent ones" <<'PY'
p = "Sources/LampBoardCore/Models/ProjectColumn.swift"
s = open(p).read()
open(p, "w").write(s.replace("session.status == .idle }", "session.status == .idle || session.status == .working }", 1))
PY

# A heading all yellow over a conversation that waits for the person.
protect Sources/LampBoardCore/Models/ProjectColumn.swift
attack_platform Scripts/test-linux.sh "a heading that hides what waits for the person" "red and orange over everything" <<'PY'
p = "Sources/LampBoardCore/Models/ProjectColumn.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard hot.isEmpty else { return hot }", "guard hot.count < 100 else { return hot }", 1))
PY

# A machine that does not answer, read as «no session».
protect Sources/LampBoardCore/Models/ProjectColumn.swift
attack_platform Scripts/test-linux.sh "cannot check read as no session" "cannot check is not none" <<'PY'
p = "Sources/LampBoardCore/Models/ProjectColumn.swift"
s = open(p).read()
open(p, "w").write(s.replace("sight($0) == .answers } ?? true", "sight($0) != .unknown } ?? true", 1))
PY

# A project dragged among others landing by an index counted over another list.
protect Sources/LampBoardCore/Models/RowOrder.swift
attack_platform Scripts/test-linux.sh "a dragged project landing one place off" "lands by its neighbour" <<'PY'
p = "Sources/LampBoardCore/Models/RowOrder.swift"
s = open(p).read()
open(p, "w").write(s.replace("rest.insert(path, at: at)\n        } else if let last", "rest.insert(path, at: min(at + 1, rest.count))\n        } else if let last", 1))
PY

# The panel drawing more than it is tall.
protect Sources/LampBoardCore/Models/PanelMetrics.swift
attack_platform Scripts/test-linux.sh "a panel shorter than its lines" "as tall as what it draws" <<'PY'
p = "Sources/LampBoardCore/Models/PanelMetrics.swift"
s = open(p).read()
open(p, "w").write(s.replace("? sizes.slim : sizes.line", "? sizes.slim : sizes.slim", 1))
PY

# A role's cap shown as what it spent: until 28 November 2026 nothing counted a
# role's week, and the only figure about tokens was the cap.
protect Sources/LampDKit/TeamCommand.swift
suites "lampd: teams"
attack_platform Scripts/test-lampd.sh "a role's cap shown as its spend" "a cap is never a spend" <<'PY'
p = "Sources/LampDKit/TeamCommand.swift"
s = open(p).read()
open(p, "w").write(s.replace("role.weekTokens = role.measure.flatMap { $0.calls > 0 || $0.tokens > 0 ? $0.tokens : nil }", "role.weekTokens = role.measure.flatMap { $0.calls > 0 || $0.tokens > 0 ? $0.tokens : nil } ?? role.tokens", 1))
PY

# A line moved in the Hub's column by a drag: the leave to ask that conversation,
# given when the drag began, does not stay.
protect Sources/LampBoardCore/Peer/SessionMention.swift
attack_platform Scripts/test-linux.sh "leave kept by a drag that was a move" "leave taken back" <<'PY'
p = "Sources/LampBoardCore/Peer/SessionMention.swift"
s = open(p).read()
open(p, "w").write(s.replace("{ until[asker]?[target] = nil }", "{ }", 1))
PY

# `lampd stop --help` turned the global STOP on (28 November 2026): the arguments
# were looked for, never read. Checked before any verb, for the real binary.
protect Sources/LampD/main.swift
suites "lampd: arguments"
attack_platform Scripts/test-lampd.sh "a verb that acts on --help" "the binary itself: a verb with --help" <<'PY'
p = "Sources/LampD/main.swift"
s = open(p).read()
open(p, "w").write(s.replace("if case .refused(let why, let code) = LampDArguments.check(arguments) {", "if environment[\"NEVER\"] != nil, case .refused(let why, let code) = LampDArguments.check(arguments) {", 1))
PY

# The manual in a run's command line by a function nobody calls: the agent told nothing.
protect Sources/LampD/TaskVerb.swift
suites "lampd: the agents' skill"
attack_platform Scripts/test-lampd.sh "a run without the agents' manual" "an agent with the skill alone files an item" <<'PY'
p = "Sources/LampD/TaskVerb.swift"
s = open(p).read()
open(p, "w").write(s.replace("process: SkilledProcess(LiveTaskProcess(", "process: (LiveTaskProcess(", 1).replace("), paths: paths, selfPath: selfPath), claude: TaskRunner", ")), claude: TaskRunner", 1))
PY

# A command in the manual that the binary does not take: the agent copies it, and is refused.
protect Sources/LampBoardCore/Manual/AgentManualText.swift
suites "lampd: the agents' skill"
attack_platform Scripts/test-lampd.sh "a command in the manual that is not there" "every lampd command in the manual is one the binary takes" <<'PY'
p = "Sources/LampBoardCore/Manual/AgentManualText.swift"
s = open(p).read()
open(p, "w").write(s.replace("--kind blocked --open", "--kind blocked --pending", 1))
PY

# A word at a plain page read as a form's yes: an agent acts on what nobody agreed to.
protect Sources/LampBoardCore/Requests/RequestPlain.swift
suites "lampd: requests"
attack_platform Scripts/test-lampd.sh "a word read as a form's yes" "a word is no yes of a form" <<'PY'
p = "Sources/LampBoardCore/Requests/RequestPlain.swift"
s = open(p).read()
open(p, "w").write(s.replace("if option == Self.acceptOption || option == Self.rejectOption {", "if option == nil {\n                response = .object([\"decision\": .string(\"accept\")])\n            } else if option == Self.acceptOption || option == Self.rejectOption {", 1))
PY

# An agent that answers its own request, from inside its conversation. Three refusals stand on
# the terminal's road, one after another: PersonVerbs (A-D07), PersonOnly's door (D267), and
# RequestCommand's own; each alone hid the others' removal, so the three are taken out together.
protect Sources/LampDKit/Requests/RequestCommand.swift Sources/LampDKit/PersonVerbs.swift Sources/LampDKit/Costs/PersonOnly.swift
suites "lampd: requests"
attack_platform Scripts/test-lampd.sh "an agent answering for the person" "› routes :2750: nobody answers for the person" <<'PY'
asked = '["respond", "skip", "dismiss"]'
p = "Sources/LampDKit/Requests/RequestCommand.swift"
s = open(p).read()
open(p, "w").write(s.replace("if case .agent(let why) = caller { return", "if case .agent(let why) = caller, args.isEmpty { return", 1))
p = "Sources/LampDKit/PersonVerbs.swift"
s = open(p).read()
open(p, "w").write(s.replace('return item.contains(verb) ? "item \\(verb)" : nil', 'return item.contains(verb) && !' + asked + '.contains(verb) ? "item \\(verb)" : nil', 1))
p = "Sources/LampDKit/Costs/PersonOnly.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard itemVerbs.contains(verb) else { return nil }", "guard itemVerbs.contains(verb), !" + asked + ".contains(verb) else { return nil }", 1))
PY

# A newer request taking the place of another agent's: their question gone unasked.
protect Sources/LampDKit/Requests/RequestDesk.swift
suites "lampd: requests"
attack_platform Scripts/test-lampd.sh "another agent's request replaced" "takes the older's place, and no other's" <<'PY'
p = "Sources/LampDKit/Requests/RequestDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("entry.isOpen, Self.sameOwner(entry.item, item),", "entry.isOpen,", 1))
PY

# The same, said of itself: an agent that names another's conversation.
protect Sources/LampDKit/Requests/RequestDesk.swift
suites "lampd: requests"
attack_platform Scripts/test-lampd.sh "an agent taken at its word" "another agent's question is never taken away" <<'PY'
p = "Sources/LampDKit/Requests/RequestDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("Self.sameOwner(entry.item, item), asker.owns(entry.item),", "Self.sameOwner(entry.item, item),", 1))
PY

# Another verdict after the end, told as written.
protect Sources/LampDKit/Requests/RequestDesk.swift
suites "lampd: requests"
attack_platform Scripts/test-lampd.sh "a second verdict told as written" "verdicts in two sittings" <<'PY'
p = "Sources/LampDKit/Requests/RequestDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("return .no(again(item,", "if row.state == .answered, request.kind == .requestItemVerdicts { return .no(.already) }\n            return .no(again(item,", 1))
PY

# Work in review on its page (A-A18, A-W02, A-W13): the verdict's verbs, the box, the note, the links.
protect Sources/LampBoardCore/Registro/ItemFacts.swift
attack_platform Scripts/test-linux.sh "work in review offers no verdict" "takes the three verdicts" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemFacts.swift"
s = open(p).read()
open(p, "w").write(s.replace("if facts.review?.awaitsVerdict == true { facts.verbs += ItemReview.verbs.map(\\.rawValue) }", "", 1))
PY

protect Sources/LampBoardCore/Products/InboxReview.swift
attack_platform Scripts/test-linux.sh "a verdict button its machine does not take" "nothing without the verbs" <<'PY'
p = "Sources/LampBoardCore/Products/InboxReview.swift"
s = open(p).read()
open(p, "w").write(s.replace("facts?.review?.awaitsVerdict == true && ItemReview.verbs.allSatisfy(has)", "facts?.review?.awaitsVerdict == true", 1))
PY

protect Sources/LampBoardCore/Registro/RegistroEvent.swift
attack_platform Scripts/test-linux.sh "changes asked with no note" "is refused before it leaves" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroEvent.swift"
s = open(p).read()
open(p, "w").write(s.replace('if (text ?? "").trimmed.isEmpty { return "say what to change: a request for changes has a note" }', "", 1))
PY

protect Sources/LampBoardCore/Products/InboxReview.swift
attack_platform Scripts/test-linux.sh "a product's card opens any address" "a link only to a web address" <<'PY'
p = "Sources/LampBoardCore/Products/InboxReview.swift"
s = open(p).read()
open(p, "w").write(s.replace("link: product.url.flatMap { ItemLink($0)?.address }", "link: product.url.flatMap { URL(string: $0) }", 1))
PY

protect Sources/LampDKit/ItemReach.swift
suites "lampd: the verdict's roads"
attack_platform Scripts/test-lampd.sh "the Inbox row says nothing of the work" "carries its work, its role" <<'PY'
p = "Sources/LampDKit/ItemReach.swift"
s = open(p).read()
open(p, "w").write(s.replace("context.review = { reviews[$0.item.id] }", 'context.review = { _ in reviews["no such item"] }', 1))
PY

protect Sources/LampDKit/ItemDesk.swift
suites "lampd: the verdict's roads"
attack_platform Scripts/test-lampd.sh "the Mac's verdict taken and not run" "over its link" <<'PY'
p = "Sources/LampDKit/ItemDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("if Self.reviewVerbs[action.verb] != nil { return try review(action, device: device, now: now) }", "", 1))
PY

protect Sources/LampDKit/Products/ItemDesk+Review.swift
suites "lampd: the verdict's roads"
attack_platform Scripts/test-lampd.sh "an agent's verdict over the link" "an agent gives no verdict" <<'PY'
p = "Sources/LampDKit/Products/ItemDesk+Review.swift"
s = open(p).read()
open(p, "w").write(s.replace('if let why = PersonOnly.refusal(caller(), to: "give a verdict on work in review") { return no(.invalid, why) }', "", 1))
PY

# A run whose own hook is refused: the guard would fail open.
protect Sources/LampDKit/RunScope.swift
suites "lampd: the agents' skill"
attack_platform Scripts/test-lampd.sh "the guard refused inside a run" "the run's own hooks run inside it" <<'PY'
p = "Sources/LampDKit/RunScope.swift"
s = open(p).read()
open(p, "w").write(s.replace("\"guard\", \"skill\"", "\"skill\"", 1))
PY

# What its task's end closed, put among the done.
protect Sources/LampBoardCore/Registro/ItemShape.swift
suites "lampd: a request and its task"
attack_platform Scripts/test-lampd.sh "closed with its task, as done" "closed with its task is not Done" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemShape.swift"
s = open(p).read()
open(p, "w").write(s.replace("if [.taskClosed, .staleTarget, .lapsed]", "if [.staleTarget, .lapsed]", 1))
PY

# A yes to a file that changed while the person read it.
protect Sources/LampDKit/Requests/RequestDesk.swift
suites "lampd: a request and what it is about"
attack_platform Scripts/test-lampd.sh "a yes to a file that changed" "the file changes while the person reads" <<'PY'
p = "Sources/LampDKit/Requests/RequestDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("if look, let why = try targetRefusal", "if look, device.isEmpty, let why = try targetRefusal", 1))
PY

# A request that said nothing answered by another agent (A-I20, D400).
protect Sources/LampDKit/Requests/RequestDesk+Reply.swift
suites "lampd: an agent answers another's request"
attack_platform Scripts/test-lampd.sh "a request of the person's answered by an agent" "a request that says nothing is the person's" <<'PY'
p = "Sources/LampDKit/Requests/RequestDesk+Reply.swift"
s = open(p).read()
open(p, "w").write(s.replace("policy: ResolverPolicy.snapshot(column: row.resolver))", "policy: ResolverPolicy.snapshot(requested: .anyone))", 1))
PY

# An addressed request answered by its role while it is paused (A-I21).
protect Sources/LampDKit/Requests/RequestDesk+Reply.swift
suites "lampd: an agent answers another's request"
attack_platform Scripts/test-lampd.sh "a paused addressee that still answers" "paused, it is the person's again" <<'PY'
p = "Sources/LampDKit/Requests/RequestDesk+Reply.swift"
s = open(p).read()
open(p, "w").write(s.replace("case .paused: return .paused\n", "case .paused: return .active\n", 1))
PY

# Two answers at once past a run's cap (A-I37).
protect Sources/LampDKit/Requests/RequestDesk+Reply.swift
suites "lampd: the cap of a run on other tasks' requests"
attack_platform Scripts/test-lampd.sh "the cap of a run raced" "two answers at once" <<'PY'
p = "Sources/LampDKit/Requests/RequestDesk+Reply.swift"
s = open(p).read()
open(p, "w").write(s.replace("return try FileLock.with(lock) { try replyHeld(item, response, by: scope, now: now) }", "return try replyHeld(item, response, by: scope, now: now)", 1))
PY

# A project's .env handed over by its agent (A-W12, verifier four).
protect Sources/LampDKit/Products/ProductDeliver.swift
suites "lampd: verifier four on an agent's files and a version sent again"
attack_platform Scripts/test-lampd.sh "a hidden file delivered" "a hidden file and a secret's name are not handed over" <<'PY'
p = "Sources/LampDKit/Products/ProductDeliver.swift"
s = open(p).read()
open(p, "w").write(s.replace(".fileRefusal(folder: folder, inside: inside) {", ".fileRefusal(folder: folder, inside: inside), false {", 1))
PY

# A session's question left in the Inbox after the session answered it (A-I40).
protect Sources/LampDKit/HookTee.swift
suites "lampd: a session's question in the Inbox"
attack_platform Scripts/test-lampd.sh "a question answered in the session still waiting" "answered in the session" <<'PY'
p = "Sources/LampDKit/HookTee.swift"
s = open(p).read()
open(p, "w").write(s.replace("if Self.goneOn.contains(signal.event), !signal.isFromSubagent, let moved { moved(signal.sessionId) }", "", 1))
PY

# The same file delivered twice, two products.
protect Sources/LampDKit/Products/ProductDeliver.swift
suites "lampd: a file delivered"
attack_platform Scripts/test-lampd.sh "a file delivered twice" "is asked again and is the same product" <<'PY'
p = "Sources/LampDKit/Products/ProductDeliver.swift"
s = open(p).read()
open(p, "w").write(s.replace("\"sha256:\" + sha),", "\"sha256:\" + sha + UUID().uuidString),", 1))
PY

# An effect done twice: killed between two, done again from the first.
protect Sources/LampDKit/Decisions/DecisionDesk+Run.swift
suites "lampd: the end of a decision"
attack_platform Scripts/test-lampd.sh "an effect done twice" "killed at any moment, two hundred times" <<'PY'
p = "Sources/LampDKit/Decisions/DecisionDesk+Run.swift"
s = open(p).read()
open(p, "w").write(s.replace("for n in option.effects.indices {", "try store.write { tx in _ = try tx.query(\"DELETE FROM decisionEffects WHERE item = ?\", [.text(item)]) }\n            for n in option.effects.indices {", 1))
PY

# A decision altered in the file, done as it was altered.
protect Sources/LampDKit/Decisions/DecisionSigning.swift
suites "lampd: decisions"
attack_platform Scripts/test-lampd.sh "an altered decision done" "altered in the file" <<'PY'
p = "Sources/LampDKit/Decisions/DecisionSigning.swift"
s = open(p).read()
open(p, "w").write(s.replace("return zip(expected, actual)", "return true || zip(expected, actual)", 1))
PY

# The rights of a proposer not read again when an effect is done.
protect Sources/LampDKit/Decisions/DecisionEffects.swift
suites "lampd: decisions"
attack_platform Scripts/test-lampd.sh "an effect past its proposer's rights" "a right lost since is a no" <<'PY'
p = "Sources/LampDKit/Decisions/DecisionEffects.swift"
s = open(p).read()
open(p, "w").write(s.replace("if let why = try rights.refusal(effect.items + tree", "if n > 90, let why = try rights.refusal(effect.items + tree", 1))
PY

# A run that settles another project's items.
protect Sources/LampD/main.swift
suites "lampd: the agents' skill"
attack_platform Scripts/test-lampd.sh "a run with no scope" "its own project's items and what its role was given" <<'PY'
p = "Sources/LampD/main.swift"
s = open(p).read()
open(p, "w").write(s.replace('let bound = arguments.prefix(2) == ["task", "exec"] ? nil :', 'let bound = environment["NEVER"] == nil ? nil :', 1))
PY

# What a run made, left in its text: an engine nobody calls.
protect Sources/LampD/TaskVerb.swift
suites "lampd: what the work made"
attack_platform Scripts/test-lampd.sh "a run's products written nowhere" "both are on its item, with its run" <<'PY'
p = "Sources/LampD/TaskVerb.swift"
s = open(p).read()
open(p, "w").write(s.replace("do { try ProductDesk(paths: paths).adopt(", "if ProcessInfo.processInfo.environment[\"NEVER\"] != nil { do { try ProductDesk(paths: paths).adopt(", 1).replace("is not on its item: \\(error)\\n\".utf8))\n        }", "is not on its item: \\(error)\\n\".utf8))\n        } }", 1))
PY

# A stopped project's answered task started again by the round: the executor is
# a reader of the project's STOP like the brake and the guard.
protect Sources/LampDKit/TaskExecutor+Resume.swift
suites "lampd: the full executor"
attack_platform Scripts/test-lampd.sh "a stopped project's task started again" "› defer: a project's own STOP holds the resume" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Resume.swift"
s = open(p).read()
# Not taken out: a `var` never mutated is an error in the strict build, and the gate went red
# on the build and never on the case.
open(p, "w").write(s.replace("        facts.stopped = isStopped(record)\n", "        facts.stopped = false\n", 1))
PY

# One team stopped and the others going on: a STOP that only the global file
# held would let a stopped team's director wake (28 November 2026).
protect Sources/LampDKit/RegistroStore.swift
suites "lampd: teams"
attack_platform Scripts/test-lampd.sh "a project's own STOP not read" "stop --project holds one team" <<'PY'
p = "Sources/LampDKit/RegistroStore.swift"
s = open(p).read()
open(p, "w").write(s.replace("public func stopped(project: String) -> Bool { stopped || projectStopped(project) }", "public func stopped(project: String) -> Bool { stopped }", 1))
PY

# The executor's key for a turn, no longer the net's: the question is filed twice (D206).
protect Sources/LampDKit/TaskExecutor+Items.swift
suites "lampd: one question, one answer"
attack_platform Scripts/test-lampd.sh "each run's reading of a turn a write of its own" "the net reads the turn before its run ends" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Items.swift"
s = open(p).read()
open(p, "w").write(s.replace('$0.hasPrefix("said:") ? $0 : ', '$0.hasPrefix("never:") ? $0 : ', 1))
PY

# A live session's question, filed with lampd item and again from its last words.
protect Sources/LampDKit/RegistroRound.swift
suites "lampd: one question, one answer"
attack_platform Scripts/test-lampd.sh "the net not told what was asked properly" "a live session asks with lampd item" <<'PY'
p = "Sources/LampDKit/RegistroRound.swift"
s = open(p).read()
open(p, "w").write(s.replace('asked: { state.asked(by: $0, at: $1) }, ', '', 1))
PY

# Withdrawn, its agent is told, in the same write (D352).
protect Sources/LampDKit/ItemDesk.swift
suites "lampd: put away, taken back, and back again"
attack_platform Scripts/test-lampd.sh "a withdrawal told to nobody" "Withdrawn: its agent is told why" <<'PY'
p = "Sources/LampDKit/ItemDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('var events = [message(ItemMessage.withdrawn, action.text?.trimmed ?? "")]', 'var events: [RegistroEvent] = []', 1))
PY

# Only the person puts away (D350). Three refusals stand on a conversation's road, one after
# another: PersonVerbs (A-D07), the door's «--device is the person's» (D267), and the command's
# own; each alone hid the others' removal, so the three are taken out together.
protect Sources/LampDKit/RegistroCommand+Action.swift Sources/LampDKit/PersonVerbs.swift Sources/LampDKit/Costs/PersonOnly.swift
suites "lampd: put away, taken back, and back again"
attack_platform Scripts/test-lampd.sh "a conversation that puts away" "a conversation does not put away" <<'PY'
p = "Sources/LampDKit/RegistroCommand+Action.swift"
s = open(p).read()
open(p, "w").write(s.replace('case .archive, .withdraw: guard o.value("device") != nil, !inSession else { return nil }', 'case .archive, .withdraw: guard o.value("device") != nil else { return nil }', 1))
p = "Sources/LampDKit/PersonVerbs.swift"
s = open(p).read()
s = s.replace('"archive", "restore", "keep", "unread"]', '"restore", "keep", "unread"]', 1)
open(p, "w").write(s.replace('if ["say", "spoke", "withdraw", "decide-by"]', 'if ["say", "spoke", "decide-by"]', 1))
p = "Sources/LampDKit/Costs/PersonOnly.swift"
s = open(p).read()
open(p, "w").write(s.replace('if case .agent(let why) = caller() { return "--device is the person', 'if case .agent(let why) = caller(), !["archive", "withdraw"].contains(verb) { return "--device is the person', 1))
PY

# The first gift stands (D352).
protect Sources/LampDKit/ItemDesk.swift
suites "lampd: put away, taken back, and back again"
attack_platform Scripts/test-lampd.sh "a second gift that takes the first" "Given from two devices at once" <<'PY'
p = "Sources/LampDKit/ItemDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('if let holder = action.holder, let has = entry.givenTo, has != holder, has != action.to {', 'if let holder = action.holder, let has = entry.givenTo, has != holder, has != action.to, has.isEmpty {', 1))
PY

# A day that has passed is refused (D350).
protect Sources/LampDKit/ItemDesk.swift
suites "lampd: put away, taken back, and back again"
attack_platform Scripts/test-lampd.sh "a day that has passed taken" "Put off to a day that has passed is refused" <<'PY'
p = "Sources/LampDKit/ItemDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('if let until = action.until, until <= now {', 'if let until = action.until, until <= now, action.item.isEmpty {', 1))
PY

# Opened again after a withdrawal, its agent is told (D352).
protect Sources/LampDKit/ItemDesk.swift
suites "lampd: put away, taken back, and back again"
attack_platform Scripts/test-lampd.sh "opened again and nobody told" "Withdrawn: its agent is told why" <<'PY'
p = "Sources/LampDKit/ItemDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('if action.verb == .reopen, let entry', 'if action.verb == .reopen, action.item.isEmpty, let entry', 1))
PY

# Q3: the check and the write of an answer are one step, or the second of two devices is not told.
protect Sources/LampDKit/ItemDesk.swift
suites "lampd: one question, one answer"
attack_platform Scripts/test-lampd.sh "two devices' answers both written" "the Mac's link and the phone's v1 say the same" <<'PY'
p = "Sources/LampDKit/ItemDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('if action.verb == .answer { return try FileLock', 'if action.verb == .answer, device.isEmpty { return try FileLock', 1))
PY

# Asked anew between the look and the write: the words of the answer refused there are kept.
protect Sources/LampDKit/ItemDesk.swift
suites "lampd: one question, one answer"
attack_platform Scripts/test-lampd.sh "words of an answer refused at the write lost" "Asked anew between the look and the write" <<'PY'
p = "Sources/LampDKit/ItemDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('            keep(action, device: device, now: now)\n            throw', '            throw', 1))
PY

# An answer that did not arrive, given again to what the item asked before (D200, D206).
protect Sources/LampDKit/ItemDesk.swift
suites "lampd: one question, one answer"
attack_platform Scripts/test-lampd.sh "an answer to the question before taken when the last did not arrive" "is not given again to what the item asked before" <<'PY'
p = "Sources/LampDKit/ItemDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('if entry.isOpen || stuck, let why = entry.stale', 'if entry.isOpen, let why = entry.stale', 1))
PY

# Another picture is another answer: taken for a retry, it would be lost with «sent» on screen.
protect Sources/LampBoardCore/Registro/AnswerOnce.swift
suites "lampd: one question, one answer"
attack_platform Scripts/test-lampd.sh "another picture taken for the first one's retry" "another picture is another answer" <<'PY'
p = "Sources/LampBoardCore/Registro/AnswerOnce.swift"
s = open(p).read()
open(p, "w").write(s.replace('Set(files).isSubset(of: had)', '(Set(files).isSubset(of: had) || !had.isEmpty)', 1))
PY

# Q2k: exit 0, and nothing written.
protect Sources/LampDKit/RegistroCommand+Action.swift
suites "lampd: one question, one answer"
attack_platform Scripts/test-lampd.sh "another write under a used key dropped in silence" "another question under a key already used" <<'PY'
p = "Sources/LampDKit/RegistroCommand+Action.swift"
s = open(p).read()
open(p, "w").write(s.replace('saying != item.saying else { return nil }', 'saying != saying else { return nil }', 1))
PY

# Q6: put off, and asked with other options. Two rules bring it back: the fold's, for a new
# shape (D206), and the put-off's own fingerprint, for anything it asks that changed (D351);
# each alone hid the other's removal, so both are taken out.
protect Sources/LampBoardCore/Registro/RegistroFold.swift Sources/LampBoardCore/Registro/ItemHide.swift
suites "lampd: one question, one answer"
attack_platform Scripts/test-lampd.sh "a question put off staying off when it asks something else" "› Q6: a question put off and asked with other options comes back" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroFold.swift"
s = open(p).read()
open(p, "w").write(s.replace('if item.edition != nil, entry.asked.shapeChanged(by: item) { entry.snoozedUntil = nil }', '', 1))
p = "Sources/LampBoardCore/Registro/ItemHide.swift"
s = open(p).read()
open(p, "w").write(s.replace("if let away = snoozePrint, away != print {", "if let away = snoozePrint, away != print, false {", 1))
PY

# Z1: a director that failed and is not started again is nobody (D207).
protect Sources/LampDKit/RecoveryDesk+Facts.swift
suites "lampd: one question, one answer"
attack_platform Scripts/test-lampd.sh "a failed director still counted on" "its failed run is one" <<'PY'
p = "Sources/LampDKit/RecoveryDesk+Facts.swift"
s = open(p).read()
open(p, "w").write(s.replace('return last == RunState.succeeded.rawValue', 'return last != ""', 1))
PY

# Z1: the one signal per item of 2.6.1 closes.
protect Sources/LampDKit/TeamWaker+Absences.swift
suites "lampd: one question, one answer"
attack_platform Scripts/test-lampd.sh "2.6.1's signals left for ever" "the ones of 2.6.1 go too" <<'PY'
p = "Sources/LampDKit/TeamWaker+Absences.swift"
s = open(p).read()
open(p, "w").write(s.replace('if known.hasPrefix(key + ":") {', 'if known.hasPrefix(key + ";") {', 1))
PY

# An answer carried to the agent that asked goes once (§7): a fold that forgets
# the delivered mark sends it again at every round and after every restart.
protect Sources/LampBoardCore/Registro/RegistroFold.swift
suites "lampd: the answer reaches the agent that asked"
attack_platform Scripts/test-lampd.sh "an answer carried again at every round" "not sent again after a restart" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroFold.swift"
s = open(p).read()
open(p, "w").write(s.replace("                delivered = true\n", "", 1))
PY

# Where the person's words go is asked when they go, by the function the page
# shows (D196): a courier that only looks at the item's own conversation leaves a
# role's answers undelivered for ever, under a page that names where they went
# (29 November 2026).
protect Sources/LampDKit/AnswerCourier+Trips.swift
suites "lampd: the answer reaches the agent that asked"
attack_platform Scripts/test-lampd.sh "an answer carried only to the item's own conversation" "the words arrived in the conversation the page named" <<'PY'
p = "Sources/LampDKit/AnswerCourier+Trips.swift"
s = open(p).read()
open(p, "w").write(s.replace("            guard let session = route.session, let word = DeliveryDesk.answer(entry),\n", "            guard let session = entry.item.owner.liveSession, route.session != nil, let word = DeliveryDesk.answer(entry),\n", 1))
PY

# An answer that did not arrive is told once, whatever conversation it was for.
protect Sources/LampBoardCore/Registro/ItemRoute.swift
suites "lampd: the answer reaches the agent that asked"
attack_platform Scripts/test-lampd.sh "an answer that did not arrive and is never told" "Your answer did not arrive" <<'PY'
p = "Sources/LampBoardCore/Registro/ItemRoute.swift"
s = open(p).read()
open(p, "w").write(s.replace("let stuck = waited > patience &&", "let stuck = false && waited > patience &&", 1))
PY

# An agent's reply rings once, with its words, and its tap opens the item (D203).
protect Sources/LampDKit/RegistroRound.swift
suites "lampd: the Registro"
attack_platform Scripts/test-lampd.sh "a reply that rings nobody" "each reply rings" <<'PY'
p = "Sources/LampDKit/RegistroRound.swift"
s = open(p).read()
open(p, "w").write(s.replace('RegistroPushLine(id: row.id + "#" + reply.id,', 'RegistroPushLine(id: row.id,', 1))
PY

# Picked up is our message in the transcript and work after it (D197), never the
# message alone.
protect Sources/LampDKit/ItemPickup.swift
suites "lampd: the Inbox's model"
attack_platform Scripts/test-lampd.sh "picked up on the message alone" "taken, not worked on" <<'PY'
p = "Sources/LampDKit/ItemPickup.swift"
s = open(p).read()
open(p, "w").write(s.replace('                found = true\n                seen = Seen()\n', '                found = true\n                seen = Seen()\n                seen.picked = at\n', 1))
PY

# The agent is reminded once (D197): at every round it is a nag in a conversation
# the person reads.
protect Sources/LampDKit/AnswerCourier+Trips.swift
suites "lampd: the Inbox's model"
attack_platform Scripts/test-lampd.sh "a reminder at every round" "one reminder" <<'PY'
p = "Sources/LampDKit/AnswerCourier+Trips.swift"
s = open(p).read()
open(p, "w").write(s.replace('entry.isWithAgent, let way = entry.way, way.nudged == nil,', 'entry.isWithAgent, let way = entry.way,', 1))
PY

# No agent speaks as the person (D197): a device said from inside a conversation is
# not theirs.
protect Sources/LampDKit/RegistroCommand+Action.swift
suites "lampd: the Inbox's model"
attack_platform Scripts/test-lampd.sh "an agent that speaks as the person" "inside a conversation nobody speaks as the person" <<'PY'
p = "Sources/LampDKit/RegistroCommand+Action.swift"
s = open(p).read()
open(p, "w").write(s.replace('case .say, .spoke: guard o.value("device") != nil, !inSession else { return nil }', 'case .say, .spoke: guard o.value("device") != nil else { return nil }', 1))
PY

# The limit on an agent's resolve is the engine's, not the guard's (D198): without it
# an agent closes a question nobody answered.
protect Sources/LampDKit/RegistroCommand.swift
suites "lampd: the Inbox's model"
attack_platform Scripts/test-lampd.sh "an agent that closes what nobody answered" "an agent closes no question nobody answered" <<'PY'
p = "Sources/LampDKit/RegistroCommand.swift"
s = open(p).read()
open(p, "w").write(s.replace('if verb == "resolve", let why = state[item]?.settleRefusal(', 'if verb == "resolve", false, let why = state[item]?.settleRefusal(', 1))
PY

# Where the answer stands, the agent is told which question it answered (D200).
protect Sources/LampDKit/RegistroCommand+Action.swift
suites "lampd: the Inbox's model"
attack_platform Scripts/test-lampd.sh "an answer that does not say what it answered" "Cap at 60?" <<'PY'
p = "Sources/LampDKit/RegistroCommand+Action.swift"
s = open(p).read()
open(p, "w").write(s.replace('(entry.answeredTo(item.createdAt).map { "\\n" + $0 } ?? "")', '""', 1))
PY

# A picture is refused before the disk is short (D197).
protect Sources/LampDKit/ItemFiles.swift
suites "lampd: the Inbox's model"
attack_platform Scripts/test-lampd.sh "a picture that fills the disk" "disk is nearly full: under 5 GB would be left, got kept" <<'PY'
p = "Sources/LampDKit/ItemFiles.swift"
s = open(p).read()
open(p, "w").write(s.replace('free - Int64(bytes) < Self.floor', 'free - Int64(bytes) < 0', 1))
PY

# A problem given to an agent stays until its check passes, and the gift goes
# once (28 November 2026): without the delivered mark every round gives it again.
protect Sources/LampDKit/DeliveryDesk.swift
suites "lampd: the item's page"
attack_platform Scripts/test-lampd.sh "a problem given again at every round" "given to its agent once" <<'PY'
p = "Sources/LampDKit/DeliveryDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("subject: stamp(entry.givenAt)", "subject: UUID().uuidString", 1).replace("return !way.delivered && !way.unknown }", "return true }", 1))
PY

# An item given to an agent leaves the list when its conversation has it: one
# that leaves at the press is lost whenever the message does not arrive.
protect Sources/LampBoardCore/Registro/RegistroFold.swift
suites "lampd: the item's page"
attack_platform Scripts/test-lampd.sh "an item that leaves the list before its agent has it" "still there to look at" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroFold.swift"
s = open(p).read()
open(p, "w").write(s.replace("if outcome == .delivered, entry.isOpen, entry.item.kind != .problem, work != true {", "if entry.isOpen, entry.item.kind != .problem, work != true {", 1))
PY

# The check an agent writes is run on the person's press: one that destroys, or
# that only the person may run, is not a check.
protect Sources/LampBoardCore/Registro/RegistroModel.swift
suites "lampd: the item's page"
attack_platform Scripts/test-lampd.sh "a check that may do anything" "a command that destroys is never run as a check" <<'PY'
p = "Sources/LampBoardCore/Registro/RegistroModel.swift"
s = open(p).read()
open(p, "w").write(s.replace("if let impact = PermissionImpact.of(tool: \"Bash\", line: text), PermissionImpact.warns(impact) {", "if let impact = PermissionImpact.of(tool: \"Bash\", line: text), PermissionImpact.warns(impact), false {", 1))
PY

# The service stopped does not turn the lights off (E10 as amended): the
# forced command giving up without the service, as it did before, is a red.
protect Sources/LampDKit/LampDStdio.swift
suites --gate
attack_platform Scripts/test-lampd.sh "v1-stdio that exits 69 when the service is down" "hello says the files are read" <<'PY'
p = "Sources/LampDKit/LampDStdio.swift"
s = open(p).read()
old = "        let log = LampDLog(file:"
open(p, "w").write(s.replace(old, "        if !device.isEmpty { exit(69) }\n" + old, 1))
PY

# The read key's line allowing a terminal: OpenSSH must be seen opening it.
protect Scripts/test-lampd.sh
suites --gate
attack_platform Scripts/test-lampd.sh "a read key's line that lets a terminal open" "the read key's terminal was not refused" <<'PY'
p = "Scripts/test-lampd.sh"
s = open(p).read()
old = 'as_dev "lampd devices revoke lost-phone" >> "$CACHE/devices.log" 2>&1 || failed "lampd devices revoke failed"\n'
new = old + "as_dev \"sed -i 's/^restrict,from=/restrict,pty,from=/' ~/.ssh/authorized_keys\"\n"
open(p, "w").write(s.replace(old, new, 1))
PY

# A phone paired for another network: without its from= it gets in.
protect Scripts/test-lampd.sh
suites --gate
attack_platform Scripts/test-lampd.sh "a phone's line without its from=" "a key from the wrong network got in" <<'PY'
p = "Scripts/test-lampd.sh"
s = open(p).read()
open(p, "w").write(s.replace("--action '$(pub far-action)' --from 192.0.2.0/24", "--action '$(pub far-action)'", 1))
PY

# A revocation that leaves the lines in authorized_keys.
protect Sources/LampDKit/DevicesStore.swift
suites "lampd: devices and authorized_keys"
attack_platform Scripts/test-lampd.sh "a revocation that leaves the phone's lines" "the file as it was" <<'PY'
p = "Sources/LampDKit/DevicesStore.swift"
s = open(p).read()
old = "let rewritten = try AuthorizedKeys.rewrite(text, removing: id, adding: [])"
open(p, "w").write(s.replace(old, "let rewritten = text", 1))
PY

# The hand-over of the hooks' port (19 October 2026, B.4): the socket started
# while lampd runs, as the first retry unit did, is refused by systemd and the
# port stays empty.
protect deploy/lampd/lampd-socket-retry.service
attack_platform Scripts/test-lampd-handover.sh "the socket started while lampd runs" "the hooks' port stayed empty after the tunnel left" <<'PY'
p = "deploy/lampd/lampd-socket-retry.service"
s = open(p).read()
old = ("if systemctl --user is-active -q lampd.service; then systemctl --user stop lampd.service && "
       "systemctl --user start lampd.socket lampd.service; else systemctl --user start lampd.socket; fi")
open(p, "w").write(s.replace(old, "systemctl --user start lampd.socket && systemctl --user try-restart lampd.service", 1))
PY

# lampd stopping shut down the socket systemd passed it: the port deaf for
# every lampd after, the socket still called active (19 October 2026).
protect Sources/LampDKit/LampDService.swift
attack_platform Scripts/test-lampd-handover.sh "lampd's stop shutting down systemd's socket" "the port went deaf when lampd restarted" <<'PY'
p = "Sources/LampDKit/LampDService.swift"
s = open(p).read()
open(p, "w").write(s.replace("        tee?.leave()\n", "        tee?.stop()\n", 1))
PY

# Keys already in place answered "added": the Mac keeps the id and its Forget
# takes off the node a phone authorized by hand (19 October 2026).
protect Sources/LampDKit/DevicesStore.swift
suites "lampd: devices and authorized_keys"
attack_platform Scripts/test-lampd.sh "the same keys again answered as added" "already there, said so" <<'PY'
p = "Sources/LampDKit/DevicesStore.swift"
s = open(p).read()
open(p, "w").write(s.replace("                return .alreadyThere\n", "", 1))
PY

# The house's own lines: a rewrite that drops its comments, with the guard
# that refuses it taken away, must be seen in the file it gives back.
protect Sources/LampDKit/AuthorizedKeys.swift
suites "lampd: devices and authorized_keys"
attack_platform Scripts/test-lampd.sh "authorized_keys rewritten without the house's comments" "the house first, unchanged" <<'PY'
p = "Sources/LampDKit/AuthorizedKeys.swift"
s = open(p).read()
s = s.replace("let kept = lines.filter { line in", 'let kept = lines.filter { !$0.hasPrefix("#") }.filter { line in', 1)
s = s.replace("guard others(in: result) == others(in: text) else {", "guard true else {", 1)
open(p, "w").write(s)
PY

# The journal replaying, after a reconnection, the event the phone holds.
protect Sources/LampDKit/NodeJournal.swift
suites "lampd: the node as a source"
attack_platform Scripts/test-lampd.sh "a journal that replays the event the phone already holds" "the event after what the phone held" <<'PY'
p = "Sources/LampDKit/NodeJournal.swift"
s = open(p).read()
open(p, "w").write(s.replace("return .events(log.filter { $0.seq > since })", "return .events(log.filter { $0.seq >= since })", 1))
PY

# Parity with the Mac's reducer on the recorded flows (§6.2): an answer that
# no longer resists a late signal reduces the flows to other lamps.
protect Sources/LampBoardCore/Models/SessionStatus.swift
suites --gate
attack_platform Scripts/test-lampd.sh "the reducer's downgrade rule inverted for an answer" "the reducer drifted from the Mac's" <<'PY'
p = "Sources/LampBoardCore/Models/SessionStatus.swift"
s = open(p).read()
i = s.index("public var blocksDowngrade: Bool {")
open(p, "w").write(s[:i] + s[i:].replace("{", "{\n        if self == .ready { return false }", 1))
PY

# The app one version behind (compatibility, §6.2): minClient raised without
# saying so shuts it out.
protect Sources/LampBoardCore/V1/V1Protocol.swift
suites --gate
attack_platform Scripts/test-lampd.sh "minClient raised without a word" "it answers a protocol-1 client" <<'PY'
p = "Sources/LampBoardCore/V1/V1Protocol.swift"
s = open(p).read()
open(p, "w").write(s.replace("public static let minClient = 1", "public static let minClient = 2", 1))
PY

# A token APNs says is gone (410) is dropped: kept, every alert for that
# device is a refusal for ever (W4).
protect Sources/LampDKit/NodePushes.swift
suites "lampd: notifications through the relay"
attack_platform Scripts/test-lampd.sh "a gone token kept" "410: the token is dropped" <<'PY'
p = "Sources/LampDKit/NodePushes.swift"
s = open(p).read()
open(p, "w").write(s.replace("if case .gone = outcome { forget(device: device, kind: kind, token: request.token) }", "", 1))
PY

# A Live Activity updated at every look spends the relay's hourly quota in a
# quarter of an hour on a busy machine (seen on the fake node, W4).
protect Sources/LampDKit/NodePushes.swift
suites "lampd: notifications through the relay"
attack_platform Scripts/test-lampd.sh "the Live Activity updated at every look" "at most once a minute" <<'PY'
p = "Sources/LampDKit/NodePushes.swift"
s = open(p).read()
open(p, "w").write(s.replace("public static let liveActivityQuiet: TimeInterval = 60", "public static let liveActivityQuiet: TimeInterval = 0", 1))
PY

# A wait for the person updated the Live Activity at once with no ceiling: 121
# updates in sixteen minutes on the Linux machine, over the relay's 120 an hour
# (24 October 2026).
protect Sources/LampDKit/NodePushes.swift
suites "lampd: notifications through the relay"
attack_platform Scripts/test-lampd.sh "the Live Activity's budget gone" "under the relay's quota" <<'PY'
p = "Sources/LampDKit/NodePushes.swift"
s = open(p).read()
open(p, "w").write(s.replace(",\n                       liveBudgets[id, default: LiveActivityBudget()].take(at: now) {", " {", 1))
PY

# A quota on the Live Activity silenced the alerts too: the relay counts each
# kind apart, and lampd held everything back on any "quota" (24 October 2026).
protect Sources/LampDKit/NodePushes.swift
suites "lampd: notifications through the relay"
attack_platform Scripts/test-lampd.sh "lampd's alerts held back by the Live Activity's quota" "a new wait still rings while the Live Activity waits" <<'PY'
p = "Sources/LampDKit/NodePushes.swift"
s = open(p).read()
open(p, "w").write(s.replace("for alert in plan.alerts where !holds.holds(.alert, at: now) {", "for alert in plan.alerts where !holds.any(at: now) {", 1))
PY

# Relay 1.0.0 takes no collapse id and no withdraw (relay 1.1.0, 28/11/2026):
# a lampd that assumes the new relay sends it what it refuses, and the phone's
# strip says «the relay refused» until the relay is deployed.
protect Sources/LampDKit/NodePushes.swift
suites "lampd: notifications through the relay"
attack_platform Scripts/test-lampd.sh "the relay's version not asked: 1.0.0 taken for 1.1.0" "Against relay 1.0.0 the Registro rings as before" <<'PY'
p = "Sources/LampDKit/NodePushes.swift"
s = open(p).read()
old = "let perItem = relayTakesCollapse(at: now)"
open(p, "w").write(s.replace(old, "let perItem = true", 1))
PY

# A withdraw refused by a relay rolled back within the hour is not the phone's
# news: shown as «the relay refused», it would cry wolf over nothing lost.
protect Sources/LampDKit/NodePushes.swift
suites "lampd: notifications through the relay"
attack_platform Scripts/test-lampd.sh "a refused withdraw shown as the relay refusing" "a withdraw it refuses is not the phone's news" <<'PY'
p = "Sources/LampDKit/NodePushes.swift"
s = open(p).read()
old = "} else if kind == .withdraw, case .refused = outcome {"
open(p, "w").write(s.replace(old, "} else if kind == .withdraw, case .refused = outcome, now < .distantPast {", 1))
PY

chapter "A phone's actions on a fake node"

# Attachments by SFTP (H1.2-9): a new file only. Without SSH_FXF_EXCL a second
# copy under a name already there overwrites the first.
protect Sources/LampBoardNodeLink/NodeConnection.swift
suites --gate
attack_platform Scripts/test-lampd.sh "an attachment copied over a file already there" "a second copy under the same name is refused" <<'PY'
p = "Sources/LampBoardNodeLink/NodeConnection.swift"
s = open(p).read()
open(p, "w").write(s.replace("flags: [.write, .create, .forceCreate]", "flags: [.write, .create, .truncate]", 1))
PY

# `@name` arrives once (W3): a box script that writes the message twice is a
# conversation that reads it twice.
protect Sources/LampBoardCore/Peer/RemotePeerScripts.swift
suites --gate
attack_platform Scripts/test-lampd.sh "a message written into the box twice" "the message arrived once" <<'PY'
p = "Sources/LampBoardCore/Peer/RemotePeerScripts.swift"
s = open(p).read()
i = s.index('                box.sendall((json.dumps({"type": "user"')
j = s.index("\n", s.index('.encode("utf-8"))', i)) + 1
line = s[i:j]
open(p, "w").write(s[:j] + line + s[j:])
PY

# End from a phone closes a tmux session only when one of its panes holds the
# conversation's process: a name alone is not enough.
protect Sources/LampBoardCore/Live/RemoteEnd.swift
suites --gate
attack_platform Scripts/test-lampd.sh "End that closes whatever tmux session it is named" "a tmux session that does not hold the conversation is not closed" <<'PY'
p = "Sources/LampBoardCore/Live/RemoteEnd.swift"
s = open(p).read()
open(p, "w").write(s.replace("if not set(int(p) for p in panes if p.isdigit()) & set(ancestors(pid)):", "if False:", 1))
PY

# End closes a tmux session only when the conversation is all it holds: other
# panes are somebody's other work.
protect Sources/LampBoardCore/Live/RemoteEnd.swift
suites --gate
attack_platform Scripts/test-lampd.sh "End that closes a tmux session other panes still use" "the tmux session and its other pane are still there" <<'PY'
p = "Sources/LampBoardCore/Live/RemoteEnd.swift"
s = open(p).read()
open(p, "w").write(s.replace("            if len(panes) == 1:\n", "            if True:\n", 1))
PY

# The tmux options a phone's sessions want come from the repository (Q10, E14):
# the file that the installer copies losing focus-events must be seen on the node.
protect deploy/tmux/lampboard.conf
suites --gate
attack_platform Scripts/test-lampd.sh "focus-events dropped from the repository's tmux options" "focus-events, extended-keys and allow-passthrough on" <<'PY'
p = "deploy/tmux/lampboard.conf"
s = open(p).read()
open(p, "w").write(s.replace("set -s focus-events on\n", "", 1))
PY

# The executor's cap (§10, Q7): a run that cost past one task's share of the
# five-hour window must suspend its task with one item, never let it go on.
protect Sources/LampBoardCore/Registro/ExecutorCaps.swift
suites "lampd: the full executor"
attack_platform Scripts/test-lampd.sh "a task's cap that never suspends it" "a run past its cap suspends the task" <<'PY'
p = "Sources/LampBoardCore/Registro/ExecutorCaps.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard usd > cap.usd else { return nil }", "guard false else { return nil }", 1))
PY

# A deferred task resumed by the round carries the answers it waited on: the
# courier must not carry them a second time into the same session.
protect Sources/LampDKit/WakeDesk+Read.swift
suites "lampd: the full executor"
attack_platform Scripts/test-lampd.sh "a resume that leaves its answers to the courier as well" "the courier has nothing left to send" <<'PY'
p = "Sources/LampDKit/WakeDesk+Read.swift"
s = open(p).read()
# `&& false`, not `false`: with nothing reading `reach` the strict build stops, and the gate went
# red on the build and never on the case.
open(p, "w").write(s.replace("case .personAnswered where hears(scope, entry, reach):", "case .personAnswered where hears(scope, entry, reach) && false:", 1))
PY

# What was read by a run that failed is given back (D241): delivered at the end whatever
# the end is how an answer met a 529 and was gone.
protect Sources/LampDKit/TaskExecutor+End.swift
suites "lampd: wakes, from the cause to a run that read them"
attack_platform Scripts/test-lampd.sh "a failed run that delivers what it read" "not delivered, kept, and in the next run" <<'PY'
p = "Sources/LampDKit/TaskExecutor+End.swift"
s = open(p).read()
open(p, "w").write(s.replace('out.delivered = well ? before.claimed : []', 'out.delivered = before.claimed', 1))
PY

# What comes while a director works waits for the run behind it (D240).
protect Sources/LampBoardCore/Work/WakeAdmission.swift
suites "lampd: wakes, from the cause to a run that read them"
attack_platform Scripts/test-lampd.sh "a wake folded into the turn that is going" "read by the run behind it" <<'PY'
p = "Sources/LampBoardCore/Work/WakeAdmission.swift"
s = open(p).read()
open(p, "w").write(s.replace('return .behind(live.id) }\n        return .coalesce', 'return .coalesce(live.id) }\n        return .coalesce', 1))
PY

# Nothing is tried again by itself (D242): the word in the store is not enough.
protect Sources/LampBoardCore/Work/RetryPlan.swift
suites "lampd: retries, and the switch" "lampd: the brakes on what starts by itself"
attack_platform Scripts/test-lampd.sh "retries turned on by their word alone" "off as it comes" <<'PY'
p = "Sources/LampBoardCore/Work/RetryPlan.swift"
s = open(p).read()
open(p, "w").write(s.replace('word == on && Set(Brake.allCases).isSubset(of: built)', 'word == on', 1))
PY

# Each brake of the retries, taken away (E-T1): the hour of a piece of work (D319).
protect Sources/LampBoardCore/Work/RetryAllowance.swift
suites "lampd: the brakes on what starts by itself"
attack_platform Scripts/test-lampd.sh "no cap over automatic starts" "› E-T9: a role that always fails starts by itself six times in an hour" <<'PY'
p = "Sources/LampBoardCore/Work/RetryAllowance.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard hour.count >= cap else", "guard hour.count >= 600 else", 1))
PY

# The machine's own (D320).
protect Sources/LampDKit/RetryDesk.swift
suites "lampd: the brakes on what starts by itself"
attack_platform Scripts/test-lampd.sh "a brake that holds nothing" "what cannot start is started twelve times" <<'PY'
p = "Sources/LampDKit/RetryDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('case .held: return RetryBrake.line(now) ?? "automatic work is paused"', "case .held: return nil", 1))
PY

# How many at once (D321).
protect Sources/LampDKit/TaskExecutor+Retry.swift
suites "lampd: the brakes on what starts by itself"
attack_platform Scripts/test-lampd.sh "a start that asks nobody how many go" "two at once by the person's word" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Retry.swift"
s = open(p).read()
open(p, "w").write(s.replace("if let why = Concurrency.full(try RetryDesk.counts(tx, run, record)) { return why }", "", 1))
PY

# A limit met by one role holds the others (D315).
protect Sources/LampDKit/LimitDesk.swift
suites "lampd: an account at its limit"
attack_platform Scripts/test-lampd.sh "each role finds the spent window by itself" "met by one role" <<'PY'
p = "Sources/LampDKit/LimitDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("return held.until", "return nil", 1))
PY

# One run seen is one answer (D322).
protect Sources/LampDKit/RetryDesk+Ask.swift
suites "lampd: the brakes on what starts by itself"
attack_platform Scripts/test-lampd.sh "two phones, two runs" "the same key is the same answer" <<'PY'
p = "Sources/LampDKit/RetryDesk+Ask.swift"
s = open(p).read()
open(p, "w").write(s.replace("facts.answered = try receipts", "_ = try receipts", 1))
PY

# A run is ended by proof, never by silence (D243).
protect Sources/LampDKit/TaskExecutor+Reap.swift
suites "lampd: a run, by moves"
attack_platform Scripts/test-lampd.sh "no answer from systemd taken as a death" "ended only with proof" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Reap.swift"
s = open(p).read()
open(p, "w").write(s.replace('[.dead, nil].contains(spawned(run)) else { return .none }', '[.dead, nil].contains(spawned(run)) else { return .dead("?") }', 1))
PY

# A Stop is done when nothing is alive, not when it was asked.
protect Sources/LampDKit/TaskExecutor+Stop.swift
suites "lampd: Stop"
attack_platform Scripts/test-lampd.sh "a Stop said done on a guess" "a Stop that fails keeps" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Stop.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard case .dead = proof(row) else { return false }', '', 1))
PY

# STOP between systemd-run and the spawn: no agent.
protect Sources/LampDKit/TaskExecutor+Claim.swift
suites "lampd: a run, by moves"
attack_platform Scripts/test-lampd.sh "STOP not read again before the spawn" "STOP between systemd-run and the spawn" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Claim.swift"
s = open(p).read()
open(p, "w").write(s.replace('if isStopped(record) { return .stopped }', '', 1))
PY

# A dead session is not taken up again (E-S5).
protect Sources/LampDKit/TaskExecutor+Session.swift
suites "lampd: the next run's session, and the engine's clock"
# Written so that every name it leaves still reads: the strict build stops on one never used,
# and the gate went red on the build and never on the case.
attack_platform Scripts/test-lampd.sh "a dead session kept" "› a dead session is not taken up again" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Session.swift"
s = open(p).read()
open(p, "w").write(s.replace('.init(clear: gone,', '.init(clear: gone && false,', 1))
PY

# One answer is never written twice into a conversation that may have it (D246).
protect Sources/LampDKit/DeliveryDesk.swift
suites "lampd: the trip of an answer"
# Written so that every name it leaves still reads: the strict build stops on one never used,
# and the gate went red on the build and never on the case.
attack_platform Scripts/test-lampd.sh "a claim given back while its conversation lives" "› killed at any point between the claim and the result" <<'PY'
p = "Sources/LampDKit/DeliveryDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard row.mode == nil, !box.busy, now', 'guard !box.busy || true, now', 1))
PY

# A line of before never takes a run out of its end (D247).
protect Sources/LampDKit/Store/Store+Tasks.swift
suites "lampd: the engine's store, and the files of before"
attack_platform Scripts/test-lampd.sh "an older lampd's line read over an end" "stays ended" <<'PY'
p = "Sources/LampDKit/Store/Store+Tasks.swift"
s = open(p).read()
open(p, "w").write(s.replace('known.state.isEnded, known.state != next {', 'known.state.isEnded, known.state != next, false {', 1))
PY

# The engine's store (D210). A state moved without looking at what it is now
# lets a Stop and a natural end both win: two ends of one run.
protect Sources/LampDKit/Store/StoreTransaction+Move.swift
suites "lampd: the engine's store, killed, torn, full and shared"
attack_platform Scripts/test-lampd.sh "a compare-and-set that does not compare" "› two processes move the same runs from the same state: exactly one wins each" <<'PY'
p = "Sources/LampDKit/Store/StoreTransaction+Move.swift"
s = open(p).read()
s = s.replace("guard var row = found, row.state == seen, version == nil || row.version == version else {", "guard var row = found else {", 1)
open(p, "w").write(s.replace(".text(seen.rawValue), .int(Int64(before))]", ".text((found?.state ?? seen).rawValue), .int(Int64(before))]", 1))
PY

# A line already in its file when the process was killed is not written again:
# an answer told twice is an agent told twice.
protect Sources/LampDKit/Store/Store+Outbox.swift
suites "lampd: the engine's store, killed, torn, full and shared"
attack_platform Scripts/test-lampd.sh "the outbox writing a line twice" "no line twice" <<'PY'
p = "Sources/LampDKit/Store/Store+Outbox.swift"
s = open(p).read()
open(p, "w").write(s.replace("there[line] = n - 1; continue }", "there[line] = n - 1 }", 1))
PY

# A store a newer lampd wrote is not opened by an older one (D211).
protect Sources/LampDKit/Store/Store.swift
suites "lampd: an action not taken, and words of others" "lampd: the engine's store"
attack_platform Scripts/test-lampd.sh "a newer store opened" "written by a newer lampd" <<'PY'
p = "Sources/LampDKit/Store/Store.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard unknown.isEmpty else {", "guard unknown.isEmpty || !unknown.isEmpty else {", 1))
PY

# docs/11 is what five writers read: a transition it does not say is a lie to them.
protect docs/11-engine-contract.md
suites "lampd: the engine's contract and its document"
attack_platform Scripts/test-lampd.sh "a transition the document invents" "every state in the document" <<'PY'
p = "docs/11-engine-contract.md"
s = open(p).read()
open(p, "w").write(s.replace("| `succeeded` | nothing |", "| `succeeded` | `stop` → `cancelled` |", 1))
PY

# D216: a run is stopped whole.
protect Sources/LampDKit/RunProcessTable.swift
suites "lampd: a run's process"
attack_platform Scripts/test-lampd.sh "a stop that signals the process and not what it started" "past the deadline the whole group" <<'PY'
p = "Sources/LampDKit/RunProcessTable.swift"
s = open(p).read()
import re
open(p, "w").write(re.sub(r"(    func signal\(_ number: Int32\) \{\n).*?(\n    \}\n)", r"\g<1>        kill(group, number)\g<2>", s, count=1, flags=re.S))
PY

# D216: what led a session of its own is found by the run's mark.
protect Sources/LampDKit/RunProcessTable.swift
suites "lampd: a run's process"
attack_platform Scripts/test-lampd.sh "a tool's own session left behind" "a child that left the group" <<'PY'
p = "Sources/LampDKit/RunProcessTable.swift"
s = open(p).read()
open(p, "w").write(s.replace('$0.split(separator: "\\0").contains { $0 == "\\(RunEnvironment.mark)=\\(mark)" }', '$0.isEmpty', 1))
PY

# D216: SIGTERM, the grace, SIGKILL.
protect Sources/LampDKit/RunSupervision.swift
suites "lampd: a run's process"
attack_platform Scripts/test-lampd.sh "a run that never answers SIGTERM" "one that ignores SIGTERM is killed" <<'PY'
p = "Sources/LampDKit/RunSupervision.swift"
s = open(p).read()
open(p, "w").write(s.replace('killed = true\n        table.signal(SIGKILL)', 'killed = true', 1))
PY

# D216: a run gets nothing of the session lampd was started in.
protect Sources/LampDKit/RunEnvironment.swift
suites "lampd: a run's process"
attack_platform Scripts/test-lampd.sh "a session's token handed to a run" "E-E4" <<'PY'
p = "Sources/LampDKit/RunEnvironment.swift"
s = open(p).read()
open(p, "w").write(s.replace('for (key, value) in over { out[key] = value }\n        for key in nesting + serviceManager { out[key] = nil }', 'for (key, value) in over { out[key] = value }', 1))
PY

# D217: a dead session is replaced only when nothing was done.
protect Sources/LampDKit/ClaudeRunner.swift
suites "lampd: a run that failed"
attack_platform Scripts/test-lampd.sh "a run that had worked started again" "a run that had done something is not started again" <<'PY'
p = "Sources/LampDKit/ClaudeRunner.swift"
s = open(p).read()
open(p, "w").write(s.replace('code.healsWithFreshSession, !first.worked,', 'code.healsWithFreshSession, first.worked || !first.worked,', 1))
PY

# D215: a failure with no class surfaces.
protect Sources/LampDKit/TaskExecutor+Failure.swift
suites "lampd: a run that failed"
attack_platform Scripts/test-lampd.sh "a failure nobody can name, shown to nobody" "no failed task is silent" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Failure.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard failed, let failure = result.failure else { return [] }', 'guard failed, let failure = result.failure, failure.code == .refusal else { return [] }', 1))
PY

# D216: a run killed outright still counts.
protect Sources/LampDKit/TaskExecutor+Reap.swift
suites "lampd: a run, the whole circuit"
attack_platform Scripts/test-lampd.sh "what a killed run had spent, lost" "everything killed outright at half" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Reap.swift"
s = open(p).read()
open(p, "w").write(s.replace('row.tokens = seen.tokens\n', '\n', 1))
PY

# D219: secrets out first, then cut.
protect Sources/LampBoardCore/Registro/ClaudeTaskRun.swift
suites "lampd: a run that failed"
attack_platform Scripts/test-lampd.sh "a run's failure said with the value it was given" "a run that says what it read in a .env" <<'PY'
p = "Sources/LampBoardCore/Registro/ClaudeTaskRun.swift"
s = open(p).read()
open(p, "w").write(s.replace("String(SecretRedaction.text(said, known: known).prefix(300))", "String(SecretRedaction.text(said, known: []).prefix(300))", 1))
PY

# D251: a disk that fills in the middle of a record leaves none of it.
protect Sources/LampDKit/RunLog/RunLogWriter.swift
suites "lampd: a run's log on a bad disk"
attack_platform Scripts/test-lampd.sh "half a record left by a full disk" "A disk that fills in the middle of a record" <<'PY'
p = "Sources/LampDKit/RunLog/RunLogWriter.swift"
s = open(p).read()
open(p, "w").write(s.replace('if sent > kept, ftruncate(fd, off_t(offset)) != 0 {', 'if sent > kept, ftruncate(fd, off_t(offset + sent - kept)) != 0 {', 1))
PY

# D251: what is lost is counted where it is missing.
protect Sources/LampDKit/RunLog/RunLogWriter.swift
suites "lampd: a run's log on a bad disk"
attack_platform Scripts/test-lampd.sh "lines lost and not said" "Past the patience the run goes on" <<'PY'
p = "Sources/LampDKit/RunLog/RunLogWriter.swift"
s = open(p).read()
open(p, "w").write(s.replace('if lost > 0, impatient, mayTry() { writeLost() }', '', 1))
PY

# D250: a second attempt never opens the first one's file.
protect Sources/LampDKit/RunLog/RunLogWriter.swift
suites "lampd: a run's log"
attack_platform Scripts/test-lampd.sh "a second attempt in the first one's log" "every attempt is kept" <<'PY'
p = "Sources/LampDKit/RunLog/RunLogWriter.swift"
s = open(p).read()
open(p, "w").write(s.replace('O_WRONLY | O_CREAT | O_EXCL | O_APPEND', 'O_WRONLY | O_CREAT | O_APPEND', 1))
PY

# D250: a log that is held is never removed.
protect Sources/LampDKit/RunLog/RunLogFiles.swift
suites "lampd: a run's log"
attack_platform Scripts/test-lampd.sh "a log swept while it is written" "Thirty days after its last word" <<'PY'
p = "Sources/LampDKit/RunLog/RunLogFiles.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard !Self.isHeld(fd) else { return false }', '', 1))
PY

# D252: a run does not speak for the person about itself.
protect Sources/LampDKit/RunLog/RunCommand.swift
suites "lampd: a run followed"
attack_platform Scripts/test-lampd.sh "a run that says it is not a problem" "a process stopped is quiet from its last word" <<'PY'
p = "Sources/LampDKit/RunLog/RunCommand.swift"
s = open(p).read()
open(p, "w").write(s.replace('if environment[RunEnvironment.mark] != nil || environment["CLAUDECODE"] != nil {', 'if environment["CLAUDECODE"] != nil {', 1))
PY

# D253: a kill by number alone is a kill of whoever has it now.
protect Sources/LampDKit/RunLog/RunFold.swift
suites "lampd: whose a process is, and a run folded"
attack_platform Scripts/test-lampd.sh "a process signalled without proof" "not proved to be the run" <<'PY'
p = "Sources/LampDKit/RunLog/RunFold.swift"
s = open(p).read()
open(p, "w").write(s.replace('case .dead, .unsure: return .notProved', 'case .dead, .unsure: break', 1))
PY

chapter "lampd's contract timer"

# The four defects of the contract check read for the node in W0 (E5), each
# put back: the timer's run on a node must say so.
protect Scripts/check-contract.sh
attack_platform Scripts/test-contract-node.sh "a note in backticks that runs claude" "claude was run with no arguments" <<'PY'
p = "Scripts/check-contract.sh"
s = open(p).read()
open(p, "w").write(s.replace("check that 'claude' is authenticated", "check that `claude` is authenticated", 1))
PY

protect Scripts/check-contract.sh
attack_platform Scripts/test-contract-node.sh "a script called by a path relative to the checkout" "a script called by a path relative to the checkout" <<'PY'
p = "Scripts/check-contract.sh"
s = open(p).read()
open(p, "w").write(s.replace('python3 "$ROOT/Scripts/measure-compaction.py"', "python3 Scripts/measure-compaction.py", 1))
PY

protect Scripts/check-contract.sh
attack_platform Scripts/test-contract-node.sh "strings used where nobody asked whether it is there" "it crashed instead of saying so" <<'PY'
p = "Scripts/check-contract.sh"
s = open(p).read()
open(p, "w").write(s.replace('elif [ "$HAVE_STRINGS" = 0 ]; then\n    skip "strings (binutils) is not here - the hook event inventory was not examined"\n', "", 1))
PY

protect Scripts/check-contract.sh
attack_platform Scripts/test-contract-node.sh "the editor's lock asked for on a node" "red for ever on a node" <<'PY'
p = "Scripts/check-contract.sh"
s = open(p).read()
open(p, "w").write(s.replace('if os.environ.get("CONTRACT_NODE") != "1":', "if True:", 1))
PY

chapter "lampd's watchdog"

# The heartbeat from a thread of its own: a stopped loop is never restarted,
# and only the age in hello gives it away (S-G v2, row E). The gate must see it.
protect Sources/LampDKit/LampDService.swift
attack_platform Scripts/test-lampd-watchdog.sh "the heartbeat sent from a thread of its own" "the heartbeat does not come from the loop" <<'PY'
p = "Sources/LampDKit/LampDService.swift"
s = open(p).read()
old = "        LampDThread.start { [self] in pollLoop() }\n"
new = old + '        LampDThread.start { while true { SystemdNotify.send("WATCHDOG=1"); sleep(5) } }\n'
open(p, "w").write(s.replace(old, new, 1))
PY

fi

# ═════════════════════════════════════════════════════════════════════════════
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--parity" ]; then

chapter "The Hub's column says what the panel's rows say"

# The rows' cards gone when the column was redrawn to a mock (28 November 2026): no
# tooltip on any row of the Hub, and nothing noticed.
protect Sources/LampBoardApp/Hub/HubHeading.swift
attack_platform Scripts/test-hub-column-e2e.sh "the Hub's headings with no card" "the column says on hover what the panel" <<'PY'
p = "Sources/LampBoardApp/Hub/HubHeading.swift"
s = open(p).read()
open(p, "w").write(s.replace("        .tooltip(later: { ProjectColumn.card(name: name, project, group: group, now: now) })\n", "", 1))
PY

# A project of several conversations that a drag cannot move (2.6.0).
protect Sources/LampBoardApp/Hub/HubColumnList.swift
attack_platform Scripts/test-hub-column-e2e.sh "a project nothing can move" "dragged onto another, takes its place" <<'PY'
p = "Sources/LampBoardApp/Hub/HubColumnList.swift"
s = open(p).read()
open(p, "w").write(s.replace("            actions.placeBefore(row, anchor, movable.last?.row.workspace.key)\n", "", 1))
PY

# The panel's headings opening nothing: its window drops a second click by rule.
protect Sources/LampBoardApp/UI/FloatingPanel.swift
attack_platform Scripts/test-hub-column-e2e.sh "two clicks on the panel's heading read as one" "the panel's headings" <<'PY'
p = "Sources/LampBoardApp/UI/FloatingPanel.swift"
s = open(p).read()
open(p, "w").write(s.replace("if event.clickCount > 1, !(contentView?.hitTest(event.locationInWindow) is PanelHeadingHandle.HandleView) {", "if event.clickCount > 1 {", 1))
PY

# The last session to die without a word, its row kept for twelve hours.
protect Sources/LampBoardApp/Runtime/StateStore.swift
attack_platform Scripts/test-hub-column-e2e.sh "the dead kept for twelve hours" "leave no row, not for twelve hours" <<'PY'
p = "Sources/LampBoardApp/Runtime/StateStore.swift"
s = open(p).read()
open(p, "w").write(s.replace("        if confirmed.isEmpty { forgetTheDead(now: now) }\n", "", 1))
PY

# The amber that waits on the person, still in the Hub (2.5.1), and «Don't blink»
# offered for nothing.
protect Sources/LampBoardApp/Hub/HubMockStyle.swift
attack_platform Scripts/test-hub-column-e2e.sh "no lamp of the Hub blinks" "the marks that hold are drawn" <<'PY'
p = "Sources/LampBoardApp/Hub/HubMockStyle.swift"
s = open(p).read()
open(p, "w").write(s.replace("blinks && status.shouldBlink && !still", "false", 1))
PY

# A hidden project that asks, with its zone dark. Since the zone «Hidden» (lane X) the lamp is the
# zone's header and no longer the project's line, so the attack follows it there.
protect Sources/LampBoardApp/Hub/HubHiddenZone.swift
attack_platform Scripts/test-hub-column-e2e.sh "a hidden project that asks with no light" "stays in the closed zone «Hidden» below «No session» while it asks" <<'PY'
p = "Sources/LampBoardApp/Hub/HubHiddenZone.swift"
s = open(p).read()
open(p, "w").write(s.replace("if let lamp = zone.lamp { MockLamp", "if let lamp = zone.lamp, false { MockLamp", 1))
PY

# A click on the session already chosen, under a form drawn over it: nothing happened.
protect Sources/LampBoardApp/Hub/HubModel.swift
attack_platform Scripts/test-hub-column-e2e.sh "a click on the chosen session swallowed" "no click that does nothing" <<'PY'
p = "Sources/LampBoardApp/Hub/HubModel.swift"
s = open(p).read()
open(p, "w").write(s.replace("if selected == id { open(id) } else { selected = id }", "selected = id", 1))
PY

# «End session…» on a conversation's line taking only the row off.
protect Sources/LampBoardApp/UI/PanelController.swift
attack_platform Scripts/test-hub-column-e2e.sh "a line's End session that ends nothing" "End session… on a conversation" <<'PY'
p = "Sources/LampBoardApp/UI/PanelController.swift"
s = open(p).read()
open(p, "w").write(s.replace("self?.endSession(member.session, name: member.name)", "self?.store.dismiss(sessionId: member.id)", 1))
PY

# LampMaster's row gone from the column and no other way to its conversation.
protect Sources/LampBoardApp/Hub/HubAsk.swift
attack_platform Scripts/test-hub-column-e2e.sh "LampMaster unreachable from the Hub" "with no cards and no failed round" <<'PY'
p = "Sources/LampBoardApp/Hub/HubAsk.swift"
s = open(p).read()
open(p, "w").write(s.replace("            model?.startLampMaster()\n", "", 1))
PY

# «A handle that keeps the list of when it was drawn» is no longer attacked: the attack is
# equivalent, so no test can catch it. Every change of order in the panel (a drag, Move, the
# phone's order) writes `panel.rowOrder`, and the defaults' notification rebuilds the panel's
# whole hosting view, `RowDragDesk` and every handle included; in the Hub a line is drawn
# again whenever what its grip reads changes (`siblings` holds its project's members and lines).
# A handle drawn before the change is gone before it can be pulled (lane Z, 5 December 2026).
# The desk stays as a guard should either of those two stop holding; what keeps the order
# right is attacked where it lives: «dragged, one order with the Hub's» still runs.

# A line told apart by less than what its menu says.
protect Sources/LampBoardApp/Hub/HubColumnRows.swift
attack_platform Scripts/test-hub-column-e2e.sh "a line's menu kept from when it was drawn" "its menu still says what holds now" <<'PY'
p = "Sources/LampBoardApp/Hub/HubColumnRows.swift"
s = open(p).read()
open(p, "w").write(s.replace(" + [actions.menuStamp(member.session)]", "", 1))
PY

# A click on a heading of the panel, the Hub never opened: opening, it goes back to what
# it was left on, and the page asked for was lost a turn later (2.6.1).
protect Sources/LampBoardApp/Hub/HubSetup.swift
protect Sources/LampBoardApp/Hub/HubModel.swift
attack_platform Scripts/test-hub-column-e2e.sh "a page lost as the Hub opens on it" "the panel's heading opens the Hub on its page" <<'PY'
p = "Sources/LampBoardApp/Hub/HubSetup.swift"
s = open(p).read()
open(p, "w").write(s.replace("            model?.openProject(ref)\n            hub?.show()\n", "            hub?.show()\n            model?.openProject(ref)\n", 1))
p = "Sources/LampBoardApp/Hub/HubModel.swift"
s = open(p).read()
open(p, "w").write(s.replace("if self?.selected == id { self?.open(id) }", "self?.open(id)", 1))
PY

# SwiftUI writes a menu again only when what it is made from changed.
protect Sources/LampBoardApp/App/ConversationMenu.swift
attack_platform Scripts/test-hub-column-e2e.sh "a menu SwiftUI keeps from when it was first made" "its menu still says what holds now" <<'PY'
p = "Sources/LampBoardApp/App/ConversationMenu.swift"
s = open(p).read()
open(p, "w").write(s.replace("MenuEntriesView(entries: entries)", "MenuEntriesView(entries: context.entries)", 1)
                    .replace("entries = context?.entries ?? []", "entries = []", 1))
PY

chapter "The Inbox sends what was pressed, once, in its time"

# The words written down only when they leave: a crash in the six seconds loses them.
protect Sources/LampBoardApp/Hub/HubInboxSay.swift
attack_platform Scripts/test-inbox-e2e.sh "the drafts not written when they are pressed" "a crash in the six seconds" <<'PY'
p = "Sources/LampBoardApp/Hub/HubInboxSay.swift"
s = open(p).read()
open(p, "w").write(s.replace('        drafts = next\n        store.save(next)\n', '        drafts = next\n', 1))
PY

# The composer taking the keys as the page opens, as the Hub's field once did.
protect Sources/LampBoardApp/Hub/HubInboxEditor.swift
attack_platform Scripts/test-inbox-e2e.sh "the composer takes the keys by itself" "no field takes the keys as the Hub opens" <<'PY'
p = "Sources/LampBoardApp/Hub/HubInboxEditor.swift"
s = open(p).read()
open(p, "w").write(s.replace('        context.coordinator.focus = focus\n        let scroll', '        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { view.window?.makeFirstResponder(view) }\n        let scroll', 1))
PY

# What its machine refused thrown away instead of given back.
protect Sources/LampBoardApp/Hub/HubInboxSay.swift
attack_platform Scripts/test-inbox-e2e.sh "refused words not given back" "the held answer stops and says so" <<'PY'
p = "Sources/LampBoardApp/Hub/HubInboxSay.swift"
s = open(p).read()
open(p, "w").write(s.replace('            return takeBack(id, refused.said("Not sent"))', '            return forget(id)', 1))
PY

# Every Return in the conversation opened from an item told as the person's word.
protect Sources/LampBoardApp/Hub/HubInboxStrip.swift
attack_platform Scripts/test-inbox-e2e.sh "any line told as theirs" "put there by something else are not told" <<'PY'
p = "Sources/LampBoardApp/Hub/HubInboxStrip.swift"
s = open(p).read()
open(p, "w").write(s.replace('            guard theirs, shared.process', '            guard key == .enter, shared.process', 1))
PY

# Into an attach that ended nothing reached the agent: it is not the person's word (D199, D201).
protect Sources/LampBoardApp/Hub/HubInboxStrip.swift
attack_platform Scripts/test-inbox-e2e.sh "a line into an ended attach told as theirs" "an attach that ended is not told" <<'PY'
p = "Sources/LampBoardApp/Hub/HubInboxStrip.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard theirs, shared.process?.running == true, shared.getTerminal().bracketedPasteMode, let from", "guard theirs, let from", 1))
PY

# A text view greys Paste out for a picture: the field must take it (D201).
protect Sources/LampBoardApp/Hub/HubInboxEditor.swift
attack_platform Scripts/test-inbox-e2e.sh "a picture that ⌘V does not paste in the field" "pasted in the field" <<'PY'
p = "Sources/LampBoardApp/Hub/HubInboxEditor.swift"
s = open(p).read()
open(p, "w").write(s.replace("isEditable, HubInboxPictures.has(.general) { return true }", "isEditable, HubInboxPictures.has(.general) { return super.validateUserInterfaceItem(item) }", 1))
PY

# VoiceOver reads the list, then the item (D201).
protect Sources/LampBoardApp/Hub/HubInboxList.swift
attack_platform Scripts/test-inbox-e2e.sh "the list and the item read line by line across them" "VoiceOver meets a page" <<'PY'
p = "Sources/LampBoardApp/Hub/HubInboxList.swift"
s = open(p).read()
open(p, "w").write(s.replace('.accessibilityElement(children: .contain).accessibilityLabel("List").accessibilityIdentifier("hub.inbox.side")', '', 1)
    .replace('.accessibilityElement(children: .contain).accessibilityLabel("Item").accessibilityIdentifier("hub.inbox.chosen")', '', 1))
PY

chapter "The Mac's parity holds through the sweeps"

# The recorded flows played into the real app (ParityE2ESuite) must survive the
# app's realignment, which keeps a terminal row only while its process lives.
# Without a process per session, the flows race the sweep: red on 18 October in
# every gate, green by hand.
protect Sources/LampBoardE2E/ParityE2ESuite.swift
attack_platform Scripts/test-parity-e2e.sh "the recorded sessions played with no process" "after two sweeps" <<'PY'
p = "Sources/LampBoardE2E/ParityE2ESuite.swift"
s = open(p).read()
old = "app.writeLiveSession(sessionId: id(original), cwd: workspace, entrypoint: \"cli\", pid: process.processIdentifier)"
open(p, "w").write(s.replace(old, "if original == \"neighbour\" { " + old + " }", 1))
PY

fi

# ═════════════════════════════════════════════════════════════════════════════
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--lampd" ] || [ "$WHAT" = "--tee" ]; then

chapter "lampd holding the hooks' port in tee (W5)"

# Every route has an owner (§6.2): a row of the table gone leaves a route the
# Mac serves refused on the node, and the check read from SignalServer says so.
protect Sources/LampDKit/HookRoutes.swift
suites --gate
attack_platform Scripts/test-lampd.sh "a route of the Mac without a row in lampd's table" "has no row in lampd's table" <<'PY'
p = "Sources/LampDKit/HookRoutes.swift"
s = open(p).read()
i = s.index("        Route(path: AppConfig.modRadarPath")
j = s.index("\n", i)
open(p, "w").write(s[:i] + s[j + 1:])
PY

# Token adopted (§6.2): a token of lampd's own puts out the colours of every
# session already running, whose hooks carry the old one.
protect Sources/LampDKit/HookTee.swift
suites "lampd: the hooks' port in tee"
attack_platform Scripts/test-lampd.sh "lampd minting a token instead of adopting the hooks'" "Token adopted" <<'PY'
p = "Sources/LampDKit/HookTee.swift"
s = open(p).read()
old = "guard let text = try? String(contentsOfFile: tokenFile, encoding: .utf8) else { return nil }"
open(p, "w").write(s.replace(old, 'let text = String(repeating: "f", count: 64)', 1))
PY

# The node does not command the Mac (R2): /new passed on would let a process
# of the node open a window on the Mac.
protect Sources/LampDKit/HookRoutes.swift
suites "lampd: the hooks' port in tee"
attack_platform Scripts/test-lampd.sh "/new passed on to the Mac" "are refused (R2)" <<'PY'
p = "Sources/LampDKit/HookRoutes.swift"
s = open(p).read()
old = "Route(path: AppConfig.newConversationPath, owner: .refuse"
open(p, "w").write(s.replace(old, "Route(path: AppConfig.newConversationPath, owner: .forward", 1))
PY

# The hooks' port on loopback (§6.2): bound on every interface, refused.
protect Sources/LampDKit/LoopbackTCP.swift
suites --gate
attack_platform Scripts/test-lampd.sh "the hooks' port bound on every interface" "bound on 127.0.0.1 only" <<'PY'
p = "Sources/LampDKit/LoopbackTCP.swift"
s = open(p).read()
old = "        var address = loopback(port)\n        let bound"
new = "        var address = loopback(port)\n        address.sin_addr.s_addr = 0\n        let bound"
open(p, "w").write(s.replace(old, new, 1))
PY

# E3: an event passed on without its name is one the Mac 2.4 cannot tell from
# the same event arriving twice during a switch.
protect Sources/LampDKit/HookTee.swift
suites "lampd: the hooks' port in tee"
attack_platform Scripts/test-lampd.sh "an event passed on without X-LampBoard-Event" "named, so the Mac 2.4 drops a double" <<'PY'
p = "Sources/LampDKit/HookTee.swift"
s = open(p).read()
old = 'head += "\\(MacNodeLink.eventHeader): \\(id)\\r\\nContent-Length:'
open(p, "w").write(s.replace(old, 'head += "X-Unnamed: \\(id)\\r\\nContent-Length:', 1))
PY

# D208: in Auto the classifier decides. An ask put to the Mac all the same turns
# the row amber at every command, on every device, for as long as the round trip.
protect Sources/LampDKit/HookTee.swift
suites "lampd: the hooks' port in tee"
attack_platform Scripts/test-lampd.sh "an ask of a session in Auto put to the Mac" "In Auto an ask is the classifier's" <<'PY'
p = "Sources/LampDKit/HookTee.swift"
s = open(p).read()
old = "if route.path == AppConfig.checkPath, let decoded, !hooks.asksPerson(decoded.sessionId) {"
open(p, "w").write(s.replace(old, "if false, let decoded, !hooks.asksPerson(decoded.sessionId) {", 1))
PY

# M9: a question the Mac holds that does not make the row amber is a phone
# that hears nothing for 55 seconds.
protect Sources/LampDKit/NodeHooks.swift
suites "lampd: the hooks' port in tee"
attack_platform Scripts/test-lampd.sh "a question the Mac holds left out of the row" "amber here with its text while held" <<'PY'
p = "Sources/LampDKit/NodeHooks.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard let entry = held[row.id] else { return row }", 'guard let entry = held["-"] else { return row }', 1))
PY

# No double notification (§6.2), lampd's side: the person at the Mac not
# counted, the phone rings with the Mac's banner.
protect Sources/LampDKit/NodePushes.swift
suites "lampd: what the Mac says, and the files' last word"
attack_platform Scripts/test-lampd.sh "the Mac at the desk not counted by the planner" "The Mac at the desk: an amber of this machine does not ring" <<'PY'
p = "Sources/LampDKit/NodePushes.swift"
s = open(p).read()
old = "if macHere { pushDevices.append(PushDevice(id: Self.macAtTheDesk, usedAt: now)) }"
open(p, "w").write(s.replace(old, old.replace("if macHere {", "if macHere && now < .distantPast {"), 1))
PY

# Q8: a here never repeated kept good for ever is a Mac that vanished keeping
# the phone quiet.
protect Sources/LampDKit/MacState.swift
suites "lampd: what the Mac says, and the files' last word"
attack_platform Scripts/test-lampd.sh "a Mac's here that never goes stale" "A here with no link for a minute" <<'PY'
p = "Sources/LampDKit/MacState.swift"
s = open(p).read()
old = "guard presence == .here, let presenceAt, now.timeIntervalSince(presenceAt) <= MacNodeLink.presenceStaleAfter else {"
open(p, "w").write(s.replace(old, "guard presence == .here, presenceAt != nil else {", 1))
PY

# D177 on the node (the plan's defect to close in W5): without the files' last
# word, a yellow the hooks cannot end stays yellow.
protect Sources/LampDKit/NodeHooks.swift
suites "lampd: what the Mac says, and the files' last word"
attack_platform Scripts/test-lampd.sh "the files' idle no longer resting a yellow nothing ends" "A yellow the hooks cannot end rests" <<'PY'
p = "Sources/LampDKit/NodeHooks.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard reconcilesWithFiles else { return }", "guard !reconcilesWithFiles else { return }", 1))
PY

# The fake node isolated (§6.2): a check's port override taken in a real home
# could point the service at the machine's own hooks' port.
protect Sources/LampDKit/HookRoutes.swift
suites "lampd: what the Mac says, and the files' last word"
attack_platform Scripts/test-lampd.sh "LAMPD_HOOK_PORT taken in a real home" "LAMPD_HOOK_PORT is taken in a check's home only" <<'PY'
p = "Sources/LampDKit/HookRoutes.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard checkHome || fixture else {", "guard checkHome || fixture || port > 0 else {", 1))
PY

# Recovery (D323-D327): nothing of it starts anything while retries are off.
protect Sources/LampDKit/RecoveryDesk+Sweep.swift
suites "lampd: work nobody has, taken up"
# Its first case holds a role's items, which lampd does not run by itself anyway: the director's
# own items are where the switch alone holds.
attack_platform Scripts/test-lampd.sh "recovery asking for a wake with the retries off" "recovery asked a wake of the director with retries off" <<'PY'
p = "Sources/LampDKit/RecoveryDesk+Sweep.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard on else { return .off }", "", 1))
PY

# Two lampd that see the same item are one claim, because the second reads the facts again.
protect Sources/LampDKit/RecoveryDesk+Sweep.swift
suites "lampd: work nobody has, taken up"
attack_platform Scripts/test-lampd.sh "a claim on facts read before the lock" "the facts are read again under the lock" <<'PY'
p = "Sources/LampDKit/RecoveryDesk+Sweep.swift"
s = open(p).read()
open(p, "w").write(s.replace("let fresh = RegistroStore(paths: paths).state()", "let fresh = state", 1))
PY

# Not sure is alive (D326).
protect Sources/LampDKit/RecoveryDesk+Sweep.swift
suites "lampd: work nobody has, taken up"
attack_platform Scripts/test-lampd.sh "work taken from a process nobody proved gone" "nor a process that is not proven gone" <<'PY'
p = "Sources/LampDKit/RecoveryDesk+Sweep.swift"
s = open(p).read()
open(p, "w").write(s.replace("return identity.verdict() == .dead", "return identity.verdict() != .alive", 1))
PY

# A continuation that fails too is the person's, not a third run (E-W12).
protect Sources/LampDKit/RecoveryDesk+Ends.swift
suites "lampd: what a run's end asks for"
attack_platform Scripts/test-lampd.sh "a continuation continued for ever" "one continuation, told what was cut" <<'PY'
p = "Sources/LampDKit/RecoveryDesk+Ends.swift"
s = open(p).read()
open(p, "w").write(s.replace("f.alreadyFailed = reasons.contains { PointlessContinuation.isContinuation($0) }", "f.alreadyFailed = false", 1))
PY

# A team's files, work given, and a yes (D270-D274).
protect Sources/LampDKit/Roles/TeamDesk.swift
suites "lampd: nothing of a team is lost"
attack_platform Scripts/test-lampd.sh "a file that leaves a team deleted, not kept" "a restore takes away a file that is no text and a later one brings it back" <<'PY'
p = "Sources/LampDKit/Roles/TeamDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("            if let was = before[path] { try kept.take(path, was, seq: seq) }", "            if before[path] != nil { try FileManager.default.removeItem(atPath: folder + \"/\" + path) }", 1))
PY

protect Sources/LampDKit/Roles/TeamSaves.swift
suites "lampd: nothing of a team is lost"
attack_platform Scripts/test-lampd.sh "a restore that gives a role back its old permissions" "deny, then skip, then deny again" <<'PY'
p = "Sources/LampDKit/Roles/TeamSaves.swift"
s = open(p).read()
open(p, "w").write(s.replace("if let was = edit.write[TeamFormat.sidecar] ?? (present", "if false, let was = edit.write[TeamFormat.sidecar] ?? (present", 1))
PY

protect Sources/LampDKit/RoleHireDesk.swift
suites "lampd: nothing of a team is lost"
attack_platform Scripts/test-lampd.sh "a yes that registers every role written by hand" "a role written by hand is not registered by the yes to another" <<'PY'
p = "Sources/LampDKit/RoleHireDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("change: nil, only: .init(joining: [hire.role]), now: now())", "change: nil, now: now())", 1))
PY

protect Sources/LampDKit/Roles/RoleAssignDesk.swift
suites "lampd: work given to a role"
attack_platform Scripts/test-lampd.sh "a gift to role#anything taken as a conversation" "a gift is read once, into a role or a conversation that is there" <<'PY'
p = "Sources/LampDKit/Roles/RoleAssignDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace('guard parts.count == 2, !parts[0].contains("/") else', 'guard parts.count == 2 else', 1))
PY

protect Sources/LampDKit/Roles/RoleAssignDesk.swift
suites "lampd: work given to a role"
attack_platform Scripts/test-lampd.sh "an agent nobody knows given a role's rights" "an agent nobody knows the role of" <<'PY'
p = "Sources/LampDKit/Roles/RoleAssignDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard let session, V1Validation.isSessionId(session) else { return .stranger }", "guard let session, V1Validation.isSessionId(session) else { return .agent(role: nil) }", 1))
PY

protect Sources/LampDKit/Roles/TeamDesk.swift
suites "lampd: a team's files"
# Written so that every name it leaves still reads: the strict build stops on one never used,
# and the gate went red on the build and never on the case.
attack_platform Scripts/test-lampd.sh "a team's files written over what another editor wrote" "› two editors of one team" <<'PY'
p = "Sources/LampDKit/Roles/TeamDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("if let expect = edit.expect, try expect != token(before) {", "if let expect = edit.expect, expect.isEmpty, try expect != token(before) {", 1))
PY

protect Sources/LampDKit/RoleGate.swift
suites "lampd: a team's files"
# Written so that every name it leaves still reads: the strict build stops on one never used,
# and the gate went red on the build and never on the case.
attack_platform Scripts/test-lampd.sh "an agent changing the files of a team that is there" "an agent changes no file of a team that is there" <<'PY'
p = "Sources/LampDKit/RoleGate.swift"
s = open(p).read()
open(p, "w").write(s.replace("if files.contains(where: { there[$0.key] != $0.value }) { return no }", "if files.contains(where: { there[$0.key] != $0.value && false }) { return no }", 1))
PY

protect Sources/LampDKit/Roles/TeamEdits.swift
suites "lampd: what a run changed of its team"
attack_platform Scripts/test-lampd.sh "a run's change of its team's files put back over what came since" "changed again since, by whomever" <<'PY'
p = "Sources/LampDKit/Roles/TeamEdits.swift"
s = open(p).read()
open(p, "w").write(s.replace("edit.was = Dictionary(uniqueKeysWithValues: files.map { ($0.path, since.sha[$0.path] ?? $0.afterSha) })", "edit.was = nil", 1))
PY

protect Sources/LampBoardCore/Teams/RoleAssignment.swift
suites "lampd: work given to a role"
attack_platform Scripts/test-lampd.sh "an agent giving work to a role that is paused" "an item is given to a role that stands or is paused" <<'PY'
p = "Sources/LampBoardCore/Teams/RoleAssignment.swift"
s = open(p).read()
open(p, "w").write(s.replace("?.status == .paused {", "?.status == .pendingApproval {", 1))
PY

protect Sources/LampDKit/Roles/RolePurge.swift
suites "lampd: a role set up"
attack_platform Scripts/test-lampd.sh "a role taken off the books with what it spent" "one that spent stays, ended" <<'PY'
p = "Sources/LampDKit/Roles/RolePurge.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard kept.allSatisfy(\\.isEmpty) else {", "guard kept.count == 3 else {", 1))
PY

protect Sources/LampBoardCore/Teams/RoleProposal.swift
suites "lampd: a role set up"
attack_platform Scripts/test-lampd.sh "a yes to a role's own proposal that makes nothing" "makes the role: once, whatever the director does" <<'PY'
p = "Sources/LampBoardCore/Teams/RoleProposal.swift"
s = open(p).read()
open(p, "w").write(s.replace("item.kind == .blocked && item.proposal != nil }", "item.kind == .roleProposal && item.proposal == nil }", 1))
PY

# The ledger and the brakes (D255-D260).
protect Sources/LampDKit/Costs/TranscriptCosts.swift
suites "lampd: the cost ledger"
attack_platform Scripts/test-lampd.sh "a run's own messages counted beside its receipt" "a run's own messages are in its receipt" <<'PY'
p = "Sources/LampDKit/Costs/TranscriptCosts.swift"
s = open(p).read()
open(p, "w").write(s.replace("if try isARuns(message, source: source, tx: tx) {", "if try message.at < .distantPast && isARuns(message, source: source, tx: tx) {", 1))
PY

protect Sources/LampDKit/Budgets/BudgetBook+Stops.swift
suites "lampd: the caps, stopping and going on"
attack_platform Scripts/test-lampd.sh "a run a person stopped going on after a raise" "not a run a person stopped" <<'PY'
p = "Sources/LampDKit/Budgets/BudgetBook+Stops.swift"
s = open(p).read()
open(p, "w").write(s.replace("run.stopRequestedAt != nil && run.stopBy != Self.stopBy", "run.stopRequestedAt == .distantFuture && run.stopBy != Self.stopBy", 1))
PY

protect Sources/LampDKit/Budgets/BudgetedProcess.swift
suites "lampd: the caps, with real processes"
# The stop is one road: frozen at once, its reading told to end, and nothing read after it. Only
# the last was taken out before, and the freeze and the end held the run alone; all three now.
attack_platform Scripts/test-lampd.sh "a run that goes on past its cap" "› a run is stopped at its cap and its task put back" <<'PY'
p = "Sources/LampDKit/Budgets/BudgetedProcess.swift"
s = open(p).read()
s = s.replace("if stopping { return true }", "if stopping { return false }", 1)
s = s.replace("        RunPause.hold()\n        stopping = true", "        stopping = true", 1)
open(p, "w").write(s.replace("        _ = try? store().flush()\n        return true\n    }", "        _ = try? store().flush()\n        return stopping && false\n    }", 1))
PY

# The folders of people (D339-D343).
protect Sources/LampBoardCore/Folders/FolderFreshness.swift
suites "lampd folders: the folder a run is given"
attack_platform Scripts/test-lampd.sh "a run on work somebody else left" "its own work not committed goes on in it" <<'PY'
p = "Sources/LampBoardCore/Folders/FolderFreshness.swift"
s = open(p).read()
open(p, "w").write(s.replace("if seen.head != left.head || seen.changes != left.changes {", "if seen.head == \"never\" {", 1))
PY

protect Sources/LampDKit/WorktreeKeeper.swift
suites "lampd folders: what may be taken away"
attack_platform Scripts/test-lampd.sh "a folder taken away with a file git has not" "each thing in it keeps it" <<'PY'
p = "Sources/LampDKit/WorktreeKeeper.swift"
s = open(p).read()
open(p, "w").write(s.replace("git.changes(ignored: true)", "git.changes()", 1))
PY

protect Sources/LampDKit/WorktreeKeeper.swift
suites "lampd folders: between two looks"
attack_platform Scripts/test-lampd.sh "a folder taken away with a commit only its HEAD remembers" "only its HEAD remembers them" <<'PY'
p = "Sources/LampDKit/WorktreeKeeper.swift"
s = open(p).read()
open(p, "w").write(s.replace("            out += try Self.onlyInReflog(git, gitDirectory: gitDirectory)\n", "", 1))
PY

protect Sources/LampDKit/WorktreeKeeper.swift
suites "lampd folders: between two looks"
attack_platform Scripts/test-lampd.sh "a folder taken away by force" "git, never forced, keeps it" <<'PY'
p = "Sources/LampDKit/WorktreeKeeper.swift"
s = open(p).read()
open(p, "w").write(s.replace('["worktree", "remove", "--", aside]', '["worktree", "remove", "--force", "--force", "--", aside]', 1))
PY

protect Sources/LampDKit/WorktreeGit.swift
suites "lampd folders: the folder a run is given"
attack_platform Scripts/test-lampd.sh "a hook of the repository's run by lampd" "nothing a repository's own settings name is run" <<'PY'
p = "Sources/LampDKit/WorktreeGit.swift"
s = open(p).read()
open(p, "w").write(s.replace('"-c", "core.hooksPath=/dev/null", ', "", 1))
PY

protect Sources/LampBoardCore/Folders/FolderTurn.swift
suites "lampd folders: with real processes"
attack_platform Scripts/test-lampd.sh "two runs in one folder set to one at a time" "«serialize» of one task alone makes it wait" <<'PY'
p = "Sources/LampBoardCore/Folders/FolderTurn.swift"
s = open(p).read()
open(p, "w").write(s.replace("let alone = concurrency == .serialize ? holders.first : holders.first { !$0.shares }", "let alone = holders.first { !$0.shares }", 1))
PY

protect Sources/LampDKit/Budgets/BudgetedProcess.swift
suites "lampd: the caps attacked, with processes"
attack_platform Scripts/test-lampd.sh "a run that reads past its slice" "the bound of N runs under a cap of A" <<'PY'
p = "Sources/LampDKit/Budgets/BudgetedProcess.swift"
s = open(p).read()
open(p, "w").write(s.replace("if n > slice.granted { wait = true }", "if n > slice.granted * 4 { wait = true }", 1))
PY

protect Sources/LampDKit/Budgets/BudgetedProcess.swift
suites "VERIFY4 hire"
attack_platform Scripts/test-lampd.sh "a cap that cannot be looked at let pass" "fails open:" <<'PY'
p = "Sources/LampDKit/Budgets/BudgetedProcess.swift"
s = open(p).read()
# The background write fails closed as well, and alone held H8's run (510 of 1000): both are
# taken out, and the run under a cap reads on past it.
s = s.replace("} catch { return \"the caps cannot be looked at: \\(error)\" }", "} catch { return nil }", 1)
open(p, "w").write(s.replace('said = capped ? "the caps cannot be looked at: \\(error)" : nil', 'said = capped && false ? "the caps cannot be looked at: \\(error)" : nil', 1))
PY

protect Sources/LampDKit/Budgets/BudgetBook+Slices.swift
suites "lampd: the caps attacked, with processes"
attack_platform Scripts/test-lampd.sh "a slice of all that is left" "each was given room" <<'PY'
p = "Sources/LampDKit/Budgets/BudgetBook+Slices.swift"
s = open(p).read()
open(p, "w").write(s.replace("(free - using) / (try going(policy) + 1)", "(free - using)", 1))
PY

protect Sources/LampDKit/Costs/HelloCosts.swift
suites "lampd: what a hello costs"
attack_platform Scripts/test-lampd.sh "a hello asked at a cap" "at the project's cap it is not asked" <<'PY'
p = "Sources/LampDKit/Costs/HelloCosts.swift"
s = open(p).read()
open(p, "w").write(s.replace("return .refused(block.reason) }", "_ = block }", 1))
PY

# A cap's card is lampd's alone (D258): the fence, from its three sides.
protect Sources/LampDKit/Budgets/BudgetItems.swift
suites "lampd: the caps and the ledger, attacked"
attack_platform Scripts/test-lampd.sh "an amount nobody offered taken from a card" "the raise of a card may be any amount" <<'PY'
p = "Sources/LampDKit/Budgets/BudgetItems.swift"
s = open(p).read()
open(p, "w").write(s.replace("entry.item.options.contains(where: { $0.id == said }) else", "!entry.item.options.isEmpty else", 1))
PY

protect Sources/LampDKit/ItemDesk.swift
suites "lampd: the roads to a cap, with the binary"
attack_platform Scripts/test-lampd.sh "an agent answering a cap's card" "the desk let an agent's" <<'PY'
p = "Sources/LampDKit/ItemDesk.swift"
s = open(p).read()
open(p, "w").write(s.replace("let why = PersonOnly.refusal(caller(), to: \"answer for a cap\")", "let why = PersonOnly.refusal(caller(), to: \"answer for a cap\"), why.isEmpty", 1))
PY

protect Sources/LampDKit/Budgets/BudgetBook.swift
suites "VERIFY4 new" \
       "lampd folders: between two looks" \
       "lampd folders: killed at any moment" \
       "lampd folders: the folder a run is given" \
       "lampd folders: their cases" \
       "lampd folders: what may be taken away" \
       "lampd folders: with real processes" \
       "lampd: Codex's windows" \
       "lampd: Stop" \
       "lampd: a file delivered" \
       "lampd: a plan's review" \
       "lampd: a program, an address, a folder's agent" \
       "lampd: a request and its task" \
       "lampd: a request and what it is about" \
       "lampd: a role set up" \
       "lampd: a role that only checks" \
       "lampd: a role's environment tested" \
       "lampd: a role's files" \
       "lampd: a role's life" \
       "lampd: a run and what it is granted" \
       "lampd: a run that is spoken to" \
       "lampd: a run's log" \
       "lampd: a run's temporary folder" \
       "lampd: a run, by moves" \
       "lampd: a run, the whole circuit" \
       "lampd: a session's question in the Inbox" \
       "lampd: a start cut short" \
       "lampd: a team's files" \
       "lampd: a yes that makes a role" \
       "lampd: accounts, their fees and their windows" \
       "lampd: an account at its limit, what the third verifier found" \
       "lampd: an action not taken, and words of others" \
       "lampd: an agent answers another's request" \
       "lampd: an interview, talked" \
       "lampd: an item in one run's hands" \
       "lampd: an item, asked for by many at once" \
       "lampd: calls from outside" \
       "lampd: configuration" \
       "lampd: devices and authorized_keys" \
       "lampd: every key of a team" \
       "lampd: nothing of a team is lost" \
       "lampd: notifications through the relay" \
       "lampd: one question, one answer" \
       "lampd: overspending through a hire" \
       "lampd: put away, taken back, and back again" \
       "lampd: recovery, with real processes" \
       "lampd: requests" \
       "lampd: requests, from the phone and the Mac" \
       "lampd: retries when their time comes" \
       "lampd: retries, and the switch" \
       "lampd: room held by a quiet run (D258)" \
       "lampd: skills" \
       "lampd: the Hub's Usage page, with the binary" \
       "lampd: the Inbox's model" \
       "lampd: the Registro" \
       "lampd: the Today page's readings" \
       "lampd: the agents' skill" \
       "lampd: the answer reaches the agent that asked" \
       "lampd: the badge's counts and the runs' history" \
       "lampd: the brakes on what starts by itself" \
       "lampd: the caps" \
       "lampd: the caps and the ledger, attacked" \
       "lampd: the caps' edges" \
       "lampd: the caps, stopping and going on" \
       "lampd: the caps, with real processes" \
       "lampd: the cost ledger" \
       "lampd: the cost ledger's edges" \
       "lampd: the end of a decision" \
       "lampd: the engine's store" \
       "lampd: the engine's store, and the files of before" \
       "lampd: the engine's store, killed, torn, full and shared" \
       "lampd: the engine, one run through all of it" \
       "lampd: the first conversation on the Mac's link" \
       "lampd: the full executor" \
       "lampd: the hooks' port in tee" \
       "lampd: the item's page" \
       "lampd: the next run's session, and the engine's clock" \
       "lampd: the node as a source" \
       "lampd: the other agents' environments tested" \
       "lampd: the person's choices on disk" \
       "lampd: the review a task needs" \
       "lampd: the rights of an answer" \
       "lampd: the roads to a cap, with the binary" \
       "lampd: the sessions of a role's pieces of work" \
       "lampd: the trip of an answer" \
       "lampd: verifier three's reproductions" \
       "lampd: what a hello costs" \
       "lampd: what a run changed of its team" \
       "lampd: what a run costs, with real processes" \
       "lampd: what a run is started with" \
       "lampd: what a run's end asks for" \
       "lampd: what a run's life leaves the person" \
       "lampd: what it does about an item that went wrong" \
       "lampd: what the Mac says, and the files' last word" \
       "lampd: what the work made" \
       "lampd: what waited, and waits no more" \
       "lampd: whose a process is, and a run folded" \
       "lampd: work given to a role" \
       "lampd: work nobody has, taken up" \
       "lampd: work, killed and raced" \
       "lampd: work, with the real lampd and an agent that speaks to it"
attack_platform Scripts/test-lampd.sh "«keep stopped» that leaves a raise to go" "keep" <<'PY'
p = "Sources/LampDKit/Budgets/BudgetBook.swift"
s = open(p).read()
open(p, "w").write(s.replace("try stay(policy, incident)", "", 1))
PY

# Which run asks is proved by its processes (D381): the seam lampd's main gives (integrator four, seen red at 278775a9+).
protect Sources/LampD/main.swift
suites "lampd: work given to a role"
attack_platform Scripts/test-lampd.sh "a run taken for what it is told, not for its proof" "verify7 (5), by the real binary" <<'PY'
p = "Sources/LampD/main.swift"
s = open(p).read()
open(p, "w").write(s.replace("\nproveRuns()\n", "\n", 1))
PY

# Part A's faults, planted once each in the merged tree by integrator four (30 Nov) and seen red there (ledger: work-a, attention).
protect Sources/LampBoardCore/Work/RetryPlan.swift
suites "lampd: retries, what the sixth verifier found"
attack_platform Scripts/test-lampd.sh "E-T3: a retry sooner than the provider said" "E-T3: a busy provider that names when to come back" <<'PY'
p = "Sources/LampBoardCore/Work/RetryPlan.swift"
s = open(p).read()
open(p, "w").write(s.replace("func at(_ delay: TimeInterval) -> Date { max(now.addingTimeInterval(delay), notBefore ?? .distantPast) }", "func at(_ delay: TimeInterval) -> Date { now.addingTimeInterval(delay) }", 1))
PY

protect Sources/LampDKit/TaskExecutor+Retry.swift
suites "lampd: retries when their time comes"
attack_platform Scripts/test-lampd.sh "E-T4: a second successor behind one run" "E-T4: a run that has somebody behind it already" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Retry.swift"
s = open(p).read()
open(p, "w").write(s.replace("predecessor = ? AND id <> ? AND state NOT IN ('cancelled')", "predecessor = ? AND id <> ? AND state IN ('none')", 1))
PY

protect Sources/LampDKit/TaskExecutor+Retry.swift
suites "lampd: retries when their time comes"
attack_platform Scripts/test-lampd.sh "E-T5: every due retry in one look" "E-T5: in the order of their times, fifty a look" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Retry.swift"
s = open(p).read()
open(p, "w").write(s.replace("static let duePerLook = 50", "static let duePerLook = 500", 1))
PY

protect Sources/LampBoardCore/Work/RetryPlan.swift
suites "lampd: retries, what the sixth verifier found"
attack_platform Scripts/test-lampd.sh "E-T11: the restart window never new" "E-T11: a machine that restarts under a run" <<'PY'
p = "Sources/LampBoardCore/Work/RetryPlan.swift"
s = open(p).read()
open(p, "w").write(s.replace("now.timeIntervalSince(windowFrom) >= restartWindow {", "now.timeIntervalSince(windowFrom) >= restartWindow * 1000 {", 1))
PY

protect Sources/LampBoardCore/Work/RetryAsk.swift
suites "lampd: retries, what the sixth verifier found"
attack_platform Scripts/test-lampd.sh "E-T15: a retry of a run with newer work behind it" "E-T15: a run asked again that has newer work behind it" <<'PY'
p = "Sources/LampBoardCore/Work/RetryAsk.swift"
s = open(p).read()
open(p, "w").write(s.replace("if let newer = later.last(where: { $0.state != .cancelled }) { return .failure(.newerWork(newer.id)) }", "", 1))
PY

protect Sources/LampBoardCore/Limits/AccountLimit.swift
suites "lampd: an account at its limit, what the third verifier found"
attack_platform Scripts/test-lampd.sh "E-L1: a limit lifted at its reset, not a second after" "E-L1: the other role does not start before a second after the reset" <<'PY'
p = "Sources/LampBoardCore/Limits/AccountLimit.swift"
s = open(p).read()
open(p, "w").write(s.replace("guard var limit, limit.resetsAt.addingTimeInterval(afterReset) > now else { return nil }", "guard var limit, limit.resetsAt > now else { return nil }", 1))
PY

protect Sources/LampBoardCore/Limits/LimitResume.swift
suites "lampd: retries when their time comes"
attack_platform Scripts/test-lampd.sh "E-L4: resumes of a limit without end" "nor a fourth in a row" <<'PY'
p = "Sources/LampBoardCore/Limits/LimitResume.swift"
s = open(p).read()
open(p, "w").write(s.replace("public static let maxInARow = 3", "public static let maxInARow = 30", 1))
PY

protect Sources/LampBoardCore/Limits/LimitCard.swift
attack_platform Scripts/test-linux.sh "E-L5: every reading of one reset its own card" ":10 uses the same known account and reset across agents" <<'PY'
p = "Sources/LampBoardCore/Limits/LimitCard.swift"
s = open(p).read()
open(p, "w").write(s.replace("/ 300).rounded()) * 300)", "/ 1).rounded()) * 1)", 1))
PY

protect Sources/LampBoardCore/Work/RetryAllowance.swift
suites "lampd: retries when their time comes"
attack_platform Scripts/test-lampd.sh "E-R8: no machine minute over automatic starts" "E-R8: a boot that finds fifteen dead runs" <<'PY'
p = "Sources/LampBoardCore/Work/RetryAllowance.swift"
s = open(p).read()
open(p, "w").write(s.replace("public static let perMinute = 10", "public static let perMinute = 100", 1))
PY

protect Sources/LampDKit/TaskExecutor+Retry.swift
suites "lampd: retries, what the sixth verifier found"
attack_platform Scripts/test-lampd.sh "E-X6: a Stop asked again of whatever unit is there" "E-X6: a Stop asked again goes to the run" <<'PY'
p = "Sources/LampDKit/TaskExecutor+Retry.swift"
s = open(p).read()
open(p, "w").write(s.replace("run.invocation == nil || there == nil || there == run.invocation", "run.invocation == nil || there == nil || there != nil", 1))
PY

protect Sources/LampBoardCore/Work/Concurrency.swift
suites "lampd: retries, what the sixth verifier found"
attack_platform Scripts/test-lampd.sh "E-Q3: no machine default of runs at once" "E-Q3: with nothing said, twenty at once on a machine" <<'PY'
p = "Sources/LampBoardCore/Work/Concurrency.swift"
s = open(p).read()
open(p, "w").write(s.replace("public static let machineDefault = 20", "public static let machineDefault = 200", 1))
PY

fi

# ═════════════════════════════════════════════════════════════════════════════
# With the parts that need no platform of their own.
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--docs" ] || [ "$WHAT" = "--swift" ]; then

chapter "The mod loads"

# A streaming hook written as an ordinary function: Claude Code drops the whole
# module, and check-mod.sh must say so.
protect mod/hooks/register.js
attack_mod "a streaming hook that is not a generator" "the mod does not load" <<'PY'
p = "mod/hooks/register.js"
s = open(p).read().replace("on('turn.step', async function* ($, e, next)", "on('turn.step', async ($, e, next)", 1)
open(p, "w").write(s)
PY

fi

# ═════════════════════════════════════════════════════════════════════════════
if [ "$WHAT" = "all" ] || [ "$WHAT" = "--docs" ]; then

chapter "A part that attacks nothing is not green"

# `--links` on a machine that is not a Mac said «0 violations committed, 0 caught» with
# a tick (29 November 2026): nothing had been looked at.
"$ROOT/Scripts/bite.sh" --nothing > "$WORK/nothing.log" 2>&1
status=$?
if [ "$status" -eq 3 ] && grep -Fq "nothing was proven" "$WORK/nothing.log"; then
    printf '  \033[32m✓\033[0m no attack, exit 3, and it says so\n'
else
    blunt "a run with no attack" "it exited $status: $(tail -1 "$WORK/nothing.log")"
fi

fi

# ═════════════════════════════════════════════════════════════════════════════
printf '\n%s\n' "────────────────────────────────────────────────────────"
if [ "$(git status --porcelain)" != "$TREE_BEFORE" ]; then
    printf '\033[33m⚠\033[0m the tree is not how this script found it — run `git status` before trusting anything below.\n'
fi

[ "$SKIPPED" -eq 0 ] || printf '  %d not attacked on this machine.\n' "$SKIPPED"
if [ "$BLUNT" -eq 0 ] && [ "$BITES" -eq 0 ]; then
    printf '\033[33m⚠\033[0m no violation was committed here: nothing was proven.\n'
    exit 3
elif [ "$BLUNT" -eq 0 ]; then
    printf '\033[32m✓\033[0m %d violations committed, %d caught.\n' "$BITES" "$BITES"
    exit 0
else
    printf '\033[31m✗\033[0m %d of %d guards did not notice the violation they exist for.\n\n' \
        "$BLUNT" "$((BITES + BLUNT))"
    printf '  A guard that cannot be shown to fail is indistinguishable from no guard.\n'
    exit 1
fi
