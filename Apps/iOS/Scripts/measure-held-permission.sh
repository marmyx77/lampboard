#!/bin/bash
#
# How late is a node's amber when the Mac 2.3 holds a permission (§2.9, «Fra W4
# e W5»; the orchestrator's decision of 17 October: measure it in W4, as S-E)?
#
# Until the tee of W5, `lampd` learns amber from Claude Code's session file,
# which says `waiting` only once the dialog is on screen. With the Mac 2.3's
# panel answering permissions (D73, D80), the mod's `tool.check` holds the call
# for up to 55 seconds first, and the file says `busy` meanwhile. This measures
# the delay from the moment the call is held to the moment `lampd` would ring.
#
#   measure-held-permission.sh --fake  <seconds…>   the fake node: lampd's real
#       service and its planner, a device registered through `v1`, alerts
#       recorded by the relay's own code; the hold is the session file kept
#       `busy` for that long, then `waiting`
#   measure-held-permission.sh --real   <seconds…>  this machine's lampd and a
#       real Claude Code session (small model, a tmux server of its own, a
#       folder of its own) whose PreToolUse hook holds the call that long, as the
#       mod's check does; nothing is sent, the alert's moment is lampd's rule
#       applied to its journal
#
# Prints one line per hold. Read-only on everything it did not start.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
MODE="${1:?--fake or --real}"; shift
[ $# -gt 0 ] || set -- 0 20 55
now() { python3 -c 'import time; print("%.2f" % time.time())'; }

fake() {
    local cache="$HOME/.cache/lampboard/held-permission" relay hold
    rm -rf "$cache"; mkdir -p "$cache"; chmod 700 "$cache"
    # The relay's own code in a container beside the node (the firewall keeps
    # containers off this machine's addresses), its APNs a recorder.
    local image; image="$(docker images --format '{{.Repository}}:{{.Tag}}' lampboard-linux-gate | head -1)"
    [ -n "$image" ] || { echo "  no lampboard-linux-gate image (Scripts/test-linux.sh makes it)"; return 1; }
    mkdir -p "$cache/dump" && chmod 700 "$cache/dump"
    docker rm -f lampboard-held-relay >/dev/null 2>&1
    docker run -d --rm --name lampboard-held-relay --user "$(id -u):$(id -g)" -v "$ROOT/relay:/relay:ro" -v "$cache/dump:/dump" "$image" \
        sh -c 'ip=$(hostname -i | cut -d" " -f1); exec node /relay/scripts/local-relay.mjs --listen "http://$ip:8080" --dump /dump' >/dev/null \
        || { echo "  the relay's container did not start"; return 1; }
    relay="http://$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' lampboard-held-relay):8080"
    trap 'docker rm -f lampboard-held-relay >/dev/null 2>&1; LAMPBOARD_LAMPD_NODE_PREFIX=lampboard-lampd-held LAMPBOARD_LAMPD_NODE_CACHE="$cache/node" "$HERE/Scripts/lampd-node.sh" down >/dev/null 2>&1; rm -rf "$cache/dump"' RETURN
    LAMPBOARD_LAMPD_NODE_PREFIX=lampboard-lampd-held LAMPBOARD_LAMPD_NODE_LIVE_PORT=42234 LAMPBOARD_LAMPD_NODE_FILES_PORT=42235 \
        LAMPBOARD_LAMPD_NODE_CACHE="$cache/node" LAMPBOARD_LAMPD_NODE_RELAY="$relay" \
        "$HERE/Scripts/lampd-node.sh" up > "$cache/node.env" 2> "$cache/node.log" || { tail -3 "$cache/node.log"; return 1; }
    local node=lampboard-lampd-held-live
    as_dev() { docker exec -u dev -e HOME=/home/dev -e PATH=/home/dev/.local/bin:/usr/bin:/bin -w /home/dev "$node" bash -c "$1"; }
    # A device registered as the app registers, through the read key's command.
    local key; key="$(python3 -c 'import base64,os; print(base64.b64encode(os.urandom(32)).decode())')"
    local token; token="$(openssl rand -hex 32)"
    # A capability earned as the app earns it: the challenge, the nonce the
    # recorder kept, the answer.
    curl -fsS -X POST -H 'Content-Type: application/json' -d "{\"token\":\"$token\",\"environment\":\"sandbox\"}" \
        "$relay/v1/challenge" > /dev/null || { echo "  the relay refused the challenge"; return 1; }
    local cap; cap="$(python3 - "$cache/dump" "$token" "$relay" <<'PY'
import glob, json, sys, urllib.request
dump, token, relay = sys.argv[1:]
for path in sorted(glob.glob(dump + "/*.json")):
    sent = json.load(open(path))
    challenge = sent["payload"].get("lb", {}).get("challenge")
    if challenge and sent["token"] == token:
        body = json.dumps({"token": token, "environment": "sandbox", **challenge}).encode()
        request = urllib.request.Request(relay + "/v1/capability", body, {"Content-Type": "application/json"})
        print(json.load(urllib.request.urlopen(request))["cap"])
        break
PY
)"
    [ -n "$cap" ] || { echo "  no capability"; return 1; }
    python3 - "$key" "$token" "$cap" > "$cache/frames" <<'PY'
import json, sys
key, token, cap = sys.argv[1], sys.argv[2], sys.argv[3]
for message in ({"op": "hello", "id": 1, "protocol": 1, "client": "held"},
                {"op": "push.register", "id": 2, "capability": cap, "token": token, "environment": "sandbox",
                 "envelopeKey": key}):
    body = json.dumps(message, separators=(",", ":"))
    sys.stdout.write("%d %s\n" % (len(body.encode()), body))
PY
    docker cp "$cache/frames" "$node:/tmp/held-frames" >/dev/null
    as_dev "(cat /tmp/held-frames; sleep 3) | timeout 6 lampd v1-stdio --device ui-phone > /dev/null 2>&1" || true
    as_dev "test -f ~/.local/state/lampd/push-devices.json" || { echo "  the registration did not reach lampd"; return 1; }
    for hold in "$@"; do
        as_dev "python3 /opt/fixture/fixture.py ask 1 off > /dev/null"
        sleep 12
        local before; before="$(ls "$cache/dump" | wc -l)"
        local start; start="$(now)"
        # The hold: the file says busy (it already does) for that long.
        sleep "$hold"
        local shown; shown="$(now)"
        as_dev "python3 /opt/fixture/fixture.py ask 1 > /dev/null"
        local rang=""
        for _ in $(seq 1 200); do
            for f in $(ls "$cache/dump" | tail -n +"$((before + 1))"); do
                if python3 -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))["headers"].get("apns-push-type")=="alert" else 1)' "$cache/dump/$f"; then
                    rang="$(python3 -c 'import os,sys; print("%.2f" % os.path.getmtime(sys.argv[1]))' "$cache/dump/$f")"; break 2
                fi
            done
            sleep 0.25
        done
        if [ -n "$rang" ]; then
            python3 -c 'import sys; h,s,d,r=map(float,sys.argv[1:]); print("  fake node · hold %3.0f s · dialog at +%5.1f s · alert at +%5.1f s · after the dialog %4.1f s" % (h, d-s, r-s, r-d))' "$hold" "$start" "$shown" "$rang"
        else
            echo "  fake node · hold $hold s · no alert within 50 s of the dialog"
        fi
    done
}

real_node() {
    command -v claude >/dev/null || { echo "  no claude here"; return 1; }
    local journal="$HOME/.local/state/lampd/journal.jsonl" hold
    [ -f "$journal" ] || { echo "  no lampd journal here: is the service running?"; return 1; }
    for hold in "$@"; do
        local tag work server
        tag="$(openssl rand -hex 4)"
        work="$(mktemp -d /tmp/lb-e2e-held-XXXXXX)"
        server="lb-e2e-$tag"
        python3 - "$work" "$hold" <<'PY'
import json, sys
work, hold = sys.argv[1], int(sys.argv[2])
hook = f"date +%s.%N >> {work}/held-from; sleep {hold}; date +%s.%N >> {work}/held-to"
json.dump({"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": hook, "timeout": hold + 30}]}]}},
          open(f"{work}/settings.json", "w"))
PY
        tmux -L "$server" new-session -d -s held -x 160 -y 40 -c "$work" \
            "env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDECODE claude --model claude-haiku-5-5 --permission-mode default --settings $work/settings.json"
        sleep 6
        # The folder's trust dialog: its default is «No, exit».
        tmux -L "$server" send-keys -t held Down
        sleep 1
        tmux -L "$server" send-keys -t held Enter
        sleep 6
        # The person's own default mode may approve by itself: this one asks.
        tmux -L "$server" send-keys -t held "Run exactly this shell command with the Bash tool and nothing else: touch held.txt"
        sleep 1
        tmux -L "$server" send-keys -t held Enter
        local session="" waiting="" started=""
        for _ in $(seq 1 $(( (hold + 90) * 4 ))); do
            [ -z "$session" ] && session="$(python3 - "$work" <<'PY'
import glob, json, sys
for path in glob.glob(__import__("os").path.expanduser("~/.claude/sessions/*.json")):
    try:
        record = json.load(open(path))
    except Exception:
        continue
    if record.get("cwd") == sys.argv[1]:
        print(record.get("sessionId", "")); break
PY
)"
            [ -z "$started" ] && [ -s "$work/held-from" ] && started="$(head -1 "$work/held-from")"
            if [ -n "$session" ] && [ -z "$waiting" ]; then
                waiting="$(python3 - "$work" <<'PY'
import glob, json, os, sys, time
for path in glob.glob(os.path.expanduser("~/.claude/sessions/*.json")):
    try:
        record = json.load(open(path))
    except Exception:
        continue
    if record.get("cwd") == sys.argv[1] and record.get("status") == "waiting":
        print("%.2f" % time.time()); break
PY
)"
            fi
            [ -n "$waiting" ] && break
            sleep 0.25
        done
        local lit=""
        if [ -n "$session" ]; then
            for _ in $(seq 1 60); do
                lit="$(python3 - "$journal" "$session" <<'PY'
import datetime, json, sys
for line in open(sys.argv[1]):
    try:
        event = json.loads(line)
    except Exception:
        continue
    row = event.get("row") or {}
    if row.get("id") == sys.argv[2] and row.get("status") == "awaiting":
        at = event.get("at", "")
        print(datetime.datetime.fromisoformat(at.replace("Z", "+00:00")).timestamp()); break
PY
)"
                [ -n "$lit" ] && break
                sleep 0.5
            done
        fi
        tmux -L "$server" send-keys -t held Escape
        sleep 1
        tmux -L "$server" kill-server 2>/dev/null
        rm -rf "$work"
        if [ -n "$started" ] && [ -n "$waiting" ] && [ -n "$lit" ]; then
            python3 -c 'import math,sys; h,s,w,l=map(float,sys.argv[1:])
# lampd rings at its first look at least 4 s into the spell: looks every 5 s from the one that lit it.
ring = l if l - w >= 4 else l + 5 * math.ceil((w + 4 - l) / 5)
print("  real node · hold %3.0f s · dialog (file waiting) at +%5.1f s · lampd amber at +%5.1f s · alert would leave at +%5.1f s" % (h, w-s, l-s, ring-s))' \
                "$hold" "$started" "$waiting" "$lit"
        else
            echo "  real node · hold $hold s · incomplete (hook ${started:+seen}${started:-not seen}, file ${waiting:+waiting}${waiting:-never waiting}, lampd ${lit:+amber}${lit:-no amber})"
        fi
    done
}

case "$MODE" in
    --fake) fake "$@" ;;
    --real) real_node "$@" ;;
    *) echo "--fake or --real"; exit 2 ;;
esac
