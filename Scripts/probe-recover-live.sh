#!/bin/bash
# Scripts/probe-recover-live.sh <lampd binary> — P4's live probe, for a machine with a real `systemd --user`.
#
# Self-contained: it makes its own home under /tmp (never ~/.config/lampd, never the live lampd),
# its own config, team, agent script and socket, and removes them at the end (KEEP=1 keeps them).
# It needs: bash, python3 (for reading lampd's store), systemd-run and systemctl --user.
# It prints one line per check: PASS, FAIL or SKIP, and exits 1 if any FAIL.
#
#   1. D410: `lampd retries` says off; an agent's `retries on` is refused; the person's is kept.
#   2. E-R12: a run whose unit is stopped from outside (what the machine's shutdown does) is
#      interrupted, stamped server_shutdown_interrupted; with retries on, its successor waits in
#      the restart lane.
#   3. E-M3: a director's run that resolves its own piece of work and then says nothing for five
#      minutes is folded by `lampd serve`'s look: the run ends well, cause source_resolved, its
#      process is gone. About 9 minutes.
#   4. E-M4: a monitor set by the person is swept by the look: its role's wake is written.
#   5. E-R13, E-R14: work that waits (`work depends`) on work put aside: the finding kept, its card
#      naming the candidate, nobody woken.
#   6. A-M14: `item bug … --evidence <link> --evidence <link>` is parsed.
#   7. E-R4, E-R5, E-R6: an item of the role's with no path is claimed and woken; `lampd retries` says it.
set -u
L=${1:-${LAMPD:-}}
[ -x "$L" ] || { echo "usage: probe-live.sh <lampd binary>"; exit 2; }
if ! command -v systemd-run >/dev/null || ! systemctl --user show-environment >/dev/null 2>&1; then echo "SKIP no systemd --user here"; exit 3; fi
H=$(mktemp -d /tmp/lbprobe-recover-live.XXXX)
export HOME=$H LAMPBOARD_HOME=$H XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
unset CLAUDECODE CLAUDE_CODE_SESSION_ID CLAUDE_CODE_ENTRYPOINT LAMPBOARD_RUN_ID LAMPBOARD_RUN_MARK
FAILS=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; FAILS=$((FAILS + 1)); }
db() { python3 -c "import sqlite3,sys; c=sqlite3.connect('$H/.local/state/lampd/engine.db'); [print('|'.join('' if v is None else str(v) for v in r)) for r in c.execute(sys.argv[1])]" "$1" 2>/dev/null; }
SERVE=
cleanup() {
  [ -n "$SERVE" ] && kill "$SERVE" 2>/dev/null
  for u in $(systemctl --user list-units --plain --no-legend 'lampboard-task-probe*' 2>/dev/null | awk '{print $1}'); do systemctl --user stop "$u" >/dev/null 2>&1; done
  [ "${KEEP:-0}" = 1 ] && echo "kept $H" || rm -rf "$H"
}
trap cleanup EXIT
mkdir -p "$H/.config/lampd" "$H/work/demo" "$H/bin"

# The agent: a command adapter. It reads the spec, does what its task says, and answers.
cat > "$H/bin/agent" <<'AGENT'
#!/bin/bash
spec=$(cat)
id=$(printf '%s' "$spec" | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')
case "$spec" in
  *SLEEP_LONG*) sleep 900 ;;
  *) # A director's wake about its piece of work: resolve it, then say nothing.
     item=$(printf '%s' "$spec" | grep -o 'Your piece of work is [A-Za-z0-9_-]*' | head -1 | awk '{print $NF}')
     [ -n "$item" ] && "$HOME/bin/lampd" item resolve --item "$item" --by ceo --result "done by the probe" >> "$HOME/agent.log" 2>&1
     sleep 900 ;;
esac
echo "{\"id\":\"$id\",\"outcome\":\"pass\",\"text\":\"Done.\",\"session\":\"s\",\"failure\":null,\"tokens\":{\"input\":1,\"cacheWrite\":0,\"cacheRead\":0,\"output\":1,\"calls\":1},\"products\":[],\"costUsd\":0}"
AGENT
chmod +x "$H/bin/agent"
export LAMPD_PROBE_BIN=$L
cp "$L" "$H/bin/lampd"
cat > "$H/.config/lampd/config.json" <<EOF
{"executor":true,"registro":true,"teams":["demo"]}
EOF
cat > "$H/.config/lampd/teams.json" <<EOF
{"demo":{"mode":"org","director":"ceo","account":"default","folder":"$H/work/demo","adapter":"command","command":"$H/bin/agent","roles":["ceo"]}}
EOF
"$L" projects attach -- "$H/work" >/dev/null 2>&1

# 1. D410
"$L" retries | grep -q "Retries are off" && pass "D410 off as it comes" || fail "D410 not off as it comes"
CLAUDECODE=1 "$L" retries on >/dev/null 2>&1 && fail "D410 an agent turned retries on" || pass "D410 an agent is refused"
"$L" retries on | grep -q "Retries are on" && pass "D410 the person's word is kept" || fail "D410 the person's word: $("$L" retries on 2>&1 | head -1)"

# 2. E-R12
cat > "$H/probe-cut.json" <<EOF
{"id":"probe-cut","adapter":"command","folder":"$H/work/demo","instructions":"SLEEP_LONG","command":"$H/bin/agent"}
EOF
"$L" task start --spec "$H/probe-cut.json" > "$H/cut.out" 2>&1
for i in $(seq 60); do [ "$(db "SELECT state FROM runs WHERE execution = 'probe-cut' ORDER BY n DESC LIMIT 1")" = running ] && break; sleep 1; done
if [ "$(db "SELECT state FROM runs WHERE execution = 'probe-cut' ORDER BY n DESC LIMIT 1")" != running ]; then
  fail "E-R12 the run never ran: $(cat "$H/cut.out" | head -3)"
else
  systemctl --user stop lampboard-task-probe-cut.service
  for i in $(seq 40); do [ -n "$(db "SELECT 1 FROM runs WHERE execution = 'probe-cut' AND n = 1 AND state = 'interrupted'")" ] && break; sleep 1; done
  row=$(db "SELECT state, errorCode, stopSource FROM runs WHERE execution = 'probe-cut' AND n = 1")
  [ "$row" = "interrupted|server_shutdown_interrupted|shutdown" ] && pass "E-R12 stamped: $row" || fail "E-R12 the cut run is $row"
  next=$(db "SELECT state, lane, attempt FROM runs WHERE execution = 'probe-cut' AND n = 2")
  [ "${next%%|*}" = scheduled ] && [ "$(echo "$next" | cut -d'|' -f2)" = restart ] && pass "E-R12 its successor waits in the restart lane: $next" \
    || echo "INFO E-R12 successor: ${next:-none} (the restart lane needs every brake built and the person's word, D410)"
fi

# 3. E-M3 and 4. E-M4, with the engine's own look running.
"$L" agents allow --project demo --role ceo > "$H/allow.out" 2>&1 || echo "INFO agents allow: $(head -1 "$H/allow.out")"
"$L" serve > "$H/serve.log" 2>&1 & SERVE=$!
sleep 3
"$L" item new --kind decided --project demo --role ceo --title "Tidy the probe's notes" --id w1 > /dev/null 2>&1
"$L" work assign --item w1 --to ceo > "$H/assign.out" 2>&1 || echo "INFO assign: $(head -1 "$H/assign.out")"
"$L" item new --kind question --project demo --role ceo --title "Is the probe's build green?" --id w2 --option ok=Ok --if-nothing "nothing" > /dev/null 2>&1
"$L" work assign --item w2 --to ceo --backlog > "$H/assign2.out" 2>&1 || echo "INFO assign w2: $(head -1 "$H/assign2.out")"
"$L" item monitor --item w2 --in 60 --note "the probe's check" > "$H/monitor.out" 2>&1 || echo "INFO monitor: $(head -1 "$H/monitor.out")"
echo "INFO waiting for the director's run on w1 (up to 4 min)…"
for i in $(seq 240); do [ -n "$(db "SELECT 1 FROM runs r JOIN executions x ON x.id = r.execution WHERE x.item = 'w1' AND r.state = 'running'")" ] && break; sleep 1; done
run=$(db "SELECT r.id FROM runs r JOIN executions x ON x.id = r.execution WHERE x.item = 'w1' ORDER BY r.createdAt DESC LIMIT 1")
if [ -z "$run" ]; then
  fail "E-M3 no run took w1 (see $H/serve.log with KEEP=1)"
else
  echo "INFO $run runs; it resolves w1 and then says nothing: waiting up to 9 min for the fold…"
  for i in $(seq 540); do [ "$(db "SELECT state FROM runs WHERE id = '$run'")" = succeeded ] && break; sleep 1; done
  row=$(db "SELECT state, cause FROM runs WHERE id = '$run'")
  [ "$row" = "succeeded|source_resolved" ] && pass "E-M3 folded: $row" || fail "E-M3 $run is $row ($(cat "$H/agent.log" 2>/dev/null | tail -1))"
  [ -n "$(db "SELECT 1 FROM runEvents WHERE run = '$run' AND kind = 'run.folded'")" ] && pass "E-M3 run.folded noted" || fail "E-M3 no run.folded event"
  pgrep -f "$H/bin/agent" >/dev/null && fail "E-M3 its process is still there" || pass "E-M3 its process is gone"
fi
w=$(db "SELECT state || ':' || coalesce(holdReason, '-') FROM wakes WHERE reason = 'issue_monitor_due' AND item = 'w2'")
[ -n "$w" ] && pass "E-M4 the monitor's wake was written: $w" || fail "E-M4 no wake for the monitor on w2"

# 5. E-R13, E-R14: w6 waits for w5 (`work depends`), which is put aside: the finding kept, its card naming
#    w5's own role, and nobody woken by it (Paperclip names the owner and spends nothing).
"$L" item new --kind decided --project demo --role ceo --title "The probe's blocker, put aside" --id w5 > /dev/null 2>&1
"$L" item new --kind decided --project demo --role ceo --title "The probe's work that waits" --id w6 > /dev/null 2>&1
"$L" work assign --item w5 --to ceo --backlog > /dev/null 2>&1
"$L" work depends --item w6 --on w5 > "$H/depends.out" 2>&1 || echo "INFO depends: $(head -1 "$H/depends.out")"
"$L" work assign --item w6 --to ceo > /dev/null 2>&1
for i in $(seq 24); do "$L" look > /dev/null 2>&1; [ -n "$(db "SELECT 1 FROM recoveryActions WHERE item = 'w6' AND fingerprint LIKE 'harness_liveness:%'")" ] && break; sleep 5; done
owner=$(db "SELECT coalesce(role, 'the person') FROM recoveryActions WHERE item = 'w6' AND fingerprint LIKE 'harness_liveness:%'")
[ -n "$owner" ] && pass "E-R13 the finding for w6 is kept" || fail "E-R13 no finding for w6"
[ "$owner" = ceo ] && pass "E-R14 its card names ceo, w5's own role" || fail "E-R14 its card names ${owner:-nobody}"
"$L" look > /dev/null 2>&1; sleep 5
w=$(db "SELECT count(*) FROM wakes WHERE reason = 'issue_graph_liveness_backstop'")
[ "$w" = 0 ] && pass "E-R14 nobody is woken by the finding" || fail "E-R14 $w wake(s) from the finding"

# 6. A-M14: the command line the watchdog's prompt teaches is parsed (outside a run it is refused for that, not for an option).
out=$("$L" item bug --from w1 --title "The probe's bug" --evidence https://example.com/log/1 --evidence https://example.com/log/2 2>&1)
case "$out" in *"unknown option"*) fail "A-M14 $out" ;; *) pass "A-M14 --evidence is taken: $(echo "$out" | head -1)" ;; esac

# 7. E-R4, E-R5: work of ceo's with no path (an item of its own, no wake, no run): after the 90 s the
#    sweep leaves it to settle, it is claimed and woken in one, and `lampd retries` says so.
"$L" item new --kind problem --project demo --role ceo --title "The probe's work nobody started" --id w7 > /dev/null 2>&1
echo "INFO waiting for the sweep to take up w7 (up to 4 min)…"
for i in $(seq 48); do "$L" look > /dev/null 2>&1; [ -n "$(db "SELECT 1 FROM recoveryClaims WHERE item = 'w7'")" ] && break; sleep 5; done
claim=$(db "SELECT violation || ' ' || outcome FROM recoveryClaims WHERE item = 'w7' ORDER BY at LIMIT 1")
[ -n "$claim" ] && pass "E-R5 w7 claimed: $claim" || fail "E-R5 w7 never claimed (wakes: $(db "SELECT reason || ' ' || state FROM wakes WHERE item = 'w7'"))"
"$L" retries | grep -q -- "- w7 (ceo)" && pass "E-R6 lampd retries says it" || fail "E-R6 lampd retries does not say w7"

[ $FAILS -eq 0 ] && echo "ALL PASS" || { echo "$FAILS FAILED"; exit 1; }
