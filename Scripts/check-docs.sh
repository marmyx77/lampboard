#!/bin/bash
#
# Checks that the documentation still describes this repository.
#
# WHY THIS EXISTS
# `docs/05-code-map.md` states figures — lines per target, lines per file, the
# longest file, how many test cases there are — and every one of them was written
# by hand and never checked again. Twenty-one of forty-seven were stale before this
# script existed, some by fifty per cent.
#
# That is the same criticism this project levelled at tmux: a hand-maintained table
# describing something that moves, with no test that any of it is still true. The
# answer there and here is the same one — if a document makes a claim a script can
# verify, a script should verify it.
#
# WHY EVERY SEARCH DECLARES WHAT IT EXPECTS TO FIND
# A checker built out of `findall` loops has a failure mode that looks exactly like
# success: reword the sentence it hunts for, and the loop runs zero times, reports
# nothing, and the check goes green. Absence gets mistaken for permission. It was
# not hypothetical here — the guard against personal paths (below) had never
# examined a single file, because `/usr/bin/grep -E` rejects the lookahead it was
# written with, and the error was being swallowed. Ten green runs, zero files read.
#
# So every search in this file states how many matches it expects. Finding fewer
# is a finding: either a sentence was reworded and the check just went blind, or a
# claim was deliberately removed and the expectation below has to be edited on
# purpose. Both are things a person should see.
#
# WHAT IT DOES NOT DO
# It does not rewrite the documentation. A number that drifted is usually a sign
# that the prose around it drifted too, and only a person can tell whether the file
# grew because it gained a responsibility or because it gained six lines.
#
# EXIT CODES
#   0  every check looked, and every check passed
#   1  at least one claim is false
#   3  at least one check could not observe reality — a green with a skip in it
#      is not a green, so it does not exit 0
#
# USAGE
#   ./Scripts/check-docs.sh

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CHECKS=0
FAILURES=0
SKIPS=0
ok()   { CHECKS=$((CHECKS+1)); printf '  \033[32m✓\033[0m %s\n' "$1"; }
bad()  { CHECKS=$((CHECKS+1)); FAILURES=$((FAILURES+1)); printf '  \033[31m✗\033[0m %s\n' "$1"; }
skip() { CHECKS=$((CHECKS+1)); SKIPS=$((SKIPS+1));   printf '  \033[33m⚠\033[0m %s\n' "$1"; }
note() { printf '    %s\n' "$1"; }
head_() { printf '\n\033[1m%s\033[0m\n' "$1"; }

# Turns an exit status into one of the three honest outcomes. A checker that only
# knows "pass" and "fail" has to pretend it looked when it could not, and that
# pretence is the thing this whole file exists to make impossible.
#   verdict <status> <passed> <failed> [<could-not-look>]
verdict() {
    case "$1" in
        0) ok "$2" ;;
        2) skip "${4:-could not verify: $2}" ;;
        *) bad "$3" ;;
    esac
}

MAP="docs/05-code-map.md"
[ -f "$MAP" ] || { echo "missing $MAP"; exit 2; }

# ─────────────────────────────────────────────────────────────────────────────
head_ "Figures in the code map"

STATUS=0
python3 - "$MAP" <<'PY' || STATUS=$?
import glob, os, re, sys

doc = open(sys.argv[1]).read()
problems = []

# What this document is known to state today. A search that comes back with less
# than this found nothing because the wording moved, not because the repository
# is clean — and those two have to be told apart.
EXPECTED = {
    "per-target rows": 5,      # one per target in Sources/
    "per-target case counts": 4,
    "per-file figures": 60,
}

def lines_of(path):
    with open(path) as handle:
        return sum(1 for _ in handle)

swift = {os.path.basename(p): p for p in glob.glob("Sources/**/*.swift", recursive=True)}
if not swift:
    print("    no Swift sources found — this check cannot observe anything", file=sys.stderr)
    sys.exit(2)

def declared(name, found):
    """Reports a search that came back emptier than the document it reads."""
    wanted = EXPECTED[name]
    if len(found) < wanted:
        problems.append(
            f"expected at least {wanted} {name} in the code map, found {len(found)} — "
            f"either the wording changed and this check just went blind, or the "
            f"claims were removed and EXPECTED in check-docs.sh needs editing"
        )
    return found

# Per-target totals: "  LampBoardCore/    4,087 lines · 36 files"
for target, claimed_lines, claimed_files in declared("per-target rows", re.findall(
    r'^\s+(\w+)/\s+([\d,]+) lines · \s*(\d+) files', doc, re.M
)):
    paths = glob.glob(f"Sources/{target}/**/*.swift", recursive=True)
    if not paths:
        problems.append(f"{target}/ is described but no longer exists")
        continue
    actual_lines = sum(lines_of(p) for p in paths)
    if actual_lines != int(claimed_lines.replace(",", "")):
        problems.append(
            f"{target}/ says {claimed_lines} lines, has {actual_lines:,}"
        )
    if len(paths) != int(claimed_files):
        problems.append(
            f"{target}/ says {claimed_files} files, has {len(paths)}"
        )

# The self-imposed ceiling: "No file exceeds 590 lines. The limit … is 800."
ceiling = re.search(r'No file exceeds (\d+) lines\. The limit .*? is (\d+)', doc)
if not ceiling:
    problems.append("the sentence stating the longest file and the limit is gone")
else:
    stated, limit = int(ceiling.group(1)), int(ceiling.group(2))
    longest = max(swift.values(), key=lines_of)
    actual = lines_of(longest)
    if actual > limit:
        problems.append(
            f"{longest} is {actual} lines, over the project's own limit of {limit}"
        )
    elif actual != stated:
        problems.append(
            f'"no file exceeds {stated}" — {os.path.basename(longest)} is {actual}'
        )

# Test-case counts, stated next to the target they belong to.
for target, claimed in declared("per-target case counts", re.findall(
    r'(LampBoard(?:Tests|E2E))/.*?(\d+) cases', doc
)):
    # The domain runner also runs the protocol's conformance battery, whose
    # cases are written in a library of their own: they count where they run.
    folders = [target] + (["ProtocolConformance"] if target == "LampBoardTests" else [])
    actual = sum(
        open(p).read().count("TestCase(")
        for folder in folders
        for p in glob.glob(f"Sources/{folder}/**/*.swift", recursive=True)
    )
    if actual != int(claimed):
        problems.append(f"{target}/ says {claimed} cases, has {actual}")

# Per-file sizes, from headings "### `X.swift` · 220" and table rows.
for name, claimed in declared("per-file figures", re.findall(
    r'`([A-Za-z0-9_]+\.swift)`\s*(?:·|\|)\s*(\d+)', doc
)):
    path = swift.get(name)
    if path is None:
        problems.append(f"{name} is documented but no longer in Sources/")
        continue
    actual = lines_of(path)
    # Rounded on purpose in the prose; only real drift is worth a report.
    if abs(actual - int(claimed)) > max(15, int(claimed) * 0.12):
        problems.append(f"{name} says {claimed} lines, has {actual}")

for p in problems:
    print(f"    {p}", file=sys.stderr)
sys.exit(1 if problems else 0)
PY
verdict "$STATUS" \
    "every stated figure matches the repository" \
    "the code map states figures that are no longer true" \
    "the code map could not be measured against the sources"

# ─────────────────────────────────────────────────────────────────────────────
head_ "Links between documents"

STATUS=0
python3 - <<'PY' || STATUS=$?
import glob, os, re, sys

# The documentation is known to cross-reference itself heavily. If this number
# collapses, the links were not fixed — the files stopped being found.
EXPECTED_LINKS = 90


def anchors_of(path):
    """GitHub's slug for every heading in a Markdown file."""
    slugs = set()
    for line in open(path):
        if not line.startswith("#"):
            continue
        text = line.lstrip("#").strip()
        slug = re.sub(r"[^\w\- ]", "", text.lower()).replace(" ", "-")
        slugs.add(slug)
    return slugs


NAMED = ["Contracts/assumptions.md", "README.md"]
# The setup guides are read by people who have not read the rest: their links count too.
FILES = glob.glob("docs/*.md") + glob.glob("docs/guides/*.md") + NAMED
cache = {}
problems = []
total = 0

# A file named here that has vanished is not "nothing to check": it is a
# document this script believes it is guarding and is not.
for f in NAMED:
    if not os.path.exists(f):
        problems.append(f"{f} is checked by this script and no longer exists")

for f in FILES:
    if not os.path.exists(f):
        continue
    base = os.path.dirname(f)
    for match in re.finditer(r'\[[^\]]*\]\(([^)]+)\)', open(f).read()):
        target = match.group(1)
        if target.startswith(("http", "mailto")):
            continue
        total += 1
        path, _, anchor = target.partition("#")
        resolved = os.path.normpath(os.path.join(base, path)) if path else f
        if not os.path.exists(resolved):
            problems.append(f"{f} -> {target} (no such file)")
            continue
        # A #Lnn line reference points into source, not a heading.
        if not anchor or re.fullmatch(r"L\d+(-L\d+)?", anchor):
            continue
        if not resolved.endswith(".md"):
            continue
        if resolved not in cache:
            cache[resolved] = anchors_of(resolved)
        if anchor not in cache[resolved]:
            problems.append(f"{f} -> {target} (no such heading)")

print(f"    {total} links checked, anchors included", file=sys.stderr)
if total < EXPECTED_LINKS:
    problems.append(
        f"expected at least {EXPECTED_LINKS} relative links, found {total} — "
        f"the documents were not found, or the link syntax this reads has changed"
    )
for problem in problems:
    print(f"    broken: {problem}", file=sys.stderr)
sys.exit(1 if problems else 0)
PY
verdict "$STATUS" \
    "every relative link resolves" \
    "the documentation links somewhere that is not there"

# ─────────────────────────────────────────────────────────────────────────────
head_ "Figures stated outside the code map"

# The code map was checked; README, 01-architecture and 06-working-here were not,
# and all three announced 242 domain tests when there were 416. A checker that
# looks in one place is a checker with one blind spot per other place.
STATUS=0
python3 - <<'FIGPY' || STATUS=$?
import glob, os, re, sys

def lines_of(p):
    with open(p) as h: return sum(1 for _ in h)
def cases(target):
    return sum(open(p).read().count("TestCase(") for p in glob.glob(f"Sources/{target}/**/*.swift", recursive=True))

sources = glob.glob("Sources/**/*.swift", recursive=True)
if not sources:
    print("    no Swift sources found — nothing to compare these figures against", file=sys.stderr)
    sys.exit(2)

# The conformance battery's cases run in the domain runner (see above).
domain, e2e = cases("LampBoardTests") + cases("ProtocolConformance"), cases("LampBoardE2E")
longest = max(lines_of(p) for p in sources)
total = sum(lines_of(p) for p in sources)

CASES = r"(\d+) (?:cases|domain tests)"
E2E   = r"(\d+) end-to-end tests"
LONG  = r"longest today is (\d+)"
SWIFT = r"~([\d,]+) lines of Swift"

# How many times each document is known to state each figure. Written down so
# that a rewording turns this check red instead of quietly switching it off:
# every one of these sentences was, at some point, wrong.
EXPECTED = {
    "README.md":               {CASES: 1, E2E: 1, LONG: 0, SWIFT: 0},
    "docs/01-architecture.md": {CASES: 2, E2E: 0, LONG: 0, SWIFT: 0},
    "docs/06-working-here.md": {CASES: 2, E2E: 0, LONG: 1, SWIFT: 0},
    "docs/05-code-map.md":     {CASES: 4, E2E: 0, LONG: 0, SWIFT: 1},
    # The register of the gates, which this gate did not read. A third audit
    # found it stating 630 domain cases and 88 end-to-end while the suites ran
    # 674 and 95 — and this check passing, and printing that the counts agreed
    # everywhere they are stated. The document describing what is guarded was
    # the one thing not guarded.
    "docs/08-gates.md":        {CASES: 2, E2E: 0, LONG: 0, SWIFT: 0},
}

problems = []
for f, expectations in EXPECTED.items():
    if not os.path.exists(f):
        problems.append(f"{f} is checked for stale figures and no longer exists")
        continue
    text = open(f).read()
    for pattern, wanted in expectations.items():
        found = re.findall(pattern, text)
        if len(found) < wanted:
            problems.append(
                f"{f}: expected {wanted} statement(s) matching /{pattern}/, found {len(found)} — "
                f"a reworded sentence silently removes this check"
            )
    for n in set(re.findall(CASES, text)):
        if int(n) not in (domain, e2e):
            problems.append(f"{f} says {n} cases; the suites have {domain} and {e2e}")
    for n in set(re.findall(E2E, text)):
        if int(n) != e2e: problems.append(f"{f} says {n} end-to-end tests, there are {e2e}")
    for n in re.findall(LONG, text):
        if int(n) != longest: problems.append(f"{f} says the longest file is {n} lines, it is {longest}")
    for n in re.findall(SWIFT, text):
        n = int(n.replace(",", ""))
        if abs(n - total) > 300: problems.append(f"{f} says ~{n:,} lines of Swift, the total is {total:,}")

print(f"    {domain} domain cases, {e2e} end-to-end, longest {longest} lines, {total:,} total", file=sys.stderr)
for p in problems: print(f"    {p}", file=sys.stderr)
sys.exit(1 if problems else 0)
FIGPY
verdict "$STATUS" \
    "test counts and the longest-file figure agree everywhere they are stated" \
    "a document outside the code map states a stale figure" \
    "the figures outside the code map could not be compared to anything"

head_ "The status table says how the project stands now"

# WORKLOG.md was outside every check above, because it reads like a diary and
# nobody thought to include one. Inside it sits a table titled "How the project
# stands now", and it announced 242 domain tests, 66 end-to-end and a longest
# file of 407 lines while the truth was 497, 82 and 786 — plus a build declared
# free of warnings that had twenty-eight. Found by a semantic audit, not by this
# script, which is exactly what a blind spot is.
#
# Scoped to that one table on purpose. The rest of the file is history, and the
# figures in an entry from August are *correct* precisely because they are old:
# a rule demanding they be current would fire on every past entry, and a noisy
# gate stops being read.
STATUS=0
python3 - <<'STATUSPY' || STATUS=$?
import glob, os, re, sys

def lines_of(path):
    with open(path) as handle: return sum(1 for _ in handle)

def cases(target):
    return sum(open(p).read().count("TestCase(")
               for p in glob.glob(f"Sources/{target}/**/*.swift", recursive=True))

if not os.path.exists("WORKLOG.md"):
    print("    WORKLOG.md is gone — the status table cannot be read", file=sys.stderr)
    sys.exit(2)

text = open("WORKLOG.md").read()
start = text.find("## How the project stands now")
if start < 0:
    print("    WORKLOG.md has no status table any more", file=sys.stderr)
    sys.exit(1)
# Only as far as the next heading: everything after it is the diary.
end = text.find("\n## ", start + 1)
table = text[start:end if end > 0 else len(text)]

# The conformance battery's cases run in the domain runner (see above).
domain, e2e = cases("LampBoardTests") + cases("ProtocolConformance"), cases("LampBoardE2E")
longest = max(lines_of(p) for p in glob.glob("Sources/**/*.swift", recursive=True))

problems = []
for claimed, actual, label in [
    (re.search(r"Domain tests \| \*\*(\d+)\*\*", table), domain, "domain tests"),
    (re.search(r"End-to-end tests \| \*\*(\d+)\*\*", table), e2e, "end-to-end tests"),
    (re.search(r"Longest file \| (\d+) lines", table), longest, "longest file"),
]:
    if claimed is None:
        problems.append(f"the table no longer states the {label}")
    elif int(claimed.group(1)) != actual:
        problems.append(f"the table says {claimed.group(1)} {label}, the repository has {actual}")

for problem in problems: print(f"    {problem}", file=sys.stderr)
sys.exit(1 if problems else 0)
STATUSPY
verdict "$STATUS" \
    "the status table agrees with the repository" \
    "the status table describes a project that has moved" \
    "WORKLOG.md could not be read"

head_ "No personal paths or private addresses in tracked files"

# THE ONE THAT WAS GREEN BECAUSE IT WAS BROKEN.
#
# This was a shell pipeline: `git ls-files | xargs grep -nIE '/Users/(?!dev|…)'`,
# with `2>/dev/null` on the end and `|| true` after it. `/usr/bin/grep -E` has no
# lookahead — it answers "repetition-operator operand invalid" and exits 2 — so
# every run threw the error away, produced no matches, and printed a tick. The
# guard that keeps a real name out of a public repository had never read a file,
# and there was a real name in `Contracts/golden/hooks.jsonl` the whole time.
#
# Rewritten in Python, where the matching is done in this process and an error is
# an error. And it now proves itself first: the patterns are run against strings
# that are known to match and known not to, and a pattern that fails its own
# example fails the check. A guard that cannot demonstrate it still bites is
# indistinguishable from no guard at all.
STATUS=0
python3 - <<'LEAKPY' || STATUS=$?
import re, subprocess, sys

# Fixture homes, used deliberately throughout the tests and the documentation.
FIXTURES = {"dev", "you", "sam", "me"}
# The made-up homes of somebody else's manual: the comments of SQLite, whose sources
# are kept byte for byte (Vendor/SQLite/VENDORED.md). Those names, there alone.
VENDORED_HOMES = ("Vendor/SQLite/Sources/", {"fred", "bill", "user1"})

# A home directory belonging to somebody real.
HOME = re.compile(r"/(?:Users|home)/([A-Za-z0-9][A-Za-z0-9._-]*)")
# The range a VPN mesh hands out: a real box, never an example.
VPN = re.compile(r"\b100\.(?:6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.\d+\.\d+\b")
# user@address, unless the address is one of the ranges reserved for docs
# (192.0.2.0/24, 198.51.100.0/24, 203.0.113.0/24 — RFC 5737).
SSH = re.compile(r"\b[a-z][a-z0-9._-]*@(\d+\.\d+\.\d+\.\d+)\b")
DOCUMENTATION_NETS = ("192.0.2.", "198.51.100.", "203.0.113.")

# ── The guard proves itself before it is believed ────────────────────────────
def self_test():
    broken = []
    def must(condition, what):
        if not condition: broken.append(what)

    def group(pattern, text, index=0):
        """The matched text, or None. Never raises: a self-test that dies before
        it can report is a self-test that leaves you with a stack trace instead
        of the one sentence you needed."""
        found = pattern.search(text)
        return None if found is None else found.group(index)

    must(group(HOME, "/Users/" + "somebody/x") is not None, "the home pattern no longer matches a real name under /Users")
    must(group(HOME, "/home/" + "somebody/x") is not None, "the home pattern no longer matches a real name under /home")
    must(group(HOME, "/Users/dev/x", 1) == "dev", "the home pattern no longer reports the user name")
    must(group(VPN, "100." + "101.5.7") is not None, "the VPN pattern no longer matches the mesh range")
    must(group(VPN, "100.5.5.7") is None, "the VPN pattern matches an address outside the range")
    must(group(SSH, "node@" + "10.0.0.4") is not None, "the ssh pattern no longer matches user@address")
    must((group(SSH, "dev@192.0.2.10", 1) or "").startswith(DOCUMENTATION_NETS),
         "the documentation ranges are no longer recognised")
    return broken

broken = self_test()
if broken:
    print("    THE GUARD ITSELF IS BROKEN — it would pass anything:", file=sys.stderr)
    for b in broken: print(f"      · {b}", file=sys.stderr)
    sys.exit(1)

listing = subprocess.run(["git", "ls-files", "-z"], capture_output=True, text=True)
if listing.returncode != 0:
    print("    git could not list the tracked files — nothing was examined", file=sys.stderr)
    sys.exit(2)
files = [f for f in listing.stdout.split("\0") if f]
if not files:
    print("    git lists no tracked files — nothing was examined", file=sys.stderr)
    sys.exit(2)

hits, read = [], 0
# No file is exempt, this one included. The examples in the self-test above are
# assembled from pieces for that reason: an exemption is a hole with a good
# excuse, and the guard it protects is the one whose failure nobody can see.
for path in files:
    try:
        text = open(path, encoding="utf-8").read()
    except (UnicodeDecodeError, OSError):
        continue  # binary or unreadable: nothing legible to leak
    read += 1
    for number, line in enumerate(text.splitlines(), 1):
        for match in HOME.finditer(line):
            if match.group(1) not in FIXTURES and not (path.startswith(VENDORED_HOMES[0]) and match.group(1) in VENDORED_HOMES[1]):
                hits.append(f"{path}:{number}  {match.group(0)}")
        for match in VPN.finditer(line):
            hits.append(f"{path}:{number}  {match.group(0)}")
        for match in SSH.finditer(line):
            if not match.group(1).startswith(DOCUMENTATION_NETS):
                hits.append(f"{path}:{number}  {match.group(0)}")

print(f"    {read} of {len(files)} tracked files read, {len(hits)} matches", file=sys.stderr)
for hit in hits[:12]:
    print(f"    {hit}", file=sys.stderr)
if len(hits) > 12:
    print(f"    … and {len(hits) - 12} more", file=sys.stderr)
sys.exit(1 if hits else 0)
LEAKPY
verdict "$STATUS" \
    "no real home directory or private VPN address in the tree" \
    "a tracked file carries what looks like a real path or address" \
    "the tracked files could not be listed — nothing was examined"

head_ "Nothing in the repository is written in Italian"

# The project is written and thought about in Italian, and shipped in English.
# For a long time that held because somebody remembered; the rule is inflexible
# now, so it gets a gate rather than a paragraph.
#
# Detected by function words rather than by a language model, because the answer
# has to be the same on every machine and explainable in one line: these are
# words that carry no meaning in English and appear in no identifier. A comment,
# a document, a commit-message file — anything tracked.
#
# It found three occurrences when it was written, all the same quoted sentence
# kept as evidence for a decision. They were translated rather than exempted: a
# rule that ships with an exception has stopped being inflexible on its first
# day.
ITALIAN=0
python3 - <<'ITAPY' || ITALIAN=$?
import os, re, subprocess, sys

# The list lives in a file of its own, and that file is the only thing skipped
# here. A gate cannot hold the words it forbids and still check itself, so the
# exemption is made as small as it can be: everything in `italian-words.txt` is
# the list, and there is nowhere in it for a sentence to hide.
LIST = "Scripts/italian-words.txt"
try:
    words = [
        line.strip() for line in open(LIST, encoding="utf-8")
        if line.strip() and not line.startswith("#")
    ]
except OSError:
    print(f"    {LIST} could not be read - nothing was examined", file=sys.stderr)
    sys.exit(2)
if not words:
    print(f"    {LIST} is empty, so this check would pass on anything", file=sys.stderr)
    sys.exit(2)

pattern = re.compile(r"\b(" + "|".join(re.escape(w) for w in words) + r")\b", re.IGNORECASE)

listing = subprocess.run(["git", "ls-files", "-z"], capture_output=True, text=True)
if listing.returncode != 0:
    print("    git could not list the tracked files - nothing was examined", file=sys.stderr)
    sys.exit(2)
files = [f for f in listing.stdout.split("\0") if f and f != LIST]

hits = []
for path in files:
    try:
        text = open(path, errors="replace").read()
    except OSError:
        continue
    for number, line in enumerate(text.splitlines(), 1):
        for word in pattern.findall(line):
            hits.append(f"{path}:{number} reads as Italian ({word.lower()}): {line.strip()[:70]}")

print(f"    {len(files)} tracked files read against {len(words)} words, {len(hits)} lines",
      file=sys.stderr)
for hit in hits[:10]:
    print(f"    {hit}", file=sys.stderr)
sys.exit(1 if hits else 0)
ITAPY
verdict "$ITALIAN" \
    "every tracked file is written in English" \
    "a tracked file is written in Italian" \
    "the tracked files could not be listed - nothing was examined"

head_ "No private names in tracked files"

# The repository is public, and the person who writes it works on machines, with
# people and on projects of their own. Their names crept in the way such names
# do: a machine called by its name in a decision, a fixture that borrowed a real
# project, an adapter named after the tool it was first written for. Each one
# was harmless alone, and together they described somebody's life.
#
# The gate has to know the names to find them, and a list of them here would be
# the leak itself. So the list stays private, outside the repository, and only
# salted fingerprints come in: `Scripts/private-names.sha256` holds
# sha256(salt + word) for each, and `Scripts/private-names-update.sh` writes it.
# Every tracked file, and every tracked path, is broken into lowercase words —
# `[a-z0-9]+`, and the parts of a camelCase identifier as well — and each word is
# hashed and looked up. What it reports is the place and the line with the word
# masked: a gate that printed what it found would leak it into every CI log.
#
# One exception, as small as it can be made: the author's name on a copyright
# line of LICENSE, NOTICE and README.md, where the licence requires it.
#
# And one more, decided by the person on 01/12/2026, as narrow: the public name
# of Nous Research's agent is said in that agent's own files and its help page,
# and nowhere else. The word is named here by its fingerprint, never spelled; the
# places by their paths. Only that word is let there: any other private word in
# those files is red as everywhere, and that word anywhere else is red too.
PRIVATE=0
python3 - <<'NAMESPY' || PRIVATE=$?
import hashlib, re, subprocess, sys

PRINTS = "Scripts/private-names.sha256"
COPYRIGHT_FILES = {"LICENSE", "NOTICE", "README.md"}
MASK = "•••"
EXEMPT = {
    "2ec1766d6f847b2a80e00fdc227f7134796672994ff756e8fb6c79d9d5cd45c7": (
        "Sources/LampBoardCore/Agents/Nous/", "Sources/LampDKit/Agents/Nous/",
        "Sources/LampBoardTests/Nous/", "Sources/LampDTests/Nous/", "docs/guides/nous-agent.md",
    ),
}

try:
    lines = open(PRINTS, encoding="utf-8").read().splitlines()
except OSError:
    print(f"    {PRINTS} could not be read - nothing was examined", file=sys.stderr)
    sys.exit(2)
salt = next((l.split("salt:", 1)[1].strip() for l in lines if l.startswith("# salt:")), "")
prints = {l.strip() for l in lines if re.fullmatch(r"[0-9a-f]{64}", l.strip())}
if not salt or not prints:
    print(f"    {PRINTS} holds no salt or no fingerprint, so this check would pass on anything"
          " - nothing was examined", file=sys.stderr)
    sys.exit(2)

def private(word, path=None):
    found = hashlib.sha256((salt + word.lower()).encode()).hexdigest()
    if found not in prints:
        return False
    return path is None or not any(path == place or (place.endswith("/") and path.startswith(place)) for place in EXEMPT.get(found, ()))

# A word, and the parts of it a camelCase or ALLCAPS identifier is made of:
# `someNameAdapter` hides `name` from a tokenizer that only splits on symbols.
WORD = re.compile(r"[A-Za-z0-9]+")
PART = re.compile(r"[A-Z]?[a-z0-9]+|[A-Z]+(?![a-z])")

def spans(line, path=None):
    found = []
    for word in WORD.finditer(line):
        if private(word.group(0), path):
            found.append(word.span())
            continue
        for part in PART.finditer(word.group(0)):
            if private(part.group(0), path):
                found.append((word.start() + part.start(), word.start() + part.end()))
    return found

def masked(line, found):
    for start, end in sorted(found, reverse=True):
        line = line[:start] + MASK + line[end:]
    return line.strip()[:90]

listing = subprocess.run(["git", "ls-files", "-z"], capture_output=True, text=True)
if listing.returncode != 0:
    print("    git could not list the tracked files - nothing was examined", file=sys.stderr)
    sys.exit(2)
files = [f for f in listing.stdout.split("\0") if f]
if not files:
    print("    git lists no tracked files - nothing was examined", file=sys.stderr)
    sys.exit(2)

hits, read = [], 0
for path in files:
    found = spans(path, path)
    if found:
        hits.append(f"{masked(path, found)}: the path itself carries a private name")
    try:
        text = open(path, encoding="utf-8", errors="replace").read()
    except OSError:
        continue
    read += 1
    for number, line in enumerate(text.splitlines(), 1):
        if path in COPYRIGHT_FILES and "Copyright" in line:
            continue
        found = spans(line, path)
        if found:
            hits.append(f"{path}:{number} carries a private name: {masked(line, found)}")

# The report is checked against the fingerprints before it is printed: a mask
# that missed would put the word in every CI log this gate ever writes to.
hits = [h if not spans(h) else h.split(" carries ", 1)[0] + " carries a private name (line withheld)" for h in hits]

print(f"    {read} of {len(files)} tracked files read against {len(prints)} fingerprints,"
      f" {len(hits)} lines", file=sys.stderr)
for hit in hits[:12]:
    print(f"    {hit}", file=sys.stderr)
if len(hits) > 12:
    print(f"    ... and {len(hits) - 12} more", file=sys.stderr)
sys.exit(1 if hits else 0)
NAMESPY
verdict "$PRIVATE" \
    "no tracked file carries a private name" \
    "a tracked file carries a private name" \
    "the private fingerprints or the tracked files could not be read - nothing was examined"

head_ "Code ported from Paperclip is credited"

# D191: a few pure pieces of Paperclip (MIT) were rewritten in Swift. The licence
# asks that its notice travel with every copy, and a public product must not
# carry another product's names in its code. So: every file that says it was
# ported is in the registry, the licence and the NOTICE entry exist, and the
# sources hold no `PAPERCLIP_` or `paperclipai` outside an attribution line, or a case of theirs named whole.
PORTED=0
python3 - <<'PORTPY' || PORTED=$?
import re, subprocess, sys
REGISTRY, LICENCE = "Ported/PAPERCLIP.md", "Ported/PAPERCLIP-LICENSE"
problems = []
try:
    registry = open(REGISTRY, encoding="utf-8").read()
except OSError:
    print(f"    {REGISTRY} could not be read - nothing was examined", file=sys.stderr)
    sys.exit(2)
try:
    if "Paperclip AI" not in open(LICENCE, encoding="utf-8").read():
        problems.append(f"{LICENCE} is not Paperclip's licence")
except OSError:
    problems.append(f"{LICENCE} is missing")
if "Paperclip" not in open("NOTICE", encoding="utf-8").read():
    problems.append("NOTICE does not name Paperclip")
listing = subprocess.run(["git", "ls-files", "-z", "Sources", "Apps"], capture_output=True, text=True)
if listing.returncode != 0:
    print("    git could not list the tracked files - nothing was examined", file=sys.stderr)
    sys.exit(2)
files = [f for f in listing.stdout.split("\0") if f.endswith(".swift")]
if not files:
    print("    no Swift file was listed - nothing was examined", file=sys.stderr)
    sys.exit(2)
ported = 0
for path in files:
    text = open(path, errors="replace").read()
    if "Ported from Paperclip" in text:
        ported += 1
        if f"`{path}`" not in registry:
            problems.append(f"{path} says it was ported and is not listed in {REGISTRY}")
    for number, line in enumerate(text.splitlines(), 1):
        if re.search(r"PAPERCLIP_|paperclipai", line) and "github.com/paperclipai/paperclip" not in line and not line.lstrip().startswith("// theirs: "):
            problems.append(f"{path}:{number} carries Paperclip's own names: {line.strip()[:60]}")
print(f"    {len(files)} Swift files read, {ported} ported and credited", file=sys.stderr)
for problem in problems[:10]:
    print(f"    {problem}", file=sys.stderr)
sys.exit(1 if problems else 0)
PORTPY
verdict "$PORTED" \
    "every ported file is credited, and no Paperclip name is left in the code" \
    "code ported from Paperclip is not credited, or carries its names" \
    "the ported files could not be read - nothing was examined"

head_ "What was taken from Paperclip is in the register"

# D280: every behaviour of theirs that was taken, refused or left for later is a line
# of Ported/paperclip/register.jsonl, with the declarations it comes from and what
# became of each of their cases. Red when a ported file or a case naming theirs is in
# no line, a line names a symbol or a case of ours that is gone, a line is gone, or a
# disposition is empty. It reads this tree and nothing else. The hashes are looked at
# only where PAPERCLIP_MIRROR names a mirror, and it says so when they were not.
REGISTER=0
python3 Scripts/paperclip-register.py check || REGISTER=$?
verdict "$REGISTER" \
    "the register names what was taken, and all it names of ours is here" \
    "the register of what was taken from Paperclip does not hold" \
    "the register could not be read - nothing was examined"

head_ "The contract knows which events we register"

# The one that got away. Everything was committed, 416 tests and 11 checks were
# green, and two documents still said eight registered events after PostToolUse
# made nine. Nothing looked, because the contract check verifies the inventory
# against Claude Code's binary — whether an event EXISTS — and never against what
# this app actually asks for.
STATUS=0
python3 - <<'EVPY' || STATUS=$?
import json, re, sys

spec = json.load(open("Contracts/required-fields.json"))["hookEventInventory"]
source = open("Sources/LampBoardCore/Setup/HookConfigMerger.swift").read()
match = re.search(r"defaultEvents = \[(.*?)\n    \]", source, re.S)
if match is None:
    print("    could not find defaultEvents in HookConfigMerger.swift", file=sys.stderr)
    sys.exit(1)

code = set(re.findall(r'"([A-Za-z]+)"', match.group(1)))
declared = set(spec["registered"])
problems = []
if not code:
    problems.append("defaultEvents was found and is empty — this check would pass on anything")
if not declared:
    problems.append("the spec's registered list is empty — this check would pass on anything")
for missing in sorted(code - declared):
    problems.append(f"{missing} is registered by the code and absent from the spec")
for extra in sorted(declared - code):
    problems.append(f"{extra} is in the spec's registered list and not in the code")

# And it must not be in two classes at once: the moment an event is registered it
# stops being "decoded but not registered", and that sentence is somewhere in prose.
for both in sorted(code & set(spec["decodedButNotRegistered"]["events"])):
    problems.append(f"{both} is both registered and listed as not registered")

print(f"    {len(code)} events registered by the code", file=sys.stderr)
for problem in problems:
    print(f"    {problem}", file=sys.stderr)
sys.exit(1 if problems else 0)
EVPY
verdict "$STATUS" \
    "the spec's registered list matches HookConfigMerger" \
    "the contract and the code disagree about what is registered"

# Prose is not machine-checkable, but a stale COUNT in a heading is.
STATUS=0
python3 - <<'COUNTPY' || STATUS=$?
import json, os, re, sys

count = len(json.load(open("Contracts/required-fields.json"))["hookEventInventory"]["registered"])
WORDS = "zero one two three four five six seven eight nine ten eleven twelve".split()
if count >= len(WORDS):
    print(f"    {count} registered events, and this check only spells up to {len(WORDS) - 1}", file=sys.stderr)
    sys.exit(2)
name = WORDS[count]

# Scoped to the documents that describe the CURRENT state. `docs/07-traps.md` is
# deliberately excluded: it is a record of what was true when each defect was
# found, and "the eight events registered at the time" is correct prose there.
# Rewriting history to satisfy a checker would be a worse failure than the drift
# this catches.
FILES = ["docs/02-claude-code.md", "docs/05-code-map.md", "README.md", "Contracts/assumptions.md"]
STATEMENT = re.compile(r"the (two|three|four|five|six|seven|eight|nine|ten) events (lampboard )?registers?", re.I)

problems, stating = [], 0
for f in FILES:
    if not os.path.exists(f):
        problems.append(f"{f} is checked for the registered-event count and no longer exists")
        continue
    text = open(f).read()
    found = STATEMENT.findall(text)
    if not found:
        continue
    stating += 1
    for spelled, _ in found:
        if spelled.lower() != name:
            problems.append(f'{f} says "the {spelled} events", there are {count} ("the {name} events")')

# At least one document is supposed to state this. Zero means the sentence was
# reworded and this check quietly stopped guarding anything.
if stating == 0:
    problems.append(
        f"no document states how many events are registered — the sentence this "
        f"reads was reworded, and the check went blind rather than green"
    )

print(f"    {count} registered events, stated in {stating} of {len(FILES)} documents", file=sys.stderr)
for problem in problems:
    print(f"    {problem}", file=sys.stderr)
sys.exit(1 if problems else 0)
COUNTPY
verdict "$STATUS" \
    "no document announces a different number of registered events" \
    "a document still announces the old count of registered events" \
    "the registered-event count could not be spelled out"

head_ "Test suites are registered"

# A suite that exists but was never added to the runner is a file nobody executes,
# which is where three of this project's defects were found.
STATUS=0
python3 - <<'SUITEPY' || STATUS=$?
import glob, os, re, sys

EXPECTED_SUITES = 50   # today: 59. A collapse means the parsing broke, not that
                       # fifty suites were deleted.

paths = glob.glob("Sources/LampBoardTests/*.swift")
if not paths:
    print("    no test sources found — nothing was examined", file=sys.stderr)
    sys.exit(2)

defined = set()
for path in paths:
    defined |= set(re.findall(r'^enum (\w+Suite) \{', open(path).read(), re.M))
registered = set(re.findall(r'(\w+Suite)\.suite', open("Sources/LampBoardTests/main.swift").read()))

problems = []
if len(defined) < EXPECTED_SUITES:
    problems.append(
        f"expected at least {EXPECTED_SUITES} suites, found {len(defined)} — "
        f"the declaration this reads has changed shape and the check went blind"
    )
for orphan in sorted(defined - registered):
    problems.append(f"{orphan} is defined but never registered in main.swift")

print(f"    {len(defined)} suites defined, {len(registered)} registered", file=sys.stderr)
for problem in problems:
    print(f"    {problem}", file=sys.stderr)
sys.exit(1 if problems else 0)
SUITEPY
verdict "$STATUS" \
    "every suite defined is run" \
    "a suite exists that the runner never calls" \
    "the test sources could not be read"

head_ "Only Presence brings LampBoard in front"

# What comes in front, and what is in the Dock, is decided in one file (D194): a
# lamp, a push or a test's instance that came in front would come through one
# more call somewhere else, and it would look like every other one.
STATUS=0
python3 - <<'PRESENCE' || STATUS=$?
import glob, re, sys

HOME = "Sources/LampBoardApp/App/Presence.swift"
CALLS = re.compile(r"NSApp(?:lication\.shared)?\.(?:activate\(|setActivationPolicy\(|requestUserAttention\()")
files = glob.glob("Sources/LampBoardApp/**/*.swift", recursive=True)
problems, inside = [], 0
for path in sorted(files):
    for number, line in enumerate(open(path), 1):
        if line.lstrip().startswith("//") or not CALLS.search(line):
            continue
        if path == HOME:
            inside += 1
        else:
            problems.append(f"{path}:{number} brings LampBoard in front by itself: Presence does")
# None in Presence means the calls were renamed, and this looked for nothing.
if inside < 3:
    problems.append(f"{HOME} makes {inside} of its own calls, at least 3 expected — this check went blind")
for problem in problems:
    print(f"    {problem}", file=sys.stderr)
sys.exit(1 if problems else 0)
PRESENCE
verdict "$STATUS" \
    "activation and the Dock are Presence's alone" \
    "something else brings LampBoard in front" \
    "the sources could not be read"

# ─────────────────────────────────────────────────────────────────────────────
head_ "Every file is on the map"

# The gap this closes was found by hand, once, and by being asked "is everything
# documented?" — which is not a question anybody asks twice.
#
# The other checks here verify what the documents SAY: figures, links, counts. A
# file that exists and is written about nowhere says nothing, so nothing catches
# it. Three of them had accumulated: two runtime files from the update flow, and
# the script that settles the context denominator.
#
# Scoped to the two shipped targets and to the scripts. The tests are deliberately
# left out: the code map samples the suites it considers worth naming, and a rule
# demanding all sixty would either bloat the map or teach people to add a row
# without a thought — both worse than the drift.
STATUS=0
python3 - <<'MAPPY' || STATUS=$?
import os, sys

MAP = "docs/05-code-map.md"
if not os.path.exists(MAP):
    print("    the code map is gone", file=sys.stderr)
    sys.exit(1)

mapped = open(MAP).read()
missing, examined = [], 0

for target in ("Sources/LampBoardCore", "Sources/LampBoardApp"):
    for root, _, files in os.walk(target):
        for name in sorted(files):
            if not name.endswith(".swift"):
                continue
            examined += 1
            # By file name or by the type it holds: the map names some files and
            # describes others by their type, and both are being on the map.
            if name not in mapped and name[:-6] not in mapped:
                missing.append(f"{os.path.join(root, name)} is in the tree and not on the map")

for name in sorted(os.listdir("Scripts")):
    if not name.endswith((".sh", ".py")):
        continue
    examined += 1
    if f"Scripts/{name}" not in mapped:
        missing.append(f"Scripts/{name} is not in the map's script table")

# Vendored code ships too (D129): every folder under Vendor/ has its row, which
# says what it is and points at the VENDORED.md that records where it came from.
if os.path.isdir("Vendor"):
    for name in sorted(os.listdir("Vendor")):
        if os.path.isdir(os.path.join("Vendor", name)):
            examined += 1
            if f"Vendor/{name}" not in mapped:
                missing.append(f"Vendor/{name} is vendored and not on the map")

# A collapse means the walk broke, not that the repository emptied.
if examined < 80:
    print(f"    only {examined} files examined — this check went blind", file=sys.stderr)
    sys.exit(1)

print(f"    {examined} files and scripts, {len(missing)} unaccounted for", file=sys.stderr)
for problem in missing:
    print(f"    {problem}", file=sys.stderr)
sys.exit(1 if missing else 0)
MAPPY
verdict "$STATUS" \
    "every shipped file and every script is described somewhere in the code map" \
    "something in the tree is written about nowhere" \
    "the tree could not be walked"

head_ "No surface uses a retired name"

# One name per action (D193). A label written by hand in a view is read by no
# suite, and a name retired on the Mac stayed on the phone for months that way.
# Every name retired is listed here with what it is called now, and no string a
# person reads, no test and no guide may hold it again.
STATUS=0
python3 - <<'NAMEPY' || STATUS=$?
import glob, re, sys

# Anywhere in a string; the decisions and the plans are history and not read.
RETIRED = {
    "Acting from the panel": "Acting on sessions", "Other Macs": "Other machines", "Launch at login": "Open at login",
    "Mute all alerts": "Mute alerts", "Floating window": "Its own window", "Start Custom from this look": "Start Custom from…",
    "What the colours mean": "What the lights mean", "What the lamps and marks mean": "What the lights mean",
    "Remove row": "Remove this row", "Remove the sample rows": "Remove the samples",
    "The live view could not open": "Not opened, Not started or Not moved", "The decision was not changed": "The project rule was not changed",
    "Start a new session in this folder": "New session here…", "Remove from the list": "Remove this row",
    "Open in New Window": "Open in a new window", "Next Session That Needs You": "Next session that needs you",
    "Keep a Folder in Projects": "Attach a project…", "New Session Here": "New session here…", "Resume a Conversation": "Resume a past conversation…",
    "Resume a conversation": "Resume a past conversation…", "Use This Folder": "Use this folder", "Cite in the Session": "Cite in the session",
    "Shell in This Folder": "Shell", "Yes, Allow It": "Allow", "Attach a Photo": "Attach a photo…", "Attach a File": "Attach a file…",
    "Add a Machine by Address": "Add a machine by address…", "Remove Machine": "Forget this machine…", "Edit Addresses": "Edit addresses…",
    "Try Again": "Try again", "Copy Command": "Copy command", "Scan the Mac's QR Code": "Scan the Mac's QR code",
    "Pair With This Link": "Pair with this link", "Ring Again Now": "Resume alerts", "Register Again": "Register again",
    "Open this conversation": "Open in the Hub", "Rename this conversation": "Rename…", "End this session": "End session…",
    "Show its window": "Show in its terminal", "When given a task": "When you ask", "Kept in tmux": "Keeps running in tmux",
    "Bring the panel back to its own window": "Put the panel in its own window", "The director: ": "The manager: ",
    "The director has not seen": "The manager has not seen", "The director is the filter": "The manager is the filter",
    "Choose a session on the left": "Choose a project or a conversation on the left", "Closing ends the session": "Closing puts it back in the Hub",
}
# The whole string and nothing else: words that are part of other names.
RETIRED_WHOLE = {
    "Ask now": "Ask LampMaster now", "Legend": "What the lights mean", "Show hidden": "Show N hidden projects",
    "Only what's waiting": "Show only what's waiting", "End Session": "End session", "New Session": "New session",
    "New Session…": "New session…", "Silence": "Mute alerts", "Lights": "Sessions", "Remove from Projects": "Remove from Projects…", "Resume team": "Resume this team",
    "Deny instead of asking": "Settings' mode, deny instead of asking", "Interview me": "a template or Blank", "Interview me (not here yet)": "a template or Blank",
    "New project, or attach one": "New session, new project or attach a project",
}
# The suites that say a name is gone name it.
SAYS_GONE = {"Sources/LampBoardTests/MenusSuite.swift"}
EXPECTED_LITERALS = 5000

sources = sorted(p for d in ("Sources/LampBoardApp", "Sources/LampBoardCore", "Sources/LampDKit", "Sources/LampBoardTests",
                             "Sources/LampBoardE2E", "Apps/iOS/Sources", "Apps/iOS/Tests", "Apps/iOS/UITests")
                 for p in glob.glob(d + "/**/*.swift", recursive=True))
problems, literals = [], 0
for path in sources:
    if path in SAYS_GONE: continue
    text = "\n".join("" if line.lstrip().startswith("//") else line for line in open(path, encoding="utf-8").read().split("\n"))
    blocks = re.findall(r'"""(.*?)"""', text, re.S)
    strings = blocks + re.findall(r'"((?:[^"\\\n]|\\.)*)"', re.sub(r'""".*?"""', "", text, flags=re.S))
    literals += len(strings)
    for s in strings:
        for old, new in RETIRED.items():
            if old in s: problems.append(f'{path}: "{old}" is now "{new}"')
        if s in RETIRED_WHOLE: problems.append(f'{path}: "{s}" is now "{RETIRED_WHOLE[s]}"')
for path in ["README.md"] + sorted(glob.glob("docs/guides/*.md")):
    text = re.sub(r"\s+", " ", open(path, encoding="utf-8").read())
    for old, new in RETIRED.items():
        if old in text: problems.append(f'{path}: "{old}" is now "{new}"')

print(f"    {literals} strings in {len(sources)} Swift files read against {len(RETIRED) + len(RETIRED_WHOLE)} retired names", file=sys.stderr)
if literals < EXPECTED_LITERALS:
    print(f"    expected at least {EXPECTED_LITERALS} strings: the files or the reading of them moved", file=sys.stderr)
    sys.exit(2)
for problem in problems:
    print(f"    {problem}", file=sys.stderr)
sys.exit(1 if problems else 0)
NAMEPY
verdict "$STATUS" \
    "no surface, test or guide uses a retired name" \
    "a retired name is back on a surface" \
    "the strings could not be read"

head_ "Every control of the team pages has a reader"

# Twenty-four controls of the team pages wrote keys no code read, and every suite
# was green: a suite asks whether the key is written (D220). The list of the keys
# and their readers is Contracts/team-keys.json; the script holds it against both.
STATUS=0
python3 Scripts/check-team-keys.py || STATUS=$?
verdict "$STATUS" \
    "every key a team page writes is read by code that acts on it" \
    "a control of the team pages writes a key nothing reads" \
    "the team pages could not be read"

head_ "No run takes its grants from the project's folder"

# The team's folder is the project's, and the agents write there: what it says of
# permissions and tokens is what the team asks for (D226). Today nothing that runs
# reads it. The day something does, this turns red, and the answer is lampd's own
# state, not one more name in the list below.
STATUS=0
python3 - <<'GRANTS' || STATUS=$?
import glob, os, re, sys

# Where a team's folder may be read at all: what checks it, shows it or writes it.
READERS = {"CatalogCommand.swift", "CatalogFolder.swift", "TeamCommand.swift", "SkillCommand.swift", "SkillCommand+Make.swift", "SkillStore.swift",
           "GitSource.swift", "TeamFolderCommand.swift",
           # A team written into a folder, by the person: it runs nothing.
           "TeamInstallCommand.swift",
           # Who reports to whom, read to refuse a role whose boss is gone.
           "RoutineDesk+Assign.swift",
           # Lane roles' one door of a team's files (D270): it reads what it shows and what the person
           # saves; what a run may do is RunGrants', written by `lampd grant` alone (D270, D226).
           "TeamDesk.swift", "TeamSaves.swift", "RoleMembers.swift", "RoleCommand.swift", "RoleCommand+Files.swift",
           "RoleCommand+Roster.swift", "RoleGate.swift", "RoleHireDesk.swift", "RoleKeeper.swift", "RoleRuns.swift", "RoleCaps.swift",
           # Which agent a role's file names (D262): it runs only as the person let it (AgentGrants.pinned).
           "TeamSpec.swift",
           # A note that Codex reads AGENTS.md by itself: nothing is taken from it.
           "CodexAgent.swift",
           # Whether a role only checks (D380): it takes away what a role may do, and gives nothing.
           "RoleAssignDesk.swift",
           # A role's skills (E-E7): words its team ships, read only from a team that checks whole,
           # and SkillAudit refuses a header that grants itself anything; what a run may do is RunGrants'.
           "TaskExecutor+Live.swift",
           # The team pages' reads over the Mac's link (D290): a role's files and their changes shown,
           # each act an engine verb that exists; what a run may do stays RunGrants' (GRANT below still holds).
           "CrewDesk.swift", "CrewRead.swift",
           # The phone's team pages (mock 8, D310-D314): who reports to whom, shown beside a goal; nothing granted.
           "TeamAskDesk.swift",
           # A new team an agent asks for (G9): read to check it, say its shape and seal its files in the
           # proposal; registered only on the person's yes, by TeamCommand.apply as the person, and only if the
           # files are still those proposed. It grants nothing: what a run may do stays RunGrants' (D226).
           "TeamRegistration.swift"}
# What a team from outside asks for, read to refuse it.
REFUSED = {"TeamFolderCommand.swift": "$0.settings.agent == .command || $0.settings.permissions == .skip"}
FOLDER = re.compile(r"\b(TeamFolder|TeamFormat|TeamPackage|TeamRole|RoleSettings|Frontmatter|YamlReader)\b|lampboard\.yaml|TEAM\.md|AGENTS\.md")
GRANT = re.compile(r"\bsettings\.(permissions|tokens|agent|runs|host)\b")
# The three lines of `team check` that show a role as its folder says it.
# A role's agent, read to test it or shown (RoleCommand, the roster) and to pick its adapter
# (TeamSpec), runs only as AgentGrants lets it (D262); a cap that follows a save through the
# person's door (RoleCaps, D270) only limits.
SHOWN = {"TeamCommand.swift": 3, "RoleCommand.swift": 1, "RoleCommand+Roster.swift": 1, "TeamSpec.swift": 2, "RoleCaps.swift": 3}
files = glob.glob("Sources/LampDKit/**/*.swift", recursive=True) + glob.glob("Sources/LampD/**/*.swift", recursive=True) \
    + glob.glob("Sources/LampBoardCore/Registro/**/*.swift", recursive=True)
problems, seen = [], 0
for path in sorted(files):
    name, grants = os.path.basename(path), 0
    for number, line in enumerate(open(path), 1):
        if line.lstrip().startswith("//"): continue
        # The instructions' fingerprint, for the rotation: a hash, no grant.
        if name == "RegistroCollect.swift" and '["CLAUDE.md", "AGENTS.md"' in line: continue
        if FOLDER.search(line):
            seen += 1
            if name not in READERS: problems.append(f"{path}:{number} reads the team's folder where work is run: what a run may do is lampd's own state")
        if name in REFUSED and REFUSED[name] in line: continue
        if GRANT.search(line):
            grants += 1
            if grants > SHOWN.get(name, 0): problems.append(f"{path}:{number} takes a grant from the team's folder: it is lampd's own state (D226)")
if seen < 4:
    problems.append(f"{seen} readers of the team's folder found, at least 4 expected - this check went blind")
for problem in problems: print(f"    {problem}", file=sys.stderr)
sys.exit(1 if problems else 0)
GRANTS
verdict "$STATUS" \
    "what a run may do is not read from a file an agent can write" \
    "a run takes its grants from the project's folder" \
    "the sources could not be read"

head_ "The mutation count in the documents is the one bite.sh runs"

# The register of the gates became readable when its case counts were checked
# like every other figure. This number walked out through the one door left
# open: it is written in words. Three documents said `bite.sh` commits
# twenty-two violations while it was committing twenty-five, and the figure
# check went past them every time, because it looks for digits.
#
# The count is derived from the file rather than declared anywhere. A constant
# here would be one more number to keep, and the thing being guarded is exactly
# the failure of keeping numbers in step by hand.
#
# The WORKLOG is deliberately not read. Its entries are dated and say what was
# true when they were written; a chronicle rewritten to match today has stopped
# being a chronicle.
STATUS=0
python3 - <<'MUTPY' || STATUS=$?
import os, re, sys

ONES = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight",
        "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen",
        "sixteen", "seventeen", "eighteen", "nineteen"]
TENS = {2: "twenty", 3: "thirty", 4: "forty", 5: "fifty",
        6: "sixty", 7: "seventy", 8: "eighty", 9: "ninety"}

def spell(n):
    if n >= 100:
        hundreds, rest = divmod(n, 100)
        return f"{ONES[hundreds]} hundred" + (f" and {spell(rest)}" if rest else "")
    if n < 20:
        return ONES[n]
    tens, ones = divmod(n, 10)
    return TENS[tens] if ones == 0 else f"{TENS[tens]}-{ONES[ones]}"

VALUE = {spell(n): n for n in range(1, 1000)}

if not os.path.exists("Scripts/bite.sh"):
    print("    Scripts/bite.sh is gone — there is no count to compare against", file=sys.stderr)
    sys.exit(3)

bite = open("Scripts/bite.sh").read()
count = sum(len(re.findall(rf"^{name} ", bite, re.M))
            for name in ("attack", "attack_swift", "attack_mod", "attack_platform"))

problems = []
# Zero means the calls were renamed and this check would otherwise compare every
# document against nothing, and pass.
if count == 0:
    problems.append(
        "no `attack` calls found in bite.sh — the shape this reads has changed "
        "and the check went blind rather than green"
    )

FILES = ["docs/08-gates.md", "docs/06-working-here.md", "docs/05-code-map.md"]
STATEMENT = re.compile(r"commits ([a-z]+(?:[- ][a-z]+)*?) violations", re.I)
CATCHES = re.compile(r"demands ([a-z]+(?:[- ][a-z]+)*?) catches", re.I)

stating = 0
for f in FILES:
    if not os.path.exists(f):
        problems.append(f"{f} states the mutation count and no longer exists")
        continue
    text = open(f).read()
    said = STATEMENT.findall(text) + CATCHES.findall(text)
    if not said:
        continue
    stating += 1
    for spelled in said:
        value = VALUE.get(spelled.lower())
        if value is None:
            problems.append(f"{f} says “{spelled}”, which is not a number this can read")
        elif value != count:
            problems.append(f"{f} says {spelled} mutations, bite.sh commits {count}")

if stating == 0 and count:
    problems.append(
        "no document states how many mutations bite.sh commits — the sentence "
        "this reads was reworded, and the check went blind rather than green"
    )

print(f"    {count} mutations, stated in {stating} of {len(FILES)} documents", file=sys.stderr)
for problem in problems:
    print(f"    {problem}", file=sys.stderr)
sys.exit(1 if problems else 0)
MUTPY
verdict "$STATUS" \
    "the documents state the number of mutations bite.sh runs" \
    "a document states a mutation count that bite.sh no longer runs" \
    "the mutation count could not be read"

head_ "Every gate here can be shown to bite"

# The rule that keeps the rest of this file honest: each section above claims to
# catch something, and `Scripts/bite.sh` breaks the repository on purpose to
# prove it does. A check added without a bite is a check nobody has ever seen
# fail, which is the same starting point as the broken grep above.
STATUS=0
python3 - <<'BITEPY' || STATUS=$?
import os, re, sys

if not os.path.exists("Scripts/bite.sh"):
    print("    Scripts/bite.sh is gone — no gate here can be shown to work", file=sys.stderr)
    sys.exit(1)

checker = open("Scripts/check-docs.sh").read()
bite = open("Scripts/bite.sh").read()

# The section titles this script prints, and the ones bite.sh claims to attack.
sections = set(re.findall(r'^head_ "([^"]+)"', checker, re.M))
attacked = set(re.findall(r'^\s*gate "([^"]+)"', bite, re.M))

problems = []
for unproven in sorted(sections - attacked):
    problems.append(f'"{unproven}" has no mutation in bite.sh — nobody has seen it fail')
for orphan in sorted(attacked - sections):
    problems.append(f'bite.sh attacks "{orphan}", which check-docs.sh no longer has')

print(f"    {len(sections)} gates, {len(attacked)} with a mutation that proves them", file=sys.stderr)
for problem in problems:
    print(f"    {problem}", file=sys.stderr)
sys.exit(1 if problems else 0)
BITEPY
verdict "$STATUS" \
    "every gate has a mutation in bite.sh that turns it red" \
    "a gate here has never been proven to catch anything"

printf '\n%s\n' "────────────────────────────────────────────────────────"
if [ "$FAILURES" -eq 0 ] && [ "$SKIPS" -eq 0 ]; then
    printf '\033[32m✓\033[0m %d checks, all passing.\n' "$CHECKS"
elif [ "$FAILURES" -eq 0 ]; then
    printf '\033[33m⚠\033[0m %d of %d checks could not look at anything.\n\n' "$SKIPS" "$CHECKS"
    printf '  Nothing above is false, but nothing above was verified either.\n'
    printf '  A green with a skip in it is not a green.\n'
    exit 3
else
    printf '\033[31m✗\033[0m %d of %d checks failed' "$FAILURES" "$CHECKS"
    [ "$SKIPS" -gt 0 ] && printf ', %d could not look' "$SKIPS"
    printf '.\n\n'
    printf '  The documentation is describing a repository that has moved.\n'
    printf '  Each line above names the claim and what is true instead.\n'
    exit 1
fi
