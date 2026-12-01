#!/bin/bash
# Scripts/probe-tidy-live.sh <lampd binary> — D420's live probe: agents put away the person's cards.
#
# Self-contained: a home of its own under /tmp (never ~/.config/lampd, never the live lampd), its own
# config, team, socket and hook port; `lampd serve` started there and stopped at the end (KEEP=1 keeps
# the home). It needs bash and python3. One line per check, PASS or FAIL; exit 1 if any FAIL.
#
#   1. The policy: open as it comes; an agent's word on it is refused and changes nothing; the person's
#      kept; the Mac's own line kept, and read back on the Inbox the Mac is sent.
#   2. A role puts a card away under the policy, with why; it is Archived with its name; refused under
#      disabled, and under an allowlist that does not name it, each with its code.
#   3. A proposal of three cards: the person leaves one out, two are put away on the proposal.
#   4. A proposal whose card moves before the choice: nothing is put away, archive_proposal_stale.
set -u
L=${1:-${LAMPD:-}}
[ -x "$L" ] || { echo "usage: probe-tidy-live.sh <lampd binary>"; exit 2; }
H=$(mktemp -d /tmp/lbprobe-tidy-live.XXXX)
export HOME=$H LAMPBOARD_HOME=$H XDG_RUNTIME_DIR=$H/run LAMPD_HOOK_PORT=${LAMPD_HOOK_PORT:-31977}
unset CLAUDECODE CLAUDE_CODE_SESSION_ID CLAUDE_CODE_ENTRYPOINT LAMPBOARD_RUN_ID LAMPBOARD_RUN_MARK LAMPBOARD_RUN_PROJECT LAMPBOARD_RUN_ROLE LAMPBOARD_RUN_TOKEN
DIRECTOR=0f9a1b2c-3d4e-4f50-8a61-72839405a6b7
FAILS=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; FAILS=$((FAILS + 1)); }
as_agent() { CLAUDE_CODE_SESSION_ID=$DIRECTOR "$L" "$@"; }
as_run() { LAMPBOARD_RUN_PROJECT=demo LAMPBOARD_RUN_ROLE=ceo LAMPBOARD_RUN_ID=t1#1 CLAUDE_CODE_SESSION_ID=$DIRECTOR "$L" "$@"; }
away() { # the archive of an item, as lampd's own Registro says it: by|why|how
  python3 - "$H/.local/state/lampd/registro.jsonl" "$1" <<'PY'
import json, sys
path, item = sys.argv[1], sys.argv[2]
seen = ""
for line in open(path):
    try: e = json.loads(line)["event"]["change"]
    except Exception: continue
    for kind in ("tidied", "archived"):
        if kind in e and e[kind].get("item") == item:
            v = e[kind]; seen = "|".join([v.get("by", ""), v.get("why", ""), v.get("how", "")])
    if "restored" in e and e["restored"].get("item") == item: seen = ""
    if "said" in e and e["said"].get("item") == item: seen = ""
print(seen)
PY
}
SERVE=
cleanup() {
  [ -n "$SERVE" ] && kill "$SERVE" 2>/dev/null && wait "$SERVE" 2>/dev/null
  [ "${KEEP:-0}" = 1 ] && echo "kept $H" || rm -rf "$H"
}
trap cleanup EXIT
mkdir -p "$H/.config/lampd" "$H/run" "$H/work/demo"
cat > "$H/.config/lampd/config.json" <<EOF
{"registro":true}
EOF
cat > "$H/.config/lampd/teams.json" <<EOF
{"demo":{"mode":"org","director":"ceo","directorSession":"$DIRECTOR","roles":["ceo","qa"],"folder":"$H/work/demo"}}
EOF
"$L" serve > "$H/serve.log" 2>&1 &
SERVE=$!
for i in $(seq 50); do "$L" status >/dev/null 2>&1 && break; sleep 0.2; done
"$L" status >/dev/null 2>&1 && pass "lampd serves in its own home ($H, its socket under its state) and hook port $LAMPD_HOOK_PORT" || fail "lampd does not serve: $(tail -3 "$H/serve.log")"
for id in c1 c2 c3 c4 c5 c6; do "$L" item new --project demo --kind question --title "Card $id?" --id $id --option y=Yes --option n=No >/dev/null 2>&1; done

# 1. The policy.
"$L" item tidy policy | grep -q '"mode":"open"' && pass "1 open as it comes, as theirs" || fail "1 not open as it comes: $("$L" item tidy policy)"
out=$(as_agent item tidy policy --mode disabled 2>&1); rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q "only the person may" && pass "1 an agent's word on the policy is refused: ${out#lampd: }" || fail "1 an agent set the policy: rc=$rc $out"
"$L" item tidy policy | grep -q '"mode":"open"' && pass "1 and nothing changed" || fail "1 the policy changed: $("$L" item tidy policy)"
line=$(python3 -c 'import json,time; print(json.dumps({"tidy":{"mode":"allowlist","allowed":["demo/qa"]},"at":time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}))')
(echo "$line"; sleep 3) | timeout 8 "$L" mac-link > "$H/maclink.out" 2>"$H/maclink.err"
beat=$(grep '"inbox"' "$H/maclink.out" | tail -1)
policy() { "$L" item tidy policy | tail -1 | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["mode"], ",".join(d["allowed"]))'; }
[ "$(policy)" = "allowlist demo/qa" ] && pass "1 the Mac's line is kept: $(policy)" || fail "1 the Mac's line: $(policy) $(cat "$H/maclink.err")"
echo "$beat" | grep -q '"tidy":{"allowed":\["demo\\\?/qa"\],"mode":"allowlist"}' && pass "1 the Mac reads it back on its Inbox" || fail "1 the Inbox the Mac is sent: $(echo "$beat" | grep -o '"tidy":{[^}]*}' | head -1)"

# 2. By an agent's own hand.
out=$(as_agent item tidy archive --item c1 --reason "Fixed" 2>&1); rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q inbox_agent_not_allowed && pass "2 an allowlist that does not name it: inbox_agent_not_allowed" || fail "2 allowlist: rc=$rc $out"
"$L" item tidy policy --mode disabled >/dev/null
out=$(as_agent item tidy archive --item c1 --reason "Fixed" 2>&1); rc=$?
[ $rc -ne 0 ] && echo "$out" | grep -q inbox_management_disabled && pass "2 disabled: inbox_management_disabled" || fail "2 disabled: rc=$rc $out"
"$L" item tidy policy --mode open >/dev/null
out=$(as_agent item tidy archive --item c1 --reason "Fixed in the last run" 2>&1) && pass "2 open: put away by the director" || fail "2 open: $out"
[ "$(away c1)" = "agent:demo/ceo|Fixed in the last run|open" ] && pass "2 written with who, why and road: $(away c1)" || fail "2 written as: $(away c1)"
"$L" item done --view archived | grep -q '"archivedWhy":"Fixed in the last run"' && pass "2 Archived says why" || fail "2 Archived: $("$L" item done --view archived | head -c 300)"
as_agent item say --item c1 --text "It broke again" >/dev/null 2>&1
[ -z "$(away c1)" ] && "$L" inbox --json | grep -q '"id":"c1"' && pass "2 new activity brings it back" || fail "2 not back: $(away c1)"

# 3. A proposal chosen card by card.
P=$(echo '{"cards":[{"item":"c2","reason":"Its task is closed"},{"item":"c3","reason":"Nothing for 60 days"},{"item":"c4","reason":"Fixed"}]}' | as_run item tidy propose --project demo --cards - 2>"$H/p.err" | head -1)
[ -n "$P" ] && pass "3 proposed as $P" || fail "3 not proposed: $(cat "$H/p.err")"
echo '{"optionId":"archive","inputs":{"keep":"c3"}}' | "$L" item respond --item "$P" --response - --device mac >/dev/null 2>"$H/r.err"
[ "$(away c2)" = "mac|Its task is closed|proposal demo/ceo" ] && [ "$(away c4)" = "mac|Fixed|proposal demo/ceo" ] && [ -z "$(away c3)" ] \
  && pass "3 two put away on demo/ceo's proposal, the one left out stays" || fail "3 c2=$(away c2) c3=$(away c3) c4=$(away c4) $(cat "$H/r.err")"

# 4. One moved before the choice.
P=$(echo '{"cards":[{"item":"c5","reason":"Old"},{"item":"c6","reason":"Old"}]}' | as_run item tidy propose --project demo --cards - 2>"$H/p.err" | head -1)
as_agent item say --item c6 --text "Something new" >/dev/null 2>&1
echo '{"optionId":"archive","inputs":{"keep":""}}' | "$L" item respond --item "$P" --response - --device mac >/dev/null 2>"$H/r.err"
told=$("$L" item show --item "$P")
[ -z "$(away c5)" ] && [ -z "$(away c6)" ] && echo "$told" | grep -q archive_proposal_stale && pass "4 nothing put away: archive_proposal_stale, and its agent reads it" \
  || fail "4 c5=$(away c5) c6=$(away c6) $(echo "$told" | head -c 300)"

echo "$([ $FAILS -eq 0 ] && echo ALL PASS || echo "$FAILS FAIL")"
[ $FAILS -eq 0 ]
