#!/bin/bash
# Once a week: what happened upstream to what LampBoard took from it (D282).
# Not installed by anything, and switched on by nobody but the person.
#
# It fetches a private bare mirror, compares, writes a report, and leaves at most one
# item in the Inbox: none when there is nothing to decide, and always the same one
# (its identity), so a week that nobody answered is not a second item. It runs no agent,
# spends no tokens, changes no tracked file and never moves lastLooked.
#
#   UPSTREAM_REPO     this repository, checked out, with npm ci done in Scripts/upstream-watch
#   UPSTREAM_MIRROR   the bare mirror (git clone --mirror, once, by hand)
#   UPSTREAM_STATE    where the reports go
#   UPSTREAM_PROJECT  the project of the item (default: lampboard)
#   UPSTREAM_REF      the branch followed (default: master)
#   LAMPD             the lampd to file with (default: lampd)
#   UPSTREAM_FACTS    what the judge found (judge/facts.mjs), when it was run
#   UPSTREAM_OFFLINE  set: fetch nothing (a rehearsal)
set -uo pipefail

: "${UPSTREAM_REPO:?}" "${UPSTREAM_MIRROR:?}" "${UPSTREAM_STATE:?}"
PROJECT="${UPSTREAM_PROJECT:-lampboard}" REF="${UPSTREAM_REF:-master}" LAMPD="${LAMPD:-lampd}"
WATCH="$UPSTREAM_REPO/Scripts/upstream-watch/watch.mjs"
REGISTER="${UPSTREAM_REGISTER:-$UPSTREAM_REPO/Ported/paperclip/register.jsonl}"
mkdir -p "$UPSTREAM_STATE"
exec 9>"$UPSTREAM_STATE/lock"
flock -n 9 || { echo "another look is going on"; exit 0; }

item() { # title, detail: the one item, by its identity
    "$LAMPD" item new --kind question --project "$PROJECT" --identity paperclip-upstream \
        --title "$1" --detail "$2" \
        --option propose="An agent proposes what to do with each" --option leave="Leave it for next week" \
        --recommended leave --deadline +6d
}

could_not_look() {
    echo "not looked: $1" | tee -a "$UPSTREAM_STATE/log" >&2
    # Said once it has been two weeks, not at every failed fetch.
    local last; last="$(stat -c %Y "$UPSTREAM_STATE/looked" 2>/dev/null || echo 0)"
    [ $(( $(date +%s) - last )) -lt 1209600 ] || item "Paperclip has not been looked at" "Not looked for two weeks: $1"
    exit 3
}

if [ -z "${UPSTREAM_OFFLINE:-}" ]; then
    timeout 600 git -C "$UPSTREAM_MIRROR" fetch --quiet --prune origin || could_not_look "the mirror could not be fetched"
fi
TO="$(git -C "$UPSTREAM_MIRROR" rev-parse --verify --quiet "$REF^{commit}")" || could_not_look "the mirror has no $REF"
JSON="$UPSTREAM_STATE/${TO:0:8}.json" REPORT="$UPSTREAM_STATE/${TO:0:8}.md"
node "$WATCH" verify --mirror "$UPSTREAM_MIRROR" --register "$REGISTER" > "$UPSTREAM_STATE/verify.log" 2>&1 \
    || could_not_look "the register does not match what it was last looked at: $(tail -1 "$UPSTREAM_STATE/verify.log")"
node "$WATCH" follow --mirror "$UPSTREAM_MIRROR" --register "$REGISTER" --to "$TO" --json "$JSON" > "$UPSTREAM_STATE/follow.log" 2>&1 \
    || could_not_look "$(tail -1 "$UPSTREAM_STATE/follow.log")"
# Who reads what: facts close what they can, an agent reads most of the rest, the person four things.
TRIAGE="$UPSTREAM_STATE/${TO:0:8}.triage.json"
node "$WATCH" triage --mirror "$UPSTREAM_MIRROR" --register "$REGISTER" --json "$JSON" ${UPSTREAM_FACTS:+--facts "$UPSTREAM_FACTS"} \
    --closed "$UPSTREAM_STATE/${TO:0:8}.closed.jsonl" --out "$TRIAGE" > "$UPSTREAM_STATE/triage.log" 2>&1 || could_not_look "$(tail -1 "$UPSTREAM_STATE/triage.log")"
node "$WATCH" report --register "$REGISTER" --json "$JSON" --triage "$TRIAGE" --out "$REPORT" || could_not_look "the report could not be written"
touch "$UPSTREAM_STATE/looked"

# Published security advisories, where gh is there: public data, nothing of ours is sent.
ADVISORIES=0
if [ -z "${UPSTREAM_OFFLINE:-}" ] && command -v gh > /dev/null; then
    if gh api "repos/paperclipai/paperclip/security-advisories?state=published" --jq '.[].ghsa_id' > "$UPSTREAM_STATE/advisories.new" 2>/dev/null; then
        sort -o "$UPSTREAM_STATE/advisories.new" "$UPSTREAM_STATE/advisories.new"
        touch "$UPSTREAM_STATE/advisories"
        ADVISORIES="$(comm -13 "$UPSTREAM_STATE/advisories" "$UPSTREAM_STATE/advisories.new" | wc -l)"
        mv "$UPSTREAM_STATE/advisories.new" "$UPSTREAM_STATE/advisories"
    else
        printf '\n## Security advisories\n\nNot looked at: the list could not be read.\n' >> "$REPORT"
    fi
fi

# What the triage left to somebody. Nothing of it is decided here.
read -r PERSON AGENT CLOSED < <(node -e '
const said = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8").trim().split("\n").pop());
console.log(said.linesForThePerson, said.linesForTheAgent, said.closed ?? 0);
' "$UPSTREAM_STATE/triage.log")
echo "$(date -u +%FT%TZ) ${TO:0:8}: $PERSON for the person, $AGENT for an agent to read, $CLOSED findings closed, $ADVISORIES advisories" | tee -a "$UPSTREAM_STATE/log"
[ $((PERSON + AGENT + ADVISORIES)) -gt 0 ] || exit 0
item "Paperclip: $PERSON for you, $AGENT for an agent to read" \
    "$PERSON lines for you, $AGENT for an agent to read and propose, $CLOSED findings closed with their reason; $ADVISORIES new security advisories. Report: $REPORT"
